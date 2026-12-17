import Foundation

// Scanning the photo library and dropped photos, and reading flyers.
extension FlyersEngine {
    /// Looks for new photos and processes them, with screenshots taken within a couple of minutes
    /// of each other read together. Progress is saved after every request, so a crash or quit never
    /// pays for the same photo twice.
    ///
    /// Scans you start yourself clear a pause. Automatic ones respect it.
    ///
    /// With `range`, it looks at photos taken in that span instead of new ones, for going back
    /// over older photos. Photos already read are skipped either way.
    public func scan(manual: Bool = true, range: DateInterval? = nil) async {
        guard !isScanning else { return }
        if !manual && isPaused { return }
        guard let key = readingKey() else {
            alertMessage = "Add your API key in Settings to start scanning."
            return
        }
        isScanning = true
        alertMessage = nil
        if manual { document.scanPaused = nil }
        defer {
            isScanning = false
            isStopping = false
            scanProgress = nil
            scanEnded()
        }
        // What other devices have read and claimed since last time.
        if let sync { await sync.fetchNow() }
        flushQueue()

        let settings = document.settings
        let found = await photos.candidates(since: range?.start ?? settings.scanStartDate, includeScreenshots: settings.includeScreenshots)
            .filter { range == nil || $0.takenAt < range!.end }
        cloudIDs = photos.cloudIDs(forLocal: found.map(\.id))
        let pending = found.filter { isPending($0.id) }

        var added = 0
        var failed = 0
        var stopReason: String?
        var checked = 0
        var savedInFlyers: [String] = []
        for group in PhotoGrouping.groups(pending) {
            if isStopping { break }
            let first = checked + 1
            checked += group.count
            // A scheduled scan leaves a burst you may still be adding to, so it's read whole later.
            if !manual && PhotoGrouping.mayStillGrow(group, now: Date()) { continue }
            // A start date changed during the scan applies right away.
            let group = range == nil ? group.filter { $0.takenAt >= document.settings.scanStartDate } : group
            if group.isEmpty { continue }
            scanProgress = group.count == 1
                ? "Checking photo \(first) of \(pending.count)"
                : "Checking photos \(first)–\(checked) of \(pending.count)"
            // Tells other devices these are taken before paying to read them.
            if let sync {
                for candidate in group {
                    record(candidate.id, status: .claimed, attempts: document.photos[candidate.id]?.attempts ?? 0, claimedBy: deviceID)
                }
                await sync.pushNow()
                // Another device may have claimed or finished some of them in the meantime.
                await sync.fetchNow()
            }
            let mine = group.filter { isPending($0.id) }
            if mine.isEmpty { continue }
            do {
                let outcome = try await process(mine, apiKey: key)
                added += outcome.added
                failed += outcome.failed
                savedInFlyers += outcome.saved
            } catch let stop as StopScan {
                stopReason = stop.reason
                break
            } catch {
                failed += mine.count
                for candidate in mine { record(candidate.id, status: .failed, error: String(describing: error)) }
            }
        }

        // Older flyers get a saved copy too, so deleting one from Photos by hand never loses it.
        if !flyersOnlyInLibrary.isEmpty {
            scanProgress = "Saving flyer photos"
            await cacheLibraryPhotos()
        }

        // Once at the end, so Photos asks you to confirm once per scan rather than once per flyer.
        if document.settings.removesPhotosFromLibrary && !savedInFlyers.isEmpty {
            scanProgress = "Moving flyer photos out of Photos"
            // Deleting from iCloud Photos deletes everywhere, so with sync on, the copy in iCloud
            // has to be uploaded first.
            if let sync {
                await sync.pushNow()
                let uploaded = Set(document.flyers.filter { sync.isUploaded(flyerID: $0.id) }.flatMap(\.allAssetIDs))
                savedInFlyers.removeAll { !uploaded.contains($0) }
            }
            if !savedInFlyers.isEmpty { await removeFromLibrary(savedInFlyers) }
        }

        if let stopReason { alertMessage = stopReason }
        document.lastScanAt = Date()
        var summary = added == 1 ? "1 new event" : "\(added) new events"
        if failed > 0 { summary += ", \(failed) couldn't be read" }
        document.lastScanSummary = summary
        persist()
    }

    public var isPaused: Bool { document.scanPaused == true }

    /// How many photos taken in a span haven't been read yet, shown before scanning older photos.
    public func unreadPhotoCount(in range: DateInterval) async -> Int {
        await photos.candidates(since: range.start, includeScreenshots: document.settings.includeScreenshots)
            .filter { $0.takenAt < range.end && isPending($0.id) }
            .count
    }


    /// How long another device's claim on a photo holds before it counts as abandoned.
    public static let claimTimeout: TimeInterval = 600

    /// What this or another device already did with a photo, found by either ID.
    func photoRecord(_ id: String) -> PhotoRecord? {
        document.photos[id] ?? cloudIDs[id].flatMap { document.photos[FlyersEngine.cloudKey($0)] }
    }

    /// Photos synced from a device whose library this one can't match yet wait under their cloud ID.
    static func cloudKey(_ cloudID: String) -> String { "cloud:" + cloudID }

    /// Whether a photo still needs reading here.
    func isPending(_ id: String, now: Date = Date()) -> Bool {
        guard let record = photoRecord(id) else { return true }
        switch record.status {
        case .failed:
            return record.attempts < maxAttempts
        case .claimed:
            // Someone else's fresh claim is respected. An old one, or our own left by a crash, isn't.
            return record.claimedBy == deviceID || now.timeIntervalSince(record.processedAt) >= FlyersEngine.claimTimeout
        default:
            return false
        }
    }

    public func clearDropSummary() { dropSummary = nil }

    /// Scans images you drop on the window. They skip the on-device text check, since you chose
    /// them, and screenshots taken within a couple of minutes of each other are read together.
    /// Returns the new events, so the window can show them.
    @discardableResult
    public func scanDropped(_ dropped: [DroppedPhoto]) async -> [UUID] {
        guard !dropped.isEmpty else { return [] }
        // A drop during a scan waits its turn rather than being turned away. Drops run in the
        // order they came.
        if isScanning {
            queuedDrops += 1
            while isScanning { await waitForScanToEnd() }
            queuedDrops -= 1
        }
        guard let key = readingKey() else {
            alertMessage = "Add your API key in Settings to start scanning."
            return []
        }
        isScanning = true
        alertMessage = nil
        dropSummary = nil
        defer {
            isScanning = false
            isStopping = false
            scanProgress = nil
            scanEnded()
        }

        var originals: [String: Data] = [:]
        var dated: [PhotoCandidate] = []
        var undated: [PhotoCandidate] = []
        var alreadyScanned = 0
        for photo in dropped {
            let id = photo.id
            guard originals[id] == nil else { continue }
            if let record = document.photos[id], record.status != .failed {
                alreadyScanned += 1
                continue
            }
            originals[id] = photo.data
            let candidate = PhotoCandidate(
                id: id, takenAt: photo.takenAt ?? Date(), latitude: photo.latitude, longitude: photo.longitude,
                isScreenshot: photo.isScreenshot
            )
            if photo.takenAt == nil { undated.append(candidate) } else { dated.append(candidate) }
        }
        // Without a date there's no telling which photos go together, so each is read alone.
        let groups = PhotoGrouping.groups(dated) + undated.map { [$0] }
        let before = Set(document.events.map(\.id))
        let total = originals.count
        var added = 0
        var failed = 0
        var checked = 0
        for group in groups {
            if isStopping { break }
            let first = checked + 1
            checked += group.count
            scanProgress = group.count == 1
                ? "Checking dropped photo \(first) of \(total)"
                : "Checking dropped photos \(first)–\(checked) of \(total)"
            do {
                let outcome = try await process(group, apiKey: key, originals: originals)
                added += outcome.added
                failed += outcome.failed
            } catch let stop as StopScan {
                alertMessage = stop.reason
                break
            } catch {
                failed += group.count
                for candidate in group { record(candidate.id, status: .failed, error: String(describing: error)) }
            }
        }

        var parts = [added == 1 ? "1 new event" : "\(added) new events"]
        if alreadyScanned > 0 { parts.append("\(alreadyScanned) already scanned") }
        if failed > 0 { parts.append("\(failed) couldn't be read") }
        dropSummary = "From your drop: " + parts.joined(separator: ", ")
        persist()
        return document.events.map(\.id).filter { !before.contains($0) }
    }

    func waitForScanToEnd() async {
        await withCheckedContinuation { scanWaiters.append($0) }
    }

    /// Lets waiting drops go. The first to run starts its scan, and the rest wait again.
    func scanEnded() {
        let waiting = scanWaiters
        scanWaiters = []
        for waiter in waiting { waiter.resume() }
    }

    /// Stops after the current photo, whose request may already be paid for. Stays paused
    /// until you start a scan yourself, so the next scheduled scan can't pick it back up.
    public func stopScan() {
        guard isScanning else { return }
        isStopping = true
        scanProgress = "Stopping after this photo"
        document.scanPaused = true
        persist()
    }

    /// Ends the whole scan, such as a rejected key or the spending limit.
    struct StopScan: Error { let reason: String }

    struct PreparedPhoto: Sendable {
        var candidate: PhotoCandidate
        /// The photo as stored in your library, kept so Flyers can save its own copy.
        var original: Data
        var jpeg: Data
        var thumbnail: Data?
        var codes: [DetectedCode]
        /// What this device read in the photo, which the Apple Intelligence reader is given too.
        var text: String
        var hasText: Bool
        var worthSending: Bool
    }

    func prepare(_ candidate: PhotoCandidate, original: Data?) async throws -> PreparedPhoto {
        let data: Data
        if let original { data = original } else { data = try await photos.imageData(id: candidate.id) }
        return try await ImageWorker.run {
            guard let image = ImageTools.decode(data), let jpeg = ImageTools.jpeg(image, maxEdge: 1568) else {
                throw ExtractionError.permanent("The image couldn't be decoded")
            }
            let codes = try ImageTools.detectCodes(image)
            let text = try ImageTools.recognizeText(image)
            return PreparedPhoto(
                candidate: candidate, original: data, jpeg: jpeg, thumbnail: ImageTools.jpeg(image, maxEdge: 900), codes: codes,
                text: text, hasText: LocalFilter.hasText(text), worthSending: LocalFilter.shouldSend(text: text, codeCount: codes.count)
            )
        }
    }

    /// Reads a group of photos taken moments apart in one request, so details on one photo,
    /// like a post's title, reach the events on the others.
    /// `saved` lists the photos whose copies are now kept in Flyers.
    /// `originals` holds dropped images, which aren't in your library. Those skip the on-device
    /// text check and are never removed from Photos.
    func process(
        _ group: [PhotoCandidate], apiKey: String, originals: [String: Data] = [:]
    ) async throws -> (added: Int, failed: Int, saved: [String]) {
        let isDrop = !originals.isEmpty
        var failed = 0
        var prepared: [PreparedPhoto] = []
        for candidate in group {
            do {
                prepared.append(try await prepare(candidate, original: originals[candidate.id]))
            } catch let error as ExtractionError {
                failed += 1
                record(candidate.id, status: .failed, error: error.description, attempts: maxAttempts)
            } catch {
                failed += 1
                record(candidate.id, status: .failed, error: String(describing: error))
            }
        }
        // The group is sent when any photo looks like an event. Others with text go along for
        // context, and ones with almost no text, like a selfie, never leave this Mac.
        let worthSending = isDrop || prepared.contains(where: \.worthSending)
        for photo in prepared where !isDrop && (!worthSending || !photo.hasText) {
            record(photo.candidate.id, status: .skippedByFilter)
        }
        let sending = isDrop ? prepared : worthSending ? prepared.filter(\.hasText) : []
        guard let lead = sending.first else { return (0, failed, []) }
        let ids = sending.map(\.candidate.id)

        guard spendThisMonth < document.settings.monthlySpendLimit else {
            throw StopScan(reason: "This month's spending limit is reached. Raise it in Settings to keep scanning.")
        }
        let takenOn = Day(date: lead.candidate.takenAt)
        let coordinates = sending.lazy.compactMap { photo -> (latitude: Double, longitude: Double)? in
            guard let latitude = photo.candidate.latitude, let longitude = photo.candidate.longitude else { return nil }
            return (latitude, longitude)
        }.first
        let context = PhotoContext(
            takenOn: takenOn, coordinates: coordinates, codesByPhoto: sending.map(\.codes), textByPhoto: sending.map(\.text)
        )
        let result: ExtractionResult
        do {
            let (answer, usage) = try await extractor.extract(jpegs: sending.map(\.jpeg), context: context, apiKey: apiKey)
            document.spend[FlyersEngine.monthKey(.today), default: 0] += usage.cost
            result = answer
        } catch let error as ExtractionError {
            switch error {
            case .keyRejected, .outOfCredit:
                throw StopScan(reason: error.description)
            case .temporary(let detail):
                for id in ids { record(id, status: .failed, error: detail) }
            case .permanent(let detail):
                for id in ids { record(id, status: .failed, error: detail, attempts: maxAttempts) }
            }
            return (0, failed + ids.count, [])
        }

        guard result.isEventFlyer else {
            for id in ids { record(id, status: .notAFlyer) }
            return (0, failed, [])
        }
        // Photos read together can show separate flyers. Each becomes its own flyer, with only
        // the photos that show it, so every event has the right picture.
        var added = 0
        var saved: [String] = []
        // Photos some flyer couldn't save a copy of, which must stay in your library.
        var unsaved: Set<String> = []
        var fingerprints = Set(document.events.map(\.fingerprint))
        for extracted in result.flyers {
            let numbers = Set(extracted.photosUsed.filter { (1...sending.count).contains($0) })
            // Without photo numbers, a lone flyer had them all. With several, the first is the best guess.
            let used = numbers.isEmpty
                ? (result.flyers.count == 1 ? sending : [sending[0]])
                : sending.enumerated().filter { numbers.contains($0.offset + 1) }.map(\.element)
            let main = used[0]
            let flyerID = UUID()
            var new = Ingest.events(
                from: result.only(extracted), flyerID: flyerID, takenOn: takenOn, today: .today,
                settings: document.settings, existingFingerprints: fingerprints
            )
            for index in new.indices { new[index].ownerDevice = deviceID }
            guard !new.isEmpty else { continue }
            fingerprints.formUnion(new.map(\.fingerprint))
            var thumbnailName: String?
            if let thumbnail = main.thumbnail {
                let name = "\(flyerID.uuidString).jpg"
                try? store.saveThumbnail(thumbnail, name: name)
                thumbnailName = name
            }
            let usedIDs = used.map(\.candidate.id)
            let files = savePhotos(used.map(\.original), flyerID: flyerID)
            if files == nil {
                unsaved.formUnion(usedIDs)
            } else if !isDrop {
                saved += usedIDs.filter { !saved.contains($0) }
            }
            document.flyers.append(Flyer(
                id: flyerID, assetID: main.candidate.id, takenAt: main.candidate.takenAt, title: extracted.flyerTitle,
                reason: result.reason, confidence: result.confidence, thumbnailFile: thumbnailName,
                assetIDs: usedIDs.count > 1 ? usedIDs : nil,
                latitude: coordinates?.latitude, longitude: coordinates?.longitude,
                photoFiles: files,
                photosInLibrary: isDrop ? false : nil
            ))
            document.events.append(contentsOf: new)
            added += new.count
        }
        // A photo only leaves your library once every flyer that shows it has its own copy.
        saved.removeAll(where: unsaved.contains)
        for id in ids { record(id, status: .extracted) }
        flushQueue()
        return (added, failed, saved)
    }
}

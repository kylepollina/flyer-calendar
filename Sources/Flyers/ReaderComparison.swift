import AppKit
import FlyersCore
import ImageIO

/// A developer check, not part of the app: reads a folder of sample photos with Apple Intelligence
/// and with Claude, and writes what each found side by side. It runs inside the signed app because
/// Private Cloud Compute needs the app's entitlement, which a command-line tool can't carry.
///
///     open -a Flyers --args --compare-readers <folder> <report file>
enum ReaderComparison {
    static func runIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--benchmark"), arguments.count > index + 1 {
            let output = URL(fileURLWithPath: arguments[index + 1])
            Task {
                let report = await benchmark()
                try? report.write(to: output, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return true
        }
        guard let index = arguments.firstIndex(of: "--compare-readers"), arguments.count > index + 2 else { return false }
        let folder = URL(fileURLWithPath: arguments[index + 1])
        let output = URL(fileURLWithPath: arguments[index + 2])
        Task {
            let report = await compare(folder: folder)
            try? report.write(to: output, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
        return true
    }

    private static func compare(folder: URL) async -> String {
        var lines = ["Apple Intelligence: \(AppleIntelligenceReader.status)"]
        let key = APIKeyStore.read() ?? ""
        let suffixes: Set<String> = ["jpg", "jpeg", "png", "heic"]
        let files = ((FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? [])
            .filter { suffixes.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
        let appleOnly = CommandLine.arguments.contains("--apple-only")
        let readers: [(String, EventExtracting, String)] = appleOnly
            ? [("Apple", AppleIntelligenceReader(model: .cloud), "")]
            : [("Apple", AppleIntelligenceReader(model: .cloud), ""), ("Claude", AnthropicClient(), key)]
        let raw = CommandLine.arguments.contains("--raw")
        let only = CommandLine.arguments.firstIndex(of: "--only").map { CommandLine.arguments[$0 + 1].split(separator: ",").map(String.init) }
        for url in files where only == nil || only!.contains(where: url.lastPathComponent.contains) {
            lines.append("\n## \(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)")
            guard let data = try? Data(contentsOf: url), let image = ImageTools.decode(data),
                  let jpeg = ImageTools.jpeg(image, maxEdge: 1568) else {
                lines.append("  couldn't read")
                continue
            }
            let codes = (try? ImageTools.detectCodes(image)) ?? []
            let takenOn = takenDay(url)
            let context = PhotoContext(takenOn: takenOn, coordinates: nil, codesByPhoto: [codes])
            for (name, reader, apiKey) in readers {
                let start = Date()
                do {
                    let (result, _) = try await reader.extract(jpegs: [jpeg], context: context, apiKey: apiKey)
                    let seconds = String(format: "%.1fs", Date().timeIntervalSince(start))
                    let events = Ingest.events(
                        from: result, flyerID: UUID(), takenOn: takenOn, today: takenOn,
                        settings: AppSettings(), existingFingerprints: []
                    )
                    lines.append("  \(name) (\(seconds)): flyer=\(result.isEventFlyer) \(events.count) events")
                    if raw {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                        encoder.keyEncodingStrategy = .convertToSnakeCase
                        if let json = try? encoder.encode(result), let text = String(data: json, encoding: .utf8) {
                            lines.append(text)
                        }
                    }
                    for event in events {
                        let when = [event.startDay?.iso, event.startTime, event.endDay?.iso, event.endTime].compactMap { $0 }.joined(separator: " ")
                        lines.append("    - \(event.name) | \(when) | \(event.rrule ?? "") | \(event.location ?? "no place")")
                    }
                } catch {
                    lines.append("  \(name): failed: \(error)")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func takenDay(_ url: URL) -> Day {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return .today }
        return Day(compact: text.replacingOccurrences(of: ":", with: "")) ?? .today
    }

    /// Reads every flyer saved in this Mac's library again with Apple Intelligence, and scores it
    /// against the events already there (read by Claude): how many were found on the right day, at
    /// the right time, and how many extra events it made up.
    private static func benchmark() async -> String {
        let store = DocumentStore(directory: DocumentStore.defaultDirectory)
        let document = store.load()
        let reader = AppleIntelligenceReader(model: .cloud)
        var lines: [String] = []
        var totals = (expected: 0, found: 0, timeRight: 0, nameClose: 0, extra: 0, failed: 0)
        for flyer in document.flyers {
            guard let files = flyer.photoFiles, !files.isEmpty else { continue }
            let expected = document.events.filter { $0.flyerID == flyer.id }
            let images = files.compactMap { try? Data(contentsOf: store.photoURL($0)) }.compactMap { ImageTools.decode($0) }
            let jpegs = images.compactMap { ImageTools.jpeg($0, maxEdge: 1568) }
            guard !jpegs.isEmpty else { continue }
            let takenOn = Day(date: flyer.takenAt)
            let context = PhotoContext(
                takenOn: takenOn, coordinates: flyer.latitude.flatMap { lat in flyer.longitude.map { (lat, $0) } },
                codesByPhoto: images.map { (try? ImageTools.detectCodes($0)) ?? [] },
                textByPhoto: images.map { (try? ImageTools.recognizeText($0)) ?? "" }
            )
            totals.expected += expected.count
            lines.append("\n## \(flyer.title ?? expected.first?.name ?? "?") (taken \(takenOn.iso))")
            let got: [FlyerEvent]
            do {
                let (result, _) = try await reader.extract(jpegs: jpegs, context: context, apiKey: "")
                got = Ingest.events(from: result, flyerID: flyer.id, takenOn: takenOn, today: takenOn, settings: AppSettings(), existingFingerprints: [])
            } catch {
                totals.failed += 1
                lines.append("  FAILED: \(error)")
                for event in expected { lines.append("  missed: \(describe(event))") }
                continue
            }
            var unused = got
            for event in expected {
                let index = unused.firstIndex { $0.startDay == event.startDay && $0.startTime == event.startTime }
                    ?? unused.firstIndex { $0.startDay == event.startDay }
                guard let index else {
                    lines.append("  missed: \(describe(event))")
                    continue
                }
                let match = unused.remove(at: index)
                totals.found += 1
                if match.startTime == event.startTime { totals.timeRight += 1 }
                let close = similarity(match.name, event.name) >= 0.5
                if close { totals.nameClose += 1 }
                lines.append("  \(match.startTime == event.startTime ? "ok" : "time?") \(close ? "" : "name? ")\(describe(event))  ->  \(describe(match))")
            }
            totals.extra += unused.count
            for event in unused { lines.append("  extra: \(describe(event))") }
        }
        let summary = [
            "Apple Intelligence: \(AppleIntelligenceReader.status)",
            "Events Claude found: \(totals.expected)",
            "Found on the right day: \(totals.found)",
            "  and at the right time: \(totals.timeRight)",
            "  with a similar name: \(totals.nameClose)",
            "Extra events: \(totals.extra)",
            "Flyers Apple couldn't read: \(totals.failed)",
        ]
        return (summary + lines).joined(separator: "\n") + "\n"
    }

    private static func describe(_ event: FlyerEvent) -> String {
        "\(event.name) [\([event.startDay?.iso, event.startTime].compactMap { $0 }.joined(separator: " "))\(event.rrule.map { " " + $0 } ?? "")]"
    }

    /// Shared words over all words, ignoring case and punctuation.
    private static func similarity(_ a: String, _ b: String) -> Double {
        func words(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let (x, y) = (words(a), words(b))
        guard !x.isEmpty || !y.isEmpty else { return 1 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }
}

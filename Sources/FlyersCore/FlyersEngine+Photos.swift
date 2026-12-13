import Foundation

// Flyers' own copies of flyer photos, and the originals in your Photos library.
extension FlyersEngine {
    /// Saves full-size copies, all or nothing, so a photo only leaves your library once its copy is safe.
    func savePhotos(_ originals: [Data], flyerID: UUID) -> [String]? {
        var names: [String] = []
        for (index, data) in originals.enumerated() {
            let name = "\(flyerID.uuidString)-\(index + 1)"
            do {
                try store.savePhoto(data, name: name)
                names.append(name)
            } catch {
                names.forEach(store.deletePhoto)
                return nil
            }
        }
        return names
    }

    /// Deletes photos from your library once their copies are saved here. Says nothing if you
    /// decline Photos' confirmation, since that's a choice, and tries again next time you ask.
    func removeFromLibrary(_ assetIDs: [String]) async {
        do {
            guard try await photos.delete(ids: assetIDs) else { return }
            let removed = Set(assetIDs)
            for index in document.flyers.indices where document.flyers[index].allAssetIDs.contains(where: removed.contains) {
                document.flyers[index].photosInLibrary = false
            }
            persist()
        } catch {
            alertMessage = "Couldn't remove flyer photos from Photos: \(error.localizedDescription)"
        }
    }

    /// Flyers whose photos are still only in your library, from before Flyers kept its own copies.
    public var flyersOnlyInLibrary: [Flyer] {
        document.flyers.filter { $0.photoFiles == nil && $0.mayBeInLibrary && $0.assetID != "demo" }
    }

    /// Copies photos only in your library into Flyers, without touching the library, so deleting
    /// them from Photos later never loses them. Returns how many flyers it saved photos for.
    @discardableResult
    public func cacheLibraryPhotos() async -> Int {
        var count = 0
        for flyer in flyersOnlyInLibrary where await copyIntoFlyers(flyer) {
            count += 1
        }
        persist()
        return count
    }

    /// Saves a flyer's photos here if they aren't already. False if they couldn't be read.
    func copyIntoFlyers(_ flyer: Flyer) async -> Bool {
        guard flyer.photoFiles == nil else { return true }
        var found: [(id: String, data: Data)] = []
        for id in flyer.allAssetIDs {
            if let data = try? await photos.imageData(id: id) { found.append((id, data)) }
        }
        guard let index = document.flyers.firstIndex(where: { $0.id == flyer.id }) else { return false }
        guard !found.isEmpty else {
            // Already gone from your library, so there's nothing left to copy.
            document.flyers[index].photosInLibrary = false
            return false
        }
        guard let files = savePhotos(found.map(\.data), flyerID: flyer.id) else { return false }
        // Photos already deleted from your library are dropped, keeping what's left.
        if found.count < flyer.allAssetIDs.count {
            let ids = found.map(\.id)
            document.flyers[index].assetID = ids[0]
            document.flyers[index].assetIDs = ids.count > 1 ? ids : nil
        }
        document.flyers[index].photoFiles = files
        return true
    }

    /// Removes one flyer's photos from your Photos library, keeping a copy here and all its events.
    public func removeFromLibrary(flyerID: UUID) async {
        guard let flyer = flyer(id: flyerID), flyer.mayBeInLibrary else { return }
        guard await copyIntoFlyers(flyer) else {
            persist()
            alertMessage = "Couldn't save a copy of the photo, so it was left in Photos."
            return
        }
        persist()
        await removeFromLibrary(flyer.allAssetIDs)
    }

    public var savedPhotoNames: [String] { document.flyers.flatMap { $0.photoFiles ?? [] } }

    /// Deletes the copies saved in Flyers. The small preview stays. Tests use it to stand in for
    /// flyers saved before Flyers kept its own copies.
    func deleteSavedPhotos(of flyerIDs: [UUID]) {
        let ids = Set(flyerIDs)
        for index in document.flyers.indices where ids.contains(document.flyers[index].id) {
            document.flyers[index].photoFiles?.forEach(store.deletePhoto)
            document.flyers[index].photoFiles = nil
        }
        persist()
    }

    /// Deletes flyers' photos everywhere: the copies here and, if still there, the originals in Photos.
    public func deletePhotos(of flyerIDs: [UUID]) async {
        let ids = Set(flyerIDs)
        let inLibrary = document.flyers.filter { ids.contains($0.id) && $0.mayBeInLibrary }.flatMap(\.allAssetIDs)
        if !inLibrary.isEmpty {
            do {
                // Declining in Photos keeps everything, including the copy here.
                guard try await photos.delete(ids: inLibrary) else { return }
            } catch {
                alertMessage = "Couldn't delete the photo from Photos: \(error.localizedDescription)"
                return
            }
        }
        for index in document.flyers.indices where ids.contains(document.flyers[index].id) {
            document.flyers[index].photosInLibrary = false
        }
        deleteSavedPhotos(of: flyerIDs)
    }

    func record(
        _ id: String, status: PhotoStatus, error: String? = nil, attempts: Int? = nil, claimedBy: String? = nil
    ) {
        let previous = document.photos[id]?.attempts ?? 0
        document.photos[id] = PhotoRecord(
            status: status, attempts: attempts ?? previous + 1, lastError: error, processedAt: Date(),
            cloudID: cloudIDs[id] ?? document.photos[id]?.cloudID, claimedBy: claimedBy
        )
        persist()
    }
}

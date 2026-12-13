import FlyersCore
import SwiftUI

/// Flyers' small previews, read from disk once and kept. Rows and backdrops ask for the same ones
/// many times while scrolling or redrawing. Shared by the Mac and iPhone apps.
@MainActor
final class Thumbnails {
    private let directory: URL
    private var cache: [String: PlatformImage] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    func image(for flyer: Flyer?) -> PlatformImage? {
        guard let name = flyer?.thumbnailFile else { return nil }
        if let cached = cache[name] { return cached }
        let image = PlatformImage(contentsOfFile: directory.appendingPathComponent(name).path)
        cache[name] = image
        return image
    }
}

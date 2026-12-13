import CoreImage
import SwiftUI

// Shared by the Mac and iPhone apps. Liquid Glass needs macOS 26 or iOS 26, and the apps still run
// on macOS 15 and iOS 18, where these fall back to materials and the standard button styles.

#if canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage

extension Image {
    init(platformImage: NSImage) { self.init(nsImage: platformImage) }
}

extension Color {
    /// The plain background behind the app's pages.
    static var appBackground: Color { Color(nsColor: .windowBackgroundColor) }
}
#else
import UIKit
typealias PlatformImage = UIImage

extension Image {
    init(platformImage: UIImage) { self.init(uiImage: platformImage) }
}

extension Color {
    /// The plain background behind the app's pages.
    static var appBackground: Color { Color(uiColor: .systemBackground) }
}
#endif

extension View {
    /// A glass surface behind this view.
    @ViewBuilder func glassSurface<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}

/// Lets neighboring glass shapes blend into each other.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

/// A rounded glass card for a group of related content.
struct GlassCard<Content: View>: View {
    var tint: Color?
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(in: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: tint)
    }
}

/// The flyer's own colors, blurred behind the detail pane, so each event has its own look
/// and the glass on top has something to refract.
struct FlyerBackdrop: View {
    let image: PlatformImage?

    var body: some View {
        ZStack {
            Color.appBackground
            if let image {
                // Blurred once, small, and scaled up, rather than blurring the full-size picture on
                // every frame: resizing the pane, like opening the sidebar, stays smooth.
                Color.clear
                    .overlay {
                        Image(platformImage: BlurredBackdrop.image(for: image) ?? image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .opacity(0.6)
                    }
                    .clipped()
                LinearGradient(
                    colors: [.clear, Color.appBackground.opacity(0.75)],
                    startPoint: .top, endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A flyer's picture shrunk, blurred and made more colorful, once per picture. Scaled up, it looks
/// like a large blur of the original but costs nothing to draw.
enum BlurredBackdrop {
    private static let cache = NSCache<PlatformImage, PlatformImage>()
    private static let context = CIContext()

    static func image(for source: PlatformImage) -> PlatformImage? {
        if let cached = cache.object(forKey: source) { return cached }
        #if canImport(AppKit)
        guard let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #else
        guard let cgImage = source.cgImage else { return nil }
        #endif
        let input = CIImage(cgImage: cgImage)
        // About 64 points across: a blur this size on that is like 70 on the full pane.
        let scale = 64 / max(input.extent.width, input.extent.height)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let output = small
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 5])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5])
            .cropped(to: small.extent)
        guard let blurred = context.createCGImage(output, from: small.extent) else { return nil }
        #if canImport(AppKit)
        let image = NSImage(cgImage: blurred, size: NSSize(width: blurred.width, height: blurred.height))
        #else
        let image = UIImage(cgImage: blurred)
        #endif
        cache.setObject(image, forKey: source)
        return image
    }
}

/// A soft wash of color behind first-run setup.
struct SetupBackdrop: View {
    var body: some View {
        ZStack {
            Color.appBackground
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.6, 0.4], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    .orange, .pink, .purple,
                    .pink, .purple, .blue,
                    .purple, .blue, .teal,
                ]
            )
            .opacity(0.25)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension VerticalAlignment {
    private enum FactCenter: AlignmentID {
        static func defaultValue(in dimensions: ViewDimensions) -> CGFloat { dimensions[VerticalAlignment.center] }
    }

    /// The middle of a fact's label and the first line of its value, which its icon centers on.
    /// Shared by the Mac and iPhone event pages.
    static let factCenter = VerticalAlignment(FactCenter.self)
}

/// A fact's small label, carrying the center the icon lines up with: halfway down the label and
/// the value's first line, whose height follows the text size.
struct FactLabel: View {
    let text: String
    let spacing: CGFloat
    /// One line of regular text: 13-point text on the Mac, 17-point on the iPhone.
    #if os(macOS)
    @ScaledMetric(relativeTo: .body) private var firstLine: CGFloat = 16
    #else
    @ScaledMetric(relativeTo: .body) private var firstLine: CGFloat = 22
    #endif

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .alignmentGuide(.factCenter) { label in (label.height + spacing + firstLine) / 2 }
    }
}

/// One labeled line in an event's card, its icon centered on the label and the first line of the
/// value together. Shared by the Mac and iPhone event pages.
struct FactRow<Value: View>: View {
    let symbol: String
    let label: String
    @ViewBuilder let value: () -> Value

    #if os(macOS)
    private let iconWidth: CGFloat = 20
    #else
    private let iconWidth: CGFloat = 22
    #endif

    var body: some View {
        HStack(alignment: .factCenter, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                FactLabel(text: label, spacing: 2)
                value()
            }
            Spacer(minLength: 0)
        }
    }
}

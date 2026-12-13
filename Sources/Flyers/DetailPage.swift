import AppKit
import FlyersCore
import SwiftUI

/// The scrolling page behind an event or a schedule, tinted by its flyer.
struct DetailPage<Content: View>: View {
    let thumbnail: NSImage?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16, content: content)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                // Leaves room to scroll past a floating notice.
                .padding(.bottom, 72)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background { FlyerBackdrop(image: thumbnail) }
    }
}

/// The flyer itself, like a print on the page.
struct FlyerPoster: View {
    let image: NSImage

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: 190, maxHeight: 260)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18))
            }
            .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }
}

/// One labeled line in an event's card.
struct FactRow<Value: View>: View {
    let symbol: String
    let label: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        // The icon centers on the label and the first line of the value together.
        HStack(alignment: .factCenter, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                FactLabel(text: label, spacing: 2)
                value()
            }
            Spacer(minLength: 0)
        }
    }
}

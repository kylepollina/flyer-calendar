import AppKit
import FlyersCore
import SwiftUI

/// A floating message with its actions. With no symbol it shows a spinner.
struct Notice<Actions: View>: View {
    var systemImage: String?
    let text: String
    let tint: Color
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(tint)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text).font(.callout).lineLimit(2)
            Spacer(minLength: 8)
            actions()
                .buttonStyle(.borderless)
                .fontWeight(.medium)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Shown while images are dragged over the window.
struct DropTargetOverlay: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.35))
            VStack(spacing: 10) {
                Image(systemName: "photo.badge.plus").font(.system(size: 44))
                Text("Drop photos to scan").font(.title2.weight(.semibold))
                Text("Screenshots taken within a couple of minutes of each other are read together.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(32)
            .glassSurface(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .padding(8)
        }
        .allowsHitTesting(false)
    }
}

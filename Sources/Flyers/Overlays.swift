import AppKit
import FlyersCore
import SwiftUI

/// Messages that float over the bottom of the detail pane: scan progress, a paused scan, Undo after
/// a delete, problems, and what a drop or a link found. They float, so nothing jumps when one comes
/// or goes.
struct NoticeStack: View {
    @ObservedObject var engine: FlyersEngine
    /// What happened with a Calendar link or a drop, set by the main window.
    @Binding var linkMessage: String?

    var body: some View {
        GlassGroup(spacing: 8) {
            VStack(spacing: 8) {
                if let linkMessage {
                    Notice(systemImage: "link", text: linkMessage, tint: .secondary) {
                        Button("Dismiss") { self.linkMessage = nil }
                    }
                }
                if let summary = engine.dropSummary {
                    Notice(systemImage: "photo.badge.checkmark", text: summary, tint: .secondary) {
                        Button("Dismiss") { engine.clearDropSummary() }
                    }
                }
                if let message = engine.alertMessage {
                    Notice(systemImage: "exclamationmark.triangle.fill", text: message, tint: .orange) {
                        Button("Dismiss") { engine.clearAlert() }
                    }
                }
                if let progress = engine.scanProgress {
                    let waiting = engine.queuedDrops
                    Notice(text: waiting == 0 ? progress : "\(progress) · \(waiting) more \(waiting == 1 ? "drop" : "drops") waiting", tint: .secondary) {
                        Button("Stop") { engine.stopScan() }.disabled(engine.isStopping)
                    }
                }
                if engine.isPaused && !engine.isScanning {
                    Notice(systemImage: "pause.circle.fill", text: "Scanning is paused", tint: .secondary) {
                        Button("Resume") { Task { await engine.scan() } }
                    }
                }
                if !engine.lastDeletedIDs.isEmpty {
                    let count = engine.lastDeletedIDs.count
                    Notice(systemImage: "trash", text: count == 1 ? "Event deleted" : "\(count) events deleted", tint: .secondary) {
                        Button("Undo") { engine.undoDelete() }
                        Button("Dismiss") { engine.dismissUndo() }
                    }
                }
            }
        }
        .frame(maxWidth: 480)
        .padding(16)
        .animation(.snappy, value: key)
    }

    /// Changes whenever a notice appears or goes away, which drives the animation.
    private var key: String {
        [
            linkMessage, engine.dropSummary, engine.alertMessage, engine.scanProgress,
            engine.isPaused && !engine.isScanning ? "paused" : nil,
            engine.lastDeletedIDs.isEmpty ? nil : "\(engine.lastDeletedIDs.count)",
        ]
        .map { $0 == nil ? "-" : "+" }
        .joined()
    }
}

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

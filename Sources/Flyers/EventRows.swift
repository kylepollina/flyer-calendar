import AppKit
import FlyersCore
import SwiftUI

enum ListTab: String, CaseIterable, Identifiable {
    case upcoming = "Upcoming"
    case past = "Past"
    var id: String { rawValue }
}

/// Switches lists with a row of glass buttons, like the tab bar on iPhone. The chosen one sits
/// in a lighter pill that slides between them.
struct GlassTabs: View {
    let items: [(tab: ListTab, symbol: String)]
    @Binding var selection: ListTab
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.tab) { item in
                let isSelected = item.tab == selection
                Button { selection = item.tab } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                        Text(item.tab.rawValue).font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(.primary.opacity(0.1))
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .glassSurface(in: Capsule())
        .animation(.snappy, value: selection)
    }
}

/// Rows only mark what needs attention. Most events are on the calendar, so a mark
/// on each one would just be noise.
enum RowStatus {
    case review
    case waiting

    init?(_ state: EventState) {
        switch state {
        case .needsReview: self = .review
        case .queued: self = .waiting
        default: return nil
        }
    }
}

struct RowLabel: View {
    let title: String
    let subtitle: String
    let detail: String?
    let thumbnail: NSImage?
    let repeats: Bool
    let status: RowStatus?
    var showsThumbnail = true
    var isHearted = false

    var body: some View {
        HStack(spacing: 12) {
            if showsThumbnail {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: 42, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold).lineLimit(1)
                HStack(spacing: 4) {
                    if repeats {
                        Image(systemName: "repeat").imageScale(.small).accessibilityLabel("Repeats")
                    }
                    Text(subtitle).lineLimit(1)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if isHearted {
                Image(systemName: "heart.fill").foregroundStyle(.pink).accessibilityLabel("Hearted")
            }
            switch status {
            case .review:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .help("Needs a second look")
                    .accessibilityLabel("Needs review")
            case .waiting:
                Image(systemName: "clock")
                    .foregroundStyle(.secondary)
                    .help("Waiting for a calendar")
                    .accessibilityLabel("Waiting for a calendar")
            case nil:
                EmptyView()
            }
        }
        .padding(.vertical, 3)
    }
}

struct EmptyList: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(message))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

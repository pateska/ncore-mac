import NCoreKit
import SwiftUI

struct BadgeRow: View {
    @Environment(\.rowScale) private var scale
    let badges: [Badge]

    var body: some View {
        FlowLayout(spacing: 4 * scale, lineSpacing: 4 * scale) {
            ForEach(badges, id: \.self) { BadgeView(badge: $0) }
        }
    }
}

private struct BadgeView: View {
    @Environment(\.rowScale) private var scale
    let badge: Badge

    var body: some View {
        switch badge.kind {
        case .hungarian:
            Text("🇭🇺").font(.system(size: 12 * scale)).help(badge.text).accessibilityLabel(badge.text)
        case .foreign:
            Image(systemName: "globe").font(.system(size: 12 * scale)).foregroundStyle(.secondary)
                .help(badge.text).accessibilityLabel(badge.text)
        default:
            label.font(.system(size: 10 * scale, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 6 * scale).padding(.vertical, 2 * scale)
                .foregroundStyle(color)
                .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 4 * scale))
                .accessibilityElement(children: .ignore).accessibilityLabel(badge.text)
        }
    }

    @ViewBuilder private var label: some View {
        if badge.text == "Apple TV+" {
            HStack(spacing: 2) { Image(systemName: "apple.logo"); Text("TV+") }
        } else {
            Text(badge.text)
        }
    }

    private var color: Color {
        switch badge.kind {
        case .resolution: .blue
        case .hdr: .purple
        case .source: .teal
        case .disc: .indigo
        case .audio: .orange
        case .service: serviceColor
        case .hungarian, .foreign, .episode: .secondary
        }
    }

    private var serviceColor: Color {
        switch badge.text {
        case "Netflix": .red
        case "Amazon": .cyan
        case "Hulu": .green
        case "Apple TV+": .primary
        default: .blue
        }
    }
}

/// Balról jobbra tölt, és új sort kezd, ha elfogy a hely.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.midY),
                       anchor: .leading, proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rowHeight = sizes.map(\.height).max() ?? 0
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, maxX: CGFloat = 0
        for size in sizes {
            // A fél pontos ráhagyás a kerekítési hibák miatti felesleges tördelést előzi meg.
            if x > 0, x + size.width > width + 0.5 { x = 0; y += rowHeight + lineSpacing }
            frames.append(CGRect(x: x, y: y, width: size.width, height: rowHeight))
            maxX = max(maxX, x + size.width)
            x += size.width + spacing
        }
        return (CGSize(width: maxX, height: frames.isEmpty ? 0 : y + rowHeight), frames)
    }
}

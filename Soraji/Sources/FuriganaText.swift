import SwiftUI

/// Renders Japanese text with furigana (reading) above kanji.
/// Uses a custom FlowLayout for natural line wrapping with bottom-aligned tokens.
struct FuriganaText: View {
    let tokens: [Token]

    var body: some View {
        FlowLayout(spacing: 0, lineSpacing: 6) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                TokenView(token: token)
            }
        }
    }
}

// MARK: - Token view

private struct TokenView: View {
    let token: Token

    var body: some View {
        if let reading = token.reading {
            VStack(spacing: 1) {
                Text(reading)
                    .font(.system(size: Theme.bodySize * Theme.rubyScale))
                    .foregroundStyle(.tertiary)
                Text(token.surface)
                    .font(.system(size: Theme.bodySize))
            }
        } else {
            Text(token.surface)
                .font(.system(size: Theme.bodySize))
        }
    }
}

// MARK: - Flow layout

/// A layout that wraps children horizontally, bottom-aligning each row.
struct FlowLayout: Layout {
    var spacing: CGFloat = 0
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = computeRows(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(CGFloat(0)) { total, row in
            total + row.height + (total > 0 ? lineSpacing : 0)
        }
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(width, proposal.width ?? .infinity), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY

        for row in rows {
            var x = bounds.minX
            for item in row.items {
                // Bottom-align within the row
                let yOffset = row.height - item.size.height
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + yOffset),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    // MARK: - Row computation

    private struct RowItem {
        let index: Int
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var height: CGFloat = 0
        var width: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        var currentWidth: CGFloat = 0

        for (i, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)

            if !rows[rows.count - 1].items.isEmpty && currentWidth + size.width > maxWidth {
                rows.append(Row())
                currentWidth = 0
            }

            rows[rows.count - 1].items.append(RowItem(index: i, size: size))
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            currentWidth += size.width + spacing
            rows[rows.count - 1].width = currentWidth
        }

        return rows.filter { !$0.items.isEmpty }
    }
}

import SwiftUI

// MARK: - Chinese + Pinyin + Vietnamese Subtitles (Models of /api/subtitle-dual)

/// One word of a Chinese line. `g`: 1 = never separated from the cell before it, 2 = never from the one after it.
struct DualSubCell: Codable, Hashable {
    let t: String
    var p: String? = nil
    var g: Int? = nil

    var isPause: Bool { t == " " }
    var gluedToPrevious: Bool { ((g ?? 0) & 1) != 0 }
    var gluedToNext: Bool { ((g ?? 0) & 2) != 0 }
}

/// One moment on the common timeline: a list of Chinese lines (one per speaker) and the Vietnamese text.
struct DualSubCue: Codable, Hashable {
    let s: Double
    let e: Double
    var zh: [[DualSubCell]]? = nil
    var vi: String? = nil

    /// Shown while the subtitle style is being adjusted and nobody is talking.
    static let sample = DualSubCue(
        s: 0,
        e: 0,
        zh: [[
            DualSubCell(t: "你好", p: "nǐhǎo"),
            DualSubCell(t: "，", g: 1),
            DualSubCell(t: "我们", p: "wǒmen"),
            DualSubCell(t: "一起", p: "yìqǐ"),
            DualSubCell(t: "学", p: "xué"),
            DualSubCell(t: "中文", p: "Zhōngwén"),
            DualSubCell(t: "吧", p: "ba")
        ]],
        vi: "Xin chào, chúng ta cùng học tiếng Trung nhé"
    )
}

struct DualSubResponse: Decodable {
    let ok: Bool
    let complete: Bool?
    let cues: [DualSubCue]?
    let windowStart: Double?
    let windowEnd: Double?
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case ok, complete, cues, reason
        case windowStart = "window_start"
        case windowEnd = "window_end"
    }
}

enum DualSubTimeline {
    /// Cues are sorted and never overlap.
    static func cue(in cues: [DualSubCue], at time: Double) -> DualSubCue? {
        guard !cues.isEmpty, time.isFinite else { return nil }
        var lo = 0
        var hi = cues.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if cues[mid].s <= time {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        guard lo > 0, time < cues[lo - 1].e else { return nil }
        return cues[lo - 1]
    }
}

// MARK: - Line Breaking

/// Splits the words of one speaker into rows: as few rows as possible, evenly filled, divided at pauses first.
enum DualLineBreaker {
    struct Item {
        var width: CGFloat
        var isPause: Bool = false
        var gluedToPrevious: Bool = false
        var gluedToNext: Bool = false
    }

    static func gap(between a: Item, and b: Item, wordGap: CGFloat) -> CGFloat {
        if a.isPause || b.isPause || b.gluedToPrevious || a.gluedToNext { return 0 }
        return wordGap
    }

    /// The row without the pauses at its two ends.
    static func trimmed(_ row: Range<Int>, _ items: [Item]) -> Range<Int> {
        var a = row.lowerBound
        var b = row.upperBound
        while a < b, items[a].isPause { a += 1 }
        while b > a, items[b - 1].isPause { b -= 1 }
        return a..<b
    }

    static func width(of row: Range<Int>, _ items: [Item], wordGap: CGFloat) -> CGFloat {
        let r = trimmed(row, items)
        var w: CGFloat = 0
        for i in r {
            w += items[i].width
            if i + 1 < r.upperBound { w += gap(between: items[i], and: items[i + 1], wordGap: wordGap) }
        }
        return w
    }

    static func rows(_ items: [Item], maxWidth: CGFloat, wordGap: CGFloat) -> [Range<Int>] {
        let n = items.count
        guard n > 0 else { return [] }
        if width(of: 0..<n, items, wordGap: wordGap) <= maxWidth {
            let only = trimmed(0..<n, items)
            return only.isEmpty ? [] : [only]
        }

        var rowCount = [Int](repeating: Int.max, count: n + 1)
        var cost = [CGFloat](repeating: 0, count: n + 1)
        var from = [Int](repeating: 0, count: n + 1)
        rowCount[0] = 0
        for end in 1...n {
            if end < n {
                let before = items[end - 1]
                let after = items[end]
                if before.isPause || before.gluedToNext || after.gluedToPrevious { continue }
            }
            for start in 0..<end where rowCount[start] != Int.max {
                let w = width(of: start..<end, items, wordGap: wordGap)
                // a single word wider than the screen is the only reason to accept an overfull row
                let r = rowCount[start] + (w > maxWidth ? 100 : 1)
                let slack = max(0, maxWidth - w) / maxWidth
                var c = cost[start] + slack * slack
                if end < n, !items[end].isPause, !items[end - 1].gluedToPrevious { c += 0.15 }
                if r < rowCount[end] || (r == rowCount[end] && c < cost[end]) {
                    rowCount[end] = r
                    cost[end] = c
                    from[end] = start
                }
            }
        }

        var result: [Range<Int>] = []
        var end = n
        while end > 0 {
            let start = from[end]
            let row = trimmed(start..<end, items)
            if !row.isEmpty { result.append(row) }
            end = start
        }
        return result.reversed()
    }

    /// Breaks a long Vietnamese line near its middle, so that no single word is left alone on the last row.
    static func balanced(_ text: String, limit: Int) -> String {
        var out: [String] = []
        for line in text.split(separator: "\n") {
            let parts = (line.count + limit - 1) / max(1, limit)
            guard parts > 1 else {
                out.append(String(line))
                continue
            }
            let target = Double(line.count) / Double(parts)
            var row = ""
            var finished = 0
            for word in line.split(separator: " ") {
                let longer = row.isEmpty ? String(word) : "\(row) \(word)"
                let overshoot = Double(longer.count) - target
                let missing = target - Double(row.count)
                if !row.isEmpty, finished < parts - 1, overshoot > missing {
                    out.append(row)
                    finished += 1
                    row = String(word)
                } else {
                    row = longer
                }
            }
            if !row.isEmpty { out.append(row) }
        }
        return out.joined(separator: "\n")
    }
}

// MARK: - Word Columns

private struct DualCellKey: LayoutValueKey {
    static let defaultValue = DualSubCell(t: "")
}

/// Centred rows of word columns (Chinese characters with their pinyin directly below).
private struct DualWordRows: Layout {
    let wordGap: CGFloat
    let rowGap: CGFloat

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    private func items(_ subviews: Subviews, _ sizes: [CGSize]) -> [DualLineBreaker.Item] {
        var result: [DualLineBreaker.Item] = []
        for i in subviews.indices {
            let cell = subviews[i][DualCellKey.self]
            result.append(DualLineBreaker.Item(
                width: sizes[i].width,
                isPause: cell.isPause,
                gluedToPrevious: cell.gluedToPrevious,
                gluedToNext: cell.gluedToNext
            ))
        }
        return result
    }

    private func usableWidth(_ proposal: ProposedViewSize) -> CGFloat {
        let w = proposal.width ?? 1680
        return w.isFinite && w > 1 ? w : 1680
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let cells = items(subviews, cache)
        let rows = DualLineBreaker.rows(cells, maxWidth: usableWidth(proposal), wordGap: wordGap)
        guard !rows.isEmpty else { return .zero }
        let width = rows.map { DualLineBreaker.width(of: $0, cells, wordGap: wordGap) }.max() ?? 0
        let rowHeight = cache.map(\.height).max() ?? 0
        return CGSize(width: width, height: CGFloat(rows.count) * rowHeight + CGFloat(rows.count - 1) * rowGap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        let cells = items(subviews, cache)
        let rows = DualLineBreaker.rows(cells, maxWidth: max(bounds.width + 0.5, 1), wordGap: wordGap)
        let rowHeight = cache.map(\.height).max() ?? 0
        var y = bounds.minY
        for row in rows {
            var x = bounds.midX - DualLineBreaker.width(of: row, cells, wordGap: wordGap) / 2
            for i in row {
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(cache[i]))
                x += cache[i].width
                if i + 1 < row.upperBound {
                    x += DualLineBreaker.gap(between: cells[i], and: cells[i + 1], wordGap: wordGap)
                }
            }
            y += rowHeight + rowGap
        }
    }
}

private struct DualCellView: View {
    let cell: DualSubCell
    let hanziSize: CGFloat
    let pinyinSize: CGFloat
    let color: Color

    var body: some View {
        if cell.isPause {
            Color.clear.frame(width: hanziSize * 0.55, height: 1)
        } else {
            VStack(spacing: 0) {
                Text(cell.t)
                    .font(.custom("PingFangSC-Semibold", fixedSize: hanziSize))
                    .foregroundColor(color)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: hanziSize * 1.14)
                Text(cell.p ?? " ")
                    .font(.system(size: pinyinSize, weight: .semibold))
                    .foregroundColor(DualSubtitleOverlayView.pinyinColor)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: pinyinSize * 1.2)
            }
        }
    }
}

// MARK: - Overlay

/// Chinese words on top, the pinyin of every word right below it, the Vietnamese line at the bottom. Position, size,
/// colour, background and outline follow the viewer's subtitle settings.
struct DualSubtitleOverlayView: View {
    let cue: DualSubCue
    let style: SubtitleStylePrefs
    let hudLiftPct: Double

    static let pinyinColor = Color(red: 125.0 / 255.0, green: 211.0 / 255.0, blue: 252.0 / 255.0)
    private static let sideMargin: CGFloat = 120
    private static let rowWidth: CGFloat = 1680

    private var scale: CGFloat {
        let wanted = CGFloat(max(0.6, min(2.2, style.scale)))
        // two speakers or very long lines: a little smaller instead of covering a third of the picture
        var height: CGFloat = 0
        for line in cue.zh ?? [] {
            let chars = line.reduce(0) { $0 + $1.t.count }
            height += (CGFloat(chars) * 62 * wanted / Self.rowWidth).rounded(.up) * 91
        }
        for line in (cue.vi ?? "").split(separator: "\n") {
            height += (CGFloat(line.count) * 21 * wanted / Self.rowWidth).rounded(.up) * 48
        }
        let needed = height * wanted
        let limit: CGFloat = 350
        return needed > limit ? wanted * max(0.72, (limit / needed).squareRoot()) : wanted
    }

    private var bottomPadding: CGFloat {
        let effectivePct = max(0.0, max(style.posPct, hudLiftPct))
        return CGFloat(24.0 + effectivePct * 9.5)
    }

    var body: some View {
        let k = scale
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            textBlock(k)
                .compositingGroup()
                .shadow(
                    color: style.edgeStyle == "none" ? .clear : Color.black.opacity(0.92),
                    radius: style.edgeStyle == "outline" ? 3 : 6,
                    x: 0,
                    y: style.edgeStyle == "shadow" ? 3 : 1
                )
                .shadow(
                    color: style.edgeStyle == "outline" ? Color.black.opacity(0.95) : .clear,
                    radius: 1.5,
                    x: 0,
                    y: 0
                )
                .padding(.horizontal, style.bgOpacity > 0.02 ? 26 : 0)
                .padding(.vertical, style.bgOpacity > 0.02 ? 12 : 4)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.black.opacity(max(0.0, min(0.92, style.bgOpacity))))
                )
                .padding(.horizontal, Self.sideMargin - (style.bgOpacity > 0.02 ? 26 : 0))
                .padding(.bottom, bottomPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private func textBlock(_ k: CGFloat) -> some View {
        let textColor = Color(cssHex: style.colorHex)
        let viSize = 40 * k
        let viLimit = max(24, Int(Self.rowWidth / (viSize * 0.56)))
        return VStack(spacing: 5 * k) {
            ForEach(Array((cue.zh ?? []).enumerated()), id: \.offset) { _, line in
                DualWordRows(wordGap: 10 * k, rowGap: 4 * k) {
                    ForEach(Array(line.enumerated()), id: \.offset) { _, cell in
                        DualCellView(cell: cell, hanziSize: 50 * k, pinyinSize: 27 * k, color: textColor)
                            .layoutValue(key: DualCellKey.self, value: cell)
                    }
                }
            }
            if let vi = cue.vi, !vi.isEmpty {
                Text(DualLineBreaker.balanced(vi, limit: viLimit))
                    .font(.system(size: viSize, weight: .semibold))
                    .foregroundColor(textColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(0.94) // Calm HDR anti-glare luminance, like the single-language subtitle
    }
}

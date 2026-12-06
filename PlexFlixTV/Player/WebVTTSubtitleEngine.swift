import Foundation
import SwiftUI

// MARK: - Lightweight WebVTT Cue Model & Parser (For Apple Native AVPlayer Subtitles)

struct VTTCue: Equatable {
    let startSec: Double
    let endSec: Double
    let text: String
}

enum WebVTTParser {
    static func parse(_ rawText: String) -> [VTTCue] {
        let normalized = rawText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [VTTCue] = []
        cues.reserveCapacity(blocks.count)

        for block in blocks {
            let lines = block
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard !lines.isEmpty else { continue }

            // Find the timing line containing "-->"
            guard let timeIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeLine = lines[timeIdx]
            guard let (startSec, endSec) = parseTimeRange(timeLine), endSec > startSec else { continue }

            let payloadLines = lines[(timeIdx + 1)...].filter { !$0.isEmpty }
            guard !payloadLines.isEmpty else { continue }

            let cleaned = cleanCueText(payloadLines.joined(separator: "\n"))
            if !cleaned.isEmpty {
                cues.append(VTTCue(startSec: startSec, endSec: endSec, text: cleaned))
            }
        }

        cues.sort { a, b in
            if a.startSec != b.startSec { return a.startSec < b.startSec }
            return a.endSec < b.endSec
        }
        return cues
    }

    static func activeText(in cues: [VTTCue], at timeSec: Double) -> String? {
        guard !cues.isEmpty, timeSec.isFinite else { return nil }

        // Binary search for the first cue with startSec > timeSec
        var lo = 0
        var hi = cues.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if cues[mid].startSec <= timeSec {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        // Scan backward across recent overlapping cues (handles dual-speaker / simultaneous lines cleanly)
        let scanStart = max(0, lo - 8)
        var matches: [String] = []
        for idx in scanStart..<lo {
            let c = cues[idx]
            if c.startSec <= timeSec && timeSec <= c.endSec {
                if !matches.contains(c.text) {
                    matches.append(c.text)
                }
            }
        }
        return matches.isEmpty ? nil : matches.joined(separator: "\n")
    }

    private static func parseTimeRange(_ line: String) -> (Double, Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count >= 2 else { return nil }
        let lhs = parts[0].trimmingCharacters(in: .whitespaces)
        let rhsToken = parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        guard let s = parseTimestamp(lhs), let e = parseTimestamp(rhsToken) else { return nil }
        return (s, e)
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let token = raw.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        let comps = token.split(separator: ":")
        if comps.count == 3 {
            guard let h = Double(comps[0]), let m = Double(comps[1]), let s = Double(comps[2]) else { return nil }
            return h * 3600.0 + m * 60.0 + s
        } else if comps.count == 2 {
            guard let m = Double(comps[0]), let s = Double(comps[1]) else { return nil }
            return m * 60.0 + s
        }
        return nil
    }

    private static func cleanCueText(_ raw: String) -> String {
        var s = raw
        // Strip VTT/HTML tags (<c>, <i>, <b>, <00:01:02.000>, etc.) and ASS overrides ({\an8})
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\{[^}]+\\}", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "&amp;", with: "&")
        s = s.replacingOccurrences(of: "&lt;", with: "<")
        s = s.replacingOccurrences(of: "&gt;", with: ">")
        s = s.replacingOccurrences(of: "&quot;", with: "\"")
        s = s.replacingOccurrences(of: "&#39;", with: "'")
        s = s.replacingOccurrences(of: "&nbsp;", with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - SwiftUI Cinema Subtitle Renderer (Identical Style & HDR Anti-Glare to MPV)

struct CinemaSubtitleOverlayView: View {
    let text: String
    let style: SubtitleStylePrefs
    let hudLiftPct: Double

    private var fontSize: CGFloat {
        let clampedScale = max(0.6, min(2.2, style.scale))
        return CGFloat(44.0 * clampedScale)
    }

    private var bottomPadding: CGFloat {
        let effectivePct = max(0.0, max(style.posPct, hudLiftPct))
        return CGFloat(24.0 + effectivePct * 9.5)
    }

    private var textColor: Color {
        Color(cssHex: style.colorHex).opacity(0.92) // Calm HDR anti-glare luminance
    }

    var body: some View {
        VStack {
            Spacer()
            Text(text)
                .font(.system(size: fontSize, weight: .semibold, design: .default))
                .foregroundColor(textColor)
                .multilineTextAlignment(.center)
                .lineSpacing(6)
                .padding(.horizontal, style.bgOpacity > 0.02 ? 24 : 12)
                .padding(.vertical, style.bgOpacity > 0.02 ? 12 : 4)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(max(0.0, min(0.92, style.bgOpacity))))
                )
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
                .padding(.horizontal, 120)
                .padding(.bottom, bottomPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

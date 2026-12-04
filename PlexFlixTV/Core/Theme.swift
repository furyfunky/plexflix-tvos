import SwiftUI

enum PFTheme {
    // Core dark cinema palette matching PlexFlix Web & Android TV
    static let bg = Color(hex: 0x090B10)
    static let bgHero = Color(hex: 0x0D1018)
    static let bgElevated = Color(hex: 0x121622)
    static let bgCard = Color(hex: 0x161B2A)
    static let bgModal = Color(hex: 0x111521)
    static let bgControl = Color(hex: 0x141926)
    static let bgInput = Color(hex: 0x0C101A)
    static let bgTerminal = Color(hex: 0x090C14)

    // Text
    static let textPrimary = Color(hex: 0xF5F7FB)
    static let textSecondary = Color(hex: 0xCBD5E1)
    static let textMuted = Color(hex: 0x9AA5BE)
    static let textDim = Color(hex: 0x64748B)

    // Borders
    static let border = Color.white.opacity(0.10)
    static let borderStrong = Color.white.opacity(0.24)

    // Accents
    static let accent = Color(hex: 0xE50914)        // Netflix Red
    static let accentHover = Color(hex: 0xFF1E2B)
    static let gold = Color(hex: 0xF5C518)          // 4K / IMDb rating
    static let plex = Color(hex: 0xE5A00D)          // Plex Amber / Watchlist
    static let green = Color(hex: 0x22C55E)         // Available / Ready / Done
    static let greenSolid = Color(hex: 0x16A34A)
    static let amber = Color(hex: 0xF59E0B)         // Missing / Busy / Warning
    static let nas = Color(hex: 0x38BDF8)           // Funky_NAS Download Studio
    static let dub = Color(hex: 0xA78BFA)           // Ser7 GPU Voiceover Studio
    static let danger = Color(hex: 0xEF4444)

    static let brandGradient = LinearGradient(
        colors: [Color(hex: 0xFF2235), Color(hex: 0xE5A00D)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let goldGradient = LinearGradient(
        colors: [Color(hex: 0xF5C518), Color(hex: 0xE5A00D)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let comboGradient = LinearGradient(
        colors: [Color(hex: 0x38BDF8), Color(hex: 0x8B5CF6)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let posterFallback = LinearGradient(
        colors: [Color(hex: 0x1B2234), Color(hex: 0x0F131F)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    init(cssHex: String, fallback: Color = .white) {
        var cleaned = cssHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.count == 6, let val = UInt32(cleaned, radix: 16) {
            self.init(hex: val)
        } else {
            self = fallback
        }
    }
}

// MARK: - Apple TV Native Cinema Button Styles (Focus-Aware, Spring Physics, Liquid Glass)

struct CinemaPrimaryButtonStyle: ButtonStyle {
    var fill: Color = PFTheme.accent
    var cornerRadius: CGFloat = 14
    var horizontalPadding: CGFloat = 30
    var verticalPadding: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        CinemaPrimaryButtonBody(
            configuration: configuration,
            fill: fill,
            cornerRadius: cornerRadius,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
        )
    }
}

private struct CinemaPrimaryButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let fill: Color
    let cornerRadius: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat

    var body: some View {
        configuration.label
            .font(.system(size: 24, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isFocused ? fill.opacity(1.0) : fill.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.white.opacity(0.14), lineWidth: isFocused ? 3.5 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.07 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: isFocused ? fill.opacity(0.65) : Color.black.opacity(0.45), radius: isFocused ? 22 : 10, y: isFocused ? 10 : 4)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct CinemaGlassButtonStyle: ButtonStyle {
    var tint: Color = .white
    var isSelected: Bool = false
    var activeFill: Color? = nil
    var cornerRadius: CGFloat = 14
    var horizontalPadding: CGFloat = 24
    var verticalPadding: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        CinemaGlassButtonBody(
            configuration: configuration,
            tint: tint,
            isSelected: isSelected,
            activeFill: activeFill,
            cornerRadius: cornerRadius,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
        )
    }
}

private struct CinemaGlassButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let tint: Color
    let isSelected: Bool
    let activeFill: Color?
    let cornerRadius: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat

    var body: some View {
        configuration.label
            .font(.system(size: 23, weight: .semibold))
            .foregroundColor(isFocused ? Color.black : (isSelected ? .white : tint))
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        isFocused
                            ? AnyShapeStyle(Color.white)
                            : (isSelected && activeFill != nil
                                ? AnyShapeStyle(activeFill!)
                                : AnyShapeStyle(.ultraThinMaterial))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(isFocused ? Color.clear : Color.black.opacity(isSelected ? 0.15 : 0.35))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : (isSelected ? tint.opacity(0.75) : Color.white.opacity(0.18)),
                        lineWidth: isFocused ? 3 : 1.2
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: isFocused ? Color.white.opacity(0.28) : Color.black.opacity(0.35), radius: isFocused ? 18 : 8, y: isFocused ? 8 : 3)
            .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct CinemaChipButtonStyle: ButtonStyle {
    var isSelected: Bool = false
    var activeColor: Color = PFTheme.accent
    var activeTextColor: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        CinemaChipButtonBody(
            configuration: configuration,
            isSelected: isSelected,
            activeColor: activeColor,
            activeTextColor: activeTextColor
        )
    }
}

private struct CinemaChipButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let isSelected: Bool
    let activeColor: Color
    let activeTextColor: Color

    var body: some View {
        configuration.label
            .font(.system(size: 21, weight: isSelected || isFocused ? .bold : .semibold))
            .foregroundColor(isFocused ? .black : (isSelected ? activeTextColor : PFTheme.textSecondary))
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isFocused
                            ? Color.white
                            : (isSelected ? activeColor : Color.white.opacity(0.09))
                    )
            }
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : (isSelected ? activeColor.opacity(0.8) : Color.white.opacity(0.16)),
                        lineWidth: isFocused ? 3 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.07 : 1.0))
            .contentShape(Capsule(style: .continuous))
            .shadow(color: isFocused ? PFTheme.accent.opacity(0.45) : .clear, radius: 14, y: 5)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isFocused)
    }
}

struct CinemaCardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 14
    var focusScale: CGFloat = 1.06

    func makeBody(configuration: Configuration) -> some View {
        CinemaCardButtonBody(
            configuration: configuration,
            cornerRadius: cornerRadius,
            focusScale: focusScale
        )
    }
}

private struct CinemaCardButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    let focusScale: CGFloat

    var body: some View {
        configuration.label
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.clear, lineWidth: isFocused ? 4 : 0)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? focusScale : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(
                color: isFocused ? PFTheme.accent.opacity(0.50) : Color.black.opacity(0.42),
                radius: isFocused ? 24 : 10,
                y: isFocused ? 12 : 5
            )
            .zIndex(isFocused ? 10 : 0)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct CinemaPlayerPillButtonStyle: ButtonStyle {
    var isPrimary: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        CinemaPlayerPillButtonBody(configuration: configuration, isPrimary: isPrimary)
    }
}

private struct CinemaPlayerPillButtonBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ButtonStyle.Configuration
    let isPrimary: Bool

    var body: some View {
        configuration.label
            .font(.system(size: 24, weight: .bold))
            .foregroundColor(isFocused ? .white : PFTheme.textPrimary)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isFocused
                            ? AnyShapeStyle(PFTheme.accent)
                            : AnyShapeStyle(.ultraThinMaterial)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isFocused ? Color.clear : Color.black.opacity(0.45))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.white.opacity(0.22), lineWidth: isFocused ? 3.5 : 1.2)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.08 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: isFocused ? PFTheme.accent.opacity(0.65) : Color.black.opacity(0.45), radius: isFocused ? 20 : 8, y: 6)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isFocused)
    }
}

// MARK: - Apple TV Native Focus-Safe Cinema Toggle Style

struct CinemaToggleStyle: ToggleStyle {
    var accent: Color = PFTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        CinemaToggleBody(configuration: configuration, accent: accent)
    }
}

private struct CinemaToggleBody: View {
    @Environment(\.isFocused) private var isFocused
    let configuration: ToggleStyle.Configuration
    let accent: Color

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 18) {
                configuration.label
                    .foregroundColor(isFocused ? Color(hex: 0x090B10) : PFTheme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule(style: .continuous)
                        .fill(
                            configuration.isOn
                                ? accent
                                : (isFocused ? Color.black.opacity(0.25) : Color.white.opacity(0.18))
                        )
                        .frame(width: 72, height: 38)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 30, height: 30)
                        .padding(4)
                        .shadow(color: Color.black.opacity(0.35), radius: 4, y: 2)
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isOn)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isFocused ? Color.white : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.white.opacity(0.14), lineWidth: isFocused ? 3 : 1)
            )
            .scaleEffect(isFocused ? 1.03 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: isFocused ? Color.white.opacity(0.25) : .clear, radius: 14, y: 5)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isFocused)
        }
        .buttonStyle(.plain)
    }
}

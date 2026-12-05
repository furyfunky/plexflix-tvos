import SwiftUI

enum PFTheme {
    // Calm, low-glare cinema charcoal palette inspired by Infuse, Apple TV+ & Plex
    static let bg = Color(hex: 0x0B0D11)
    static let bgHero = Color(hex: 0x0F1218)
    static let bgElevated = Color(hex: 0x151820)
    static let bgCard = Color(hex: 0x181C25)
    static let bgModal = Color(hex: 0x12151C)
    static let bgControl = Color(hex: 0x161A23)
    static let bgInput = Color(hex: 0x0E1117)
    static let bgTerminal = Color(hex: 0x0A0C10)

    // Soft warm-neutral typography (easy on the eyes in a dark room)
    static let textPrimary = Color(hex: 0xF2F3F5)
    static let textSecondary = Color(hex: 0xC5CBD6)
    static let textMuted = Color(hex: 0x8F98A8)
    static let textDim = Color(hex: 0x626B7A)

    // Hairline borders & frosted surfaces
    static let border = Color.white.opacity(0.09)
    static let borderStrong = Color.white.opacity(0.20)
    static let chipSelected = Color.white.opacity(0.22)

    // Apple TV+ / Infuse Primary CTA (Warm Pearl with deep charcoal ink)
    static let primaryFill = Color(hex: 0xECEEF2)
    static let primaryInk = Color(hex: 0x0B0D11)

    // Refined, desaturated cinema accents harmonized with the Warm Sunset 'P' icon
    static let accent = Color(hex: 0xDC9862)        // Soft Warm Apricot-Amber (progress bars & subtle accent)
    static let accentHover = Color(hex: 0xE8AD7C)
    static let gold = Color(hex: 0xD7B878)          // Muted Champagne Gold (IMDb / 4K metadata)
    static let plex = Color(hex: 0xD69A58)          // Calm Honey Amber (Watchlist)
    static let green = Color(hex: 0x73B08E)         // Soft Muted Sage (available / watched / ready)
    static let greenSolid = Color(hex: 0x4E8568)    // Deep Muted Sage
    static let amber = Color(hex: 0xD49D5C)         // Warm Ochre (missing / warning)
    static let nas = Color(hex: 0x7FAED0)           // Soft Slate Sky (Funky_NAS)
    static let dub = Color(hex: 0xA294C4)           // Soft Dusty Lavender (Ser7 Voiceover)
    static let danger = Color(hex: 0xCC7070)        // Muted Terracotta Rose

    static let brandGradient = LinearGradient(
        colors: [Color(hex: 0xE26D5C), Color(hex: 0xEE8E61), Color(hex: 0xF4B76A)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let goldGradient = LinearGradient(
        colors: [Color(hex: 0xDFC388), Color(hex: 0xC6A15E)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let comboGradient = LinearGradient(
        colors: [Color(hex: 0x7FAED0), Color(hex: 0xA294C4)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let posterFallback = LinearGradient(
        colors: [Color(hex: 0x1C202B), Color(hex: 0x11141C)],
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
    var fill: Color = PFTheme.primaryFill
    var textColor: Color = PFTheme.primaryInk
    var cornerRadius: CGFloat = 14
    var horizontalPadding: CGFloat = 30
    var verticalPadding: CGFloat = 16

    func makeBody(configuration: Configuration) -> some View {
        CinemaPrimaryButtonBody(
            configuration: configuration,
            fill: fill,
            textColor: textColor,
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
    let textColor: Color
    let cornerRadius: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat

    var body: some View {
        configuration.label
            .font(.system(size: 24, weight: .bold))
            .foregroundColor(isFocused ? PFTheme.primaryInk : textColor)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isFocused ? Color.white : fill.opacity(0.94))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.white.opacity(0.18), lineWidth: isFocused ? 2.5 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: isFocused ? Color.black.opacity(0.55) : Color.black.opacity(0.38), radius: isFocused ? 20 : 10, y: isFocused ? 10 : 4)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct CinemaGlassButtonStyle: ButtonStyle {
    var tint: Color = PFTheme.textPrimary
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
            .foregroundColor(isFocused ? PFTheme.primaryInk : (isSelected ? PFTheme.textPrimary : tint))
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
                            .fill(isFocused ? Color.clear : Color.black.opacity(isSelected ? 0.18 : 0.36))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : (isSelected ? Color.white.opacity(0.32) : Color.white.opacity(0.14)),
                        lineWidth: isFocused ? 2.5 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.05 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: isFocused ? Color.black.opacity(0.48) : Color.black.opacity(0.30), radius: isFocused ? 16 : 8, y: isFocused ? 8 : 3)
            .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct CinemaChipButtonStyle: ButtonStyle {
    var isSelected: Bool = false
    var activeColor: Color = PFTheme.chipSelected
    var activeTextColor: Color = PFTheme.textPrimary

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
        // Quiet-luxury Apple TV / Infuse chip: subtle frosted glass when selected, crisp pearl white when focused
        let selectedFill: Color = (activeColor == .white || activeColor == PFTheme.chipSelected)
            ? Color.white.opacity(0.20)
            : activeColor.opacity(0.22)
        let selectedBorder: Color = (activeColor == .white || activeColor == PFTheme.chipSelected)
            ? Color.white.opacity(0.42)
            : activeColor.opacity(0.50)

        configuration.label
            .font(.system(size: 21, weight: isSelected || isFocused ? .bold : .semibold))
            .foregroundColor(isFocused ? PFTheme.primaryInk : (isSelected ? PFTheme.textPrimary : PFTheme.textSecondary))
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isFocused
                            ? Color.white
                            : (isSelected ? selectedFill : Color.white.opacity(0.07))
                    )
            }
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : (isSelected ? selectedBorder : Color.white.opacity(0.12)),
                        lineWidth: isFocused ? 2.5 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0))
            .contentShape(Capsule(style: .continuous))
            .shadow(color: isFocused ? Color.black.opacity(0.45) : .clear, radius: 14, y: 6)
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
                    .strokeBorder(isFocused ? Color.white.opacity(0.92) : Color.clear, lineWidth: isFocused ? 3.5 : 0)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? focusScale : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(
                color: isFocused ? Color.black.opacity(0.68) : Color.black.opacity(0.38),
                radius: isFocused ? 26 : 10,
                y: isFocused ? 14 : 5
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
            .foregroundColor(isFocused ? PFTheme.primaryInk : PFTheme.textPrimary)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isFocused
                            ? AnyShapeStyle(Color.white)
                            : AnyShapeStyle(.ultraThinMaterial)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isFocused ? Color.clear : Color.black.opacity(0.42))
                    )
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isFocused ? Color.white : Color.white.opacity(0.18), lineWidth: isFocused ? 2.5 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: isFocused ? Color.black.opacity(0.55) : Color.black.opacity(0.38), radius: isFocused ? 18 : 8, y: 6)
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

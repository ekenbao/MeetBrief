import AppKit
import SwiftUI

// MARK: - Native macOS Behind-Window Frosted Glass (NSVisualEffectView)

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

struct HardwareChassisBackground: View {
    @EnvironmentObject var tm: ThemeManager

    var body: some View {
        let p = tm.p
        ZStack {
            switch tm.theme {
            case .nocturne:
                p.bgCanvas

            case .instrument:
                p.bgCanvas

            case .glass:
                VisualEffectBackground(
                    material: tm.isDarkMode ? .hudWindow : .underWindowBackground,
                    blendingMode: .behindWindow
                )
                // Subtle deep twilight / moonlight tint over native blur
                LinearGradient(
                    colors: tm.isDarkMode
                        ? [Color(red: 0.05, green: 0.11, blue: 0.18).opacity(0.42), Color(red: 0.03, green: 0.06, blue: 0.11).opacity(0.50)]
                        : [Color(red: 0.92, green: 0.96, blue: 0.99).opacity(0.45), Color(red: 0.86, green: 0.91, blue: 0.96).opacity(0.38)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct ThemePalette {
    let theme: AppTheme
    let isDark: Bool

    // MARK: - Surfaces
    var bgCanvas: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.067, green: 0.066, blue: 0.062)
        case (.nocturne, false):   return Color(red: 0.965, green: 0.953, blue: 0.925)
        case (.instrument, true):  return Color(red: 0.039, green: 0.039, blue: 0.043)
        case (.instrument, false): return Color(red: 0.953, green: 0.953, blue: 0.949)
        case (.glass, true):       return Color.clear
        case (.glass, false):      return Color.clear
        }
    }

    var bgSidebar: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.086, green: 0.084, blue: 0.078)
        case (.nocturne, false):   return Color(red: 0.933, green: 0.918, blue: 0.886)
        case (.instrument, true):  return Color(red: 0.059, green: 0.059, blue: 0.065)
        case (.instrument, false): return Color(red: 0.918, green: 0.918, blue: 0.912)
        case (.glass, true):       return Color.white.opacity(0.045)
        case (.glass, false):      return Color.white.opacity(0.32)
        }
    }

    var bgCard: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.102, green: 0.098, blue: 0.090)
        case (.nocturne, false):   return Color(red: 0.988, green: 0.982, blue: 0.969)
        case (.instrument, true):  return Color(red: 0.078, green: 0.078, blue: 0.086)
        case (.instrument, false): return Color.white
        case (.glass, true):       return Color.white.opacity(0.065)
        case (.glass, false):      return Color.white.opacity(0.52)
        }
    }

    var bgInput: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.055, green: 0.054, blue: 0.050)
        case (.nocturne, false):   return Color(red: 0.945, green: 0.932, blue: 0.902)
        case (.instrument, true):  return Color(red: 0.027, green: 0.027, blue: 0.031)
        case (.instrument, false): return Color(red: 0.976, green: 0.976, blue: 0.973)
        case (.glass, true):       return Color.black.opacity(0.26)
        case (.glass, false):      return Color.white.opacity(0.62)
        }
    }

    var bgElevated: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.145, green: 0.138, blue: 0.125)
        case (.nocturne, false):   return Color(red: 0.895, green: 0.875, blue: 0.835)
        case (.instrument, true):  return Color(red: 0.135, green: 0.135, blue: 0.145)
        case (.instrument, false): return Color(red: 0.935, green: 0.935, blue: 0.930)
        case (.glass, true):       return Color.white.opacity(0.13)
        case (.glass, false):      return Color.white.opacity(0.75)
        }
    }

    // Clean Neutral Keycap Gradients
    var keycapTop: Color {
        isDark ? Color(red: 0.145, green: 0.145, blue: 0.155) : Color.white
    }
    var keycapBottom: Color {
        isDark ? Color(red: 0.095, green: 0.095, blue: 0.102) : Color(red: 0.935, green: 0.935, blue: 0.928)
    }
    var accentKeyTop: Color {
        isDark ? Color(red: 1.00, green: 0.37, blue: 0.16) : Color(red: 0.98, green: 0.34, blue: 0.13)
    }
    var accentKeyBottom: Color {
        isDark ? Color(red: 0.90, green: 0.25, blue: 0.07) : Color(red: 0.86, green: 0.22, blue: 0.05)
    }

    // MARK: - Typography
    var textPrimary: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.929, green: 0.914, blue: 0.875)
        case (.nocturne, false):   return Color(red: 0.115, green: 0.106, blue: 0.094)
        case (.instrument, true):  return Color(red: 0.955, green: 0.960, blue: 0.968)
        case (.instrument, false): return Color(red: 0.080, green: 0.084, blue: 0.092)
        case (.glass, true):       return Color.white.opacity(0.95)
        case (.glass, false):      return Color(red: 0.06, green: 0.11, blue: 0.16)
        }
    }

    var textSecondary: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.65, green: 0.63, blue: 0.58)
        case (.nocturne, false):   return Color(red: 0.40, green: 0.37, blue: 0.33)
        case (.instrument, true):  return Color(red: 0.58, green: 0.61, blue: 0.66)
        case (.instrument, false): return Color(red: 0.34, green: 0.36, blue: 0.40)
        case (.glass, true):       return Color.white.opacity(0.62)
        case (.glass, false):      return Color(red: 0.22, green: 0.32, blue: 0.40)
        }
    }

    var textMuted: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.44, green: 0.42, blue: 0.38)
        case (.nocturne, false):   return Color(red: 0.56, green: 0.53, blue: 0.48)
        case (.instrument, true):  return Color(red: 0.38, green: 0.41, blue: 0.46)
        case (.instrument, false): return Color(red: 0.48, green: 0.50, blue: 0.54)
        case (.glass, true):       return Color.white.opacity(0.40)
        case (.glass, false):      return Color(red: 0.38, green: 0.46, blue: 0.54)
        }
    }

    // MARK: - Borders
    var border: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.83, green: 0.72, blue: 0.48).opacity(0.15)
        case (.nocturne, false):   return Color(red: 0.35, green: 0.28, blue: 0.18).opacity(0.15)
        case (.instrument, true):  return Color.white.opacity(0.10)
        case (.instrument, false): return Color.black.opacity(0.10)
        case (.glass, true):       return Color.white.opacity(0.15)
        case (.glass, false):      return Color.white.opacity(0.65)
        }
    }

    var borderStrong: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.83, green: 0.66, blue: 0.33).opacity(0.35)
        case (.nocturne, false):   return Color(red: 0.58, green: 0.43, blue: 0.14).opacity(0.38)
        case (.instrument, true):  return Color.white.opacity(0.20)
        case (.instrument, false): return Color.black.opacity(0.20)
        case (.glass, true):       return Color.white.opacity(0.28)
        case (.glass, false):      return Color.black.opacity(0.16)
        }
    }

    // MARK: - Accents
    var accent: Color {
        switch (theme, isDark) {
        case (.nocturne, true):    return Color(red: 0.831, green: 0.659, blue: 0.325) // Brass Gold
        case (.nocturne, false):   return Color(red: 0.620, green: 0.447, blue: 0.141) // Antique Brass
        case (.instrument, true):  return Color(red: 1.000, green: 0.333, blue: 0.149) // Signal Orange
        case (.instrument, false): return Color(red: 0.910, green: 0.265, blue: 0.085) // Braun Orange
        case (.glass, true):       return Color(red: 0.360, green: 0.865, blue: 0.910) // Luminous Ice Cyan
        case (.glass, false):      return Color(red: 0.055, green: 0.485, blue: 0.585) // Deep Ocean Teal
        }
    }

    var prominentTextOnAccent: Color {
        ((theme == .nocturne || theme == .glass) && isDark)
            ? Color(red: 0.04, green: 0.08, blue: 0.10)
            : Color.white
    }

    var emerald: Color {
        isDark ? Color(red: 0.28, green: 0.80, blue: 0.56) : Color(red: 0.10, green: 0.54, blue: 0.34)
    }

    var amber: Color {
        if theme == .instrument { return accent }
        return isDark ? Color(red: 0.94, green: 0.72, blue: 0.30) : Color(red: 0.72, green: 0.48, blue: 0.08)
    }

    var rose: Color {
        theme == .instrument ? accent : (isDark ? Color(red: 0.92, green: 0.42, blue: 0.48) : Color(red: 0.78, green: 0.22, blue: 0.25))
    }

    var cyan: Color {
        if theme == .instrument { return textSecondary }
        return isDark ? Color(red: 0.45, green: 0.84, blue: 0.92) : Color(red: 0.12, green: 0.48, blue: 0.62)
    }

    var violet: Color {
        if theme == .instrument { return textSecondary }
        return isDark ? Color(red: 0.74, green: 0.64, blue: 0.92) : Color(red: 0.44, green: 0.32, blue: 0.62)
    }

    var radius: CGFloat {
        switch theme {
        case .nocturne: return 8
        case .instrument: return 2.5
        case .glass: return 13
        }
    }

    var smallRadius: CGFloat {
        switch theme {
        case .nocturne: return 5
        case .instrument: return 2.5
        case .glass: return 8
        }
    }

    func displayFont(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        switch theme {
        case .nocturne:   return .system(size: size, weight: weight, design: .serif)
        case .instrument: return .system(size: size, weight: weight, design: .default)
        case .glass:      return .system(size: size, weight: weight, design: .rounded)
        }
    }

    func termFont(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        switch theme {
        case .nocturne:   return .system(size: size, weight: weight, design: .serif)
        case .instrument: return .system(size: size, weight: weight, design: .default)
        case .glass:      return .system(size: size, weight: weight, design: .default)
        }
    }

    func metaFont(_ size: CGFloat = 10.5) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }
}

@MainActor
final class ThemeManager: ObservableObject {
    @Published var theme: AppTheme
    @Published var isDarkMode: Bool

    init(theme: AppTheme = .nocturne, isDarkMode: Bool = true) {
        self.theme = theme
        self.isDarkMode = isDarkMode
    }

    var p: ThemePalette { ThemePalette(theme: theme, isDark: isDarkMode) }
}

enum DS {
    static let springSnappy = Animation.spring(response: 0.20, dampingFraction: 0.78)
    static let springFluid = Animation.spring(response: 0.34, dampingFraction: 0.84)
    static let springTab = Animation.spring(response: 0.26, dampingFraction: 0.82)
}

// MARK: - Theme-Aware Button Styles (3D Hardware / Editorial / Liquid Glass)

struct TactileButtonStyle: ButtonStyle {
    @EnvironmentObject var tm: ThemeManager
    var prominent: Bool = false
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        let p = tm.p
        let pressed = configuration.isPressed

        if tm.theme == .instrument {
            let topColor: Color = prominent ? (tint != nil ? tint!.opacity(0.95) : p.accentKeyTop) : p.keycapTop
            let bottomColor: Color = prominent ? (tint ?? p.accentKeyBottom) : p.keycapBottom
            return AnyView(
                configuration.label
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, prominent ? 12 : 10)
                    .frame(height: 26)
                    .foregroundStyle(prominent ? Color.white : p.textPrimary)
                    .background(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: pressed ? [bottomColor, topColor] : [topColor, bottomColor],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: pressed
                                        ? [Color.black.opacity(0.45), Color.white.opacity(0.08)]
                                        : [Color.white.opacity(prominent ? 0.38 : (tm.isDarkMode ? 0.22 : 0.85)), Color.black.opacity(tm.isDarkMode ? 0.55 : 0.25)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .strokeBorder(Color.black.opacity(tm.isDarkMode ? 0.55 : 0.18), lineWidth: 0.6)
                    )
                    .shadow(
                        color: Color.black.opacity(pressed ? 0.08 : (tm.isDarkMode ? 0.55 : 0.22)),
                        radius: pressed ? 0.5 : 2.0,
                        y: pressed ? 0.2 : 1.4
                    )
                    .offset(y: pressed ? 0.8 : 0)
                    .animation(DS.springSnappy, value: pressed)
            )
        } else if tm.theme == .glass {
            let fillTint = tint ?? p.accent
            return AnyView(
                configuration.label
                    .font(.system(size: 12, weight: prominent ? .semibold : .medium))
                    .padding(.horizontal, prominent ? 12 : 10)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .fill(prominent ? fillTint.opacity(0.88) : p.bgElevated)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(tm.isDarkMode ? 0.34 : 0.85), Color.white.opacity(0.08)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    )
                    .foregroundStyle(prominent ? p.prominentTextOnAccent : p.textPrimary)
                    .shadow(color: prominent ? fillTint.opacity(0.28) : Color.black.opacity(0.12), radius: 6, y: 2)
                    .scaleEffect(pressed ? 0.96 : 1.0)
                    .animation(DS.springSnappy, value: pressed)
            )
        } else {
            let fillTint = tint ?? p.accent
            return AnyView(
                configuration.label
                    .font(.system(size: 12, weight: prominent ? .semibold : .medium))
                    .padding(.horizontal, prominent ? 12 : 10)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .fill(prominent ? fillTint : p.bgElevated.opacity(pressed ? 0.98 : 0.78))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .strokeBorder(prominent ? Color.black.opacity(0.14) : p.borderStrong, lineWidth: 0.7)
                    )
                    .foregroundStyle(prominent ? p.prominentTextOnAccent : p.textPrimary)
                    .scaleEffect(pressed ? 0.96 : 1.0)
                    .opacity(pressed ? 0.9 : 1.0)
                    .animation(DS.springSnappy, value: pressed)
            )
        }
    }
}

struct IconChipButtonStyle: ButtonStyle {
    @EnvironmentObject var tm: ThemeManager
    var active: Bool = false
    var activeColor: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        let p = tm.p
        let col = activeColor ?? p.accent
        let pressed = configuration.isPressed

        if tm.theme == .instrument {
            return AnyView(
                configuration.label
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 8)
                    .frame(minWidth: 26, minHeight: 26, maxHeight: 26)
                    .foregroundStyle(active ? col : p.textSecondary)
                    .background(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: (pressed || active)
                                        ? [p.keycapBottom, p.keycapTop.opacity(0.85)]
                                        : [p.keycapTop, p.keycapBottom],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .strokeBorder(
                                active
                                    ? col.opacity(0.6)
                                    : (tm.isDarkMode ? Color.white.opacity(pressed ? 0.06 : 0.16) : Color.black.opacity(0.18)),
                                lineWidth: 0.85
                            )
                    )
                    .shadow(
                        color: Color.black.opacity((pressed || active) ? 0.06 : (tm.isDarkMode ? 0.45 : 0.16)),
                        radius: (pressed || active) ? 0.4 : 1.5,
                        y: (pressed || active) ? 0.2 : 1.2
                    )
                    .offset(y: pressed ? 0.8 : 0)
                    .animation(DS.springSnappy, value: pressed)
            )
        } else {
            let idleFill = tm.theme == .glass
                ? (tm.isDarkMode ? Color.white.opacity(0.08) : Color.white.opacity(0.55))
                : (tm.isDarkMode ? Color.white.opacity(0.04) : Color.black.opacity(0.045))
            return AnyView(
                configuration.label
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .frame(minWidth: 26, minHeight: 26, maxHeight: 26)
                    .background(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .fill(active ? col.opacity(0.16) : idleFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                            .strokeBorder(active ? col.opacity(0.45) : p.border, lineWidth: 0.65)
                    )
                    .foregroundStyle(active ? col : p.textSecondary)
                    .scaleEffect(pressed ? 0.94 : 1.0)
                    .animation(DS.springSnappy, value: pressed)
            )
        }
    }
}

struct EtchedDivider: View {
    @EnvironmentObject var tm: ThemeManager
    var vertical: Bool = false

    var body: some View {
        let p = tm.p
        if tm.theme == .instrument {
            if vertical {
                HStack(spacing: 0) {
                    Rectangle().fill(Color.black.opacity(tm.isDarkMode ? 0.65 : 0.18)).frame(width: 1)
                    Rectangle().fill(Color.white.opacity(tm.isDarkMode ? 0.08 : 0.72)).frame(width: 1)
                }
            } else {
                VStack(spacing: 0) {
                    Rectangle().fill(Color.black.opacity(tm.isDarkMode ? 0.65 : 0.18)).frame(height: 1)
                    Rectangle().fill(Color.white.opacity(tm.isDarkMode ? 0.08 : 0.72)).frame(height: 1)
                }
            }
        } else {
            if vertical {
                Rectangle().fill(p.border).frame(width: 0.7)
            } else {
                Rectangle().fill(p.border).frame(height: 0.7)
            }
        }
    }
}

struct DeepCard<Content: View>: View {
    @EnvironmentObject var tm: ThemeManager
    var padding: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        let p = tm.p
        let isInst = tm.theme == .instrument
        let isGlass = tm.theme == .glass

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                    .fill(p.bgCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isGlass
                                ? [Color.white.opacity(tm.isDarkMode ? 0.26 : 0.88), Color.white.opacity(tm.isDarkMode ? 0.05 : 0.30)]
                                : [p.border, p.border],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: isInst ? 0.9 : 0.8
                    )
            )
            .shadow(
                color: isGlass ? Color.black.opacity(tm.isDarkMode ? 0.22 : 0.07) : .clear,
                radius: isGlass ? 10 : 0,
                y: isGlass ? 4 : 0
            )
    }
}

struct CardSection<Content: View>: View {
    @EnvironmentObject var tm: ThemeManager
    let title: String
    let icon: String
    let tint: Color
    var indexLabel: String = ""
    @ViewBuilder let content: Content

    var body: some View {
        let p = tm.p
        let isInst = tm.theme == .instrument
        DeepCard(padding: isInst ? 13 : 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if isInst && !indexLabel.isEmpty {
                        Text("\(indexLabel) //")
                            .font(p.metaFont(10.5))
                            .foregroundStyle(p.accent)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    Text(isInst ? title.uppercased() : title)
                        .font(.system(size: 11, weight: .semibold, design: isInst ? .monospaced : .default))
                        .tracking(isInst ? 0.9 : (tm.theme == .nocturne ? 1.2 : 0.3))
                        .foregroundStyle(tm.theme == .nocturne ? p.accent : p.textSecondary)
                    Spacer()
                }
                EtchedDivider()
                content
            }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 5)), removal: .opacity))
    }
}

struct DeepEditorBox: View {
    @EnvironmentObject var tm: ThemeManager
    @Binding var text: String
    var placeholder: String = ""
    var fontSize: CGFloat = 13.5
    var minHeight: CGFloat? = nil

    var body: some View {
        let p = tm.p
        let isInst = tm.theme == .instrument
        ZStack(alignment: .topLeading) {
            if text.isEmpty && !placeholder.isEmpty {
                Text(placeholder)
                    .font(.system(size: fontSize))
                    .foregroundStyle(p.textMuted)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(.system(size: fontSize))
                .foregroundStyle(p.textPrimary)
                .scrollContentBackground(.hidden)
                .padding(8)
        }
        .frame(minHeight: minHeight)
        .background(
            RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                .fill(p.bgInput)
        )
        .overlay(
            RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: isInst
                            ? [Color.black.opacity(tm.isDarkMode ? 0.72 : 0.24), Color.white.opacity(tm.isDarkMode ? 0.12 : 0.75)]
                            : [p.border, p.border],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: isInst ? 1.1 : 0.75
                )
        )
    }
}

struct EmptyStateCard: View {
    @EnvironmentObject var tm: ThemeManager
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        let p = tm.p
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .ultraLight))
                .foregroundStyle(p.accent.opacity(0.65))
                .padding(.bottom, 2)
            Text(title)
                .font(p.displayFont(14.5, weight: .medium))
                .foregroundStyle(p.textPrimary.opacity(0.88))
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TagPill: View {
    @EnvironmentObject var tm: ThemeManager
    let text: String
    var color: Color? = nil

    var body: some View {
        let p = tm.p
        let c = color ?? p.accent
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: tm.theme == .instrument ? .monospaced : .default))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: tm.theme == .instrument ? 2 : 99, style: .continuous)
                    .fill(c.opacity(0.15))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tm.theme == .instrument ? 2 : 99, style: .continuous)
                    .strokeBorder(c.opacity(0.32), lineWidth: 0.6)
            )
            .foregroundStyle(c)
    }
}

struct SpeakButton: View {
    @EnvironmentObject var tm: ThemeManager
    let text: String
    let engine: TTSEngine
    let voice: String
    let rate: String
    @ObservedObject var speech: SpeechHelper
    var showLabel: Bool = false

    private var isLoading: Bool { speech.loadingText == text }
    private var isSpeaking: Bool { speech.currentlySpeakingText == text }

    var body: some View {
        Button {
            speech.speak(text, engine: engine, voice: voice, rate: rate)
        } label: {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isSpeaking ? "stop.fill" : "speaker.wave.2")
                        .font(.system(size: 10.5))
                }
                if showLabel {
                    Text(isLoading ? "加载" : (isSpeaking ? "停止" : "朗读"))
                        .font(.system(size: 11, weight: .medium))
                }
            }
        }
        .buttonStyle(IconChipButtonStyle(active: isSpeaking, activeColor: tm.p.accent))
        .help(isSpeaking ? "停止" : "朗读")
    }
}

struct RecordingPulseDot: View {
    @EnvironmentObject var tm: ThemeManager
    @StateObject private var anim = PulseState()

    var body: some View {
        let c = tm.p.rose
        ZStack {
            Circle()
                .fill(c.opacity(0.35))
                .frame(width: 13, height: 13)
                .scaleEffect(anim.expanded ? 1.35 : 0.75)
                .opacity(anim.expanded ? 0.12 : 0.72)
            Circle()
                .fill(c)
                .frame(width: 6.5, height: 6.5)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                anim.expanded = true
            }
        }
    }
}

@MainActor
final class PulseState: ObservableObject {
    @Published var expanded: Bool = false
}

// MARK: - Swiss Precision Instrument Hardware Components

// MARK: - Brand Identity Emblem (Exact check-frame.svg Geometry — Color-Adapted Only)

struct MeetBriefBrandMark: View {
    @EnvironmentObject var tm: ThemeManager
    var size: CGFloat = 24

    var body: some View {
        let p = tm.p
        let isGlass = tm.theme == .glass

        let canvas = Canvas { ctx, sz in
            let svgW: CGFloat = 100.0
            let svgH: CGFloat = 105.0
            let scale = min(sz.width / svgW, sz.height / svgH)
            let offX = (sz.width - svgW * scale) / 2.0
            let offY = (sz.height - svgH * scale) / 2.0

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: offX + x * scale, y: offY + y * scale)
            }

            let T: CGFloat = 15.4
            let H: CGFloat = 77.0
            let yInnerBot: CGFloat = H - T
            let R: CGFloat = 14.8
            let r: CGFloat = 2.8
            let xCheckRightTop: CGFloat = 67.3
            let xCheckRightBot: CGFloat = xCheckRightTop - T

            var frame = Path()
            frame.move(to: pt(0, yInnerBot))
            frame.addLine(to: pt(0, R))
            frame.addQuadCurve(to: pt(R, 0), control: pt(0, 0))
            frame.addLine(to: pt(100 - R, 0))
            frame.addQuadCurve(to: pt(100, R), control: pt(100, 0))
            frame.addLine(to: pt(100, H - R))
            frame.addQuadCurve(to: pt(100 - R, H), control: pt(100, H))
            frame.addLine(to: pt(xCheckRightBot, H))
            frame.addLine(to: pt(xCheckRightTop, yInnerBot))
            frame.addLine(to: pt(100 - T - r, yInnerBot))
            frame.addQuadCurve(to: pt(100 - T, yInnerBot - r), control: pt(100 - T, yInnerBot))
            frame.addLine(to: pt(100 - T, T + r))
            frame.addQuadCurve(to: pt(100 - T - r, T), control: pt(100 - T, T))
            frame.addLine(to: pt(T + r, T))
            frame.addQuadCurve(to: pt(T, T + r), control: pt(T, T))
            frame.addLine(to: pt(T, yInnerBot))
            frame.closeSubpath()

            let diagSpan = T * sqrt(2.0)
            let xTopLeft = xCheckRightTop - diagSpan
            let xBottomTip: CGFloat = 24.5
            let yBottomTip: CGFloat = yInnerBot + (xCheckRightTop - xBottomTip)
            let xInnerV: CGFloat = xBottomTip
            let yInnerV: CGFloat = yBottomTip - diagSpan
            let shortArm: CGFloat = 10.6
            let xLeftTop = xInnerV - shortArm
            let yLeftTop = yInnerV - shortArm
            let armHalf = T / sqrt(2.0)
            let xLeftBot = xLeftTop - armHalf
            let yLeftBot = yLeftTop + armHalf

            var checkPoly = Path()
            checkPoly.move(to: pt(xCheckRightTop, yInnerBot))
            checkPoly.addLine(to: pt(xBottomTip, yBottomTip))
            checkPoly.addLine(to: pt(xLeftBot, yLeftBot))
            checkPoly.addLine(to: pt(xLeftTop, yLeftTop))
            checkPoly.addLine(to: pt(xInnerV, yInnerV))
            checkPoly.addLine(to: pt(xTopLeft, yInnerBot))
            checkPoly.closeSubpath()

            // Color-only adaptation per theme
            let frameColor: Color = (tm.theme == .glass && tm.isDarkMode) ? Color.white.opacity(0.95) : p.textPrimary
            let checkColor: Color = p.accent

            ctx.fill(frame, with: .color(frameColor))
            ctx.fill(checkPoly, with: .color(checkColor))
        }
        .frame(width: size, height: size)

        if isGlass {
            canvas
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tm.isDarkMode ? Color.white.opacity(0.09) : Color.white.opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(tm.isDarkMode ? 0.25 : 0.85), lineWidth: 0.7)
                )
        } else {
            canvas
        }
    }
}

struct DotMatrixLogoView: View {
    @EnvironmentObject var tm: ThemeManager

    private let grid: [[Int]] = [
        [1,0,0,0,1, 0, 1,1,1,0],
        [1,1,0,1,1, 0, 1,0,0,1],
        [1,0,1,0,1, 0, 1,1,1,0],
        [1,0,0,0,1, 0, 1,0,0,1],
        [1,0,0,0,1, 0, 1,1,1,0]
    ]

    var body: some View {
        let p = tm.p
        VStack(spacing: 2.5) {
            ForEach(0..<grid.count, id: \.self) { row in
                HStack(spacing: 2.5) {
                    ForEach(0..<grid[row].count, id: \.self) { col in
                        Circle()
                            .fill(grid[row][col] == 1 ? p.textPrimary : p.border.opacity(0.45))
                            .frame(width: 3.2, height: 3.2)
                    }
                }
            }
        }
    }
}

struct VUMeterView: View {
    @EnvironmentObject var tm: ThemeManager
    let level: CGFloat
    let isRecording: Bool

    private let segments = 10

    var body: some View {
        let p = tm.p
        let activeCount = isRecording ? max(1, Int((level * CGFloat(segments)).rounded())) : 0
        HStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { ch in
                VStack(spacing: 2) {
                    ForEach((0..<segments).reversed(), id: \.self) { idx in
                        let lit = idx < (ch == 0 ? activeCount : max(0, activeCount - 1))
                        let segColor: Color = idx >= 8 ? p.accent : (idx >= 6 ? p.amber : p.emerald)
                        Rectangle()
                            .fill(lit ? segColor : p.border.opacity(0.75))
                            .frame(width: 7, height: 2.2)
                            .shadow(color: lit ? segColor.opacity(0.6) : .clear, radius: 2)
                    }
                }
            }
        }
    }
}

struct LiveWaveformView: View {
    @EnvironmentObject var tm: ThemeManager
    let levels: [CGFloat]
    let isRecording: Bool

    var body: some View {
        let p = tm.p
        let isInst = tm.theme == .instrument
        HStack(spacing: 0) {
            ZStack {
                HStack(spacing: 0) {
                    ForEach(0..<8, id: \.self) { _ in
                        Spacer()
                        Rectangle().fill(p.border.opacity(0.45)).frame(width: 0.5)
                    }
                    Spacer()
                }
                VStack(spacing: 0) {
                    Spacer()
                    Rectangle().fill(p.border.opacity(0.55)).frame(height: 0.5)
                    Spacer()
                    Rectangle().fill(p.borderStrong.opacity(0.65)).frame(height: 0.6)
                    Spacer()
                    Rectangle().fill(p.border.opacity(0.55)).frame(height: 0.5)
                    Spacer()
                }

                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                        let clamped = max(0.04, min(1.0, level))
                        let barHeight = clamped * 68
                        Rectangle()
                            .fill(isRecording ? p.accent.opacity(0.55 + 0.45 * clamped) : p.textMuted.opacity(0.35))
                            .frame(maxWidth: .infinity)
                            .frame(height: barHeight)
                            .shadow(color: isRecording ? p.accent.opacity(0.35) : .clear, radius: 2)
                            .animation(.interpolatingSpring(stiffness: 300, damping: 26), value: clamped)
                    }
                }
                .padding(.horizontal, 8)
            }

            VStack {
                Text("0dB")
                Spacer()
                Text("-12")
                Spacer()
                Text("-24")
            }
            .font(p.metaFont(8.5))
            .foregroundStyle(p.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(p.bgSidebar.opacity(0.6))
            .overlay(Rectangle().fill(p.border).frame(width: 0.6), alignment: .leading)
        }
        .frame(height: 72)
        .overlay(alignment: .bottom) {
            if isInst {
                HStack {
                    Text("-15s")
                    Spacer()
                    Text("-10s")
                    Spacer()
                    Text("-05s")
                    Spacer()
                    Text(isRecording ? "LIVE" : "00:00")
                        .foregroundStyle(isRecording ? p.accent : p.textMuted)
                }
                .font(p.metaFont(8))
                .foregroundStyle(p.textMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(p.bgSidebar.opacity(0.85))
                .overlay(Rectangle().fill(p.border).frame(height: 0.5), alignment: .top)
            }
        }
        .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: isInst
                            ? [Color.black.opacity(tm.isDarkMode ? 0.78 : 0.28), Color.white.opacity(tm.isDarkMode ? 0.14 : 0.8)]
                            : [p.border, p.border],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: isInst ? 1.2 : 0.7
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
    }
}

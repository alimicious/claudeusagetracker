import AppKit
import SwiftUI

/// The panel's design tokens. The layout follows affectUI (Agent Monitor, Context Window, Token
/// Forecast: small quiet type, compact rows, colour kept for meaning); the surfaces are Liquid Glass,
/// so text uses the system label colours (which stay readable over glass) and inner fills are soft
/// tints of the text colour rather than white.
enum AUI {
    static func color(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                blue: CGFloat(value & 0xff) / 255, alpha: alpha)
    }

    private static func white(_ a: CGFloat) -> NSColor { NSColor(white: 1, alpha: a) }

    // Fills and edges on glass
    static let well = Color.primary.opacity(0.06)
    static let wash = Color.primary.opacity(0.05)
    static let chip = Color.primary.opacity(0.08)
    static let ring = color(white(0.6), white(0.12))
    static let hairline = Color.primary.opacity(0.1)
    /// The shimmer's moving band: it pulls text toward the background for a moment.
    static let band = color(.white, .black)

    // Text
    static let title = Color.primary
    static let ink = Color.primary
    static let secondary = Color.secondary
    static let muted = Color.secondary
    static let faint = Color(nsColor: .tertiaryLabelColor)

    // Palette
    static let blue = color(hex(0x0190fe), hex(0x4fb0fe))
    static let green = color(hex(0x5fc88a), hex(0x7dcf9f))
    static let amber = color(hex(0xe8b000), hex(0xe6c24d))
    static let orange = color(hex(0xf28a2e), hex(0xf2a15c))
    static let red = color(hex(0xf04438), hex(0xff6b5f))
    static let pink = color(hex(0xe5047a), hex(0xf06db5))

    // The live card's time strip
    static let stripTrack = Color.primary.opacity(0.08)
    static let stripRunning = color(hex(0x6ea6f0), hex(0x4a7cc4))
    static let stripStep = Color.primary.opacity(0.2)
    static let stripDone = color(hex(0x7fcf9f), hex(0x3f7a57))

    // The session card's field of cells, filled part by part
    static let parts: [Color] = [
        color(hex(0x4289ea), hex(0x4fb0fe)),
        color(hex(0xba78f3), hex(0xb98af0)),
        color(hex(0x5fc88a), hex(0x5fc88a)),
        color(hex(0x83b2f0), hex(0x6f93d6)),
        color(hex(0xf2b45a), hex(0xd99a45)),
    ]
    static let emptyCell = Color.primary.opacity(0.08)

    // The forecast chart
    static let lavender = color(hex(0x9a88e0), hex(0x9a8ce0))
    static let plum = color(hex(0x5a4a8a), hex(0xc4b8f5))
    static let forecast = color(hex(0x6a4fc7), hex(0xb3a2f5))
    static let gridline = Color.primary.opacity(0.08)
}

extension Font {
    /// affectUI type: small and quiet, weights 400 and 500 only.
    static func aui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

/// Badge and pill tints, light and dark.
enum Tone {
    case neutral, info, success, warning, danger

    var fill: Color {
        switch self {
        case .neutral: return AUI.chip
        case .info: return AUI.color(AUI.hex(0x006ee6, 0.08), AUI.hex(0x243343))
        case .success: return AUI.color(AUI.hex(0xf1faf4), AUI.hex(0x7dcf9f, 0.14))
        case .warning: return AUI.color(AUI.hex(0xfcf5e1), AUI.hex(0x3c3625))
        case .danger: return AUI.color(AUI.hex(0xfef2f1), AUI.hex(0xff6b5f, 0.14))
        }
    }

    var text: Color {
        switch self {
        case .neutral: return AUI.secondary
        case .info: return AUI.color(AUI.hex(0x0070d6), AUI.hex(0x4fb0fe))
        case .success: return AUI.color(AUI.hex(0x1e8a4f), AUI.hex(0x7dcf9f))
        case .warning: return AUI.color(AUI.hex(0x937108), AUI.hex(0xe6c24d))
        case .danger: return AUI.color(AUI.hex(0xc4320a), AUI.hex(0xff8a7a))
        }
    }

    var dot: Color {
        switch self {
        case .neutral: return AUI.muted
        case .info: return AUI.blue
        case .success: return AUI.green
        case .warning: return AUI.amber
        case .danger: return AUI.red
        }
    }
}

// MARK: - Surfaces

extension View {
    /// A card on the panel: a piece of Liquid Glass, radius 16 inside the panel's 24.
    func glassCard(top: CGFloat = 14, horizontal: CGFloat = 16, bottom: CGFloat = 16) -> some View {
        self.padding(.top, top).padding(.horizontal, horizontal).padding(.bottom, bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// The text shimmer affectUI uses on live values: a soft band sweeps across every 2.4 s.
    /// Off with Reduce Motion or when `active` is false.
    func shimmer(_ active: Bool) -> some View {
        modifier(Shimmer(active: active))
    }
}

private struct Shimmer: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
                content.overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, AUI.band.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.45)
                            .offset(x: (phase * 1.6 - 0.45) * geo.size.width)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
        } else {
            content
        }
    }
}

// MARK: - Small components

/// A status pill: 18pt tall, a 6pt rounded-square dot that breathes while live.
struct Pill: View {
    let text: String
    let tone: Tone
    var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            TimelineView(.animation(minimumInterval: 1 / 20, paused: !breathing || reduceMotion)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                RoundedRectangle(cornerRadius: 1.5).fill(tone.dot).frame(width: 6, height: 6)
                    .opacity(breathing && !reduceMotion ? 0.55 + 0.45 * (0.5 + 0.5 * sin(t * .pi * 2 / 1.6)) : 1)
            }
            Text(text).font(.aui(11, .medium)).lineLimit(1)
        }
        .foregroundStyle(tone.text)
        .padding(.leading, 6).padding(.trailing, 7)
        .frame(height: 18)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tone.fill))
        .fixedSize()
    }
}

/// A 20pt badge, such as the session percentage.
struct Badge: View {
    let text: String
    let tone: Tone

    var body: some View {
        Text(text).font(.aui(12, .medium)).monospacedDigit()
            .foregroundStyle(tone.text)
            .padding(.horizontal, 7).frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tone.fill))
            .fixedSize()
    }
}

/// A gray period switch: the selected option sits on a small glass capsule.
struct PeriodSwitch<Option: Hashable>: View {
    let options: [Option]
    let label: (Option) -> String
    @Binding var selection: Option

    var body: some View {
        GlassGroup(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(options, id: \.self) { option in
                    let selected = option == selection
                    Button { selection = option } label: {
                        Text(label(option))
                            .font(.aui(12.5, selected ? .medium : .regular))
                            .foregroundStyle(selected ? AUI.ink : AUI.muted)
                            .padding(.horizontal, 10).frame(height: 26)
                            .modifier(SelectedGlass(selected: selected))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private struct SelectedGlass: ViewModifier {
        let selected: Bool

        @ViewBuilder
        func body(content: Content) -> some View {
            if selected { content.glass(in: Capsule()) } else { content }
        }
    }
}

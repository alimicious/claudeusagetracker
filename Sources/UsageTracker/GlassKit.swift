import AppKit
import SwiftUI

// GlassKit: Liquid Glass surfaces and controls, after the liquid-glass-menubar playbook (ShotShelf).
// On macOS 26 and later these are real glass; on older systems they fall back to the standard
// frosted material, so the app still runs on macOS 14 and 15. In a `--render` preview they draw
// stand-ins, because ImageRenderer can't capture glass.

enum GlassKit {
    /// The one accent, for the primary action.
    static let accent = NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1)  // #D97757
    static var accentColor: Color { Color(nsColor: accent) }

    static var hasGlass: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    /// The panel's surface: AppKit glass inside a glass container (glass renders its edge
    /// differently in and out of one), with `content` on top. Frosted material before macOS 26.
    static func surface(_ content: NSView, cornerRadius: CGFloat = 24) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            glass.autoresizingMask = [.width, .height]
            let container = NSGlassEffectContainerView()
            container.contentView = glass
            catchClicks(on: container, cornerRadius: cornerRadius)
            return container
        }
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = cornerRadius
        material.layer?.masksToBounds = true
        content.frame = material.bounds
        content.autoresizingMask = [.width, .height]
        material.addSubview(content)
        return material
    }

    /// Glass is drawn by the window server, not into the window's pixels, and macOS 26 lets clicks
    /// fall through a transparent window wherever its pixels are see-through. A practically
    /// invisible backing shaped like the glass gives every click something to land on.
    private static func catchClicks(on view: NSView, cornerRadius: CGFloat) {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        view.layer?.cornerRadius = cornerRadius
    }
}

// MARK: - Glass that previews

private struct GlassStandInsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside `GlassPreview.render`: glass wrappers draw stand-ins instead of real glass.
    var glassStandIns: Bool {
        get { self[GlassStandInsKey.self] }
        set { self[GlassStandInsKey.self] = newValue }
    }
}

extension View {
    /// Liquid Glass behind this view, in `shape`, optionally tinted and interactive.
    func glass(in shape: some Shape = Capsule(), tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassOrStandIn(shape: AnyShape(shape), tint: tint, interactive: interactive))
    }

    /// `.buttonStyle(.glass)`; pass `circle: true` for round icon buttons.
    func glassButtonStyle(circle: Bool = false) -> some View {
        modifier(GlassButtonOrStandIn(prominent: false, circle: circle, tint: nil))
    }

    /// `.buttonStyle(.glassProminent)` tinted with the accent: the primary call to action.
    func glassProminentButtonStyle(tint: Color = GlassKit.accentColor) -> some View {
        modifier(GlassButtonOrStandIn(prominent: true, circle: false, tint: tint))
    }
}

/// A `GlassEffectContainer` for neighbouring glass, so their edges render alike (and can merge).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content
    @Environment(\.glassStandIns) private var standIns

    var body: some View {
        if #available(macOS 26, *), !standIns {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

private struct GlassOrStandIn: ViewModifier {
    let shape: AnyShape
    let tint: Color?
    let interactive: Bool
    @Environment(\.glassStandIns) private var standIns

    func body(content: Content) -> some View {
        if standIns {
            content.background { StandInGlass(shape: shape, tint: tint) }
        } else if #available(macOS 26, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content.background { shape.fill(tint.map { AnyShapeStyle($0.opacity(0.3)) } ?? AnyShapeStyle(.quaternary)) }
        }
    }

    @available(macOS 26, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

private struct GlassButtonOrStandIn: ViewModifier {
    let prominent: Bool
    let circle: Bool
    let tint: Color?
    @Environment(\.glassStandIns) private var standIns

    func body(content: Content) -> some View {
        if standIns {
            content.buttonStyle(StandInButtonStyle(prominent: prominent, circle: circle, tint: tint))
        } else if #available(macOS 26, *) {
            if prominent {
                content.buttonStyle(.glassProminent).tint(tint)
            } else if circle {
                content.buttonStyle(.glass).buttonBorderShape(.circle)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent).tint(tint)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

// MARK: - Stand-ins (previews only)

/// Frosted fill, a hairline rim and a soft shadow: close enough to glass to judge a layout.
private struct StandInGlass: View {
    let shape: AnyShape
    var tint: Color?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let light = scheme == .light
        shape
            .fill(tint.map { $0.opacity(0.85) } ?? (light ? Color.white.opacity(0.62) : Color(white: 0.3).opacity(0.55)))
            .overlay { shape.stroke(light ? Color.white.opacity(0.95) : Color.white.opacity(0.16), lineWidth: 1) }
            .shadow(color: .black.opacity(light ? 0.08 : 0.25), radius: 5, y: 2)
    }
}

private struct StandInButtonStyle: ButtonStyle {
    let prominent: Bool
    let circle: Bool
    let tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        StandInButton(configuration: configuration, prominent: prominent, circle: circle, tint: tint)
    }
}

private struct StandInButton: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let circle: Bool
    let tint: Color?
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let small = controlSize == .small || controlSize == .mini
        configuration.label
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, circle ? (small ? 6 : 8) : (small ? 10 : 14))
            .padding(.vertical, circle ? (small ? 6 : 8) : (small ? 4 : 7))
            .background {
                StandInGlass(shape: circle ? AnyShape(Circle()) : AnyShape(Capsule()), tint: prominent ? tint : nil)
            }
    }
}

/// The panel's own glass in previews (in the app it's the AppKit `NSGlassEffectView`).
private struct StandInSurface: View {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let light = scheme == .light
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(light ? Color.white.opacity(0.5) : Color(white: 0.12).opacity(0.72))
            .overlay { shape.stroke(light ? Color.white.opacity(0.9) : Color.white.opacity(0.14), lineWidth: 1) }
            .shadow(color: .black.opacity(light ? 0.16 : 0.45), radius: 24, y: 10)
    }
}

/// Renders the panel for `--render`: on a stand-in glass surface over a wallpaper, light and dark
/// side by side. Each half draws under its own appearance, so dynamic colours resolve as on screen.
enum GlassPreview {
    @MainActor
    static func render(_ content: some View, width: CGFloat, cornerRadius: CGFloat = 24, to path: String) {
        var images: [NSImage] = []
        for (scheme, name) in [(ColorScheme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            let view = content
                .frame(width: width)
                .background { StandInSurface(cornerRadius: cornerRadius) }
                .padding(48)
                .background { wallpaper(scheme) }
                .environment(\.colorScheme, scheme)
                .environment(\.glassStandIns, true)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                if let image = renderer.nsImage { images.append(image) }
            }
        }
        let width = images.reduce(0) { $0 + $1.size.width }, height = images.map(\.size.height).max() ?? 0
        guard width > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(height * 2),
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        var x: CGFloat = 0
        for image in images {
            image.draw(in: NSRect(x: x, y: height - image.size.height, width: image.size.width, height: image.size.height))
            x += image.size.width
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// A soft desktop-like gradient, so the stand-in glass has something to sit on.
    private static func wallpaper(_ scheme: ColorScheme) -> LinearGradient {
        let colors: [Color] = scheme == .light
            ? [Color(red: 0.55, green: 0.70, blue: 1.00), Color(red: 0.78, green: 0.72, blue: 0.96), Color(red: 0.98, green: 0.78, blue: 0.88)]
            : [Color(red: 0.07, green: 0.09, blue: 0.24), Color(red: 0.22, green: 0.11, blue: 0.33), Color(red: 0.33, green: 0.11, blue: 0.28)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

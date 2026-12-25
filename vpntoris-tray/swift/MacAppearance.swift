import SwiftUI
import AppKit

// Apple's Liquid Glass, with system materials on macOS 13–15.
// Glass belongs to the panel itself and to what floats over its content: navigation,
// search, actions and live tunnels. Lists and forms sit on plain translucent fills,
// because glass stacked on glass turns text to mush.
// https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views

/// Neighbouring glass shapes in one group share a surface and melt into each other.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    var body: some View {
        if #available(macOS 26.0, *) { GlassEffectContainer(spacing: spacing) { content } } else { content }
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    let clear: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect((clear ? Glass.clear : .regular).tint(tint).interactive(interactive), in: shape)
        } else {
            content.background { shape.fill(.regularMaterial); if let tint { shape.fill(tint) } }.overlay(shape.stroke(Theme.hairline))
        }
    }
}

private struct GlassButton: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            // A tint would fill an ordinary glass button and make every action look like the main one.
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass).tint(nil).foregroundStyle(.primary) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}

extension View {
    func glass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false, clear: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive, clear: clear))
    }
    func nativeGlassButton(prominent: Bool = false) -> some View { modifier(GlassButton(prominent: prominent)) }
    /// A bar above scrolling content. The panel has no opaque background, so the system's
    /// scroll edge effect has nothing to blur against; rows dissolve below the bar instead.
    func floatingTop<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        VStack(spacing: 0) {
            bar()
            frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10); Color.black }.ignoresSafeArea(edges: .bottom) }
        }
    }
    /// Rows dissolve at the panel's lower edge instead of being cut by it.
    func fadingBottom(_ height: CGFloat = 30) -> some View {
        mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height) }.ignoresSafeArea() }
    }
}

// MARK: - Where a view is shown

/// The same pages serve the menu bar panel and the large window.
enum AppSurface { case panel, window }

private struct AppSurfaceKey: EnvironmentKey { static let defaultValue = AppSurface.window }
extension EnvironmentValues {
    var surface: AppSurface {
        get { self[AppSurfaceKey.self] }
        set { self[AppSurfaceKey.self] = newValue }
    }
}

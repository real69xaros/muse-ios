import SwiftUI

/// iOS 26+ look (Liquid Glass) with fallbacks for older iOS. All iOS 26 calls sit behind both a
/// compiler check (builds with older Xcode) and #available (runs on iOS 16+).
enum Native {
    /// True when the system draws Liquid Glass (iOS 26 SDK and an iOS 26+ phone).
    static var glass: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { return true }
        #endif
        return false
    }
}

extension View {
    /// Liquid Glass behind the view on iOS 26+, a blurred material before that.
    func museGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            var g = Glass.regular
            if let tint { g = g.tint(tint) }
            if interactive { g = g.interactive() }
            return AnyView(self.glassEffect(g, in: shape))
        }
        #endif
        return AnyView(self.background(.ultraThinMaterial, in: shape))
    }

    func museGlass(tint: Color? = nil, interactive: Bool = false) -> some View {
        museGlass(Capsule(), tint: tint, interactive: interactive)
    }

    /// Round glass button look for icon buttons (falls back to a soft circle).
    @ViewBuilder
    func glassCircle(size: CGFloat, tint: Color? = nil) -> some View {
        self.frame(width: size, height: size)
            .contentShape(Circle())
            .museGlass(Circle(), tint: tint, interactive: true)
    }

    /// Light haptic tap when `trigger` changes (iOS 17+).
    @ViewBuilder
    func haptic<T: Equatable>(_ trigger: T, impact: Bool = false) -> some View {
        if #available(iOS 17, *) {
            self.sensoryFeedback(impact ? .impact(weight: .medium) : .selection, trigger: trigger)
        } else {
            self
        }
    }

    /// SF Symbols morph into each other (play ↔ pause) instead of jumping (iOS 17+).
    @ViewBuilder
    func symbolMorph() -> some View {
        if #available(iOS 17, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }

    /// A little bounce when `value` changes (heart, shuffle, repeat) (iOS 17+).
    @ViewBuilder
    func symbolBounce<T: Equatable>(_ value: T) -> some View {
        if #available(iOS 17, *) {
            self.symbolEffect(.bounce, value: value)
        } else {
            self
        }
    }
}

/// Buttons that shrink a little while pressed, like system controls.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.9
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

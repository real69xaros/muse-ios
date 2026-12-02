import SwiftUI

/// The old cover burns away (CoverBurn.metal) while the next one appears from behind.
@available(iOS 17, *)
private struct BurnModifier: ViewModifier, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = Float(progress)
        return content.visualEffect { view, proxy in
            view.layerEffect(
                ShaderLibrary.museBurn(.float(p), .float2(proxy.size)),
                maxSampleOffset: .zero,
                isEnabled: p > 0
            )
        }
    }
}

/// Older iOS: the old cover fades and grows a little instead.
private struct FadeGrowModifier: ViewModifier {
    var progress: Double
    func body(content: Content) -> some View {
        content.opacity(1 - progress).scaleEffect(1 + 0.06 * progress).blur(radius: 8 * progress)
    }
}

extension AnyTransition {
    static var coverBurn: AnyTransition {
        // the next cover is already there behind the burning one
        let insertion = AnyTransition.scale(scale: 0.97)
        if #available(iOS 17, *) {
            return .asymmetric(insertion: insertion, removal: .modifier(active: BurnModifier(progress: 1), identity: BurnModifier(progress: 0)))
        }
        return .asymmetric(insertion: insertion, removal: .modifier(active: FadeGrowModifier(progress: 1), identity: FadeGrowModifier(progress: 0)))
    }
}

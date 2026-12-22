import SwiftUI
import VolWinCore

/// Wraps `GlassEffectContainer` on macOS 26+ (Xcode 26 / Swift 6.2+) so neighboring
/// Liquid Glass controls merge smoothly and batch-render in a single pass.
/// Falls back cleanly on older SDKs / macOS 14–15.
public struct VolGlassGroup<Content: View>: View {
    public let spacing: CGFloat?
    @ViewBuilder public let content: () -> Content

    public init(spacing: CGFloat? = 8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

public extension View {
    /// Applies true macOS 26+ Liquid Glass for interactive controls (pills, icon buttons,
    /// floating toggles), with a clean translucent fallback on older SDKs / macOS 14–15.
    @ViewBuilder
    func volGlassControl<S: InsettableShape>(
        style: GlassStyleOption = .regular,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base: Glass = (style == .clear) ? .clear : .regular
            let tinted = tint != nil ? base.tint(tint) : base
            let finalGlass = interactive ? tinted.interactive(true) : tinted
            self.glassEffect(finalGlass, in: shape)
        } else {
            self
                .background(
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay(
                            shape.fill(tint?.opacity(0.20) ?? Color.clear)
                        )
                )
                .overlay(
                    shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                )
        }
        #else
        self
            .background(
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(
                        shape.fill(tint?.opacity(0.20) ?? Color.clear)
                    )
            )
            .overlay(
                shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
        #endif
    }
}

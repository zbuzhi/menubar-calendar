import SwiftUI

// Explicit wrapper alias also supports SDKs that introduce a State macro.
typealias LocalState<Value> = SwiftUI.State<Value>

struct VisualMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView(); view.material = .popover; view.blendingMode = .behindWindow; view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
struct PanelBackground: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private var opaqueBackground: Bool { state.preferences.material == "solid" || reduceTransparency || contrast == .increased }
    private var usesLiquidGlass: Bool {
        if #available(macOS 26.0, *) { return state.preferences.material == "glass" }
        return false
    }
    var body: some View {
        ZStack {
            if opaqueBackground {
                Color(white:scheme == .dark ? 0.075 : 0.98)
            } else if usesLiquidGlass {
                nativeGlass
            } else { VisualMaterial() }
            if !opaqueBackground {
                (scheme == .dark ? Color.black : Color.white).opacity(usesLiquidGlass ? pow(state.preferences.backing,1.8) * 0.78 : state.preferences.backing * 0.85)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius:22,style:.continuous))
        // Native Liquid Glass already draws its optical rim. Do not add another border.
        .overlay {
            if !usesLiquidGlass || opaqueBackground {
                RoundedRectangle(cornerRadius:22)
                    .strokeBorder(contrast == .increased ? Color.primary.opacity(0.6) : Color.white.opacity(scheme == .dark ? 0.12 : 0.45),
                                  lineWidth:contrast == .increased ? 1 : 0.6)
            }
        }
    }
    @ViewBuilder private var nativeGlass: some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = state.preferences.glassStyle == "regular" ? .regular : .clear
            let strength = min(1,max(0,state.preferences.glassTint ?? 0))
            Color.clear.glassEffect(glass.tint(strength > 0 ? state.selectionColor.opacity(strength * 0.18) : nil), in:RoundedRectangle(cornerRadius:22))
        }
    }
}
struct Surface: ViewModifier {
    func body(content: Content) -> some View { content.modifier(SettingsCard()) }
}
extension View { func surface() -> some View { modifier(Surface()) } }

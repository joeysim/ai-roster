import SwiftUI
import AppKit

/// `AIROSTER_LEGACY_GLASS=1` forces the pre-macOS 26 rendering path (used by
/// the offscreen screen-dump harness: native glassEffect layers are not
/// capturable by `cacheDisplay`).
enum GlassStyle {
    static let forceLegacy = ProcessInfo.processInfo.environment["AIROSTER_LEGACY_GLASS"] == "1"
}

// MARK: - Cross-version Liquid Glass helpers
//
// macOS 26: native SwiftUI glass (.glassEffect / GlassEffectContainer /
// .glassEffectID). macOS 14–15: NSVisualEffectView + gradient highlights with
// the same geometry, so the layout doesn't change between versions.

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        apply(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        apply(view)
    }

    private func apply(_ view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blending
        view.state = .active
    }
}

/// Translucent bubble used for hover tooltips.
struct GlassBubble: ViewModifier {
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if GlassStyle.forceLegacy {
            legacy(content, shape: shape)
        } else if #available(macOS 26.0, *) {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: shape)
        } else {
            legacy(content, shape: shape)
        }
    }

    private func legacy(_ content: Content, shape: RoundedRectangle) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                ZStack {
                    VisualEffectView(material: .hudWindow, blending: .withinWindow)
                    LinearGradient(
                        colors: [.white.opacity(0.22), .white.opacity(0.06)],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .clipShape(shape)
            }
            .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
    }
}

extension View {
    func glassBubble(cornerRadius: CGFloat = 12) -> some View {
        modifier(GlassBubble(cornerRadius: cornerRadius))
    }
}

// MARK: - Glass segmented control

struct GlassSegmentedControl<Value: Hashable & Sendable>: View {
    struct Option {
        let title: String
        let value: Value
    }

    let options: [Option]
    @Binding var selection: Value
    var fontSize: CGFloat = 10.5
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if GlassStyle.forceLegacy {
                legacyGlass
            } else if #available(macOS 26.0, *) {
                liquidGlass
            } else {
                legacyGlass
            }
        }
    }

    @available(macOS 26.0, *)
    private var liquidGlass: some View {
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(options, id: \.value) { option in
                    let selected = option.value == selection
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                            selection = option.value
                        }
                    } label: {
                        label(option, selected: selected)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(selected ? .regular.interactive() : .identity, in: Capsule())
                    .glassEffectID(option.value, in: namespace)
                }
            }
        }
    }

    private var legacyGlass: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                        selection = option.value
                    }
                } label: {
                    label(option, selected: selected)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(LinearGradient(
                                        colors: [.white.opacity(0.50), .white.opacity(0.22)],
                                        startPoint: .top, endPoint: .bottom
                                    ))
                                    .shadow(color: .black.opacity(0.30), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: namespace)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.12)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
    }

    private func label(_ option: Option, selected: Bool) -> some View {
        Text(option.title)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.62))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .contentShape(Capsule())
    }
}

// MARK: - Glass circle icon button

struct GlassIconButton: View {
    let systemName: String
    let help: String
    var spinning: Bool = false
    var onHover: ((Bool) -> Void)?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(spinning && !reduceMotion ? .easeInOut(duration: 0.7) : nil, value: spinning)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(GlassCircleButtonSurface(hovering: hovering))
        .foregroundStyle(Color.primary.opacity(hovering ? 1 : 0.85))
        .onHover { hovering = $0; onHover?($0) }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct GlassCircleButtonSurface: ViewModifier {
    let hovering: Bool

    func body(content: Content) -> some View {
        if GlassStyle.forceLegacy {
            legacy(content)
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            legacy(content)
        }
    }

    private func legacy(_ content: Content) -> some View {
        content
            .background(Circle().fill(LinearGradient(
                colors: [
                    .white.opacity(hovering ? 0.34 : 0.22),
                    .white.opacity(hovering ? 0.14 : 0.08),
                ],
                startPoint: .top, endPoint: .bottom
            )))
            .overlay(Circle().strokeBorder(.white.opacity(0.26), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

// MARK: - Glass pill button style

struct GlassPillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if GlassStyle.forceLegacy {
                legacy(configuration)
            } else if #available(macOS 26.0, *) {
                configuration.label
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .glassEffect(
                        prominent ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
                        in: Capsule()
                    )
            } else {
                legacy(configuration)
            }
        }
        .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }

    private func legacy(_ configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Capsule().fill(LinearGradient(
                colors: [
                    .white.opacity(prominent ? 0.92 : 0.20),
                    .white.opacity(prominent ? 0.72 : 0.08),
                ],
                startPoint: .top, endPoint: .bottom
            )))
            .overlay(Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 1))
            .foregroundStyle(prominent ? Color.black : Color.primary)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

// MARK: - Hover-glass row surface

extension View {
    /// Floating glass capsule that appears under the pointer.
    func glassHoverRow(_ hovering: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return self
            .background(
                shape.fill(LinearGradient(
                    colors: [
                        .white.opacity(hovering ? 0.22 : 0),
                        .white.opacity(hovering ? 0.10 : 0),
                    ],
                    startPoint: .top, endPoint: .bottom
                ))
            )
            .overlay(shape.strokeBorder(.white.opacity(hovering ? 0.28 : 0), lineWidth: 1))
            .shadow(color: .black.opacity(hovering ? 0.25 : 0), radius: 6, y: 2)
            .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

// MARK: - Usage bar (glowing gradient fill on a glass track)

enum UsageTint {
    case green, yellow, red, secondary

    var base: Color {
        switch self {
        case .green: .green
        case .yellow: .yellow
        case .red: .red
        case .secondary: .secondary
        }
    }

    var gradient: [Color] {
        switch self {
        case .green:
            [Color(red: 0.20, green: 0.78, blue: 0.35), Color(red: 0.56, green: 0.96, blue: 0.65)]
        case .yellow:
            [Color(red: 1.0, green: 0.70, blue: 0.0), Color(red: 1.0, green: 0.88, blue: 0.40)]
        case .red:
            [Color(red: 1.0, green: 0.23, blue: 0.19), Color(red: 1.0, green: 0.54, blue: 0.50)]
        case .secondary:
            [Color.secondary.opacity(0.6), Color.secondary.opacity(0.35)]
        }
    }
}

func usageTint(_ percent: Double) -> UsageTint {
    if percent > 90 { return .red }
    if percent > 70 { return .yellow }
    return .green
}

func lanesTint(inUse: Int, limit: Int, saturated: Bool?) -> UsageTint {
    if saturated == true || (limit > 0 && inUse >= limit) { return .red }
    if limit > 0, Double(inUse) / Double(limit) >= 0.7 { return .yellow }
    return .green
}

struct UsageBar: View {
    let fraction: Double
    let tint: UsageTint
    var accessibilityText: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                Capsule()
                    .fill(LinearGradient(colors: tint.gradient, startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.7
                    ))
                    .shadow(color: tint.base.opacity(0.5), radius: 5)
                    .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.55), value: fraction)
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? "")
    }
}

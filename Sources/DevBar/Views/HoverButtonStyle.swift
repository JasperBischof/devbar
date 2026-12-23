import SwiftUI

/// Button look with hover and pressed states, which macOS doesn't draw for the built-in styles used in a panel.
/// Always 28 pt high: the default control size on macOS and the minimum on iOS.
struct HoverButtonStyle: ButtonStyle {
    enum Kind {
        /// No background until hovered.
        case plain
        case bordered
        /// The one preferred action on a screen.
        case prominent
    }

    static let height: CGFloat = 28
    static let padding: CGFloat = 8
    /// Space between a highlight and the edge of the panel, as in the system's own menu bar panels.
    static let inset: CGFloat = 5

    var kind = Kind.plain
    var isIcon = false

    func makeBody(configuration: Configuration) -> some View {
        HoverReader { isHovered, isEnabled in
            configuration.label
                .lineLimit(1)
                .foregroundStyle(foreground(configuration))
                .padding(.horizontal, isIcon ? 0 : Self.padding)
                .frame(width: isIcon ? Self.height : nil, height: Self.height)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 6)
                    if kind == .prominent { shape.fill(Color.accentColor) }
                    shape.fill(overlay(isHovered: isHovered, isPressed: configuration.isPressed))
                }
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
        }
    }

    private func foreground(_ configuration: Configuration) -> Color {
        if kind == .prominent { return .white }
        return configuration.role == .destructive ? .red : .primary
    }

    private func overlay(isHovered: Bool, isPressed: Bool) -> Color {
        if kind == .prominent { return .black.opacity(isPressed ? 0.24 : isHovered ? 0.12 : 0) }
        let base = kind == .bordered ? 0.07 : 0
        return .primary.opacity(base + (isPressed ? 0.18 : isHovered ? 0.09 : 0))
    }
}

/// A full-width list row that is itself a button.
struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverReader { isHovered, _ in
            configuration.label
                .contentShape(Rectangle())
                .rowHighlight(opacity: configuration.isPressed ? 0.18 : isHovered ? 0.1 : 0)
        }
    }
}

/// Holds the hover state, which a button style can't keep itself. Disabled controls never count as hovered.
private struct HoverReader<Content: View>: View {
    @ViewBuilder let content: (_ isHovered: Bool, _ isEnabled: Bool) -> Content
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        content(isHovered && isEnabled, isEnabled).onHover { isHovered = $0 }
    }
}

extension ButtonStyle where Self == HoverButtonStyle {
    static var hoverPlain: Self { .init() }
    static var hoverBordered: Self { .init(kind: .bordered) }
    static var hoverProminent: Self { .init(kind: .prominent) }
    static var hoverIcon: Self { .init(isIcon: true) }
}

extension View {
    /// Rounded and inset from the panel's edges, like the rows in the Wi-Fi menu.
    func rowHighlight(opacity: Double) -> some View {
        background {
            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(opacity))
                .padding(.horizontal, HoverButtonStyle.inset)
        }
    }

    /// The hover look of `.hoverIcon` for a menu, which ignores custom button styles on macOS 13.
    func hoverIconBackground() -> some View {
        HoverReader { isHovered, _ in
            frame(width: HoverButtonStyle.height, height: HoverButtonStyle.height)
                .background(Color.primary.opacity(isHovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
    }
}

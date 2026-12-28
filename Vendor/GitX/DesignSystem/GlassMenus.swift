import SwiftUI

/// A single tint over the native blur in popovers, sheets and floating AppKit panels.
struct GlassMenuTint: View {
    // AppKit panels have a darker material than the corresponding SwiftUI popovers.
    var onPanel = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        if reduceTransparency {
            Color(hex: dark ? 0x252630 : 0xF8F9FC)
        } else {
            LinearGradient(
                colors: dark
                    ? [Color(hex: 0x313240).opacity(0.54), Color(hex: 0x1C1E28).opacity(0.62)]
                    : [.white.opacity(0.74), Color(hex: 0xF7F8FF).opacity(0.52)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .background(onPanel && !dark ? Color.white.opacity(0.30) : Color.clear)
        }
    }
}

extension View {
    func glassFloatingSurface<S: Shape>(in shape: S) -> some View {
        background {
            GlassMenuTint()
                .background(.ultraThinMaterial)
                .clipShape(shape)
                .allowsHitTesting(false)
        }
    }

    func glassFieldSurface(cornerRadius: CGFloat = 10, border: Color? = nil) -> some View {
        background {
            GlassFieldSurface(cornerRadius: cornerRadius, border: border)
                .allowsHitTesting(false)
        }
    }

    func glassMenuSelected(_ selected: Bool) -> some View {
        environment(\.glassMenuSelected, selected)
    }

    func glassPopoverSurface() -> some View {
        background {
            // Extend into the native popover arrow without changing the content size.
            GlassMenuTint().ignoresSafeArea().padding(-16).allowsHitTesting(false)
        }
        .presentationBackground(.ultraThinMaterial)
    }

    func glassMenuScrollLimit(_ maximum: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            fixedSize(horizontal: false, vertical: true)
            ScrollView {
                self
            }
            .scrollContentBackground(.hidden)
            .frame(height: maximum)
        }
        .frame(maxHeight: maximum)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct GlassMenuCheckmark: View {
    var tint: Color? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(tint ?? (scheme == .dark ? Color(hex: 0xBBA7FF) : GitXTheme.accentColor(for: 5)))
            .accessibilityHidden(true)
    }
}

struct GlassMenuHighlight: View {
    var hovered: Bool
    var selected = false
    var destructive = false
    var tint = GitXTheme.accentColor(for: 5)
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        if selected || (hovered && destructive) {
            let accent = destructive ? Color(hex: 0xEF4444) : tint
            shape.fill(accent.opacity(dark ? 0.26 : 0.12))
                .overlay { shape.strokeBorder(accent.opacity(dark ? 0.24 : 0.13)) }
        } else if hovered {
            shape.fill(.white.opacity(dark ? 0.10 : 0.85))
                .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
        }
    }
}

private struct GlassFieldSurface: View {
    let cornerRadius: CGFloat
    let border: Color?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill = reduceTransparency
            ? Color(hex: dark ? 0x32343E : 0xFFFFFF)
            : Color.white.opacity(dark ? 0.08 : 0.76)
        shape.fill(fill)
            .shadow(color: .black.opacity(dark ? 0 : 0.05), radius: 3, y: 1)
            .overlay { shape.strokeBorder(border ?? GitXTheme.cardBorder(scheme: scheme)) }
    }
}

struct GlassMenuSearchField: ViewModifier {
    let focused: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .font(.system(size: 12.5))
            .padding(.horizontal, 11)
            .frame(height: 34)
            .glassFieldSurface(border: focused ? GitXTheme.accentColor(for: 5).opacity(dark ? 0.48 : 0.27) : nil)
    }
}

private extension EnvironmentValues {
    @Entry var glassMenuSelected = false
    @Entry var expandedMenuTitle: Binding<String?> = .constant(nil)
}

struct GlassMenuList<Actions: View>: View {
    var width: CGFloat = 272
    var maxHeight: CGFloat = 420
    let dismiss: () -> Void
    @ViewBuilder let actions: Actions
    // Keep expansion when the content grows past the scroll limit and changes containers.
    @State private var expandedTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            actions
        }
        .buttonStyle(GlassMenuActionStyle(dismiss: dismiss))
        .labelStyle(GlassMenuLabelStyle())
        .foregroundStyle(.primary)
        .font(.system(size: 12.5))
        .environment(\.expandedMenuTitle, $expandedTitle)
        .glassMenuScrollLimit(maxHeight - 16)
        .padding(8)
        .frame(width: width)
    }
}

private struct GlassMenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 9) {
            configuration.icon
                .font(.system(size: 12, weight: .medium))
                .frame(width: 16)
                .foregroundStyle(.secondary)
            configuration.title
        }
    }
}

private struct GlassMenuActionStyle: PrimitiveButtonStyle {
    let dismiss: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        GlassMenuActionButton(configuration: configuration, dismiss: dismiss)
    }
}

private struct GlassMenuActionButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let dismiss: () -> Void
    @Environment(\.glassMenuSelected) private var selected
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        let destructive = configuration.role == .destructive
        let warning = Color(hex: scheme == .dark ? 0xFF9189 : 0xCC3434)
        Button(role: configuration.role) {
            guard enabled else { return }
            dismiss()
            configuration.trigger()
        } label: {
            HStack(spacing: 8) {
                configuration.label
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(destructive ? warning : Color.primary)
                if selected {
                    Spacer(minLength: 0)
                    GlassMenuCheckmark()
                }
            }
            .opacity(enabled ? 1 : 0.48)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 1)
            .background {
                GlassMenuHighlight(hovered: hovered && enabled, selected: selected, destructive: destructive)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}

/// A dropdown keeps its original toolbar label and presents the same menu rows as a right click.
struct GlassDropdown<Actions: View, Label: View>: View {
    var width: CGFloat = 272
    @ViewBuilder let content: () -> Actions
    @ViewBuilder let label: () -> Label
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            GlassMenuList(width: width, dismiss: { presented = false }, actions: content)
                .glassPopoverSurface()
        }
    }
}

struct GlassMenuSection<Actions: View>: View {
    let title: String
    @ViewBuilder let actions: Actions

    init(_ title: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.actions = actions()
    }

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        actions
    }
}

struct GlassSubmenu<Actions: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let actions: () -> Actions
    @Environment(\.expandedMenuTitle) private var expandedTitle
    private var expanded: Bool { expandedTitle.wrappedValue == title }
    @State private var hovered = false

    init(_ title: String, icon: String = "folder", @ViewBuilder actions: @escaping () -> Actions) {
        self.title = title
        self.icon = icon
        self.actions = actions
    }

    var body: some View {
        Button { expandedTitle.wrappedValue = expanded ? nil : title } label: {
            HStack(spacing: 8) {
                Label(title, systemImage: icon)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .frame(minHeight: 32)
            .padding(.horizontal, 10)
            .background { GlassMenuHighlight(hovered: hovered, selected: expanded) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityValue(expanded ? L10n.t("已展开", "Expanded") : L10n.t("已收起", "Collapsed"))
        if expanded {
            VStack(alignment: .leading, spacing: 2) { actions() }
                .padding(.leading, 14)
        }
    }
}

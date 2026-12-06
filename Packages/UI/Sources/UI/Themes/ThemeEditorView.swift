import AppKit
import Features
import SwiftUI

/// The editor of a user theme in Settings ▸ Appearance. Every change goes to the store at once,
/// so the panes and the preview follow live; the store writes the file a moment later.
struct ThemeEditorView: View {
    let store: ThemeStore
    let theme: Theme

    /// Font families installed on this Mac, read once (the list is long and doesn't change often).
    private static let fontFamilies = NSFontManager.shared.availableFontFamilies

    var body: some View {
        Section(String(localized: "Theme", bundle: .module)) {
            TextField(String(localized: "Name", bundle: .module), text: binding(\.name))
            Picker(String(localized: "Appearance", bundle: .module), selection: binding(\.appearance)) {
                ForEach(ThemeAppearance.allCases) { Text($0.title).tag($0) }
            }
            Picker(String(localized: "Font", bundle: .module), selection: binding(\.font.name)) {
                Text(String(localized: "System", bundle: .module)).tag(String?.none)
                Divider()
                ForEach(Self.fontFamilies, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            Stepper(value: binding(\.font.size), in: ThemeFont.sizeRange, step: 1) {
                Text(String(localized: "Font size: \(Int(theme.font.size)) pt", bundle: .module))
            }
            Picker(String(localized: "Row density", bundle: .module), selection: binding(\.density)) {
                ForEach(RowDensity.allCases) { Text($0.title).tag($0) }
            }
        }
        Section(String(localized: "Colors", bundle: .module)) {
            ForEach(ThemeColorRole.allCases) { role in
                colorRow(role)
            }
        }
    }

    private func colorRow(_ role: ThemeColorRole) -> some View {
        let isSystem = theme.colors[role] == .system
        return HStack {
            ColorPicker(role.title, selection: colorBinding(role), supportsOpacity: !role.isForeground)
            Button(String(localized: "Use System", bundle: .module)) {
                var changed = theme
                changed.colors[role] = .system
                apply(changed)
            }
            .disabled(isSystem)
            .accessibilityLabel(String(localized: "Use the system color for \(role.title)", bundle: .module))
        }
        .accessibilityValue(isSystem
            ? String(localized: "System color", bundle: .module)
            : theme.colors[role].string)
    }

    /// Reads and writes one property of the theme. `WritableKeyPath` names a property
    /// (`\.font.size`), so one helper serves every field.
    private func binding<Value>(_ keyPath: WritableKeyPath<Theme, Value>) -> Binding<Value> {
        Binding(
            get: { theme[keyPath: keyPath] },
            set: { value in
                var changed = theme
                changed[keyPath: keyPath] = value
                apply(changed)
            }
        )
    }

    /// The color picker shows the slot's current color (the system one too); picking one stores
    /// it as a fixed sRGB color.
    private func colorBinding(_ role: ThemeColorRole) -> Binding<Color> {
        Binding(
            get: { PaneTheme(theme: theme).swiftUIColor(role) },
            set: { color in
                guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                var changed = theme
                changed.colors[role] = .custom(RGBAColor(
                    red: srgb.redComponent, green: srgb.greenComponent,
                    blue: srgb.blueComponent, alpha: srgb.alphaComponent
                ))
                apply(changed)
            }
        )
    }

    private func apply(_ changed: Theme) {
        // Only user themes reach the editor, and they are in the store, so this can't fail.
        try? store.update(changed)
    }
}

import AppKit
import Features
import Observation

/// The app's theme state for views: the ``ThemeStore`` plus the system's "Increase contrast"
/// setting, combined into the ``paneTheme`` panes draw with.
///
/// One instance is shared by all windows and Settings. Views get it from the SwiftUI environment
/// (`.environment(controller)`), so a change re-renders every pane without a restart.
@MainActor
@Observable
public final class ThemeController {
    /// The themes and the selection.
    public let store: ThemeStore
    /// The system's "Increase contrast" setting: user colors must then reach WCAG AA contrast.
    private(set) var increaseContrast: Bool
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// Creates the controller. `increaseContrast` is read from the system unless given (tests).
    public init(store: ThemeStore, increaseContrast: Bool? = nil) {
        self.store = store
        self.increaseContrast = increaseContrast
            ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard increaseContrast == nil else { return }
        observeSystem()
    }

    /// The selected theme, checked for contrast, ready to draw.
    public var paneTheme: PaneTheme {
        drawable(store.selectedTheme)
    }

    /// `theme` checked for contrast (for the Settings preview of a theme that isn't selected).
    public func drawable(_ theme: Theme) -> PaneTheme {
        let appearance = PaneTheme(theme: theme).appearance ?? NSApp?.effectiveAppearance
        let adjusted = ThemeContrast.adjusted(theme, increaseContrast: increaseContrast) { role, color in
            Self.resolve(PaneTheme.nsColor(color, role: role), in: appearance)
        }
        return PaneTheme(theme: adjusted)
    }

    /// Reads the Themes folder again (on launch, and when the app becomes active, so files edited
    /// in another app show up).
    public func reload() async {
        await store.reload()
    }

    /// Changes the contrast setting (the system notification calls this; tests call it directly).
    func setIncreaseContrast(_ value: Bool) {
        increaseContrast = value
    }

    /// The sRGB value `color` has when drawn in `appearance`. Dynamic system colors only have a
    /// concrete value inside `performAsCurrentDrawingAppearance`.
    private static func resolve(_ color: NSColor, in appearance: NSAppearance?) -> RGBAColor? {
        var resolved: NSColor?
        if let appearance {
            appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) }
        } else {
            resolved = color.usingColorSpace(.sRGB)
        }
        guard let resolved else { return nil }
        return RGBAColor(
            red: resolved.redComponent, green: resolved.greenComponent,
            blue: resolved.blueComponent, alpha: resolved.alphaComponent
        )
    }

    private func observeSystem() {
        Task { await reload() } // the first read of the Themes folder
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // `queue: .main` runs this on the main thread; `assumeIsolated` tells the compiler so.
            MainActor.assumeIsolated {
                self?.setIncreaseContrast(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.reload() }
            }
        })
    }
}

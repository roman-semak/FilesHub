import AppKit
import Core
import VFS

/// The viewer and editor windows opened from one file manager window. It keeps them alive while
/// they're open, and brings an existing window forward instead of opening a file twice.
@MainActor
public final class ViewerCenter {
    private var controllers: [ViewerWindowController] = []

    /// Creates an empty center.
    public init() {}

    /// The open windows' models (oldest first).
    public var models: [ViewerModel] {
        controllers.map(\.model)
    }

    /// Opens `path` in the viewer (`editing: false`, F3) or the built-in editor (⇧F4).
    @discardableResult
    public func open(_ path: VFSPath, on provider: any FileSystemProvider, editing: Bool) -> ViewerModel {
        if let existing = controllers.first(where: {
            $0.model.path == path && $0.model.provider.id == provider.id && $0.model.wantsEditing == editing
        }) {
            existing.showWindow(nil)
            return existing.model
        }
        let model = ViewerModel(provider: provider, path: path, editing: editing)
        let controller = ViewerWindowController(model: model)
        controller.onClose = { [weak self] closed in
            self?.controllers.removeAll { $0 === closed }
        }
        controllers.append(controller)
        controller.present()
        return model
    }

    /// Before the app quits: asks about every editor with unsaved changes.
    /// - Returns: `false` if the user cancelled (the app must not quit).
    public static func reviewUnsavedEditors() async -> Bool {
        let dirty = NSApp.windows
            .compactMap { $0.windowController as? ViewerWindowController }
            .filter(\.model.isDirty)
        for controller in dirty {
            controller.showWindow(nil)
            guard await controller.confirmClose() else { return false }
        }
        return true
    }
}

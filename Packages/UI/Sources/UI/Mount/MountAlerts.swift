import SwiftUI

extension DualPaneViewModel {
    /// Handles a click or menu choice on a mounted volume in the sidebar.
    func handle(_ action: SidebarView.MountAction) {
        switch action {
        case let .reveal(volume): revealInFinder(volume)
        case let .unmount(volume): unmount(volume)
        }
    }
}

extension View {
    /// Shows why mounting or unmounting failed.
    func mountAlerts(_ model: DualPaneViewModel) -> some View {
        alert(
            // The message names the volume and says what failed ("macOS couldn't mount …", "… is in use").
            model.mountFailure?.message ?? "",
            isPresented: Binding(
                get: { model.mountFailure != nil },
                set: {
                    if !$0 {
                        model.mountFailure = nil
                    }
                }
            ),
            presenting: model.mountFailure
        ) { _ in
            Button(String(localized: "OK", bundle: .module)) { model.mountFailure = nil }
        } message: { failure in
            Text(failure.detail ?? "")
        }
    }
}

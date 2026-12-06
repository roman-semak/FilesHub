import SwiftUI

extension View {
    /// The Uninstall App review sheet and its alerts (refused app, failure, partial result).
    func uninstallerSheets(_ model: DualPaneViewModel) -> some View {
        sheet(item: Binding(get: { model.uninstaller }, set: {
            if $0 == nil {
                model.dismissUninstaller()
            }
        })) { uninstaller in
            UninstallerSheet(model: uninstaller, window: model)
        }
        .alert(
            model.uninstallNotice?.title ?? "",
            isPresented: Binding(
                get: { model.uninstallNotice != nil },
                set: {
                    if !$0 {
                        model.uninstallNotice = nil
                    }
                }
            ),
            presenting: model.uninstallNotice
        ) { notice in
            if notice.quitBundleIdentifier != nil, let name = notice.appName {
                Button(String(localized: "Quit “\(name)”", bundle: .module)) { model.quitApp(for: notice) }
            }
            Button(String(localized: "OK", bundle: .module), role: .cancel) { model.uninstallNotice = nil }
        } message: { notice in
            Text(notice.message)
        }
    }
}

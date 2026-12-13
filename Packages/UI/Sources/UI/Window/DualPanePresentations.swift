import SwiftUI

/// The sheets of a window.
///
/// The bindings are separate, explicitly typed properties: inline `Binding(get:set:)` closures in a
/// long modifier chain make older Swift compilers give up on type-checking the view.
struct DualPaneSheets: ViewModifier {
    let model: DualPaneViewModel

    func body(content: Content) -> some View {
        content
            .operationsSheets(model.operations)
            .sheet(item: prompt) { prompt in
                OperationPromptSheet(prompt: prompt, model: model)
                    // A new draft (e.g. one with an error) keeps the typed text: same id, same view.
                    .id(prompt.id)
            }
            .sheet(item: compareSession) { session in
                CompareSheet(model: session, onClose: model.closeCompare)
            }
            .sheet(isPresented: isSearchShown) {
                if let search = model.searchModel {
                    SearchSheet(
                        model: search, onReveal: model.reveal, onShowResults: model.showSearchResultsInPane,
                        onClose: model.closeSearch
                    )
                }
            }
            .sheet(item: batchRename) { batch in
                BatchRenameSheet(model: batch, window: model)
            }
            .uninstallerSheets(model)
            .sheet(item: serverSheet) { sheet in
                if let servers = model.servers {
                    ServersSheet(window: model, servers: servers, mode: sheet, startedInList: sheet == .list)
                }
            }
            .commandPalette(model)
    }

    private var prompt: Binding<OperationPrompt?> {
        Binding(get: { model.prompt }, set: {
            if $0 == nil {
                model.dismissPrompt()
            }
        })
    }

    private var compareSession: Binding<CompareModel?> {
        Binding(get: { model.compareSession }, set: {
            if $0 == nil {
                model.closeCompare()
            }
        })
    }

    private var isSearchShown: Binding<Bool> {
        Binding(get: { model.isSearchShown }, set: {
            if !$0 {
                model.closeSearch()
            }
        })
    }

    private var batchRename: Binding<BatchRenameModel?> {
        Binding(get: { model.batchRename }, set: {
            if $0 == nil {
                model.dismissBatchRename()
            }
        })
    }

    private var serverSheet: Binding<ServerSheet?> {
        Binding(get: { model.serverSheet }, set: { model.serverSheet = $0 })
    }
}

/// The questions and error alerts of a window.
struct DualPaneAlerts: ViewModifier {
    let model: DualPaneViewModel
    @Environment(\.controlActiveState) private var controlActiveState

    func body(content: Content) -> some View {
        content
            // Only the key window shows connection questions, and not while a servers sheet is up
            // (that sheet shows them itself).
            .authPrompts(model.authPrompts, isEnabled: controlActiveState == .key && model.serverSheet == nil)
            .remoteEditAlerts(model.remoteEdits, isEnabled: controlActiveState == .key)
            .alert(connectionTitle, isPresented: hasConnectionError, presenting: model.connectionError) { _ in
                Button(String(localized: "OK", bundle: .module)) { model.connectionError = nil }
            } message: { failure in
                Text([failure.message, failure.detail].compactMap(\.self).joined(separator: "\n\n"))
            }
            .alert(archiveTitle, isPresented: hasArchiveError, presenting: model.archiveError) { _ in
                Button(String(localized: "OK", bundle: .module)) { model.dismissArchiveError() }
            } message: { failure in
                Text(failure.message)
            }
            .pluginAlerts(model)
            .mountAlerts(model)
    }

    private var connectionTitle: String {
        String(localized: "Can’t connect to “\(model.connectionError?.serverName ?? "")”", bundle: .module)
    }

    private var archiveTitle: String {
        String(localized: "Can’t open “\(model.archiveError?.serverName ?? "")” as an archive", bundle: .module)
    }

    private var hasConnectionError: Binding<Bool> {
        Binding(get: { model.connectionError != nil }, set: {
            if !$0 {
                model.connectionError = nil
            }
        })
    }

    private var hasArchiveError: Binding<Bool> {
        Binding(get: { model.archiveError != nil }, set: {
            if !$0 {
                model.dismissArchiveError()
            }
        })
    }
}

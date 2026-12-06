import Features
import Foundation

/// Saving and reloading in the built-in editor.
public extension ViewerModel {
    /// Saves the text. With `overwritingChanges` the file is written even if it changed on disk
    /// since it was loaded (the user chose "Overwrite" in the conflict alert).
    @discardableResult
    func save(overwritingChanges: Bool = false) async -> SaveOutcome {
        guard isEditable, let document, !isSaving else {
            return .failed(String(localized: "Nothing to save.", bundle: .module))
        }
        isSaving = true
        defer { isSaving = false }
        // Snapshot the text now: typing during the upload makes the window dirty again, as it should.
        let text = currentText
        do {
            let saved = try await TextDocumentSaver(provider: provider).save(
                text, as: document, overwritingChanges: overwritingChanges
            )
            self.document = saved
            isDirty = currentText != text
            return .saved
        } catch ViewerError.changedOnDisk {
            return .conflict
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Throws the edits away and loads the file as it is on disk now.
    func reload() async {
        isDirty = false
        file = nil
        document = nil
        encoding = nil
        await load()
    }
}

import AppKit
import Core
import Features
import Observation
import VFS

/// State of one viewer (F3) or built-in editor (⇧F4) window.
///
/// The text itself lives in the window's `NSTextView` (a 16 MB file shouldn't be held twice): the
/// model pushes new content into it with ``attach(_:)`` / ``display(_:)`` and reads it back to save.
@MainActor
@Observable
public final class ViewerModel: Identifiable {
    /// How the file is shown.
    public enum Mode: String, CaseIterable, Sendable {
        /// Decoded text.
        case text
        /// Hex dump.
        case hex
        /// Picture (image files only).
        case image
    }

    /// What became of a save. The window turns conflicts and failures into alerts.
    public enum SaveOutcome: Equatable, Sendable {
        /// Written; the document is clean.
        case saved
        /// The file changed on disk since it was loaded: ask overwrite / reload / cancel.
        case conflict
        /// Saving failed; the message is localised.
        case failed(String)
    }

    /// Bytes shown per hex window (a 256 KB window is 16 384 lines).
    static let hexWindowSize: Int64 = 256 * 1024
    /// Bytes shown per text window of a paged (large) file.
    static let textWindowSize: Int64 = 1024 * 1024
    /// Above this many UTF-16 units, text isn't coloured (regexes over megabytes cost more than they help).
    static let highlightLimit = 4 * 1024 * 1024

    /// Identifies the window.
    public let id = UUID()
    /// The file system the file is on.
    public let provider: any FileSystemProvider
    /// The file.
    public let path: VFSPath
    /// Opened with ⇧F4: editable unless the file can't be edited.
    public let wantsEditing: Bool

    /// Metadata and reader, once opened.
    public internal(set) var file: ViewerFile?
    /// The current mode.
    public internal(set) var mode: Mode = .text
    /// Loading or switching modes.
    public internal(set) var isLoading = true
    /// Why the content can't be shown (localised).
    public internal(set) var errorMessage: String?
    /// Lines wrap at the window edge.
    public var wrapsLines = true
    /// The encoding used to decode text (detected, or the user's choice).
    public internal(set) var encoding: DetectedEncoding?
    /// The whole-file document (small text files); `nil` for paged files and hex.
    public internal(set) var document: TextDocument?
    /// The bytes shown now, for paged text and hex.
    public internal(set) var window: Range<Int64>?
    /// The text can be changed and saved.
    public internal(set) var isEditable = false
    /// Why an editor window is read-only (localised), if it is.
    public internal(set) var readOnlyReason: String?
    /// The language used for colouring, if any.
    public var language: SyntaxLanguage? {
        didSet { onContentChange?() }
    }

    /// The picture, in image mode.
    public internal(set) var image: NSImage?
    /// Unsaved edits.
    public internal(set) var isDirty = false {
        didSet {
            if oldValue != isDirty {
                onDirtyChange?(isDirty)
            }
        }
    }

    /// A save is running.
    public internal(set) var isSaving = false

    /// The text view showing the content, once the window made it.
    @ObservationIgnored weak var textView: NSTextView?
    /// Text waiting for the text view to exist.
    @ObservationIgnored var pendingText: String?
    /// Called after new text was put into the view (the window re-colours it).
    @ObservationIgnored var onContentChange: (() -> Void)?
    /// Called when ``isDirty`` changes (the window shows the edited dot).
    @ObservationIgnored var onDirtyChange: ((Bool) -> Void)?
    @ObservationIgnored let loader: TextDocumentLoader

    /// Creates a model; call ``load()`` to read the file.
    public init(provider: any FileSystemProvider, path: VFSPath, editing: Bool) {
        self.provider = provider
        self.path = path
        wantsEditing = editing
        loader = TextDocumentLoader(provider: provider)
    }

    /// The file name, for the window title.
    public var name: String {
        path.name
    }

    /// Modes that make sense for this file.
    public var availableModes: [Mode] {
        file?.kind == .image ? Mode.allCases : [.text, .hex]
    }

    /// Hex and paged text show one window of the file at a time.
    public var isPaged: Bool {
        mode == .hex || (mode == .text && file?.isPaged == true)
    }

    /// Opens the file and shows it in the mode that suits it.
    public func load() async {
        isLoading = true
        do {
            let opened = try await loader.open(path)
            file = opened
            if case let .text(detected) = opened.kind {
                encoding = detected
            }
            // Latin-1 decodes any bytes; only an ASCII `#!` line matters here.
            let head = await (try? opened.reader.bytes(in: 0 ..< 256)) ?? Data()
            let sample = String(bytes: head, encoding: .isoLatin1) ?? ""
            language = SyntaxLanguage.detect(fileName: path.name, firstLine: sample.split(separator: "\n").first)
            await show(defaultMode(for: opened))
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func defaultMode(for file: ViewerFile) -> Mode {
        switch file.kind {
        case .text: .text
        case .image: wantsEditing ? .hex : .image
        case .binary: .hex
        }
    }

    /// Switches the mode (ignored while there are unsaved edits).
    public func show(_ newMode: Mode) async {
        guard let file, availableModes.contains(newMode), !isDirty else { return }
        mode = newMode
        isLoading = true
        errorMessage = nil
        image = nil
        do {
            switch newMode {
            case .text where file.isPaged: try await showTextWindow(at: 0, trimStart: false)
            case .text: try await loadDocument()
            case .hex: try await showHexWindow(at: 0)
            case .image: try await loadImage(file)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        updateEditability()
        isLoading = false
    }

    /// Decodes the text again with `newEncoding` (ignored while there are unsaved edits).
    public func reinterpret(as newEncoding: TextEncoding) async {
        guard !isDirty, mode == .text else { return }
        encoding = DetectedEncoding(newEncoding)
        if file?.isPaged == true, let window {
            try? await showTextWindow(at: window.lowerBound, trimStart: false)
        } else {
            do {
                try await loadDocument()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        updateEditability()
    }

    private func loadDocument() async throws {
        let loaded = try await loader.loadDocument(path, encoding: encoding?.encoding)
        document = loaded
        encoding = loaded.encoding
        window = nil
        display(loaded.text)
    }

    private func loadImage(_ file: ViewerFile) async throws {
        let data = try await loader.loadImageData(file)
        guard let picture = NSImage(data: data) else {
            throw ViewerError.binaryFile(name: file.item.name)
        }
        image = picture
    }

    private func updateEditability() {
        readOnlyReason = nil
        isEditable = false
        guard wantsEditing else { return }
        if file?.isPaged == true {
            readOnlyReason = ViewerError.tooLargeToEdit(name: name, limit: TextDocumentLoader.wholeFileLimit)
                .localizedDescription
        } else if case .binary = file?.kind {
            readOnlyReason = ViewerError.binaryFile(name: name).localizedDescription
        } else if !provider.capabilities.contains(.write) {
            readOnlyReason = String(localized: "This location is read-only.", bundle: .module)
        } else {
            isEditable = mode == .text && document != nil
        }
        textView?.isEditable = isEditable
    }

    // MARK: Text view

    /// Connects the window's text view and gives it the current content.
    func attach(_ view: NSTextView) {
        textView = view
        view.isEditable = isEditable
        if let pendingText {
            self.pendingText = nil
            display(pendingText)
        }
    }

    /// Puts `text` into the text view (or keeps it until there is one).
    func display(_ text: String) {
        guard let textView else {
            pendingText = text
            return
        }
        textView.string = text
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollToBeginningOfDocument(nil)
        textView.undoManager?.removeAllActions()
        isDirty = false
        onContentChange?()
    }

    /// Called by the text view after the user typed.
    func textDidChange() {
        if isEditable {
            isDirty = true
        }
    }

    /// The text as edited now.
    var currentText: String {
        textView?.string ?? pendingText ?? document?.text ?? ""
    }
}

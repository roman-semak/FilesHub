/// How a Google Workspace file (Docs, Sheets, Slides, Drawings) is shown: as an exported file.
///
/// These files have no bytes of their own in Drive. They are listed as `Name.docx`, `.xlsx`,
/// `.pptx` or `.pdf`, can be read (Drive converts them on the fly, up to 10 MB) and are read-only.
/// Other Workspace types (Forms, Sites, My Maps, Jamboards, Apps Script) have no useful export and
/// are not listed at all.
public enum GoogleDriveExport: String, Sendable, CaseIterable {
    case document = "application/vnd.google-apps.document"
    case spreadsheet = "application/vnd.google-apps.spreadsheet"
    case presentation = "application/vnd.google-apps.presentation"
    case drawing = "application/vnd.google-apps.drawing"

    /// The extension added to the name, without the dot.
    public var fileExtension: String {
        switch self {
        case .document: "docx"
        case .spreadsheet: "xlsx"
        case .presentation: "pptx"
        case .drawing: "pdf"
        }
    }

    /// The format asked for from `files/{id}/export`.
    public var exportMimeType: String {
        switch self {
        case .document: "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case .spreadsheet: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case .presentation: "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        case .drawing: "application/pdf"
        }
    }

    /// The name in Drive for a shown name, i.e. without the export extension; `nil` when `shown`
    /// doesn't end with it (a Workspace file can't change its type by renaming).
    func storedName(for shown: String) -> String? {
        let suffix = ".\(fileExtension)"
        guard shown.count > suffix.count, shown.lowercased().hasSuffix(suffix) else { return nil }
        return String(shown.dropLast(suffix.count))
    }
}

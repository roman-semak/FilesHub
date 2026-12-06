import Foundation

public extension SearchQuery {
    /// A short description for titles, e.g. the path bar of a results pane: the name pattern, the
    /// text searched in files, or both. Empty if the query has neither (it matched everything).
    var summary: String {
        let parts = [name?.text, content.map { "“\($0.text)”" }].compactMap(\.self).filter { !$0.isEmpty }
        return parts.joined(separator: " ")
    }
}

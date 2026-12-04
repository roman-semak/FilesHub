/// What to do when an operation's destination already exists.
///
/// There is deliberately no default value. Every operation must get a policy from the user
/// (the conflict dialog) or from an explicit setting. The engine never overwrites on its own.
public enum ConflictPolicy: String, CaseIterable, Sendable, Codable {
    /// Pause and ask the conflict resolver (UI) for this item.
    case ask
    /// Leave the destination as is and skip the item.
    case skip
    /// Replace the destination.
    case overwrite
    /// Replace only if the source is newer.
    case overwriteIfNewer
    /// Keep both, giving the new item a unique name ("file 2.txt").
    case keepBoth

    /// `true` if applying the policy can destroy existing data.
    public var isDestructive: Bool {
        switch self {
        case .overwrite, .overwriteIfNewer: true
        case .ask, .skip, .keepBoth: false
        }
    }
}

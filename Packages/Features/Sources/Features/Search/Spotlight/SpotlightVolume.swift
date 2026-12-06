import Foundation

/// Whether a local folder is on a volume Spotlight indexes.
///
/// There is no public API for "is this volume indexed" (`mdutil -s` is a separate tool). The
/// heuristic: the volume is local and has a Spotlight store (`.Spotlight-V100`) at its root. On the
/// startup disk the store lives on the Data volume, which `/` firmlinks to. A volume whose indexing
/// was turned off can still have a store, so the search window also lets the user turn Spotlight off.
public enum SpotlightVolume {
    /// The heuristic described above. Touches the disk: call it off the main actor.
    public static func isIndexed(_ folder: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeURLKey, .volumeIsLocalKey]
        guard let values = try? folder.resourceValues(forKeys: keys),
              values.volumeIsLocal == true,
              let volume = values.volume
        else { return false }
        let fileManager = FileManager()
        let stores = volume.path == "/"
            ? ["/System/Volumes/Data/.Spotlight-V100", "/.Spotlight-V100"]
            : [volume.appendingPathComponent(".Spotlight-V100").path]
        return stores.contains { fileManager.fileExists(atPath: $0) }
    }
}

/// The keys a shortcut can use: their name in `keymap.json`, how they're drawn, and their
/// hardware key code (the US ANSI position; other layouts use the same physical keys).
public struct KeyName: Sendable, Equatable {
    /// Name in `keymap.json`, e.g. `"n"`, `"f5"`, `"pagedown"`.
    public let name: String
    /// How the key is drawn, e.g. "N", "F5", "⇟".
    public let display: String
    /// Hardware key code.
    public let keyCode: UInt16

    /// Whether this is F1–F20.
    public var isFunctionKey: Bool {
        name.count > 1 && name.hasPrefix("f") && Int(name.dropFirst()) != nil
    }

    /// The key named `name` in `keymap.json`, if known.
    public static func named(_ name: String) -> KeyName? {
        byName[name]
    }

    /// The key with this hardware code, if known.
    public static func named(keyCode: UInt16) -> KeyName? {
        byCode[keyCode]
    }

    /// Every known key.
    public static let all: [KeyName] = characters + functionKeys + specialKeys

    private static let byName = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    private static let byCode = Dictionary(all.map { ($0.keyCode, $0) }, uniquingKeysWith: { first, _ in first })

    /// Letters, digits and punctuation, by ANSI key code.
    private static let characters: [KeyName] = characterCodes.map {
        KeyName(name: $0.0, display: $0.0.uppercased(), keyCode: $0.1)
    }

    private static let characterCodes: [(String, UInt16)] = [
        ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9),
        ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("1", 18), ("2", 19),
        ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("=", 24), ("9", 25), ("7", 26), ("-", 27), ("8", 28),
        ("0", 29), ("]", 30), ("o", 31), ("u", 32), ("[", 33), ("i", 34), ("p", 35), ("l", 37), ("j", 38),
        ("'", 39), ("k", 40), (";", 41), ("\\", 42), (",", 43), ("/", 44), ("n", 45), ("m", 46), (".", 47),
        ("`", 50),
    ]

    private static let functionKeyCodes: [UInt16] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]

    private static let functionKeys: [KeyName] = functionKeyCodes.enumerated().map { KeyName(
        name: "f\($0.offset + 1)",
        display: "F\($0.offset + 1)",
        keyCode: $0.element
    ) }

    private static let specialKeys: [KeyName] = [
        KeyName(name: "return", display: "↩", keyCode: 36),
        KeyName(name: "enter", display: "⌤", keyCode: 76),
        KeyName(name: "tab", display: "⇥", keyCode: 48),
        KeyName(name: "space", display: "Space", keyCode: 49),
        KeyName(name: "backspace", display: "⌫", keyCode: 51),
        KeyName(name: "escape", display: "⎋", keyCode: 53),
        KeyName(name: "forwarddelete", display: "⌦", keyCode: 117),
        KeyName(name: "home", display: "↖", keyCode: 115),
        KeyName(name: "end", display: "↘", keyCode: 119),
        KeyName(name: "pageup", display: "⇞", keyCode: 116),
        KeyName(name: "pagedown", display: "⇟", keyCode: 121),
        KeyName(name: "left", display: "←", keyCode: 123),
        KeyName(name: "right", display: "→", keyCode: 124),
        KeyName(name: "down", display: "↓", keyCode: 125),
        KeyName(name: "up", display: "↑", keyCode: 126),
    ]
}

import Foundation

/// A JavaScript value copied out of (or into) a plugin's context. `JSValue` belongs to its
/// context's thread; this is a plain `Sendable` copy that Swift can validate anywhere.
public enum PluginValue: Sendable, Equatable {
    /// `null` or `undefined` (and functions or symbols, which have no plain copy).
    case null
    /// A boolean.
    case bool(Bool)
    /// A number.
    case number(Double)
    /// A string.
    case string(String)
    /// A `Uint8Array`, another typed array or an `ArrayBuffer`.
    case bytes(Data)
    /// An array.
    case array([PluginValue])
    /// A plain object (own enumerable string keys).
    case object([String: PluginValue])

    /// The property `key` of an object, `nil` otherwise or when it is missing.
    public subscript(key: String) -> PluginValue? {
        guard case let .object(fields) = self else { return nil }
        return fields[key]
    }

    /// Whether the value is `null` / `undefined`.
    public var isNull: Bool {
        self == .null
    }

    /// The string, if this is one.
    public var string: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }

    /// The number, if this is one.
    public var number: Double? {
        guard case let .number(value) = self else { return nil }
        return value
    }

    /// The boolean, if this is one.
    public var bool: Bool? {
        guard case let .bool(value) = self else { return nil }
        return value
    }

    /// The bytes, if this is binary data.
    public var bytes: Data? {
        guard case let .bytes(value) = self else { return nil }
        return value
    }

    /// The elements, if this is an array.
    public var array: [PluginValue]? {
        guard case let .array(value) = self else { return nil }
        return value
    }
}

/// Why a script's value couldn't be copied out.
public enum PluginValueError: Error, Sendable, Equatable, LocalizedError {
    /// Too deep, too many elements or too many bytes.
    case tooLarge

    public var errorDescription: String? {
        String(localized: "The plugin returned more data than allowed.", bundle: .module)
    }
}

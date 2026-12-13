import Foundation
import JavaScriptCore

/// Copies values between JavaScript and ``PluginValue``. Only used on the plugin's runtime thread.
///
/// Copying out is bounded (depth, element count, bytes), so a script can't make Swift allocate
/// without limit by returning a huge or cyclic structure: it fails with ``PluginValueError/tooLarge``.
struct PluginValueConverter {
    static let maxDepth = 16

    private var nodesLeft: Int
    private var bytesLeft: Int

    /// - Parameters:
    ///   - maxNodes: most values (array elements, object fields, leaves) in one copy.
    ///   - maxBytes: most string and binary bytes in one copy.
    init(maxNodes: Int, maxBytes: Int) {
        nodesLeft = maxNodes
        bytesLeft = maxBytes
    }

    /// The Swift copy of `value`.
    mutating func copy(_ value: JSValue, depth: Int = 0) throws(PluginValueError) -> PluginValue {
        nodesLeft -= 1
        guard nodesLeft >= 0, depth <= Self.maxDepth else { throw .tooLarge }
        if value.isUndefined || value.isNull {
            return .null
        }
        if value.isBoolean {
            return .bool(value.toBool())
        }
        if value.isNumber {
            return .number(value.toDouble())
        }
        if value.isString {
            let text = value.toString() ?? ""
            try spend(text.utf8.count)
            return .string(text)
        }
        if let data = PluginBytes.data(from: value) {
            try spend(data.count)
            return .bytes(data)
        }
        if value.isArray {
            return try copyArray(value, depth: depth)
        }
        if value.isObject, !Self.isFunction(value) {
            return try copyObject(value, depth: depth)
        }
        return .null
    }

    private mutating func spend(_ bytes: Int) throws(PluginValueError) {
        bytesLeft -= bytes
        guard bytesLeft >= 0 else { throw .tooLarge }
    }

    private mutating func copyArray(_ value: JSValue, depth: Int) throws(PluginValueError) -> PluginValue {
        let length = value.forProperty("length")?.toDouble() ?? 0
        guard length >= 0, length <= Double(nodesLeft) else { throw .tooLarge }
        var items: [PluginValue] = []
        items.reserveCapacity(Int(length))
        for index in 0 ..< Int(length) {
            guard let element = value.atIndex(index) else { throw .tooLarge }
            try items.append(copy(element, depth: depth + 1))
        }
        return .array(items)
    }

    private mutating func copyObject(_ value: JSValue, depth: Int) throws(PluginValueError) -> PluginValue {
        guard let context = value.context, let object = JSValueToObject(
            context.jsGlobalContextRef,
            value.jsValueRef,
            nil
        )
        else { return .null }
        // The C API lists own enumerable keys without running any script-defined `Object.keys`.
        let names = JSObjectCopyPropertyNames(context.jsGlobalContextRef, object)
        defer { JSPropertyNameArrayRelease(names) }
        let count = JSPropertyNameArrayGetCount(names)
        guard count <= nodesLeft else { throw .tooLarge }
        var fields: [String: PluginValue] = [:]
        for index in 0 ..< count {
            guard let name = JSPropertyNameArrayGetNameAtIndex(names, index) else { continue }
            let key = JSStringCopyCFString(kCFAllocatorDefault, name) as String
            try spend(key.utf8.count)
            guard let property = value.forProperty(key) else { continue }
            fields[key] = try copy(property, depth: depth + 1)
        }
        return .object(fields)
    }

    static func isFunction(_ value: JSValue) -> Bool {
        guard let context = value.context, value.isObject,
              let object = JSValueToObject(context.jsGlobalContextRef, value.jsValueRef, nil)
        else { return false }
        return JSObjectIsFunction(context.jsGlobalContextRef, object)
    }

    /// The JavaScript value of `value` in `context`.
    static func javaScript(_ value: PluginValue, in context: JSContext) -> JSValue? {
        switch value {
        case .null: JSValue(nullIn: context)
        case let .bool(flag): JSValue(bool: flag, in: context)
        case let .number(number): JSValue(double: number, in: context)
        case let .string(text): JSValue(object: text, in: context)
        case let .bytes(data): PluginBytes.make(data, in: context)
        case let .array(items): array(items, in: context)
        case let .object(fields): object(fields, in: context)
        }
    }

    private static func array(_ items: [PluginValue], in context: JSContext) -> JSValue? {
        guard let array = JSValue(newArrayIn: context) else { return nil }
        for (index, item) in items.enumerated() {
            array.setValue(javaScript(item, in: context), at: index)
        }
        return array
    }

    private static func object(_ fields: [String: PluginValue], in context: JSContext) -> JSValue? {
        guard let object = JSValue(newObjectIn: context) else { return nil }
        for (key, item) in fields {
            object.setValue(javaScript(item, in: context), forProperty: key)
        }
        return object
    }
}

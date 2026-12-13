import Foundation
import JavaScriptCore

/// Binary data between Swift and JavaScript, through JavaScriptCore's C API for typed arrays
/// (the Objective-C API has no conversion for them). Only used on the plugin's runtime thread.
enum PluginBytes {
    /// A new `Uint8Array` holding a copy of `data`.
    static func make(_ data: Data, in context: JSContext) -> JSValue? {
        let ref = context.jsGlobalContextRef
        guard let array = JSObjectMakeTypedArray(ref, kJSTypedArrayTypeUint8Array, data.count, nil) else { return nil }
        if !data.isEmpty, let pointer = JSObjectGetTypedArrayBytesPtr(ref, array, nil) {
            // A new array's view starts at its buffer's first byte, so no offset is needed here.
            data.withUnsafeBytes { source in
                if let base = source.baseAddress {
                    pointer.copyMemory(from: base, byteCount: data.count)
                }
            }
        }
        return JSValue(jsValueRef: array, in: context)
    }

    /// A copy of the bytes of a typed array or `ArrayBuffer`, `nil` for anything else.
    static func data(from value: JSValue) -> Data? {
        guard let context = value.context, value.isObject else { return nil }
        let ref = context.jsGlobalContextRef
        let type = JSValueGetTypedArrayType(ref, value.jsValueRef, nil)
        guard type != kJSTypedArrayTypeNone, let object = JSValueToObject(ref, value.jsValueRef, nil) else {
            return nil
        }
        if type == kJSTypedArrayTypeArrayBuffer {
            let length = JSObjectGetArrayBufferByteLength(ref, object, nil)
            guard length > 0, let pointer = JSObjectGetArrayBufferBytesPtr(ref, object, nil) else { return Data() }
            return Data(bytes: pointer, count: length)
        }
        let length = JSObjectGetTypedArrayByteLength(ref, object, nil)
        // The pointer is the start of the whole buffer, not of this view (`subarray` shares the
        // buffer), so the view's byte offset has to be added.
        let offset = JSObjectGetTypedArrayByteOffset(ref, object, nil)
        guard length > 0, let pointer = JSObjectGetTypedArrayBytesPtr(ref, object, nil) else { return Data() }
        return Data(bytes: pointer.advanced(by: offset), count: length)
    }
}

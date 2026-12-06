import CoreGraphics
import Foundation

/// The identity of a CGPDF object reference (dictionary, stream, ...), usable as a
/// `Set` or `Dictionary` key. CGPDF references are pointer-sized; how they are
/// imported into Swift differs between SDKs, so this compares the raw address.
struct PDFObjectID: Hashable {
    let address: UInt

    init<Reference>(_ reference: Reference) {
        precondition(MemoryLayout<Reference>.size == MemoryLayout<UInt>.size, "Expected a pointer-sized CGPDF reference")
        address = unsafeBitCast(reference, to: UInt.self)
    }
}

/// Thin, typed wrappers over the CoreGraphics CGPDF* C API.
///
/// Helpers that work on arrays are prefixed with `array` so call sites stay
/// unambiguous on SDKs where all CGPDF references import as `OpaquePointer`.
enum PDFObjects {
    // MARK: Dictionary lookups

    static func name(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dict, key, &value), let value else { return nil }
        return String(cString: value)
    }

    static func integer(_ dict: CGPDFDictionaryRef, _ key: String) -> Int? {
        var value: CGPDFInteger = 0
        guard CGPDFDictionaryGetInteger(dict, key, &value) else { return nil }
        return Int(value)
    }

    static func boolean(_ dict: CGPDFDictionaryRef, _ key: String) -> Bool? {
        var value: CGPDFBoolean = 0
        guard CGPDFDictionaryGetBoolean(dict, key, &value) else { return nil }
        return value != 0
    }

    static func dictionary(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, key, &value) else { return nil }
        return value
    }

    static func array(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dict, key, &value) else { return nil }
        return value
    }

    static func stream(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(dict, key, &value) else { return nil }
        return value
    }

    static func object(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFObjectRef? {
        var value: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(dict, key, &value) else { return nil }
        return value
    }

    /// All key/value pairs of a dictionary.
    static func entries(_ dict: CGPDFDictionaryRef) -> [(key: String, object: CGPDFObjectRef)] {
        var result: [(key: String, object: CGPDFObjectRef)] = []
        CGPDFDictionaryApplyBlock(dict, { key, object, _ in
            result.append((key: String(cString: key), object: object))
            return true
        }, nil)
        return result
    }

    // MARK: Object values

    static func nameValue(_ object: CGPDFObjectRef) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFObjectGetValue(object, .name, &value), let value else { return nil }
        return String(cString: value)
    }

    static func dictionaryValue(_ object: CGPDFObjectRef) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(object, .dictionary, &value) else { return nil }
        return value
    }

    static func arrayValue(_ object: CGPDFObjectRef) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        guard CGPDFObjectGetValue(object, .array, &value) else { return nil }
        return value
    }

    static func streamValue(_ object: CGPDFObjectRef) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &value) else { return nil }
        return value
    }

    static func stringValue(_ object: CGPDFObjectRef) -> CGPDFStringRef? {
        var value: CGPDFStringRef?
        guard CGPDFObjectGetValue(object, .string, &value) else { return nil }
        return value
    }

    static func integerValue(_ object: CGPDFObjectRef) -> Int? {
        var value: CGPDFInteger = 0
        guard CGPDFObjectGetValue(object, .integer, &value) else { return nil }
        return Int(value)
    }

    static func realValue(_ object: CGPDFObjectRef) -> CGFloat? {
        var value: CGPDFReal = 0
        guard CGPDFObjectGetValue(object, .real, &value) else { return nil }
        return value
    }

    static func booleanValue(_ object: CGPDFObjectRef) -> Bool? {
        var value: CGPDFBoolean = 0
        guard CGPDFObjectGetValue(object, .boolean, &value) else { return nil }
        return value != 0
    }

    /// A name, or every name in an array of names (as used by /Filter).
    static func names(_ object: CGPDFObjectRef) -> [String] {
        if let name = nameValue(object) { return [name] }
        guard let array = arrayValue(object) else { return [] }
        return (0..<CGPDFArrayGetCount(array)).compactMap { arrayName(array, $0) }
    }

    // MARK: Array lookups

    static func arrayObject(_ array: CGPDFArrayRef, _ index: Int) -> CGPDFObjectRef? {
        var value: CGPDFObjectRef?
        guard CGPDFArrayGetObject(array, index, &value) else { return nil }
        return value
    }

    static func arrayName(_ array: CGPDFArrayRef, _ index: Int) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFArrayGetName(array, index, &value), let value else { return nil }
        return String(cString: value)
    }

    static func arrayDictionary(_ array: CGPDFArrayRef, _ index: Int) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        guard CGPDFArrayGetDictionary(array, index, &value) else { return nil }
        return value
    }

    static func arrayStream(_ array: CGPDFArrayRef, _ index: Int) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        guard CGPDFArrayGetStream(array, index, &value) else { return nil }
        return value
    }

    static func arrayNumbers(_ array: CGPDFArrayRef) -> [CGFloat] {
        (0..<CGPDFArrayGetCount(array)).compactMap { index -> CGFloat? in
            var value: CGPDFReal = 0
            return CGPDFArrayGetNumber(array, index, &value) ? value : nil
        }
    }

    // MARK: Strings and streams

    static func text(_ string: CGPDFStringRef) -> String? {
        guard let text = CGPDFStringCopyTextString(string) else { return nil }
        return text as String
    }

    static func bytes(_ string: CGPDFStringRef) -> Data {
        guard let pointer = CGPDFStringGetBytePtr(string) else { return Data() }
        return Data(bytes: pointer, count: CGPDFStringGetLength(string))
    }

    /// The decoded stream data. `format` is `.raw` unless the data is JPEG / JPEG 2000.
    static func data(of stream: CGPDFStreamRef) -> (data: Data, format: CGPDFDataFormat)? {
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) else { return nil }
        return (data as Data, format)
    }
}

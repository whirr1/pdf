import CoreGraphics
import Foundation

/// A lazily-expanded tree over the raw object graph of a PDF: the document
/// catalog, the info dictionary and individual page dictionaries.
///
/// Not thread-safe: create and use it from a single thread (the main thread in the app).
public final class PDFObjectTree {
    public let document: CGPDFDocument
    public private(set) var roots: [PDFObjectNode] = []

    private var registry: [ObjectIdentifier: PDFObjectNode] = [:]
    private var pageNodes: [Int: PDFObjectNode] = [:]

    public init(document: CGPDFDocument) {
        self.document = document
        var roots: [PDFObjectNode] = []
        if let catalog = document.catalog {
            roots.append(PDFObjectNode.make(key: "Catalog", dictionary: catalog, document: document, tree: self))
        }
        if let info = document.info {
            roots.append(PDFObjectNode.make(key: "Info", dictionary: info, document: document, tree: self))
        }
        roots.forEach(register)
        self.roots = roots
    }

    /// A node for the page dictionary of a 1-based page number.
    public func pageNode(number: Int) -> PDFObjectNode? {
        if let cached = pageNodes[number] { return cached }
        guard let page = document.page(at: number), let dictionary = page.dictionary else { return nil }
        let node = PDFObjectNode.make(key: "Page \(number)", dictionary: dictionary, document: document, tree: self)
        register(node)
        pageNodes[number] = node
        return node
    }

    /// Looks up a node that has been created by this tree.
    public func node(for id: ObjectIdentifier) -> PDFObjectNode? {
        registry[id]
    }

    func register(_ node: PDFObjectNode) {
        registry[ObjectIdentifier(node)] = node
    }
}

public final class PDFObjectNode: Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case dictionary, array, stream, name, string, integer, real, boolean, null
    }

    enum Storage {
        case dictionary(CGPDFDictionaryRef)
        case array(CGPDFArrayRef)
        case stream(CGPDFStreamRef)
        case scalar
    }

    /// Keys that point back up the graph; they are shown but not expanded.
    static let backReferenceKeys: Set<String> = ["Parent", "P"]

    public let key: String
    public let kind: Kind
    /// A one-line description of the value.
    public let value: String
    public let childCount: Int
    public let isBackReference: Bool

    let storage: Storage
    /// Keeps the CGPDF object pointers valid for the life of the node.
    private let document: CGPDFDocument
    private weak var tree: PDFObjectTree?
    private var cachedChildren: [PDFObjectNode]?

    public var id: ObjectIdentifier { ObjectIdentifier(self) }

    init(
        key: String,
        kind: Kind,
        value: String,
        childCount: Int,
        storage: Storage,
        isBackReference: Bool,
        document: CGPDFDocument,
        tree: PDFObjectTree?
    ) {
        self.key = key
        self.kind = kind
        self.value = value
        self.childCount = childCount
        self.storage = storage
        self.isBackReference = isBackReference
        self.document = document
        self.tree = tree
    }

    /// Child nodes, built on first access. `nil` for leaves.
    public var children: [PDFObjectNode]? {
        guard childCount > 0, !isBackReference else { return nil }
        if let cachedChildren { return cachedChildren }
        let built = buildChildren()
        cachedChildren = built
        return built
    }

    public var isStream: Bool { kind == .stream }

    private func buildChildren() -> [PDFObjectNode] {
        var nodes: [PDFObjectNode] = []
        switch storage {
        case .dictionary(let dictionary):
            nodes = dictionaryChildren(dictionary)
        case .stream(let stream):
            if let dictionary = CGPDFStreamGetDictionary(stream) {
                nodes = dictionaryChildren(dictionary)
            }
        case .array(let array):
            for index in 0..<CGPDFArrayGetCount(array) {
                guard let object = PDFObjects.arrayObject(array, index) else { continue }
                nodes.append(PDFObjectNode.make(key: "[\(index)]", object: object, document: document, tree: tree))
            }
        case .scalar:
            break
        }
        if let tree {
            nodes.forEach(tree.register)
        }
        return nodes
    }

    private func dictionaryChildren(_ dictionary: CGPDFDictionaryRef) -> [PDFObjectNode] {
        let priority = ["Type": 0, "Subtype": 1]
        return PDFObjects.entries(dictionary)
            .sorted { lhs, rhs in
                let left = priority[lhs.key] ?? 2
                let right = priority[rhs.key] ?? 2
                return left != right ? left < right : lhs.key < rhs.key
            }
            .map { PDFObjectNode.make(key: $0.key, object: $0.object, document: document, tree: tree) }
    }

    // MARK: Stream contents

    public struct StreamContent {
        public enum Body {
            case text(String)
            case hexDump(String)
            case image(CGImage)
        }

        /// "Decoded", "JPEG" or "JPEG 2000".
        public let encoding: String
        public let byteCount: Int
        public let isTruncated: Bool
        public let body: Body
    }

    /// Decodes the stream (for stream nodes) into text, a hex dump or an image.
    public func streamContent(maxTextBytes: Int = 512 * 1024, maxHexBytes: Int = 16 * 1024) -> StreamContent? {
        guard case .stream(let stream) = storage, let payload = PDFObjects.data(of: stream) else { return nil }
        let data = payload.data
        let dictionary = CGPDFStreamGetDictionary(stream)

        if payload.format != .raw {
            let encoding = payload.format == .jpegEncoded ? "JPEG" : "JPEG 2000"
            if let image = RawImageDecoder.decodeEncoded(data) {
                return StreamContent(encoding: encoding, byteCount: data.count, isTruncated: false, body: .image(image))
            }
            return StreamContent(
                encoding: encoding,
                byteCount: data.count,
                isTruncated: data.count > maxHexBytes,
                body: .hexDump(Self.hexDump(data.prefix(maxHexBytes)))
            )
        }

        if let dictionary,
           PDFObjects.name(dictionary, "Subtype") == "Image",
           let image = RawImageDecoder.makeImage(data: data, dictionary: dictionary) {
            return StreamContent(encoding: "Decoded", byteCount: data.count, isTruncated: false, body: .image(image))
        }

        if Self.looksLikeText(data) {
            let slice = data.prefix(maxTextBytes)
            let text = String(data: slice, encoding: .isoLatin1) ?? ""
            return StreamContent(
                encoding: "Decoded",
                byteCount: data.count,
                isTruncated: data.count > maxTextBytes,
                body: .text(text)
            )
        }

        return StreamContent(
            encoding: "Decoded",
            byteCount: data.count,
            isTruncated: data.count > maxHexBytes,
            body: .hexDump(Self.hexDump(data.prefix(maxHexBytes)))
        )
    }

    static func looksLikeText(_ data: Data) -> Bool {
        let sample = data.prefix(4096)
        guard !sample.isEmpty else { return true }
        let printable = sample.reduce(0) { count, byte in
            (byte == 9 || byte == 10 || byte == 13 || (0x20...0x7E).contains(byte)) ? count + 1 : count
        }
        return Double(printable) / Double(sample.count) > 0.9
    }

    static func hexDump(_ data: Data) -> String {
        let bytes = [UInt8](data)
        var lines: [String] = []
        var offset = 0
        while offset < bytes.count {
            let chunk = bytes[offset..<min(offset + 16, bytes.count)]
            let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let ascii = String(chunk.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            let paddedHex = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
            lines.append(String(format: "%08x  ", offset) + paddedHex + "  |" + ascii + "|")
            offset += 16
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Factories

    static func make(key: String, dictionary: CGPDFDictionaryRef, document: CGPDFDocument, tree: PDFObjectTree?) -> PDFObjectNode {
        PDFObjectNode(
            key: key,
            kind: .dictionary,
            value: describe(dictionary: dictionary),
            childCount: CGPDFDictionaryGetCount(dictionary),
            storage: .dictionary(dictionary),
            isBackReference: false,
            document: document,
            tree: tree
        )
    }

    static func make(key: String, object: CGPDFObjectRef, document: CGPDFDocument, tree: PDFObjectTree?) -> PDFObjectNode {
        let isBackReference = backReferenceKeys.contains(key)

        func scalar(_ kind: Kind, _ value: String) -> PDFObjectNode {
            PDFObjectNode(key: key, kind: kind, value: value, childCount: 0, storage: .scalar,
                          isBackReference: false, document: document, tree: tree)
        }

        switch CGPDFObjectGetType(object) {
        case .dictionary:
            if let dictionary = PDFObjects.dictionaryValue(object) {
                let summary = describe(dictionary: dictionary)
                return PDFObjectNode(
                    key: key,
                    kind: .dictionary,
                    value: isBackReference ? "↑ " + summary : summary,
                    childCount: CGPDFDictionaryGetCount(dictionary),
                    storage: .dictionary(dictionary),
                    isBackReference: isBackReference,
                    document: document,
                    tree: tree
                )
            }
        case .stream:
            if let stream = PDFObjects.streamValue(object) {
                let count = CGPDFStreamGetDictionary(stream).map { CGPDFDictionaryGetCount($0) } ?? 0
                return PDFObjectNode(
                    key: key,
                    kind: .stream,
                    value: describe(stream: stream),
                    childCount: count,
                    storage: .stream(stream),
                    isBackReference: false,
                    document: document,
                    tree: tree
                )
            }
        case .array:
            if let array = PDFObjects.arrayValue(object) {
                return PDFObjectNode(
                    key: key,
                    kind: .array,
                    value: describe(array: array),
                    childCount: CGPDFArrayGetCount(array),
                    storage: .array(array),
                    isBackReference: isBackReference,
                    document: document,
                    tree: tree
                )
            }
        case .name:
            return scalar(.name, scalarDescription(object) ?? "/")
        case .string:
            return scalar(.string, scalarDescription(object) ?? "()")
        case .integer:
            return scalar(.integer, scalarDescription(object) ?? "0")
        case .real:
            return scalar(.real, scalarDescription(object) ?? "0")
        case .boolean:
            return scalar(.boolean, scalarDescription(object) ?? "false")
        case .null:
            return scalar(.null, "null")
        @unknown default:
            break
        }
        return scalar(.null, "unknown object")
    }

    // MARK: Descriptions

    static func scalarDescription(_ object: CGPDFObjectRef) -> String? {
        switch CGPDFObjectGetType(object) {
        case .name:
            return PDFObjects.nameValue(object).map { "/" + $0 }
        case .integer:
            return PDFObjects.integerValue(object).map { String($0) }
        case .real:
            return PDFObjects.realValue(object).map { String(format: "%g", Double($0)) }
        case .boolean:
            return PDFObjects.booleanValue(object).map { $0 ? "true" : "false" }
        case .null:
            return "null"
        case .string:
            return PDFObjects.stringValue(object).map(describe(string:))
        default:
            return nil
        }
    }

    static func describe(string: CGPDFStringRef) -> String {
        if let text = PDFObjects.text(string),
           text.unicodeScalars.allSatisfy({ $0.value >= 0x20 || $0 == "\n" || $0 == "\r" || $0 == "\t" }) {
            let truncated = text.count > 200 ? String(text.prefix(200)) + "…" : text
            return "(" + truncated + ")"
        }
        let bytes = PDFObjects.bytes(string)
        let hex = bytes.prefix(64).map { String(format: "%02X", $0) }.joined()
        return "<" + hex + (bytes.count > 64 ? "…" : "") + ">"
    }

    static func describe(dictionary: CGPDFDictionaryRef) -> String {
        let count = CGPDFDictionaryGetCount(dictionary)
        var parts: [String] = []
        if let type = PDFObjects.name(dictionary, "Type") { parts.append("/" + type) }
        if let subtype = PDFObjects.name(dictionary, "Subtype") { parts.append("/" + subtype) }
        parts.append(count == 1 ? "1 entry" : "\(count) entries")
        return parts.joined(separator: " · ")
    }

    static func describe(array: CGPDFArrayRef) -> String {
        let count = CGPDFArrayGetCount(array)
        if count <= 8 {
            var items: [String] = []
            for index in 0..<count {
                guard
                    let object = PDFObjects.arrayObject(array, index),
                    let description = scalarDescription(object),
                    description.count <= 40
                else { break }
                items.append(description)
            }
            if items.count == count {
                return "[" + items.joined(separator: " ") + "]"
            }
        }
        return count == 1 ? "1 item" : "\(count) items"
    }

    static func describe(stream: CGPDFStreamRef) -> String {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return "stream" }
        var parts: [String] = ["stream"]
        if let type = PDFObjects.name(dictionary, "Type") { parts.append("/" + type) }
        if let subtype = PDFObjects.name(dictionary, "Subtype") { parts.append("/" + subtype) }
        if let length = PDFObjects.integer(dictionary, "Length") { parts.append("\(length) bytes") }
        if let filter = PDFObjects.object(dictionary, "Filter") {
            let names = PDFObjects.names(filter)
            if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        }
        return parts.joined(separator: " · ")
    }
}

import Foundation

public struct PageRangeError: LocalizedError, Equatable {
    public let message: String
    public var errorDescription: String? { message }
}

public enum PageRange {
    /// Parses a page specification such as `"1-3,5,9-"` into sorted, unique,
    /// zero-based page indices. Page numbers in the specification are 1-based.
    /// Open ranges are allowed: `"-3"` means 1–3 and `"8-"` means 8 to the end.
    public static func parse(_ specification: String, pageCount: Int) throws -> [Int] {
        var indices = Set<Int>()

        for rawPart in specification.split(separator: ",") {
            let part = rawPart.trimmingCharacters(in: .whitespaces)
            if part.isEmpty { continue }

            if let dash = part.firstIndex(of: "-") {
                let lower = part[..<dash].trimmingCharacters(in: .whitespaces)
                let upper = part[part.index(after: dash)...].trimmingCharacters(in: .whitespaces)
                guard
                    let start = lower.isEmpty ? 1 : Int(lower),
                    let end = upper.isEmpty ? pageCount : Int(upper),
                    start >= 1, end >= start
                else {
                    throw PageRangeError(message: "Invalid page range “\(part)”.")
                }
                guard start <= pageCount else {
                    throw PageRangeError(message: "Page \(start) is out of range (the document has \(pageCount) pages).")
                }
                for number in start...min(end, pageCount) {
                    indices.insert(number - 1)
                }
            } else {
                guard let number = Int(part), number >= 1 else {
                    throw PageRangeError(message: "Invalid page number “\(part)”.")
                }
                guard number <= pageCount else {
                    throw PageRangeError(message: "Page \(number) is out of range (the document has \(pageCount) pages).")
                }
                indices.insert(number - 1)
            }
        }

        guard !indices.isEmpty else {
            throw PageRangeError(message: "No pages selected by “\(specification)”.")
        }
        return indices.sorted()
    }

    /// Formats 1-based page numbers compactly, e.g. `[1, 2, 3, 5]` → `"1–3, 5"`.
    public static func format(_ numbers: [Int]) -> String {
        let sorted = Array(Set(numbers)).sorted()
        var parts: [String] = []
        var start = 0
        while start < sorted.count {
            var end = start
            while end + 1 < sorted.count && sorted[end + 1] == sorted[end] + 1 {
                end += 1
            }
            parts.append(end > start ? "\(sorted[start])–\(sorted[end])" : "\(sorted[start])")
            start = end + 1
        }
        return parts.joined(separator: ", ")
    }
}

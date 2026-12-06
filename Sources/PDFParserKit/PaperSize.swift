import CoreGraphics
import Foundation

/// Recognises standard paper sizes and formats page dimensions.
public enum PaperSize {
    public enum Unit: Sendable {
        case points, inches, millimeters
    }

    struct Standard: Sendable {
        let name: String
        let width: Double
        let height: Double
    }

    static let standards: [Standard] = [
        Standard(name: "US Letter", width: 612, height: 792),
        Standard(name: "US Legal", width: 612, height: 1008),
        Standard(name: "Tabloid", width: 792, height: 1224),
        Standard(name: "Executive", width: 522, height: 756),
        Standard(name: "A3", width: 841.89, height: 1190.55),
        Standard(name: "A4", width: 595.28, height: 841.89),
        Standard(name: "A5", width: 419.53, height: 595.28),
        Standard(name: "A6", width: 297.64, height: 419.53),
        Standard(name: "B4", width: 708.66, height: 1000.63),
        Standard(name: "B5", width: 498.9, height: 708.66),
    ]

    /// The name of a standard paper size matching `size` (in points), if any.
    public static func name(for size: CGSize, tolerance: Double = 3) -> String? {
        let width = Double(size.width)
        let height = Double(size.height)
        for standard in standards {
            if abs(width - standard.width) <= tolerance && abs(height - standard.height) <= tolerance {
                return standard.name
            }
            if abs(width - standard.height) <= tolerance && abs(height - standard.width) <= tolerance {
                return "\(standard.name) (landscape)"
            }
        }
        return nil
    }

    /// Formats a size given in points, e.g. `"8.5 × 11 in"`.
    public static func format(_ size: CGSize, unit: Unit) -> String {
        let factor: Double
        let suffix: String
        let digits: Int
        switch unit {
        case .points:
            factor = 1
            suffix = "pt"
            digits = 1
        case .inches:
            factor = 1.0 / 72.0
            suffix = "in"
            digits = 2
        case .millimeters:
            factor = 25.4 / 72.0
            suffix = "mm"
            digits = 1
        }
        let width = number(Double(size.width) * factor, digits: digits)
        let height = number(Double(size.height) * factor, digits: digits)
        return "\(width) × \(height) \(suffix)"
    }

    /// One-line summary: `"612 × 792 pt (8.5 × 11 in, US Letter)"`.
    public static func summary(_ size: CGSize) -> String {
        var details = [format(size, unit: .inches)]
        if let name = name(for: size) { details.append(name) }
        return "\(format(size, unit: .points)) (\(details.joined(separator: ", ")))"
    }

    static func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never))
    }
}

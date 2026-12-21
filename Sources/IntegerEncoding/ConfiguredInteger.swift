import SwiftTLAFormalStrings
import TLAPlusSyntax
import TLAPlusSyntaxBuilder

/// The signed 64-bit encoding shared by both formal outputs and their graph decoders.
package struct ConfiguredInteger: Sendable {
    package static let tag = FormalStringEncoding.prefix + "INT64"
    package static let declaration = ConfiguredInt64Header.declaration

    package static func isDeclared(in source: String) -> Bool { ConfiguredInt64Header.isDeclared(in: source) }

    package let prefix: String
    package let hasSubtraction: Bool
    package let hasMultiplication: Bool

    package init(prefix: String, hasSubtraction: Bool = false, hasMultiplication: Bool = false) {
        self.prefix = prefix
        self.hasSubtraction = hasSubtraction
        self.hasMultiplication = hasMultiplication
    }

    package var add: String { prefix + "Add" }
    package var canAdd: String { prefix + "CanAdd" }
    package var subtract: String { prefix + "Subtract" }
    package var canSubtract: String { prefix + "CanSubtract" }
    package var multiply: String { prefix + "Multiply" }
    package var canMultiply: String { prefix + "CanMultiply" }
    package var multiplyOutcome: String { prefix + "MultiplyOutcome" }
    package var less: String { prefix + "Less" }
    package var lessEqual: String { prefix + "LessEqual" }
    package var greater: String { prefix + "Greater" }
    package var greaterEqual: String { prefix + "GreaterEqual" }
    package var inRange: String { prefix + "InRange" }

    package static func limbs(_ value: Int) -> (high: Int, first: Int, second: Int, low: Int) {
        let bits = UInt64(bitPattern: Int64(value))
        let high = Int16(bitPattern: UInt16(truncatingIfNeeded: bits >> 48))
        let first = UInt16(truncatingIfNeeded: bits >> 32)
        let second = UInt16(truncatingIfNeeded: bits >> 16)
        let low = UInt16(truncatingIfNeeded: bits)
        return (Int(high), Int(first), Int(second), Int(low))
    }

    package static func decodeLimbs(_ limbs: [Int]) -> Int? {
        guard limbs.count == 4, (-32768...32767).contains(limbs[0]),
              limbs.dropFirst().allSatisfy({ (0...65535).contains($0) }) else { return nil }
        let exact = limbs.reduce(Int64.zero) { $0 * 65536 + Int64($1) }
        return Int(exactly: exact)
    }

    package static func literal(_ value: Int) -> String {
        literalSyntax(value).description
    }

    /// The wire tag itself must bypass the user-string escape for this prefix.
    package static var marker: ExprSyntax { ExprSyntax(StringLiteralExprSyntax(content: tag)) }

    package static func literalSyntax(_ value: Int) -> ExprSyntax {
        let word = limbs(value)
        let limbs = [word.high, word.first, word.second, word.low].map { ExprSyntax(literal: $0) }
        let elements = ExprListSyntax(([marker] + limbs).enumerated().map { index, value in
            ExpressionElementSyntax(expression: value, trailingComma: index == limbs.count ? nil : .commaToken(trailingTrivia: .space))
        })
        return ExprSyntax(TupleExprSyntax(leftAngle: .leftAngle("<<"), elements: elements, rightAngle: .rightAngle(">>")))
    }

    package func lessOrEqual(_ lhs: String, _ rhs: String) -> String {
        "\(lessEqual)(\(lhs), \(rhs))"
    }

    package var definitions: String {
        get throws { try definitionSyntax().map(\.description).joined(separator: "\n") }
    }
}

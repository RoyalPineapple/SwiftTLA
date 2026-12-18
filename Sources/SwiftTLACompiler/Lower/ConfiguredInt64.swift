import SwiftTLA
import TLAPlusSyntax

package struct ConfiguredInt64 {
    package static let tag = FormalStringEncoding.prefix + "INT64"
    package static let declaration = ConfiguredInt64Header.declaration

    package static func isDeclared(in source: String) -> Bool { ConfiguredInt64Header.isDeclared(in: source) }

    package let prefix: String
    let extendedArithmetic: Set<CompiledOperation>

    package init(prefix: String, extendedArithmetic: Set<CompiledOperation> = []) {
        self.prefix = prefix
        self.extendedArithmetic = extendedArithmetic
    }

    package var add: String { prefix + "Add" }
    package var canAdd: String { prefix + "CanAdd" }
    var subtract: String { prefix + "Subtract" }
    var canSubtract: String { prefix + "CanSubtract" }
    var multiply: String { prefix + "Multiply" }
    var canMultiply: String { prefix + "CanMultiply" }
    var multiplyOutcome: String { prefix + "MultiplyOutcome" }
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

    static func literalSyntax(_ value: Int) -> ExprSyntax {
        let word = limbs(value)
        // The wire tag itself must bypass the user-string escape for this prefix.
        let limbs = [word.high, word.first, word.second, word.low].map { TLAValue.integerSyntax($0).description }
        return ExprSyntax.parsed("<<\(StringLiteralExprSyntax(content: tag)), \(limbs.joined(separator: ", "))>>")!
    }

    package func lessOrEqual(_ lhs: String, _ rhs: String) -> String {
        "\(lessEqual)(\(lhs), \(rhs))"
    }

    package var definitions: String {
        get throws { try definitionSyntax().map(\.description).joined(separator: "\n") }
    }
}

extension ConfiguredInt64 {
    /// An encoded word is a tuple, so TLC's integer range operator cannot take
    /// two words. Split at the first differing limb, with a full middle product
    /// and at most two partial boundaries. Never enumerate the domain in Swift.
    static func actionDomain(_ lower: Int, _ upper: Int) throws -> TLAExpressionSource {
        guard lower <= upper else { return try .set([]) }
        if lower == upper { return try .set([.syntax(literalSyntax(lower))]) }
        let start = limbs(lower)
        let end = limbs(upper)
        typealias Source = TLAExpressionSource
        func interval(_ low: Int, _ high: Int) throws -> Source {
            let first = Source.syntax(TLAValue.integerSyntax(low))
            if low == high { return try .set([first]) }
            return try first.parenthesized().infix(.range, .syntax(TLAValue.integerSyntax(high))).parenthesized()
        }
        let full = try interval(0, 65535)
        var products: [Source] = []
        func split(_ prefix: [Source], _ low: [Int], _ high: [Int]) throws {
            guard let a = low.first, let b = high.first else {
                products.append(try .assembled(.list(prefix, open: "(", separator: " \\X ", close: ")")))
                return
            }
            let left = Array(low.dropFirst())
            let right = Array(high.dropFirst())
            if a == b {
                try split(prefix + [interval(a, a)], left, right)
                return
            }
            let partialLeft = left.contains { $0 != 0 }
            let partialRight = right.contains { $0 != 65535 }
            if partialLeft { try split(prefix + [interval(a, a)], left, Array(repeating: 65535, count: left.count)) }
            let first = partialLeft ? a + 1 : a
            let last = partialRight ? b - 1 : b
            if first <= last { try split(prefix + [interval(first, last)] + Array(repeating: full, count: left.count), [], []) }
            if partialRight { try split(prefix + [interval(b, b)], Array(repeating: 0, count: right.count), right) }
        }
        let tagSet = try Source.set([.assembled("\(raw: StringLiteralExprSyntax(content: tag).description)")])
        try split([tagSet], [start.high, start.first, start.second, start.low], [end.high, end.first, end.second, end.low])
        return try Source.joined(products, by: .union).parenthesized()
    }
}

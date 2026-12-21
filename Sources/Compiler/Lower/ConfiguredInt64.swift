import SwiftTLA
import SwiftTLAIntegerEncoding
import TLAPlusSyntax

package typealias ConfiguredInt64 = SwiftTLAIntegerEncoding.ConfiguredInteger

extension ConfiguredInt64 {
    init(prefix: String, extendedArithmetic: Set<CompiledOperation>) {
        self.init(prefix: prefix, hasSubtraction: extendedArithmetic.contains(.subtract),
            hasMultiplication: extendedArithmetic.contains(.multiply))
    }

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

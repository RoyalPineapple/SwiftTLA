import TLAPlusSyntax

package struct ConfiguredInt64 {
    package static let tag = FormalStringEncoding.prefix + "INT64"
    package static let declaration = "\\* SwiftTLA configured integers: int64-v1"

    package let prefix: String

    package init(prefix: String) {
        self.prefix = prefix
    }

    package var add: String { prefix + "Add" }
    package var canAdd: String { prefix + "CanAdd" }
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
        return .tuple([StringLiteralExprSyntax(content: tag).expression]
            + [word.high, word.first, word.second, word.low].map(TLAValue.integerSyntax))
    }

    package func lessOrEqual(_ lhs: String, _ rhs: String) -> String {
        "\(lessEqual)(\(lhs), \(rhs))"
    }

    package var definitions: String {
        let math = prefix + "Math", seq = prefix + "Seq"
        let a = prefix + "A", b = prefix + "B"
        let low = prefix + "Low", second = prefix + "Second", first = prefix + "First"
        let high = prefix + "High"
        // Low limbs are unsigned. Their sums, including carry, fit in a TLC IntValue.
        // The signed high limb retains any overflow until CanAdd checks its bounds.
        return """
        \(TLAModuleSource.localInstance(math, of: "Integers"))
        \(TLAModuleSource.localInstance(seq, of: "Sequences"))
        LOCAL \(add)(\(a), \(b)) ==
            LET \(low) == \(math)!+(\(a)[5], \(b)[5])
                \(second) == \(math)!+(\(math)!+(\(a)[4], \(b)[4]), \(math)!\\div(\(low), 65536))
                \(first) == \(math)!+(\(math)!+(\(a)[3], \(b)[3]), \(math)!\\div(\(second), 65536))
                \(high) == \(math)!+(\(math)!+(\(a)[2], \(b)[2]), \(math)!\\div(\(first), 65536))
            IN <<\"\(Self.tag)\", \(high), \(math)!%(\(first), 65536), \(math)!%(\(second), 65536), \(math)!%(\(low), 65536)>>
        LOCAL \(canAdd)(\(a), \(b)) ==
            LET \(high) == \(add)(\(a), \(b))[2]
            IN \(math)!<=(-32768, \(high)) /\\ \(math)!<=(\(high), 32767)
        LOCAL \(less)(\(a), \(b)) ==
            IF \(a)[2] # \(b)[2] THEN \(math)!<(\(a)[2], \(b)[2])
            ELSE IF \(a)[3] # \(b)[3] THEN \(math)!<(\(a)[3], \(b)[3])
            ELSE IF \(a)[4] # \(b)[4] THEN \(math)!<(\(a)[4], \(b)[4])
            ELSE \(math)!<(\(a)[5], \(b)[5])
        LOCAL \(lessEqual)(\(a), \(b)) == ~\(less)(\(b), \(a))
        LOCAL \(greater)(\(a), \(b)) == \(less)(\(b), \(a))
        LOCAL \(greaterEqual)(\(a), \(b)) == ~\(less)(\(a), \(b))
        LOCAL \(inRange)(\(a)) ==
            IF \(seq)!Len(\(a)) # 5 THEN FALSE
            ELSE /\\ \(a)[1] = \"\(Self.tag)\"
                 /\\ \(math)!<=(-32768, \(a)[2]) /\\ \(math)!<=(\(a)[2], 32767)
                 /\\ \\A \(low) \\in \(math)!..(3, 5) :
                       \(math)!<=(0, \(a)[\(low)]) /\\ \(math)!<=(\(a)[\(low)], 65535)
        """
    }
}

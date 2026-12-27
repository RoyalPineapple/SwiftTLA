import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TLAValueRenderingTests {
    /// Apps print values without the TLA+ syntax library; reports and export build syntax trees. Both must spell a
    /// value the same, so compare them on many generated values, including the awkward ones.
    @Test("The plain spelling of a value matches its TLA+ syntax tree")
    func plainSpellingMatchesSyntax() throws {
        var generator = SpellingValues(seed: 0x5EED)
        var compared = 0
        for _ in 0..<4_000 {
            let value = generator.value(depth: 3)
            guard let form = try? value._tlaForm() else { continue }
            #expect(value.description == form.description, "\(String(reflecting: value))")
            compared += 1
        }
        #expect(compared > 3_000)
    }

    @Test("Structured values retain tuple order, lexical set order and ordered record fields")
    func nestedValue() throws {
        let value = TLAValue.tuple([
            .int(-1),
            .set([.int(2), .int(10), .bool(true)]),
            .record(.init([.init("z", .int(3)), .init("a", .constant("Symbol"))])),
        ])
        let syntax = try #require(value.expressionSyntax)
        #expect(syntax.is(TupleExprSyntax.self))
        #expect(syntax.operands[0].operatorText == "-")
        #expect(syntax.operands[1].is(SetEnumerationExprSyntax.self))
        #expect(syntax.operands[2].is(RecordConstructorExprSyntax.self))
        #expect(syntax.operands[1].operands.map(\.trimmedDescription) == ["10", "2", "TRUE"])
        let expected = "<<-1, {10, 2, TRUE}, [a |-> Symbol, z |-> 3]>>"
        #expect(syntax.description == expected)
        #expect(value.description == expected)

        #expect(TLAValue.tuple([]).expressionSyntax?.description == "<<>>")
        #expect(TLAValue.set([]).expressionSyntax?.description == "{}")
    }

    @Test("Canonical set order compares the entire spelling across token boundaries")
    func setOrderAcrossTokens() throws {
        let value = TLAValue.set([.tuple([.int(1)]), .tuple([.int(10)]), .tuple([.int(2), .int(3)])])
        let syntax = try #require(value.expressionSyntax)
        #expect(syntax.operands.map(\.trimmedDescription) == ["<<10>>", "<<1>>", "<<2, 3>>"])
        #expect(syntax.description == "{<<10>>, <<1>>, <<2, 3>>}")
        #expect(value.description == "{<<10>>, <<1>>, <<2, 3>>}")
    }

    @Test("Structured function values retain domain order and avoid capturing model values")
    func functionValue() throws {
        let value = TLAValue.function([
            .constant("__tla_fn_0"): .int(2),
            .constant("B"): .function([:]),
        ])
        let syntax = try #require(value.expressionSyntax)
        #expect(syntax.is(FunctionConstructorExprSyntax.self))
        #expect(syntax.operands.last?.is(CaseExprSyntax.self) == true)
        let expected = #"[__tla_fn_0_ \in {B, __tla_fn_0} |-> CASE (__tla_fn_0_ = B) -> [__tla_fn_1 \in {} |-> TRUE] [] (__tla_fn_0_ = __tla_fn_0) -> 2]"#
        #expect(syntax.description == expected)
        #expect(value.description == expected)
        #expect(TLAValue.record(.init([])).expressionSyntax?.description == #"[__tla_fn_0 \in {} |-> TRUE]"#)

        let constant = TLAValue.function([.int(10): .int(4), .int(2): .int(4)])
        #expect(constant.expressionSyntax?.description == #"[__tla_fn_0 \in {2, 10} |-> 4]"#)
    }

    @Test("Function binder freshness accounts for substrings in field names and string literals")
    func functionBinderSubstrings() {
        let field = TLAValue.function([.int(1): .record(["before__tla_fn_0_after": .bool(true)])])
        let fieldText = #"[__tla_fn_0__ \in {1} |-> [before__tla_fn_0_after |-> TRUE]]"#
        #expect(field.expressionSyntax?.description == fieldText)
        #expect(field.description == fieldText)

        let string = TLAValue.function([.int(1): .string("before__tla_fn_0_after")])
        #expect(string.expressionSyntax?.is(FunctionConstructorExprSyntax.self) == true)
        #expect(string.expressionSyntax?.description == string.description)
        #expect(string.description == #"[__tla_fn_0__ \in {1} |-> "before__tla_fn_0_after"]"#)
    }

    @Test("TLC-safe natural arithmetic and unary negatives keep their spelling")
    func integerOperands() throws {
        let small = try #require(TLAValue.int(-1_000_000_000).expressionSyntax)
        #expect(small.operatorText == "-")
        #expect(small.description == "-1000000000")
        let maximum = try #require(TLAValue.int(Int.max).expressionSyntax)
        #expect(maximum.is(ParenExprSyntax.self))
        #expect(maximum.description == "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)")
        let minimum = try #require(TLAValue.int(Int.min).expressionSyntax)
        #expect(minimum.is(ParenExprSyntax.self))
        #expect(minimum.description == "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)")
        let outer = try #require(minimum.operands.first)
        let inner = try #require(outer.operands[0].operands[0].operands.first)
        #expect(inner.operatorText == "-" && inner.is(InfixOperatorExprSyntax.self))
        #expect(inner.operands.first?.is(PrefixOperatorExprSyntax.self) == true)
        #expect(inner.operands.first?.operands.first?.operatorText == "*")
    }

    @Test("Only the first record field accepts a contextual label", arguments: ["CASE", "DOMAIN", "WF_", "SF_", "_"])
    func contextualLabels(_ label: String) throws {
        let first = TLAValue.record([label: .int(1), "z": .int(2)])
        let later = TLAValue.record(["A": .int(2), label: .int(1)])
        #expect(first.expressionSyntax?.is(RecordConstructorExprSyntax.self) == true)
        #expect(later.expressionSyntax?.is(FunctionConstructorExprSyntax.self) == true)
        #expect(first.description == first.expressionSyntax?.description)
        #expect(later.description == later.expressionSyntax?.description)
    }

    @Test("Typed strings and fallback values retain exact field, string and operator spelling")
    func preservesUnsupportedValues() {
        let quoted = TLAValue.tuple([.string("e\u{301}"), .string("tab\tquote\"")])
        #expect(quoted.expressionSyntax?.is(TupleExprSyntax.self) == true)
        #expect(quoted.expressionSyntax?.description == quoted.description)
        #expect(quoted.description == #"<<"__SwiftTLA_UTF8_V1__65CC81", "tab\tquote\"">>"#)

        let symbols = TLAValue.set([.constant("e\u{301}"), .constant("z")])
        #expect(symbols.description.utf8.elementsEqual("{z, e\u{301}}".utf8))

        let keywordField = TLAValue.record(["CASE": .bool(false)])
        #expect(keywordField.expressionSyntax?.is(RecordConstructorExprSyntax.self) == true)
        #expect(keywordField.description == "[CASE |-> FALSE]")

        let contextual = TLAValue.record(["DOMAIN": .int(1), "WF_": .int(2), "_": .int(3)])
        let keyed = TLAValue.function([.string("DOMAIN"): .int(1), .string("WF_"): .int(2), .string("_"): .int(3)])
        #expect(contextual.expressionSyntax?.is(FunctionConstructorExprSyntax.self) == true)
        #expect(contextual.description == keyed.description)

        let negativeKey = TLAValue.function([.int(-1): .int(2), .int(0): .int(3)])
        #expect(negativeKey.expressionSyntax?.is(FunctionConstructorExprSyntax.self) == true)
        #expect(negativeKey.description == #"[__tla_fn_0 \in {-1, 0} |-> CASE (__tla_fn_0 = -1) -> 2 [] (__tla_fn_0 = 0) -> 3]"#)
    }
}

/// Values for comparing spellings: deterministic, small, and heavy on the cases a printer gets wrong.
private struct SpellingValues {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(bound))
    }

    static let integers = [0, 1, -1, 7, -42, 1_000_000_000, -1_000_000_000, 1_000_000_001, -1_000_000_001,
                           3_000_000_007, -3_000_000_007, Int.max, Int.min, 2_000_000_000_000_000_000]
    static let strings = ["", "a", "say \"hi\"", "back\\slash", "line\nbreak", "tab\tcr\r", "feed\u{0C}", "caf\u{E9}",
                          "bell\u{07}", "__SwiftTLA_UTF8_V1__41", "__tla_fn_0", "{x}", "[] ->"]
    static let names = ["a", "z", "x1", "Symbol", "__tla_fn_0", "__tla_fn_1", "M!x", "bad name", "TRUE", "1a", ""]

    mutating func value(depth: Int) -> TLAValue {
        let kind = next(depth > 0 ? 8 : 4)
        switch kind {
        case 0: return .int(Self.integers[next(Self.integers.count)])
        case 1: return .bool(next(2) == 0)
        case 2: return .string(Self.strings[next(Self.strings.count)])
        case 3: return .constant(Self.names[next(Self.names.count)])
        case 4: return .set(Set((0..<next(4)).map { _ in value(depth: depth - 1) }))
        case 5: return .tuple((0..<next(4)).map { _ in value(depth: depth - 1) })
        case 6: return .record(TLARecord((0..<next(4)).map { _ in .init(Self.names[next(Self.names.count)], value(depth: depth - 1)) }))
        default:
            var mapping: [TLAValue: TLAValue] = [:]
            let constant = next(3) == 0 ? value(depth: depth - 1) : nil
            for _ in 0..<next(4) { mapping[value(depth: depth - 1)] = constant ?? value(depth: depth - 1) }
            return .function(mapping)
        }
    }
}

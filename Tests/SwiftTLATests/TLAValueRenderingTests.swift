import Testing
@testable import SwiftTLA

struct TLAValueRenderingTests {
    @Test("Structured values retain tuple order, lexical set order and ordered record fields")
    func nestedValue() throws {
        let value = TLAValue.tuple([
            .int(-1),
            .set([.int(2), .int(10), .bool(true)]),
            .record(.init([.init("z", .int(3)), .init("a", .constant("Symbol"))])),
        ])
        let syntax = try #require(value.expressionSyntax)
        #expect(syntax.expressionKind == .tuple)
        #expect(syntax.operands.map(\.expressionKind) == [.prefix(.negative), .setEnumeration, .recordLiteral])
        #expect(syntax.operands[1].operands.map(\.description) == ["10", "2", "TRUE"])
        let expected = "<<-1, {10, 2, TRUE}, [a |-> Symbol, z |-> 3]>>"
        #expect(syntax.description == expected)
        #expect(value.description == expected)

        #expect(TLAValue.tuple([]).expressionSyntax?.description == "<<>>")
        #expect(TLAValue.set([]).expressionSyntax?.description == "{}")
    }

    @Test("Structured function values retain domain order and avoid capturing model values")
    func functionValue() throws {
        let value = TLAValue.function([
            .constant("__tla_fn_0"): .int(2),
            .constant("B"): .function([:]),
        ])
        let syntax = try #require(value.expressionSyntax)
        #expect(syntax.expressionKind == .functionConstructor)
        #expect(syntax.operands.last?.expressionKind == .caseExpression)
        let expected = #"[__tla_fn_0_ \in {B, __tla_fn_0} |-> CASE (__tla_fn_0_ = B) -> [__tla_fn_1 \in {} |-> TRUE] [] (__tla_fn_0_ = __tla_fn_0) -> 2]"#
        #expect(syntax.description == expected)
        #expect(value.description == expected)
        #expect(TLAValue.record(.init([])).expressionSyntax?.description == #"[__tla_fn_0 \in {} |-> TRUE]"#)

        let constant = TLAValue.function([.int(10): .int(4), .int(2): .int(4)])
        #expect(constant.expressionSyntax?.description == #"[__tla_fn_0 \in {2, 10} |-> 4]"#)
    }

    @Test("TLC-safe natural arithmetic and unary negatives keep their spelling")
    func integerOperands() throws {
        let small = try #require(TLAValue.int(-1_000_000_000).expressionSyntax)
        #expect(small.expressionKind == .prefix(.negative))
        #expect(small.description == "-1000000000")
        let maximum = try #require(TLAValue.int(Int.max).expressionSyntax)
        #expect(maximum.expressionKind == .parentheses)
        #expect(maximum.description == "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)")
        #expect(TLAValue.int(Int.min).expressionSyntax == nil)
        #expect(TLAValue.int(Int.min).description == "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)")
    }

    @Test("Unsupported construction retains exact existing string, field and operator spelling")
    func preservesUnsupportedValues() {
        let quoted = TLAValue.tuple([.string("e\u{301}"), .string("tab\tquote\"")])
        #expect(quoted.expressionSyntax == nil)
        #expect(quoted.description == #"<<"__SwiftTLA_UTF8_V1__65CC81", "tab\tquote\"">>"#)

        let keywordField = TLAValue.record(["CASE": .bool(false)])
        #expect(keywordField.expressionSyntax == nil)
        #expect(keywordField.description == "[CASE |-> FALSE]")

        let negativeKey = TLAValue.function([.int(-1): .int(2), .int(0): .int(3)])
        #expect(negativeKey.expressionSyntax == nil)
        #expect(negativeKey.description == #"[__tla_fn_0 \in {-1, 0} |-> CASE (__tla_fn_0 = -1) -> 2 [] (__tla_fn_0 = 0) -> 3]"#)
    }
}

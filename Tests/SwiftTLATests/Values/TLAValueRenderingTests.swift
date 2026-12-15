import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TLAValueRenderingTests {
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

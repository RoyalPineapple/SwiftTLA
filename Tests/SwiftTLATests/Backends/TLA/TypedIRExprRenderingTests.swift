import SwiftTLAExport
import Testing
import TLAPlusSyntax

struct TypedIRExprRenderingTests {
    @Test("Quantifiers, comprehensions and ordered branches remain structured under a tuple")
    func nestedOperands() throws {
        let item = TLAName("item")!, member = TLAName("member")!
        let domain = TLA.set([.int(1), .int(2)])
        let matches = TLA.infix(.equal, .name(item), .int(2))
        let filter = TLA.filter(item, in: domain, matches)
        let map = TLA.map(.name(item), item, in: domain)
        let all = TLA.quantified(.forAll, member, in: filter, .infix(.equal, .name(member), .int(2)))
        let ordered = TLA.ifThenElse(.bool(true), .int(1), .ifThenElse(.bool(true), .int(2), .int(3)))
        let syntax = TLA.tuple([map, all, ordered]).syntax
        #expect(syntax.is(TupleExprSyntax.self))
        #expect(syntax.operands[0].is(SetOfAllExprSyntax.self))
        #expect(syntax.operands[1].is(BoundQuantifierExprSyntax.self))
        #expect(syntax.operands[2].is(IfExprSyntax.self))
        #expect(syntax.operands[2].operands.last?.is(IfExprSyntax.self) == true)
        #expect(syntax.description ==
            #"<<{item : item \in {1, 2}}, \A member \in {item \in {1, 2} : item = 2} : member = 2, IF TRUE THEN 1 ELSE IF TRUE THEN 2 ELSE 3>>"#)
    }

    @Test("Configured words stay typed through the arithmetic call and ordered set operands")
    func configuredWords() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Wire {
                private(set) var maximum = 9_223_372_036_854_775_807
                private(set) var sum = 10 + -1
                private(set) var set: Set<Int> = [2, 10, -1]
            }
            """, declaration: "Wire")
        let initial = try turn.expression("Init")
        let syntax = try #require(initial.operands.first { $0.operands.first?.trimmedDescription == "sum" }?.operands.last)
        let tag = "\"__SwiftTLA_UTF8_V1__INT64\""
        let minusOne = "<<\(tag), -1, 65535, 65535, 65535>>"
        let positiveTen = "<<\(tag), 0, 0, 0, 10>>"
        let positiveTwo = "<<\(tag), 0, 0, 0, 2>>"
        #expect(syntax.is(OperatorApplicationExprSyntax.self))
        #expect(syntax.operands.suffix(2).allSatisfy { $0.is(TupleExprSyntax.self) })
        #expect(syntax.trimmedDescription == "__SwiftIntAdd(\(positiveTen), \(minusOne))")

        let written = try #require(initial.operands.first { $0.operands.first?.trimmedDescription == "set" }?.operands.last)
        #expect(written.is(SetEnumerationExprSyntax.self))
        #expect(written.operands.count == 3 && written.operands.allSatisfy { $0.is(TupleExprSyntax.self) })
        #expect(written.trimmedDescription == "{\(positiveTwo), \(positiveTen), \(minusOne)}")
    }

    @Test("An emitted assignment and its temporal action frame keep the typed variable operand")
    func generatedAssignmentAndFrame() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Flag {
                private(set) var flag = false
                @Action mutating func set() { flag = true }
            }
            """, declaration: "Flag")
        let assignment = try turn.expression("set")
        #expect(assignment.operatorText == "=")
        #expect(assignment.operands.first?.operatorText == "'")
        #expect(assignment.trimmedDescription == "flag' = TRUE")
        let temporal = try #require(try turn.expression("Spec").operands.last)
        #expect(temporal.operatorText == "[]" && temporal.operands.first?.is(ActionExprSyntax.self) == true)
        #expect(temporal.operands.first?.operands.map(\.trimmedDescription) == ["Next", "flag"])
        #expect(temporal.trimmedDescription == "[][Next]_flag")
    }

    @Test("An existential action retains its LET, conditional and conjunction as nested operands")
    func compoundAction() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Compound {
                private(set) var flag = false
                @Action mutating func advance() throws {
                    let choice = try #oneOf([false, true])
                    let saved = choice
                    if true { try #when(true); flag = saved }
                }
            }
            """, declaration: "Compound")
        let existential = try turn.expression("advance")
        let definition = try #require(existential.operands.last)
        let conditional = try #require(definition.operands.last)
        #expect(existential.is(BoundQuantifierExprSyntax.self))
        #expect(definition.is(LetExprSyntax.self))
        #expect(conditional.is(IfExprSyntax.self))
        #expect(conditional.operands[1].operatorText == "/\\")
        #expect(existential.trimmedDescription ==
            #"\E choice \in {FALSE, TRUE} : LET saved == choice IN IF TRUE THEN TRUE /\ flag' = saved ELSE UNCHANGED flag"#)
    }

    @Test("A fallible child keeps the compound action layout in the syntax tree")
    func compoundWithCheckedOperand() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Checked {
                private(set) var count = 0
                private(set) var stable = false
                @Action mutating func divide() { count = 1 / 0 }
            }
            """, declaration: "Checked")
        let action = try turn.expression("divide")
        #expect(action.is(IfExprSyntax.self))
        #expect(action.operands[1].operatorText == "/\\")
        #expect(action.operands[1].operands.map(\.trimmedDescription) == ["count' = SwiftDiv(1, 0)", "UNCHANGED stable"])
        #expect(action.operands[2].trimmedDescription == "FALSE")
        #expect(try turn.definition(turn.safety("divide")) == "0 /= 0")
    }
}

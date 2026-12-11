import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("Expression conditional preservation")
struct ExpressionConditionalFailureProofTests {
    @Test("Generated conditional expression matches the proof inputs")
    func generatedConditionalExpressionProofInputs() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("ChoiceEvaluationFailureFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "ExpressionConditionalFailureModel" })
        let compiled = try TLASpecVerifier.parseAndVerify(declaration)
        func actionValues(_ action: CompiledActionExpr) -> [CompiledExpression] {
            switch action {
            case .assign(_, let value): return [value]
            case .guard_(let condition): return [condition]
            case .existsAction(_, let domain, let body), .define(_, let domain, let body):
                return [domain] + actionValues(body)
            case .ifElse(let condition, let yes, let no):
                return [condition] + actionValues(yes) + actionValues(no)
            case .and(let yes, let no), .or(let yes, let no):
                return actionValues(yes) + actionValues(no)
            case .unchanged: return []
            }
        }
        func conditionals(in value: CompiledExpression) -> [CompiledExpression] {
            let selected: [CompiledExpression]
            if case .ifThenElse = value.operation { selected = [value] } else { selected = [] }
            return selected + value.children.flatMap(conditionals)
        }
        let action = try #require(compiled.program.behavior.actions.first)
        let loweredConditionals = actionValues(action.body).flatMap(conditionals)
        #expect(loweredConditionals.count == 1)
        let value = try #require(loweredConditionals.first)
        guard value.children.count == 3,
              case .equal = value.children[0].operation,
              case .choose = value.children[1].operation,
              case .modulo = value.children[2].operation else {
            Issue.record("The source expression no longer lowers to the proved conditional rule")
            return
        }
        var emitter = NativeSwiftEmitter(model: compiled)
        let members = try emitter.machineMembers()
        _ = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_step0"
        })
        _ = try #require(members.first {
            $0.as(VariableDeclSyntax.self)?.bindings.first?.pattern
                .as(IdentifierPatternSyntax.self)?.identifier.text == "_closedChoice0"
        })

        let rendered = try compiledFixture(ExpressionConditionalFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["TypeOK", "__SwiftTLAEvaluationOK"]))
    }
}

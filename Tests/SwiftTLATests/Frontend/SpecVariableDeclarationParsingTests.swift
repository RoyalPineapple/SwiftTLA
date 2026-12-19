import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftSyntax
import SwiftParser
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized) struct SpecVariableDeclarationParsingTests {

    @Test func finiteVariableDomainsCompareAsFormalSets() throws {
        func specification(_ values: [StateExpr]) -> TLASpec {
            TLASpec(
                name: "CanonicalTestSpec",
                variables: [.init(
                    name: "counter",
                    initialization: .memberOf(.setLiteral(values)),
                    generatedSwiftType: "Int",
                    origin: .source
                )],
                actions: [],
                invariants: []
            )
        }
        let parsed = specification([.int(0), .int(1)])
        let built = specification([.int(1), .int(0)])

        #expect(try parsed.compile().identity == built.compile().identity)
    }

    @Test func formalOperatorDefinitionsAffectCompilationIdentity() throws {
        let parserTree = canonicalTestSpec(
            variables: [],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                FormalOperatorDefinition(
                    name: "increment",
                    parameters: [.value("value")],
                    body: .add(.variable("value"), .int(1))
                )
            ]
        )
        let builderTree = canonicalTestSpec(
            variables: [],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                FormalOperatorDefinition(
                    name: "increment",
                    parameters: [.value("value")],
                    body: .add(.variable("value"), .int(2))
                )
            ]
        )

        #expect(try parserTree.compile().identity != builderTree.compile().identity)
    }

    @Test func formalDefinitionParameterNamesShareCompilationIdentity() throws {
        let parserTree = canonicalTestSpec(
            variables: [],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                FormalOperatorDefinition(
                    name: "apply",
                    parameters: [.operator("transform", arity: 1), .value("input")],
                    body: .operatorApplication(
                        .reference("transform", arity: 1),
                        [.value(.variable("input"))]
                    )
                )
            ]
        )
        let builderTree = canonicalTestSpec(
            variables: [],
            actions: [],
            invariants: [],
            formalOperatorDefinitions: [
                FormalOperatorDefinition(
                    name: "apply",
                    parameters: [.operator("operation", arity: 1), .value("value")],
                    body: .operatorApplication(
                        .reference("operation", arity: 1),
                        [.value(.variable("value"))]
                    )
                )
            ]
        )

        #expect(try parserTree.compile().identity == builderTree.compile().identity)
    }

    @Test func explicitlyTypedBinaryFormalCallPreservesItsArguments() throws {
        let built: Expr<Bool> = FormalCall(as: Bool.self, "SafeAt", 3, 5)
        let parsed = ModelParser.decodeTypedFacadeValue(
            try parseSpecTestExpression("FormalCall(as: Bool.self, \"SafeAt\", 3, 5)")
        )

        #expect(parsed == built.stateExpr)
        #expect(built.stateExpr == .operatorApplication(
            .reference("SafeAt", arity: 2), [.value(3), .value(5)]
        ))
    }

    @Test("typed facade closure binders preserve lexical shadowing")
    func typedFacadeBindersPreserveLexicalShadowing() throws {
        let parsed = try #require(ModelParser.decodeTypedFacadeValue(
            try parseSpecTestExpression("""
            ForAll(in: IntRange(1, through: 2)) { outer in
                Exists(in: IntRange(1, through: 2)) { inner in
                    outer.expr + inner.expr > 0
                }
            }
            """)
        ))

        #expect(parsed == .forAll(
            .integerRange(.int(1), .int(2)),
            "outer",
            .exists(
                .integerRange(.int(1), .int(2)),
                "inner",
                .greaterThan(.add(.variable("outer"), .variable("inner")), .int(0))
            )
        ))
    }

    @Test func localOperatorParameterNamesAreAlphaEquivalent() throws {
        let parserTree = canonicalTestSpec(
            variables: [("counter", .value(.int(0)))],
            actions: [(
                "advance",
                .guard_(.letIn([
                    LocalOperator(
                        "Twice",
                        parameters: ["input"],
                        body: .add(.variable("input"), .variable("input"))
                    )
                ], .operatorApplication(
                    .reference("Twice", arity: 1),
                    [.value(.variable("counter"))]
                ))),
                []
            )],
            invariants: []
        )
        let builderTree = canonicalTestSpec(
            variables: [("counter", .value(.int(0)))],
            actions: [(
                "advance",
                .guard_(.letIn([
                    LocalOperator(
                        "Twice",
                        parameters: ["value"],
                        body: .add(.variable("value"), .variable("value"))
                    )
                ], .operatorApplication(
                    .reference("Twice", arity: 1),
                    [.value(.variable("counter"))]
                ))),
                []
            )],
            invariants: []
        )

        #expect(try parserTree.compile().identity == builderTree.compile().identity)
    }

}

import Testing
@testable import SwiftTLACompiler

/// The expected values and text in this suite are written by hand from the model declared here.
struct OperatorCaptureScopeTests {
    /// `LastMatch(n)` is the greatest member of {1, 3} that is at most `n`, or 0 when there is none.
    /// `Same` captures `z`. The recursive call is outside the quantifier that binds `z`.
    private static let source = """
        enum RecursiveCaptureScope {
            static var spec: TLASpec {
                #spec("RecursiveCaptureScope") {
                    let result = Var<Int>("result")
                    Variable(result, 5)
                    FormalDefinition("Holds", parameters: [.operator("test", arity: 1), .value("item")],
                        body: StateExpr.operatorApplication(.reference("test", arity: 1), [
                            .value(StateExpr.variable("item"))
                        ]))
                    SwiftTLA.Action("advance") {
                        result.becomes(Expr<Int>(StateExpr.letIn([
                            LocalOperator("LastMatch", parameters: ["n"], body: StateExpr.if(
                                StateExpr.variable("n") <= 0,
                                then: 0,
                                else: StateExpr.if(
                                    StateExpr.exists(StateExpr.set([1, 3]), "z", StateExpr.letIn([
                                        LocalOperator("Same", parameters: ["q"],
                                            body: StateExpr.variable("q") == StateExpr.variable("z"))
                                    ], StateExpr.operatorApplication(.reference("Holds", arity: 2), [
                                        .operator(.lambda(FormalLambda(parameters: ["r"],
                                            body: StateExpr.operatorApplication(.reference("Same", arity: 1), [
                                                .value(StateExpr.variable("r"))
                                            ])))),
                                        .value(StateExpr.variable("n"))
                                    ]))),
                                    then: StateExpr.variable("n"),
                                    else: StateExpr.operatorApplication(.reference("LastMatch", arity: 1), [
                                        .value(StateExpr.variable("n") - 1)
                                    ])
                                )
                            ))
                        ], StateExpr.operatorApplication(.reference("LastMatch", arity: 1), [
                            .value(StateExpr.variable("result") - 1)
                        ]))))
                    }
                }
            }
        }
        """

    private func compiled() throws -> MacroCompilation {
        let declaration = try CompiledModel.sourceDeclaration(in: Self.source, named: "RecursiveCaptureScope")
        return try ModelSourceCompiler.parseAndVerify(declaration)
    }

    @Test("A recursive call outside a quantifier returns the same value as its unfolded definition")
    func executesRecursionOutsideQuantifier() throws {
        let members = try generatedMemberSource(for: compiled())
        let run = try runExternalGeneratedConsumer("""
            import SwiftTLA

            enum RecursiveCaptureScope {
            \(members)
            }

            @main struct ObserveCaptureScope {
                static func main() throws {
                    var machine = try RecursiveCaptureScope.Machine.makeMachine()
                    for _ in 0..<3 {
                        try machine.send(.advance)
                        print(machine.state.result)
                    }
                }
            }
            """)
        try #require(run.status == 0, "\(run.output)")
        // LastMatch(4), LastMatch(2) and LastMatch(0).
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == ["3", "1", "0"])
    }

    @Test("A recursive operator is exported without a parameter for a value that its own quantifier binds")
    func exportsRecursionOutsideQuantifier() throws {
        let module = try compiled().program.renderModule().renderedModuleSource
        #expect(module.contains("\nRECURSIVE LastMatch(_), Same(_, _)\n"
            + "Holds(test(_), item) == test(item)\n"
            + "LastMatch(n) == (IF (n <= 0) THEN 0 ELSE (IF (\\E z \\in {1, 3} : "
            + "Holds(LAMBDA r : Same(r, z), n)) THEN n ELSE LastMatch((n - 1))))\n"
            + "Same(q, z) == (q = z)\n"), "\(module)")
        #expect(!module.contains("resolvedFunction"))
    }
}

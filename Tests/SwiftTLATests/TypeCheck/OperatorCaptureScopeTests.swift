import Testing
@testable import SwiftTLACompiler

/// The expected values and text in this suite are written by hand from the models declared here.
struct OperatorCaptureScopeTests {
    /// One integer variable `result`, and one action `advance` that assigns `value` to it.
    private static func source(named name: String, initially initial: Int, definitions: String, value: String) -> String {
        """
        enum \(name) {
            static var spec: TLASpec {
                #spec("\(name)") {
                    let result = Var<Int>("result")
                    Variable(result, \(initial))
                    \(definitions)
                    SwiftTLA.Action("advance") { result.becomes(Expr<Int>(\(value))) }
                }
            }
        }
        """
    }

    private static let holds = """
        FormalDefinition("Holds", parameters: [.operator("test", arity: 1), .value("item")],
            body: StateExpr.operatorApplication(.reference("test", arity: 1), [.value(StateExpr.variable("item"))]))
        """

    private static let apply = """
        FormalDefinition("Apply", parameters: [.operator("step", arity: 1), .value("input")],
            body: StateExpr.operatorApplication(.reference("step", arity: 1), [.value(StateExpr.variable("input"))]))
        """

    /// `LastMatch(n)` is the greatest member of {1, 3} that is at most `n`, or 0 when there is none.
    /// `matches` reads `n` and the quantified `z`; `next` is `LastMatch(n - 1)`, outside the quantifier.
    private static func lastMatch(matches: String, next: String) -> String {
        """
        StateExpr.letIn([
            LocalOperator("LastMatch", parameters: ["n"], body: StateExpr.if(
                StateExpr.variable("n") <= 0,
                then: 0,
                else: StateExpr.if(
                    StateExpr.exists(StateExpr.set([1, 3]), "z", \(matches)),
                    then: StateExpr.variable("n"),
                    else: \(next)
                )
            ))
        ], StateExpr.operatorApplication(.reference("LastMatch", arity: 1), [
            .value(StateExpr.variable("result") - 1)
        ]))
        """
    }

    /// `Same` captures `z`, and a lambda calls it.
    private static let directRecursion = source(named: "RecursiveCaptureScope", initially: 5, definitions: holds,
        value: lastMatch(
            matches: """
                StateExpr.letIn([
                    LocalOperator("Same", parameters: ["q"], body: StateExpr.variable("q") == StateExpr.variable("z"))
                ], StateExpr.operatorApplication(.reference("Holds", arity: 2), [
                    .operator(.lambda(FormalLambda(parameters: ["r"],
                        body: StateExpr.operatorApplication(.reference("Same", arity: 1), [
                            .value(StateExpr.variable("r"))
                        ])))),
                    .value(StateExpr.variable("n"))
                ]))
                """,
            next: """
                StateExpr.operatorApplication(.reference("LastMatch", arity: 1), [.value(StateExpr.variable("n") - 1)])
                """))

    /// One lambda captures `z`. Another lambda, outside the quantifier, makes the recursive call.
    private static let recursionThroughLambda = source(named: "RecursiveCallbackScope", initially: 5,
        definitions: holds + "\n" + apply,
        value: lastMatch(
            matches: """
                StateExpr.operatorApplication(.reference("Holds", arity: 2), [
                    .operator(.lambda(FormalLambda(parameters: ["r"],
                        body: StateExpr.variable("r") == StateExpr.variable("z")))),
                    .value(StateExpr.variable("n"))
                ])
                """,
            next: """
                StateExpr.operatorApplication(.reference("Apply", arity: 2), [
                    .operator(.lambda(FormalLambda(parameters: ["q"],
                        body: StateExpr.operatorApplication(.reference("LastMatch", arity: 1), [
                            .value(StateExpr.variable("q"))
                        ])))),
                    .value(StateExpr.variable("n") - 1)
                ])
                """))

    /// `Same` captures the outer `x`, which is 5. The lambda that calls it is inside another binder named `x`.
    private static let shadowedCapture = source(named: "ShadowedCaptureScope", initially: 1, definitions: holds,
        value: """
            StateExpr.if(
                StateExpr.exists(StateExpr.set([5]), "x", StateExpr.letIn([
                    LocalOperator("Same", parameters: ["q"], body: StateExpr.variable("q") == StateExpr.variable("x"))
                ], StateExpr.exists(StateExpr.set([2, 4]), "x",
                    StateExpr.operatorApplication(.reference("Holds", arity: 2), [
                        .operator(.lambda(FormalLambda(parameters: ["r"],
                            body: StateExpr.operatorApplication(.reference("Same", arity: 1), [
                                .value(StateExpr.variable("r"))
                            ])))),
                        .value(StateExpr.variable("x") + StateExpr.variable("result"))
                    ])))),
                then: 7,
                else: 0
            )
            """)

    private func compiled(_ source: String, named name: String) throws -> MacroCompilation {
        try ModelSourceCompiler.parseAndVerify(CompiledModel.sourceDeclaration(in: source, named: name))
    }

    /// The values of `result` after each of `steps` sends to the generated machine.
    private func results(of source: String, named name: String, steps: Int) throws -> [String] {
        let members = try generatedMemberSource(for: compiled(source, named: name))
        let run = try runExternalGeneratedConsumer("""
            import SwiftTLA

            enum \(name) {
            \(members)
            }

            @main struct ObserveCaptureScope {
                static func main() throws {
                    var machine = try \(name).Machine.makeMachine()
                    for _ in 0..<\(steps) {
                        try machine.send(.advance)
                        print(machine.state.result)
                    }
                }
            }
            """)
        try #require(run.status == 0, "\(run.output)")
        return run.output.split(whereSeparator: \.isNewline).map(String.init)
    }

    @Test("A recursive call outside a quantifier returns the same value as its unfolded definition")
    func executesRecursionOutsideQuantifier() throws {
        // LastMatch(4), LastMatch(2) and LastMatch(0).
        #expect(try results(of: Self.directRecursion, named: "RecursiveCaptureScope", steps: 3) == ["3", "1", "0"])
    }

    @Test("A recursive operator is exported without a parameter for a value that its own quantifier binds")
    func exportsRecursionOutsideQuantifier() throws {
        let module = try compiled(Self.directRecursion, named: "RecursiveCaptureScope")
            .program.renderModule().renderedModuleSource
        #expect(module.contains("\nRECURSIVE LastMatch(_), Same(_, _)\n"
            + "Holds(test(_), item) == test(item)\n"
            + "LastMatch(n) == (IF (n <= 0) THEN 0 ELSE (IF (\\E z \\in {1, 3} : "
            + "Holds(LAMBDA r : Same(r, z), n)) THEN n ELSE LastMatch((n - 1))))\n"
            + "Same(q, z) == (q = z)\n"), "\(module)")
        #expect(!module.contains("resolvedFunction"))
    }

    @Test("A recursive call in a lambda outside a quantifier returns the same value as its unfolded definition")
    func executesRecursionThroughLambda() throws {
        // LastMatch(4), LastMatch(2) and LastMatch(0).
        #expect(try results(of: Self.recursionThroughLambda, named: "RecursiveCallbackScope", steps: 3) == ["3", "1", "0"])
    }

    @Test("A lambda outside a quantifier is exported without a parameter for the value that the quantifier binds")
    func exportsRecursionThroughLambda() throws {
        let module = try compiled(Self.recursionThroughLambda, named: "RecursiveCallbackScope")
            .program.renderModule().renderedModuleSource
        // TLA+ has no recursive operator with an operator parameter, so each call of one is a separate definition.
        let function = "__RecursiveCallbackScope_resolvedFunction"
        let definitions = """

            RECURSIVE LastMatch(_), \(function)1(_, _), \(function)2(_, _), \(function)3(_), \(function)4(_)
            LastMatch(n) == (IF (n <= 0) THEN 0 ELSE (IF (\\E z \\in {1, 3} : \(function)1(n, z)) THEN n ELSE \(function)3((n - 1))))
            \(function)1(item, z) == \(function)2(item, z)
            \(function)2(r, z) == (r = z)
            \(function)3(input) == \(function)4(input)
            \(function)4(q) == LastMatch(q)

            """
        #expect(module.contains(definitions), "\(module)")
    }

    @Test("A lambda passes on a captured value whose name an inner binder reuses")
    func executesShadowedCapture() throws {
        // 1 + 4 is the outer x. 7 + 2 and 7 + 4 are not.
        #expect(try results(of: Self.shadowedCapture, named: "ShadowedCaptureScope", steps: 2) == ["7", "0"])
    }
}

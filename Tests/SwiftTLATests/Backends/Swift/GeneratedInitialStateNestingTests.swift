import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompiler
import Testing

/// The generated initial-state code nests the same however many variables a model has.
///
/// `swifttla-generate` parses every expansion again with SwiftParser's default nesting limit,
/// 20 levels in a debug build. Past it the tool used to crawl for minutes on one model.
struct GeneratedInitialStateNestingTests {
    typealias Model = ManyVariableInitialStateModel

    @Test("Initial-state code of a sixteen-variable model stays within a fixed nesting depth",
          .timeLimit(.minutes(1)))
    func initialStateNestingIsBounded() throws {
        let members = try compiledFixture(Model.self, in: "GeneratedInitialStateNestingFixtures.swift").nativeMembers()
        let initialStates = try #require(members.lazy.compactMap {
            InitialStatesFinder.find(in: $0)
        }.first)
        // The generated loop binds checked choices in sequence. More fields may widen the
        // initializer and the prefix projection, but must not deepen the syntax tree.
        let depth = Self.maximumNesting(initialStates)
        #expect(depth <= 9, "Initial syntax nests \(depth) levels")
        // What the tool parses again: each member as its own text, with the default limit.
        for member in members {
            let syntax = Parser.parse(source: member.description)
            #expect(!syntax.hasMaximumNestingLevelOverflow)
            #expect(!syntax.hasError, "\(member.description.prefix(220))")
        }
    }

    @Test("Initial states of a sixteen-variable model come in candidate order")
    func initialStatesKeepCandidateOrder() throws {
        let machines = try Model.initialMachines()
        let starts = machines.map { [$0.c0, $0.c1, $0.c2] }
        #expect(starts == [[0, 0, 0], [0, 0, 1], [0, 1, 0], [0, 1, 1], [1, 0, 1], [1, 1, 1]])
        #expect(machines.allSatisfy { $0.v12 == 0 && $0.v5 == 0 })
    }

    @Test("A selected start of a sixteen-variable model is checked against every initializer")
    func selectedStartIsChecked() throws {
        let start = Self.state(c0: 1, c1: 0, c2: 1)
        let selected = try Model.makeMachine(start)
        #expect(selected.c0 == 1 && selected.c1 == 0 && selected.c2 == 1)
        #expect([selected.v0, selected.v1, selected.v2, selected.v3, selected.v4, selected.v5, selected.v6,
                 selected.v7, selected.v8, selected.v9, selected.v10, selected.v11, selected.v12].allSatisfy { $0 == 0 })
        for invalid in [
            Self.state(c0: 1, c1: 0, c2: 0),
            Self.state(c0: 0, c1: 2, c2: 0),
            Self.state(c0: 0, c1: 0, c2: 0, v5: 1),
            Self.state(c0: 0, c1: 0, c2: 0, v12: 1)
        ] {
            #expect(throws: GeneratedMachineError.invalidInitialState) { try Model.makeMachine(invalid) }
        }
    }

    @Test("The empty offer skips the trailing divide and later offers keep both computed prerequisites")
    func computedChoiceStarts() throws {
        let starts = try ComputedChoiceStart.initialMachines(configuration: .init(unit: 3))
        let rows = starts.map { [$0.seed, $0.adjusted, $0.bound, $0.chosen, $0.cost, $0.visits] }
        #expect(rows == [[5, 6, 2, 0, 6, 0], [5, 6, 2, 1, 6, 0], [3, 4, 1, 0, 12, 0]])
    }

    @Test("The initializer reuses exactly the local values prepared for the dependent offer")
    func computedChoiceBindings() throws {
        let members = try compiledFixture(ComputedChoiceStart.self, in: "GeneratedInitialStateNestingFixtures.swift").nativeMembers()
        let initial = try #require(members.lazy.compactMap { InitialStatesFinder.find(in: $0) }.first)
        let loop = try #require(initial.body?.statements.compactMap { $0.item.as(RepeatStmtSyntax.self) }.first)
        let bindings = loop.body.statements.compactMap { $0.item.as(VariableDeclSyntax.self) }.flatMap(\.bindings)
        let prepared = bindings.compactMap { binding -> String? in
            guard let call = binding.initializer?.value.as(TryExprSyntax.self)?.expression.as(FunctionCallExprSyntax.self),
                  call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "_checkedInitialValue"
            else { return nil }
            return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
        }
        try #require(prepared.count == 2)
        let construction = try #require(bindings.compactMap { $0.initializer?.value.as(FunctionCallExprSyntax.self) }.first {
            $0.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "ComputedChoiceStart"
        })
        let arguments = construction.arguments.filter { $0.label?.text.hasPrefix("_swiftTLAValue_") == true }
        #expect(arguments.compactMap { $0.label?.text } == ["_swiftTLAValue_bound", "_swiftTLAValue_adjusted"])
        let supplied = try arguments.map { argument in
            let wrap = try #require(argument.expression.as(FunctionCallExprSyntax.self))
            return try #require(wrap.arguments.first?.expression.as(DeclReferenceExprSyntax.self)?.baseName.text)
        }
        // Swift assigns adjusted then bound. The parameters follow declaration order.
        #expect(supplied == Array(prepared.reversed()))
    }

    /// A start with every variable the test does not name at 0. The generated `State` initializer takes each field.
    static func state(c0: Int, c1: Int, c2: Int, v5: Int = 0, v12: Int = 0) -> Model {
        Model(c0: c0, v0: 0, v1: 0, v2: 0, v3: 0, v4: 0, v5: v5, c1: c1,
                    v6: 0, v7: 0, v8: 0, v9: 0, v10: 0, v11: 0, c2: c2, v12: v12)
    }

    /// The deepest run of open `(`, `{`, `[` and `<`, counted the way SwiftParser counts nesting.
    static func maximumNesting(_ node: some SyntaxProtocol) -> Int {
        var depth = 0
        var deepest = 0
        for token in node.tokens(viewMode: .sourceAccurate) {
            switch token.tokenKind {
            case .leftParen, .leftBrace, .leftSquare, .leftAngle:
                depth += 1
                deepest = max(deepest, depth)
            case .rightParen, .rightBrace, .rightSquare, .rightAngle:
                depth -= 1
            default:
                break
            }
        }
        return deepest
    }
}

final class InitialStatesFinder: SyntaxVisitor {
    private var found: FunctionDeclSyntax?

    static func find(in node: some SyntaxProtocol) -> FunctionDeclSyntax? {
        let finder = InitialStatesFinder(viewMode: .sourceAccurate)
        finder.walk(node)
        return finder.found
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if found == nil, node.name.text == "_initialStates" { found = node }
        return .skipChildren
    }
}

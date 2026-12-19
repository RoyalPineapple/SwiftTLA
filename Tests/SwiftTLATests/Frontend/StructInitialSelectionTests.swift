import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct StructInitialSelectionTests {
    @Test("The initial invariant selects complete starts and stays independent of transition checks")
    func selectsOnlyInitialStates() throws {
        typealias Model = InitialSelectionCounter
        let chosen = Model.State(count: 1, keepGoing: false)
        #expect(try Model.Machine.makeMachine(chosen).state == chosen)
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            _ = try Model.Machine.makeMachine(.init(count: 2, keepGoing: false))
        }
        let run = Model.Machine.ValidationScenario.run("OnlyBeforeTwo", checking: [.BeforeTwo], deadlock: nil)
        let graph = try run.explore(maximumStates: 6)
        let starts: Set<Model.State> = [
            .init(count: 0, keepGoing: false), .init(count: 0, keepGoing: true),
            .init(count: 1, keepGoing: false), .init(count: 1, keepGoing: true)
        ]
        #expect(Set(graph.initialStates.map(\.state)) == starts)
        let failure = try #require(graph.safetyViolations.first)
        #expect(graph.safetyViolations.count == 1)
        #expect(failure.key.state == .init(count: 2, keepGoing: false))
        #expect(failure.value == [.invariant(.BeforeTwo)])

        let compiled = try compiledFixture(Model.self, in: "StructInitialSelectionFixtures.swift")
        let rendered = try compiled.render(validation: run).tlaBundle
        let lines = rendered.tla.split(separator: "\n", omittingEmptySubsequences: false)
        let start = try #require(lines.firstIndex { $0.hasPrefix("Init ==") })
        let initial = lines[start...].prefix { !$0.isEmpty }
        #expect(initial.contains { $0.contains("Allowed") })
        #expect(!initial.contains { $0.contains("BeforeTwo") })
        #expect(rendered.cfg.contains("INVARIANT BeforeTwo"))
        #expect(!rendered.cfg.contains("INVARIANT Allowed"))
    }

    @Test("Preferred values follow same-type fields across formal renaming and reordered input rows")
    func preferredValuesFollowFields() throws {
        typealias Model = PreferredSelectionFields
        let preferred = try Model.Machine.makeMachine()
        #expect(preferred.state == .init(right: 1, left: 0))
        let projection = try preferred.formalProjection(of: preferred.snapshot)
        let renamedToken = try #require(TLAStateProjection.Token(validating: "RightFormal"))
        let leftToken = try #require(TLAStateProjection.Token(validating: "left"))
        #expect(projection.value(for: renamedToken) == .int(1))
        #expect(projection.value(for: leftToken) == .int(0))
        var afterCopy = preferred
        try afterCopy.send(.copyRight)
        #expect(afterCopy.state == .init(right: 1, left: 1))
        let swapped = try Model.Machine.makeMachine(.init(right: 0, left: 1))
        #expect(swapped.snapshot != preferred.snapshot)
        let starts = try Model.Machine.initialMachines()
        #expect(Set(starts.map(\.state)) == [
            .init(right: 0, left: 0), .init(right: 0, left: 1),
            .init(right: 1, left: 0), .init(right: 1, left: 1)
        ])

        let compiled = try compiledFixture(Model.self, in: "StructInitialSelectionFixtures.swift")
        var authored = compiled.parsedSpecification
        authored.preferredStart?.reverse()
        let reordered = try authored.compile()
        let renamed = try #require(reordered.layout.variables.first { $0.formalName == "RightFormal" })
        #expect(renamed.declaration.name == "right" && renamed.preferredValue == .integer(1))
        let left = try #require(reordered.layout.variables.first { $0.declaration.name == "left" })
        #expect(left.preferredValue == .integer(0))

        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: reordered))
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program,
            surface: GeneratedSurface(typeName: "PreferredSelectionFields")))
        let start = try #require(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }
            .first { $0.name.text == "makeMachine" && $0.signature.parameterClause.parameters.isEmpty })
        let selected = start.body?.statements.first?.item.as(ReturnStmtSyntax.self)?.expression
        #expect(selected?.trimmedDescription == "try Self.makeMachine(State(right: 1, left: 0))")
    }

    @Test("An explicitly selected empty public state keeps the selected initializer path")
    func preservesEmptyPreferredStart() throws {
        var specification = TLASpec(name: "EmptyPreferredSelection", variables: [
            NamedVar(name: "hidden", initialization: .value(.int(0)), origin: .compiler)
        ], actions: [], invariants: [])

        func emittedDefault() throws -> String {
            let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            var emitter = SwiftEmitter(model: try MacroCompilation(program: program,
                surface: GeneratedSurface(typeName: "EmptyPreferredSelection")))
            let start = try #require(try emitter.machineMembers().compactMap { $0.as(FunctionDeclSyntax.self) }
                .first { $0.name.text == "makeMachine" && $0.signature.parameterClause.parameters.isEmpty })
            return try #require(start.body).trimmedDescription
        }

        #expect(try emittedDefault().contains("_completedInitialStates"))
        specification.preferredStart = []
        #expect(try emittedDefault().contains("return try Self.makeMachine(State())"))
    }

    @Test("The compiler rejects preferred starts with missing, foreign, or duplicate fields",
          arguments: ["missing", "foreign", "formalAlias", "duplicate"])
    func rejectsMalformedPreferredFieldBinding(change: String) throws {
        let compiled = try compiledFixture(PreferredSelectionFields.self, in: "StructInitialSelectionFixtures.swift")
        var authored = compiled.parsedSpecification
        var rows = try #require(authored.preferredStart)
        let field: String
        switch change {
        case "missing":
            field = rows.removeLast().field
        case "foreign":
            field = "foreign"
            rows[0].field = field
        case "formalAlias":
            field = "RightFormal"
            rows[0].field = field
        default:
            field = rows[0].field
            rows.append(rows[0])
        }
        authored.preferredStart = rows
        do {
            _ = try authored.compile()
            Issue.record("Accepted a malformed preferred start")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidFormalDeclaration)
            #expect(diagnostic.path == "variables.\(field).preferredStart")
        }
    }

    @Test("Initial markers require one local computed invariant", arguments: [
        ("@Initial var allowed: Bool { value == 0 }", "same computed property as @Invariant"),
        (#"@Initial @Foreign.Invariant("Allowed") var allowed: Bool { value == 0 }"#, "Use @Invariant or @SwiftTLAMacros.Invariant."),
        (#"@Initial @TLAName("Allowed") @Reachable var allowed: Bool { value == 0 }"#, "same computed property as @Invariant"),
        (#"@Initial @TLAName("Allowed") @Invariant var allowed: Bool = true"#, "only a getter"),
        (#"@Initial @TLAName("Allowed") @Invariant func allowed() -> Bool { value == 0 }"#, "same computed property as @Invariant"),
        (#"@Initial @Initial @TLAName("Allowed") @Invariant var allowed: Bool { value == 0 }"#, "only once on an invariant"),
        (#"@Initial(true) @TLAName("Allowed") @Invariant var allowed: Bool { value == 0 }"#, "takes no arguments"),
        (#"""
        @Initial @TLAName("Allowed") @Invariant var allowed: Bool { value == 0 }
        @Initial @TLAName("Other") @Invariant var other: Bool { value == 1 }
        """#, "one selected invariant")
    ])
    func invalidSelection(_ member: String, _ diagnostic: String) {
        let source = """
        @TLAModel struct InvalidInitial {
            var value = 0
            @TLAName("Advance") @Action mutating func advance() { value += 1 }
            \(member)
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "InvalidInitial")
            Issue.record("Expected the invalid initial selection to fail: \(member)")
        } catch {
            #expect(String(describing: error).contains(diagnostic))
        }
    }
}

import SharedTypeFixtures
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct LibraryDeclarationTests {
    @Test("a linked authored function uses checked native arithmetic, including overflow")
    func linkedFunctionPreservesCheckedArithmetic() throws {
        let machines = try LibraryCounterModel.Machine.initialMachines()
        var normal = try #require(machines.first { $0.state.count == 0 })
        try normal.send(.advance)
        #expect(normal.state.count == 1)

        var overflowing = try #require(machines.first { $0.state.count == Int.max })
        let before = overflowing.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try overflowing.send(.advance)
        }
        #expect(overflowing.snapshot == before)
    }

    @Test("a plugin's own model macro expands actions, choices, invariants and a formal name")
    func clientNamedMacroExpandsTheWholeModel() throws {
        var machine = try NamedLibraryModel.Machine.makeMachine()
        try machine.send(.add(amount: 1))
        #expect(machine.state.count == 2)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        var violating = try NamedLibraryModel.Machine.makeMachine()
        try violating.send(.add(amount: 2))
        #expect(violating.state.count == 3)
        #expect(try violating.violatedInvariants(atLevel: 1) == [.small])

        let model = try CompiledModel(contentsOf: testSourceFile("LibraryDeclarationFixtures.swift"),
            declarationNamed: "NamedLibraryModel", linked: TLAStandardLibrary.linked + [CounterLibrary.self])
        #expect(try model.render().tlaBundle.root.name == "CountedLibrary")
    }

    private static func configuredLibraryModels() throws -> (original: CompiledModel, changedLink: CompiledModel) {
        let source = testSourceFile("LibraryDeclarationFixtures.swift")
        let original = try CompiledModel(contentsOf: source, declarationNamed: "ConfiguredLibraryModel",
            linked: TLAStandardLibrary.linked + [CounterLibrary.self])
        let changedLink = try CompiledModel(contentsOf: source, declarationNamed: "ConfiguredLibraryModel",
            linked: TLAStandardLibrary.linked + [FirstLibraryNamespace.CounterLibrary.self])
        return (original, changedLink)
    }

    @Test("The source compiler and installed macro bind a configuration to the same linked declaration")
    func configurationOwnsLinkedCompilation() throws {
        typealias Model = ConfiguredLibraryModel
        let (original, changedLink) = try Self.configuredLibraryModels()
        let configuration = Model.Configuration(amount: 3)
        #expect(Model.Configuration.modelCompilationIdentity == original.program.identity.value)
        #expect(changedLink.program.identity != original.program.identity)

        var machine = try Model.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.count == 0)
        try machine.send(.advance)
        #expect(machine.state.count == 4)
        let selected = try original.render(configuration: configuration).tlaBundle
        #expect(selected == (try original.render(configuration: configuration.formalParameters()).tlaBundle))
        try selected.validateDeclaredClosure()
        #expect(selected.imports.map(\.name) == ["CounterLibrary"])

        do {
            _ = try changedLink.render(configuration: configuration)
            Issue.record("The configuration accepted a different library behind the same Swift model name")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "configuration")
        }
        let explicitlyRebound = try changedLink.render(configuration: configuration.formalParameters()).tlaBundle
        try explicitlyRebound.validateDeclaredClosure()
        #expect(explicitlyRebound.imports != selected.imports)
        #expect(explicitlyRebound.imports.contains { $0.name == "CounterLibrary" && $0.tla.contains("101") })
    }

    @Test("TLC follows the configured checked call and distinguishes a different linked body",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCheckedCallUsesLinkedBody() throws {
        let (original, changedLink) = try Self.configuredLibraryModels()
        let configuration = ConfiguredLibraryModel.Configuration(amount: 3)
        let selected = try original.render(configuration: configuration).tlaBundle
        let rebound = try changedLink.render(configuration: configuration.formalParameters()).tlaBundle
        let name = "ConfiguredLibraryProbe"

        func check(_ bundle: TLAModuleBundle, expected: Int, id: String) throws -> (outcome: TLCExecutionOutcome, output: String) {
            guard case .compiled(_, _, let dependencies) = bundle.provenance else {
                throw TestProbeError.missingCompilerDependencies
            }
            let source = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            LibraryCount == count \in {0, \#(expected)}
            LibraryStates == TLCGet("stats").distinct = 2
            ====
            """#
            return try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(name, source)],
                root: name, cfg: bundle.cfg + "\nINVARIANT LibraryCount\nPOSTCONDITION LibraryStates\n", id: id,
                dependencies: dependencies + [.init(importingModule: name, importedModule: bundle.root.name, structuralPath: [])])
        }

        let selectedResult = try check(selected, expected: 4, id: "configured-library-original")
        try #require(selectedResult.outcome == .completed, "\(selectedResult.output)")
        print("Semantic probe · linked-original · TLC=\(selectedResult.outcome)")
        let rejected = try check(rebound, expected: 4, id: "configured-library-rebound-negative")
        try #require(rejected.outcome == .safetyViolation, "\(rejected.output)")
        try #require(rejected.output.contains("Invariant LibraryCount is violated"), "\(rejected.output)")
        try #require(rejected.output.contains("count = 104"), "\(rejected.output)")
        print("Semantic probe · linked-wrong-body · TLC=\(rejected.outcome)")
        let reboundResult = try check(rebound, expected: 104, id: "configured-library-rebound")
        try #require(reboundResult.outcome == .completed, "\(reboundResult.output)")
        print("Semantic probe · linked-rebound · TLC=\(reboundResult.outcome)")
    }

    private enum TestProbeError: Error {
        case missingCompilerDependencies
    }

    private static func nestedLibraryModel() throws -> CompiledModel {
        let source = testSourceFile("LibraryDeclarationFixtures.swift")
        return try CompiledModel(contentsOf: source, declarationNamed: "NestedLibraryModel",
            linked: [NestedOuterLibrary.self, NestedInnerLibrary.self])
    }

    @Test("the nested library instance precedes its direct and transitive consumers")
    func nestedLibraryInstancePrecedesConsumers() throws {
        var machine = try NestedLibraryModel.Machine.makeMachine()
        #expect(!machine.state.flag)
        try machine.send(.advance)
        #expect(machine.state.flag)

        let bundle = try Self.nestedLibraryModel().render().tlaBundle
        try bundle.validateDeclaredClosure()
        let library = try #require(bundle.imports.first { $0.name == "NestedOuterLibrary" })
        #expect(bundle.imports.map(\.name) == ["NestedInnerLibrary", "NestedOuterLibrary"])
        #expect(bundle.tla.contains("\nNestedOuterLibrary == INSTANCE NestedOuterLibrary\n"))
        #expect(bundle.tla.contains("NestedOuterLibrary!outer(flag)"))
        let lines = Array(library.tla.split(separator: "\n"))
        let instance = try #require(lines.firstIndex { $0 == "NestedInnerLibrary == INSTANCE NestedInnerLibrary" })
        let direct = try #require(lines.firstIndex { $0.hasPrefix("invert(") })
        let transitive = try #require(lines.firstIndex { $0.hasPrefix("outer(") })
        #expect(lines[direct].contains("NestedInnerLibrary!inner("))
        #expect(lines[transitive].split(separator: " == ", maxSplits: 1).last?.contains("invert(") == true)
        #expect(instance < direct)
        #expect(direct < transitive)
    }

    @Test("TLC reaches exactly the two Boolean states through the nested library",
          .enabled(if: pinnedTLCIsInstalled))
    func nestedLibraryInstanceRunsInTLC() throws {
        let rendered = try Self.nestedLibraryModel().render()
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "nested-library-instance")
        #expect(distinct == 2, "\(stdout)")
    }

    private static let first = FirstLibraryNamespace.CounterLibrary.self
    private static let second = SecondLibraryNamespace.CounterLibrary.self

    private static func source(write: String = "state.count.set(CounterLibrary.advance(state.count))", setup: String = "") -> String {
        """
            @TLAModel enum LibraryCounter {
                struct State { var count: Int = 0 }
                enum Action: String, CaseIterable, Sendable { case advance }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { state in
                        \(setup)
                        Do(Action.advance) { \(write) }
                    }
                }
            }
            """
    }

    @Test("the imported library reaches just the definitions used by the typed call")
    func exportsOnlyReachedLibraryDefinitions() throws {
        let source = Self.source()
        let linked = TLAStandardLibrary.linked + [CounterLibrary.self]
        let model = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: linked)
        let bundle = try model.render().tlaBundle
        let library = try #require(bundle.imports.first { $0.name == "CounterLibrary" })
        #expect(library.tla.contains("plusOne("))
        #expect(library.tla.contains("advance("))
        #expect(!library.tla.contains("unused("))
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter")
            Issue.record("Expected an unlinked library call to fail")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source.contains("CounterLibrary.advance(state.count)"))
        }
    }

    private enum DeepLinkedLibrary: TLALinked {
        static var tlaSwiftName: String { "CounterLibrary" }
        static var tlaLinkage: TLALinkage {
            let expression = String(repeating: "(", count: 24) + "0" + String(repeating: ")", count: 24)
            return .librarySource("""
                enum CounterLibrary {
                    private static func padding() -> Int { \(expression) }
                    static func advance(_ value: Int) -> Int { value + 1 }
                }
                """)
        }
    }

    private enum RecoveredLinkedLibrary: TLALinked {
        static var tlaSwiftName: String { "CounterLibrary" }
        static var tlaLinkage: TLALinkage {
            .librarySource("enum CounterLibrary { static func advance(_ value: Int) -> Int { value + 1 } } let truncated =")
        }
    }

    private enum ReadingLibrary: TLALinked {
        static var tlaSwiftName: String { "ReadingLibrary" }
        static var tlaLinkage: TLALinkage {
            .librarySource("""
                enum ReadingLibrary {
                    enum Reading: Hashable, Sendable { case level(Int); case none }
                    static func advance(_ value: Int) -> Int {
                        switch Reading.level(value) {
                        case .level(let amount): amount
                        case .none: 0
                        }
                    }
                }
                """)
        }
    }

    /// The model's type table holds the model's own declarations. It has no entry for the library's `Reading`.
    @Test("A library's own enum with payloads is refused, also where the model declares a different enum of that name", arguments: [
        ("", "a switch reads a value of an enum with payloads"),
        ("enum Reading: Hashable, Sendable { case none; case level(Int) }", "the switch names the cases of a different declaration")
    ])
    func rejectsLibraryEnumWithPayloads(declaration: String, reason: String) throws {
        let source = """
            @TLAModel struct ReadingClient {
                \(declaration)
                var count: Int = 0
                @Action("advance") mutating func advance() { count = ReadingLibrary.advance(count) }
            }
            """
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "ReadingClient",
                linked: TLAStandardLibrary.linked + [ReadingLibrary.self])
            Issue.record("Compiled a library enum that the model does not declare")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.actual.contains(reason), "\(diagnostic)")
        }
    }

    @Test("A reached linked namespace retains the declaration after a deep unused helper")
    func readsCompleteLinkedLibrarySource() throws {
        let model = try CompiledModel(fixtureSource: Self.source(), declarationNamed: "LibraryCounter",
            linked: TLAStandardLibrary.linked + [DeepLinkedLibrary.self])
        let library = try #require(try model.render().tlaBundle.imports.first { $0.name == "CounterLibrary" })
        #expect(library.tla.contains("advance("))
        #expect(!library.tla.contains("padding("))
    }

    @Test("A reached linked source must parse completely, including text after its namespace")
    func rejectsRecoveredLinkedLibrarySource() throws {
        let linked = TLAStandardLibrary.linked + [RecoveredLinkedLibrary.self]
        _ = try CompiledModel(fixtureSource: Self.source(write: "state.count.set(1)"), declarationNamed: "LibraryCounter", linked: linked)
        do {
            _ = try CompiledModel(fixtureSource: Self.source(), declarationNamed: "LibraryCounter", linked: linked)
            Issue.record("A linked library parsed from a partial file")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("CounterLibrary"))
            #expect(diagnostic.message.contains("malformed Swift source"))
            #expect(diagnostic.source == "CounterLibrary.advance(state.count)")
        }
    }

    @Test("distinct linked libraries with the same name are ambiguous independent of link order")
    func rejectsAmbiguousLibraryCalls() throws {
        let orders: [[any TLALinked.Type]] = [[Self.first, Self.second], [Self.second, Self.first]]
        for linked in orders {
            do {
                _ = try CompiledModel(fixtureSource: Self.source(), declarationNamed: "LibraryCounter", linked: linked)
                Issue.record("The compiler chose a library by link order")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message == "Ambiguous linked Swift library 'CounterLibrary'.")
                #expect(diagnostic.source == "CounterLibrary.advance(state.count)")
                #expect(diagnostic.actual.contains("FirstLibraryNamespace.CounterLibrary"))
                #expect(diagnostic.actual.contains("SecondLibraryNamespace.CounterLibrary"))
            }
        }
    }

    private enum FirstFormalNamespace {
        enum Policy: TLALinked {
            static var tlaSwiftName: String { "Policy" }
            static var tlaLinkage: TLALinkage { .formalModule(module) }
            static let module = LibraryDeclarationTests.policy(limit: 1)
        }
    }

    private enum SecondFormalNamespace {
        enum Policy: TLALinked {
            static var tlaSwiftName: String { "Policy" }
            static var tlaLinkage: TLALinkage { .formalModule(module) }
            static let module = LibraryDeclarationTests.policy(limit: 7)
        }
    }

    private static func policy(limit: Int) -> TLASpec {
        TLASpec(name: "Policy", variables: [], actions: [], invariants: [], formalOperatorDefinitions: [
            .init(name: "Limit", parameters: [], body: .int(limit))
        ])
    }

    @Test("a reached formal import cannot silently choose between two declarations with the same name")
    func rejectsAmbiguousFormalModuleImports() throws {
        let first = FirstFormalNamespace.Policy.self
        let second = SecondFormalNamespace.Policy.self
        let source = Self.source(write: "state.count.set(1)", setup: "Import(Policy.module)")
        func model(_ linked: [any TLALinked.Type], source: String) throws -> CompiledModel {
            try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: linked)
        }

        let singlyLinked = try model([first], source: source)
        let repeatedLink = try model([first, first], source: source)
        let distinctlyLinked = try model([second], source: source)
        #expect(singlyLinked.parsedSpecification.imports.first?.formalOperatorDefinitions.first?.body == .int(1))
        #expect(repeatedLink.parsedSpecification.imports.first?.formalOperatorDefinitions.first?.body == .int(1))
        #expect(distinctlyLinked.parsedSpecification.imports.first?.formalOperatorDefinitions.first?.body == .int(7))

        let unused = try model([first, second], source: Self.source(write: "state.count.set(1)"))
        #expect(unused.parsedSpecification.imports.isEmpty)

        let orders: [[any TLALinked.Type]] = [[first, second], [second, first]]
        for linked in orders {
            do {
                let selected = try model(linked, source: source).parsedSpecification.imports
                Issue.record("Ambiguous formal import selected \(String(describing: selected.first?.formalOperatorDefinitions.first?.body))")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message == "Ambiguous linked formal module 'Policy'.")
                #expect(diagnostic.source == "Policy.module")
                #expect(diagnostic.actual.contains("FirstFormalNamespace.Policy"))
                #expect(diagnostic.actual.contains("SecondFormalNamespace.Policy"))
            }
        }
    }

    @Test("one linked declaration resolves its own body, including a repeated link")
    func distinctBodiesAndRepeatedMetatype() throws {
        let libraries: [(any TLALinked.Type, Int, Int)] = [(Self.first, 101, 202), (Self.second, 202, 101)]
        for (type, expectedIncrement, otherIncrement) in libraries {
            func bundle(_ linked: [any TLALinked.Type]) throws -> TLAModuleBundle {
                try CompiledModel(fixtureSource: Self.source(), declarationNamed: "LibraryCounter", linked: linked).render().tlaBundle
            }
            let once = try bundle([type])
            let twice = try bundle([type, type])
            #expect(once == twice)
            let library = try #require(once.imports.first { $0.name == "CounterLibrary" })
            #expect(library.tla.contains("advance("))
            #expect(library.tla.contains("\(expectedIncrement)"))
            #expect(!library.tla.contains("\(otherIncrement)"))
        }
    }

    @Test("unused or locally shadowed links do not affect compiled output")
    func unusedOrShadowedLibraryLinks() throws {
        let cases = [
            Self.source(write: "state.count.set(state.count + 1)"),
            Self.source(write: "Guard(CounterLibrary.contains(state.count)); state.count.set(1)",
                setup: "let CounterLibrary = SetExpr<Int>.literal(0)")
        ]
        for source in cases {
            let plain = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: [])
            let linked = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: [Self.first, Self.second])
            #expect(try plain.render().tlaBundle == linked.render().tlaBundle)
            #expect(try plain.nativeMembers().map(\.description) == linked.nativeMembers().map(\.description))
        }
    }
}

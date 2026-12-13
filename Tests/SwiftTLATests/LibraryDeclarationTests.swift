import SharedTypeFixtures
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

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

    @Test("The source compiler and installed macro bind a configuration to the same linked declaration")
    func configurationOwnsLinkedCompilation() throws {
        typealias Model = ConfiguredLibraryModel
        let source = packageRoot().appendingPathComponent("Tests/SwiftTLATests/LibraryDeclarationFixtures.swift")
        let original = try CompiledModel(contentsOf: source, declarationNamed: "ConfiguredLibraryModel",
            linked: TLAStandardLibrary.linked + [CounterLibrary.self])
        let changedLink = try CompiledModel(contentsOf: source, declarationNamed: "ConfiguredLibraryModel",
            linked: TLAStandardLibrary.linked + [FirstLibraryNamespace.CounterLibrary.self])
        let configuration = try Model.Configuration(amount: 3)
        #expect(Model.Configuration.modelCompilationIdentity == original.program.identity.value)
        #expect(changedLink.program.identity != original.program.identity)

        var machine = try Model.Machine.makeMachine(configuration: configuration)
        #expect(machine.state.count == 0)
        try machine.send(.advance)
        #expect(machine.state.count == 4)
        let selected = try original.render(configuration: configuration).tlaBundle
        #expect(selected == (try original.render(configuration: configuration.formalParameters()).tlaBundle))
        #expect(selected.tla.contains("CounterLibrary!advance(amount)"))

        do {
            _ = try changedLink.render(configuration: configuration)
            Issue.record("The configuration accepted a different library behind the same Swift model name")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "configuration")
        }
        let explicitlyRebound = try changedLink.render(configuration: configuration.formalParameters()).tlaBundle
        #expect(explicitlyRebound.imports != selected.imports)
        #expect(explicitlyRebound.imports.contains { $0.name == "CounterLibrary" && $0.tla.contains("101") })
    }

    private static func nestedLibraryModel() throws -> CompiledModel {
        let source = packageRoot().appendingPathComponent("Tests/SwiftTLATests/LibraryDeclarationFixtures.swift")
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
        let model = try CompiledModel(source: source, declarationNamed: "LibraryCounter", linked: linked)
        let bundle = try model.render().tlaBundle
        let library = try #require(bundle.imports.first { $0.name == "CounterLibrary" })
        #expect(library.tla.contains("plusOne("))
        #expect(library.tla.contains("advance("))
        #expect(!library.tla.contains("unused("))
        do {
            _ = try CompiledModel(source: source, declarationNamed: "LibraryCounter")
            Issue.record("Expected an unlinked library call to fail")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source.contains("CounterLibrary.advance(state.count)"))
        }
    }

    @Test("distinct linked libraries with the same name are ambiguous independent of link order")
    func rejectsAmbiguousLibraryCalls() throws {
        let orders: [[any TLALinked.Type]] = [[Self.first, Self.second], [Self.second, Self.first]]
        for linked in orders {
            do {
                _ = try CompiledModel(source: Self.source(), declarationNamed: "LibraryCounter", linked: linked)
                Issue.record("The compiler chose a library by link order")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message == "Ambiguous linked Swift library 'CounterLibrary'.")
                #expect(diagnostic.source == "CounterLibrary.advance(state.count)")
                #expect(diagnostic.actual.contains("FirstLibraryNamespace.CounterLibrary"))
                #expect(diagnostic.actual.contains("SecondLibraryNamespace.CounterLibrary"))
            }
        }
    }

    @Test("one linked declaration resolves its own body, including a repeated link")
    func distinctBodiesAndRepeatedMetatype() throws {
        let libraries: [(any TLALinked.Type, Int, Int)] = [(Self.first, 101, 202), (Self.second, 202, 101)]
        for (type, expectedIncrement, otherIncrement) in libraries {
            func bundle(_ linked: [any TLALinked.Type]) throws -> TLAModuleBundle {
                try CompiledModel(source: Self.source(), declarationNamed: "LibraryCounter", linked: linked).render().tlaBundle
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
            let plain = try CompiledModel(source: source, declarationNamed: "LibraryCounter", linked: [])
            let linked = try CompiledModel(source: source, declarationNamed: "LibraryCounter", linked: [Self.first, Self.second])
            #expect(try plain.render().tlaBundle == linked.render().tlaBundle)
            #expect(try plain.nativeMembers().map(\.description) == linked.nativeMembers().map(\.description))
        }
    }
}

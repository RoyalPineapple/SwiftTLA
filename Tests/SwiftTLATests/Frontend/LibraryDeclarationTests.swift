import Foundation
import SwiftTLACompilerSupport
import SwiftTLAModelExpansion
import enum SwiftTLAGateCore.Gate
import SharedTypeFixtures
import SwiftTLAMacros
import SwiftTLATesting
@testable import LinkedLibraryFixtures
import Testing
@testable import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct LibraryDeclarationTests {
    @Test("The imported claim fails on the pulse before the private handler drains it")
    func pendingPulseWitness() async throws {
        let report = try await #check(LibraryPulseCounter.self, failing: \.caughtUp)
        #expect(report.outcome == .violated("caughtUp"))
        let steps = try #require(report.trace?.steps)
        try #require(steps.count == 2)
        let events = try #require(steps[1].turn?.events)
        #expect(events.moves.map(\.path) == ["source"])
        #expect(events.moves.map(\.action) == ["fire"])
        #expect(events.pending.map(\.effect) == ["pulse"])
        #expect(events.delivered.isEmpty)
        #expect(steps[1].state["counter.count"] == "0")
    }

    @Test("An imported helper sees the pending pulse and the private handler's committed effect")
    func importedHelperInMemberOnlyHolder() throws {
        var machine = try _CheckedSubject<LibraryPulseCounter>(configuredWith: .init())
        #expect(try machine._systemModel().caughtUp)
        try machine.step(._inside_source(.fire))
        let pending = try machine._systemModel()
        #expect(!pending.caughtUp)
        #expect(pending.counter.count == 0)
        try machine.step(.deliver_source_outputs)
        let delivered = try machine._systemModel()
        #expect(delivered.caughtUp)
        #expect(delivered.counter.count == 1)
    }

    @Test("An owned counter runs the imported library action")
    func importedLibraryInOwnedMember() throws {
        let starts = try _CheckedSubject<LibraryHoldingModel>.initialMachines()
        try #require(starts.count == 1)
        var machine = starts[0]
        #expect(try machine._systemModel().counter.count == 0)
        _ = try machine.send(.advance)
        #expect(try machine._systemModel().counter.count == 1)
    }

    @Test("a linked authored function runs in the native step")
    func linkedFunctionPreservesCheckedArithmetic() throws {
        var machine = try LibraryCounterModel(configuredWith: .init())
        try machine.send(.advance)
        #expect(machine.count == 1)
    }

    /// Check the imported Swift bodies, including an alternate
    /// linked type with the same Swift name for the wrong-body control.
    private struct LinkedModel {
        let compiled: CompiledModel
        let result: Gate.Result
        let name: String

        init(_ name: String, counter: any TLALinked.Type = CounterLibrary.self) throws {
            let file = testSourceFile("../LinkedLibraryFixtures/LibraryDeclarationFixtures.swift")
            let linked: [any TLALinked.Type] = [counter, NestedOuterLibrary.self, NestedInnerLibrary.self]
            self.name = name
            compiled = try CompiledModel(contentsOf: file, declarationNamed: name, linked: TLAStandardLibrary.linked + linked)
            result = try Self.check(source: String(contentsOf: file, encoding: .utf8), linked: linked)
        }

        static func check(source: String, linked: [any TLALinked.Type]) throws -> Gate.Result {
            var files: [(file: String, source: String)] = []
            var seen: Set<ObjectIdentifier> = []
            for library in linked where seen.insert(ObjectIdentifier(library)).inserted {
                guard case .librarySource(let body) = library.tlaLinkage else {
                    throw TestProbeError.missingLibrarySource
                }
                files.append(("Library\(files.count).swift", "@TLALibrary " + body))
            }
            return Gate.check(sources: [("Model.swift", source)], libraries: ["SharedTypeFixtures": files])
        }

        func bundle(_ configuration: ConfiguredLibraryModel.Configuration) throws -> TLAModuleBundle {
            let scenario = CheckRequest<ConfiguredLibraryModel>("configuration", configuration: configuration,
                checking: [], deadlock: nil)
            return try CheckedGraphSpecification(result: result, identity: compiled.validatedIdentity(for: scenario),
                scenario: scenario).tlaBundle
        }

        func bundle(parameters: TLAStateProjection? = nil) throws -> TLAModuleBundle {
            try CheckedGraphSpecification(result: result, declaration: name, selection: [], deadlock: false,
                validation: (name, try generatedIdentity(of: compiled)), settings: parameters).tlaBundle
        }
    }

    private static func configuredLibraryModels() throws -> (original: LinkedModel, changedLink: LinkedModel) {
        try (LinkedModel("ConfiguredLibraryModel"), LinkedModel("ConfiguredLibraryModel", counter: FirstLibraryNamespace.CounterLibrary.self))
    }

    @Test("The source compiler and installed macro bind a configuration to the same linked declaration")
    func configurationOwnsLinkedCompilation() throws {
        typealias Model = ConfiguredLibraryModel
        let (original, changedLink) = try Self.configuredLibraryModels()
        let configuration = Model.Configuration(amount: 3)
        #expect(try Model.Configuration.modelCompilationIdentity == generatedIdentity(of: original.compiled).value)
        #expect(try generatedIdentity(of: changedLink.compiled) != generatedIdentity(of: original.compiled))

        var machine = try Model(configuredWith: configuration)
        #expect(machine.count == 0)
        try machine.send(.advance)
        #expect(machine.count == 4)
        let selected = try original.bundle(configuration)
        #expect(selected == (try original.bundle(parameters: configuration.formalParameters())))
        try selected.validateDeclaredClosure()
        #expect(selected.imports.isEmpty)
        #expect(selected.tla.contains("CounterLibrary_advance(value) == CounterLibrary_plusOne(value)"))
        #expect(selected.tla.contains("CounterLibrary_plusOne(value) == value + 1"))

        do {
            _ = try changedLink.bundle(configuration)
            Issue.record("The configuration accepted a different library behind the same Swift model name")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "configuration")
        }
        let explicitlyRebound = try changedLink.bundle(parameters: configuration.formalParameters())
        try explicitlyRebound.validateDeclaredClosure()
        #expect(explicitlyRebound.tla != selected.tla)
        #expect(explicitlyRebound.tla.contains("CounterLibrary_advance(value) == value + 101"))
    }

    @Test("TLC follows the configured checked call and distinguishes a different linked body",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredCheckedCallUsesLinkedBody() throws {
        let (original, changedLink) = try Self.configuredLibraryModels()
        let configuration = ConfiguredLibraryModel.Configuration(amount: 3)
        let selected = try original.bundle(configuration)
        let rebound = try changedLink.bundle(parameters: configuration.formalParameters())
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
        case missingCompilerDependencies, missingLibrarySource
    }

    @Test("The nested library definitions precede their direct and transitive consumers")
    func nestedLibraryInstancePrecedesConsumers() throws {
        var machine = try NestedLibraryModel(configuredWith: .init())
        #expect(!machine.flag)
        #expect(try machine.matchedReachabilityProperties(checking: [.canAdvance]) == [.canAdvance])
        try machine.send(.advance)
        #expect(machine.flag)
        #expect(try machine.matchedReachabilityProperties(checking: [.canAdvance]).isEmpty)

        let bundle = try LinkedModel("NestedLibraryModel").bundle()
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.isEmpty)
        let lines = Array(bundle.tla.split(separator: "\n"))
        let inner = try #require(lines.firstIndex { $0 == "NestedInnerLibrary_inner(value) == ~value" })
        let direct = try #require(lines.firstIndex { $0 == "NestedOuterLibrary_invert(value) == NestedInnerLibrary_inner(value)" })
        let transitive = try #require(lines.firstIndex { $0 == "NestedOuterLibrary_outer(value) == NestedOuterLibrary_invert(value)" })
        let action = try #require(lines.firstIndex { $0.contains("flag' = NestedOuterLibrary_outer(flag)") })
        #expect(inner < direct && direct < transitive && transitive < action)
    }

    @Test("TLC reaches exactly the two Boolean states through the nested library",
          .enabled(if: pinnedTLCIsInstalled))
    func nestedLibraryInstanceRunsInTLC() throws {
        let rendered = try LinkedModel("NestedLibraryModel").bundle()
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "nested-library-instance")
        #expect(distinct == 2, "\(stdout)")
    }

    private static let first = FirstLibraryNamespace.CounterLibrary.self
    private static let second = SecondLibraryNamespace.CounterLibrary.self

    private static func source(write: String = "count = CounterLibrary.advance(count)") -> String {
        """
            @TLAModel struct LibraryCounter {
                private(set) var count: Int = 0
                @Action mutating func advance() throws { \(write) }
            }
            """
    }

    private static func counterBundle(_ source: String, linked: [any TLALinked.Type]) throws -> TLAModuleBundle {
        let compiled = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: linked)
        let input = linked.isEmpty ? source : "import SharedTypeFixtures\n" + source
        let result = try LinkedModel.check(source: input, linked: linked)
        return try CheckedGraphSpecification(result: result, declaration: "LibraryCounter",
            validation: ("Counter", try generatedIdentity(of: compiled))).tlaBundle
    }

    @Test("the imported library reaches just the definitions used by the typed call")
    func exportsOnlyReachedLibraryDefinitions() throws {
        let source = Self.source()
        let bundle = try Self.counterBundle(source, linked: [CounterLibrary.self])
        #expect(bundle.tla.contains("CounterLibrary_plusOne("))
        #expect(bundle.tla.contains("CounterLibrary_advance("))
        #expect(!bundle.tla.contains("unused("))
        let unimported = try LinkedModel.check(source: source, linked: [CounterLibrary.self])
        #expect(!unimported.diagnostics.isEmpty)
        #expect(unimported.declarations.isEmpty)
        let missing = try LinkedModel.check(source: source, linked: [])
        #expect(!missing.diagnostics.isEmpty)
        // Without the library, `CounterLibrary` in the call on line 3 names nothing.
        #expect(targetRefusals(in: source) == [GateRefusal(.unknownName, line: 3)])
    }

    private static let row = "struct EdgeRow: Hashable, Sendable { let targets: [Int] }"

    private enum RowLookup: TLALinked {
        static var tlaSwiftName: String { "RowLookup" }
        static let body = """
            enum RowLookup {
                static func matches(_ row: EdgeRow, at index: Int) -> Bool {
                    index >= 0 && index < row.targets.count && row.targets[index] == 7
                }
            }
            """
        static var tlaLinkage: TLALinkage { .librarySource(body) }
    }

    private static func rowClient(nested: String = "") -> String {
        """
        @TLAModel struct RowClient {
            \(nested)
            private(set) var row: EdgeRow = EdgeRow(targets: [7])
            private(set) var found = false
            @Action mutating func inspect() { found = RowLookup.matches(row, at: 0) }
        }
        """
    }

    @Test func aLinkedLibrarySubscriptsAnArrayInASharedRecord() throws {
        let source = Self.rowClient()
        let files = ["@TLAShared " + Self.row, "@TLALibrary " + RowLookup.body]
        let target = try MacroExpansionHost.sourceDeclarations(in: files.map(MacroExpansionHost.parseEngineSource))
        let declaration = try CompiledModel.sourceDeclaration(in: source, named: "RowClient")
        let compiled = try CompiledModel(declaration: declaration, links: LinkedDeclarations(TLAStandardLibrary.linked, target: target))
        _ = try compiled.nativeMembers()
        let checked = Gate.check(sources: [("RowClient.swift", "import Rows\n" + source)], libraries: [
            "Rows": [("EdgeRow.swift", files[0]), ("RowLookup.swift", files[1])]
        ])
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let bundle = try CheckedGraphSpecification(result: checked, declaration: "RowClient",
            validation: ("RowClient", try generatedIdentity(of: compiled))).tlaBundle
        try bundle.validateDeclaredClosure()
        #expect(bundle.tla.contains("RowLookup_matches("))
        // A formal may be renamed to avoid shadowing the client's row variable.
        #expect(bundle.tla.contains(".targets[") && bundle.tla.contains("+ 1] = 7"), "\(bundle.tla)")
    }

    @Test func aCallerRecordCannotSupplyAMissingLibraryDependency() throws {
        let source = Self.rowClient(nested: Self.row)
        let linked = TLAStandardLibrary.linked + [RowLookup.self]
        // The same declaration inside the caller is sufficient for the field, but invisible to RowLookup.
        _ = try CompiledModel(fixtureSource: source.replacingOccurrences(of: "RowLookup.matches(row, at: 0)",
            with: "row.targets[0] == 7"), declarationNamed: "RowClient", linked: linked)
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "RowClient", linked: linked)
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
                private(set) var count: Int = 0
                @Action mutating func advance() { count = ReadingLibrary.advance(count) }
            }
            """
        do {
            _ = try CompiledModel(fixtureSource: source, declarationNamed: "ReadingClient",
                linked: TLAStandardLibrary.linked + [ReadingLibrary.self])
            Issue.record("Compiled a library enum that the model does not declare")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.actual.contains(reason), "\(diagnostic)")
        } catch let refusal as SourceParseDiagnostic {
            // The gate reads the library with the model and refuses its `Reading`, which only the library declares.
            #expect(refusal.message.contains("`Reading`"), "\(refusal)")
            if declaration.isEmpty { #expect(refusal.source == "ReadingLibrary.advance(count)", "\(refusal)") }
        }
    }

    @Test("A reached linked namespace retains the declaration after a deep unused helper")
    func readsCompleteLinkedLibrarySource() throws {
        let bundle = try Self.counterBundle(Self.source(), linked: [DeepLinkedLibrary.self])
        #expect(bundle.tla.contains("CounterLibrary_advance("))
        #expect(!bundle.tla.contains("padding("))
    }

    @Test("A reached linked source must parse completely, including text after its namespace")
    func rejectsRecoveredLinkedLibrarySource() throws {
        let linked = TLAStandardLibrary.linked + [RecoveredLinkedLibrary.self]
        _ = try CompiledModel(fixtureSource: Self.source(write: "count = 1"), declarationNamed: "LibraryCounter", linked: linked)
        do {
            _ = try CompiledModel(fixtureSource: Self.source(), declarationNamed: "LibraryCounter", linked: linked)
            Issue.record("A linked library parsed from a partial file")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("CounterLibrary"))
            #expect(diagnostic.message.contains("malformed Swift source"))
            #expect(diagnostic.source == "CounterLibrary.advance(count)")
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
                #expect(diagnostic.source == "CounterLibrary.advance(count)")
                #expect(diagnostic.actual.contains("FirstLibraryNamespace.CounterLibrary"))
                #expect(diagnostic.actual.contains("SecondLibraryNamespace.CounterLibrary"))
            }
        }
    }

    @Test("Changing a library reached only by a checked getter invalidates that model's identity")
    func checkedGetterUsesLinkedBody() throws {
        let source = """
            @TLAModel struct LibraryCounter {
                private(set) var count = 0
                @Action mutating func reset() { count = 0 }
                @Invariant var correct: Bool { CounterLibrary.advance(count) == 101 }
            }
            """
        let first = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: [Self.first])
        let second = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: [Self.second])
        #expect(try generatedIdentity(of: first) != generatedIdentity(of: second))
    }

    @Test("one linked declaration resolves its own body, including a repeated link")
    func distinctBodiesAndRepeatedMetatype() throws {
        let libraries: [(any TLALinked.Type, Int, Int)] = [(Self.first, 101, 202), (Self.second, 202, 101)]
        for (type, expectedIncrement, otherIncrement) in libraries {
            func bundle(_ linked: [any TLALinked.Type]) throws -> TLAModuleBundle {
                try Self.counterBundle(Self.source(), linked: linked)
            }
            let once = try bundle([type])
            let twice = try bundle([type, type])
            #expect(once == twice)
            let library = once.root
            #expect(library.tla.contains("advance("))
            #expect(library.tla.contains("\(expectedIncrement)"))
            #expect(!library.tla.contains("\(otherIncrement)"))
        }
    }

    @Test("unused or locally shadowed links do not affect compiled output")
    func unusedOrShadowedLibraryLinks() throws {
        let cases = [
            Self.source(write: "count = count + 1"),
            Self.source(write: "let CounterLibrary: Set<Int> = [0]; try #when(CounterLibrary.contains(count)); count = 1")
        ]
        for source in cases {
            let plain = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: [])
            let linked = try CompiledModel(fixtureSource: source, declarationNamed: "LibraryCounter", linked: [Self.first, Self.second])
            let without = try Self.counterBundle(source, linked: [])
            let withLinks = try Self.counterBundle(source, linked: [Self.first, Self.second])
            #expect(without == withLinks)
            #expect(try plain.nativeMembers().map(\.description) == linked.nativeMembers().map(\.description))
        }
    }
}

// Alternative linked definitions belong only to the wrong-body and ambiguity controls.
public enum FirstLibraryNamespace {
    @TLALibrary
    public enum CounterLibrary {
        public static func advance(_ value: Int) -> Int { value + 101 }
        public static func contains(_ value: Int) -> Bool { value == 1 }
    }
}

public enum SecondLibraryNamespace {
    @TLALibrary
    public enum CounterLibrary {
        public static func advance(_ value: Int) -> Int { value + 202 }
        public static func contains(_ value: Int) -> Bool { value == 2 }
    }
}

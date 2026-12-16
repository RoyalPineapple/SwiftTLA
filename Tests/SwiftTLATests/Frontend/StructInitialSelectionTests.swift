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

    @Test("Initial markers require one local computed invariant", arguments: [
        ("@Initial var allowed: Bool { value == 0 }", "same computed property as @Invariant"),
        (#"@Initial @Foreign.Invariant("Allowed") var allowed: Bool { value == 0 }"#, "Use @Invariant or @SwiftTLAMacros.Invariant."),
        (#"@Initial @Reachable("Allowed") var allowed: Bool { value == 0 }"#, "same computed property as @Invariant"),
        (#"@Initial @Invariant("Allowed") var allowed: Bool = true"#, "only a getter"),
        (#"@Initial @Invariant("Allowed") func allowed() -> Bool { value == 0 }"#, "same computed property as @Invariant"),
        (#"@Initial @Initial @Invariant("Allowed") var allowed: Bool { value == 0 }"#, "only once on an invariant"),
        (#"@Initial(true) @Invariant("Allowed") var allowed: Bool { value == 0 }"#, "takes no arguments"),
        (#"""
        @Initial @Invariant("Allowed") var allowed: Bool { value == 0 }
        @Initial @Invariant("Other") var other: Bool { value == 1 }
        """#, "one selected invariant")
    ])
    func invalidSelection(_ member: String, _ diagnostic: String) {
        let source = """
        @TLAModel struct InvalidInitial {
            var value = 0
            @Action("Advance") mutating func advance() { value += 1 }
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

import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Self-qualified helpers resolve to the model's static declarations")
struct StructQualifiedHelperTests {
    @Test("The start domain and transition use the same qualified helpers in Swift and TLA+")
    func qualifiedCalls() throws {
        let model = try compiledFixture(QualifiedHelperCounter.self, in: "StructQualifiedHelperFixtures.swift")
        let configuration = QualifiedHelperCounter.Configuration(limit: 3)
        let initialMachines = try QualifiedHelperCounter.Machine.initialMachines(configuration: configuration)
        #expect(Set(initialMachines.map { $0.state.value }) == [1, 3])
        for var machine in initialMachines {
            let before = machine.state.value
            try machine.send(.advance)
            #expect(machine.state.value == before + 1)
        }

        let scenario = QualifiedHelperCounter.Machine.ValidationScenario.run(
            "Qualified", configuration: configuration, checking: [])
        let source = try model.render(validation: scenario).tlaBundle.root.tla
        #expect(source.contains("startingValues(limit)"))
        #expect(source.contains("\nadvanceValue("))
        #expect(source.contains("increment("))
    }

    @Test("A Self-qualified cycle through a closure is rejected before specialization")
    func rejectsRecursiveCallback() {
        let source = """
        @TLAModel struct QualifiedCycle {
            var value = 0
            @TLAName("Advance") @Action mutating func advance() { value = Self.recur(value) }
            static func recur(_ value: Int) -> Int { Self.apply(value) { Self.recur($0 - 1) } }
            static func apply(_ value: Int, _ step: (Int) -> Int) -> Int { step(value) }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "QualifiedCycle")
            Issue.record("Accepted a Self-qualified recursive call inside a closure")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.contains("it calls 'recur' inside a closure"))
        } catch {
            Issue.record("Expected a source diagnostic, got \(error)")
        }
    }
}

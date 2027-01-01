import UpstreamParity
import Testing
import SwiftTLA
import SwiftTLAExport
@testable import SwiftTLACompiler

@Suite("Named helpers that capture struct model state")
struct StructNamedHelperTests {
    @Test("The formal operator has its authored parameter and reads the action's entry input")
    func capturesInput() throws {
        var machine = try NamedStateHelperCounter(configuredWith: .init())
        try machine.send(.run)
        #expect(machine == .init(input: 7, output: 5, toggled: true))

        let scenario = CheckRequest<NamedStateHelperCounter>("Named", checking: [])
        let source = try checkedScenario(scenario, in: "StructNamedHelperFixtures.swift").tlaBundle.root.tla
        #expect(source.contains("\nReadInput(delta) =="))
        #expect(source.contains("ReadInput(3)"))
    }

    @Test("A transitively captured field reads the current value on each action branch")
    func readsCurrentInput() throws {
        let initial = try ReadCurrent(configuredWith: .init())
        let successors = try initial.successors(for: .run)
        let expected: Set<ReadCurrent> = [.init(input: 2, output: 5), .init(input: 7, output: 10)]
        #expect(successors.count == 2)
        #expect(Set(successors) == expected)
        #expect(try successors.allSatisfy { try $0.violatedInvariants(atLevel: 1).isEmpty })

        let turn = try CheckedTurn(machine: ReadCurrent.self, in: "StructNamedHelperFixtures.swift")
        let tla = try turn.checked.exported().tla
        #expect(tla.contains("Run == \\E change \\in {TRUE, FALSE} : IF change THEN input' = 7 /\\ output' = 7 + 3 ELSE output' = relay(3) /\\ UNCHANGED input"))
    }

    @Test("A named step reads the same current helper input before completing its turn")
    func stepReadsCurrentInput() throws {
        let initial = try ReadCurrentStep(configuredWith: .init())
        #expect(initial._hasUnfinishedProcess)
        let successors = try initial.successors(for: .update)
        #expect(successors.count == 2)
        #expect(Set(successors.map { [$0.input, $0.output] }) == [[2, 5], [7, 10]])
        #expect(successors.allSatisfy { $0.position == .finished && !$0._hasUnfinishedProcess })
        #expect(try successors.allSatisfy { try $0.violatedInvariants(atLevel: 1).isEmpty })

        let turn = try CheckedTurn(machine: ReadCurrentStep.self, in: "StructNamedHelperFixtures.swift")
        #expect(try turn.action("update") == "Run")
        let tla = try turn.checked.exported().tla
        #expect(tla.contains("output' = 7 + 3"))
        #expect(tla.contains("output' = relay(3)"))
    }

    @Test("A helper reached through another helper reads the action's earlier write")
    func readsAnEarlierWriteThroughAHelperChain() throws {
        let source = """
        @TLAModel struct StaleCapture {
            private(set) var input = 2
            private(set) var output = 0
            @TLAName("Run") @Action mutating func run() throws {
                let change = try #oneOf([true, false])
                if change { input = 7 }
                assert(self.relay(3) == input + 3)
                output = self.relay(3)
            }
            private func relay(_ delta: Int) -> Int { readInput(delta) }
            private func readInput(_ delta: Int) -> Int { input + delta }
        }
        """
        _ = try CompiledModel(source: source, declarationNamed: "StaleCapture")
        let tla = try checkedModel(source: source, declaration: "StaleCapture").exported().tla
        // After the write, both the assertion and the output read the new input through the helpers.
        #expect(tla.contains("IF change THEN 7 + 3 = 7 + 3 /\\ input' = 7 /\\ output' = 7 + 3"), "\(tla)")
        #expect(tla.contains("ELSE relay(3) = input + 3 /\\ output' = relay(3)"), "\(tla)")
    }
}

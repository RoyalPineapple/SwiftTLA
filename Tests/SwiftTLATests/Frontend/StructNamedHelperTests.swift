import UpstreamParity
import Testing
import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Named helpers that capture struct model state")
struct StructNamedHelperTests {
    @Test("The formal operator has its authored parameter and reads the action's entry input")
    func capturesInput() throws {
        var machine = try NamedStateHelperCounter.Machine.makeMachine()
        try machine.send(.run)
        #expect(machine.state == .init(input: 7, output: 5, toggled: true))

        let scenario = CheckRequest<NamedStateHelperCounter.Machine>("Named", checking: [])
        let source = try checkedScenario(scenario, in: "StructNamedHelperFixtures.swift").tlaBundle.root.tla
        #expect(source.contains("\nReadInput(delta) =="))
        #expect(source.contains("ReadInput(3)"))
    }

    @Test("An earlier write to a transitively captured field rejects the named call")
    func rejectsCapturingAnEarlierWrite() {
        let source = """
        @TLAModel struct StaleCapture {
            var input = 2
            var output = 0
            @TLAName("Run") @Action mutating func run() throws {
                if try #oneOf([true, false]) { input = 7 }
                output = self.relay(3)
            }
            private func relay(_ delta: Int) -> Int { readInput(delta) }
            private func readInput(_ delta: Int) -> Int { input + delta }
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            do {
                _ = try CompiledModel(source: source, declarationNamed: "StaleCapture")
            } catch let diagnostic as SourceParseDiagnostic {
                #expect(diagnostic.message.contains("Helper 'relay' reads 'input' after this action may have written it."))
                throw diagnostic
            }
        }
    }
}

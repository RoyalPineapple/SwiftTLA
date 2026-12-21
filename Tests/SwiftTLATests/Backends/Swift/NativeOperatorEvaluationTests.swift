import Testing
@testable import SwiftTLA

@Suite struct NativeOperatorEvaluationTests {
    @Test("a function read outside its domain has a matching failure rule in the TLA export")
    func missingFunctionKeyFails() throws {
        let turn = try CheckedTurn(machine: MissingFunctionKey.Machine.self, in: "FunctionLookupFixtures.swift")
        #expect(try turn.definition(turn.safety("read")).contains("key \\in DOMAIN table"))
        #expect(try turn.definition(turn.failure("read")).contains(#"<<"missingKey", <<key>>>>"#))
    }

    #if os(macOS) || os(Linux)
    @Test("a function read outside its domain stops the process when the machine takes the step")
    func missingFunctionKeyStops() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            var machine = try? MissingFunctionKey.Machine.makeMachine()
            _ = try? machine?.send(.read)
        }
    }
    #endif
}

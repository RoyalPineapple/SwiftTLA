import ModelRunSupport
import Testing
@testable import SwiftTLA

@Suite struct NativeOperatorEvaluationTests {
    @Test("a function read outside its domain has a matching failure rule in the TLA export")
    func missingFunctionKeyFails() throws {
        let turn = try CheckedTurn(model: MissingFunctionKey.self, in: "FunctionLookupFixtures.swift")
        #expect(try turn.definition(turn.safety("read")).contains("key \\in DOMAIN table"))
        #expect(try turn.definition(turn.failure("read")).contains(#"<<"missingKey", <<key>>>>"#))
    }

    #if os(macOS) || os(Linux)
    @Test("a function read outside its domain stops the process when the machine takes the step")
    func missingFunctionKeyStops() async {
        expectTrap(.unwrap, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = ModelRun(MissingFunctionKey())
            guard machine.state.table[machine.state.key] == nil else { return }
            try atTrap { try machine.send(.read) }
        })
    }
    #endif
}

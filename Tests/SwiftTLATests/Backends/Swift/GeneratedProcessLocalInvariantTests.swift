import Testing
@testable import SwiftTLACompiler

struct GeneratedProcessLocalInvariantTests {
    @Test("compilation preserves process-local invariants")
    func compilationPreservesProcessLocalInvariant() throws {
        let program = try compiledFixture(GeneratedProcessLocalInvariant.self, in: "GeneratedStateMachineFixtures.swift").program
        #expect(program.behavior.invariants.map(\.name) == ["LocalCount", "ControlLocation"])
    }
}

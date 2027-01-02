import Testing

struct GeneratedProcessLocalInvariantTests {
    @Test("the checked model keeps process-local invariants")
    func checkedModelKeepsProcessLocalInvariants() throws {
        let checked = try CheckedTurn(model: GeneratedProcessLocalInvariant.self, in: "GeneratedStateMachineFixtures.swift").checked
        #expect(checked.claims.filter { $0.role == .invariant }.map { $0.name.tla ?? $0.name.swift } == ["LocalCount", "ControlLocation"])
    }
}

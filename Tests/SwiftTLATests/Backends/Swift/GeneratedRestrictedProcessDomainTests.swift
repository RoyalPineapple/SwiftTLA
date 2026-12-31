import Testing
@testable import SwiftTLA

struct GeneratedRestrictedProcessDomainTests {
    @Test("a process declaration keeps its explicit member subset")
    func processUsesOnlyDeclaredMembers() throws {
        let checked = try CheckedTurn(model: GeneratedRestrictedProcessDomain.self, in: "GeneratedStateMachineFixtures.swift").checked
        let family = try #require(checked.processes.first?.family)
        #expect(family.name.swift == "process")
        #expect(family.type == .int)
        guard case .members(let domain) = family.domain else {
            Issue.record("Expected the process family to range over its declared members")
            return
        }
        #expect(domain.type == .set(.int))
        // The generated machine runs exactly one copy: the single member 1.
        let machine = try GeneratedRestrictedProcessDomain(configuredWith: .init())
        let successors = try machine.successors()
        #expect(successors.count == 1)
        #expect(successors.map(\.machine.count) == [1])
    }
}

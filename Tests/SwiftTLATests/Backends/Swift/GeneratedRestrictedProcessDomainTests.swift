import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct GeneratedRestrictedProcessDomainTests {
    @Test("a process declaration keeps its explicit member subset")
    func compiledProcessUsesOnlyDeclaredMembers() throws {
        let program = try compiledFixture(GeneratedRestrictedProcessDomain.self, in: "GeneratedStateMachineFixtures.swift").program
        let binding = try #require(program.behavior.actions.first?.bindings.first)
        let type = try #require(program.bindingTypes[binding.binder])
        #expect(type == .int)
        #expect(binding.sourceName == "process")
        #expect(binding.domain.resultType == .set(type))
        #expect(binding.domain.children.map(\.resultType) == [type])
        #expect(binding.literalMembers == [.integer(1)])
    }
}

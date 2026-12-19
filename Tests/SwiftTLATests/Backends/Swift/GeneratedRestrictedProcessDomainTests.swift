import SwiftTLACompilerSupport
@testable import SwiftTLAModelExpansion
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct GeneratedRestrictedProcessDomainTests {
    @Test("a process declaration keeps its explicit member subset")
    func compiledProcessUsesOnlyDeclaredMembers() throws {
        let compilation = try syntaxSpecification(GeneratedRestrictedProcessDomain.self, in: "GeneratedStateMachineFixtures.swift")
        let binding = try #require(compilation.semantics.behavior.actions.first?.bindings.first)
        #expect(binding.sourceName == "process")
        #expect(binding.literalMembers == [.integer(1)])
        // The identifiers are plain integers, so no enum metadata is needed to resolve them.
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let resolved = try #require(program.behavior.actions.first?.bindings.first)
        let type = try #require(program.bindingTypes[resolved.binder])
        #expect(resolved.domain.resultType == .set(type))
        #expect(resolved.domain.children.map(\.resultType) == [type])
        #expect(resolved.literalMembers == [.integer(1)])
    }
}

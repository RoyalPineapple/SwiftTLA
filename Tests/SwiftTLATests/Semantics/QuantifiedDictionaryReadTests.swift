import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct QuantifiedDictionaryReadTests {
    @Test func aClosureParameterCanShareAnAuthoredFieldName() throws {
        let machine = try #require(try QualifiedFieldRead.initialMachines().first)
        #expect(try machine.violatedInvariants(checking: [.separateBindings], atLevel: 1).isEmpty)
    }

    @Test func repeatedReadsRespectTheKey() throws {
        let machine = try QuantifiedDictionaryReadModel(configuredWith: .init())
        #expect(try machine.violatedInvariants(checking: [.guarded, .cells], atLevel: 0).isEmpty)
    }
}

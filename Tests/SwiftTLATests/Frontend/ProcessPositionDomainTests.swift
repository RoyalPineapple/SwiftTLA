import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

struct ProcessPositionDomainTests {
    @Test("The position domain is the generated function's complete key set, including finished members")
    func checksGeneratedPositionDomain() throws {
        var machine = try ProcessPositionDomainFixture.Machine.makeMachine()
        let expected = Set([ProcessPositionDomainFixture.Machine.Property.SmallerDomain, .OtherKey])
        #expect(try Set(machine.violatedInvariants(atLevel: 1)) == expected)
        for id in 0..<2 {
            try machine.send(.mark(process: id))
            #expect(try Set(machine.violatedInvariants(atLevel: id + 2)) == expected)
        }
        #expect(machine.state.observed == [0, 1])

        let source = try String(contentsOf: testSourceFile("ProcessPositionDomainFixtures.swift"), encoding: .utf8)
        let model = try CompiledModel(source: source, declarationNamed: "ProcessPositionDomainFixture")
        let module = try model.render().tlaBundle.tla
        for name in ["ExactDomain", "SmallerDomain", "OtherKey"] {
            let start = try #require(module.range(of: "\n\(name) =="))
            let definition = String(module[start.upperBound...]).components(separatedBy: "\n\n")[0]
            #expect(definition.firstMatch(of: #/DOMAIN\s+\(?pc\b/#) != nil)
        }
    }
}

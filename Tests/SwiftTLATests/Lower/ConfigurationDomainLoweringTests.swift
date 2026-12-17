import SwiftTLA
import SwiftTLACompiler
import Testing

struct ConfigurationDomainLoweringTests {
    @Test func inferredNestedSetDomainAgreesWithTheAuthoredDomain() throws {
        func render(attribute: String) throws -> String {
            let model = try CompiledModel(fixtureSource: """
                @TLAModel
                struct Membership {
                    \(attribute) let groups: Set<Set<Int>>
                    var count = 0
                    @Action("stay") mutating func stay() throws { try require(true) }
                }
                """, declarationNamed: "Membership")
            return try model.render(configuration: projection([("groups", .set([.set([.int(1), .int(2)])]))])).tlaBundle.tla
        }
        let inferred = try render(attribute: "")
        let explicit = try render(attribute: "@TLADomain(Subsets(of: Subsets(of: Int.all).assuming(Set<Set<Int>>.self)))")
        #expect(inferred == explicit)
    }
}

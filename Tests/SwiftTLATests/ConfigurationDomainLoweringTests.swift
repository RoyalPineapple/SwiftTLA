import SwiftTLANativeCompiler
import Testing

struct ConfigurationDomainLoweringTests {
    @Test func inferredNestedSetDomainAgreesWithTheAuthoredDomain() throws {
        func render(attribute: String) throws -> String {
            let model = try CompiledModel(source: """
                enum Membership {
                    struct State { var count = 0 }
                    struct Configuration { \(attribute) let groups: Set<Set<Int>> }
                    enum Action: String, CaseIterable { case stay }
                    static var spec: TLASpec {
                        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
                            Do(Action.stay) { state.count.set(state.count) }
                            let pairs = Validation(label: "Pairs") { Bind(config.groups, to: Set<Set<Int>>([Set<Int>([1, 2])])) }
                            pairs
                        }
                    }
                }
                """, declarationNamed: "Membership")
            return try model.render(validation: "pairs").tlaBundle.tla
        }
        let inferred = try render(attribute: "")
        let explicit = try render(attribute: "@TLADomain(Subsets(of: Subsets(of: Int.all).assuming(Set<Set<Int>>.self)))")
        #expect(inferred == explicit)
    }
}

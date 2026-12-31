import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TemporalEnablednessTests {
    @Test("Temporal guards skip unused enabledness reads")
    func respectsGuardEvaluation() throws {
        let machine = try GuardedEnabledness(configuredWith: .init())
        let properties = try machine.temporalProperties()
        for property: GuardedEnabledness.Property in [.stutter, .guarded, .alternative, .transitive] {
            guard case .always(let predicate) = try #require(properties[property]) else {
                Issue.record("Expected an always predicate")
                continue
            }
            #expect(try predicate(machine.snapshot, machine.snapshot))
        }
    }
}

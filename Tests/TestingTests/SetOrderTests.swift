@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// A check said held where TLC on the export does not: a test over a Set or a dictionary that stops the program on one
/// member, reached or not depending on the hash order.
@Suite("A check finds what TLC finds, whatever the hash order")
struct SetOrderTests {
    /// Each `#check` is a new process with a new hash seed, so three runs meet three orders.
    private func crashesEveryTime(_ check: () async throws -> CheckReport) async -> Bool {
        for _ in 0..<3 {
            var report: CheckReport?
            await withKnownIssue { report = try await check() }
            guard case .crashed? = report?.outcome else { return false }
        }
        return true
    }

    @Test("contains(where:) over a Set stops the check whatever the order")
    func setContains() async {
        #expect(await crashesEveryTime { try await #check(SetContainsTrap.self) })
    }

    @Test("allSatisfy over a Set stops the check whatever the order")
    func setAllSatisfy() async {
        #expect(await crashesEveryTime { try await #check(SetAllSatisfyTrap.self) })
    }

    @Test("contains(where:) over a dictionary's values stops the check whatever the order")
    func dictionaryValues() async {
        #expect(await crashesEveryTime { try await #check(DictionaryValuesTrap.self) })
    }

    @Test("an assumption over a Set stops the check whatever the order")
    func assumption() async {
        #expect(await crashesEveryTime { try await #check(SetAssumptionTrap.self, configuration: .init(n: 64)) })
    }

    @Test("a test that is defined on every member still holds")
    func guarded() async throws {
        #expect(try await #check(SetGuardedNoTrap.self).outcome == .held)
    }
}

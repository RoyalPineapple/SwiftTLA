import SwiftTLA
import Testing

/// Membership in `Set.all(subsetsOf: members)` is the same test as `isSubset(of: members)`.
struct SubsetDomainMembershipTests {
    @Test("isSubset(of:) agrees with membership in every subset", arguments: [0, 1, 2, 3, 4])
    func agreesWithEnumeration(_ count: Int) {
        let members = [1, 2, 2, 3].prefix(count)
        let every = Set<Int>.all(subsetsOf: members)
        for candidate in Set<Int>.all(subsetsOf: 0..<5) {
            #expect(every.contains(candidate) == candidate.isSubset(of: members))
        }
    }
}

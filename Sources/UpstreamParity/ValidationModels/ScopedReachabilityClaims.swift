import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ScopedReachabilityClaims {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([0, 1])])) package let members: Set<Int>
    private(set) package var owner = 0
    @Control private(set) var visited: [Int: Bool]

    init(members: Set<Int>) {
        self.members = members
        visited = Dictionary(uniqueKeysWithValues: members.map { member in (member, false) })
    }

    @Process("Ownership")
    private static func ownership(@In(\Self.members) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") private mutating func visit(_ member: Int) {
        owner = member
        visited[member] = true
    }

    @TLAName("AllOwn") @Reachable var allOwn: Bool { members.allSatisfy { member in owner == member } }
    @TLAName("AllVisited") @Reachable var allVisited: Bool { members.allSatisfy { member in visited[member]! } }
    @TLAName("EitherOwns") @Reachable var eitherOwns: Bool { owner == 0 || owner == 1 }
    @TLAName("Initial") @Reachable var initial: Bool { true }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Exclusive", configuration: try .init(members: [0, 1]), checking: properties, expectingViolations: [.AllOwn]),
            .run("Empty", configuration: try .init(members: []), checking: properties),
            .run("Selected", configuration: try .init(members: [0, 1]), checking: [.AllVisited])
        ]
    }
}

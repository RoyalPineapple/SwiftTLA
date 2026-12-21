import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ScopedReachabilityClaims {
    package let members: Set<Int>
    private(set) package var owner = 0
    private(set) var visited: [Int: Bool]

    init(members: Set<Int>) {
        self.members = members
        visited = Dictionary(uniqueKeysWithValues: members.map { member in (member, false) })
    }

    @TLAName("Ownership") @Process
    private static func ownership(@In(\Self.members) member: Int) async throws {
        while true { try await visit(member) }
    }

    @TLAName("visit") @Step private mutating func visit(_ member: Int) {
        owner = member
        visited[member] = true
    }

    @TLAName("AllOwn") @Reachable var allOwn: Bool { members.allSatisfy { member in owner == member } }
    @TLAName("AllVisited") @Reachable var allVisited: Bool { members.allSatisfy { member in visited[member]! } }
    @TLAName("EitherOwns") @Reachable var eitherOwns: Bool { owner == 0 || owner == 1 }
    @TLAName("Initial") @Reachable var initial: Bool { true }
}

extension ScopedReachabilityClaims {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("Exclusive", configuration: .init(members: [0, 1]), checking: properties, expectingViolations: [.AllOwn]),
            .init("Empty", configuration: .init(members: []), checking: properties),
            .init("Selected", configuration: .init(members: [0, 1]), checking: [.AllVisited])
        ]
    }
}

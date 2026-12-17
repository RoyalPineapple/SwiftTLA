import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ScopedTemporalClaims {
    @TLADomain(Set<Set<Int>>([Set<Int>([0, 1])])) package let members: Set<Int>
    package var value = 0
    @Control var visited: [Int: Bool]

    init(members: Set<Int>) {
        self.members = members
        visited = Dictionary(uniqueKeysWithValues: members.map { member in (member, false) })
    }

    @Process("Toggle")
    static func toggler(@In(\Self.members) member: Int) async throws {
        while true { try await toggle(member) }
    }

    @TLAName("toggle") mutating func toggle(_ member: Int) {
        value = 1 - value
        visited[member] = true
    }

    @Fairness var fairTurns: FairnessRule<Action> { .weakForEachProcess(excluding: []) }
    @Temporal("Recurs") func recurs(@In(\Self.members) member: Int) -> TemporalProperty {
        .alwaysEventually(value == member)
    }
    @Temporal("Settles") func settles(@In(\Self.members) member: Int) -> TemporalProperty {
        .eventuallyAlways(visited[member]!)
    }
    @Temporal("Bounded") var bounded: TemporalProperty { .always(value >= 0 && value <= 1) }
    @Temporal("Responds") var responds: TemporalProperty { .leadsTo(value == 0, value == 1) }
    @Temporal("Started") var started: TemporalProperty { .eventually(value == 1) }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("All", configuration: try .init(members: [0, 1]), checking: Set(Machine.Property.allCases))]
    }
}

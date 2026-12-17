import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct RecurringPopulation {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([0]), Set<Int>([0, 1]), Set<Int>([2])])) package let members: Set<Int>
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
    @Temporal("EachRecurs") func eachRecurs(@In(\Self.members) member: Int) -> TemporalProperty {
        .alwaysEventually(value == member)
    }
    @Temporal("EachVisits") func eachVisits(@In(\Self.members) member: Int) -> TemporalProperty {
        .eventually(visited[member]!)
    }
    @Temporal("EachProgress") func eachProgress(@In(\Self.members) member: Int) -> TemporalProperty {
        .conditional(value == member,
            then: .alwaysStep(on: value) { before, after in before + after == 1 && member == 0 },
            else: .eventually(value == member))
    }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("Empty", configuration: try .init(members: []), checking: properties),
            .run("One", configuration: try .init(members: [0]), checking: properties),
            .run("Two", configuration: try .init(members: [0, 1]), checking: properties),
            .run("outsideCycle", label: "Outside cycle", configuration: try .init(members: [2]),
                 checking: properties, expectingViolations: [.EachRecurs, .EachProgress])
        ]
    }
}

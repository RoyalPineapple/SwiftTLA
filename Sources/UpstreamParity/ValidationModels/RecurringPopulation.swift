import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct RecurringPopulation {
    package let members: Set<Int>
    private(set) package var value = 0
    private(set) var visited: [Int: Bool]

    package init(members: Set<Int>) {
        self.members = members
        visited = Dictionary(uniqueKeysWithValues: members.map { member in (member, false) })
    }

    @TLAName("Toggle") @Process
    private static func toggler(@In(\Self.members) member: Int) async throws {
        while true { try await toggle(member) }
    }

    @TLAName("toggle") @Step private mutating func toggle(_ member: Int) {
        value = 1 - value
        visited[member] = true
    }

    @TLAName("EachRecurs") @Temporal func eachRecurs(@In(\Self.members) member: Int) -> TemporalProperty {
        .alwaysEventually(value == member)
    }
    @TLAName("EachVisits") @Temporal func eachVisits(@In(\Self.members) member: Int) -> TemporalProperty {
        .eventually(visited[member]!)
    }
    @TLAName("EachProgress") @Temporal func eachProgress(@In(\Self.members) member: Int) -> TemporalProperty {
        .conditional(value == member,
            then: .alwaysStep(on: value) { before, after in before + after == 1 && member == 0 },
            else: .eventually(value == member))
    }
}

extension RecurringPopulation {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        let properties = Set(Machine.Property.allCases)
        return [
            .init("Empty", configuration: .init(members: []), checking: properties),
            .init("One", configuration: .init(members: [0]), checking: properties),
            .init("Two", configuration: .init(members: [0, 1]), checking: properties),
            .init("outsideCycle", label: "Outside cycle", configuration: .init(members: [2]),
                 checking: properties, expectingViolations: [.EachRecurs, .EachProgress])
        ]
    }
}

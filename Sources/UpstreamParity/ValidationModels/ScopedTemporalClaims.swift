import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ScopedTemporalClaims {
    package let members: Set<Int>
    private(set) package var value = 0
    private(set) var visited: [Int: Bool]

    init(members: Set<Int>) {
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

    @TLAName("Recurs") @Temporal func recurs(@In(\Self.members) member: Int) -> TemporalProperty {
        .alwaysEventually(value == member)
    }
    @TLAName("Settles") @Temporal func settles(@In(\Self.members) member: Int) -> TemporalProperty {
        .eventuallyAlways(visited[member]!)
    }
    @TLAName("Bounded") @Temporal var bounded: TemporalProperty { .always(value >= 0 && value <= 1) }
    @TLAName("Responds") @Temporal var responds: TemporalProperty { .leadsTo(value == 0, value == 1) }
    @TLAName("Started") @Temporal var started: TemporalProperty { .eventually(value == 1) }
}

extension ScopedTemporalClaims {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("All", configuration: .init(members: [0, 1]), checking: Set(Machine.Property.allCases))]
    }
}

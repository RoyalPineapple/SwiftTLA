import SwiftTLA
import SwiftTLAMacros

/// Each configured member publishes once. `value` holds each member's own local: it starts at the member plus 10, so
/// `Family` holds until that member publishes.
@TLAModel(named: "ConfiguredLocalFamily")
struct ConfiguredLocalFamilyModel: Sendable {
    let members: Set<Int>

    @Control private(set) var value: [Int: Int]

    init(members: Set<Int>) {
        self.members = members
        value = Dictionary(uniqueKeysWithValues: members.map { member in (member, member + 10) })
    }

    @Process("publish", label: "Publish")
    private static func run(@In(\Self.members) member: Int) async throws {
        try await publish(member)
    }

    @Step private mutating func publish(_ member: Int) { value[member] = member + 11 }

    @TLAName("Family") @Invariant var family: Bool {
        Set(value.keys) == members && members.allSatisfy { other in value[other]! == other + 10 }
    }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("empty", label: "Empty", configuration: .init(members: []), checking: properties),
            .run("one", label: "One", configuration: .init(members: [7]), checking: properties),
            .run("sparse", label: "Sparse", configuration: .init(members: [2, 5]), checking: properties)
        ]
    }
}

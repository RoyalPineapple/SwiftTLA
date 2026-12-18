import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "NonEmptySubsetSelection")
package struct NonEmptySubsetSelectionModel: Sendable {
    enum Location: String, CaseIterable { case keep; case done = "Done" }

    @TLADomain(Set<Set<Int>>([Set<Int>([1, 2]), Set<Int>([1, 2, 3])])) package let members: Set<Int>
    private(set) package var selectedKeys: Set<Int>
    @Control private(set) var pc: Location = .keep

    init(members: Set<Int>) {
        self.members = members
        selectedKeys = anyOf(Set.all(subsetsOf: members).filter { subset in !subset.isEmpty })
    }

    @Action mutating func keep() throws {
        try require(pc == .keep)
        pc = .done
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try require(pc == .done)
    }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        try [
            .run("twoMembers", configuration: .init(members: [1, 2]), checking: []),
            .run("threeMembers", configuration: .init(members: [1, 2, 3]), checking: [])
        ]
    }
}

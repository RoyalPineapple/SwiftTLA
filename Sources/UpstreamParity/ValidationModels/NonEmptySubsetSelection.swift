import SwiftTLA
import SwiftTLAMacros

@TLAName("NonEmptySubsetSelection") @TLAModel
package struct NonEmptySubsetSelectionModel: Sendable {
    package enum Location: String, CaseIterable { case keep; case done = "Done" }

    package let members: Set<Int>
    private(set) package var selectedKeys: Set<Int>
    private(set) var pc: Location = .keep

    init(members: Set<Int>) {
        self.members = members
        selectedKeys = #anyOf(Set.all(subsetsOf: members).filter { subset in !subset.isEmpty })
    }

    @Action mutating func keep() throws {
        try #when(pc == .keep)
        pc = .done
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(pc == .done)
    }
}

extension NonEmptySubsetSelectionModel {
    package static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("twoMembers", configuration: .init(members: [1, 2]), checking: []),
            .init("threeMembers", configuration: .init(members: [1, 2, 3]), checking: [])
        ]
    }
}

@testable import DoorClient
import RelayKit
import SwiftTLA
import Testing

@Test func boundClaimsKeepHolderAndPayloadRolesDistinct() throws {
    typealias Machine = _CheckedSubject<Stockroom>
    typealias Property = Machine.Property
    let checks: Set<Property> = [.bounded, .inbox(.bounded), .outbox(.bounded), .receiver(.nonnegative)]
    #expect(Machine.invariantProperties.count == checks.count)
    #expect(Set(Machine.invariantProperties) == checks)
    #expect(Machine.formalPropertyNames[.bounded] == "bounded")
    #expect(Machine.formalPropertyNames[.inbox(.bounded)] == "inbox_bounded")
    #expect(Machine.formalPropertyNames[.outbox(.bounded)] == "outbox_bounded")
    #expect(Machine.formalPropertyNames[.receiver(.nonnegative)] == "receiver_nonnegative")
    #expect(Machine.claimSwiftNames[.inbox(.bounded)] == "inbox.bounded")
    #expect(Machine.claimSwiftNames[.outbox(.bounded)] == "outbox.bounded")
    #expect(Machine.claimSwiftNames[.receiver(.nonnegative)] == "receiver.nonnegative")

    // Empty FIFOs can violate the same getter independently at negative capacity.
    func failures(_ initial: Int, _ inbox: Int, _ outbox: Int) throws -> Set<Property> {
        let parameters = Stockroom.Configuration(
            offers: [.take(amount: 1)], tickets: [nil], receiver: .init(initial: initial),
            inbox: .init(capacity: inbox), outbox: .init(capacity: outbox))
        let machines = try Machine.initialMachines(configuration: parameters)
        guard machines.count == 1, let machine = machines.first else {
            Issue.record("Expected one configured start, found \(machines.count)")
            return []
        }
        return try Set(machine.violatedInvariants(checking: checks, atLevel: 1))
    }

    #expect(try failures(3, 0, 0).isEmpty)
    #expect(try failures(3, -1, 0) == [.bounded, .inbox(.bounded)])
    #expect(try failures(3, 0, -1) == [.bounded, .outbox(.bounded)])
    #expect(try failures(2, 0, 0) == [.receiver(.nonnegative)])
}

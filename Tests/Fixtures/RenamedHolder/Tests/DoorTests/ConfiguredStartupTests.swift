@testable import DoorClient
import RelayKit
import SwiftTLA
import Testing

@Test func configuredStartsKeepIndependentSuppliedRoles() throws {
    let parameters = Stockroom.Configuration(
        offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 1, 2],
        receiver: .init(initial: 5), inbox: .init(capacity: 1), outbox: .init(capacity: 2))
    let machines = try _CheckedSubject<Stockroom>.initialMachines(configuration: parameters)
    try #require(machines.count == 1)
    let machine = try #require(machines.first)
    var room = try machine._systemModelForStep()
    #expect(_CheckedSubject<Stockroom>._inputNames == ["post": "post", "drain": "drain"])
    #expect(try machine._acceptsArguments(.post(input: .take(amount: 2), ticket: nil)))
    #expect(try !machine._acceptsArguments(.post(input: .take(amount: 3), ticket: 1)))
    #expect(try !machine._acceptsArguments(.post(input: .take(amount: 1), ticket: 3)))
    #expect(try !machine._acceptsArguments(._inside_self(.deliver)))
    // The disabled drain is in the public roster. Admission checks only its arguments.
    #expect(try machine._acceptsArguments(.drain))
    #expect(try !machine.isEnabled(.drain))
    #expect(room.receiver.encoded == 5)
    #expect(room.inbox.capacity == 1)
    #expect(room.outbox.capacity == 2)
    #expect(room.inbox.pending.isEmpty)
    #expect(room.outbox.pending.isEmpty)

    let smaller = Stockroom.Configuration(
        offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 1, 2],
        receiver: .init(initial: 5), inbox: .init(capacity: 1), outbox: .init(capacity: 1))
    let other = try #require(_CheckedSubject<Stockroom>.initialMachines(configuration: smaller).first)
    let otherRoom = try other._systemModelForStep()
    #expect(room.structuralIdentity != otherRoom.structuralIdentity)
    #expect(!machine.hasSameConfiguration(as: other))

    try room.step(.post(input: .take(amount: 2), ticket: 1))
    let deliver = try #require(room._turnList.first { Stockroom._linkedName($0) == "deliver" })
    let accepted = room._take(deliver)
    try #require(accepted)
    #expect(room.receiver.encoded == 3)
    #expect(room.outbox.pending.count == 2)
    let restored = try machine._systemStored(room)._systemModelForStep()
    #expect(restored.structuralIdentity == room.structuralIdentity)
    #expect(Stockroom._SwiftTLASystem._refinementConfiguration(of: restored) == parameters)
}

// Swapping the two equally typed roles preserves their sum but changes
// whether the event and the addressed reply fit in the outbox together.
@Test(arguments: [1, 2])
func configuredDeliveryUsesTheOutbox(_ outbox: Int) throws {
    let inbox = 3 - outbox
    let primary = Stockroom.Configuration(
        offers: [.take(amount: 1)], tickets: [1],
        receiver: .init(initial: 5), inbox: .init(capacity: inbox), outbox: .init(capacity: outbox))
    let reserve = ReserveRoom.Configuration(
        offers: [.take(amount: 1)], tickets: [1],
        receiver: .init(initial: 9), inbox: .init(capacity: inbox), outbox: .init(capacity: outbox))
    let starts = try _CheckedSubject<Stockroom>.initialMachines(configuration: primary)
    let backups = try _CheckedSubject<ReserveRoom>.initialMachines(configuration: reserve)
    try #require(starts.count == 1 && backups.count == 1)
    var first = try #require(starts.first)
    var second = try #require(backups.first)
    try first.step(.post(input: .take(amount: 1), ticket: 1))
    try second.step(.post(input: .take(amount: 1), ticket: 1))

    // A post changes only the inbox. Read both snapshots through the same reporter.
    let old = try first.describeFieldsForReport(starts[0].snapshot)
    let queued = try first.describeFieldsForReport(first.snapshot)
    #expect(old.map(\.name) == ["inbox.pending", "outbox.pending", "position", "receiver.encoded"])
    #expect(queued.map(\.name) == old.map(\.name))
    #expect(old.first?.value == "<<>>")
    let waiting = try #require(queued.first?.value)
    #expect(waiting.contains("ticket |-> 1"))
    #expect(waiting.contains("amount |-> 1"))
    #expect(try first.describeForReport(first.snapshot).contains("inbox.pending: " + waiting))

    let room = try first._systemModelForStep()
    let other = try second._systemModelForStep()
    #expect(Stockroom._SwiftTLASystem._refinementConfiguration(of: room) == primary)
    #expect(ReserveRoom._SwiftTLASystem._refinementConfiguration(of: other) == reserve)
    #expect(room.receiver.initial == 5 && room.receiver.encoded == 5)
    #expect(other.receiver.initial == 9 && other.receiver.encoded == 9)
    #expect(room.inbox.capacity == inbox && room.outbox.capacity == outbox)
    #expect(other.inbox.capacity == inbox && other.outbox.capacity == outbox)
    try #require(room.inbox.pending.count == 1 && other.inbox.pending.count == 1)
    #expect(room.inbox.pending[0].ticket == 1 && other.inbox.pending[0].ticket == 1)
    guard case .take(1) = room.inbox.pending[0].input,
          case .take(1) = other.inbox.pending[0].input else {
        Issue.record("The offered amount did not reach both inboxes")
        return
    }
    #expect(room.outbox.pending.isEmpty && other.outbox.pending.isEmpty)

    #expect(try first.isEnabled(._inside_self(.deliver)) == (outbox == 2))
    #expect(try second.isEnabled(._inside_self(.deliver)) == (outbox == 2))
    let primaryEdges = try first.successors().filter { $0.action == ._inside_self(.deliver) }
    let reserveEdges = try second.successors().filter { $0.action == ._inside_self(.deliver) }
    try #require(primaryEdges.count == (outbox == 2 ? 1 : 0))
    try #require(reserveEdges.count == (outbox == 2 ? 1 : 0))
    guard outbox == 2 else { return }
    let delivered = try primaryEdges[0].machine._systemModelForStep()
    let answered = try reserveEdges[0].machine._systemModelForStep()
    #expect(delivered.receiver.encoded == 4 && answered.receiver.encoded == 8)
    #expect(delivered.inbox.pending.isEmpty && answered.inbox.pending.isEmpty)
    let sent = try first.describeFieldsForReport(primaryEdges[0].machine.snapshot)
    #expect(sent.first { $0.name == "inbox.pending" }?.value == "<<>>")
    #expect(sent.first { $0.name == "outbox.pending" }?.value.contains("ticket |-> 1") == true)
    try #require(delivered.outbox.pending.count == 2 && answered.outbox.pending.count == 2)
    guard case .event(.notice(1)) = delivered.outbox.pending[0],
          case .reply(ticket: 1, value: .take(1)) = delivered.outbox.pending[1],
          case .event(.notice(1)) = answered.outbox.pending[0],
          case .reply(ticket: 1, value: .take(1)) = answered.outbox.pending[1] else {
        Issue.record("Expected a notice of one, then the remaining stock of one for ticket 1")
        return
    }
}

@Test func unconfiguredReceiverKeepsShortInitializer() throws {
    let request = Chime.Input.ring(loud: true)
    let old = Exchange.Configuration(request: request)
    let explicit = Exchange.Configuration(request: request, receiver: .init())
    #expect(old == explicit)
    let started = try #require(_CheckedSubject<Exchange>.initialMachines(configuration: old).first)
    #expect(try started._systemModelForStep().receiver.calls == 0)
}

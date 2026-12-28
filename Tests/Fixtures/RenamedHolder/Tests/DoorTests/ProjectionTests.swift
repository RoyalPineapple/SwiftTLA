@testable import DoorClient
import SwiftTLA
import Testing

private func roundTrip<Item: TLAValueType & Hashable>(_ item: Item, _ expected: TLAValue) throws {
    #expect(item.tlaValue == expected)
    let restored = try #require(Item(formalValue: expected))
    #expect(restored == item)
    #expect(Set([restored, item]).count == 1)
}

@Test func heldInputsAndRepliesUseTheirPublicCases() throws {
    let ring = Chime.Input.ring(loud: true)
    try roundTrip(ring, .record(TLARecord([.init("tag", .string("ring")), .init("loud", .bool(true))])))
    try roundTrip(Chime.Input.mute, .record(TLARecord([.init("tag", .string("mute"))])))
    try roundTrip(Chime.Reply.ring(true),
        .record(TLARecord([.init("tag", .string("ring")), .init("values", .tuple([.bool(true)]))])))
    try roundTrip(Chime.Reply.mute(true),
        .record(TLARecord([.init("tag", .string("mute")), .init("values", .tuple([.bool(true)]))])))
    try roundTrip(Chime.Reply.clear, .record(TLARecord([.init("tag", .string("clear"))])))
    #expect(Chime.Reply(formalValue: ring.tlaValue) == nil)
    #expect(Chime.Input(formalValue: Chime.Reply.ring(false).tlaValue) == nil)
    #expect(Set([Chime.Reply.mute(true), Chime.Reply.ring(true)]).count == 2)
}

@Test func storedRequestsAndPublicationsKeepTicketAndReplySeparate() throws {
    let offered = Inventory.Input.take(amount: 1)
    func read(_ address: TLAValue) throws -> Stockroom.Request {
        let wire = TLAValue.record(TLARecord([.init("ticket", address), .init("input", offered.tlaValue)]))
        let request = try #require(Stockroom.Request(formalValue: wire))
        #expect(request.input == offered)
        try roundTrip(request, wire)
        return request
    }
    let request = try read(.constant("None"))
    let tagged = try read(.int(0))
    #expect(request.ticket == nil)
    #expect(tagged.ticket == 0)
    #expect(request != tagged)
    let empty = Inventory.Reply.take(0)
    let reply = Stockroom.Publication.reply(ticket: 1, value: empty)
    try roundTrip(reply, .record(TLARecord([.init("tag", .string("reply")), .init("ticket", .int(1)), .init("value", empty.tlaValue)])))
    let event = Stockroom.Publication.event(.notice(0))
    try roundTrip(event, .record(TLARecord([
        .init("tag", .string("event")), .init("values", .tuple([Inventory.Output.notice(0).tlaValue]))
    ])))
    #expect(Set([reply, event]).count == 2)
}

@Test func payloadlessFamiliesUsePublicNamesAsStrings() throws {
    let request = LeafSwitch.Input.activate
    var value = LeafSwitch()
    let reply = try value.step(request)
    try roundTrip(request, .string("activate"))
    try roundTrip(reply, .string("activate"))
    #expect(LeafSwitch.Input(formalValue: .string("SwitchOn")) == nil)
    #expect(LeafSwitch.Reply(formalValue: .record(TLARecord([.init("tag", .string("activate"))]))) == nil)
}

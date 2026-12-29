import Testing
@testable import SwiftTLA

/// A permanently runnable owned turn can hold off a new request. An output or an
/// answer already on its way back must still reach its caller at its delivery slot.
struct LinkedDeliveryTests {
    enum Message: Sendable, Equatable, CaseIterable { case request, output, answer }

    private struct Caller: _LinkedModel {
        var ticks = 0
        var received: [Message] = []
        var _said: [Never] = []
        static var _strong: Bool { false }
        static func _holdsActions(_ turn: Int) -> Bool { true }
        static func _isRequest(_ input: Message) -> Bool { input == .request }
        static func _sends(_ turn: Int) -> LinkSlots { .none }
        static func _sends(_ input: Message) -> LinkSlots { .none }
        static func _port(_ said: Never) -> Int {}
        func _turns<E: Error>(_ visit: (Int) throws(E) -> Void) throws(E) { try visit(1) }
        mutating func _take(_ turn: Int) -> Bool {
            ticks += 1
            return true
        }
        mutating func _apply(_ input: Message) -> Bool {
            received.append(input)
            return true
        }
    }

    @Test(arguments: Message.allCases, [false, true])
    func deliveryUnderContinuousOwnedWork(_ message: Message, shared: Bool) {
        let system = LinkSystem()
        let box: LinkChannel<Message>
        let inbox: LinkInbox<Message>
        if shared {
            box = LinkChannel(capacity: 1, in: system, addressee: { _ in 1 })
            inbox = LinkInbox(box, as: 1) { $0 }
        } else {
            box = LinkChannel(capacity: 1, in: system)
            inbox = LinkInbox(box)
        }
        var core = LinkedCore(model: Caller(), name: "caller", system: system, waker: LinkWaker(system: system))
        core.wire(inboxes: [inbox], ports: [], copies: [])
        var woken = LinkWoken()
        system.publishing.withLock { _ in
            if shared { box.commitShared(message, into: &woken) }
            else { box.commit(message, into: &woken) }
        }
        let ticked = core.run(1, LinkUnobserved.self)
        #expect(ticked)
        let ran = core.run(2, LinkUnobserved.self)
        #expect(ran)
        let waiting = message == .request
        #expect(core.model.ticks == (waiting ? 2 : 1))
        #expect(core.model.received == (waiting ? [] : [message]))
        let head = shared ? box.front(for: 1) : box.front()
        #expect(head == (waiting ? message : nil))
    }
}

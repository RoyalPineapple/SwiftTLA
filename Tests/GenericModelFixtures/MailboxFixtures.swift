import SwiftTLA
import SwiftTLAMacros

/// A first-in, first-out mailbox that holds at most `capacity` messages of any type. It never looks
/// inside a message: it keeps them, in order, and hands each one out once.
@TLAModel
struct Mailbox<Message: TLAKey> {
    @Outputs
    enum Output {
        case delivered(message: Message)
    }

    let capacity: Int
    private(set) var messages: [Message] = []

    @Action mutating func put(_ message: Message) throws {
        try #when(messages.count < capacity)
        messages.append(message)
    }

    @Action mutating func take() throws {
        try #when(!messages.isEmpty)
        outputs.delivered(message: messages[0])
        messages.removeFirst()
    }

    @Invariant var withinCapacity: Bool { messages.count <= capacity }
}

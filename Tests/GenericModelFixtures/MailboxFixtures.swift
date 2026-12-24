import SwiftTLA
import SwiftTLAMacros

/// A first-in, first-out mailbox that holds at most `capacity` messages of any type. It never looks inside a message:
/// it keeps them in order and gives each one up once. Read `messages.first`, then `take()` it.
@TLAModel
struct Mailbox<Message: TLAKey> {
    let capacity: Int
    private(set) var messages: [Message] = []

    func hasRoom(for count: Int) -> Bool { messages.count + count <= capacity }

    @Action mutating func put(_ message: Message) throws {
        try #when(hasRoom(for: 1))
        messages.append(message)
    }

    @Action mutating func take() throws {
        try #when(!messages.isEmpty)
        messages.removeFirst()
    }

    @Invariant var withinCapacity: Bool { messages.count <= capacity }
}

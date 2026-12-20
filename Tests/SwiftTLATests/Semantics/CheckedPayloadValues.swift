import SwiftTLA
import SwiftTLAMacros

@Effects enum QueueOutput: Sendable { case batch(items: [Int]) }

@TLAModel(effects: QueueOutput.self)
struct QueueSender {
    private(set) var sent = false

    @Action mutating func send() throws {
        try #when(!sent)
        effects.batch(items: [1, 1, 2])
        sent = true
    }
}

@TLAModel
struct QueueReceiver {
    private(set) var received: [Int] = []

    @Action mutating func record(@In(Set<[Int]>([[1, 1, 2], [2, 1]])) items: [Int]) {
        received = items
    }
}

@TLAModel
struct ArrayQueue {
    private(set) var sender = QueueSender()
    private(set) var receiver = QueueReceiver()

    @Wiring var wires: Wires<Self> {
        Wire(\.sender, .batch, to: \.receiver, QueueReceiver.Action.Delivery.record, capacity: 1)
        Passthrough(\.sender, .send)
    }
}

@Effects enum ReplyOutput: Sendable {
    case bytes(value: [Int])
    case note(value: String)
}

@TLAModel(effects: ReplyOutput.self)
struct ReplySender {
    private(set) var stage = 0

    @Action mutating func send() throws {
        try #when(stage == 0)
        effects.bytes(value: [3, 5])
        stage = 1
    }

    @Action mutating func finish() throws {
        try #when(stage == 1)
        effects.note(value: "ok")
        stage = 2
    }

    @Invariant var exact: Bool { stage != 1 || effects.bytes(value: [3, 5]).wasOnlyRequest }
    @Invariant var dropped: Bool { stage != 1 || effects.bytes(value: [3]).wasOnlyRequest }
}

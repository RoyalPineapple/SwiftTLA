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
    @Owned private(set) var sender = QueueSender()
    @Linked var receiver = QueueReceiver()

    @Action mutating func send() throws {
        try sender.send()
    }

    @Outputs(of: \Self.sender)
    private mutating func senderSaid(_ output: QueueOutput) throws {
        switch output {
        case .batch(let items): try $receiver.send(.record(items: items))
        }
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

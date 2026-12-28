import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QueueSender {
    @Outputs enum Output: Sendable { case batch(items: [Int]) }

    private(set) var sent = false

    @Action mutating func send() throws {
        try #when(!sent)
        outputs.batch(items: [1, 1, 2])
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
    private mutating func senderSaid(_ output: QueueSender.Output) throws {
        switch output {
        case .batch(let items): try $receiver.send(.record(items: items))
        }
    }
}

@TLAModel
struct ReplySender {
    @Outputs enum Output: Hashable, Sendable {
        case bytes(value: [Int])
        case note(value: String)
    }

    private(set) var stage = 0

    @Action mutating func send() throws {
        try #when(stage == 0)
        outputs.bytes(value: [3, 5])
        stage = 1
    }

    @Action mutating func finish() throws {
        try #when(stage == 1)
        outputs.note(value: "ok")
        stage = 2
    }

    @Invariant var exact: Bool { stage != 1 || lastOutputs == [.bytes(value: [3, 5])] }
    @Invariant var dropped: Bool { stage != 1 || lastOutputs == [.bytes(value: [3])] }
}

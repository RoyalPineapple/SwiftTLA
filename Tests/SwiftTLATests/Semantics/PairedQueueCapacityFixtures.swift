import SwiftTLA
import SwiftTLAMacros

@TLAEffects
enum CapacityEffect: Hashable, Sendable { case message }

@TLAModel
struct CapacityOne {
    static let queueCapacity = 1

    @TLAModel(effects: CapacityEffect.self)
    struct Sender {
        fileprivate(set) var pushes: Int = 0

        @Action("push") mutating func push() throws {
            try require(pushes < 3)
            pushes += 1
            effects.message()
        }
    }

    @TLAModel
    struct Receiver {
        fileprivate(set) var deliveries: Int = 0

        @Action("receive") mutating func receive() throws {
            try require(deliveries < 3)
            deliveries += 1
        }
    }

    @PairBuilder
    static func pair(sender: MachineInPair<Sender>, receiver: MachineInPair<Receiver>, link: PairLink) -> [any PairComponent] {
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoThreeWaiting") { sender.state.pushes < 3 || receiver.state.deliveries > 0 }
    }
}

@TLAModel
struct CapacityTwo {
    static let queueCapacity = 2

    @TLAModel(effects: CapacityEffect.self)
    struct Sender {
        fileprivate(set) var pushes: Int = 0

        @Action("push") mutating func push() throws {
            try require(pushes < 3)
            pushes += 1
            effects.message()
        }
    }

    @TLAModel
    struct Receiver {
        fileprivate(set) var deliveries: Int = 0

        @Action("receive") mutating func receive() throws {
            try require(deliveries < 3)
            deliveries += 1
        }
    }

    @PairBuilder
    static func pair(sender: MachineInPair<Sender>, receiver: MachineInPair<Receiver>, link: PairLink) -> [any PairComponent] {
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoThreeWaiting") { sender.state.pushes < 3 || receiver.state.deliveries > 0 }
    }
}

@TLAModel
struct CapacityThree {
    static let queueCapacity = 3

    @TLAModel(effects: CapacityEffect.self)
    struct Sender {
        fileprivate(set) var pushes: Int = 0

        @Action("push") mutating func push() throws {
            try require(pushes < 3)
            pushes += 1
            effects.message()
        }
    }

    @TLAModel
    struct Receiver {
        fileprivate(set) var deliveries: Int = 0

        @Action("receive") mutating func receive() throws {
            try require(deliveries < 3)
            deliveries += 1
        }
    }

    @PairBuilder
    static func pair(sender: MachineInPair<Sender>, receiver: MachineInPair<Receiver>, link: PairLink) -> [any PairComponent] {
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoThreeWaiting") { sender.state.pushes < 3 || receiver.state.deliveries > 0 }
    }
}

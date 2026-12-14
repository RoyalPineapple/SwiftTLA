import SwiftTLA
import SwiftTLAMacros

@TLAEffects
enum CapacityEffect: Hashable, Sendable { case message }

@TLAModel
enum CapacityOne {
    @TLAModel
    enum Sender {
        struct State { var pushes = 0 }
        enum Action: String, CaseIterable, Sendable { case push }

        static let spec: TLASpec = #spec(State.self, actions: Action.self, effects: CapacityEffect.self) { state, effects in
            Do(Action.push, when: state.pushes < 3) {
                state.pushes.set(state.pushes + 1)
                effects.message()
            }
        }
    }

    @TLAModel
    enum Receiver {
        struct State { var deliveries = 0 }
        enum Action: String, CaseIterable, Sendable { case receive }

        static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
            Do(Action.receive, when: state.deliveries < 3) { state.deliveries.set(state.deliveries + 1) }
        }
    }

    static let spec: TLASpec = #spec(running: Sender.self, Receiver.self, capacity: 1) { sender, receiver, link in
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoThreeWaiting") { sender.state.pushes < 3 || receiver.state.deliveries > 0 }
    }
}

@TLAModel
enum CapacityTwo {
    @TLAModel
    enum Sender {
        struct State { var pushes = 0 }
        enum Action: String, CaseIterable, Sendable { case push }

        static let spec: TLASpec = #spec(State.self, actions: Action.self, effects: CapacityEffect.self) { state, effects in
            Do(Action.push, when: state.pushes < 3) {
                state.pushes.set(state.pushes + 1)
                effects.message()
            }
        }
    }

    @TLAModel
    enum Receiver {
        struct State { var deliveries = 0 }
        enum Action: String, CaseIterable, Sendable { case receive }

        static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
            Do(Action.receive, when: state.deliveries < 3) { state.deliveries.set(state.deliveries + 1) }
        }
    }

    static let spec: TLASpec = #spec(running: Sender.self, Receiver.self, capacity: 2) { sender, receiver, link in
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoThreeWaiting") { sender.state.pushes < 3 || receiver.state.deliveries > 0 }
    }
}

@TLAModel
enum CapacityThree {
    @TLAModel
    enum Sender {
        struct State { var pushes = 0 }
        enum Action: String, CaseIterable, Sendable { case push }

        static let spec: TLASpec = #spec(State.self, actions: Action.self, effects: CapacityEffect.self) { state, effects in
            Do(Action.push, when: state.pushes < 3) {
                state.pushes.set(state.pushes + 1)
                effects.message()
            }
        }
    }

    @TLAModel
    enum Receiver {
        struct State { var deliveries = 0 }
        enum Action: String, CaseIterable, Sendable { case receive }

        static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
            Do(Action.receive, when: state.deliveries < 3) { state.deliveries.set(state.deliveries + 1) }
        }
    }

    static let spec: TLASpec = #spec(running: Sender.self, Receiver.self, capacity: 3) { sender, receiver, link in
        Deliver(sender.effects.message, to: receiver, as: .receive)
        Invariant("NoThreeWaiting") { sender.state.pushes < 3 || receiver.state.deliveries > 0 }
    }
}

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum Pulse {
    package struct State {
        package var count = 0
        package var zero = 0
    }

    package enum Action: String, CaseIterable, Sendable { case increment, blocked, fail }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.increment) { state.count.set(state.count + 1) }
            Do(Action.blocked, when: state.count < 0) { state.count.set(0) }
            Do(Action.fail) { state.count.set(1 / state.zero) }
        }
    }
}

@TLAModel
package enum Inventory {
    package struct State {
        package var counts: [Int: Int]
        package var tick = 0
        package var queue: [Int] = []
    }

    package struct Configuration {
        @TLADomain(IntRange(1, through: 65536)) package let size: Int
    }

    package enum Action: String, CaseIterable, Sendable { case touch, increment, append }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, counts: .value(Dictionary<Int, Int>.mapping(over: IntRange(1, through: config.size)) { _ in 0 }))
            Do(Action.touch) { state.counts[1].set(state.counts[1] + 1) }
            Do(Action.increment) { state.tick.set(state.tick + 1) }
            Do(Action.append) { state.queue.set(state.queue.appending(state.tick)) }
            Invariant("nonnegative") { state.counts[1] >= 0 }
        }
    }
}

@TLAModel
package enum Choices {
    package struct State { package var value: Int }
    package struct Configuration {
        @TLADomain(IntRange(1, through: 65536)) package let size: Int
    }
    package enum Action: String, CaseIterable, Sendable { case pick }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, value: .oneOf(IntRange(1, through: config.size)))
            Do(Action.pick) {
                With(IntRange(1, through: config.size)) { k in state.value.set(k.expr) }
            }
        }
    }
}

import SwiftTLA
import SwiftTLAMacros

@TLAEffects
enum MeterEffect: Hashable, Sendable {
    case reading(value: Int)
}

@TLAModel
enum MeterAndLog {
    @TLAModel
    enum Meter {
        struct State { var sent = false }
        enum Action: String, CaseIterable, Sendable { case tick }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: MeterEffect.self) { state, effects in
                Do(Action.tick, when: !state.sent) {
                    state.sent.set(true)
                    effects.reading(value: 11)
                    effects.reading(value: 12)
                }
            }
        }
    }

    @TLAModel
    enum Log {
        struct State {
            var previous: Int = 0
            var last: Int = 0
        }

        enum Action: Hashable, Sendable { case record(value: Int) }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self) { state in
                let store = Macro { (previous: MacroParameter<Int>, incoming: MacroParameter<Int>) in
                    state.previous.set(previous.expr)
                    state.last.set(incoming.expr)
                }
                Do(Action.Label.record, over: IntRange(1, through: 12)) { value in
                    store(state.last, value)
                }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Meter.self, Log.self) { meter, log, link in
            Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
        }
    }
}

@MainActor
public func recordMeterReadings() throws -> (delivered: (previous: Int, last: Int), external: (previous: Int, last: Int)) {
    var pair = try MeterAndLog.Machine.makeMachine()
    try pair.send(.meter(.tick))
    let delivered = pair.state.log

    try pair.send(.log(.record(value: 5)))
    let external = pair.state.log
    return ((delivered.previous, delivered.last), (external.previous, external.last))
}

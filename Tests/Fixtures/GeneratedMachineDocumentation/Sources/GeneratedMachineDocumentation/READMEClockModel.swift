import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct ClockModel: Sendable {
    public struct State {
        public var hour: Int
        public var minute: Int
        public var second: Int
    }

    public enum Action: String, CaseIterable, Sendable {
        case tick
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Clock",
              initially: .init(hour: 0...23, minute: 0...59, second: 0...59)) { state in
            Algorithm("clock", label: "Clock") {
                Loop(Action.tick) {
                    Either {
                        When(state.second < 59) {
                            state.second += 1
                        }
                        When(state.second == 59, state.minute < 59) {
                            state.second.set(0)
                            state.minute += 1
                        }
                        When(state.second == 59, state.minute == 59, state.hour < 23) {
                            state.second.set(0)
                            state.minute.set(0)
                            state.hour += 1
                        }
                        When(state.second == 59, state.minute == 59, state.hour == 23) {
                            state.second.set(0)
                            state.minute.set(0)
                            state.hour.set(0)
                        }
                    }
                }
            }

            let validTime = Invariant {
                (0...23).contains(state.hour)
                (0...59).contains(state.minute)
                (0...59).contains(state.second)
            }

            let midnightRollover = Expect(
                sending: .tick,
                from: .init(hour: 23, minute: 59, second: 59),
                toProduce: .init(hour: 0, minute: 0, second: 0)
            )
            Validation("clockCorrectness") {}.checking(only: [validTime, midnightRollover])

            Validation("clockSafety") {}
                .checking(only: [validTime])
        }
    }
}

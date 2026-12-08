import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel
public enum ClockModel {
    public struct State {
        public var hour: Int
        public var minute: Int
        public var second: Int

        public static var initial: Self { .init(hour: 0, minute: 0, second: 0) }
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

            Invariant("validTime") {
                (0...23).contains(state.hour)
                (0...59).contains(state.minute)
                (0...59).contains(state.second)
            }
        }
    }
}

public enum ClockChecks {
    public static let clockSafety = ClockModel.Machine.ValidationScenario.run(
        "clockSafety", checking: [.validTime]
    )
    public static let midnightRollover = ClockModel.Machine.Expect(
        "midnightRollover", sending: .tick,
        from: .init(hour: 23, minute: 59, second: 59),
        toProduce: .init(hour: 0, minute: 0, second: 0)
    )
    public static let clockCorrectness = ClockModel.Machine.ValidationScenario.run(
        "clockCorrectness", checking: [.validTime], expectations: [midnightRollover]
    )
}

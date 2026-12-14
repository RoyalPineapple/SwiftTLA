import Testing

/// A comparison with the largest integer compiles and keeps its meaning.
struct IntegerBoundComparisonTests {
    /// Swift decides `x <= 9223372036854775807` at compile time and reports the dead branch,
    /// which is an error when warnings are errors. The emitter writes the bound through an
    /// opaque function instead.
    @Test("A model that compares a field with Int.max compiles without warnings and runs")
    func comparisonWithTheLargestIntegerCompilesAndRuns() throws {
        let result = try runExternalGeneratedConsumer(#"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum BoundComparisonModel {
            struct State { var value: Int = 3 }
            enum Action: String, CaseIterable, Sendable { case tick }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Algorithm("program") {
                        Loop(Action.tick) {
                            Either {
                                When(state.value <= 9223372036854775807, state.value < 5) {
                                    state.value += 1
                                }
                                When(state.value > 9223372036854775807) {
                                    state.value.set(0)
                                }
                            }
                        }
                    }
                }
            }
        }

        @main
        struct BoundComparisonCheck {
            static func main() throws {
                var machine = try BoundComparisonModel.Machine.makeMachine()
                try machine.send(.tick)
                precondition(machine.state.value == 4)
                print("BOUND 4")
            }
        }
        """#)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("BOUND 4"))
    }
}

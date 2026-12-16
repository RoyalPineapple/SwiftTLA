import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Counts how often each value of `input` occurs, one element a step. Each `tally` adds one to the
/// count of the next value before a guard and the branches, and both read the element it wrote.
/// A count above `limit` disables the step; a repeat that reaches a count of three divides by zero.
/// Either way the step leaves every variable as it was.
@TLAModel(.fixture)
enum ElementWriteBeforeBranch {
    @_FixtureConfiguration struct Configuration: Sendable {
        /// The values are `1` through `width`.
        let width: Int
        let input: [Int]
        let limit: Int
    }

    @_FixtureState struct State {
        var counts: [Int]
        var position: Int = 0
        /// How many values were seen for the first time.
        var firsts: Int = 0
        /// How many values were seen again.
        var repeats: Int = 0
        /// Twelve divided by three minus the count of the last repeated value, after it was counted.
        var last: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case tally
        case finish
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "ElementWriteBeforeBranch") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                counts: .value(SequenceMapping(length: config.width) { _ in 0 }))

            Assume(
                config.width >= 0
                    && IntRange(1, through: config.input.count).allSatisfy { position in
                        config.input[position] >= 1 && config.input[position] <= config.width
                    }
            )

            Algorithm("ElementWriteBeforeBranch", fairness: .weak) {
                While(Action.tally, state.position < config.input.count) {
                    state.position += 1
                    state.counts[config.input[state.position]] += 1
                    Guard(state.counts[config.input[state.position]] <= config.limit)
                    If(state.counts[config.input[state.position]] == 1) {
                        state.firsts += 1
                    } else: {
                        state.repeats += 1
                        state.last.set(12 / (3 - state.counts[config.input[state.position]]))
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
            }
        }
    }
}

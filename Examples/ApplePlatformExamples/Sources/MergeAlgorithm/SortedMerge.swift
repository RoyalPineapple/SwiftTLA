import SwiftTLA
import SwiftTLAMacros

/// Merges two sorted lists of integers into one sorted list that holds each value once.
///
/// The inputs come from the configuration and never change. `leftTaken` and `rightTaken` count the
/// elements already consumed from each input. `pick` consumes the smaller next element into
/// `candidate`. `append` adds the candidate to `merged` when it differs from the last merged value,
/// which drops a value repeated inside one input as well as a value both inputs hold.
///
/// DSL sequence indices start at one, so the next unread element of `left` is `left[leftTaken + 1]`.
@TLAModel
public enum SortedMerge {
    public struct Configuration: Sendable {
        public let left: [Int]
        public let right: [Int]
    }

    public struct State {
        public var leftTaken = 0
        public var rightTaken = 0
        public var candidate = 0
        public var merged: [Int] = [Int]()
    }

    public enum Action: String, CaseIterable, Sendable {
        case pick
        case finish
        case append
        case Terminating
    }

    public static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            // Each input is in nondecreasing order. An input may repeat a value.
            Assume(
                IntRange(1, through: config.left.count - 1).allSatisfy { index in
                    config.left[index] <= config.left[index + 1]
                }
                && IntRange(1, through: config.right.count - 1).allSatisfy { index in
                    config.right[index] <= config.right[index + 1]
                }
            )

            Algorithm("SortedMerge", fairness: .weak) {
                While(Action.pick, state.leftTaken < config.left.count || state.rightTaken < config.right.count) {
                    If(state.rightTaken == config.right.count) {
                        state.candidate.set(config.left[state.leftTaken + 1])
                        state.leftTaken += 1
                    }.ElseIf(state.leftTaken == config.left.count) {
                        state.candidate.set(config.right[state.rightTaken + 1])
                        state.rightTaken += 1
                    }.ElseIf(config.left[state.leftTaken + 1] <= config.right[state.rightTaken + 1]) {
                        state.candidate.set(config.left[state.leftTaken + 1])
                        state.leftTaken += 1
                    } else: {
                        state.candidate.set(config.right[state.rightTaken + 1])
                        state.rightTaken += 1
                    }
                    // A candidate equal to the last merged value is dropped: the loop picks again.
                    If(state.merged.isEmpty) {
                        Goto(Action.append)
                    }.ElseIf(state.merged[state.merged.count] != state.candidate) {
                        Goto(Action.append)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                // The append is a step of its own, with no condition, so the machine appends in place.
                Do(Action.append) {
                    state.merged.append(state.candidate)
                    Goto(Action.pick)
                }

                Invariant("cursorsStayInRange") {
                    state.leftTaken >= 0 && state.leftTaken <= config.left.count
                        && state.rightTaken >= 0 && state.rightTaken <= config.right.count
                        && state.merged.count <= state.leftTaken + state.rightTaken
                }
                // Each value is less than the next one: the output is sorted and has no duplicates.
                Invariant("mergedIsStrictlyIncreasing") {
                    IntRange(1, through: state.merged.count - 1).allSatisfy { index in
                        state.merged[index] < state.merged[index + 1]
                    }
                }
                Invariant("mergedHoldsOnlyInputValues") {
                    IntRange(1, through: state.merged.count).allSatisfy { index in
                        config.left.contains(state.merged[index]) || config.right.contains(state.merged[index])
                    }
                }
                Invariant("finishedMergeHoldsEveryInputValue") {
                    !Finished() || (
                        IntRange(1, through: config.left.count).allSatisfy { index in
                            state.merged.contains(config.left[index])
                        }
                        && IntRange(1, through: config.right.count).allSatisfy { index in
                            state.merged.contains(config.right[index])
                        }
                    )
                }
                Eventually("terminates", Finished())
            }
        }
    }
}

extension SortedMerge.Configuration {
    /// A step limit no run reaches: one `pick` and at most one `append` for each input element, the
    /// `pick` that leaves the loop, and `finish`.
    public var stepBound: Int { 2 * (left.count + right.count) + 2 }
}

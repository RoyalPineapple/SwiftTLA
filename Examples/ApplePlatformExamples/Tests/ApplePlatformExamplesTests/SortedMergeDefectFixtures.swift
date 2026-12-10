import SwiftTLA
import SwiftTLAMacros

/// `SortedMerge` with one defect: the loop stops when either input is used up, so the rest of the
/// other input is lost. It differs from the model in the loop condition only (`&&` for `||`).
@TLAModel
enum TailDroppingMerge {
    struct Configuration: Sendable {
        let left: [Int]
        let right: [Int]
    }

    struct State {
        var leftTaken = 0
        var rightTaken = 0
        var candidate = 0
        var merged: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
        case finish
        case append
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Algorithm("TailDroppingMerge", fairness: .weak) {
                While(Action.pick, state.leftTaken < config.left.count && state.rightTaken < config.right.count) {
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
                    If(state.merged.isEmpty) {
                        Goto(Action.append)
                    }.ElseIf(state.merged[state.merged.count] != state.candidate) {
                        Goto(Action.append)
                    }
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.append) {
                    state.merged.append(state.candidate)
                    Goto(Action.pick)
                }

                Invariant("mergedIsStrictlyIncreasing") {
                    IntRange(1, through: state.merged.count - 1).allSatisfy { index in
                        state.merged[index] < state.merged[index + 1]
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
            }
        }
    }
}

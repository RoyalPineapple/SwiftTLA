import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum UnboundedSequenceModel: Sendable {
    struct State {
        var sequence: [Int]
    }

    enum Action: String, CaseIterable, Sendable {
        case append
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "UnboundedSequence") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                sequence: .oneOf(Sequences(of: Set<Int>([1, 2]))))
            let unboundedSequence = Algorithm(label: "UnboundedSequence") {

                Invariant("Elements") { Sequences(of: Set<Int>([1, 2])).contains(state.sequence) }
                Do(Action.append) {
                    Assign(state.sequence, to: state.sequence.appending(1))
                }
            }
            unboundedSequence
        }
    }
}

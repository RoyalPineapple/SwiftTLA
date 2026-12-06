import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SetStepMachine {
    enum Step: String, CaseIterable { case add, remove }

    static var spec: TLASpec {
        #spec("SetStepMachine") { scope in
            let seen = scope.sharedVar(initial: Set<Int>())
            Do(Step.add) { Assign(seen, to: seen.inserting(1)) }
            Do(Step.remove) {
                Guard(seen.contains(1))
                Assign(seen, to: seen.removing(1))
            }
            Invariant("bounded") { seen.isEmpty || seen.contains(1) }
        }
    }
}

@TLAModel
struct ArrayStepMachine {
    enum Step: String, CaseIterable { case append }

    static var spec: TLASpec {
        #spec("ArrayStepMachine") { scope in
            let values = scope.sharedVar(initial: [Int]())
            Do(Step.append) {
                Guard(values.count < 2)
                Assign(values, to: values.appending(1))
            }
            Invariant("bounded") { values.count <= 2 }
        }
    }
}

@TLAModel
struct SequenceConcatenationMachine {
    enum Step: String, CaseIterable { case combine }

    static var spec: TLASpec {
        #spec("SequenceConcatenationMachine") { scope in
            let front = scope.sharedVar(initial: [Int]([1]))
            let back = scope.sharedVar(initial: [Int]([2, 2]))
            Do(Step.combine) {
                Guard(front.count == 1)
                Assign(front, to: front.concatenating(back))
            }
            Invariant("bounded") { front.count <= 3 && back.count == 2 }
        }
    }
}

@TLAModel
struct FallibleSequenceConcatenationMachine {
    enum Step: String, CaseIterable { case combine }

    static var spec: TLASpec {
        #spec("FallibleSequenceConcatenationMachine") { scope in
            let front = scope.sharedVar(initial: [Int]([1]))
            let back = scope.sharedVar(initial: [Int]([2, 2]))
            let frontLength = scope.sharedVar(initiallyIn: 1...2)
            let backLength = scope.sharedVar(initiallyIn: 2...3)
            Do(Step.combine) {
                Assign(front, to: front.prefix(length: frontLength)
                    .concatenating(back.prefix(length: backLength)))
            }
        }
    }
}

@TLAModel
struct FallibleSequenceAppendMachine {
    enum Step: String, CaseIterable { case append }

    static var spec: TLASpec {
        #spec("FallibleSequenceAppendMachine") { scope in
            let values = scope.sharedVar(initial: [Int]([1]))
            let length = scope.sharedVar(initiallyIn: 1...2)
            Do(Step.append) {
                Assign(values, to: values.prefix(length: length).appending(3))
            }
        }
    }
}

@TLAModel
struct FallibleSequenceLengthMachine {
    enum Step: String, CaseIterable { case measure }

    static var spec: TLASpec {
        #spec("FallibleSequenceLengthMachine") { scope in
            let values = scope.sharedVar(initial: [Int]([1]))
            let length = scope.sharedVar(initiallyIn: 1...2)
            let result = scope.sharedVar(initial: 0)
            Do(Step.measure) {
                Assign(result, to: values.prefix(length: length).count)
            }
        }
    }
}

@TLAModel
struct FallibleSequenceHeadMachine {
    enum Step: String, CaseIterable { case readHead }

    static var spec: TLASpec {
        #spec("FallibleSequenceHeadMachine") { scope in
            let values = scope.sharedVar(initial: [Int]([1]))
            let length = scope.sharedVar(initiallyIn: 0...2)
            let result = scope.sharedVar(initial: 0)
            Do(Step.readHead) {
                Assign(result, to: values.prefix(length: length).head())
            }
        }
    }
}

@TLAModel
struct FiniteInitialStepMachine {
    enum Step: String, CaseIterable { case prepare }

    static var spec: TLASpec {
        #spec("FiniteInitialStepMachine") { scope in
            let phase = scope.sharedVar(initiallyIn: Set<Int>([1, 2]))
            Do(Step.prepare) {
                Guard(phase == 1)
                Assign(phase, to: 2)
            }
            Invariant("knownPhase") { phase == 1 || phase == 2 }
        }
    }
}

@TLAModel
struct OrderedCollectionCommitFailure {
    enum Step: String, CaseIterable { case advance, replace }
    static var spec: TLASpec {
        #spec("OrderedCollectionCommitFailure") { scope in
            let start = scope.parameter(as: Int.self, in: 0...1)
            let queue = scope.sharedVar(initial: [Int]([3, 5]))
            let entries = scope.sharedVar(initial: [0: 11, 1: 13])
            let divisor = scope.sharedVar(initial: start)
            let number = scope.sharedVar(initial: Int.max)
            Do(Step.advance) {
                queue.set(queue.appending(1))
                divisor.set(1 / divisor)
                number.set(number + 1)
            }
            Do(Step.replace) {
                entries[0].set(99)
                divisor.set(1 / divisor)
                number.set(number + 1)
            }
        }
    }
}

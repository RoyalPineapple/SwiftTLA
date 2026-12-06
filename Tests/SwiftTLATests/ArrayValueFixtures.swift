import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ArrayValueMachine {
    enum Choice: String, CaseIterable, FiniteTLAValueDomain {
        case one, two
        static let finiteValues = allCases
        static var defaultValue: Self { .one }
        var tlaValue: TLAValue { .constant(rawValue) }
    }
    enum Step: String, CaseIterable { case adopt, remove, select }

    static var spec: TLASpec {
        #spec("ArrayValueMachine") { scope in
            let input = scope.parameter(as: [Int].self,
                in: Set<[Int]>([[Int](), [Int]([2, 1, 2])]))
            let row = scope.sharedVar(initial: [Int]())
            let choices = scope.sharedVar(initial: Array<Choice>([.one, .two, .one]))
            Do(Step.adopt) { Assign(row, to: input.appending(3)) }
            Do(Step.remove) {
                Guard(row.count > 0)
                Assign(row, to: row.removing(at: 1.expr))
            }
            Do(Step.select) { Assign(row, to: row.selecting { element in element != 2 }) }
            Invariant("Shape") { row.count <= 4 && choices.count == 3 && choices[1.expr] == Choice.one }
            let empty = Validation(label: "Empty") { Bind(input, to: Array<Int>([])) }
            empty
            let repeated = Validation(label: "Repeated") { Bind(input, to: Array<Int>([2, 1, 2])) }
            repeated
        }
    }
}

@TLAModel
struct ArrayAppendReadMachine {
    enum Step: String, CaseIterable { case push, pop }

    static var spec: TLASpec {
        #spec("ArrayAppendReadMachine") { scope in
            let sequence = scope.sharedVar(initial: [Int]())
            let result = scope.sharedVar(initial: 0)
            Do(Step.push) {
                Guard(sequence.count == 0)
                Assign(sequence, to: sequence.appending(42))
            }
            Do(Step.pop) {
                Guard(sequence.count > 0)
                Assign(result, to: sequence[1.expr])
            }
        }
    }
}

@TLAModel
struct ArrayReadOutsideDomainMachine {
    enum Step: String, CaseIterable { case read }

    static var spec: TLASpec {
        #spec("ArrayReadOutsideDomainMachine") { scope in
            let sequence = scope.sharedVar(initial: [Int]())
            let result = scope.sharedVar(initial: 0)
            Do(Step.read) { Assign(result, to: sequence[1.expr]) }
        }
    }
}

@TLAModel
struct SequenceEditBoundsMachine {
    enum Step: String, CaseIterable { case remove, prefix }

    static var spec: TLASpec {
        #spec("SequenceEditBoundsMachine") { scope in
            let row = scope.sharedVar(initial: Array<Int>([4, 5]))
            let position = scope.sharedVar(initiallyIn: 2...3)
            Do(Step.remove) { Assign(row, to: row.removing(at: position)) }
            Do(Step.prefix) { Assign(row, to: row.prefix(length: position)) }
        }
    }
}

@TLAModel
struct EmptySequenceReadMachine {
    enum Step: String, CaseIterable { case readHead, readTail }

    static var spec: TLASpec {
        #spec("EmptySequenceReadMachine") { scope in
            let sequence = scope.sharedVar(initial: [Int]())
            let head = scope.sharedVar(initial: 0)
            let tail = scope.sharedVar(initial: [Int]())
            Do(Step.readHead) { Assign(head, to: sequence.head()) }
            Do(Step.readTail) { Assign(tail, to: sequence.tail()) }
        }
    }
}

@TLAModel
struct ArrayPredicateSearchMachine {
    enum Step: String, CaseIterable { case search, filter, map }

    static var spec: TLASpec {
        #spec("ArrayPredicateSearchMachine") { scope in
            let input = scope.parameter(as: [Int].self, in: Sequences(of: IntRange(-1, through: 3)))
            let values = scope.sharedVar(initial: input)
            let found = scope.sharedVar(initial: false)
            let kept = scope.sharedVar(initial: [Int]())
            let matches = scope.sharedVar(initial: [Bool]())
            Do(Step.filter) {
                kept.set(values.filter { divisor in 1 % divisor == 0 })
            }
            Do(Step.map) {
                matches.set(values.filter { $0 != 2 }.map { 1 % $0 == 0 })
            }
            Do(Step.search) {
                found.set(values.contains(where: { 1 % $0 == 0 }))
            }
        }
    }
}

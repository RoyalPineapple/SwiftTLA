enum NestedFieldIdentityProbeFixtures {
    static let signedName = "SignedNestedIdentity"
    static let wideName = "WideNestedIdentity"

    static let signedModel = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct SignedNestedIdentity {
            var x: Int = 6
            var y: Int = anyOf(Swift.Set<Int>([2, 5]))
            var delta: Int = 3
            var divisor: Int = 3
            var zero: Int = 0
            var unread: Int = 17
            var sum: Int = 0
            var product: Int = 0
            var quotient: Int = 0
            var remainder: Int = 0
            var ready: Bool = true
            var decoy: Bool = false
            var lt: Bool = true
            var le: Bool = false
            var gt: Bool = false
            var ge: Bool = false
            var eq: Bool = false
            var ne: Bool = true
            var inverted: Bool = false
            var either: Bool = false
            var both: Bool = true

            @Action("combine") mutating func combine() throws {
                try require(ready)
                x = x - 1
                sum = (x + delta) + (y + 1)
                product = -(sum * y)
                quotient = product / divisor
                remainder = product % divisor
                ready = false
            }

            @Action("compare") mutating func compare() throws {
                try require(ready)
                lt = (x + y) < (y + delta)
                le = x <= (y + 1)
                gt = (x + delta) > y
                ge = (y + 2) >= x
                eq = (x - delta) == 3
                ne = (x - delta) != 3
                inverted = !le
                ready = false
            }

            @Action("lazy") mutating func lazy() throws {
                try require(ready)
                either = ready || ((x / zero) > 0)
                both = decoy && ((x / zero) > 0)
                ready = false
            }

            @Action("division") mutating func division() throws {
                try require(ready)
                unread = 29
                x = x + 1
                sum = (x + 1) + (y / zero)
            }
        }
        """#

    static let wideModel = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct WideNestedIdentity {
            var x: Int = 6
            var y: Int = anyOf(Swift.Set<Int>([2, 5]))
            var unread: Int = 17
            var maximum: Int = 9_223_372_036_854_775_807
            var sum: Int = 0
            var ready: Bool = true
            var decoy: Bool = false
            var either: Bool = false
            var both: Bool = true

            @Action("lazy") mutating func lazy() throws {
                try require(ready)
                either = ready || ((maximum + 1) > 0)
                both = decoy && ((maximum + 1) > 0)
                ready = false
            }

            @Action("overflow") mutating func overflow() throws {
                try require(ready)
                unread = 23
                x = 9_223_372_036_854_775_807
                sum = (x + 1) + (x * y)
            }

            @Action("lazyOverflow") mutating func lazyOverflow() throws {
                try require(ready)
                unread = 23
                x = 9_223_372_036_854_775_807
                either = decoy || ((x + 1) > 0)
            }
        }
        """#

    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                try signed()
                try wide()
            }

            static func signed() throws {
                let starts = try SignedNestedIdentity.Machine.initialMachines()
                precondition(starts.map(\.state.y).sorted() == [2, 5])
                for entry in starts {
                    let y = entry.state.y
                    let initial = SignedNestedIdentity.State(x: 6, y: y, delta: 3, divisor: 3, zero: 0,
                        unread: 17, sum: 0, product: 0, quotient: 0, remainder: 0, ready: true, decoy: false,
                        lt: true, le: false, gt: false, ge: false, eq: false, ne: true, inverted: false,
                        either: false, both: true)
                    precondition(entry.state == initial)
                    var arithmetic = initial
                    arithmetic.x = 5
                    arithmetic.sum = y == 2 ? 11 : 14
                    arithmetic.product = y == 2 ? -22 : -70
                    arithmetic.quotient = y == 2 ? -7 : -23
                    arithmetic.remainder = -1
                    arithmetic.ready = false
                    var comparisons = initial
                    comparisons.lt = false
                    comparisons.le = y == 5
                    comparisons.gt = true
                    comparisons.ge = y == 5
                    comparisons.eq = true
                    comparisons.ne = false
                    comparisons.inverted = y == 2
                    comparisons.ready = false
                    var booleans = initial
                    booleans.either = true
                    booleans.both = false
                    booleans.ready = false
                    let events = try compare(entry, expected: [.combine: arithmetic, .compare: comparisons, .lazy: booleans],
                                             failures: [.division: .divisionByZero], state: { $0.state })
                    precondition(events.isEmpty)
                }
                print("signed: two starts, six commits, two reached divisions by zero")
            }

            static func wide() throws {
                let starts = try WideNestedIdentity.Machine.initialMachines()
                precondition(starts.map(\.state.y).sorted() == [2, 5])
                for entry in starts {
                    let initial = WideNestedIdentity.State(x: 6, y: entry.state.y, unread: 17, maximum: Int.max,
                        sum: 0, ready: true, decoy: false, either: false, both: true)
                    precondition(entry.state == initial)
                    var booleans = initial
                    booleans.either = true
                    booleans.both = false
                    booleans.ready = false
                    let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
                    let events = try compare(entry, expected: [.lazy: booleans],
                                             failures: [.overflow: overflow, .lazyOverflow: overflow], state: { $0.state })
                    precondition(events.count == 2 && Set(events.map(\.actionOrdinal)) == [1, 2])
                    for event in events {
                        precondition(event.assignmentOrdinal == 3 && event.preceding == [23, Int.max] && event.reason == overflow)
                    }
                }
                print("wide: two starts, two commits, four first overflows with both preceding bindings")
            }

            static func compare<Machine: PublicDispatchMachine, State: Equatable>(
                _ entry: Machine, expected: [Machine.Action: State], failures: [Machine.Action: NativeMachineEvaluationError],
                state: (Machine) -> State
            ) throws -> [NativeOrderedIntAssignmentFailure] {
                let before = entry.snapshot
                var context = CheckingContext(registers: try entry.initialCheckingRegisters())
                context.startRecordingOrderedIntAssignmentFailures()
                var observed: [Machine.Action: [Machine.Snapshot]] = [:]
                var errors: [Machine.Action: [NativeMachineEvaluationError]] = [:]
                let found = try entry.visitValidationOutcomes(checking: &context) { label, next in
                    observed[label, default: []].append(next.snapshot)
                    return true
                } onEvaluationFailure: { label, reason in
                    errors[label, default: []].append(reason)
                    return true
                }
                precondition(found && Set(observed.keys) == Set(expected.keys))
                precondition(errors == failures.mapValues { [$0] })
                precondition(entry.snapshot == before)
                for (label, wanted) in failures {
                    var rejected = entry
                    do {
                        try rejected.send(label)
                        preconditionFailure("An action failure committed")
                    } catch let reason as NativeMachineEvaluationError {
                        precondition(reason == wanted)
                    }
                    precondition(rejected.snapshot == before)
                }
                for (label, wanted) in expected {
                    var sent = entry
                    try sent.send(label)
                    precondition(state(sent) == wanted && observed[label] == [sent.snapshot])
                    let successors = try sent.successors()
                    precondition(successors.isEmpty)
                }
                return context.orderedIntAssignmentFailures ?? []
            }
        }
        """#
}

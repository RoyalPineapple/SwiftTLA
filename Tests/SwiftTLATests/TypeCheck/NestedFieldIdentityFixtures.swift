enum NestedFieldIdentityFixtures {
    static let modelName = "NestedIdentity"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct NestedIdentity {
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

            @Action("overflow") mutating func overflow() throws {
                try require(ready)
                unread = 23
                x = 9_223_372_036_854_775_807
                sum = (x + 1) + (y / zero)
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
                typealias Model = NestedIdentity
                let starts = try Model.Machine.initialMachines()
                precondition(starts.map(\.state.y).sorted() == [2, 5])
                for entry in starts {
                    let before = entry.snapshot
                    let y = entry.state.y
                    let initial = Model.State(y: y)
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
                    var lazyBooleans = initial
                    lazyBooleans.either = true
                    lazyBooleans.both = false
                    lazyBooleans.ready = false
                    let expected: [Model.Action: Model.State] = [
                        .combine: arithmetic, .compare: comparisons, .lazy: lazyBooleans
                    ]
                    let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])

                    var context = CheckingContext(registers: try entry.initialCheckingRegisters())
                    context.startRecordingOrderedIntAssignmentFailures()
                    var destinations: [Model.Action: [Model.Machine.Snapshot]] = [:]
                    var failures: [Model.Action: [NativeMachineEvaluationError]] = [:]
                    let found = try entry.visitValidationOutcomes(checking: &context) { label, next in
                        destinations[label, default: []].append(next.snapshot)
                        return true
                    } onEvaluationFailure: { label, reason in
                        failures[label, default: []].append(reason)
                        return true
                    }
                    precondition(found && Set(destinations.keys) == Set(expected.keys))
                    precondition(failures == [.overflow: [overflow], .lazyOverflow: [overflow]])
                    let events = context.orderedIntAssignmentFailures ?? []
                    precondition(events.count == 2 && Set(events.map(\.actionOrdinal)).count == 2)
                    for event in events {
                        precondition(event.assignmentOrdinal == 3 && event.preceding == [23, Int.max] && event.reason == overflow)
                    }
                    precondition(entry.snapshot == before)

                    for label in [Model.Action.overflow, .lazyOverflow] {
                        var rejected = entry
                        do {
                            try rejected.send(label)
                            preconditionFailure("An overflowing nested operand committed")
                        } catch let reason as NativeMachineEvaluationError {
                            precondition(reason == overflow)
                        }
                        precondition(rejected.snapshot == before)
                    }
                    for (label, state) in expected {
                        var sent = entry
                        try sent.send(label)
                        precondition(sent.state == state && destinations[label] == [sent.snapshot])
                        let enabled = try sent.enabledActions()
                        precondition(enabled.isEmpty)
                    }
                }
                print("Nested operands matched two starts, six commits, and four first failures")
            }
        }
        """#
}

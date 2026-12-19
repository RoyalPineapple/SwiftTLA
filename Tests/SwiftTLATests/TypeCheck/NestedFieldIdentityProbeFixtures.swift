enum NestedFieldIdentityProbeFixtures {
    static let signedName = "SignedNestedIdentity"
    static let wideName = "WideNestedIdentity"

    static let signedModel = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct SignedNestedIdentity {
            private(set) var x: Int = 6
            private(set) var y: Int = #anyOf(Swift.Set<Int>([2, 5]))
            private(set) var delta: Int = 3
            private(set) var divisor: Int = 3
            private(set) var zero: Int = 0
            private(set) var unread: Int = 17
            private(set) var sum: Int = 0
            private(set) var product: Int = 0
            private(set) var quotient: Int = 0
            private(set) var remainder: Int = 0
            private(set) var ready: Bool = true
            private(set) var decoy: Bool = false
            private(set) var lt: Bool = true
            private(set) var le: Bool = false
            private(set) var gt: Bool = false
            private(set) var ge: Bool = false
            private(set) var eq: Bool = false
            private(set) var ne: Bool = true
            private(set) var inverted: Bool = false
            private(set) var either: Bool = false
            private(set) var both: Bool = true

            @Action mutating func combine() throws {
                try #when(ready)
                x = x - 1
                sum = (x + delta) + (y + 1)
                product = -(sum * y)
                quotient = product / divisor
                remainder = product % divisor
                ready = false
            }

            @Action mutating func compare() throws {
                try #when(ready)
                lt = (x + y) < (y + delta)
                le = x <= (y + 1)
                gt = (x + delta) > y
                ge = (y + 2) >= x
                eq = (x - delta) == 3
                ne = (x - delta) != 3
                inverted = !le
                ready = false
            }

            @Action mutating func lazy() throws {
                try #when(ready)
                either = ready || ((x / zero) > 0)
                both = decoy && ((x / zero) > 0)
                ready = false
            }

            @Action mutating func division() throws {
                try #when(ready)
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
            private(set) var x: Int = 6
            private(set) var y: Int = #anyOf(Swift.Set<Int>([2, 5]))
            private(set) var unread: Int = 17
            private(set) var maximum: Int = 9_223_372_036_854_775_807
            private(set) var sum: Int = 0
            private(set) var ready: Bool = true
            private(set) var decoy: Bool = false
            private(set) var either: Bool = false
            private(set) var both: Bool = true

            @Action mutating func lazy() throws {
                try #when(ready)
                either = ready || ((maximum + 1) > 0)
                both = decoy && ((maximum + 1) > 0)
                ready = false
            }

            @Action mutating func overflow() throws {
                try #when(ready)
                unread = 23
                x = 9_223_372_036_854_775_807
                sum = (x + 1) + (x * y)
            }

            @Action mutating func lazyOverflow() throws {
                try #when(ready)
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
                    try compare(entry, expected: [.combine: arithmetic, .compare: comparisons, .lazy: booleans], state: { $0.state })
                }
                print("signed: two starts, six commits")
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
                    try compare(entry, expected: [.lazy: booleans], state: { $0.state })
                }
                print("wide: two starts, two commits")
            }

            static func compare<Machine: PublicDispatchMachine, State: Equatable>(
                _ entry: Machine, expected: [Machine.Action: State], state: (Machine) -> State
            ) throws {
                for (label, wanted) in expected {
                    var context = CheckingContext(registers: try entry.initialCheckingRegisters())
                    let observed = try entry.successors(for: label, checking: &context).map(\.snapshot)
                    var sent = entry
                    try sent.send(label)
                    precondition(state(sent) == wanted && observed == [sent.snapshot])
                    let successors = try sent.successors()
                    precondition(successors.isEmpty)
                }
            }
        }
        """#
}

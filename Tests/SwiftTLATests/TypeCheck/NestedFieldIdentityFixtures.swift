enum NestedFieldIdentityFixtures {
    static let modelName = "NestedIdentity"

    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct NestedIdentity {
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

            @Action mutating func overflow() throws {
                try #when(ready)
                unread = 23
                x = 9_223_372_036_854_775_807
                sum = (x + 1) + (y / zero)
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
                typealias Model = NestedIdentity
                let starts = try Model.Machine.initialMachines()
                precondition(starts.map(\.state.y).sorted() == [2, 5])
                for entry in starts {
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
                    var destinations: [Model.Action: [Model.Machine.Snapshot]] = [:]
                    for label in expected.keys {
                        destinations[label] = try entry.successors(for: label).map(\.snapshot)
                    }
                    for (label, state) in expected {
                        var sent = entry
                        try sent.send(label)
                        precondition(sent.state == state && destinations[label] == [sent.snapshot])
                        let enabled = try sent.enabledActions()
                        precondition(enabled.isEmpty)
                    }
                }
                print("Nested operands matched two starts and six commits")
            }
        }
        """#
}

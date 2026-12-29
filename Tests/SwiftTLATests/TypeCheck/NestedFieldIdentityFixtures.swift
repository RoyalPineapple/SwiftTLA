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
                let starts = try Model.Subject.initialMachines()
                precondition(starts.map(\.y).sorted() == [2, 5])
                for entry in starts {
                    let y = entry.y
                    let initial = Model(y: y)
                    precondition(entry == initial)
                    let arithmetic = Model(x: 5, y: y, delta: 3, divisor: 3, zero: 0, unread: 17,
                        sum: y == 2 ? 11 : 14, product: y == 2 ? -22 : -70, quotient: y == 2 ? -7 : -23, remainder: -1,
                        ready: false, decoy: false, lt: true, le: false, gt: false, ge: false, eq: false, ne: true,
                        inverted: false, either: false, both: true)
                    let comparisons = Model(x: 6, y: y, delta: 3, divisor: 3, zero: 0, unread: 17,
                        sum: 0, product: 0, quotient: 0, remainder: 0, ready: false, decoy: false, lt: false, le: y == 5,
                        gt: true, ge: y == 5, eq: true, ne: false, inverted: y == 2, either: false, both: true)
                    let lazyBooleans = Model(x: 6, y: y, delta: 3, divisor: 3, zero: 0, unread: 17,
                        sum: 0, product: 0, quotient: 0, remainder: 0, ready: false, decoy: false, lt: true, le: false,
                        gt: false, ge: false, eq: false, ne: true, inverted: false, either: true, both: false)
                    let expected: [Model.Action: Model] = [
                        .combine: arithmetic, .compare: comparisons, .lazy: lazyBooleans
                    ]
                    var destinations: [Model.Action: [Model.Subject.Identity]] = [:]
                    for label in expected.keys {
                        destinations[label] = try entry.successors(for: label).map(\.snapshot)
                    }
                    for (label, state) in expected {
                        var sent = entry
                        try sent.send(label)
                        precondition(sent == state && destinations[label] == [sent.snapshot])
                        let enabled = try sent.enabledActions()
                        precondition(enabled.isEmpty)
                    }
                }
                print("Nested operands matched two starts and six commits")
            }
        }
        """#
}

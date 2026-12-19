@testable import SwiftTLA
import Testing

struct FormalOrderKeyTests {
    @Test("A key puts two formal values in the order the values have")
    func keysCompareAsTheirValues() {
        let leaves: [TLAValue] = [.int(-1), .int(0), .int(2), .bool(false), .bool(true), .string(""), .string("a"),
                                  .string("ab"), .constant("a"), .constant("b")]
        var values = leaves
        // Two rounds of nesting give sets of sets, functions over tuples and records of sets.
        for _ in 0..<2 {
            let seeds = Array(values.prefix(14))
            var next: [TLAValue] = [.set([]), .tuple([]), .function([:])]
            for (index, first) in seeds.enumerated() {
                let second = seeds[(index + 3) % seeds.count]
                let third = seeds[(index + 5) % seeds.count]
                next.append(.set([first]))
                next.append(.set([first, second]))
                next.append(.set([first, second, third]))
                next.append(.tuple([first]))
                next.append(.tuple([first, second]))
                next.append(.tuple([second, first]))
                next.append(.record(TLARecord([.init("a", first)])))
                next.append(.record(TLARecord([.init("a", first), .init("b", second)])))
                next.append(.record(TLARecord([.init("b", first)])))
                next.append(.function([first: second]))
                next.append(.function([first: second, second: third]))
                next.append(.function([first: third]))
            }
            values = leaves + next
        }
        let keys = values.map(_FormalOrderKey.init)
        for left in values.indices {
            for right in values.indices {
                #expect(keys[left].precedes(keys[right]) == (values[left] < values[right]),
                        "\(values[left]) and \(values[right])")
            }
        }
    }

    @Test("A set or an array builds the key of its formal value from its members")
    func collectionsBuildTheKeyOfTheirFormalValue() {
        let sets: [Set<[Int]>] = [[], [[]], [[1, 2], [2, 1]], [[3], [1, 2, 3], []]]
        let nested: [Set<Set<String>>] = [[], [[]], [["b", "a"], ["a"]], [["a", "c"], ["b"], []]]
        let rows: [[Set<Int>]] = [[], [[]], [[2, 1], []], [[], [1, 2]]]
        func agrees<Value: TLAValueType>(_ values: [Value]) {
            for left in values {
                for right in values {
                    #expect(_FormalOrderKey.of(left).precedes(.of(right)) == (left.tlaValue < right.tlaValue),
                            "\(left.tlaValue) and \(right.tlaValue)")
                }
            }
        }
        agrees(sets)
        agrees(nested)
        agrees(rows)
    }
}

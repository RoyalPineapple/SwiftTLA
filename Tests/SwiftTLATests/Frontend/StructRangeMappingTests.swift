import SwiftTLA
import Testing

@Suite("Swift range maps keep order and sets preserve only distinct mapped values")
struct StructRangeMappingTests {
    @Test("Closed and half-open ranges work at a nonzero offset, an empty range, and Int.min")
    func configuredRange() throws {
        for (start, end) in [(3, 7), (0, 0), (Int.min, Int.min + 1)] {
            var machine = try RangeMapping.Machine.makeMachine(configuration: .init(start: start, end: end))
            #expect(machine.state.closed == Array(start...end))
            #expect(machine.state.halfOpen == Array(start..<end))
            let image = Set((start...end).map { $0 % 2 })
            #expect(machine.state.image == image)
            #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            try machine.send(.refresh)
            #expect(machine.state.image == Set(image.map { $0 + 1 }))
        }
    }
}

extension StructRangeMappingTests {
    @Test("Array concatenation preserves repetitions and set images collapse duplicates", arguments: [0, 3])
    func images(count: Int) throws {
        var machine = try CollectionImages.Machine.makeMachine(configuration: .init(count: count))
        var expected = CollectionImages(count: count)
        #expect(machine.state.items == expected.items)
        #expect(machine.state.sums == expected.sums)
        try machine.send(.extend)
        expected.extend()
        #expect(machine.state.items == expected.items)
        #expect(machine.state.sums == expected.sums)
    }
}

extension StructRangeMappingTests {
    @Test("The filtered range starts at index zero and keeps the ascending offsets")
    func orderedFilter() throws {
        var machine = try FilteredOffsets.Machine.makeMachine()
        try machine.send(.select)
        #expect(machine.state.chosen == 48)
    }

    @Test("Set consumes the flattened image of an ordered range filter")
    func filteredSetImage() throws {
        var machine = try FilteredSetImages.Machine.makeMachine()
        try machine.send(.collect)
        #expect(machine.state.image == [0, 4, 5, 6, 7, 8, 9])
    }
}


extension StructRangeMappingTests {
    @Test("Generic recursive set images resolve nested collection shapes at specialization")
    func genericPermutationImage() throws {
        let cases: [(Set<Int>, Set<[Int]>)] = [
            ([], [[]]),
            ([7], [[7]]),
            ([2, 5, 7], [[2, 5, 7], [2, 7, 5], [5, 2, 7], [5, 7, 2], [7, 2, 5], [7, 5, 2]])
        ]
        for (members, expected) in cases {
            var machine = try GenericPermutationImage.Machine.makeMachine(configuration: .init(members: members))
            try machine.send(.collect)
            #expect(machine.state.orderings == expected)
        }
    }
}

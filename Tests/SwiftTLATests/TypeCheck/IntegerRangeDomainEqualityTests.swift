import Testing

struct IntegerRangeDomainEqualityTests {
    @Test("domain equality agrees with complete, sparse, and empty integer ranges")
    func agreesWithEnumeration() throws {
        let populations: [Set<Int>] = [[], [1, 2], [1, 3]]
        for members in populations {
            for (lower, upper) in [(1, 2), (2, 1), (1, 3), (-1, 1)] {
                let expected = members == (lower <= upper ? Set(lower...upper) : [])
                let model = IntegerRangeDomainEqualityModel(members: members, lower: lower, upper: upper)
                var machine = model
                try machine.send(.check)
                #expect(machine.result == expected)
                machine = model
                try machine.send(.reversed)
                #expect(machine.result == expected)
            }
        }
    }
}

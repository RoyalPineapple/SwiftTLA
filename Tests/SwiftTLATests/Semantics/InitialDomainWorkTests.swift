import Testing
@testable import SwiftTLA

/// A start runs the author's init once for each combination of its `#anyOf` choices. Each `#anyOf` builds its domain
/// only when no earlier run kept that choice's order, so listing the starts costs one build of each domain per
/// combination of the choices before it, not one per start. Game of Life's 65,536 starts once rebuilt and re-sorted
/// all 65,536 boards for every start.
struct InitialDomainWorkTests {
    /// Lists every start of an init that makes its choices with `make`, as the generated `_initialStates` does.
    private func starts<Start>(_ make: (_InitialChoices) throws -> Start) throws -> [Start] {
        var result: [Start] = []
        let choices = _InitialChoices(checking: true)
        repeat {
            choices.begin()
            result.append(try make(choices))
        } while choices.advance()
        return result
    }

    @Test("Listing the starts builds a domain that depends on no earlier choice once")
    func oneBuildForAnIndependentDomain() throws {
        var built = 0
        func domain() -> Set<Int> {
            built += 1
            return Set(0..<1_000)
        }
        let values = try starts { choices in
            try _anyOf(domain(), start: choices, selected: nil)
        }
        #expect(values.count == 1_000)
        #expect(Set(values) == Set(0..<1_000))
        #expect(built == 1)
    }

    @Test("A domain is built once for each combination of the choices before it")
    func oneBuildPerEarlierCombination() throws {
        var built = 0
        func inner(_ outer: Int) -> [Int] {
            built += 1
            return Array(0..<100).map { outer * 1_000 + $0 }
        }
        let values = try starts { choices in
            let outer = try _anyOf(Set(0..<10), start: choices, selected: nil)
            return try _anyOf(inner(outer), start: choices, selected: nil)
        }
        #expect(values.count == 1_000)
        #expect(built == 10)
    }

    @Test("A later domain that depends on an earlier choice gives every start, whether its size or its members change")
    func dependentDomainsGiveEveryStart() throws {
        struct Start: Hashable { let a, b, c, d, e: Int }
        let listed = try starts { choices in
            let a = try _anyOf(1...3, start: choices, selected: nil)
            let b = try _anyOf(0..<a, start: choices, selected: nil)
            let c = try _anyOf([0, 10], start: choices, selected: nil)
            let d = try _anyOf([c, c + 1], start: choices, selected: nil)
            let e = try _anyOf(Set([c + 5, c + 7]), start: choices, selected: nil)
            return Start(a: a, b: b, c: c, d: d, e: e)
        }
        // Derived by hand: a in 1...3 with b in 0..<a gives 6; c in {0, 10}, d in {c, c + 1}, e in {c + 5, c + 7}
        // gives 8; 48 in all.
        var expected = Set<Start>()
        for a in 1...3 {
            for b in 0..<a {
                for c in [0, 10] {
                    for d in [c, c + 1] {
                        for e in [c + 5, c + 7] { expected.insert(Start(a: a, b: b, c: c, d: d, e: e)) }
                    }
                }
            }
        }
        #expect(listed.count == 48)
        #expect(Set(listed) == expected)
    }
}

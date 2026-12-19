// The module checks identities about finite sets by evaluating assumptions.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpecifyingSystems/SimpleMath/SimpleMath.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("SimpleMath") @TLAModel
package struct SimpleMathModel {
    package enum Atom: CaseIterable {
        case a, b, c, d, e, f, g
    }

    /// A member of the upstream mixed set `{{a, b}, {d, e}} \cup {c}`: a set of atoms or an atom.
    enum Member: Hashable {
        case group(Set<Atom>)
        case atom(Atom)
    }

    package let a: Atom
    package let b: Atom
    package let c: Atom
    package let d: Atom
    package let e: Atom
    package let f: Atom
    package let g: Atom

    static let truth = Set([true, false])

    @Assumption var implicationTautology: Bool {
        Self.truth.allSatisfy { p in Self.truth.allSatisfy { q in (p ? q : true) == (!p || q) } }
    }

    @Assumption var implicationCounterexample: Bool {
        !Self.truth.allSatisfy { p in Self.truth.allSatisfy { q in (p || q) ? (p && q) : true } }
    }

    @Assumption var setIdentity: Bool { Set([1, 2, 2, 3, 3, 3]) == Set([3, 1, 1, 2]) }

    @Assumption var unionAndIntersection: Bool {
        Set([1, 2]).union([2, 3, 4]) == Set([5, 4, 3, 2, 1]).intersection([1, 2, 3, 4])
    }

    @Assumption var subset: Bool { Set([1, 3]).isSubset(of: [3, 2, 1]) }
    @Assumption var difference: Bool { Set([a, b, c]).subtracting([c]) == Set([a, b]) }

    @Assumption var mixedMembership: Bool {
        let ab = Set([a, b])
        let de = Set([d, e])
        let groups = Set(Set([ab, de]).map { group in Member.group(group) })
        let atoms = Set(Set([c]).map { atom in Member.atom(atom) })
        return groups.union(atoms).contains(Member.group(ab))
    }

    @Assumption var subsetIntersection: Bool {
        let someSets = Set.all(subsetsOf: [a, b, c, d, e])
        return someSets.allSatisfy { s in someSets.allSatisfy { t in
            s.isSubset(of: t) == (s == s.intersection(t))
        } }
    }
}

package enum SimpleMathChecks {
    package typealias Run = SimpleMathModel.ValidationScenario

    package static let published = Run(name: "Upstream",
        configuration: .init(a: .a, b: .b, c: .c, d: .d, e: .e, f: .f, g: .g))
    package static let repeatedAtom = Run(name: "RepeatedAtom",
        configuration: .init(a: .a, b: .a, c: .c, d: .d, e: .e, f: .f, g: .g))
}

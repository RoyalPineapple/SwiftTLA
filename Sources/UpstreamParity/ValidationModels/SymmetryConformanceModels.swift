import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "ModelCollection2")
package struct SymmetryConformanceScope2: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.all.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.all) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try require(chosen[member]! == 0)
        chosen[member] = 1
    }
}

@TLAModel(named: "ModelCollection3")
package struct SymmetryConformanceScope3: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.all.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.all) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try require(chosen[member]! == 0)
        chosen[member] = 1
    }
}

@TLAModel(named: "ModelCollection4")
package struct SymmetryConformanceScope4: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2, m3

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.all.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.all) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try require(chosen[member]! == 0)
        chosen[member] = 1
    }
}

@TLAModel(named: "ModelCollection5")
package struct SymmetryConformanceScope5: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2, m3, m4

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.all.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.all) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try require(chosen[member]! == 0)
        chosen[member] = 1
    }
}

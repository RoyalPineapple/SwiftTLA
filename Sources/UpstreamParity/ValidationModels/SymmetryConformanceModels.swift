import SwiftTLA
import SwiftTLAMacros

@TLAName("ModelCollection2") @TLAModel
package struct SymmetryConformanceScope2: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.allCases.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.allCases) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try #when(chosen[member]! == 0)
        chosen[member] = 1
    }
}

@TLAName("ModelCollection3") @TLAModel
package struct SymmetryConformanceScope3: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.allCases.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.allCases) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try #when(chosen[member]! == 0)
        chosen[member] = 1
    }
}

@TLAName("ModelCollection4") @TLAModel
package struct SymmetryConformanceScope4: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2, m3

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.allCases.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.allCases) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try #when(chosen[member]! == 0)
        chosen[member] = 1
    }
}

@TLAName("ModelCollection5") @TLAModel
package struct SymmetryConformanceScope5: Sendable {
    package enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m0, m1, m2, m3, m4

        package var tlaValue: TLAValue { .constant(rawValue) }

        package init?(formalValue: TLAValue) {
            guard case .constant(let value) = formalValue else { return nil }
            self.init(rawValue: value)
        }
    }

    private(set) package var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.allCases.map { member in (member, 0) })

    @TLAName("memberSymmetry") @Symmetry var population: Set<Member> { Set(Member.allCases) }

    @TLAName("Choose") @Action mutating func choose(member: Member) throws {
        try #when(chosen[member]! == 0)
        chosen[member] = 1
    }
}

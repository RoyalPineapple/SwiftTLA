import SwiftTLA
import SwiftTLAMacros

// Catalog SS8 (soundness/attack-safety/models/a5/Count.tla): a value the model never names but counts. The grill
// holds slips; the kitchen means to allow at most two kinds of filling at once but has an off-by-one (`<= 2`, not
// `< 2`). The claim names no filling. With two fillings ("one tracked + something else") it holds; with three it fails.
// Not a split case in SwiftTLA: a single model; the question is what the check says about other menus.

@TLAModel
struct ThreeFillingGrill {
    enum Filling: String, CaseIterable, Hashable, Sendable {
        case f1, f2, f3
    }

    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let filling: Filling
        let number: Int
    }

    private(set) var grill: Set<Slip> = []

    @Action mutating func accept(_ filling: Filling, @In(1...3) number: Int) throws {
        try #when(!grill.contains(Slip(filling: filling, number: number)) && grill.count < 3)
        try #when(kinds() <= 2 || grill.contains { slip in slip.filling == filling })
        grill.insert(Slip(filling: filling, number: number))
    }

    @Action mutating func serve(_ filling: Filling, @In(1...3) number: Int) throws {
        try #when(grill.contains(Slip(filling: filling, number: number)))
        grill.remove(Slip(filling: filling, number: number))
    }

    private func kinds() -> Int {
        Filling.allCases.filter { kind in grill.contains { slip in slip.filling == kind } }.count
    }

    @Invariant var atMostTwoKinds: Bool { kinds() <= 2 }
}

@TLAModel
struct TwoFillingGrill {
    enum Filling: String, CaseIterable, Hashable, Sendable {
        case t, other
    }

    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let filling: Filling
        let number: Int
    }

    private(set) var grill: Set<Slip> = []

    @Action mutating func accept(_ filling: Filling, @In(1...3) number: Int) throws {
        try #when(!grill.contains(Slip(filling: filling, number: number)) && grill.count < 3)
        try #when(kinds() <= 2 || grill.contains { slip in slip.filling == filling })
        grill.insert(Slip(filling: filling, number: number))
    }

    @Action mutating func serve(_ filling: Filling, @In(1...3) number: Int) throws {
        try #when(grill.contains(Slip(filling: filling, number: number)))
        grill.remove(Slip(filling: filling, number: number))
    }

    private func kinds() -> Int {
        Filling.allCases.filter { kind in grill.contains { slip in slip.filling == kind } }.count
    }

    @Invariant var atMostTwoKinds: Bool { kinds() <= 2 }
}

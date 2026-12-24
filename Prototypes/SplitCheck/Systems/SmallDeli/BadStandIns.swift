import SwiftTLA
import SwiftTLAMacros
import SplitShared

/// A planted bad stand-in for P1: the kitchen's stand-in, but it eighty-sixes every order. The real kitchen takes an
/// order while it has stock, so P1 must fail.
@TLAModel
struct KitchenSorryStandIn {
    @Outputs
    enum Call: Hashable, Sendable {
        case taken(number: Buzzer)
        case eightySixed(number: Buzzer, item: MenuItem)
        case ready(number: Buzzer, ordered: MenuItem, made: MenuItem)
    }

    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    enum Grill: Hashable, Sendable {
        case empty
        case cooking(slip: Slip)
    }

    private(set) var rail: [Slip] = []
    private(set) var grill: Grill = .empty

    @Action mutating func accept(number: Buzzer, item: MenuItem) throws {
        try #when(!rail.contains { slip in slip.number == number })
        outputs.eightySixed(number: number, item: item)
    }

    @Process private static func cook() async throws {
        while true {
            try await prepare()
            try await call()
        }
    }

    @Step private mutating func prepare() throws {
        try #when(!rail.isEmpty)
        grill = .cooking(slip: rail[0])
    }

    @Step private mutating func call() {
        switch grill {
        case .cooking(let slip):
            rail = rail.filter { other in other.number != slip.number }
            outputs.ready(number: slip.number, ordered: slip.item, made: slip.item)
            grill = .empty
        case .empty: break
        }
    }
}

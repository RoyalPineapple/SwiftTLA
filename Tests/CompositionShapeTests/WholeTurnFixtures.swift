import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OwnedDie {
    private(set) var value = 0

    @Action mutating func roll() throws {
        let next = try #oneOf(1...3)
        try #when(next != 2)
        value = next
    }
}

@Fair @TLAModel
struct PickingOwner {
    @Outputs enum Output: Hashable, Sendable { case rolled(value: Int) }
    @Owned private(set) var die = OwnedDie()

    @Process private static func run() async throws {
        try await roll()
    }

    @Step private mutating func roll() throws {
        try die.roll()
        outputs.rolled(value: die.value)
    }
}

@TLAModel
struct PickingObserver {
    @Owned private(set) var owner = PickingOwner()
    private(set) var heard = 0

    @Outputs(of: \Self.owner)
    private mutating func ownerSaid(_ output: PickingOwner.Output) {
        switch output {
        case .rolled(let value): heard = value
        }
    }
}

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TwoInitialChoices {
    @Outputs enum Output: Hashable, Sendable { case announced }

    private(set) var value: Int = #anyOf(1...2)
    @Action mutating func announce() { outputs.announced() }
}

@TLAModel
struct ThreeInitialChoices {
    @Outputs enum Output: Hashable, Sendable { case announced }

    private(set) var value: Int = #anyOf(3...5)
    @Action mutating func announce() { outputs.announced() }
}

@TLAModel
struct InitialProductSystem {
    @Owned private(set) var left = TwoInitialChoices()
    @Owned private(set) var right = ThreeInitialChoices()

    @Action mutating func announce() {
        left.announce()
        right.announce()
    }

    @Outputs(of: \Self.left)
    private mutating func leftSaid(_ output: TwoInitialChoices.Output) {
        switch output {
        case .announced: break
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: ThreeInitialChoices.Output) {
        switch output {
        case .announced: break
        }
    }
}

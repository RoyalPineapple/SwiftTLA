import SwiftTLA
import SwiftTLAMacros

@Outputs enum InitialChoiceOut: Hashable, Sendable { case announced }

@TLAModel(outputs: InitialChoiceOut.self)
struct TwoInitialChoices {
    private(set) var value: Int = #anyOf(1...2)
    @Action mutating func announce() { outputs.announced() }
}

@TLAModel(outputs: InitialChoiceOut.self)
struct ThreeInitialChoices {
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
    private mutating func leftSaid(_ output: InitialChoiceOut) {
        switch output {
        case .announced: break
        }
    }

    @Outputs(of: \Self.right)
    private mutating func rightSaid(_ output: InitialChoiceOut) {
        switch output {
        case .announced: break
        }
    }
}

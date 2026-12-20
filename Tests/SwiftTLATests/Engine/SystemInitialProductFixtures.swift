import SwiftTLA
import SwiftTLAMacros

@Effects enum InitialChoiceOut: Hashable, Sendable { case announced }

@TLAModel(effects: InitialChoiceOut.self)
struct TwoInitialChoices {
    private(set) var value: Int = #anyOf(1...2)
    @Action mutating func announce() { effects.announced() }
}

@TLAModel(effects: InitialChoiceOut.self)
struct ThreeInitialChoices {
    private(set) var value: Int = #anyOf(3...5)
    @Action mutating func announce() { effects.announced() }
}

@TLAModel
struct InitialProductSystem {
    private(set) var left = TwoInitialChoices()
    private(set) var right = ThreeInitialChoices()
    @Wiring var wires: Wires<Self> {
        Ignored(\.left, .announced)
        Ignored(\.right, .announced)
    }
}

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

@TLAModel
struct ChosenStartPair {
    private(set) var high: Int = #anyOf(0...1)
    private(set) var low: Int

    init() { low = #anyOf(0...1) }

    @Action mutating func sample() -> Int { return high * 2 + low }
}

@TLAModel
struct StartPairReader {
    @Linked var primary: ChosenStartPair
    @Linked var secondary: ChosenStartPair
    private(set) var first = 0
    private(set) var second = 0
    private(set) var finished = false

    @Process private mutating func collect() async throws {
        first = try await primary.sample()
        second = try await secondary.sample()
        finished = true
    }
}

@TLAModel
struct SharedStartPair {
    @Linked var pair = ChosenStartPair()
    @Owned private(set) var reader = StartPairReader(primary: \Self.$pair, secondary: \Self.$pair)
}

@TLAModel
struct IndependentStartPairs {
    @Linked var left = ChosenStartPair()
    @Linked var right = ChosenStartPair()
    @Owned private(set) var reader = StartPairReader(primary: \Self.$left, secondary: \Self.$right)
}

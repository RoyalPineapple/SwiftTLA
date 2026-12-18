import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct IndependentAtomicSteps {
    private(set) package var value: Int = 0
    private(set) package var copied: Int = 0

    @Action mutating func advance() throws {
        try require(value < 2)
        value += 1
        copied = value
        assert(value <= 2)
    }

    @Action mutating func reset() throws {
        try require(value == 2)
        value = 0
        copied = value
    }

    @Action mutating func choose() throws {
        try require(value == 0)
        let selected = try oneOf(1...2)
        value = selected
        copied = value
    }

    @Action mutating func blocked() throws {
        try require(false)
        value = 1 / (value - value)
    }

    @Action mutating func rollback() throws {
        value = 42
        try require(value == 0)
        copied = value
    }

    @Invariant var ordered: Bool { value == copied && value >= 0 && value <= 2 }
}

extension IndependentAtomicSteps {
    package static func scenarios() -> [Machine.ValidationScenario] {
        [.run("Complete", checking: Set(Machine.Property.allCases))]
    }
}

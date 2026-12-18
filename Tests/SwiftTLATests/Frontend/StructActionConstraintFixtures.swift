import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StructTransitionCounter {
    private(set) var count = 0
    private(set) var flipped = false

    @TLAName("Advance") @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
        flipped = !flipped
    }

    @TLAName("Stay") @Action mutating func stay() throws { try require(count == 1) }

    @SwiftTLAMacros.ActionConstraint func permits(next: Self) -> Bool {
        let advanced = next.count == count + 1
        return advanced && flipped != next.flipped && next.count < 2
    }
}

@TLAModel
struct TwoActionConstraints {
    private(set) var count = 0

    @Action mutating func step() throws {
        try require(count < 3)
        count += 1
    }

    @Action mutating func jump() throws {
        try require(count == 0)
        count = 2
    }

    @Constraint var belowFour: Bool { count < 4 }
    @ActionConstraint func belowThree(next: Self) -> Bool { next.count < 3 }
    @TLAName("Steady") @ActionConstraint func steady(next: Self) -> Bool { next.count <= self.count + 1 }
}

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReachedChoiceModel {
    let allowsPreparation: Bool

    private(set) var ready: Bool = false
    private(set) var choices: [Bool] = []
    private(set) var count: Int = 0

    @Action("prepare")
    mutating func prepare(@In(Set([false, true])) populated: Bool) throws {
        try require(allowsPreparation)
        ready = true
        if populated { choices = [false, true] }
    }

    @Action("step")
    mutating func step() throws {
        try require(count == 0)
        if ready, try SwiftTLA.oneOf(choices) {
            count += 1
        } else {
            count += 2
        }
    }
}

@TLAModel
struct ChainedChoiceModel {
    private(set) var preferred: Bool = false
    private(set) var divisor: Int = 1
    private(set) var first: [Bool] = []
    private(set) var second: [Bool] = []
    private(set) var count: Int = 0

    @Action("prepare")
    mutating func prepare(
        @In(Set([false, true])) prefer: Bool, @In(-1...1) input: Int,
        @In(0...2) firstSize: Int, @In(Set([false, true])) populateSecond: Bool
    ) {
        preferred = prefer
        divisor = input
        if firstSize == 1 {
            first = [true]
        } else if firstSize == 2 {
            first = [false, true]
        }
        if populateSecond { second = [false, true] }
    }

    @Action("step")
    mutating func step() throws {
        try require(count == 0)
        if preferred {
            count = 10
        } else if 1 / divisor > 0, try oneOf(first), try SwiftTLA.oneOf(second) {
            count = 20
        } else {
            count = 30
        }
        count += 1
    }
}

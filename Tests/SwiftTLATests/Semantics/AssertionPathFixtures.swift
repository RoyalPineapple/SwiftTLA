import SwiftTLA
import SwiftTLAMacros

/// The assertion fails on the choice of 1 and holds on the choice of 2: only the path of 1 has no successor.
@TLAModel
struct ChoicePathAssertion {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await pick()
    }

    @Step private mutating func pick() throws {
        let picked = try #oneOf([1, 2])
        value = picked
        assert(picked == 2)
    }
}

/// A single endless step keeps no program counter. Its assertion fails on the third step.
@TLAModel
struct EndlessAssertion {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        while true {
            try await bump()
        }
    }

    @Step private mutating func bump() {
        value = (value + 1) % 4
        assert(value < 3)
    }
}

/// A run to completion holds the author's struct. A step that asserts after it writes runs in place, and its false
/// assertion stops the program.
@TLAModel
struct InPlaceAssertion {
    private(set) var log: [Int] = []

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        log.append(1)
        assert(log.isEmpty)
    }
}

/// A step that asserts after it writes runs in place, and its assertion holds.
@TLAModel
struct TrueAssertion {
    private(set) var log: [Int] = []

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        log.append(1)
        assert(log == [1])
    }
}

/// `break` ends each case where nothing follows it on its path.
@TLAModel
struct TailBreak {
    enum Phase: String, CaseIterable { case start, middle, end }

    private(set) var phase: Phase = .start
    private(set) var flag = false

    @TLAName("algorithm") @Process
    private static func run() async throws {
        while true {
            try await step()
        }
    }

    @Step private mutating func step() {
        switch phase {
        case .start:
            flag = !flag
            if flag {
                phase = .middle
                break
            } else {
                phase = .end
            }
        case .middle:
            phase = .end
            break
        default:
            break
        }
    }
}

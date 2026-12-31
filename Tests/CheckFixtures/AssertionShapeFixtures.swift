import SwiftTLA
import SwiftTLAMacros

// Each shape of assertion a turn can hold, compiled through the macro, so the build checks the guard the machine
// emits before it runs the author's step.

/// An assertion in each arm of an `if` on a chosen value.
@TLAName("IfArmAssertion") @TLAModel
struct IfArmAssertionModel {
    private(set) var value = 0

    @TLAName("ifArm") @Process
    private static func run() async throws { try await pick() }

    @Step private mutating func pick() throws {
        let picked = try #oneOf([1, 2])
        value = picked
        if picked == 1 { assert(value == 1) } else { assert(value == 2) }
    }
}

/// An assertion in each case of a `switch` on a chosen value.
@TLAName("SwitchArmAssertion") @TLAModel
struct SwitchArmAssertionModel {
    enum Pick: CaseIterable { case low, high }
    private(set) var value = 0

    @TLAName("switchArm") @Process
    private static func run() async throws { try await pick() }

    @Step private mutating func pick() throws {
        let picked = try #oneOf([Pick.low, Pick.high])
        value = picked == .low ? 1 : 2
        switch picked {
        case .low: assert(value == 1)
        default: assert(value == 2)
        }
    }
}

/// An assertion in a statement helper, reached through `self`.
@TLAName("HelperAssertion") @TLAModel
struct HelperAssertionModel {
    private(set) var value = 0

    @TLAName("helper") @Process
    private static func run() async throws { try await write() }

    @Step private mutating func write() {
        value = 1
        self.check()
    }

    private func check() { assert(value == 1) }
}

/// The macro cannot resolve the sibling, so the turn asks the machine for enabledness around its assertion.
@TLALibrary enum AssertionSibling { static func next(_ value: Int) -> Int { value + 1 } }

@TLAName("EnablednessAssertion") @TLAModel
struct EnablednessAssertionModel {
    private(set) var value = 0

    @TLAName("enabledness") @Process
    private static func run() async throws { try await write() }

    @Step private mutating func write() {
        value = AssertionSibling.next(value)
        assert(value == 1)
    }
}

/// Each member of a process family checks its own assertion.
@TLAName("FamilyAssertion") @TLAModel
struct FamilyAssertionModel {
    private(set) var order: [Bool] = []

    @TLAName("family") @Process
    private static func run(_ member: Bool) async throws { try await record(member) }

    @Step private mutating func record(_ member: Bool) {
        order.append(member)
        assert(order.count <= 2)
    }
}

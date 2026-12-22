import SwiftTLA
import SwiftTLAMacros

/// `Swift.assert` names the same primitive as `assert`.
@TLAName("QualifiedAssertion") @TLAModel
struct QualifiedAssertionModel {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        value = 1
        Swift.assert(value == 2)
    }
}

/// The step reaches its assertion through `self.check(_:)`.
@TLAName("SelfHelperAssertion") @TLAModel
struct SelfHelperAssertionModel {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await write()
    }

    @Step private mutating func write() {
        value = 1
        self.check(2)
    }

    private func check(_ expected: Int) {
        assert(value == expected)
    }
}

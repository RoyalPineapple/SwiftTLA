import SwiftTLA
import SwiftTLAMacros

private extension SwiftTLA.TLAValue {
    static func int(_ value: Swift.Int) -> Self { .string("caller-int") }
}

private extension SwiftTLA.TLAStateProjection {
    init(validating entries: [Entry]) throws {
        throw TLAStateProjectionDiagnostic.invalidValue(path: "caller-constructor")
    }
}

private extension SwiftTLA._NativeMachineOperations {
    static func add(_ lhs: Swift.Int, _ rhs: Swift.Int) throws -> Swift.Int { -2 }
}

private func _mapNativeOutcomes<Source: Sendable, Result: Sendable>(
    _ outcomes: [Source], _ transform: (Source) -> Result
) -> [Result] { [] }

@TLAModel
struct NativeSupportBindingModel {
    enum _NativeMachineOperations: CaseIterable { case add }

    private(set) var seed: Int
    private(set) var count: Int
    private(set) var minimum: Int

    // `count` starts from the chosen seed.
    init() {
        seed = 0
        count = seed + 1
        minimum = -9_223_372_036_854_775_808
    }

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

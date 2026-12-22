import SwiftTLA
import SwiftTLAMacros

/// One process turn adds one to `counter`.
@TLAModel
struct CompilerPipelineGeneratedModel {
    private(set) var counter: Int = 0

    @Process private static func run() async throws {
        try await increment()
    }

    @Step private mutating func increment() {
        counter += 1
    }
}

/// The struct name differs from the formal module name that `@TLAName` gives.
@TLAName("CompilerPipelineExplicitFormalName") @TLAModel
struct CompilerPipelineExplicitFormalNameModel {
    private(set) var counter: Int = 0

    @Process private static func run() async throws {
        try await increment()
    }

    @Step private mutating func increment() {
        counter += 1
    }
}

/// One process turn adds one to `count`.
@TLAModel
struct CompilerPipelineAlgorithmModel {
    private(set) var count: Int = 0

    @Process private static func run() async throws {
        try await increment()
    }

    @Step private mutating func increment() {
        count += 1
    }
}

/// A plain starting value, one computed from an earlier field, and one chosen from a set.
@TLAModel
struct CompilerPipelineInitializationModel {
    private(set) var seed: Int = 0
    private(set) var computed: Int
    private(set) var choice: Int = #anyOf(Set<Int>([1, 2]))

    init() {
        computed = seed + 1
    }

    @Invariant var chosen: Bool { choice > 0 }
}

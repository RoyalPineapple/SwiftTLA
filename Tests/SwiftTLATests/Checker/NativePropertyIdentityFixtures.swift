import SwiftTLA
import SwiftTLAMacros

/// A process with one turn: `advance` sets the count, then the process finishes.
@TLAName("NativePropertyIdentity") @TLAModel
struct NativePropertyIdentityModel {
    private(set) var count: Int = 0

    @TLAName("nativePropertyIdentity") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count = 1
    }

    @TLAName("Safe") @Invariant var safe: Bool { count == 0 }
    @TLAName("AtOne") @Reachable var atOne: Bool { count == 1 }
    @TLAName("NeverOne") @Temporal var neverOne: TemporalProperty { .always(count == 0) }
}

@TLAName("NativePropertyless") @TLAModel
struct NativePropertylessModel {
    private(set) var count: Int = 0

    @TLAName("nativePropertyless") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count = 1
    }
}

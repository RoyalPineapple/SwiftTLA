import SwiftTLA
import SwiftTLAMacros

/// A process with one turn: `advance` sets the count, then the process finishes.
@TLAModel(named: "NativePropertyIdentity")
struct NativePropertyIdentityModel {
    private(set) var count: Int = 0

    @Process("nativePropertyIdentity", label: "NativePropertyIdentity")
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

@TLAModel(named: "NativePropertyless")
struct NativePropertylessModel {
    private(set) var count: Int = 0

    @Process("nativePropertyless", label: "NativePropertyless")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count = 1
    }
}

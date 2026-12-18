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

    private mutating func advance() {
        count = 1
    }

    @Invariant("Safe") var safe: Bool { count == 0 }
    @Reachable("AtOne") var atOne: Bool { count == 1 }
    @Temporal("NeverOne") var neverOne: TemporalProperty { .always(count == 0) }
}

@TLAModel(named: "NativePropertyless")
struct NativePropertylessModel {
    private(set) var count: Int = 0

    @Process("nativePropertyless", label: "NativePropertyless")
    private static func run() async throws {
        try await advance()
    }

    private mutating func advance() {
        count = 1
    }
}

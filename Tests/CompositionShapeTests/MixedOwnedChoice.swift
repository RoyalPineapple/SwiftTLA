import SwiftTLA
import SwiftTLAMacros

/// The two bindings have the same site and control position. Only the second
/// can change the business value, and only when completion is allowed.
@TLAModel
struct MixedOffer {
    private(set) var phase = 0
    private(set) var mayFinish = false

    @Action mutating func start(moving: Bool) {
        phase = 1
        mayFinish = moving
    }

    @Action mutating func cancel() throws(Refusal) {
        try #when(phase == 1)
        phase = 0
    }

    @Process private static func run() async throws {
        while true { try await offer() }
    }

    @Step private mutating func offer() throws {
        try #when(phase == 1)
        let pick = try #oneOf(0...1)
        if mayFinish && pick == 1 { phase = 2 }
    }
}

@TLAModel
struct MixedHolder {
    @Owned private(set) var child = MixedOffer()

    @Action mutating func start(moving: Bool) { child.start(moving: moving) }
    @Action mutating func cancel() throws(Refusal) { try child.cancel() }
}

@TLAModel
struct QueuedOffer {
    @Linked(capacity: 1) var child = MixedOffer()

    @Action mutating func begin(moving: Bool) throws {
        try $child.send(.start(moving: moving))
    }
}

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DecisionBeforeFault {
    @Owned private(set) var lamp = OS_OwnLamp()
    private(set) var admitted = false

    @Action mutating func enter() { admitted = true }
    @Invariant var closed: Bool { !admitted }

    @Process private static func run() async throws { try await poll() }
    @Step private mutating func poll() { assert(admitted) }
}

@TLAModel
struct EmptyDecision {
    @Owned private(set) var lamps: [MemberID<OS_OwnLamp>: OS_OwnLamp] = [:]
    private(set) var admitted = false

    @Action mutating func enter() { admitted = true }
    @Invariant var closed: Bool { !admitted }

    @Process private static func run() async throws { try await poll() }
    @Step private mutating func poll() { assert(admitted) }
}

@TLAModel
struct FamilyDecision {
    @Owned private(set) var lamp = OS_OwnLamp()
    private(set) var admitted = false

    @Action mutating func enter() { admitted = true }
    @Invariant var closed: Bool { !admitted }

    @Process private static func run(_ member: Bool) async throws { try await poll(member) }
    @Step private mutating func poll(_ member: Bool) { assert(admitted) }
}

@TLAModel
struct PendingBeforeFault {
    @Linked var lamp = OS_OwnLamp()
    private(set) var ready = false

    @Action mutating func submit() throws { try $lamp.send(.toggle) }

    private var waiting: Int { pendingDeliveries.count }
    @Invariant var empty: Bool { waiting == 0 }
    @Invariant var settled: Bool { isIdle }

    @Process private static func run() async throws { try await poll() }
    @Step private mutating func poll() { assert(ready) }
}

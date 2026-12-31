import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AdmissionBank {
    @Owned private(set) var latches: [MemberID<AdmittedLatch>: AdmittedLatch] = [:]

    @Action mutating func add(_ id: MemberID<AdmittedLatch>) throws {
        try #when(latches[id] == nil)
        latches[id] = AdmittedLatch()
    }

    @Action mutating func remove(_ id: MemberID<AdmittedLatch>) throws {
        try #when(latches[id] != nil)
        latches[id] = nil
    }

    @Action mutating func flip(_ id: MemberID<AdmittedLatch>) throws {
        try #when(latches[id] != nil)
        latches[id]?.flip()
    }
}

@TLAModel
struct RawLatch {
    private(set) var raised = false

    @Action mutating func flip() { raised = !raised }

    @Invariant var safe: Bool { !raised }
    @ActionConstraint func fixed(next: Self) -> Bool { raised == next.raised }
}

@TLAModel
struct RawBank {
    @Owned private(set) var latches: [MemberID<RawLatch>: RawLatch] = [:]

    @Action mutating func add(_ id: MemberID<RawLatch>) throws {
        try #when(latches[id] == nil)
        latches[id] = RawLatch()
    }

    @Action mutating func flip(_ id: MemberID<RawLatch>) throws {
        try #when(latches[id] != nil)
        latches[id]?.flip()
    }
}

@TLAModel
struct FixedBank {
    let count: Int
    @Owned private(set) var latches: [MemberID<AdmittedLatch>: AdmittedLatch] = [:]

    init(count: Int) { self.count = count }

    @Action mutating func add(_ id: MemberID<AdmittedLatch>) throws {
        try #when(latches[id] == nil)
        latches[id] = AdmittedLatch()
    }

    @Assumption var valid: Bool { count > 0 }
}

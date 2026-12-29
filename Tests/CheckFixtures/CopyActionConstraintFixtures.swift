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

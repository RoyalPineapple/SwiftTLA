import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DynamicFamilyDesk {
    @Owned private(set) var workers: [MemberID<DynamicFamilyWorker>: DynamicFamilyWorker] = [:]
    private(set) var opened = false

    @Action mutating func hire(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when(workers[id] == nil)
        workers[id] = DynamicFamilyWorker()
    }

    @Action mutating func resume(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when(workers[id] != nil)
        workers[id]?.resume()
    }

    @Action mutating func open() { opened = true }
}

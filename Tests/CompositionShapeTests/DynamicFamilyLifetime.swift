import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DynamicFamilyLifetime {
    @Owned private(set) var workers: [MemberID<DynamicFamilyWorker>: DynamicFamilyWorker] = [:]

    @Action mutating func hireResumed(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when(workers[id] == nil)
        workers[id] = DynamicFamilyWorker()
        workers[id]?.resume()
    }

    @Action mutating func remove(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when(workers[id] != nil)
        workers[id] = nil
    }
}

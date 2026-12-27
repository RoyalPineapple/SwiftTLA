import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DynamicEmptyDesk {
    @Owned private(set) var workers: [MemberID<DynamicEmptyWorker>: DynamicEmptyWorker] = [:]

    @Action mutating func hire(_ id: MemberID<DynamicEmptyWorker>) throws {
        try #when(workers[id] == nil)
        workers[id] = DynamicEmptyWorker()
    }
}

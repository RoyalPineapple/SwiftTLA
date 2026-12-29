import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DynamicLinkedFamily {
    @Linked var workers: [MemberID<DynamicFamilyWorker>: DynamicFamilyWorker] = [:]

    @Action mutating func hire(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when($workers[id] == nil)
        $workers.insert(DynamicFamilyWorker(), forKey: id)
    }

    @Action mutating func resume(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when($workers[id] != nil)
        try $workers[id]?.send(.resume)
        // A live ID keeps its receiver, process positions and queued request.
        $workers.insert(DynamicFamilyWorker(), forKey: id)
    }

    @Action mutating func remove(_ id: MemberID<DynamicFamilyWorker>) throws {
        try #when($workers[id] != nil)
        $workers.removeValue(forKey: id)
    }
}

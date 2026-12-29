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

@TLAModel
struct LinkedFamilyOwner {
    @Linked var lamp = OS_OwnLamp()
    private(set) var order: [Bool] = []

    @Process private static func run(_ member: Bool) async throws {
        try await record(member)
    }

    @Step private mutating func record(_ member: Bool) throws {
        try #when(order.isEmpty)
        order.append(member)
    }
}

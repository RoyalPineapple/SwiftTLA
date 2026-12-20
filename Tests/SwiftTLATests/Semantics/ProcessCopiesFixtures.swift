import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OwnedShift {
    @Owned private(set) var workers: [MemberID<ShiftWorker>: ShiftWorker] = [:]
    private(set) var finished = 0

    @Action mutating func hire(_ id: MemberID<ShiftWorker>) throws {
        try #when(workers[id] == nil)
        workers[id] = ShiftWorker()
        workers[id]?.assign()
    }

    @Outputs(of: \Self.workers)
    private mutating func workerSaid(_ output: ShiftOut, from id: MemberID<ShiftWorker>) {
        switch output {
        case .finished:
            workers[id] = nil
            finished = 1
        }
    }
}

@TLAModel
struct LinkedShift {
    @Linked var workers: [MemberID<ShiftWorker>: ShiftWorker] = [:]
    private(set) var finished = 0

    @Action mutating func hire(_ id: MemberID<ShiftWorker>) throws {
        try #when($workers[id] == nil)
        $workers.insert(ShiftWorker(), forKey: id)
        try $workers[id]?.send(.assign)
    }

    @Outputs(of: \Self.$workers)
    private mutating func workerSaid(_ output: ShiftOut, from id: MemberID<ShiftWorker>) {
        switch output {
        case .finished:
            $workers.removeValue(forKey: id)
            finished = 1
        }
    }
}

@TLAModel
struct FairOffice {
    @Owned private(set) var workers: [MemberID<Worker>: Worker] = [:]

    @Action mutating func hire(_ id: MemberID<Worker>) throws {
        try #when(workers[id] == nil)
        workers[id] = Worker()
        workers[id]?.assign()
    }
}

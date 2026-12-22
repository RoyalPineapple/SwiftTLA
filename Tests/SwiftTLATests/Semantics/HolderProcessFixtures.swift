import SwiftTLA
import SwiftTLAMacros

// A model that holds an owned member may have a process of its own whose turns are in its body and leave the member
// alone. ProcessMemberModelTests refuses the shapes Swift generation does not write yet.

@TLAModel
struct HolderProbeService {
    private(set) var served = 0

    @Action mutating func get() -> Int {
        served += 1
        return served
    }
}

@TLAModel
struct HolderProbeLamp {
    private(set) var on = false

    @Action mutating func toggle() {
        on = !on
    }
}

@TLAModel
struct HolderImplicitOwnField {
    @Owned private(set) var lamp = HolderProbeLamp()
    private(set) var ticks = 0

    @Process private mutating func run() async throws {
        ticks += 1
    }
}

@TLAModel
struct HolderLinkedAwait {
    @Owned private(set) var lamp = HolderProbeLamp()
    @Linked var service = HolderProbeService()
    private(set) var answer = 0

    @Process private mutating func run() async throws {
        answer = try await service.get()
    }
}

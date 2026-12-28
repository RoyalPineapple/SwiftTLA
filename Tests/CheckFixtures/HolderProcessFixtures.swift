import SwiftTLA
import SwiftTLAMacros

// A model that holds an owned member may have a process of its own whose turns are in its body and leave the member
// alone, in its body or in named @Step turns. ProcessMemberModelTests refuses a turn that uses the member.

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

/// A holder whose own process takes two named steps and leaves its owned lamp alone.
@TLAModel
struct TallyDesk {
    @Owned private(set) var lamp = HolderProbeLamp()
    private(set) var ticks = 0

    @Process private static func run() async throws {
        try await tick()
        try await tock()
    }

    @Step private mutating func tick() {
        ticks += 1
    }

    @Step private mutating func tock() {
        ticks += 1
    }
}

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FairTally {
    private(set) var count = 0

    @Action mutating func bump() {
        count = (count + 1) % 3
    }
}

/// The holder's only state is its tally, so its fair action changes nothing of the holder's own.
@TLAModel
struct FairTallyHolder {
    @Owned private(set) var tally = FairTally()

    @Fair @Action mutating func bump() {
        tally.bump()
    }

    @Temporal var counted: TemporalProperty { .eventually(tally.count == 2) }
}

@TLAModel
struct FairSwitch {
    private(set) var on = false

    @Action mutating func flip() { on = !on }
}

/// Each fair step either finishes or flips the owned switch. A run that only flips takes the step forever and never
/// finishes: weak fairness over every variable allows it.
@TLAModel
struct FairChoiceHolder {
    @Owned private(set) var light = FairSwitch()
    private(set) var done = false

    @Fair @Action mutating func step() throws {
        let pick = try #oneOf(0...1)
        if pick == 0 {
            done = true
        } else {
            light.flip()
        }
    }

    @Temporal var finished: TemporalProperty { .eventually(done) }
}

/// A process whose every turn only says something: its own state never changes.
@TLAModel
struct LoopingAnnouncer {
    @Outputs enum AnnouncerOut: Hashable, Sendable { case announced }
    private(set) var quiet = true

    @Process private static func run() async throws {
        while true {
            try await announce()
        }
    }

    @Step private mutating func announce() { outputs.announced() }
}

@TLAModel
struct AnnouncementListener {
    @Owned private(set) var announcer = LoopingAnnouncer()
    private(set) var heard = false

    @Outputs(of: \Self.announcer)
    private mutating func announced(_ output: LoopingAnnouncer.AnnouncerOut) {
        switch output {
        case .announced: heard = true
        }
    }

    @Temporal var hears: TemporalProperty { .eventually(heard) }
}

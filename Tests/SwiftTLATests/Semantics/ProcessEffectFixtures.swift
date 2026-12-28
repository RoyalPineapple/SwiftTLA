@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

// A step of a process requests outputs exactly like an action. The requests belong to the step that made them and
// are delivered after it.

/// Takes one job at a time from its inbox, and reports it done in the step after.
@Fair @TLAModel
struct JobWorker {
    @Outputs enum Output: Hashable, Sendable { case done(job: Int) }

    private(set) var inbox: [Int] = []
    private(set) var current = 0

    @Action mutating func submit(@In(1...2) job: Int) throws {
        try #when(inbox.isEmpty)
        inbox.append(job)
    }

    @Process private static func run() async throws {
        while true {
            try await take()
            try await finish()
        }
    }

    @Step private mutating func take() throws {
        try #when(!inbox.isEmpty)
        current = inbox[0]
        inbox = Array(inbox.dropFirst())
    }

    @Step private mutating func finish() {
        outputs.done(job: current)
        current = 0
    }
}

/// Counts the jobs reported finished.
@TLAModel
struct ShiftTally {
    fileprivate(set) var count = 0

    @Action mutating func record() {
        count += 1
    }
}

/// The worker's output from inside its process reaches the model's `@Outputs` method in the step that makes it, like
/// an action's output.
@TLAModel
struct Shift {
    @Owned private(set) var worker = ShiftWorker()
    @Owned private(set) var tally = ShiftTally()

    @Action mutating func assign() {
        worker.assign()
    }

    @Outputs(of: \Self.worker)
    private mutating func workerSaid(_ output: ShiftWorker.Output) {
        switch output {
        case .finished: tally.record()
        }
    }
}

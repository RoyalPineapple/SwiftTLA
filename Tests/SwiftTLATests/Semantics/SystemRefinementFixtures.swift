@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FiniteJob {
    private(set) var done = false
    @Process private static func run() async throws { try await finish() }
    @Step private mutating func finish() { done = true }
}

@TLAModel
struct SingleJob {
    @Owned private(set) var worker = FiniteJob()
}

@TLAModel
struct PairedJobs {
    @Owned private(set) var worker = FiniteJob()
    @Owned private(set) var other = FiniteJob()

    @Refinement(behavior: .initialAndNext)
    var second: SingleJob { SingleJob(worker: (self.other)) }
}

import Foundation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

@TLAModel
struct RootTrapBranch {
    private(set) var phase = 0
    private(set) var count: Int = Int.max

    @Action mutating func begin() throws {
        try #when(phase == 0)
        let selected = try #oneOf(1...2)
        phase = selected
    }

    @Action mutating func finish() throws {
        try #when(phase == 1 || phase == 2)
        if phase == 1 {
            phase = 3
        } else {
            count += 1
        }
    }
}

@TLAModel
struct RootTrapOwner {
    @Owned private(set) var branch = RootTrapBranch()

    @Action mutating func begin() throws {
        try branch.begin()
    }

    @Action mutating func finish() throws {
        try branch.finish()
    }

    @Invariant var noEarlyFailure: Bool { branch.phase != 3 }
}

struct RootTrapRecoveryTests {
    @Test("An earlier invariant witness survives a trap in the later source of the same frontier",
          .enabled(if: ProcessInfo.processInfo.activeProcessorCount >= 3))
    func earlierWitness() async throws {
        let report = try await #check(RootTrapOwner.self, failing: \.noEarlyFailure)
        let steps = try #require(report.trace).steps
        #expect(steps.count == 3)
        let replay = try await report.replay(on: RootTrapOwner.Machine.Actor.self)
        #expect(try replay._liveState.branch.phase == 3)
    }
}

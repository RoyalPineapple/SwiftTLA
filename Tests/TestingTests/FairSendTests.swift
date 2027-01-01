@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

/// Strong fairness on inside steps holds only if the oldest-first order outlives one input. Every way an app runs a
/// model keeps it: the machine's own `send`, a session and the actor.
@Suite("Strongly fair inside steps keep their order across inputs")
struct FairSendTests {
    static let pokes = 100

    @Test("The check promises that the stealer takes the arm infinitely often")
    func checkHolds() async throws {
        let report = try await #check(FairFlip.self)
        #expect(report.outcome == .held)
        #expect(report.claims["stealsAgain"] == .held)
    }

    @Test("The machine's send gives the stealer its turn across inputs")
    func machineSend() throws {
        var machine = try FairFlip(configuredWith: .init())
        var outputs: [FairFlip.Output] = []
        for _ in 0..<Self.pokes { outputs += try machine.send(.poke) }
        #expect(outputs.count == Self.pokes)
        #expect(outputs.filter { $0 == .stole }.count == Self.pokes / 2)
    }

    @Test("A holder's send gives its owned member's stealer its turn across inputs")
    func holderSend() async throws {
        let report = try await #check(FairFlipHolder.self)
        #expect(report.claims["stealsAgain"] == .held)
        var machine = try FairFlipHolder(configuredWith: .init())
        var stole = 0
        for _ in 0..<Self.pokes {
            try machine.send(.poke)
            if machine.flip.stoleLast { stole += 1 }
        }
        #expect(stole == Self.pokes / 2)
    }

    @MainActor
    @Test("A session gives the stealer its turn across inputs")
    func session() throws {
        var outputs: [FairFlip.Output] = []
        let session = try FairFlip(configuredWith: .init()).connect { output, _ in outputs.append(output) }
        for _ in 0..<Self.pokes { try session.send(.poke) }
        #expect(outputs.count == Self.pokes)
        #expect(outputs.filter { $0 == .stole }.count == Self.pokes / 2)
    }

    @Test("The actor gives the stealer its turn across inputs")
    func actor() async throws {
        let outputs = Locked<[FairFlip.Output]>([])
        let actor = try await MachineActor(machine: try FairFlip(configuredWith: .init())) { output, _, _ in
            outputs.withLock { $0.append(output) }
        }
        for _ in 0..<Self.pokes { try await actor.send(.poke) }
        let all = outputs.withLock { $0 }
        #expect(all.count == Self.pokes)
        #expect(all.filter { $0 == .stole }.count == Self.pokes / 2)
    }
}

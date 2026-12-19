import SwiftTLA
import Testing

struct ConcurrentActorSendTests {
    @Test("sends from many tasks are serialized: every increment counts and a once-enabled action commits once")
    func concurrentSendsAreSerialized() async throws {
        let actor = try await ConcurrentSendCounter.Machine.Actor()
        let senders = 64

        let accepted = try await withThrowingTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<senders {
                group.addTask {
                    try await actor.send(.increment)
                    do {
                        try await actor.send(.claim)
                        return true
                    } catch GeneratedMachineError.noMatchingSuccessor {
                        return false
                    }
                }
            }
            var winners = 0
            for try await claimed in group where claimed { winners += 1 }
            return winners
        }

        #expect(accepted == 1)
        #expect(await actor.state == .init(count: senders, claims: 1))
    }
}

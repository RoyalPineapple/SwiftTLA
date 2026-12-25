@testable import GenericModelFixtures
import SwiftTLA
import Testing

@Suite("The author's driver runs on an actor of its own")
struct AuthoredDriverRunTests {
    @Test("a ring sent to the driver is delivered and fades, leaving the inbox empty")
    func aRingIsDeliveredAndFades() async throws {
        for _ in 0..<100 {
            var driver = AuthoredDriver(model: FadingBell())
            let sent = driver._apply(.send(FadingBell._linkedInput(.ring)))
            let again = driver._apply(.send(FadingBell._linkedInput(.ring)))
            #expect(sent && !again, "the inbox holds one message")
            let system = LinkSystem()
            let actor = LinkedActor(driver, name: "driver", system: system)
            actor.start()
            try await system.settle()
            let end = await actor.model
            #expect(end.model.rings == 1 && end.model.faded == 1 && end.inbox.isEmpty)
        }
    }
}

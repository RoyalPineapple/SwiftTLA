import SwiftTLA
import Testing

@Suite("An owned holder returns one matching action reply")
struct OwnedReplyTests {
    @Test func aProcessTurnStaysInternalAndAnActionAnswersItsCaller() throws {
        var model = M_PON_Q()
        let input: M_PON_Q.Input = .ask
        let result = try model.step(input)
        switch result {
        case .ask(let accepted): #expect(accepted)
        case .ring: Issue.record("ask answered as ring")
        }
        #expect(model.asked)
    }

    @Test func aOneWayActionSendsNoDirectedAnswer() throws {
        var model = M_NON_Q()
        let input: M_NON_Q.Input = .ring
        let result = try model.step(input)
        guard case .ring = result else {
            Issue.record("One-way ring returned ask's response"); return
        }
        #expect(model.rung && !model.asked && model.innerHeard)
    }
}

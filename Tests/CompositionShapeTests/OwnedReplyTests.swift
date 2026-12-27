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

        var receiver = M_PON_Q()
        let observed = receiver._answer(.ask)
        let answer = try #require(observed)
        let expected = try _linkedResult(true, operation: M_PON_Q._LinkedOperation_ask)
        #expect(answer == expected)
        #expect(receiver.asked)
    }

    @Test func aOneWayActionSendsNoDirectedAnswer() {
        var model = M_NON_Q()
        let answer = model._answer(.ring)
        #expect(answer == nil)
        #expect(!model.rung)
        let delivered = model._apply(.ring)
        #expect(delivered && model.rung)
    }
}

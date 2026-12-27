import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import Testing

@Suite("An action returns its typed reply through the model contract")
struct ModelStepTests {
    /// A driver needs only the public contract, including its typed refusal.
    private func send<M: Model>(_ input: M.Input, to model: inout M) throws(Refusal) -> M.Reply {
        try model.step(input)
    }

    @Test func aPublicLeafAcceptsOneStartAndDeclinesTheNext() throws {
        var leaf = Leaf()
        let input: Leaf.Input = .start
        let reply: Leaf.Reply = try send(input, to: &leaf)
        switch reply {
        case .start: #expect(leaf.phase == 1)
        case .reset: Issue.record("start produced a reset reply")
        }
        #expect(throws: Refusal.self) { try send(input, to: &leaf) }
        #expect(leaf.phase == 1)
    }

    @Test func aNestedActionCommitsOnceAndARefusalLeavesEveryOwnerIntact() throws {
        var root = Outer()
        let input: Outer.Input = .start
        let reply: Outer.Reply = try send(input, to: &root)
        switch reply {
        case .start: #expect(root.middle.leaf.phase == 1)
        case .reset: Issue.record("start produced a reset reply")
        }
        #expect(throws: Refusal.self) { try send(input, to: &root) }
        #expect(root.middle.leaf.phase == 1)
        #expect(root.middle.code == 0 && root.code == 0)
    }

    @Test func anAuthoredReplyKeepsItsOwnName() throws {
        var model = VariantPatternProbe()
        let reply = try send(.promise(manager: .r1), to: &model)
        guard case .promise = reply else {
            Issue.record("promise returned a different reply")
            return
        }
        let stored = VariantPatternProbe.Reply(bal: 0, val: .prepared)
        #expect(VariantPatternProbe.replies(model.msgs, .r1) == [stored])
    }
}

@TLAModel
struct LateChoice {
    private(set) var value = 0

    @Action mutating func roll() throws {
        value += 1
        let next = try #oneOf(1...3)
        value += next
    }
}

extension ModelStepTests {
    @Test func choiceAfterWriteCommitsThePrefixOnce() throws {
        let start = try LateChoice.Machine.makeMachine()
        let expected = Set(try start.successors(for: .roll).map(\.state.value))
        #expect(expected == [2, 3, 4])
        var model = LateChoice()
        try model.step(.roll)
        #expect(expected.contains(model.value))
    }
}

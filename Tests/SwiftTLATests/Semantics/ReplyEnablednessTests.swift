import SwiftTLACheckedModel
import struct SwiftTLACheckedModel.Model
import SwiftTLAExport
import Testing
@testable import SwiftTLA

struct ReplyEnablednessTests {
    @Test func aRefinementTargetCanReturnAValueWithoutAMemberTransport() throws {
        let start = try ReturningTarget.Machine.makeMachine()
        let outcomes = try start.successors(for: .increment)
        #expect(outcomes.map { $0.state.count } == [1])
        #expect(start.state.count == 0)
    }

    @Test func aTypedReplyReadsEnablednessFromTheSourceMachine() throws {
        typealias Machine = ReplyQuery.Machine
        let initial = try Machine.makeMachine()
        let initialSnapshot = initial.snapshot
        #expect(Machine._hasReply(.ask))
        #expect(!Machine._hasReply(.switchTicket))

        func checkReply(_ machine: Machine, expected: Bool) throws {
            let before = machine.snapshot
            #expect(try machine.isEnabled(.inspect(requested: 2)) == expected)
            #expect(try machine.isEnabled(.ask))
            let outcomes = try machine.inputBindings(for: .ask)
            try #require(outcomes.count == 1)
            let outcome = try #require(outcomes.first)
            #expect(outcome.member.snapshot == before)
            try #require(outcome.requests.count == 1)
            let reply = try #require(outcome.requests.first)
            #expect(reply.baseName == "_return_ask")
            let value = try reply.value(as: ReplyQuery._LinkedResult_ask.self)
            #expect(value == expected)
            #expect(machine.snapshot == before)
        }

        #expect(initial.state.ticket == 2)
        try checkReply(initial, expected: true)
        var switched = initial
        try switched.send(.switchTicket)
        #expect(switched.state.ticket == 1)
        #expect(initial.snapshot == initialSnapshot)
        try checkReply(switched, expected: false)
        try checkReply(initial, expected: true)
    }

    @Test func theResultContributesTheQueriedActionDependency() throws {
        let turn = try CheckedTurn(machine: ReplyQuery.Machine.self, in: "ReplyEnablednessFixtures.swift")
        let model = turn.checked
        let ask = try #require(model.actions.firstIndex { $0.name.swift == "ask" })
        let inspect = try #require(model.actions.firstIndex { $0.name.swift == "inspect" })
        let availability = try #require(model.helpers.firstIndex { $0.name.swift == "canInspect" })
        let result = try #require(model.actions[ask].result)
        #expect(result.type == .bool)
        #expect(result.calledHelpers == [availability])
        #expect(model.actions[ask].calledHelpers == [availability])
        let queries = Model.helperQueries(model.helpers)
        #expect(queries[availability] == [inspect])
        let order = try #require(Model.actionOrder(model.actions, queries: queries))
        let inspectOrder = try #require(order.firstIndex(of: inspect))
        let askOrder = try #require(order.firstIndex(of: ask))
        #expect(inspectOrder < askOrder)
        #expect(model.actions[inspect].name.tla == "InspectTicket")
        let exported = try model.exported()
        #expect(exported.tla.contains("canInspect == IF 2 \\in 1..2 THEN ENABLED InspectTicket(2) ELSE FALSE"))
    }
}

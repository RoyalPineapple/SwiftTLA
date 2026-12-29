@testable import SwiftTLAEngineModels
@testable import SwiftTLA
import Testing

struct CallRoutingTests {
    private typealias Engine = CallRouting.Subject

    /// The router, stepped one action at a time; a refused action leaves it as it was.
    private struct Router {
        var engine: Engine

        init() throws { engine = try Engine.makeMachine() }

        mutating func take(_ action: Engine.Action) throws { try engine.step(action) }

        mutating func refused(_ action: Engine.Action) throws {
            let before = engine.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) { try engine.step(action) }
            #expect(engine.snapshot == before)
        }
    }

    @Test("The first serviced request wins, a full reply slot refuses service, and two callers receive their own answers",
          arguments: [false, true])
    func fifo(firstAsksFirst: Bool) throws {
        var pair = try Router()
        let initial = try pair.engine._liveState
        #expect(initial.first.site == 0 && initial.second.site == 0)
        #expect(!initial.first.answered && !initial.second.answered)
        #expect(initial.inbox.isEmpty && initial.reply == 0 && initial.winner == 0)
        try pair.refused(.serve)
        try pair.refused(.deliver)

        if firstAsksFirst {
            try pair.take(.askFirst)
            try pair.refused(.askFirst)
            try pair.take(.askSecond)
        } else {
            try pair.take(.askSecond)
            try pair.refused(.askSecond)
            try pair.take(.askFirst)
        }
        let order = firstAsksFirst ? [1, 2] : [2, 1]
        let waiting = try pair.engine._liveState
        #expect(waiting.inbox == order)
        #expect(waiting.first.site == 1 && waiting.second.site == 2)
        #expect(waiting.reply == 0)
        try pair.refused(.askFirst)
        try pair.refused(.askSecond)

        try pair.take(.serve)
        let served = try pair.engine._liveState
        #expect(served.inbox == [order[1]] && served.reply == order[0] && served.winner == order[0])
        #expect(!served.first.answered && !served.second.answered)
        try pair.refused(.serve)
        try pair.take(.deliver)
        let first = try pair.engine._liveState
        #expect(first.reply == 0)
        #expect(first.first.answered == firstAsksFirst && first.first.won == firstAsksFirst)
        #expect(first.second.answered == !firstAsksFirst && first.second.won == !firstAsksFirst)
        try pair.refused(.deliver)
        try pair.take(.serve)
        try pair.take(.deliver)
        let done = try pair.engine._liveState
        #expect(done.first.answered && done.second.answered)
        #expect(done.first.won == firstAsksFirst && done.second.won == !firstAsksFirst)
        #expect(done.first.site == 0 && done.second.site == 0)
        #expect(done.inbox.isEmpty && done.reply == 0)
        try pair.refused(.askFirst)
        try pair.refused(.askSecond)
        try pair.refused(.replace)
    }

    @Test("Removal before or after service retires the old result without completing a reused slot",
          arguments: [false, true])
    func retirement(servedBeforeRemoval: Bool) throws {
        var pair = try Router()
        try pair.take(.askFirst)
        try pair.refused(.askFirst)
        if servedBeforeRemoval {
            try pair.take(.serve)
        }
        try pair.take(.replace)
        let retired = try pair.engine._liveState
        #expect(retired.replaced && retired.first.site == 0)
        #expect(!retired.first.answered && !retired.first.won)
        #expect(retired.inbox == (servedBeforeRemoval ? [] : [-1]))
        #expect(retired.reply == (servedBeforeRemoval ? -1 : 0))
        #expect(retired.winner == (servedBeforeRemoval ? -1 : 0))
        try pair.take(.askFirst)
        try pair.refused(.askFirst)
        try pair.refused(.replace)
        if !servedBeforeRemoval {
            try pair.take(.serve)
        }
        let staleResult = try pair.engine._liveState
        #expect(staleResult.inbox == [1] && staleResult.reply == -1 && staleResult.winner == -1)
        #expect(staleResult.first.site == 1 && !staleResult.first.answered)
        try pair.refused(.serve)

        try pair.take(.deliver)
        let waitingReplacement = try pair.engine._liveState
        #expect(waitingReplacement.reply == 0 && waitingReplacement.inbox == [1])
        #expect(waitingReplacement.first.site == 1 && !waitingReplacement.first.answered && !waitingReplacement.first.won)
        #expect(waitingReplacement.winner == -1)
        try pair.take(.serve)
        try pair.take(.deliver)
        let done = try pair.engine._liveState
        #expect(done.first.site == 0 && done.first.answered && !done.first.won)
        #expect(done.winner == -1 && done.reply == 0 && done.inbox.isEmpty)
        try pair.refused(.askFirst)
        try pair.refused(.replace)
    }

    @Test("A slot refuses the wrong service, wrong site, and duplicate delivery without changing its state")
    func exactSlotDelivery() throws {
        var engine = try CallSlot.makeMachine()
        try engine.step(.begin(at: 1))
        let waiting = engine.snapshot
        #expect(engine.state.site == 1 && !engine.state.answered)

        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try engine.step(.receive(from: 2, recipient: 1, value: true))
        }
        #expect(engine.snapshot == waiting)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try engine.step(.receive(from: 1, recipient: 2, value: true))
        }
        #expect(engine.snapshot == waiting)

        try engine.step(.receive(from: 1, recipient: 1, value: false))
        let completed = engine.snapshot
        #expect(engine.state.site == 0 && engine.state.answered && !engine.state.won)

        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try engine.step(.receive(from: 1, recipient: 1, value: false))
        }
        #expect(engine.snapshot == completed)
    }

    @Test("A full inbox refuses a replacement's fresh call without occupying its slot")
    func fullInboxReuse() throws {
        var pair = try Router()
        try pair.take(.askFirst)
        try pair.take(.askSecond)
        try pair.take(.replace)
        let full = try pair.engine._liveState
        #expect(full.inbox == [-1, 2] && full.first.site == 0 && !full.first.answered)
        try pair.refused(.askFirst)
        let unchanged = try pair.engine._liveState
        #expect(unchanged.inbox == [-1, 2] && unchanged.first.site == 0 && !unchanged.first.answered)
        try pair.take(.serve)
        try pair.take(.askFirst)
        let admitted = try pair.engine._liveState
        #expect(admitted.inbox == [2, 1] && admitted.reply == -1 && admitted.first.site == 1)
        try pair.refused(.serve)
        try pair.take(.deliver)
        let waiting = try pair.engine._liveState
        #expect(waiting.first.site == 1 && !waiting.first.answered)
        try pair.take(.serve)
        try pair.take(.deliver)
        try pair.take(.serve)
        try pair.take(.deliver)
        let completed = try pair.engine._liveState
        #expect(completed.first.answered && !completed.first.won)
        #expect(completed.second.answered && !completed.second.won)
        #expect(completed.inbox.isEmpty && completed.reply == 0 && completed.winner == -1)
    }

}

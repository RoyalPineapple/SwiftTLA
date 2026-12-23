@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct CallRoutingTests {
    private typealias Engine = SwiftTLA.CallRouting.Machine
    private typealias Macro = SwiftTLAEngineModels.CallRouting.Machine

    private struct Pair {
        var engine: Engine
        var macro: Macro

        init() throws {
            engine = try Engine.makeMachine()
            macro = try Macro.makeMachine()
        }

        func agree() throws {
            let production = try engine.formalProjection(of: engine.snapshot)
            let authored = try macro.formalProjection(of: macro.snapshot)
            #expect(production == authored)
        }

        mutating func take(_ action: Engine.Action, _ authored: Macro.Action) throws {
            try engine.step(action)
            try macro.step(authored)
            try agree()
        }

        mutating func refused(_ action: Engine.Action, _ authored: Macro.Action) throws {
            let productionBefore = engine.snapshot
            let authoredBefore = macro.snapshot
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) { try engine.step(action) }
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) { try macro.step(authored) }
            #expect(engine.snapshot == productionBefore)
            #expect(macro.snapshot == authoredBefore)
            try agree()
        }
    }

    @Test("The first serviced request wins, a full reply slot refuses service, and two callers receive their own answers",
          arguments: [false, true])
    func fifo(firstAsksFirst: Bool) throws {
        var pair = try Pair()
        try pair.agree()
        let initial = try pair.engine._liveState
        #expect(initial.first.site == 0 && initial.second.site == 0)
        #expect(!initial.first.answered && !initial.second.answered)
        #expect(initial.inbox.isEmpty && initial.reply == 0 && initial.winner == 0)
        try pair.refused(.serve, .serve)
        try pair.refused(.deliver, .deliver)

        if firstAsksFirst {
            try pair.take(.askFirst, .askFirst)
            try pair.refused(.askFirst, .askFirst)
            try pair.take(.askSecond, .askSecond)
        } else {
            try pair.take(.askSecond, .askSecond)
            try pair.refused(.askSecond, .askSecond)
            try pair.take(.askFirst, .askFirst)
        }
        let order = firstAsksFirst ? [1, 2] : [2, 1]
        let waiting = try pair.engine._liveState
        #expect(waiting.inbox == order)
        #expect(waiting.first.site == 1 && waiting.second.site == 2)
        #expect(waiting.reply == 0)
        try pair.refused(.askFirst, .askFirst)
        try pair.refused(.askSecond, .askSecond)

        try pair.take(.serve, .serve)
        let served = try pair.engine._liveState
        #expect(served.inbox == [order[1]] && served.reply == order[0] && served.winner == order[0])
        #expect(!served.first.answered && !served.second.answered)
        try pair.refused(.serve, .serve)
        try pair.take(.deliver, .deliver)
        let first = try pair.engine._liveState
        #expect(first.reply == 0)
        #expect(first.first.answered == firstAsksFirst && first.first.won == firstAsksFirst)
        #expect(first.second.answered == !firstAsksFirst && first.second.won == !firstAsksFirst)
        try pair.refused(.deliver, .deliver)
        try pair.take(.serve, .serve)
        try pair.take(.deliver, .deliver)
        let done = try pair.engine._liveState
        #expect(done.first.answered && done.second.answered)
        #expect(done.first.won == firstAsksFirst && done.second.won == !firstAsksFirst)
        #expect(done.first.site == 0 && done.second.site == 0)
        #expect(done.inbox.isEmpty && done.reply == 0)
        try pair.refused(.askFirst, .askFirst)
        try pair.refused(.askSecond, .askSecond)
        try pair.refused(.replace, .replace)
    }

    @Test("Removal before or after service retires the old result without completing a reused slot",
          arguments: [false, true])
    func retirement(servedBeforeRemoval: Bool) throws {
        var pair = try Pair()
        try pair.take(.askFirst, .askFirst)
        try pair.refused(.askFirst, .askFirst)
        if servedBeforeRemoval {
            try pair.take(.serve, .serve)
        }
        try pair.take(.replace, .replace)
        let retired = try pair.engine._liveState
        #expect(retired.replaced && retired.first.site == 0)
        #expect(!retired.first.answered && !retired.first.won)
        #expect(retired.inbox == (servedBeforeRemoval ? [] : [-1]))
        #expect(retired.reply == (servedBeforeRemoval ? -1 : 0))
        #expect(retired.winner == (servedBeforeRemoval ? -1 : 0))
        try pair.take(.askFirst, .askFirst)
        try pair.refused(.askFirst, .askFirst)
        try pair.refused(.replace, .replace)
        if !servedBeforeRemoval {
            try pair.take(.serve, .serve)
        }
        let staleResult = try pair.engine._liveState
        #expect(staleResult.inbox == [1] && staleResult.reply == -1 && staleResult.winner == -1)
        #expect(staleResult.first.site == 1 && !staleResult.first.answered)
        try pair.refused(.serve, .serve)

        try pair.take(.deliver, .deliver)
        let waitingReplacement = try pair.engine._liveState
        #expect(waitingReplacement.reply == 0 && waitingReplacement.inbox == [1])
        #expect(waitingReplacement.first.site == 1 && !waitingReplacement.first.answered && !waitingReplacement.first.won)
        #expect(waitingReplacement.winner == -1)
        try pair.take(.serve, .serve)
        try pair.take(.deliver, .deliver)
        let done = try pair.engine._liveState
        #expect(done.first.site == 0 && done.first.answered && !done.first.won)
        #expect(done.winner == -1 && done.reply == 0 && done.inbox.isEmpty)
        try pair.refused(.askFirst, .askFirst)
        try pair.refused(.replace, .replace)
    }

    @Test("A slot refuses the wrong service, wrong site, and duplicate delivery without changing its state")
    func exactSlotDelivery() throws {
        var engine = try SwiftTLA.CallSlot.Machine.makeMachine()
        var macro = try SwiftTLAEngineModels.CallSlot.Machine.makeMachine()
        try engine.step(.begin(at: 1))
        try macro.step(.begin(at: 1))
        let waiting = engine.snapshot
        let authoredWaiting = macro.snapshot
        #expect(engine.state.site == 1 && !engine.state.answered)
        #expect(try engine.formalProjection(of: waiting) == macro.formalProjection(of: authoredWaiting))

        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try engine.step(.receive(from: 2, recipient: 1, value: true))
        }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try macro.step(.receive(from: 2, recipient: 1, value: true))
        }
        #expect(engine.snapshot == waiting && macro.snapshot == authoredWaiting)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try engine.step(.receive(from: 1, recipient: 2, value: true))
        }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try macro.step(.receive(from: 1, recipient: 2, value: true))
        }
        #expect(engine.snapshot == waiting && macro.snapshot == authoredWaiting)

        try engine.step(.receive(from: 1, recipient: 1, value: false))
        try macro.step(.receive(from: 1, recipient: 1, value: false))
        let completed = engine.snapshot
        let authoredCompleted = macro.snapshot
        #expect(engine.state.site == 0 && engine.state.answered && !engine.state.won)
        #expect(macro.state.site == 0 && macro.state.answered && !macro.state.won)
        #expect(try engine.formalProjection(of: completed) == macro.formalProjection(of: authoredCompleted))

        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try engine.step(.receive(from: 1, recipient: 1, value: false))
        }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "AdmissionRules.acceptsReply(operationMatches: from == 1, recipientMatches: site == recipient) does not hold")) {
            try macro.step(.receive(from: 1, recipient: 1, value: false))
        }
        #expect(engine.snapshot == completed && macro.snapshot == authoredCompleted)
    }

    @Test("A full inbox refuses a replacement's fresh call without occupying its slot")
    func fullInboxReuse() throws {
        var pair = try Pair()
        try pair.take(.askFirst, .askFirst)
        try pair.take(.askSecond, .askSecond)
        try pair.take(.replace, .replace)
        let full = try pair.engine._liveState
        #expect(full.inbox == [-1, 2] && full.first.site == 0 && !full.first.answered)
        try pair.refused(.askFirst, .askFirst)
        let unchanged = try pair.engine._liveState
        #expect(unchanged.inbox == [-1, 2] && unchanged.first.site == 0 && !unchanged.first.answered)
        try pair.take(.serve, .serve)
        try pair.take(.askFirst, .askFirst)
        let admitted = try pair.engine._liveState
        #expect(admitted.inbox == [2, 1] && admitted.reply == -1 && admitted.first.site == 1)
        try pair.refused(.serve, .serve)
        try pair.take(.deliver, .deliver)
        let waiting = try pair.engine._liveState
        #expect(waiting.first.site == 1 && !waiting.first.answered)
        try pair.take(.serve, .serve)
        try pair.take(.deliver, .deliver)
        try pair.take(.serve, .serve)
        try pair.take(.deliver, .deliver)
        let completed = try pair.engine._liveState
        #expect(completed.first.answered && !completed.first.won)
        #expect(completed.second.answered && !completed.second.won)
        #expect(completed.inbox.isEmpty && completed.reply == 0 && completed.winner == -1)
    }

}

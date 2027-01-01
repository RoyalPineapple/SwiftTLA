import PortTestScope
import PortRegistry
import SwiftTLA
import Testing
import UpstreamPorts

@Suite(PublishedPortsScope())
struct DiningAndHighestProcessCorpusTests {
    @Test("One philosopher takes the published Loop, Eat and Think edges with one physical fork")
    func oneSeatControl() throws {
        var machine = try #require(try DiningPhilosophersChecks.oneSeat.request.initialMachines().first)
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        let forks = try #require(TLAStateProjection.Token(validating: "forks"))
        let turn = DiningPhilosophersModel.Action.takeTurn(process: 1)
        let eat = DiningPhilosophersModel.Action.eat(process: 1)
        let think = DiningPhilosophersModel.Action.think(process: 1)
        func position(_ expected: String, clean: Bool) throws {
            let formal = try machine.formalProjection(of: machine.snapshot)
            #expect(formal.entries.map(\.token.description) == ["forks", "philosopher", "position"])
            #expect(formal.value(for: pc) == .function([.int(1): .string(expected)]))
            #expect(formal.value(for: forks) == .function([.int(1): .record(["holder": .int(1), "clean": .bool(clean)])]))
        }
        #expect(try machine.formalCall(for: turn) == .init(name: "Loop", arguments: [.int(1)]))
        #expect(try machine.formalCall(for: eat) == .init(name: "Eat", arguments: [.int(1)]))
        #expect(try machine.formalCall(for: think) == .init(name: "Think", arguments: [.int(1)]))
        try position("Loop", clean: false)
        try machine.step(turn)
        try position("Loop", clean: true)
        try machine.step(turn)
        try position("Eat", clean: true)
        try machine.step(eat)
        try position("Loop", clean: false)
        try machine.step(turn)
        try position("Think", clean: true)
        try machine.step(think)
        try position("Loop", clean: true)
    }

    @Test("Find Highest terminates with a separate lb turn after the final value")
    func findHighestTerminalControl() throws {
        let initialMachines = try FindHighestChecks.shortSequences.request.initialMachines()
        let pc = try #require(TLAStateProjection.Token(validating: "position"))
        for input in [[], [2, 1]] {
            var machine = try #require(initialMachines.first { $0.values == input })
            func position(_ expected: String) throws {
                let formal = try machine.formalProjection(of: machine.snapshot)
                #expect(formal.entries.map(\.token.description) == ["f", "h", "i", "position"])
                #expect(formal.value(for: pc) == .string(expected))
            }
            #expect(try machine.formalCall(for: .scanNextValue) == .init(name: "lb"))
            try position("lb")
            for index in input.indices {
                try machine.step(.scanNextValue)
                #expect(machine.nextIndex == index + 2)
                #expect(machine.highest == input[...index].max())
                try position("lb")
            }
            let atEnd = machine
            try machine.step(.scanNextValue)
            try position("Done")
            #expect(machine != atEnd)
            #expect(machine.values == atEnd.values)
            #expect(machine.highest == atEnd.highest)
            #expect(machine.nextIndex == atEnd.nextIndex)
            let enabled = try machine.enabledActions()
            #expect(enabled.count == 1)
            let terminal = try #require(enabled.first)
            #expect(try machine.formalCall(for: terminal) == .init(name: "Terminating"))
            let completed = machine.snapshot
            try machine.step(terminal)
            #expect(machine.snapshot == completed)
        }
    }
}

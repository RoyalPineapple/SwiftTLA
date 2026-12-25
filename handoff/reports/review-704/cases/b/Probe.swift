@testable @_spi(Checking) import SwiftTLA
import Foundation

func runSend<M: LiveMachine>(_ name: String, _ m0: M, _ a: M.Action, _ g: Graph<M>) {
    var m = m0
    do { _ = try m.send(a); say("\(name) send ok; inCheck \(g.states.contains(m.snapshot)) changed \(m.snapshot != m0.snapshot)") }
    catch { say("\(name) send threw \(String("\(error)".prefix(120))); inCheck \(g.states.contains(m.snapshot)) changed \(m.snapshot != m0.snapshot)") }
}

@main struct Main {
    static func main() async throws {
        let only = CommandLine.arguments.dropFirst().first
        func on(_ n: String) -> Bool { only == nil || only == n }
        if on("walk") {
            let w = try WalkHall.Machine.makeMachine(); let g = try graph([w]); runSend("WalkHall", w, .press, g)
            let sh = try SayHall.Machine.makeMachine(); let g2 = try graph([sh]); runSend("SayHall", sh, .press, g2)
            try fuzz("WalkHall", WalkHall.Machine.initialMachines(configuration: .init()))
            try fuzz("SayHall", SayHall.Machine.initialMachines(configuration: .init()))
            try sendWalk("WalkHall", w); try sendWalk("SayHall", sh)
            let p = try Panel2.Machine.makeMachine(); runSend("Panel2", p, .press, try graph([p]))
            do { let a = try await MachineActor(machine: p); try await a.send(.press); say("Panel2 actor ok?!") } catch { say("Panel2 actor threw \(error)") }
            try fuzz("Busy", [Busy.Machine.makeMachine()], seeds: 5)
            try fuzz("SoloCounter", [SoloCounter.Machine.makeMachine()], seeds: 10)
            try await actorRace("WalkHall", w, liveKey: { "\($0)" }, tasks: 4, sends: 6, seeds: 30)
            try await actorRace("SayHall", sh, liveKey: { "\($0)" }, tasks: 4, sends: 6, seeds: 30)
            try await actorRace("Busy", Busy.Machine.makeMachine(), liveKey: { "\($0)" }, tasks: 4, sends: 10, seeds: 30)
        }
        if on("copies") {
            let os = try OwnedShift.Machine.initialMachines(copies: ["workers": 2])
            try fuzz("OwnedShift", os); try sendWalk("OwnedShift", os[0])
            try await actorRace("OwnedShift", os[0], liveKey: { "\($0)" }, tasks: 4, sends: 6, seeds: 30)
            let b = try Board.Machine.initialMachines(copies: ["jobs": 2])
            try fuzz("Board", b); try sendWalk("Board", b[0])
            try await actorRace("Board", b[0], liveKey: { $0.jobs.map { "\($0.key):\($0.value.step)" }.sorted().joined() }, tasks: 4, sends: 6, seeds: 30)
            let fs = try FairShift.Machine.initialMachines(copies: ["workers": 2])
            try fuzz("FairShift", fs)
        }
        if on("board3") {
            let b = try Board3.Machine.initialMachines(copies: ["jobs": 2])
            try fuzz("Board3", b); try sendWalk("Board3", b[0])
            try await actorRace("Board3", b[0], liveKey: { $0.jobs.map { "\($0.key):\($0.value.step)" }.sorted().joined() }, tasks: 4, sends: 6, seeds: 30)
        }
        if on("linked") {
            let ls = try LinkedShift.Machine.initialMachines(copies: ["workers": 2])
            let g = try graph(ls); say("CHECK LinkedShift states \(g.states.count) edges \(g.edges.count)")
            try sendWalk("LinkedShift", ls[0])
            try await actorRace("LinkedShift", ls[0], liveKey: { "\($0)" }, tasks: 4, sends: 6, seeds: 40)
        }
    }
}

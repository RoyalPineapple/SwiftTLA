@testable import SwiftTLA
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
            let w = try WalkHall.Machine.makeMachine(); let g = try graph([w]); say("CHECK WalkHall states \(g.states.count)")
            runSend("WalkHall", w, .press, g)
            let sh = try SayHall.Machine.makeMachine(); let g2 = try graph([sh]); say("CHECK SayHall states \(g2.states.count)")
            runSend("SayHall", sh, .press, g2)
            try fuzz("WalkHall", WalkHall.Machine.initialMachines(configuration: .init()))
            try fuzz("SayHall", SayHall.Machine.initialMachines(configuration: .init()))
            try sendWalk("WalkHall", w); try sendWalk("SayHall", sh)
        }
        if on("panel") {
            let p = try Panel2.Machine.makeMachine(); let g = try graph([p])
            runSend("Panel2", p, .press, g)
            do { let a = try await MachineActor(machine: p); try await a.send(.press); let s = try await a.model; say("Panel2 actor send ok n \(s.n)") } catch { say("Panel2 actor threw \(error)") }
            let s0 = try SoloCycle.Machine.makeMachine(); runSend("SoloCycle", s0, .press, try graph([s0]))
        }
        if on("f3") { try fuzz("Busy", [Busy.Machine.makeMachine()], seeds: 5) }
        if on("actor") {
            try await actorRace("WalkHall", WalkHall.Machine.makeMachine(), liveKey: { "\($0)" }, tasks: 4, sends: 6, seeds: 30)
            try await actorRace("SayHall", SayHall.Machine.makeMachine(), liveKey: { "\($0)" }, tasks: 4, sends: 6, seeds: 30)
            try await actorRace("Busy", Busy.Machine.makeMachine(), liveKey: { "\($0)" }, tasks: 4, sends: 10, seeds: 30)
        }
    }
}

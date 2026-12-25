@testable import SwiftTLA
import Foundation
@main struct Main {
    static func main() async throws {
        let e = try Ext.Machine.makeMachine()
        let r = try e.checkReport(properties: Set(Ext.Machine.Property.allCases), checkDeadlock: false, maximumStates: 2000)
        say(String("\(r)".split(separator: "\n").filter { $0.contains("zSmall") || $0.contains("distinct") || $0.contains("Search") || $0.contains("limit") }.joined(separator: " | ")))
        var seen: Set<Ext.Machine.Snapshot> = [e.snapshot]; var q = [e]; var n = 0
        while let m = q.popLast(), n < 3000 { n += 1
            for (a, x) in try m.successors() where seen.insert(x.snapshot).inserted { q.insert(x, at: 0)
                if seen.count < 12 || abs(x.state.z) > 6 || x.state.y < -3 || abs(x.state.x) > 3 { if seen.count < 40 { say("\(m.state) --\(a)--> \(x.state)") } } } }
        say("BFS seen \(seen.count)")
        let g = try graph([try Dial.Machine.makeMachine()])
        say("Dial check states \(g.states.count)"); try fuzz("Dial", [try Dial.Machine.makeMachine()], seeds: 5); try fuzz("Ext", [e], seeds: 5); try sendWalk("Ext", e); try sendWalk("Dial", try Dial.Machine.makeMachine())
        for a in [Dial.Machine.Action.set(to: 0), .set(to: 4), .set(to: -1), .pick(k: 3), .pick(k: 2), .set(to: 2)] {
            var m = try Dial.Machine.makeMachine(); let before = m.snapshot
            do { try m.send(a); say("Dial send(\(a)) ok -> \(m.state) inCheck \(g.states.contains(m.snapshot))") } catch { say("Dial send(\(a)) threw \(String("\(error)".prefix(90))) changed \(m.snapshot != before)") }
            let actor = try await MachineActor(machine: try Dial.Machine.makeMachine())
            do { try await actor.send(a); say("  actor send(\(a)) ok -> \(await actor.state)") } catch { say("  actor send(\(a)) threw \(error)") }
        }
    }
}

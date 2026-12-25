@testable import SwiftTLA
import Foundation

func say(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

struct Gen: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}

struct Graph<M: StateMachine> {
    var states: Set<M.Snapshot> = []
    var edges: Set<[M.Snapshot]> = []
    var actions: [M.Action] = []
    var machines: [M] = []
}

func graph<M: StateMachine>(_ starts: [M]) throws -> Graph<M> {
    var g = Graph<M>()
    var seenActions = Set<String>()
    var queue = starts
    for s in starts { g.states.insert(s.snapshot); g.machines.append(s) }
    while let m = queue.popLast() {
        for (a, next) in try m.successors() {
            g.edges.insert([m.snapshot, next.snapshot])
            if seenActions.insert("\(a)").inserted { g.actions.append(a) }
            if g.states.insert(next.snapshot).inserted { queue.append(next); g.machines.append(next) }
        }
    }
    return g
}

struct Tally: CustomStringConvertible {
    var runs = 0, steps = 0, onModel = 0, fallback = 0, errors = 0, outside = 0, nonEdge = 0, refusedChanged = 0, endOutside = 0
    var errorKinds: [String: Int] = [:]
    var description: String {
        "runs \(runs) steps \(steps) onModel \(onModel) fallback \(fallback) errors \(errors) OUTSIDE \(outside) NONEDGE \(nonEdge) REFUSED-CHANGED \(refusedChanged) END-OUTSIDE \(endOutside) kinds \(errorKinds.sorted { $0.key < $1.key }.prefix(6))"
    }
}

/// Drives the app's run loop from every reachable check state with every action the check names (plus `extra`),
/// many seeds. With everyStep the run reports each step, so every step must be a check edge.
func fuzz<M: LiveMachine>(_ name: String, _ starts: [M], extra: [M.Action] = [], seeds: Int = 30, startup: Bool = true) throws {
    let g = try graph(starts)
    let actions = g.actions + extra
    say("CHECK \(name): states \(g.states.count) edges \(g.edges.count) actions \(actions.map { "\($0)" })")
    var t = Tally()
    func shortErr(_ e: Error) -> String { String("\(e)".prefix(90)) }
    for m in g.machines {
        for a in (startup ? [nil] : []) + actions.map(Optional.some) {
            for seed in 0..<seeds {
                var gen = Gen(state: UInt64(seed) &* 7919 &+ 17)
                let picker = ChoicePicker(using: &gen)
                var x = m
                var seq: [M] = []
                var committed = 0
                t.runs += 1
                var viaModel = false
                do {
                    t.fallback += 1
                    try MachineRun.run(&x, input: a, committed: &committed, picking: picker) { _, after in seq.append(after) }
                } catch {
                    t.errors += 1
                    t.errorKinds[(viaModel ? "M:" : "F:") + shortErr(error), default: 0] += 1
                    if committed == 0 && x.snapshot != m.snapshot {
                        t.refusedChanged += 1
                        if t.refusedChanged < 4 { say("  \(name) REFUSED(\(error)) BUT CHANGED on \(a as Any): \(m.snapshot) -> \(x.snapshot)") }
                    }
                }
                t.steps += committed
                var prev = m.snapshot
                for s in seq + [x] where s.snapshot != prev {
                    if !g.states.contains(s.snapshot) { t.outside += 1; if t.outside < 4 { say("  \(name) OUTSIDE after \(a as Any) via \(viaModel ? "model" : "fallback") seq \(seq.count): \(m.snapshot) => \(s.snapshot)") } }
                    else if viaModel && s.snapshot != x.snapshot || viaModel && seq.last?.snapshot == x.snapshot {
                        if !g.edges.contains([prev, s.snapshot]) { t.nonEdge += 1; if t.nonEdge < 4 { say("  \(name) NONEDGE after \(a as Any): \(prev) -> \(s.snapshot)") } }
                    }
                    prev = s.snapshot
                }
                if !g.states.contains(x.snapshot) { t.endOutside += 1 }
            }
        }
    }
    say("APP \(name): \(t)")
}

/// The public API: Machine.send from the initial state, random action sequences.
func sendWalk<M: LiveMachine>(_ name: String, _ start: M, seeds: Int = 50, length: Int = 8) throws {
    let g = try graph([start])
    var bad = 0, sends = 0, thrown = 0, thrownChanged = 0
    var kinds: [String: Int] = [:]
    for seed in 0..<seeds {
        var gen = Gen(state: UInt64(seed) &+ 99)
        var m = start
        for _ in 0..<length {
            let a = g.actions[gen.below(g.actions.count)]
            let before = m.snapshot
            sends += 1
            do { _ = try m.send(a, using: &gen) } catch {
                thrown += 1; kinds[String("\(error)".prefix(70)), default: 0] += 1
                if m.snapshot != before { thrownChanged += 1 }
            }
            if !g.states.contains(m.snapshot) { bad += 1; if bad < 4 { say("  \(name) SEND OUTSIDE: \(m.snapshot)") } }
        }
    }
    say("SEND \(name): sends \(sends) outside \(bad) thrown \(thrown) thrown-with-change \(thrownChanged) \(kinds.sorted { $0.key < $1.key }.prefix(5))")
}

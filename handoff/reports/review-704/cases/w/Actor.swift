@testable import SwiftTLA
import Foundation

actor Dummy: SharedMachineDrainer { func drain() async {} }

final class Box<T>: @unchecked Sendable { var v: T; let l = NSLock(); init(_ v: T) { self.v = v }
    func mod(_ f: (inout T) -> Void) { l.lock(); f(&v); l.unlock() } }

/// Two (or more) tasks sending concurrently to one MachineActor; every handler state and the end state must be check states.
func actorRace<M: ActorMachine>(_ name: String, _ start: M, liveKey: @escaping @Sendable (M.LiveState) -> String,
                                tasks: Int = 4, sends: Int = 6, seeds: Int = 20) async throws where M.Gateway == NoServices, M.Action: Sendable, M.LiveState: Sendable {
    let g = try graph([start])
    var liveKeys = Set<String>()
    for m in g.machines { if let l = try? m._liveState { liveKeys.insert(liveKey(l)) } }
    let actions = g.actions
    var outside = 0, handlerOutside = 0, stopped = 0, refusedSends = 0, okSends = 0, outputs = 0
    for seed in 0..<seeds {
        let seen = Box<[String]>([])
        let back = actions
        let actor = try await MachineActor(machine: start, using: Gen(state: UInt64(seed) + 5)) { out, live, inbox in
            seen.mod { $0.append(liveKey(live)) }
            if seed % 2 == 0, let a = back.first { Task { try? await inbox.send(a) } }
        }
        let counts = Box((0, 0))
        await withTaskGroup(of: Void.self) { group in
            for task in 0..<tasks {
                group.addTask {
                    var gen = Gen(state: UInt64(seed * 31 + task))
                    for _ in 0..<sends {
                        let a = actions[gen.below(actions.count)]
                        do { try await actor.send(a); counts.mod { $0.0 += 1 } } catch { counts.mod { $0.1 += 1 } }
                        await Task.yield()
                    }
                }
            }
        }
        okSends += counts.v.0; refusedSends += counts.v.1
        do { try await actor.settle() } catch { stopped += 1 }
        let end = liveKey(try await actor.model)
        if !liveKeys.contains(end) { outside += 1; if outside < 3 { say("  \(name) ACTOR END OUTSIDE: \(end)") } }
        for k in seen.v { outputs += 1; if !liveKeys.contains(k) { handlerOutside += 1; if handlerOutside < 3 { say("  \(name) HANDLER STATE OUTSIDE: \(k)") } } }
    }
    say("ACTOR \(name): seeds \(seeds) ok \(okSends) refused \(refusedSends) stopped \(stopped) handlerCalls \(outputs) END-OUTSIDE \(outside) HANDLER-OUTSIDE \(handlerOutside)")
}

/// SharedMachine.runHeld from many threads at once.
func sharedThreads<M: ActorMachine>(_ name: String, _ start: M, threads: Int = 8, perThread: Int = 20) throws {
    let g = try graph([start])
    let actions = g.actions
    var gen = Gen(state: 3)
    let shared = SharedMachine(start, picker: ChoicePicker(using: &gen))
    let dummies = (0..<threads).map { _ in Dummy() }
    let res = Box((ok: 0, nilRuns: 0, failed: 0, outside: 0, stepsOutside: 0))
    let gs = g.states
    DispatchQueue.concurrentPerform(iterations: threads) { i in
        var r = Gen(state: UInt64(i) + 77)
        for _ in 0..<perThread {
            let a = actions[r.below(actions.count)]
            let h = shared.runHeld(a, by: dummies[i])
            let snap = shared.machine.snapshot
            res.mod { v in
                if let h { if h.failure == nil { v.ok += 1 } else { v.failed += 1 }
                    for s in h.steps where !gs.contains(s.after.snapshot) { v.stepsOutside += 1 } } else { v.nilRuns += 1 }
                if !gs.contains(snap) { v.outside += 1 }
            }
        }
    }
    say("SHARED \(name): \(res.v) end in check: \(gs.contains(shared.machine.snapshot))")
}

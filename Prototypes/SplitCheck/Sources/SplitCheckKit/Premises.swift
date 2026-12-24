import Foundation
import SwiftTLA

/// What a premise check found (DESIGN.md, Premises; ARGUMENT.md section 3, "Making P1 and P3 independent evidence").
public struct PremiseResult: Sendable, Equatable {
    public enum Name: String, Sendable {
        /// P0 (attack630 A5): the pieces that ran are this system's: the holder copy is the holder with the member
        /// replaced by its stand-in and nothing else changed, and the harness holds the member as the holder does.
        case piecesAreTheSystems = "P0 the pieces are the system's"
        /// P1: every step of the real member in the harness's graph is a step the stand-in can take.
        case standInCoversMember = "P1 stand-in covers the member"
        /// P3: every step of the holder side at the wall is a step the harness environment can take.
        case environmentCoversHolder = "P3 environment covers the holder"
    }

    public let name: Name
    /// Every edge was covered and the search finished within its limit.
    public let held: Bool
    /// Edges of the graph the premise is checked over (harness graph for P1, holder graph for P3; declarations for P0).
    public let edges: Int
    public let uncoveredEdges: Int
    /// States the check visited: product pairs for P1, holder plus harness states for P3.
    public let states: Int
    public let seconds: Double
    /// Why it failed, with a few uncovered edges as a reader sees them.
    public let note: String

    public var summary: String {
        "\(name.rawValue): \(held ? "held" : "FAILED"), \(edges) edges, \(uncoveredEdges) uncovered, \(states) states, "
            + String(format: "%.2f s", seconds) + (note.isEmpty ? "" : "; \(note)")
    }
}

/// The base name of a printed call: `accept` in `accept(number: one, item: blt)`, `flip` in `flip`.
func baseName(_ call: String) -> String {
    String(call.prefix { $0 != "(" })
}

/// The number of top-level elements of a printed array: `[a, b(c, d)]` has 2, `[]` has 0. A value that is not an
/// array counts as 0.
func printedCount(_ value: String?) -> Int {
    guard let value, value.hasPrefix("["), value.hasSuffix("]") else { return 0 }
    let inner = value.dropFirst().dropLast()
    if inner.allSatisfy(\.isWhitespace) { return 0 }
    var depth = 0
    var count = 1
    for character in inner {
        switch character {
        case "(", "[": depth += 1
        case ")", "]": depth -= 1
        case "," where depth == 0: count += 1
        default: break
        }
    }
    return count
}

/// The stand-in's fields under the member's role, as the harness names them: the stand-in alone has `rail`, the
/// harness `kitchen.self.rail`, both `kitchen.rail` by `fieldPath`.
func memberProjection(standInFields: Fields, role: String) -> Set<String> {
    Set(standInFields.keys.map { role + "." + fieldPath($0) })
}

/// A printed value or call without module and type qualifiers: a stand-in's outputs print
/// `taken(number: SplitShared.Buzzer.one)`, a recorded turn `taken(number: one)`.
func unqualified(_ text: String) -> String {
    text.replacingOccurrences(of: #"\b(?:[A-Za-z_][A-Za-z0-9_]*\.)+(?=[A-Za-z_])"#, with: "", options: .regularExpression)
}

/// Whether `action` is an input of `machine`: an `@Action` its sender calls, as against a step inside the model (a
/// process step or turn). Read from the generated machine, never from what a walk has seen: an `ActorMachine`'s
/// `_acceptsArguments` answers false for a step inside the model. A model with no input is not an `ActorMachine`, and
/// none of its steps is an input.
func isInput<Machine: StateMachine>(_ machine: Machine, _ action: Machine.Action) throws -> Bool {
    guard let actor = machine as? any ActorMachine else { return false }
    return try accepts(actor, action)
}

private func accepts<Actor: ActorMachine, Action>(_ machine: Actor, _ action: Action) throws -> Bool {
    guard let typed = action as? Actor.Action else { return false }
    return try machine._acceptsArguments(typed)
}

/// The wall's events in one recorded step of a machine that holds the member under `role` `@Linked`: the messages the
/// step puts into the member's inbox, the member's input delivered from it, the outputs the member queues for its
/// holder, and the outputs taken from its outbox (drains). Texts are as Swift prints them, unqualified.
struct WallEvents {
    var sent: [String] = []
    var input: String?
    var queuedOutputs: [String] = []
    var drained: [String] = []

    init<Machine: StateMachine>(role: String, machine: Machine, action: Machine.Action, successor: Machine) throws {
        guard let turn = try machine._recordedTurn(action, from: machine.snapshot, to: successor.snapshot) else {
            throw ReplayError(description: "\(Machine.self) records no turns: it holds no members.")
        }
        func inside(_ path: String) -> Bool { path == role || path.hasPrefix(role + ".") }
        let events = turn.events
        sent = events.queued.filter { $0.receiver == role && !inside($0.sender) }.map { unqualified($0.text) }
        input = events.delivered.first { $0.receiver == role && !inside($0.sender) }.map { unqualified($0.text) }
        queuedOutputs = events.queued.filter { $0.sender == role && !inside($0.receiver) }.map { unqualified($0.text) }.sorted()
        drained = events.delivered.filter { $0.sender == role && !inside($0.receiver) }.map { unqualified($0.text) }
    }
}

/// Whether a machine holds the member under `role` `@Linked`: it has the member's inbox (every linked member has one;
/// an outbox only when it has outputs). An `@Owned` member has neither.
func holdsLinked(_ fields: Fields, role: String) -> Bool {
    fields.keys.contains { fieldPath($0) == role + ".inputs waiting" }
}

/// P1 in its cheap form: edge inclusion over the harness's own graph.
///
/// Walk the harness (its environment, the real member linked as in the holder) breadth first, carrying for each
/// harness state the set of stand-in states (the stand-in model checked alone) that agree with it on the stand-in's
/// fields under the wall's role. Each harness step is classified by its kind in the machine, never by what the walk
/// has seen (attack630 A1, AttackPhantom):
/// - a delivery from the member's inbox: the member's input is the delivered message;
/// - any other step that changes the member's compared fields or queues an output: the member's own step (internal);
/// - an environment step (a send, a drain of the outbox, the harness's own steps): a stutter for the member.
/// The member's outputs are those it queues for its holder in the step (`queued`); taking one from the outbox later is
/// the environment's step. Output cases the holder drops (`droppedOutputs`, the harness drops the same ones, P0) never
/// reach the wall and are left out of the stand-in's outputs. The step is covered when it is a stutter (no compared
/// field changes, no input, no output: the stand-in need not move), or some stand-in state of the set has a step of
/// the same kind (an input with the same message, or a step that is not an input: `isInput`, read from the stand-in's
/// machine), the same outputs and the same fields after. The stand-in may also take silent steps (not inputs, no
/// output, no compared field changes) at any time. A harness that does not hold the member `@Linked` fails (R5).
///
/// Sound for invariants and step claims by induction on run length, together with P3 (ARGUMENT.md section 3: believed,
/// not machine-checked). It does not cover stuck, stopping, refusals or eventually claims, which never go by pieces.
public func checkStandInCoversMember<Harness: StateMachine, StandIn: StateMachine>(
    harness: [Harness], standIn: [StandIn], role: String, renaming: [Projection.Renaming],
    droppedOutputs: Set<String> = [], maximumStates: Int = 2_000_000
) throws -> PremiseResult {
    let started = Date()
    guard let first = standIn.first else { throw ReplayError(description: "The stand-in has no starting state.") }
    let names = memberProjection(standInFields: try first.fields, role: role)
    func renamed(_ value: String) -> String {
        unqualified(renaming.reduce(value) { $0.replacingOccurrences(of: $1.from, with: $1.to) })
    }
    func project(harness machine: Harness) throws -> Fields {
        var result: Fields = [:]
        for (name, value) in try machine.fields where names.contains(fieldPath(name)) { result[fieldPath(name)] = value }
        return result
    }
    func project(standIn machine: StandIn) throws -> Fields {
        var result: Fields = [:]
        for (name, value) in try machine.fields { result[role + "." + fieldPath(name)] = renamed(value) }
        return result
    }
    func failed(_ note: String, edges: Int = 0, uncovered: Int = 1, states: Int = 0) -> PremiseResult {
        PremiseResult(name: .standInCoversMember, held: false, edges: edges, uncoveredEdges: uncovered, states: states,
                      seconds: Date().timeIntervalSince(started), note: note)
    }
    guard let harnessFirst = harness.first else { return failed("the harness has no starting state") }
    let harnessFields = try harnessFirst.fields
    guard holdsLinked(harnessFields, role: role) else {
        return failed("the harness holds the member @Owned (R5): its inputs and outputs are not the wall's")
    }
    let missing = names.subtracting(harnessFields.keys.map(fieldPath))
    guard missing.isEmpty else {
        return failed("the member in the harness has no field \(missing.sorted().joined(separator: ", "))")
    }

    typealias Key = PairKey<Harness.Snapshot, StandIn.Snapshot>
    var seen: Set<Key> = []
    var queue: [(Harness, [StandIn])] = []
    // Each harness state's steps and each stand-in state's steps, worked out once: a harness state is visited once
    // for each set of stand-in states that matches it.
    typealias HarnessStep = CoverStep<Harness>
    typealias StandInStep = CoverStep<StandIn>
    var harnessSteps: [Harness.Snapshot: (before: Fields, steps: [HarnessStep])] = [:]
    var standInSteps: [StandIn.Snapshot: [StandInStep]] = [:]
    func steps(of machine: Harness) throws -> (before: Fields, steps: [HarnessStep]) {
        if let known = harnessSteps[machine.snapshot] { return known }
        var result: [HarnessStep] = []
        for (action, successor) in try machine.successors() {
            let wall = try WallEvents(role: role, machine: machine, action: action, successor: successor)
            result.append(HarnessStep(action: _reportValue(action), machine: successor,
                                      fields: try project(harness: successor), input: wall.input, isInput: wall.input != nil,
                                      outputs: wall.queuedOutputs))
        }
        let known = (before: try project(harness: machine), steps: result)
        harnessSteps[machine.snapshot] = known
        return known
    }
    func steps(of machine: StandIn) throws -> [StandInStep] {
        if let known = standInSteps[machine.snapshot] { return known }
        let result = try machine.successors().map { action, to in
            StandInStep(action: renamed(_reportValue(action)), machine: to, fields: try project(standIn: to), input: nil,
                        isInput: try isInput(machine, action),
                        outputs: try to.describeEffects(arrivingAt: to.snapshot).map(renamed)
                            .filter { !droppedOutputs.contains(baseName($0)) }.sorted())
        }
        standInSteps[machine.snapshot] = result
        return result
    }
    // The stand-in states reachable by silent steps: steps that are not inputs, give no output and change none of the
    // compared fields (a process moving between its turns). The stand-in may take them at any time without the wall
    // seeing it (weak simulation).
    func silentClosure(_ machines: [StandIn]) throws -> [StandIn] {
        var found: [StandIn.Snapshot: StandIn] = [:]
        var work = machines
        while let machine = work.popLast() {
            guard found[machine.snapshot] == nil else { continue }
            found[machine.snapshot] = machine
            let fields = try project(standIn: machine)
            for step in try steps(of: machine) where step.outputs.isEmpty && step.fields == fields && !step.isInput {
                work.append(step.machine)
            }
        }
        return Array(found.values)
    }
    for machine in harness {
        let projected = try project(harness: machine)
        let matching = try standIn.filter { try project(standIn: $0) == projected }
        guard !matching.isEmpty else {
            return failed("no starting state of the stand-in matches the member's \(projected)")
        }
        let closed = try silentClosure(matching)
        if seen.insert(Key(harness: machine.snapshot, standIns: Set(closed.map(\.snapshot)))).inserted {
            queue.append((machine, closed))
        }
    }

    var edges = 0
    var uncovered = 0
    var examples: [String] = []
    var next = 0
    while next < queue.count {
        let (machine, standIns) = queue[next]
        next += 1
        if seen.count > maximumStates {
            return failed("stopped at \(maximumStates) product states", edges: edges, uncovered: uncovered, states: seen.count)
        }
        let (before, harnessMoves) = try steps(of: machine)
        for step in harnessMoves {
            edges += 1
            var covering: [StandIn] = []
            if step.fields == before, step.input == nil, step.outputs.isEmpty {
                covering = standIns
            } else {
                for from in standIns {
                    for candidate in try steps(of: from)
                        where candidate.fields == step.fields && candidate.outputs == step.outputs
                            && candidate.isInput == step.isInput && (step.input.map { candidate.action == $0 } ?? true) {
                        covering.append(candidate.machine)
                    }
                }
            }
            guard !covering.isEmpty else {
                uncovered += 1
                if examples.count < 3 {
                    examples.append("\(step.action) [\(step.input.map { "input \($0)" } ?? "the member's own step"), "
                        + "outputs \(step.outputs)] from "
                        + before.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))
                }
                continue
            }
            let closed = try silentClosure(covering)
            if seen.insert(Key(harness: step.machine.snapshot, standIns: Set(closed.map(\.snapshot)))).inserted {
                queue.append((step.machine, closed))
            }
        }
    }
    return PremiseResult(name: .standInCoversMember, held: uncovered == 0, edges: edges, uncoveredEdges: uncovered,
                         states: seen.count, seconds: Date().timeIntervalSince(started),
                         note: examples.isEmpty ? "" : "uncovered, e.g. " + examples.joined(separator: "; "))
}

/// P3 in product form: every wall step of the holder side is a step the harness's environment can take in the
/// matching environment state (attack630 A3, AttackEnvGuard2).
///
/// What the member can see of its holder is what arrives in its inbox and when its outputs are taken. So the holder
/// side's wall steps are a send (the messages one step puts into the member's inbox, with the inbox's length before)
/// and a drain (an output taken from the member's outbox). The environment is the harness without the member: its
/// state is the harness's fields outside the member's role (the generated harness's `takingOutputs`, a hand-written
/// harness's `tookOutput`, or none). From the harness graph the kit reads, for each environment state, the sends it
/// makes from each inbox length (its inputs only), the drains it makes and the environment state after each, and the
/// environment's own steps that touch no wall (as `switchTaking`). Enabledness of an environment step depends only on
/// the environment's own fields and the inbox's room (P0 checks the harness has no process and no other member, and
/// the quiet rule does not wait for a linked member's steps or deliveries).
///
/// Then walk the holder side, carrying for each holder state the set of environment states it can be in step with,
/// closed under the environment's own steps. A holder step that touches no wall keeps the set. A send is covered from
/// an environment state that sends the same messages from the same inbox length; a drain from one that takes the same
/// output, or, for a case whose arm is the same code for every payload (`drainArms`: the arm's code, by case), any
/// output of a case with the same arm code (the stand-in may give an output the real member never gives:
/// RedTeamReachable, RedTeamStuckChoice). An arm that is only `try #when(x)` (`drainGuards`: the generated
/// `try #when(takingOutputs)`) is read exactly: the drain is enabled in the environment states where the field `x` is
/// true (or always, for `true`) and changes none. A holder send from a step that is not one of its inputs is uncovered: the
/// environment sends only as its own input. A step no environment state covers is uncovered; P3 holds when none is.
public func checkEnvironmentCoversHolder<Holder: StateMachine, Harness: StateMachine>(
    holder: [Holder], harness: [Harness], role: String, drainArms: [String: String] = [:],
    drainGuards: [String: String] = [:], maximumStates: Int = 2_000_000
) throws -> PremiseResult {
    let started = Date()
    let inbox = role + ".inputs waiting"
    func environment(_ fields: Fields) -> Fields {
        var result: Fields = [:]
        for (name, value) in fields {
            let path = fieldPath(name)
            if path != role && !path.hasPrefix(role + ".") { result[path] = value }
        }
        return result
    }
    func inboxLength(_ fields: Fields) -> Int { printedCount(fields.first { fieldPath($0.key) == inbox }?.value) }
    func drainKey(_ output: String) -> String {
        drainArms[baseName(output)].map { "arm " + $0 } ?? "output " + output
    }
    func failed(_ note: String) -> PremiseResult {
        PremiseResult(name: .environmentCoversHolder, held: false, edges: 0, uncoveredEdges: 0, states: 0,
                      seconds: Date().timeIntervalSince(started), note: note)
    }
    guard let harnessFirst = harness.first else { return failed("the harness has no starting state") }
    guard holdsLinked(try harnessFirst.fields, role: role) else {
        return failed("the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the "
            + "harness's turns")
    }

    // The environment's steps, from the harness graph.
    var sends: [EnvironmentSend: Set<Fields>] = [:]
    var drains: [EnvironmentDrain: Set<Fields>] = [:]
    var own: [Fields: Set<Fields>] = [:]
    var harnessSeen = Set(harness.map(\.snapshot))
    var harnessQueue = harness
    var harnessNext = 0
    var harnessComplete = true
    while harnessNext < harnessQueue.count {
        if harnessSeen.count > maximumStates { harnessComplete = false; break }
        let machine = harnessQueue[harnessNext]
        harnessNext += 1
        let before = try machine.fields
        let environmentBefore = environment(before)
        for (action, successor) in try machine.successors() {
            let wall = try WallEvents(role: role, machine: machine, action: action, successor: successor)
            let environmentAfter = environment(try successor.fields)
            if !wall.sent.isEmpty, wall.drained.isEmpty, try isInput(machine, action) {
                sends[EnvironmentSend(environment: environmentBefore, inboxLength: inboxLength(before), messages: wall.sent),
                      default: []].insert(environmentAfter)
            } else if wall.sent.isEmpty, wall.drained.count == 1 {
                drains[EnvironmentDrain(environment: environmentBefore, key: drainKey(wall.drained[0])), default: []]
                    .insert(environmentAfter)
            } else if wall.sent.isEmpty, wall.drained.isEmpty, environmentAfter != environmentBefore {
                own[environmentBefore, default: []].insert(environmentAfter)
            }
            if harnessSeen.insert(successor.snapshot).inserted { harnessQueue.append(successor) }
        }
    }
    func closed(_ states: Set<Fields>) -> Set<Fields> {
        var result: Set<Fields> = []
        var work = Array(states)
        while let state = work.popLast() {
            guard result.insert(state).inserted else { continue }
            work += own[state] ?? []
        }
        return result
    }

    // The holder side, in step with the environment.
    var edges = 0
    var uncovered = 0
    var examples: [String] = []
    var sendsOutsideInputs = 0
    let start = closed(Set(try harness.map { environment(try $0.fields) }))
    var seen: Set<EnvironmentPair<Holder.Snapshot>> = []
    var queue: [(Holder, Set<Fields>)] = []
    for machine in holder where seen.insert(EnvironmentPair(holder: machine.snapshot, environments: start)).inserted {
        queue.append((machine, start))
    }
    var holderComplete = true
    var next = 0
    while next < queue.count {
        if seen.count > maximumStates { holderComplete = false; break }
        let (machine, environments) = queue[next]
        next += 1
        let before = try machine.fields
        for (action, successor) in try machine.successors() {
            edges += 1
            let wall = try WallEvents(role: role, machine: machine, action: action, successor: successor)
            var after: Set<Fields> = []
            var what = ""
            if wall.sent.isEmpty && wall.drained.isEmpty {
                after = environments
            } else if !wall.sent.isEmpty, !(try isInput(machine, action)) {
                // The environment sends only as its own input, which waits for its system to be quiet; a send from a
                // process step or an output handler need not wait.
                sendsOutsideInputs += 1
                what = "sends \(wall.sent) from a step that is not an input"
            } else if !wall.sent.isEmpty, wall.drained.isEmpty {
                let length = inboxLength(before)
                for state in environments {
                    after.formUnion(sends[EnvironmentSend(environment: state, inboxLength: length, messages: wall.sent)] ?? [])
                }
                what = "sends \(wall.sent) with \(length) waiting"
            } else if wall.sent.isEmpty, wall.drained.count == 1, let guardField = drainGuards[baseName(wall.drained[0])] {
                // The arm is only `try #when(x)`: enabled where `x` holds, and it changes nothing.
                after = environments.filter { guardField == "true" || $0[guardField] == "true" }
                what = "takes the output \(wall.drained[0])"
            } else if wall.sent.isEmpty, wall.drained.count == 1 {
                for state in environments {
                    after.formUnion(drains[EnvironmentDrain(environment: state, key: drainKey(wall.drained[0]))] ?? [])
                }
                what = "takes the output \(wall.drained[0])"
            } else {
                what = "sends \(wall.sent) and takes \(wall.drained) in one step"
            }
            guard !after.isEmpty else {
                uncovered += 1
                if examples.count < 3 {
                    examples.append("\(_reportValue(action)) \(what), environment in "
                        + environments.map { $0.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ") }
                            .sorted().map { "[\($0)]" }.joined(separator: " or "))
                }
                continue
            }
            let environmentsAfter = closed(after)
            if seen.insert(EnvironmentPair(holder: successor.snapshot, environments: environmentsAfter)).inserted {
                queue.append((successor, environmentsAfter))
            }
        }
    }
    var notes: [String] = []
    if sendsOutsideInputs > 0 {
        notes.append("\(sendsOutsideInputs) holder sends come from a process step or an output handler")
    }
    if !examples.isEmpty { notes.append("uncovered, e.g. " + examples.joined(separator: "; ")) }
    if !holderComplete || !harnessComplete { notes.append("stopped at \(maximumStates) states") }
    return PremiseResult(name: .environmentCoversHolder,
                         held: uncovered == 0 && holderComplete && harnessComplete, edges: edges,
                         uncoveredEdges: uncovered, states: seen.count + harnessSeen.count,
                         seconds: Date().timeIntervalSince(started), note: notes.joined(separator: "; "))
}

/// An environment's send: from its own state and the inbox's length, the messages it puts in one step.
struct EnvironmentSend: Hashable {
    let environment: Fields
    let inboxLength: Int
    let messages: [String]
}

/// An environment's drain: from its own state, the output it takes (or the arm that takes it).
struct EnvironmentDrain: Hashable {
    let environment: Fields
    let key: String
}

/// A holder state with the environment states it can be in step with.
struct EnvironmentPair<Snapshot: Hashable>: Hashable {
    let holder: Snapshot
    let environments: Set<Fields>
}

/// A harness state with the stand-in states that match it.
struct PairKey<Harness: Hashable, StandIn: Hashable>: Hashable {
    let harness: Harness
    let standIns: Set<StandIn>
}

/// One step of a machine, as P1 compares it: the action as printed, the machine after, the compared fields after,
/// the member's input (harness steps only), whether the step is an input, and its outputs.
struct CoverStep<Machine> {
    let action: String
    let machine: Machine
    let fields: Fields
    let input: String?
    /// The step is an input of the member (harness: a delivery from its inbox; stand-in: `isInput`).
    let isInput: Bool
    let outputs: [String]
}

import Foundation
import SwiftTLA

/// What a premise check found (DESIGN.md, Premises; ARGUMENT.md section 3, "Making P1 and P3 independent evidence").
public struct PremiseResult: Sendable, Equatable {
    public enum Name: String, Sendable {
        /// P1: every step of the real member in the harness's graph is a step the stand-in can take.
        case standInCoversMember = "P1 stand-in covers the member"
        /// P3: every step of the holder side at the wall is a step the harness environment can take.
        case environmentCoversHolder = "P3 environment covers the holder"
    }

    public let name: Name
    /// Every edge was covered and the search finished within its limit.
    public let held: Bool
    /// Edges of the graph the premise is checked over (harness graph for P1, holder graph for P3).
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

/// The top-level elements of a printed array: `[a, b(c, d)]` is `a` and `b(c, d)`. A value that is not an array has
/// none.
func printedElements(_ value: String?) -> [String] {
    guard let value, value.hasPrefix("["), value.hasSuffix("]") else { return [] }
    var elements: [String] = []
    var current = ""
    var depth = 0
    for character in value.dropFirst().dropLast() {
        switch character {
        case "(", "[": depth += 1
        case ")", "]": depth -= 1
        default: break
        }
        if character == ",", depth == 0 {
            elements.append(current.trimmingCharacters(in: .whitespaces))
            current = ""
        } else {
            current.append(character)
        }
    }
    let last = current.trimmingCharacters(in: .whitespaces)
    if !last.isEmpty { elements.append(last) }
    return elements
}

/// A printed value or call without module and type qualifiers: a stand-in's outputs print
/// `taken(number: SplitShared.Buzzer.one)`, a recorded turn `taken(number: one)`.
func unqualified(_ text: String) -> String {
    text.replacingOccurrences(of: #"\b(?:[A-Za-z_][A-Za-z0-9_]*\.)+(?=[A-Za-z_])"#, with: "", options: .regularExpression)
}

/// The call a harness send action puts at the door: `sendAccept(number: one, item: blt)` sends
/// `accept(number: one, item: blt)`. Nil for any other action.
func sentCall(_ action: String) -> String? {
    guard action.hasPrefix("send"), action.count > 4 else { return nil }
    let name = action.dropFirst(4)
    return name.prefix(1).lowercased() + name.dropFirst()
}

/// P1 in its cheap form: edge inclusion over the harness's own graph.
///
/// Walk the harness (any sender, the real member) breadth first, carrying for each harness state the set of stand-in
/// states (the stand-in model checked alone) that agree with it on the stand-in's fields under the wall's role. Each
/// harness step is one of:
/// - the member's own step (`_inside_<role>(…)`): internal;
/// - an environment step that takes the message at the front of the door: the member's input is that message (the
///   kit learns which call each door element is from the send action that put it there);
/// - another environment step: no input.
/// The member's outputs in the step come from its recorded turn. Output cases the holder drops (`droppedOutputs`, the
/// harness drops the same ones) never reach the wall and are left out of the stand-in's outputs. The step is covered when it is a stutter (no
/// stand-in field changes, no input, no output: the stand-in need not move), or some stand-in state of the set has a
/// step with the same input (for an internal step: a step that is not an input), the same outputs and the same
/// fields after. The stand-in states that cover it are carried on.
///
/// Sound for invariants and step claims by induction on run length (ARGUMENT.md section 3: believed, not
/// machine-checked). It does not cover stuck, stopping, refusals or eventually claims, which never go by pieces.
public func checkStandInCoversMember<Harness: StateMachine, StandIn: StateMachine>(
    harness: [Harness], standIn: [StandIn], role: String, renaming: [Projection.Renaming], door: String = "door",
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
    func doorOf(_ machine: Harness) throws -> [String] {
        printedElements(try machine.fields.first { fieldPath($0.key) == door }?.value)
    }
    func failed(_ note: String, edges: Int = 0, uncovered: Int = 1, states: Int = 0) -> PremiseResult {
        PremiseResult(name: .standInCoversMember, held: false, edges: edges, uncoveredEdges: uncovered, states: states,
                      seconds: Date().timeIntervalSince(started), note: note)
    }
    let harnessNames = Set(try harness.first.map { try $0.fields.keys.map(fieldPath) } ?? [])
    let missing = names.subtracting(harnessNames)
    guard missing.isEmpty else {
        return failed("the member in the harness has no field \(missing.sorted().joined(separator: ", "))")
    }
    let internalPrefix = "_inside_\(role)("

    // Which call each door element is, learned from the send action that put it there, and the member's input
    // actions by base name (a stand-in step with one of these names is an input, never internal).
    var calls: [String: String] = [:]
    var inputNames: Set<String> = []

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
        let doorBefore = try doorOf(machine)
        var result: [HarnessStep] = []
        for (action, successor) in try machine.successors() {
            let printed = _reportValue(action)
            let doorAfter = try doorOf(successor)
            if let call = sentCall(printed), doorAfter.count == doorBefore.count + 1, let added = doorAfter.last {
                calls[added] = unqualified(call)
                inputNames.insert(baseName(unqualified(call)))
            }
            var input: String?
            if !printed.hasPrefix(internalPrefix), let front = doorBefore.first, Array(doorBefore.dropFirst()) == doorAfter {
                input = calls[front] ?? "unknown message \(front)"
            } else if let delivered = try memberInput(of: role, in: machine, action: action, to: successor) {
                // A harness that holds the member `@Linked` (R5): the input is the delivery from its inbox.
                input = delivered
                inputNames.insert(baseName(delivered))
            }
            result.append(HarnessStep(action: printed, machine: successor, fields: try project(harness: successor),
                                      input: input,
                                      outputs: try memberOutputs(of: role, in: machine, action: action, to: successor)
                                          .map(unqualified)))
        }
        let known = (before: try project(harness: machine), steps: result)
        harnessSteps[machine.snapshot] = known
        return known
    }
    func steps(of machine: StandIn) throws -> [StandInStep] {
        if let known = standInSteps[machine.snapshot] { return known }
        let result = try machine.successors().map { action, to in
            StandInStep(action: renamed(_reportValue(action)), machine: to, fields: try project(standIn: to), input: nil,
                        outputs: try to.describeEffects(arrivingAt: to.snapshot).map(renamed)
                            .filter { !droppedOutputs.contains(baseName($0)) }.sorted())
        }
        standInSteps[machine.snapshot] = result
        return result
    }
    // The stand-in states reachable by silent steps: internal steps that give no output and change none of the
    // compared fields (a process moving between its turns, as the stand-in's `look` that the member takes too). The
    // stand-in may take them at any time without the wall seeing it (weak simulation).
    func silentClosure(_ machines: [StandIn]) throws -> [StandIn] {
        var found: [StandIn.Snapshot: StandIn] = [:]
        var work = machines
        while let machine = work.popLast() {
            guard found[machine.snapshot] == nil else { continue }
            found[machine.snapshot] = machine
            let fields = try project(standIn: machine)
            for step in try steps(of: machine)
                where step.outputs.isEmpty && step.fields == fields && !inputNames.contains(baseName(step.action)) {
                work.append(step.machine)
            }
        }
        return Array(found.values)
    }
    // The environment can send every message from a starting state: its first steps name every input of the member,
    // before any silent closure needs to tell inputs from internal steps.
    for machine in harness { _ = try steps(of: machine) }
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
                    for candidate in try steps(of: from) where candidate.fields == step.fields && candidate.outputs == step.outputs {
                        let matches = step.input.map { candidate.action == $0 }
                            ?? !inputNames.contains(baseName(candidate.action))
                        if matches { covering.append(candidate.machine) }
                    }
                }
            }
            guard !covering.isEmpty else {
                uncovered += 1
                if examples.count < 3 {
                    examples.append("\(step.action) [input \(step.input ?? "none"), outputs \(step.outputs)] from "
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

/// The message delivered from the member's inbox in one step of a machine that holds it `@Linked`, as Swift prints
/// the call, unqualified. Nil when the step delivers none.
func memberInput<Machine: StateMachine>(of role: String, in machine: Machine, action: Machine.Action, to successor: Machine)
    throws -> String? {
    try machine._recordedTurn(action, from: machine.snapshot, to: successor.snapshot)?.events.delivered
        .first { $0.receiver == role && $0.sender != role && !$0.sender.hasPrefix(role + ".") }.map { unqualified($0.text) }
}

/// The outputs the member under `role` gave in one step of a machine that holds it, as Swift prints them, sorted:
/// those an `@Owned` member's holder handled in the step, and those a `@Linked` member queued for its holder. A
/// handler taking a `@Linked` member's output from its outbox (a drain) is the environment's step, not the member's:
/// its output was given, and counted, when it was queued.
func memberOutputs<Machine: StateMachine>(of role: String, in machine: Machine, action: Machine.Action, to successor: Machine)
    throws -> [String] {
    guard let turn = try machine._recordedTurn(action, from: machine.snapshot, to: successor.snapshot) else {
        throw ReplayError(description: "\(Machine.self) records no turns: it holds no members.")
    }
    let events = turn.events
    let drained = events.delivered.filter { $0.sender == role }
    var outputs = events.moves.compactMap(\.output).filter { $0.sender == role && !drained.contains($0) }.map(\.text)
    outputs += events.queued.filter { $0.sender == role && $0.receiver != role && !$0.receiver.hasPrefix(role + ".") }
        .map(\.text)
    return outputs.sorted()
}

/// P3 in its cheap form: edge inclusion of the holder's wall steps in the harness environment's steps.
///
/// What the member can see of its holder is what arrives in its inbox and when its outputs are taken. So the holder
/// side's wall steps are: a send (the messages the step puts into the member's inbox, with the inbox's length
/// before) and a drain (an output taken from the member's outbox). The harness environment's steps are read from the
/// harness graph the same way: a send is a step that lengthens the door, named by the harness's send action
/// (`sendAccept(number: one, item: blt)` sends `accept(number: one, item: blt)`, one message per step), or, for a
/// harness that holds the member `@Linked` (R5), the messages a step queues for the member; a drain is a delivery
/// from the member's outbox, and for a harness that holds the member `@Linked`, a drain of any case its handler keeps
/// (`try #when(true)`: it takes the case whenever it waits; `droppedOutputs` are the cases it drops). Judging drains by
/// the harness graph alone would fail P3 wherever the stand-in gives an output the real member never does
/// (RedTeamReachable, RedTeamStuckChoice). P3 holds when every holder wall step is an environment step.
///
/// A harness that holds the member `@Owned` fails P3 outright (R5: its outputs never wait, and it takes inputs at
/// other times than the real system, RedTeamOutbox); the edges are still counted. A holder send from a step that is
/// not an input (a process step, an output handler) is uncovered: the environment sends only as the harness's own
/// input, which waits for the system to be quiet. The environment's enabledness is otherwise not compared with the
/// member's state: both the holder's inputs and the environment's are the outermost model's inputs, under the same
/// quiet rule (an assumption of the cheap form).
public func checkEnvironmentCoversHolder<Holder: StateMachine, Harness: StateMachine>(
    holder: [Holder], harness: [Harness], role: String, door: String = "door", droppedOutputs: Set<String> = [],
    maximumStates: Int = 2_000_000
) throws -> PremiseResult {
    let started = Date()
    typealias Send = SendEvent
    let inbox = role + ".inputs waiting"
    let outbox = role + ".outputs waiting"
    func value(_ fields: Fields, _ path: String) -> String? {
        fields.first { fieldPath($0.key) == path }?.value
    }
    func explore<Machine: StateMachine>(_ initial: [Machine], _ visit: (Machine, Machine.Action, Machine) throws -> Void)
        throws -> (states: Int, complete: Bool) {
        var seen = Set(initial.map(\.snapshot))
        var queue = initial
        var next = 0
        while next < queue.count {
            if seen.count > maximumStates { return (seen.count, false) }
            let machine = queue[next]
            next += 1
            for (action, successor) in try machine.successors() {
                try visit(machine, action, successor)
                if seen.insert(successor.snapshot).inserted { queue.append(successor) }
            }
        }
        return (seen.count, true)
    }

    var environmentSends: Set<Send> = []
    var environmentDrains: Set<String> = []
    let harnessSearch = try explore(harness) { machine, action, successor in
        let before = try machine.fields
        let after = try successor.fields
        let doorBefore = printedCount(value(before, door))
        let doorAfter = printedCount(value(after, door))
        if doorAfter == doorBefore + 1, let call = sentCall(_reportValue(action)) {
            environmentSends.insert(Send(before: doorBefore, messages: [unqualified(call)]))
        }
        if let turn = try machine._recordedTurn(action, from: machine.snapshot, to: successor.snapshot) {
            // A harness that holds the member `@Linked` (R5) sends into its inbox as the holder does.
            let sent = turn.events.queued.filter { $0.receiver == role }.map { unqualified($0.text) }
            if !sent.isEmpty {
                environmentSends.insert(Send(before: printedCount(value(before, inbox)), messages: sent))
            }
            for message in turn.events.delivered where message.sender == role {
                environmentDrains.insert(unqualified(message.text))
            }
        }
    }
    var edges = 0
    var uncovered = 0
    var examples: [String] = []
    var drainsInOwnedHarness = 0
    var sendsOutsideInputs = 0
    // A `@Linked` member has an inbox (and an outbox only when it has outputs); an `@Owned` one has neither.
    let harnessHoldsLinked = try harness.first.map { try value($0.fields, inbox) != nil || value($0.fields, outbox) != nil } ?? false
    let holderSearch = try explore(holder) { machine, action, successor in
        edges += 1
        guard let turn = try machine._recordedTurn(action, from: machine.snapshot, to: successor.snapshot) else { return }
        let sent = turn.events.queued.filter { $0.receiver == role }.map { unqualified($0.text) }
        var covered = true
        var what = ""
        if !sent.isEmpty {
            let send = Send(before: printedCount(value(try machine.fields, inbox)), messages: sent)
            let printed = _reportValue(action)
            if printed.hasPrefix("_inside_") || printed.hasPrefix("deliver_") {
                // The environment sends only as the harness's own input, which waits for the system to be quiet; a
                // send from a process step or an output handler need not wait.
                covered = false
                sendsOutsideInputs += 1
                what = "sends \(sent) from a step that is not an input"
            } else if !environmentSends.contains(send) {
                covered = false
                what = "sends \(sent) with \(send.before) waiting"
            }
        }
        // The harness's handler takes each case it keeps whenever it waits in the outbox (`try #when(true)`), so the
        // environment can drain any kept output at any time; a case the harness drops never waits, so the holder
        // taking it is uncovered. A drain seen in the harness graph is covered either way.
        for drained in turn.events.delivered
            where drained.sender == role && !environmentDrains.contains(unqualified(drained.text))
                && !(harnessHoldsLinked && !droppedOutputs.contains(baseName(unqualified(drained.text)))) {
            covered = false
            if !harnessHoldsLinked { drainsInOwnedHarness += 1 }
            what += (what.isEmpty ? "" : "; ") + "takes the output \(drained.text)"
        }
        if !covered {
            uncovered += 1
            if examples.count < 3 { examples.append("\(_reportValue(action)) \(what)") }
        }
    }
    var notes: [String] = []
    if !harnessHoldsLinked {
        notes.append("the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the "
            + "harness's turns, so P3 fails whatever the edges say; \(drainsInOwnedHarness) holder drains have no "
            + "environment step")
    }
    if sendsOutsideInputs > 0 {
        notes.append("\(sendsOutsideInputs) holder sends come from a process step or an output handler")
    }
    if !examples.isEmpty { notes.append("uncovered, e.g. " + examples.joined(separator: "; ")) }
    if !holderSearch.complete || !harnessSearch.complete { notes.append("stopped at \(maximumStates) states") }
    return PremiseResult(name: .environmentCoversHolder,
                         held: harnessHoldsLinked && uncovered == 0 && holderSearch.complete && harnessSearch.complete,
                         edges: edges,
                         uncoveredEdges: uncovered, states: holderSearch.states + harnessSearch.states,
                         seconds: Date().timeIntervalSince(started), note: notes.joined(separator: "; "))
}

/// A harness state with the stand-in states that match it.
struct PairKey<Harness: Hashable, StandIn: Hashable>: Hashable {
    let harness: Harness
    let standIns: Set<StandIn>
}

/// Messages put into the member's inbox in one step, with the inbox's length before.
struct SendEvent: Hashable {
    let before: Int
    let messages: [String]
}

/// One step of a machine, as P1 compares it: the action as printed, the machine after, the compared fields after,
/// the member's input (harness steps only) and its outputs.
struct CoverStep<Machine> {
    let action: String
    let machine: Machine
    let fields: Fields
    let input: String?
    let outputs: [String]
}

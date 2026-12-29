@testable import SwiftTLA
import Testing

// One wiring of a linked shape, made into both the composer's composition and a running system of actors: the same
// models, the same ports, the same routes. Each composer mailbox is one runtime `LinkChannel<Routed>` that every member
// takes from under its own number, so a message is taken by the member it names, exactly as the composer's
// `LinkedMessage.receiver` says (a member's outbox carries its outputs to its holder and its answers to its callers).

/// A message on its way, as the wiring writes it: the member that takes it and the message as that member's input.
struct Routed: Sendable {
    let receiver: Int
    let input: any Hashable & Sendable

    init(to receiver: Int, _ input: some Hashable & Sendable) {
        self.receiver = receiver
        self.input = input
    }

    /// The composer's spelling of the same message.
    var composed: LinkedMessage { LinkedMessage(to: receiver, input) }
}

/// Where one of a model's links leads, and the message each thing said there becomes. The holder's wiring.
struct ShapePort<Said: Sendable>: Sendable {
    /// Nil: the link leaves the system (the top model's outputs), or the variant never uses it.
    let box: LinkedBox?
    let route: @Sendable (Said) -> Routed

    /// The top model's outputs: they leave the system and are not state.
    static var leaves: ShapePort { ShapePort(box: nil) { _ in preconditionFailure("Nothing is routed out of the system.") } }
    /// A link the variant has no use for (its `_sends` is 0 there).
    static var unused: ShapePort {
        ShapePort(box: nil) { _ in preconditionFailure("A model said something on a link it does not have.") }
    }

    static func to(_ box: LinkedBox, _ route: @escaping @Sendable (Said) -> Routed) -> ShapePort {
        ShapePort(box: box, route: route)
    }

    var composed: LinkedPort<Said> {
        let route = route
        return LinkedPort(box: box) { route($0).composed }
    }
}

/// One member running on its actor.
struct RunningMember: Sendable {
    let start: @Sendable () -> Void
    let value: @Sendable () async -> any Hashable & Sendable
}

/// A shape's composition, and how to run it on actors.
struct ShapeSystem {
    /// Makes member `number`'s actor, named `name`, in `system`, taking from and sending to `boxes` (one per composer
    /// mailbox, in the composer's numbering).
    typealias Runner = @Sendable (_ number: Int, _ name: String, _ system: LinkSystem, _ boxes: [LinkChannel<Routed>]) async
        -> RunningMember

    private(set) var composition: LinkedComposition
    private(set) var runners: [Runner]

    var members: [LinkedMember] { composition.members }

    init<Top: _LinkedModel & Hashable & TLAValueConvertible>(
        _ top: Top, inputs: [Top._Input], ports: [ShapePort<Top._Said>]
    ) where Top._Input: Hashable & TLAValueConvertible {
        composition = LinkedComposition(top, inputs: inputs, ports: ports.map(\.composed))
        runners = [Self.runner(top, inputs: inputs, ports: ports)]
    }

    @discardableResult
    mutating func link<Model: _LinkedModel & Hashable & TLAValueConvertible>(
        _ model: Model, role: String, heldBy holder: Int, within: [String] = [], capacity: Int = 1,
        outputsHandler: String, ports: [ShapePort<Model._Said>]
    ) -> Int where Model._Input: Hashable & TLAValueConvertible {
        runners.append(Self.runner(model, inputs: [], ports: ports))
        return composition.link(model, role: role, heldBy: holder, within: within, capacity: capacity,
                                outputsHandler: outputsHandler, ports: ports.map(\.composed))
    }

    /// A member's actor. Its deliveries are, first, the top's inputs (the app's calls, each made once before the
    /// system starts, in a mailbox only the top takes from), then every composer mailbox under its own number. A link
    /// that leaves the system, or that the variant does not use, goes to a mailbox nobody takes from, with room for
    /// every message a run can put there (the composer does not check room on it).
    private static func runner<Model: _LinkedModel & Hashable>(
        _ model: Model, inputs: [Model._Input], ports: [ShapePort<Model._Said>]
    ) -> Runner where Model._Input: Hashable {
        { number, name, system, boxes in
            let actor = LinkedActor(model, name: name, system: system)
            var taking: [LinkInbox<Model._Input>] = []
            if !inputs.isEmpty {
                let app = LinkChannel<Model._Input>(capacity: inputs.count, in: system)
                var woken = LinkWoken()
                for input in inputs { app.commit(input, into: &woken) }
                taking.append(LinkInbox(app))
            }
            for box in boxes {
                taking.append(LinkInbox(box, as: number) { routed in
                    guard let input = routed.input as? Model._Input else {
                        preconditionFailure("A message is routed to a member of another type.")
                    }
                    return input
                })
            }
            let away = LinkChannel<Model._Said>(capacity: 16, in: system)
            let links = ports.map { port -> LinkPort<Model._Said> in
                guard let box = port.box else { return LinkPort(away) { $0 } }
                return LinkPort(boxes[box.index], port.route)
            }
            await actor.connect(inboxes: taking, ports: links)
            return RunningMember(start: { actor.start() }, value: { await actor.model })
        }
    }

    /// Each member's actor name: its path, as the composer labels its steps (the top is `top`).
    var names: [String] {
        members.indices.map { member in
            var path: [String] = []
            var at = member
            while let holder = members[at].holder, let role = members[at].role {
                path.insert(role, at: 0)
                at = holder
            }
            return path.isEmpty ? "top" : path.joined(separator: "_")
        }
    }

    /// The running system, before it starts.
    struct Running {
        let system: LinkSystem
        let boxes: [LinkChannel<Routed>]
        let members: [RunningMember]

        func start() { for member in members { member.start() } }

        /// The state now, in the composer's terms.
        func state() async -> LinkedState {
            var values: [AnyHashable] = []
            for member in members { values.append(AnyHashable(await member.value())) }
            return LinkedState(values: values, queues: boxes.map { $0.messages.map(\.composed) })
        }
    }

    func running(observer: LinkObserver? = nil) async -> Running {
        let system = LinkSystem(observer: observer)
        let boxes = (0..<(members.count - 1) * 2).map { box in
            LinkChannel<Routed>(capacity: members[box / 2 + 1].capacity, in: system, addressee: { $0.receiver })
        }
        let names = names
        var running: [RunningMember] = []
        for (number, runner) in runners.enumerated() {
            running.append(await runner(number, names[number], system, boxes))
        }
        return Running(system: system, boxes: boxes, members: running)
    }
}

/// What `settle()` answers for a running shape: it went quiet, or why it stopped. It waits for that condition, not for
/// a short fixed time, so a slow machine only makes it slower. If the shape has not settled after `watchdog` seconds,
/// which no run here comes near, it records every member's value and every mailbox's messages and waiting senders
/// (what a stall waits on), stops the system and fails.
func settled(_ running: ShapeSystem.Running, watchdog: Double = 90) async -> Result<Void, LinkStop> {
    enum Ended: Sendable { case settled(Result<Void, LinkStop>), timedOut }
    let system = running.system
    let first = await withTaskGroup(of: Ended.self) { group -> Ended in
        group.addTask {
            do throws(LinkStop) {
                try await system.settle()
                return .settled(.success(()))
            } catch {
                return .settled(.failure(error))
            }
        }
        group.addTask {
            try? await Task.sleep(for: .seconds(watchdog))
            return .timedOut
        }
        let first = await group.next() ?? .timedOut
        if case .settled = first { group.cancelAll() }
        else {
            var lines: [String] = []
            for (number, member) in running.members.enumerated() { lines.append("member \(number): \(await member.value())") }
            for (number, box) in running.boxes.enumerated() {
                let blocked = box.state.withLock { $0.blocked.count }
                lines.append("box \(number): \(box.messages), senders waiting for room \(blocked)")
            }
            Issue.record("the system did not settle in \(Int(watchdog)) s; what it waits on:\n\(lines.joined(separator: "\n"))")
            system.stop(.stillRunning(model: "watchdog"))
        }
        while let rest = await group.next() { if case .settled = rest, case .timedOut = first { return rest } }
        return first
    }
    switch first {
    case .settled(let answer): return answer
    case .timedOut: return .failure(.stillRunning(model: "watchdog"))
    }
}

/// Every step an observer heard, as it heard them.
final class StepLog: Sendable {
    let steps = LinkLock<[LinkObservedStep]>([])
    var observer: LinkObserver { { step in self.steps.withLock { $0.append(step) } } }
}

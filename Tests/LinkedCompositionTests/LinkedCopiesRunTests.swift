@testable import SwiftTLA
import Testing

/// The actors run the linked-copies shapes as the composer composes them: each copy runs on an actor of its own from
/// the step that inserts it, and a copy removed and inserted again in one step starts fresh with empty mailboxes.
/// Every run ends in a state where the composer's graph has no step.
@Suite("Linked copies run on actors within the composer's graph", .timeLimit(.minutes(2)))
struct LinkedCopiesRunTests {
    @Test(arguments: ["T_LC_NNN", "WO_LC_NNN", "T_LC_Reopen"])
    func runsEndWhereTheComposerHasNoStep(_ name: String) async throws {
        let composition = LinkedShapes.copiesComposition(name)
        let graph = try composition.explore()
        let stepping = Set(graph.edges.map(\.from))
        let ends = Dictionary(graph.states.indices.filter { !stepping.contains($0) }.map {
            (TLAValue.record(composition.formal(graph.states[$0])), $0)
        }, uniquingKeysWith: { first, _ in first })
        var reached: Set<Int> = []
        for _ in 0..<300 {
            let run = await LinkedShapes.copiesRun(name)
            run.start()
            do throws(LinkStop) {
                try await run.system.settle()
            } catch {
                Issue.record("\(name): the run stopped: \(error)")
                return
            }
            let end = TLAValue.record(composition.formal(await run.state(composition)))
            guard let index = ends[end] else {
                Issue.record("\(name): the run ended where the composer has a step, or in a state it does not reach: \(end)")
                return
            }
            reached.insert(index)
        }
        print("\(name): 300 runs ended in \(reached.count) of the composer's \(ends.count) states with no step")
    }

    /// Heard by an observer, each run is a path of the composer's graph, step by step: from a state the steps before
    /// reached, a step of the same member that takes the message the observer names and leaves every mailbox as the
    /// observed puts leave it, a copy's removal emptying both of its mailboxes. The path ends where the run ended.
    @Test(arguments: ["T_LC_NNN", "WO_LC_NNN", "T_LC_Reopen"])
    func observedRunIsAPathOfTheComposersGraph(_ name: String) async throws {
        let composition = LinkedShapes.copiesComposition(name)
        _ = try composition.explore()
        for _ in 0..<100 {
            let log = StepLog()
            let run = await LinkedShapes.copiesRun(name, observer: log.observer)
            run.start()
            do throws(LinkStop) {
                try await run.system.settle()
            } catch {
                Issue.record("\(name): the run stopped: \(error)")
                return
            }
            let end = TLAValue.record(composition.formal(await run.state(composition)))
            let steps = log.steps.withLock { $0 }.sorted { $0.sequence < $1.sequence }
            guard Self.replay(steps, ending: end, run: run, composition, name) else { return }
        }
    }

    private static func replay(_ steps: [LinkObservedStep], ending end: TLAValue, run: CopiesRun,
                               _ composition: LinkedComposition, _ name: String) -> Bool {
        // Each copy's mailboxes, by the composer's number of the copy: box 2(n-1) is copy n's inbox, 2(n-1)+1 its outbox.
        var boxes: [ObjectIdentifier: Int] = [:]
        var copyOf: [String: Int] = [:]
        for (id, inbox, outbox) in run.mailboxes() {
            guard let number = composition.copies.number(LinkedCopyAddress(family: 0, id: id)) else {
                Issue.record("\(name): a copy the composer never numbered")
                return false
            }
            boxes[inbox] = LinkedBox.inbox(of: number).index
            boxes[outbox] = LinkedBox.inbox(of: number).index + 1
            copyOf["ms[\(id.base)]"] = number
        }
        var reached: Set<LinkedState> = [composition.initial]
        for (offset, step) in steps.enumerated() {
            guard step.sequence == offset + 1 else {
                Issue.record("\(name): step \(offset + 1) is numbered \(step.sequence)")
                return false
            }
            let member = step.actor == "top" ? 0 : copyOf[step.actor]
            guard let member else {
                Issue.record("\(name): no copy is named \(step.actor)")
                return false
            }
            var popped: Int?
            var taken: AnyHashable?
            if case .delivery(let mailbox, let message) = step.step, let box = boxes[mailbox] {
                popped = box
                taken = (message as? any Hashable).map { AnyHashable($0) }
            }
            var put: [(box: Int, input: AnyHashable)] = []
            for each in step.puts {
                // Puts that leave the system (the holder's outputs) are not composer state.
                guard let box = boxes[each.mailbox] else { continue }
                for message in each.messages {
                    guard let message = message as? any Hashable else { return false }
                    put.append((box, AnyHashable(message)))
                }
            }
            var next: Set<LinkedState> = []
            for state in reached {
                if let popped, popped >= state.queues.count || state.queues[popped].first?.input != taken { continue }
                var refused: [Int] = []
                var uncountable: [String] = []
                var failed: [(step: String, reason: NativeMachineEvaluationError)] = []
                for (_, to) in composition.successors(of: state, refused: &refused, uncountable: &uncountable, failed: &failed) {
                    // The member's own step: every other member's value stays (a holder's step starts and removes copies).
                    let others = to.values.indices.filter { $0 != member && $0 < state.values.count }
                    guard member == 0 || others.allSatisfy({ to.values[$0] == state.values[$0] }) else { continue }
                    var queues = state.queues
                    queues += Array(repeating: [], count: max(0, to.queues.count - queues.count))
                    if let popped { queues[popped].removeFirst() }
                    guard put.allSatisfy({ $0.box < queues.count }), to.queues.count == queues.count else { continue }
                    for (box, input) in put { queues[box].append(LinkedMessage(to: box % 2 == 0 ? box / 2 + 1 : 0, input)) }
                    // A holder's step can remove a copy, which empties its mailboxes before what the step puts after:
                    // each of its copies' mailboxes ends as the end of what it held and was put.
                    let fits = queues.indices.allSatisfy { box in
                        let expected = queues[box].map(\.input), found = to.queues[box].map(\.input)
                        return member == 0 ? expected.suffix(found.count).elementsEqual(found) : expected == found
                    }
                    if fits { next.insert(to) }
                }
            }
            guard !next.isEmpty else {
                let from = reached.map { "\(TLAValue.record(composition.formal($0)))" }.joined(separator: "; ")
                Issue.record("\(name): observed step \(step.sequence) by \(step.actor) is no composer step from \(from)")
                return false
            }
            reached = next
        }
        guard reached.contains(where: { TLAValue.record(composition.formal($0)) == end }) else {
            Issue.record("\(name): the observed steps do not end where the run ended")
            return false
        }
        return true
    }
}

/// A copies shape running on actors: the holder on its own, each copy on its own once inserted.
struct CopiesRun {
    let system: LinkSystem
    let start: @Sendable () -> Void
    /// Every copy started, removed ones too, with its mailboxes.
    let mailboxes: @Sendable () -> [(id: AnyHashable, inbox: ObjectIdentifier, outbox: ObjectIdentifier)]
    let read: @Sendable () async -> (holder: AnyHashable, copies: [(id: AnyHashable, value: any Sendable)])

    /// The state now, in the composer's terms: each running copy in the place the composer numbered it.
    func state(_ composition: LinkedComposition) async -> LinkedState {
        let (holder, running) = await read()
        var values: [AnyHashable] = [holder]
        for (id, value) in running {
            guard let number = composition.copies.number(LinkedCopyAddress(family: 0, id: id)),
                  let value = value as? any Hashable else {
                preconditionFailure("A running copy the composer never numbered.")
            }
            if number >= values.count {
                values += Array(repeating: LinkedCopyNumbering.absent, count: number + 1 - values.count)
            }
            values[number] = AnyHashable(value)
        }
        return LinkedState(values: values, queues: Array(repeating: [], count: (values.count - 1) * 2))
    }
}

extension LinkedShapes {
    /// The copies shape `name` (T_LC_NNN, WO_LC_NNN or T_LC_Reopen) on actors, wired as `copiesComposition` wires it.
    static func copiesRun(_ name: String, observer: LinkObserver? = nil) async -> CopiesRun {
        switch name {
        case "T_LC_NNN":
            await copiesRun(CopiesHolder<NNN>(), inputs: copyIDs("M_NNN").map(CopiesInput.add), observer: observer) { $0.ms }
        case "WO_LC_NNN":
            await copiesRun(OwnedCopiesWrapper<NNN>(), inputs: copyIDs("M_NNN").map(CopiesInput.add), observer: observer) {
                $0.p.ms
            }
        case "T_LC_Reopen":
            // Reopening is once only, so the app reopens one copy, picked at random, after adding both.
            await copiesRun(ReopeningHolder<NNN>(),
                            inputs: copyIDs("M_NNN").map(CopiesInput.add) + [.reopen(copyIDs("M_NNN").randomElement()!)],
                            observer: observer) {
                $0.ms
            }
        default: preconditionFailure("No run for \(name).")
        }
    }

    /// The holder on its actor, taking `inputs` (the app's calls, each made once before the system starts), with its
    /// outputs leaving the system on link 0 and its copies on link 1.
    private static func copiesRun<Holder: _LinkedModel & Hashable>(
        _ holder: Holder, inputs: [CopiesInput], observer: LinkObserver?,
        held: @escaping @Sendable (Holder) -> [CopyID: Member<NNN>]
    ) async -> CopiesRun where Holder._Input == CopiesInput, Holder._Said == CopiesSaid {
        let system = LinkSystem(observer: observer)
        let actor = LinkedActor(holder, name: "top", system: system)
        let app = Mailbox<CopiesInput>(capacity: inputs.count, in: system)
        var woken = LinkWoken()
        for input in inputs { app.commit(input, into: &woken) }
        let away = Mailbox<CopiesSaid>(capacity: 16, in: system)
        let copies = LinkCopies<Holder>(
            port: 1, role: "ms", capacity: 1, in: system, held: held,
            carries: { said in
                switch said {
                case .ms(let id, let input): .send(id, input)
                case .removed(let id): .remove(id)
                case .output: preconditionFailure("An output is not on the copies link.")
                }
            },
            delivers: { id, said in
                guard case .output(let done) = said else { preconditionFailure("M_NNN says only its outputs.") }
                return CopiesInput.ms(id, done)
            })
        await actor.connect(inboxes: [LinkInbox(app)], ports: [LinkPort(away) { $0 }, .copies(in: system)],
                            copies: [copies])
        return CopiesRun(system: system, start: { actor.start() }, mailboxes: copies.mailboxes,
                         read: { (AnyHashable(await actor.model), await copies.running()) })
    }
}

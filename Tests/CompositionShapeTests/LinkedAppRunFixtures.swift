@testable import SwiftTLA
import Testing

/// One shape, run in an app (`LinkedApp`) and replayed on the composer of its generated links.
struct AppShape: Sendable, CustomTestStringConvertible {
    let name: String
    let check: @Sendable (_ runs: Int, _ rounds: Int) async throws -> Void
    var testDescription: String { name }

    init<Spec: SystemSpecification>(_: Spec.Type, _ name: String)
    where Spec.Model: _LinkedComposable, Spec.Model._Action == SystemMachine<Spec>.Action,
          Spec.Configuration == EmptyModelConfiguration {
        self.name = name
        check = { runs, rounds in
            let machine = try #require(try SystemMachine<Spec>.initialMachines(copies: [:]).first)
            let inputs = try machine.withIDPools {
                try Spec.inputs(at: machine.snapshot.members, configuration: machine.snapshot.configuration).map(\.action)
            }.map(Spec.Model._linkedInput)
            let top = try machine._systemModel()
            let composition = try #require(LinkedComposition(composing: top, inputs: inputs))
            var steps = 0
            var states: Set<LinkedState> = []
            for _ in 0..<runs {
                let replay = AppReplay(name: name, top: top, inputs: inputs, composition: composition)
                let (taken, passed) = try await replay.run(rounds: rounds)
                steps += taken
                states.formUnion(passed)
            }
            let all = composition.explore().states.count
            #expect(steps > runs, "\(name): the runs took almost no steps")
            print("\(name): \(runs) runs, \(steps) steps replayed, passing \(states.count) of the check's \(all) states")
        }
    }
}

/// A message as both the app and the composer carry it, without what only one of them writes: each input as Swift
/// describes it, since a model's inputs need not be `Hashable`.
enum CarriedMessage: Hashable {
    case message(String)
    case request(String, site: Int)
    case output(String)
    case answer(site: Int, reply: TransitionEffectObservation)

    /// A message the composer stores in mailbox `box`: an even box is a member's inbox, an odd one its outbox.
    init(composed message: LinkedMessage, box: Int) {
        func key(_ value: AnyHashable) -> String { (value.base as? any KeyedValue)?.described ?? "\(value)" }
        if let request = message.input.base as? LinkedRequest {
            self = .request(key(request.input), site: request.address.site)
        } else if let answer = message.input.base as? LinkedAnswer {
            self = .answer(site: answer.address.site, reply: answer.reply)
        } else {
            self = box % 2 == 0 ? .message(key(message.input)) : .output(key(message.input))
        }
    }

    /// A message the app put on a member's mailbox.
    init?(app message: any Sendable) {
        guard let carried = (message as? any AppCarried)?.carried else { return nil }
        self = carried
    }
}

protocol KeyedValue {
    var keyed: AnyHashable { get }
    var described: String { get }
}
extension LinkedKeyed: KeyedValue {
    var keyed: AnyHashable { key }
    var described: String { "\(value)" }
}

protocol AppCarried { var carried: CarriedMessage { get } }
extension LinkIncoming: AppCarried {
    var carried: CarriedMessage {
        switch self {
        case .message(let input): .message("\(input)")
        case .request(let input, let route): .request("\(input)", site: route.address.site)
        }
    }
}
extension LinkOutgoing: AppCarried {
    var carried: CarriedMessage {
        switch self {
        case .output(let input): .output("\(input)")
        case .answer(let reply, let route): .answer(site: route.address.site, reply: reply)
        }
    }
}

/// One app run, played and replayed.
struct AppReplay<Top: _LinkedComposable> {
    let name: String
    let top: Top
    let inputs: [Top._Input]
    let composition: LinkedComposition

    /// Returns the steps replayed and the check's states the run may have passed.
    func run(rounds: Int) async throws -> (steps: Int, states: Set<LinkedState>) {
        let log = AppStepLog()
        let system = LinkSystem(observer: log.observer)
        let app: LinkedApp<Top>
        switch await LinkedApp.wire(top, in: system) {
        case .success(let wired): app = wired
        case .failure(let unwired):
            Issue.record("\(name): the app can't wire \(unwired.roles)")
            return (0, [])
        }
        #expect(app.members.count == composition.members.count, "\(name): the app has a model for each the check has")
        let box = Dictionary(uniqueKeysWithValues: app.boxes.enumerated().map { ($0.element, $0.offset) })
        let member = Dictionary(uniqueKeysWithValues: app.members.enumerated().map { ($0.element.name, $0.offset) })
        var reached: Set<LinkedState> = [composition.initial]
        var queues = Array(repeating: [CarriedMessage](), count: app.boxes.count)
        var replayed = 0
        var passed = reached
        app.start()
        for _ in 0..<rounds {
            // An input the composer can take in a state the run may be in.
            let enabled = inputs.indices.filter { index in
                reached.contains { composition.members[0].apply($0.values[0], composition.inputs[index]) != nil }
            }
            guard let pick = enabled.randomElement() else { break }
            app.send(inputs[pick])
            do throws(LinkStop) {
                try await system.settle()
            } catch {
                Issue.record("\(name): the app stopped: \(error)")
                return (replayed, passed)
            }
            let steps = log.steps.withLock { $0 }.sorted { $0.sequence < $1.sequence }
            for step in steps[replayed...] {
                guard let number = member[step.actor] else {
                    Issue.record("\(name): no model is named \(step.actor)")
                    return (replayed, passed)
                }
                var after = queues
                if case .delivery(let mailbox, _) = step.step, let popped = box[mailbox] { after[popped].removeFirst() }
                for put in step.puts {
                    guard let index = box[put.mailbox] else { continue }
                    for message in put.messages {
                        guard let carried = CarriedMessage(app: message) else {
                            Issue.record("\(name): \(step.actor) put a message the app doesn't carry")
                            return (replayed, passed)
                        }
                        after[index].append(carried)
                    }
                }
                var next: Set<LinkedState> = []
                for state in reached {
                    var refused: [Int] = []
                    var uncountable: [String] = []
                    for (_, to) in composition.successors(of: state, refused: &refused, uncountable: &uncountable)
                    where to.values.indices.allSatisfy({ $0 == number || to.values[$0] == state.values[$0] })
                        && Self.carried(to) == after {
                        next.insert(to)
                    }
                }
                guard !next.isEmpty else {
                    Issue.record("\(name): step \(step.sequence) by \(step.actor) is no step of the check")
                    return (replayed, passed)
                }
                reached = next
                passed.formUnion(next)
                queues = after
            }
            replayed = steps.count
        }
        // The models' values at the end are the check's, in one state the run may be in.
        var values: [AnyHashable] = []
        for running in app.members {
            guard let model = await running.value() as? any _LinkedComposable else {
                Issue.record("\(name): \(running.name) is not a composed model")
                return (replayed, passed)
            }
            values.append(model._linkedKey)
        }
        #expect(reached.contains { state in state.values.map { ($0.base as? any KeyedValue)?.keyed ?? $0 } == values },
                "\(name): the run ended in values the check does not reach")
        return (replayed, passed)
    }

    static func carried(_ state: LinkedState) -> [[CarriedMessage]] {
        state.queues.enumerated().map { box, queue in queue.map { CarriedMessage(composed: $0, box: box) } }
    }
}

/// Every step an observer heard, as it heard them.
final class AppStepLog: Sendable {
    let steps = LinkLock<[LinkObservedStep]>([])
    var observer: LinkObserver { { step in self.steps.withLock { $0.append(step) } } }
}

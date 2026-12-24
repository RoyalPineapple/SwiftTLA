// A service call: a process of the model awaits a method of a protocol the model declares, on a `@Service` property.
//
//     @TLAModel struct Checkout {
//         protocol PaymentProcessor: Sendable { func charge(_ cents: Int) async -> Receipt }
//         @Service var payments: any PaymentProcessor
//         @Process private mutating func pay() async throws {
//             let receipt = await payments.charge(total)
//             ...
//         }
//     }
//
// The macro turns each call into a step of the process that gives any value of the call's return type: a check tries
// them all. A running actor asks the app's gateway instead, the value passed as `services:` when the actor starts, and the
// step takes the gateway's answer. Until the answer comes, the step waits: it is not enabled, and nothing changed.

/// A service call's step: any element of `domain` in a check; the gateway's answer when an actor runs the model.
@_documentation(visibility: internal)
public func _serviceAnswer<Domain: Collection>(
    _ domain: @autoclosure () throws -> Domain, site: String,
    _ call: @escaping @Sendable (any Sendable) async -> Domain.Element
) throws -> Domain.Element where Domain.Element: Sendable {
    if let calls = ServiceCalls.current { return try calls.answer(site: site, call) }
    return try _oneOf(domain())
}

/// A service call that gives nothing back: a step that waits for the gateway's call to return.
@_documentation(visibility: internal)
public func _serviceReturn(site: String, _ call: @escaping @Sendable (any Sendable) async -> Void) throws {
    if let calls = ServiceCalls.current { try calls.answer(site: site, call) as Void }
}

/// The `@Service` property itself is never read: Swift type-checks the process, and the machine runs its steps.
@_documentation(visibility: internal)
// swiftlint:disable:next unavailable_function
public func _serviceProperty<Value>() -> Value {
    preconditionFailure("A @Service property is read only by the process's service calls, which the machine runs.")
}

/// A model with `@Service` properties. `Gateway` is the one value an app passes to run it: `any Model.Services`.
public protocol ServiceMachine: ActorMachine {
    associatedtype Gateway: Sendable
}

/// The service calls of one running machine: the questions its processes wait on, and the answers that came back.
/// Each service call's step has a site, its name, which stays the same while its process waits there.
final class ServiceCalls: Sendable {
    struct Question: Sendable {
        let site: String
        let ask: @Sendable (any Sendable) async -> any Sendable
    }

    private struct State: Sendable {
        var answers: [String: any Sendable] = [:]
        /// Sites with a question asked or answered, so a step that runs again asks once.
        var asked: Set<String> = []
        var questions: [Question] = []
        /// The inside step whose outcomes are being worked out, and the answers each step read.
        var reading = 0
        var read: [Int: Set<String>] = [:]
    }

    @TaskLocal static var current: ServiceCalls?

    private let state = Locked(State())

    func answer<Answer: Sendable>(site: String, _ call: @escaping @Sendable (any Sendable) async -> Answer) throws -> Answer {
        try state.withLock { state in
            if let answer = state.answers[site] {
                state.read[state.reading, default: []].insert(site)
                guard let answer = answer as? Answer else { preconditionFailure("A service call's answer has another type.") }
                return answer
            }
            if state.asked.insert(site).inserted {
                state.questions.append(Question(site: site) { await call($0) })
            }
            throw Refused(reason: "The process waits for the service's reply")
        }
    }

    /// Work out the outcomes of inside step `number`: the answers it reads are its own.
    func reading(_ number: Int) {
        state.withLock { $0.reading = number }
    }

    /// Whether working out inside step `number` read an answer.
    func readAnswer(_ number: Int) -> Bool {
        state.withLock { !($0.read[number] ?? []).isEmpty }
    }

    /// Inside step `number` was taken: the answers it read are used up, and its process has moved on.
    func taken(_ number: Int) {
        state.withLock { state in
            for site in state.read[number] ?? [] {
                state.answers[site] = nil
                state.asked.remove(site)
            }
            state.read = [:]
        }
    }

    /// The questions asked since the last call, each once.
    func takeQuestions() -> [Question] {
        state.withLock { state in
            defer { state.questions = [] }
            return state.questions
        }
    }

    func give(_ answer: any Sendable, at site: String) {
        state.withLock { $0.answers[site] = answer }
    }
}

extension ModelDefinition {
    /// A holder names this for each member's model. A model that makes service calls declares it unavailable, with the
    /// reason, so that Swift refuses to hold it until a member's service calls are built.
    @_documentation(visibility: internal)
    public typealias _SwiftTLAHoldable = Void
}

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
    _ domain: @autoclosure () throws(Refusal) -> Domain, site: String, services: ServiceCalls?,
    _ call: @escaping @Sendable (any Sendable) async -> Domain.Element
) throws -> Domain.Element where Domain.Element: Sendable & Equatable {
    if let calls = services { return try _checked(calls.answer(site: site, call), in: domain(), site: site) }
    try _checkTriesEveryReply(site: site)
    return try _oneOf(domain())
}

/// A step without the app's gateway reads a service's reply only in a check, which tries every reply. A run of the app
/// (it picks, `ChoicePicker`) never makes one up: without a gateway it stops, naming the call.
private func _checkTriesEveryReply(site: String) throws {
    guard ChoicePicker.current == nil else { throw ServiceWithoutGateway(call: site) }
}

/// A run of the app reached a service call with no gateway to answer it.
public struct ServiceWithoutGateway: Error, CustomStringConvertible {
    /// The service call, or the model whose calls have no gateway.
    public let call: String
    public var description: String {
        "\(call) asks a service, and this run has no gateway to answer it: run the model as an actor with `services:`."
    }
}

/// Notes that a step the checker works out read a service's answer.
/// A gateway's reply that the check never tried stops the actor: the model would go where no check went.
struct ServiceReplyOutsideDomain: Error, CustomStringConvertible {
    let site: String
    let reply: String
    var description: String { "The gateway replied \(reply) at `\(site)`, a value the check never tried." }
}

private func _checked<Domain: Collection>(_ reply: Domain.Element, in domain: Domain, site: String) throws -> Domain.Element
where Domain.Element: Equatable {
    guard domain.contains(reply) else { throw ServiceReplyOutsideDomain(site: site, reply: String(describing: reply)) }
    return reply
}

/// A service call that gives nothing back: a step that waits for the gateway's call to return.
@_documentation(visibility: internal)
public func _serviceReturn(site: String, services: ServiceCalls?, _ call: @escaping @Sendable (any Sendable) async -> Void) throws {
    if let calls = services { try calls.answer(site: site, call) as Void } else { try _checkTriesEveryReply(site: site) }
}

/// A service call that can fail with a typed error, for a `catch` that does not read the error: any element of `domain`
/// or no reply (`nil`) in a check. On an actor, the gateway's reply, or `nil` when the gateway threw.
@_documentation(visibility: internal)
public func _serviceAttempt<Domain: Collection, Failure: Error & Sendable>(
    _ domain: @autoclosure () throws(Refusal) -> Domain, site: String, services: ServiceCalls?,
    _ call: @escaping @Sendable (any Sendable) async throws(Failure) -> Domain.Element
) throws -> Domain.Element? where Domain.Element: Sendable & Equatable {
    guard let calls = services else {
        try _checkTriesEveryReply(site: site)
        guard try !_oneOf([false, true]) else { return nil }
        return try _oneOf(domain())
    }
    switch try calls.attempt(site: site, call) {
    case .success(let reply): return try _checked(reply, in: domain(), site: site)
    case .failure: return nil
    }
}

/// A service call that replies with nothing and can fail with a typed error: `true` when the call returned, `false`
/// when it threw.
@_documentation(visibility: internal)
public func _serviceAttemptReturn<Failure: Error & Sendable>(
    site: String, services: ServiceCalls?, _ call: @escaping @Sendable (any Sendable) async throws(Failure) -> Void
) throws -> Bool {
    guard let calls = services else {
        try _checkTriesEveryReply(site: site)
        return try !_oneOf([false, true])
    }
    if case .success = try calls.attempt(site: site, call) { return true }
    return false
}

/// A service call that can fail, for a `catch` that reads the error, in one step: whether a reply came, the reply, and the
/// error. The value that did not come is the first element of its domain, a stand-in the process never keeps. In a
/// check, any element of `domain` or any element of `failures`.
@_documentation(visibility: internal)
public func _serviceAttempt<Domain: Collection, Failures: Collection>(
    _ domain: @autoclosure () throws(Refusal) -> Domain, _ failures: @autoclosure () throws(Refusal) -> Failures, site: String, services: ServiceCalls?,
    _ call: @escaping @Sendable (any Sendable) async throws(Failures.Element) -> Domain.Element
) throws -> (Bool, Domain.Element, Failures.Element)
where Domain.Element: Sendable & Equatable, Failures.Element: Error & Sendable & Equatable {
    let outcome: Result<Domain.Element, Failures.Element>
    if let calls = services {
        outcome = try calls.attempt(site: site, call)
    } else {
        try _checkTriesEveryReply(site: site)
        outcome = try _oneOf([false, true]) ? .failure(try _oneOf(failures())) : .success(try _oneOf(domain()))
    }
    switch outcome {
    case .success(let reply): return (true, try _checked(reply, in: domain(), site: site), try _first(failures()))
    case .failure(let error): return (false, try _first(domain()), try _checked(error, in: failures(), site: site))
    }
}

/// A service call that replies with nothing and can fail, for a `catch` that reads the error: whether the call returned,
/// and the error.
@_documentation(visibility: internal)
public func _serviceAttemptReturn<Failures: Collection>(
    _ failures: @autoclosure () throws(Refusal) -> Failures, site: String, services: ServiceCalls?,
    _ call: @escaping @Sendable (any Sendable) async throws(Failures.Element) -> Void
) throws -> (Bool, Failures.Element) where Failures.Element: Error & Sendable & Equatable {
    let outcome: Result<Void, Failures.Element>
    if let calls = services {
        outcome = try calls.attempt(site: site, call)
    } else {
        try _checkTriesEveryReply(site: site)
        outcome = try _oneOf([false, true]) ? .failure(try _oneOf(failures())) : .success(())
    }
    switch outcome {
    case .success: return (true, try _first(failures()))
    case .failure(let error): return (false, try _checked(error, in: failures(), site: site))
    }
}

private func _first<Domain: Collection>(_ domain: Domain) throws -> Domain.Element {
    guard let first = domain.first else { preconditionFailure("A service's reply and error types have cases.") }
    return first
}

/// The `@Service` property itself is never read: Swift type-checks the process, and the machine runs its steps.
@_documentation(visibility: internal)
// swiftlint:disable:next unavailable_function
public func _serviceProperty<Value>() -> Value {
    preconditionFailure("A @Service property is read only by the process's service calls, which the machine runs.")
}

/// A model with `@Service` properties. `Gateway` is the one value an app passes to run it: `any Model.Services`.
public protocol ServiceMachine: ActorMachine {}

/// The service calls of one running machine: the questions its processes wait on, and the answers that came back.
/// Each service call's step has a site, its name, which stays the same while its process waits there.
@_documentation(visibility: internal)
public final class ServiceCalls: Sendable {
    struct Question: Sendable {
        let site: String
        fileprivate let owner: ObjectIdentifier
        fileprivate let request: LeasePool.Call
        fileprivate let accepts: @Sendable (any Sendable) -> Bool
        let ask: @Sendable (any Sendable) async -> any Sendable
    }

    private struct State: Sendable {
        /// One completion reserved before each invocation, consumed on commit.
        var slots: [String: ReplyEndpoint<String, any Sendable>] = [:]
        var nextTicket = 1
        var questions: [Question] = []
        /// The inside step whose outcomes are being worked out, and the answers each step read.
        var reading = 0
        var read: [Int: Set<String>] = [:]
        /// How many answers steps have read, so a run can tell whether one step read any.
        var answersRead = 0
    }

    private let state = Locked(State())
    /// The app's gateway, for the requests a step asks in place. Nil in a check and for a model with no services.
    let gateway: (any Sendable)?

    /// The capability supplied to this live operation by its actor.
    @_documentation(visibility: internal)
    public func gateway<Services>(as _: Services.Type) -> Services? {
        gateway as? Services
    }

    /// Network roles erase the concrete owner type. Recover its generated
    /// gateway binding only during live execution, before entering the operation.
    func binding<Value>(for type: Value.Type) throws -> (@Sendable (inout Value, ServiceCalls?) throws -> Void)? {
        guard gateway != nil, let owner = type as? any _ServiceBinding.Type else { return nil }
        func resolve<Owner: _ServiceBinding>(_ owner: Owner.Type) throws -> (@Sendable (inout Value, ServiceCalls?) throws -> Void)? {
            guard let binding = owner._bindServices else { return nil }
            guard let typed = binding as? (@Sendable (inout Value, ServiceCalls?) throws -> Void) else {
                throw SystemMachineError.memberMismatch
            }
            return typed
        }
        return try resolve(owner)
    }

    init(gateway: (any Sendable)? = nil) {
        self.gateway = gateway
    }

    func answer<Answer: Sendable>(site: String, _ call: @escaping @Sendable (any Sendable) async -> Answer) throws -> Answer {
        try state.withLock { state in
            if let answer = state.slots[site]?.replies.ready.first?.value {
                state.read[state.reading, default: []].insert(site)
                state.answersRead += 1
                guard let answer = answer as? Answer else { preconditionFailure("A service call's answer has another type.") }
                return answer
            }
            if state.slots[site] == nil {
                let ticket = state.nextTicket
                state.nextTicket += 1
                let caller = LeasePool.caller(path: [], key: state.reading, lifetime: ticket, process: state.reading, site: ticket)
                var slot = ReplyEndpoint<String, any Sendable>(
                    calls: LeasePool(endpoint: state.reading, tickets: [ticket], callers: [caller]),
                    replies: Continuations(capacity: 1))
                let request = try slot.reserve(ticket, for: caller, route: site)
                state.slots[site] = slot
                state.questions.append(Question(
                    site: site, owner: ObjectIdentifier(self), request: request,
                    accepts: { $0 is Answer }, ask: { await call($0) }
                ))
            }
            throw Refusal(reason: "The process waits for the service's reply")
        }
    }

    /// Work out the outcomes of inside step `number`: the answers it reads are its own.
    func reading(_ number: Int) {
        state.withLock { $0.reading = number }
    }

    /// How many answers steps have read so far.
    var answersRead: Int { state.withLock(\.answersRead) }

    /// Whether working out inside step `number` read an answer.
    func readAnswer(_ number: Int) -> Bool {
        state.withLock { !($0.read[number] ?? []).isEmpty }
    }

    /// Inside step `number` was taken: the answers it read are used up, and its process has moved on.
    func taken(_ number: Int) {
        state.withLock { state in
            for site in state.read[number] ?? [] {
                guard let request = state.slots[site]?.replies.ready.first?.request,
                      (try? state.slots[site]?.consume(request)) == .resume else {
                    preconditionFailure("Missing completion for a committed service turn")
                }
                state.slots[site] = nil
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

    /// A call that can fail: the gateway's reply or its error.
    func attempt<Reply: Sendable, Failure: Error & Sendable>(
        site: String, _ call: @escaping @Sendable (any Sendable) async throws(Failure) -> Reply
    ) throws -> Result<Reply, Failure> {
        try answer(site: site) { gateway in
            do throws(Failure) { return .success(try await call(gateway)) } catch { return .failure(error) }
        }
    }

    func give(_ answer: any Sendable, for question: Question) -> Bool {
        guard question.owner == ObjectIdentifier(self), question.accepts(answer) else { return false }
        return state.withLock { state in
            let ticket = question.request.address.ticket
            guard state.slots[question.site]?.requests[ticket] == question.site else { return false }
            do {
                try state.slots[question.site]?.complete(question.request, value: answer)
                return true
            } catch { return false }
        }
    }
}

extension CheckableModel {
    /// A holder names this for each member's model, a single model or one with members of its own. A model that makes
    /// service calls declares it unavailable, with the reason, so that Swift refuses to hold it until a member's
    /// service calls are built.
    @_documentation(visibility: internal)
    public typealias _SwiftTLAHoldable = Void

    /// The services a model asks, itself and through its members. A model with `@Service` properties or members
    /// declares its own; any other needs none.
    public typealias Services = Sendable
}

// A request answered in place: a requirement of the service's protocol without `async`.
//
//     protocol Library: Sendable { func isOpen() -> Bool }
//     @Service var library: any Library
//     @Action mutating func visit() { if library.isOpen() { visits += 1 } }
//
// The step calls it as Swift calls any method, and the reply is part of the same step. A check reads the call as a
// choice of every reply, as `#oneOf` is. An app's gateway answers it directly, on the model's own field for it.

/// A request answered in place, in a check: any of `replies`, each a successor of the step.
@_documentation(visibility: internal)
public func _inPlaceRequest<Reply: Sendable>(_ replies: [Reply]) -> Reply {
    guard let script = ChoiceScript.current, script.picker == nil else {
        // An app runs the request on its gateway; a reply picked at random would be one the service never gave.
        preconditionFailure("A request answered in place runs on the app's gateway, and this model has none here.")
    }
    // `replies` lists the cases of the reply's type, so it is never empty, and the choice never refuses.
    guard let reply = try? script.choose(from: replies) else {
        preconditionFailure("A request answered in place has a reply to give.")
    }
    return reply
}

/// A request answered in place that replies with nothing, in a check: it changes nothing the check sees.
@_documentation(visibility: internal)
public func _inPlaceRequest() {
    guard ChoiceScript.current?.picker == nil else {
        preconditionFailure("A request answered in place runs on the app's gateway, and this model has none here.")
    }
}

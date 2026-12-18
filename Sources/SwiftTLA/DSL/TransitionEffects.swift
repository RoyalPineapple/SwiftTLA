import Observation

/// The builder namespace for one enum declared with @Effects.
public protocol TransitionEffects: Sendable {
    associatedtype Declaration = Self
    init()
    /// What the application hands to a session to receive requests. It stays on the session's actor,
    /// so it does not have to be `Sendable`.
    associatedtype Receiver
    static func describe(_ row: TransitionEffectObservation) throws -> String
    /// One request, ready to deliver. A session calls the result on its own actor.
    static func prepare(_ row: TransitionEffectObservation) throws -> @Sendable (Receiver) -> Void
}

public enum TransitionEffectError: Error, Sendable {
    case invalidRequest
}

/// A validated trace value. Labels are part of the method signature.
public struct TransitionEffectObservation: Hashable, Sendable {
    public enum Argument: Hashable, Sendable {
        case integer(Int), string(String), boolean(Bool)

        public init(tag: Int, integer: Int, string: String, boolean: Bool) throws {
            switch tag {
            case 0 where string.isEmpty && !boolean: self = .integer(integer)
            case 1 where integer == 0 && !boolean: self = .string(string)
            case 2 where integer == 0 && string.isEmpty: self = .boolean(boolean)
            default: throw TransitionEffectError.invalidRequest
            }
        }
    }
    public let signature: String
    public let arguments: [Argument]

    public init(signature: String, arguments: [Argument]) {
        self.signature = signature
        self.arguments = arguments
    }

    public init(formalValue: TLAValue) throws {
        guard case .tuple(let fields) = formalValue, fields.count == 2,
              case .string(let signature) = fields[0], case .tuple(let arguments) = fields[1]
        else { throw TransitionEffectError.invalidRequest }
        self.signature = signature
        self.arguments = try arguments.map {
            guard case .tuple(let lanes) = $0, lanes.count == 4,
                  case .int(let tag) = lanes[0], case .int(let integer) = lanes[1],
                  case .string(let string) = lanes[2], case .bool(let boolean) = lanes[3]
            else { throw TransitionEffectError.invalidRequest }
            return try Argument(tag: tag, integer: integer, string: string, boolean: boolean)
        }
    }
}

public enum TransitionEffectOperand: Sendable {
    case integer(StateExpr), string(StateExpr), boolean(StateExpr)

    private static let argumentShape = FormalValueShape.tuple([.integer, .integer, .string, .boolean])
    package static let requestsShape = FormalValueShape.sequence(.tuple([.string, .sequence(argumentShape)]))
    // This spelling cannot be a Swift binding. The renderer allocates its formal name.
    package static let root = "$swiftTLA.effects"
    package static var empty: StateExpr { .assertView(.tupleLiteral([]), requestsShape) }

    private var encoded: StateExpr {
        let zero = StateExpr.int(0), empty = StateExpr.value(.string("")), off = StateExpr.bool(false)
        switch self {
        case .integer(let value): return .tupleLiteral([.int(0), value, empty, off])
        case .string(let value): return .tupleLiteral([.int(1), zero, value, off])
        case .boolean(let value): return .tupleLiteral([.int(2), zero, empty, value])
        }
    }

    fileprivate static func request(signature: String, arguments: [Self]) -> StateExpr {
        let values = StateExpr.assertView(.tupleLiteral(arguments.map(\.encoded)), .sequence(argumentShape))
        return .tupleLiteral([.value(.string(signature)), values])
    }
}

/// A call can be issued inside a step or inspected in a claim about the arriving transition.
public struct TransitionEffectCall: Sendable {
    private let value: StateExpr

    public init(_ signature: String, arguments: [TransitionEffectOperand]) {
        value = TransitionEffectOperand.request(signature: signature, arguments: arguments)
    }

    package var append: AlgorithmStatementModel {
        let root = TransitionEffectOperand.root
        return .set(target: .root(root), value: .tupleAppend(.variable(root), value))
    }

    public var wasOnlyRequest: Expr<Bool> {
        Expr(.equal(.variable(TransitionEffectOperand.root),
            .assertView(.tupleLiteral([value]), TransitionEffectOperand.requestsShape)))
    }
}

/// The lane that holds one argument of a request.
package enum TransitionEffectArgumentKind: Int, Sendable, Hashable {
    case integer = 0, string, boolean

    /// The Swift spelling of the payload type, for a diagnostic.
    package var swiftType: String {
        switch self {
        case .integer: "Int"
        case .string: "String"
        case .boolean: "Bool"
        }
    }
}

/// One request as a step issues it: the statement that `TransitionEffectCall.append` builds, taken apart.
package struct IssuedTransitionEffect: Sendable, Equatable {
    package let signature: String
    package let argumentKinds: [TransitionEffectArgumentKind]
    /// The encoded arguments, unchanged.
    fileprivate let arguments: StateExpr

    /// Reads a statement that appends one request to `$swiftTLA.effects`. Any other statement gives nil.
    package init?(_ statement: AlgorithmStatementModel) {
        let root = TransitionEffectOperand.root
        guard case .set(target: .root(root), value: .tupleAppend(.variable(root), .tupleLiteral(let parts))) = statement,
              parts.count == 2, case .value(.string(let signature)) = parts[0],
              case .assertView(.tupleLiteral(let encoded), _) = parts[1] else { return nil }
        var kinds: [TransitionEffectArgumentKind] = []
        for argument in encoded {
            guard case .tupleLiteral(let lanes) = argument, lanes.count == 4, case .value(.int(let tag)) = lanes[0],
                  let kind = TransitionEffectArgumentKind(rawValue: tag) else { return nil }
            kinds.append(kind)
        }
        self.signature = signature
        argumentKinds = kinds
        arguments = parts[1]
    }

    /// The same request with another signature, appended to the sequence variable `root`.
    package func append(to root: String, signature: String? = nil) -> AlgorithmStatementModel {
        .set(target: .root(root), value: .tupleAppend(.variable(root),
            .tupleLiteral([.value(.string(signature ?? self.signature)), arguments])))
    }

    /// The signature of a request value, for example the first member of a queue of requests.
    package static func signature(of request: StateExpr) -> StateExpr {
        .tupleAccess(request, 1)
    }

    /// One argument of a request value. `position` counts from zero.
    package static func argument(_ position: Int, kind: TransitionEffectArgumentKind, of request: StateExpr) -> StateExpr {
        // An argument is <<tag, integer, string, boolean>>. Formal positions count from one.
        .tupleAccess(.tupleDynamicAccess(.tupleAccess(request, 2), .int(position + 1)), kind.rawValue + 2)
    }
}

/// The requests of one process step as one assignment. An action clears the list of requests and then appends each
/// request to it. A process step is one PlusCal label, and PlusCal assigns a variable at most once on each path through
/// a label. So a process step binds each request where it is made, and assigns the whole list once at the end of each
/// path, before the path leaves the step. A step that makes no request assigns the empty list.
package enum ProcessStepRequests {
    package static func assignedOnce(_ statements: [AlgorithmStatementModel]) -> [AlgorithmStatementModel] {
        var count = 0
        return collect(statements, pending: [], count: &count)
    }

    private static func collect(
        _ statements: [AlgorithmStatementModel], pending: [StateExpr], count: inout Int
    ) -> [AlgorithmStatementModel] {
        let root = TransitionEffectOperand.root
        var kept: [AlgorithmStatementModel] = []
        for index in statements.indices {
            let rest = Array(statements[(index + 1)...])
            switch statements[index] {
            case .set(target: .root(root), value: .tupleAppend(.variable(root), let request)):
                // The request's value is the one at this point of the step, before any later assignment.
                count += 1
                let name = "__binder_request\(count)"
                return kept + [.letBinding(variable: .local(name), value: request,
                    collect(rest, pending: pending + [.variable(name)], count: &count))]
            case .ifElse(let condition, let yes, let no) where continues(yes) || continues(no):
                return kept + [.ifElse(condition, collect(yes + rest, pending: pending, count: &count),
                    collect(no + rest, pending: pending, count: &count))]
            case .either(let first, let second) where continues(first) || continues(second):
                return kept + [.either(collect(first + rest, pending: pending, count: &count),
                    collect(second + rest, pending: pending, count: &count))]
            case .letBinding(let variable, let value, let body) where continues(body):
                return kept + [.letBinding(variable: variable, value: value,
                    collect(body + rest, pending: pending, count: &count))]
            case .with(let variable, let source, let body) where continues(body):
                return kept + [.with(variable: variable, source: source, collect(body + rest, pending: pending, count: &count))]
            case .choose(let variable, let domain, let body) where continues(body):
                return kept + [.choose(variable: variable, domain: domain,
                    collect(body + rest, pending: pending, count: &count))]
            case .goto, .stop, .return, .call:
                return kept + [assignment(pending)] + statements[index...]
            default:
                kept.append(statements[index])
            }
        }
        return kept + [assignment(pending)]
    }

    /// Whether the end of the step's list of requests lies inside `statements`: they make a request or leave the step.
    private static func continues(_ statements: [AlgorithmStatementModel]) -> Bool {
        let root = TransitionEffectOperand.root
        return statements.contains { statement in
            switch statement {
            case .set(target: .root(root), value: .tupleAppend(.variable(root), _)), .goto, .stop, .return, .call: true
            case .ifElse(_, let first, let second), .either(let first, let second): continues(first) || continues(second)
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body): continues(body)
            default: false
            }
        }
    }

    private static func assignment(_ requests: [StateExpr]) -> AlgorithmStatementModel {
        .set(target: .root(TransitionEffectOperand.root), value: requests.isEmpty ? TransitionEffectOperand.empty
            : .assertView(.tupleLiteral(requests), TransitionEffectOperand.requestsShape))
    }
}

/// Holds the committed machine on the actor that connected it, and delivers its requests there.
///
/// A session is not `Sendable`: it stays on the actor that made it. Only the closure a receiver gets
/// may be called from anywhere; it runs its action on the session's actor.
///
/// A session never moves. To continue on another actor, `close()` it, read `machine` (a `Sendable`
/// value) and connect a new session there with that machine and a receiver of its own. Do this when
/// no request waits for a reply: a reply that arrives later throws `CancellationError`.
@Observable
public final class TransitionEffectSession<Machine: Sendable, Action: Sendable, Effects: TransitionEffects> {
    public typealias Request = @Sendable (Effects.Receiver) -> Void
    /// An action a receiver sent back, and the caller that waits for its result.
    private typealias Reply = (action: Action, result: CheckedContinuation<Void, any Error>)

    public private(set) var machine: Machine
    @ObservationIgnored private let perform: (inout Machine, Action) throws -> [Request]
    @ObservationIgnored private var receiver: Effects.Receiver?
    @ObservationIgnored private let replies: AsyncStream<Reply>.Continuation
    /// The order of a send belongs to the generated control machine: the step, its commit, each
    /// delivery and the return, also for a send made while another is in flight. A step taken out
    /// of order throws. The machine, the step and the requests stay here.
    @ObservationIgnored private var control: EffectDelivery.Machine?

    private init(machine: Machine, performing: @escaping (inout Machine, Action) throws -> [Request],
                 replies: AsyncStream<Reply>.Continuation) {
        self.machine = machine
        perform = performing
        self.replies = replies
    }

    deinit { replies.finish() }

    /// Connects generated execution. Only the session interprets observed requests as callbacks.
    @_documentation(visibility: internal)
    public static func _connectGenerated(
        machine: Machine,
        observing: @escaping (inout Machine, Action) throws -> [TransitionEffectObservation],
        receiving makeReceiver: (@escaping @Sendable (Action) async throws -> Void) -> Effects.Receiver,
        isolation: isolated any Actor = #isolation
    ) -> TransitionEffectSession {
        connect(machine: machine, performing: { candidate, action in
            try observing(&candidate, action).map { try Effects.prepare($0) }
        }, receiving: makeReceiver, isolation: isolation)
    }

    /// Connects a machine on the caller's actor. The caller must be on an actor: code with no actor
    /// does not compile.
    public static func connect(
        machine: Machine,
        performing: @escaping (inout Machine, Action) throws -> [Request],
        receiving makeReceiver: (@escaping @Sendable (Action) async throws -> Void) -> Effects.Receiver,
        isolation: isolated any Actor = #isolation
    ) -> TransitionEffectSession {
        let (stream, replies) = AsyncStream<Reply>.makeStream()
        let session = TransitionEffectSession(machine: machine, performing: performing, replies: replies)
        // The closure is `Sendable` and the session is not, so the closure cannot hold the session.
        // It hands the action to the task below and waits for the result.
        session.receiver = makeReceiver { action in
            try await withCheckedThrowingContinuation { result in
                if case .terminated = replies.yield((action, result)) { result.resume(throwing: CancellationError()) }
            }
        }
        // This task runs on the session's actor and ends when the session is released.
        Task { [weak session] in
            _ = isolation
            for await reply in stream {
                reply.result.resume(with: Result {
                    guard let session else { throw CancellationError() }
                    try session.send(reply.action)
                })
            }
        }
        return session
    }

    public func send(_ action: Action) throws {
        guard let receiver else {
            try advance(.refuse)
            throw CancellationError()
        }
        try advance(.begin)
        let prepared: NativePreparedEffectCommit<Machine, Effects>
        do {
            var candidate = machine
            let requests = try perform(&candidate, action)
            prepared = .init(next: candidate, requests: requests)
        } catch {
            try advance(.rejectStep)
            throw error
        }
        for _ in 0..<prepared.requestCount { try advance(.issue) }
        try advance(.commit)
        let delivery = prepared.publish(on: self)
        try delivery.deliver(to: receiver) { try advance(.deliver) }
        try advance(.finish)
    }

    func publishEffectMachine(_ next: Machine) {
        machine = next
    }

    /// Ends the session. Every later send throws `CancellationError` and changes nothing, also a
    /// send through the closure a receiver got. `machine` stays readable.
    /// A send that is in flight still delivers the rest of its requests.
    public func close() {
        receiver = nil
        replies.finish()
    }

    /// Sends one step to the control machine. `connect` cannot throw, so the first step makes it.
    private func advance(_ step: EffectDelivery.Action) throws {
        if control == nil {
            control = try EffectDelivery.Machine.makeMachine(
                configuration: .init(maximumRequests: .max, maximumNesting: .max))
        }
        try control?.send(step)
    }
}

@available(*, unavailable)
extension TransitionEffectSession: Sendable {}

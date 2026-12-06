import Observation

/// The builder namespace for one protocol or enum declared with @TLAEffects.
public protocol TransitionEffects: Sendable {
    associatedtype Declaration = Self
    init()
    associatedtype Receiver: Sendable
    static func describe(_ row: TransitionEffectObservation) throws -> String
    static func prepare(_ row: TransitionEffectObservation) throws -> @MainActor @Sendable (Receiver) -> Void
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

/// Holds the committed machine on the same executor used to deliver its requests.
@Observable
@MainActor
public final class TransitionEffectSession<Machine: Sendable, Action: Sendable, Effects: TransitionEffects> {
    public private(set) var machine: Machine
    private let perform: (inout Machine, Action) throws -> [@MainActor @Sendable (Effects.Receiver) -> Void]
    private var receiver: Effects.Receiver?

    private init(machine: Machine, performing: @escaping (inout Machine, Action) throws -> [@MainActor @Sendable (Effects.Receiver) -> Void]) {
        self.machine = machine
        perform = performing
    }

    public static func connect(machine: Machine,
        performing: @escaping (inout Machine, Action) throws -> [@MainActor @Sendable (Effects.Receiver) -> Void],
        receiving makeReceiver: (@escaping @Sendable (Action) async throws -> Void) -> Effects.Receiver
    ) -> TransitionEffectSession {
        let session = TransitionEffectSession(machine: machine, performing: performing)
        session.receiver = makeReceiver { [weak session] action in
            guard let session else { throw CancellationError() }
            try await session.send(action)
        }
        return session
    }

    public func send(_ action: Action) throws {
        guard let receiver else { throw CancellationError() }
        var candidate = machine
        let requests = try perform(&candidate, action)
        machine = candidate
        for request in requests { request(receiver) }
    }
}

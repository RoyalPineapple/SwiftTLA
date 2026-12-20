public enum TransitionEffectError: Error, Sendable {
    case invalidRequest
}

/// A stored field at the boundary between members of different types.
@_documentation(visibility: internal)
public struct OutputField: Hashable, Sendable {
    let label: String
    let value: any TLAValueType

    public init<Value: TLAValueType>(_ label: String, _ value: Value) {
        self.label = label
        self.value = value
    }

    public static func == (left: Self, right: Self) -> Bool {
        func equal<Value: TLAValueType>(_ value: Value) -> Bool {
            guard let other = right.value as? Value else { return false }
            return Value._formallyEqual(value, other)
        }
        return left.label == right.label && type(of: left.value) == type(of: right.value) && equal(left.value)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(label)
        func hash<Value: TLAValueType>(_ field: Value) { Value._formalHash(field, into: &hasher) }
        hash(value)
    }

    var formalValue: TLAValue {
        get throws {
            guard value.sourceIssue == nil else { throw TransitionEffectError.invalidRequest }
            return value.tlaValue
        }
    }
}

/// A committed output. Swift dispatches the original enum and compares its case and fields.
public struct TransitionEffectObservation: Hashable, Sendable {
    private let output: any Sendable
    let baseName: String
    /// Address of a linked copy while routing. Its queue carries the address after routing.
    var copyNumber: Int?
    public let arguments: [OutputField]

    @_documentation(visibility: internal)
    public init<Output: Sendable>(_ output: Output, named name: String, fields: [OutputField]) {
        self.output = output
        baseName = name
        arguments = fields
    }

    func renamed(_ name: String) -> Self { Self(output, named: name, fields: arguments) }

    @_documentation(visibility: internal)
    public func value<Output>(as _: Output.Type) throws -> Output {
        if let typed = output as? Output { return typed }
        // Only the checker wraps an owned output to observe when its handler reads it.
        guard let pending = output as? ObservedOutputs.Pending else { throw TransitionEffectError.invalidRequest }
        return try pending.read(as: Output.self)
    }

    public static func == (left: Self, right: Self) -> Bool {
        left.copyNumber == right.copyNumber && left.baseName == right.baseName && left.arguments == right.arguments
    }

    public func hash(into hasher: inout Hasher) {
        if let copyNumber { hasher.combine(copyNumber) }
        hasher.combine(baseName)
        hasher.combine(arguments)
    }

    var signature: String { baseName + "(" + arguments.map { $0.label + ":" }.joined() + ")" }

    @_documentation(visibility: internal)
    public var formalValue: TLAValue {
        get throws {
            let fields = try arguments.map { TLARecord.Field($0.label, try $0.formalValue) }
            return .record(TLARecord([.init(baseName, fields.isEmpty ? .tuple([]) : .record(TLARecord(fields)))]))
        }
    }
}

package struct TransitionEffectCall {
    package static let root = "$swiftTLA.effects"
    package static let empty = StateExpr.tupleLiteral([])
    package let value: StateExpr

    package init(_ name: String, fields: [StateRecordExpression.Field]) {
        let payload = fields.isEmpty ? StateExpr.tupleLiteral([]) : .recordLiteral(.init(orderedFields: fields))
        value = .recordLiteral(.init([name: payload]))
    }

    package var append: AlgorithmStatementModel {
        .set(target: .root(Self.root), value: .tupleAppend(.variable(Self.root), value))
    }

    package var wasOnlyRequest: StateExpr {
        .equal(.variable(Self.root), .tupleLiteral([value]))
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
        let root = TransitionEffectCall.root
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
        let root = TransitionEffectCall.root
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
        .set(target: .root(TransitionEffectCall.root), value: .tupleLiteral(requests))
    }
}

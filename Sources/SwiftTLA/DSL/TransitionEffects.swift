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
    /// The checked route exists only until the request reaches its driver.
    var destination: _LinkTarget?
    var callerSlots: [Int] = []
    /// Address of a linked copy while routing. Its queue carries the address after routing.
    var copyNumber: Int?
    var address: LinkedReturnAddress?
    /// The physical ticket follows the message, including a change from
    /// request to answer. Its opaque number is not part of the public effect.
    var lease: LeasePool.Call?
    /// A removal follows the same bindings as a request, within the removing turn only.
    var retirement: [LinkedReturnAddress.Hop]?
    public let arguments: [OutputField]

    @_documentation(visibility: internal)
    public init<Output: Sendable>(_ output: Output, named name: String, fields: [OutputField]) {
        self.output = output
        baseName = name
        arguments = fields
    }

    func forwarded(to target: _LinkTarget, from box: Int) -> Self {
        var changed = Self(output, named: LinkedDoorSend.effectName(target.name), fields: arguments)
        changed.destination = target
        if address != nil { changed.callerSlots = [box] + callerSlots }
        changed.copyNumber = copyNumber
        changed.address = address
        changed.lease = lease
        changed.retirement = retirement
        return changed
    }

    @_documentation(visibility: internal)
    public func value<Output>(as _: Output.Type) throws -> Output {
        guard let typed = output as? Output else { throw TransitionEffectError.invalidRequest }
        return typed
    }

    public static func == (left: Self, right: Self) -> Bool {
        left.copyNumber == right.copyNumber && left.address == right.address && left.retirement == right.retirement &&
            left.baseName == right.baseName && left.arguments == right.arguments
    }

    public func hash(into hasher: inout Hasher) {
        if let copyNumber { hasher.combine(copyNumber) }
        if let address { hasher.combine(address) }
        if let retirement { hasher.combine(retirement) }
        hasher.combine(baseName)
        hasher.combine(arguments)
    }

    /// The message as Swift writes it. A door message carries its action; an output has its case and labeled values.
    /// An answer names its call as the author wrote it: `inputs` gives the formal name of each action by that name.
    func swiftText(inputs: [String: String] = [:]) -> String {
        if LinkedDoorSend.isDoorMessage(self) { return _reportValue(output) }
        if baseName.hasPrefix("_return_"), let result = arguments.first {
            let operation = String(baseName.dropFirst("_return_".count))
            let name = inputs.first { $0.value == operation }?.key ?? operation
            return name + " returned " + _reportValue(result.value)
        }
        guard !arguments.isEmpty else { return baseName }
        return baseName + "(" + arguments.map { $0.label + ": " + _reportValue($0.value) }.joined(separator: ", ") + ")"
    }

    @_documentation(visibility: internal)
    public var formalValue: TLAValue {
        get throws {
            var fields = try arguments.map { TLARecord.Field($0.label, try $0.formalValue) }
            if let address { fields.append(.init("_caller", address.formalValue)) }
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
}

@_documentation(visibility: internal)
public func _linkedResult<Value: TLAValueType>(_ value: Value, operation: String) throws -> TransitionEffectObservation {
    TransitionEffectObservation(value, named: "_return_" + operation, fields: [OutputField("result", value)])
}

/// The request owns its destination. A reply is addressed even when the value is false.
public struct LinkedReturnAddress: Hashable, Codable, Sendable {
    /// One actual reference traversed on the way to the service, outside in.
    public struct Hop: Hashable, Codable, Sendable {
        public let role: String
        public let requirement: String
        public let copy: Int?
    }
    public internal(set) var hops: [Hop]
    public var path: [String] { hops.map(\.role) }
    public var copy: Int? { hops.compactMap(\.copy).first }
    public let family: TLAValue?
    public let process: String
    public let site: Int
    public let service: String
    public let operation: String
    public internal(set) var retired: Bool

    var formalValue: TLAValue {
        let route = hops.map { hop -> TLAValue in
            .record(.init([.init("role", .string(hop.role)), .init("requirement", .string(hop.requirement)),
                           .init("copy", .tuple(hop.copy.map { [.int($0)] } ?? []))]))
        }
        return .record(.init([.init("path", .tuple(route)),
                       .init("family", .tuple(family.map { [$0] } ?? [])), .init("process", .string(process)),
                       .init("site", .int(site)), .init("service", .string(service)), .init("operation", .string(operation)),
                       .init("retired", .bool(retired))]))
    }
}

extension TransitionEffectObservation {
    static func door<Action: Sendable>(_ action: Action, to target: _LinkTarget, call: FormalActionCall) -> Self {
        let fields = [OutputField("action", TLAValue.string(call.name))]
            + call.arguments.enumerated().map { OutputField("value\($0.offset + 1)", $0.element) }
        var result = Self(action, named: LinkedDoorSend.effectName(target.name), fields: fields)
        result.destination = target
        return result
    }

    @_documentation(visibility: internal)
    public static func _call<M: SystemMemberMachine>(_ type: M.Type, _ action: M.Action, service: _LinkTarget,
                                                     process: String, site: Int, family: TLAValue? = nil) throws -> Self {
        guard M._hasReply(action) else { throw LinkedDoorError.requiresCaller }
        let call = try M._systemFormalCall(for: action)
        var message = door(action, to: service, call: call)
        message.address = .init(hops: [], family: family, process: process, site: site,
                                service: service.name, operation: call.name, retired: false)
        return message
    }
}

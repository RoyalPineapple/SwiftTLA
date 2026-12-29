import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// Each specialization supplies its typed system. The imported generic
    /// value has one Swift conformance per receiver role in this module.
    static func boundValue(_ binding: Gate.Result.Binding, identity: String) throws -> String {
        guard let formal = binding.owner.resolvedOwner ?? binding.owner.model,
              let inputs = binding.owner.authoredInputs, inputs.allSatisfy({ $0.fairness == .none }),
              let marks = fairnessConditions(of: formal, processes: binding.owner.processes.filter { $0.path.isEmpty },
                                             turns: binding.owner.turnActions, inputs: [:],
                                             turnIs: { "_turn.box == 0 && [\($0)].contains(_turn.turn)" }) else {
            throw SourceParseDiagnostic(message: "Resolve this holder's fairness on its bound sites.", source: binding.declaration)
        }
        var links = ""
        var conditions = ["[\(marks.joined(separator: ", "))]"]
        if !binding.receivers.isEmpty {
            let role = try binding.boundReceiver.handle
            let child = String(reflecting: role)
            links = "wiring.owned(self.\(role), role: \(child)) { root, body in root._swiftTLAWith_\(role)(body) }"
            conditions.append("SwiftTLA._ownedMemberFairness(\\Self.\(role), box: 1, named: \(child))")
        }
        try validateBoundInputs(binding)
        return """
            \(identity)
            public typealias _Input = Interleaving.Action
            public typealias _Turn = SwiftTLA._OwnedTurn
            public typealias _Said = Swift.Never
            public typealias _Output = Swift.Never

            public static var _hasLinkedMembers: Swift.Bool { false }
            public static func _initialValues(configuration: Configuration, checking: inout SwiftTLA._FixedConfiguration?) throws -> [Self] {
                try _SwiftTLASystem._ownedInitialValues(configuration: configuration, checking: &checking)
            }
            public static var _strong: Swift.Bool { false }
            public static func _sends(_ turn: _Turn) -> SwiftTLA.LinkSlots { .none }
            public static func _sends(_ input: _Input) -> SwiftTLA.LinkSlots { .none }
            public static func _port(_ said: _Said) -> Swift.Int {}
            public var _said: [_Said] { get { [] } set {} }
            public static func _linkedOutput(_ said: _Said) -> _Output? {}
            public static func _linkedOutputFormal(_ output: _Output) -> SwiftTLA.TLAValue {}
            public static func _linkedInput(_ action: Interleaving.Action) -> _Input { action }
            public static func _linkedName(_ turn: _Turn) -> Swift.String { _SwiftTLASystem._turnName(turn) }
            public static func _ownedAction(_ turn: _Turn) -> Interleaving.Action? { _SwiftTLASystem._ownedAction(turn) }
            public static func _holdsActions(_ turn: _Turn) -> Swift.Bool { turn.box != 0 }
            public var _finished: Swift.Bool { _SwiftTLASystem._finished(self) }
            public func _turns<E: Swift.Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) {
                try _SwiftTLASystem._turns(self, visit)
            }
            public func _visitLinkedInputs(_ visit: (_Input) throws -> Void) throws {
                try _SwiftTLASystem._inputs(self, visit)
            }
            public mutating func _take(_ turn: _Turn) -> Swift.Bool {
                SwiftTLA._stepInPlace { try _take(turn, includeStutters: false) } == true
            }
            public mutating func _take(_ turn: _Turn, includeStutters: Swift.Bool) throws -> Swift.Bool {
                try _SwiftTLASystem._take(turn, on: &self, includeStutters: includeStutters)
            }
            public mutating func _apply(_ input: _Input) -> Swift.Bool { _apply(input, admitted: false) }
            public mutating func _apply(_ input: _Input, admitted: Swift.Bool) -> Swift.Bool {
                _SwiftTLASystem._apply(input, on: &self, admitted: admitted)
            }
            public func _compose(_ wiring: inout SwiftTLA._LinkWiring<Self>) {
                \(links)
            }
            public static var _linkedFairness: [SwiftTLA._LinkedFairness<Self>]? {
                SwiftTLA._LinkedFairness.all([\(conditions.joined(separator: ", "))])
            }
            """
    }
}

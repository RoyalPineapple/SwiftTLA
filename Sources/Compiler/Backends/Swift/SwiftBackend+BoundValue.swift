import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// Each specialization supplies its typed system. The imported generic
    /// value has one Swift conformance per receiver role in this module.
    static func boundValue(_ binding: Gate.Result.Binding, identity: String) throws -> String {
        try validateBoundInputs(binding)
        let services: String
        let startCopy: String
        // Bound owner processes have no indexed frame of their own.
        // A supplied receiver can still own one.
        if binding.receivers.isEmpty {
            services = "nil"
            startCopy = SwiftEmitter.noCopyFamily
        } else {
            // This witness is shared across every specialization of the holder.
            let role = try binding.boundReceiver.handle
            let child = binding.parameters[0]
            startCopy = """
                @_documentation(visibility: internal)
                public mutating func _swiftTLAStartCopy() {
                    _swiftTLAWith_\(role)(choices: nil, assertions: nil) { $0._swiftTLAStartCopy() }
                }
                """
            services = """
                { _model, _calls in
                    if let _bind = \(child)._bindServices {
                        try _model._swiftTLAWith_\(role)(choices: nil, assertions: nil) { try _bind(&$0, _calls) }
                    }
                }
                """
        }
        return """
            \(identity)
            public typealias _Input = _SwiftTLASystem.Action
            public typealias _Turn = SwiftTLA._OwnedTurn
            public typealias _Said = Swift.Never

            public static var _bindServices: (@Sendable (inout Self, SwiftTLA.ServiceCalls?) throws -> Void)? {
                \(services)
            }
            \(startCopy)
            public static var _hasLinkedMembers: Swift.Bool { false }
            public static func _initialValues(configuration: Configuration, checking: inout SwiftTLA._FixedConfiguration?) throws -> [Self] {
                try _SwiftTLASystem._ownedInitialValues(configuration: configuration, checking: &checking)
            }
            public static func _sends(_ turn: _Turn) -> SwiftTLA.LinkSlots { .none }
            public static func _sends(_ input: _Input) -> SwiftTLA.LinkSlots { .none }
            public var _said: [_Said] { get { [] } set {} }
            public static func _linkedName(_ turn: _Turn) -> Swift.String { _SwiftTLASystem._turnName(turn) }
            public func _turnIsCurrent(_ turn: _Turn) -> Swift.Bool { _SwiftTLASystem._turnIsCurrent(turn, on: self) }
            public static func _ownedAction(_ turn: _Turn) -> _SwiftTLASystem.Action? { _SwiftTLASystem._ownedAction(turn) }
            public var _finished: Swift.Bool { _SwiftTLASystem._finished(self) }
            public func _turns<E: Swift.Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) {
                try _SwiftTLASystem._turns(self, visit)
            }
            public mutating func _take(_ turn: _Turn, includeStutters: Swift.Bool, services _: SwiftTLA.ServiceCalls?,
                                       choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                throws -> Swift.Bool {
                try _SwiftTLASystem._take(turn, on: &self, includeStutters: includeStutters, choices: _choices, assertions: _assertions)
            }
            public mutating func _apply(_ input: _Input, admitted: Swift.Bool,
                                        choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                -> Swift.Bool {
                _SwiftTLASystem._apply(input, on: &self, admitted: admitted, choices: _choices, assertions: _assertions)
            }
            """
    }
}

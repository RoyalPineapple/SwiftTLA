import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    package static func machineBindings(_ result: Gate.Result, clientModule: String) throws -> String {
        try result.machineBindings(clientModule: clientModule) { binding in
            guard let owner = binding.owner.model, owner.fields.allSatisfy({ SystemQueries.owned($0.storage) }) else {
                throw SourceParseDiagnostic(message: "This binding requires an entirely owned value.", source: binding.declaration)
            }
            let settings = try boundConfiguration(binding)
            let argument: String
            var child = "", stored = ""
            if let payload = binding.payloads.first {
                guard binding.owner.processes.isEmpty, binding.suppliedRoles.isEmpty else {
                    throw SourceParseDiagnostic(message: "Resolve a payload root without a process or nested members.",
                                                source: binding.declaration)
                }
                argument = payload
            } else {
                let (role, receiver) = try binding.boundReceiver
                argument = receiver
                let inside = WiredSystemSyntax.insideCaseName(role)
                let supplied = binding.suppliedRoles[role]?.settings.isEmpty == true ? "" : "configuration: { $0.\(role) },"
                child = """
                        .init(\(receiver)._checkerSubject, role: \(String(reflecting: role)), \(supplied)
                              action: Action.\(inside),
                              memberAction: { if case .\(inside)(let child) = $0 { return child }; return nil },
                              property: Property.\(role))
                        """
                stored = "try models.stored(0, as: \(receiver)._checkerSubject, model.\(role))"
            }
            let fields = try boundFields(binding)
            let names = fields.names.map { String(reflecting: $0) }.joined(separator: ", ")
            let spec = """
                \(settings.declaration)
                public enum _SwiftTLASystem: \(binding.receiverRole)Operations {
                    public typealias Model = \(binding.module).\(binding.template.name)<\(argument)>
                    public typealias Configuration = \(binding.machineScope).Configuration
                    public static var _transport: Swift.WritableKeyPath<Model, SwiftTLA._InstalledTransport?>? { nil }
                    public typealias Output = Swift.Never
                    public typealias _OwnedState = Model
                    public static func _ownedState(_ model: Model) -> Model {
                        let value: \(binding.alias.name) = model
                        return value
                    }
                    public static func _ownedModel(_ state: Model) -> Model { state }
                    public static let name = \(String(reflecting: binding.alias.name))
                    public static func _sends(_: Action) -> SwiftTLA.LinkSlots { .none }
                    public static func _sends(_: SwiftTLA._OwnedTurn) -> SwiftTLA.LinkSlots { .none }
                    \(settings.refinement)
                    \(try boundStarts(binding))
                    \(try boundActions(binding))
                    \(try boundInputs(binding))
                    \(try boundTurns(binding))
                    \(try boundOwnerCalls(binding))
                    \(try boundClaims(binding))

                    public static let members: [SwiftTLA.SystemMember<Self>] = [\(child)]
                    public static var _ownerFieldNames: [\(nativeStringType)] { [\(names)] }
                    public static var _ownerRecord: (@Sendable (Model) throws -> SwiftTLA.TLAValue)? { { $0._linkedFormal } }
                    public static func store(_ model: Model, into models: SwiftTLA.SystemModels) throws -> [SwiftTLA.SystemMemberState] {
                        [\(stored)]
                    }
                    public static func load(_ models: SwiftTLA.SystemModels) throws -> Model {
                        throw SwiftTLA.ModelCompositionError.missingBinding(Model.self, "linked load")
                    }
                    // Bound holders have no wires or directed replies. All inputs run through _apply.
                    public static func perform(_: Action, on _: inout Model, choices _: SwiftTLA.ChoiceScript?,
                                               assertions _: SwiftTLA._AuthoredAssertions?) throws -> SwiftTLA.TransitionEffectObservation? {
                        throw SwiftTLA.ModelCompositionError.missingBinding(Model.self, "linked input")
                    }
                    public static func output(_ request: SwiftTLA.TransitionEffectObservation) throws -> Output {
                        throw SwiftTLA.ModelCompositionError.missingBinding(Model.self, "linked output")
                    }
                    public static var wires: [SwiftTLA.SystemWire<Self>] { [] }
                    public static var handlers: [SwiftTLA.SystemHandler<Self>] { [] }
                    public static var queueOverfill: Property? { nil }
                    public static var unacceptedMessage: Property? { nil }
                    public static var stuckMailbox: Property? { nil }
                    public static var _assumptions: [SwiftTLA.SystemAssumption<Model>] { [] }
                    public static var _stateConstraints: [SwiftTLA.SystemStateConstraint<Model>] { [] }
                    public static var _actionConstraints: [SwiftTLA.SystemActionConstraint<Model>] { [] }
                }
                """
            return (spec, fields.walk, try boundValue(binding, identity: fields.identity))
        }
    }

    private static func boundOwnerCalls(_ binding: Gate.Result.Binding) throws -> String {
        guard let model = binding.owner.model else {
            throw SourceParseDiagnostic(message: "Resolve this holder's owner first.", source: binding.declaration)
        }
        let processes = binding.owner.processes.filter { $0.path.isEmpty }
        guard let inputs = binding.owner.authoredInputs, inputs.allSatisfy({ $0.fairness == .none }),
              model.fairnessGroups.isEmpty, !model.actions.contains(where: { $0.fairnessProjection != nil }),
              processes.allSatisfy({ $0.family == nil && Set($0.steps).isSubset(of: binding.owner.turnActions) }) else {
            throw SourceParseDiagnostic(message: "Resolve this holder's fairness on its bound sites.", source: binding.declaration)
        }
        let marks = try processes.compactMap { process -> String? in
            let flags = Set(process.steps.map { model.actions[$0].fairness })
            guard flags.count == 1, let flag = flags.first, let plan = process.plan else {
                throw SourceParseDiagnostic(message: "Resolve the fairness of this process.", source: binding.declaration)
            }
            guard flag != .none else { return nil }
            let name = String(reflecting: process.name.tla ?? process.name.unescapedSwift)
            let matches = plan.turns.map { "case ._inside_self(.\($0.name)): return true" }
            return """
                (name: \(name), isStrong: \(flag == .strong || flag == .strongEach), matches: { action in
                    switch action {
                    \(matches.joined(separator: "\n"))
                    default: return false
                    }
                }, changes: nil)
                """
        }
        let calls = processes.flatMap { process in
            (process.plan?.turns ?? []).map { turn in
                "case ._inside_self(.\(turn.name)): return .init(name: \(String(reflecting: turn.sourceLabel)))"
            }
        }
        let formal = calls.isEmpty ? "return _inputCall(action)?.0" : """
            switch action {
            \(calls.joined(separator: "\n"))
            default: return _inputCall(action)?.0
            }
            """
        return """
            public static var _ownerTurnCount: Int { \(binding.owner.sites.count) }
            public static func _ownerFairness(_ configuration: Configuration) throws
                -> [SwiftTLA.MachineFairnessCondition<SwiftTLA.SystemSnapshot<Self>, Action>] {
                [\(marks.joined(separator: ",\n"))]
            }
            public static func _boundCall(_ action: Action) -> SwiftTLA.FormalActionCall? {
                \(formal)
            }
            """
    }
}

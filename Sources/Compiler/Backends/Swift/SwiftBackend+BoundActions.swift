import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import enum SwiftTLAGateCore.Gate

extension Gate.Result.Binding {
    /// Match the authored signatures in the same order as the checked inputs.
    package var actionMethods: [(method: FunctionDeclSyntax, action: Gate.ActionHeader)] {
        guard let header = owner.header else { return [] }
        return declaration.memberBlock.members.compactMap { item in
            guard let method = item.decl.as(FunctionDeclSyntax.self),
                  let action = header.action(of: method, in: declaration) else { return nil }
            return (method, action)
        }
    }

    /// The checked receiver supplies a machine. Payload roles supply fields only.
    package var boundReceiver: (handle: String, type: String) {
        get throws {
            guard let header = owner.header, receivers.count == 1, let receiver = receivers.first else {
                throw SourceParseDiagnostic(message: "Resolve one model receiver for this holder.", source: declaration.name)
            }
            let handles = declaration.memberBlock.members.enumerated().compactMap { index, item -> String? in
                guard let supplied = header.suppliedType(at: index), supplied.genericArgumentClause == nil else { return nil }
                return Gate.StoredProperty(item)?.name
            }
            guard handles.count == 1, let handle = handles.first, suppliedRoles[handle]?.type == receiver.name else {
                throw SourceParseDiagnostic(message: "Resolve the holder's concrete receiver role.", source: declaration.name)
            }
            return (handle, receiver.name)
        }
    }
}

extension SwiftBackend {
    /// Each bound input is offered through its own typed action. Only the
    /// checked root turns and the concrete receiver supply internal moves.
    package static func boundActions(_ binding: Gate.Result.Binding) throws -> String {
        let receiver = try binding.receivers.isEmpty ? nil : binding.boundReceiver
        let methods = binding.actionMethods
        guard let inputs = binding.owner.authoredInputs, inputs.count == methods.count else {
            throw SourceParseDiagnostic(message: "Resolve the holder's public actions.", source: binding.declaration)
        }
        var surface = WiredActionSurface()
        // The root has a turn box but no entry in the member snapshot.
        // Name the actual leaf or concrete interleaving. An inferred protocol
        // witness need not be visible in the separately emitted declaration.
        let subject = try receiver.map { receiver -> (handle: String, type: String) in
            let model = binding.owner.resolvedOwner ?? binding.owner.model
            guard let field = model?.fields.first(where: { $0.name.unescapedSwift == receiver.handle }),
                  case .owned(let storage) = field.storage else {
                throw SourceParseDiagnostic(message: "Resolve the owned receiver's fields.", source: binding.declaration)
            }
            let composed = storage.contains { field in
                switch field {
                case .owned, .linked, .queue: true
                case .state, .effects, .carried, .position: false
                }
            }
            return (receiver.handle, composed ? receiver.type + "." + systemMachineName : receiver.type)
        }
        if let subject {
            surface.inside(WiredSystemSyntax.ownRole, machine: "OwnAction", index: nil)
            surface.inside(subject.handle, machine: subject.type, index: 0)
        }
        let operations = try zip(inputs, methods).map { input, method -> SwiftEmitter.PublicInput in
            let name = input.name.unescapedSwift
            guard name == method.action.name.unescapedSwift, input.parameters.count == method.action.parameters.count else {
                throw SourceParseDiagnostic(message: "Resolve this action's checked input.", source: method.method)
            }
            if receiver != nil {
                surface.input("OwnAction", operation: name, ownArguments: !input.parameters.isEmpty)
            }
            let fields = try method.action.parameters.map { ($0.label, try binding.boundType($0.type)) }
            return .init(name: method.method.name.trimmedDescription, fields: fields)
        }
        let turns = binding.owner.processes.filter { $0.path.isEmpty }.flatMap { $0.plan?.turns.map(\.name) ?? [] }
        guard turns.count == binding.owner.sites.count else {
            throw SourceParseDiagnostic(message: "Resolve each bound turn's action.", source: binding.declaration)
        }
        let own = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
        let choices = turns.enumerated().map { index, turn in
            "case \(index + 1): return .\(own)(.`\(turn)`)"
        }
        // A root turn has no member slot. Expose its selected typed leaf
        // to the same receipt walk as an ordinary owned system. Public inputs
        // retain their argument labels and values through _inputCall.
        let ownerTurn: String
        if turns.isEmpty {
            ownerTurn = ""
        } else {
            let sites = turns.map { "case .\(own)(.`\($0)`): return .`\($0)`" }
            ownerTurn = """
                public static func _ownAction(_ action: Action) -> OwnAction? {
                    switch action {
                    \(sites.joined(separator: "\n"))
                    default: return nil
                    }
                }
                """
        }
        let actions = operations.map(\.declaration) + turns.map { "case `\($0)`" }
        let roster = actions.joined(separator: "\n")
        var extra = ""
        let shape: String
        if let receiver {
            let child = WiredSystemSyntax.insideCaseName(receiver.handle)
            extra = "case 1: return SwiftTLA._ownedMemberAction(\(receiver.type).self, turn).map(Action.\(child))"
            shape = """
                public enum OwnAction: Swift.Hashable, Swift.Sendable {
                    public typealias Action = OwnAction
                    \(roster)
                    \(SwiftEmitter.systemActionsSource(operations))
                }
                """
        } else {
            // With no children, the public action is already the root's input.
            shape = "public typealias OwnAction = Action"
            surface.actionCases = actions
            surface.descriptions = operations.map { method in
                "case .\(method.name): return \(binding.machineScope)._SwiftTLASystem._inputCall(self)?.0.description ?? "
                    + String(reflecting: method.name)
            }
        }
        return """
            \(shape)
            \(ownerTurn)
            public typealias SystemEffects = SwiftTLA.NoWiredEffects
            \(try boundProperties(binding, receiver: subject, surface: surface))
            public static func _ownedAction(_ turn: SwiftTLA._OwnedTurn) -> Action? {
                switch turn.box {
                case 0:
                    switch turn.turn {
                    \(choices.joined(separator: "\n"))
                    default: return nil
                    }
                \(extra)
                default: return nil
                }
            }
            """
    }

    private static func boundProperties(
        _ binding: Gate.Result.Binding, receiver: (handle: String, type: String)?, surface: WiredActionSurface
    ) throws -> String {
        guard let model = binding.owner.resolvedOwner ?? binding.owner.model, let header = binding.owner.header else {
            throw SourceParseDiagnostic(message: "Resolve the holder's claims.", source: binding.declaration)
        }
        let own = header.checks.sorted { $0.key < $1.key }.compactMap { _, check -> String? in
            switch check.role {
            case .invariant, .reachable, .eventually, .alwaysEventually, .eventuallyAlways, .leadsTo, .temporal:
                return check.name.unescapedSwift
            default: return nil
            }
        }
        var cases = own.map { "case `\($0)`" }
        var declarations: [String] = []
        var lifted: [String] = []
        for (index, field) in model.fields.enumerated() {
            let role = field.name.unescapedSwift
            guard binding.suppliedRoles[role] != nil else { continue }
            if let receiver, role == receiver.handle {
                let type = receiver.type + ".Property"
                cases.append("case `\(role)`(\(type))")
                lifted.append("\(type).allCases.map(Property.`\(role)`)")
                continue
            }
            // Payload-only fields have no machine. Lift only the claims Gate
            // carried from this field, preserving the distinct checked paths.
            var names: [String] = []
            for claim in model.claims where claim.role == .invariant || claim.role == .reachable {
                guard case .member(let field, _, _, let origin) = claim.origin, field.index == index else { continue }
                let prefix = role + "."
                guard case .authored = origin, claim.name.swift.hasPrefix(prefix) else {
                    throw SourceParseDiagnostic(message: "Resolve the property path of '\(role)'.", source: binding.declaration)
                }
                names.append("case `\(Name.unescaped(String(claim.name.swift.dropFirst(prefix.count))))`")
            }
            guard !names.isEmpty else { continue }
            let type = "_MemberProperty_" + role
            declarations.append("""
                public enum \(type): Swift.Hashable, Swift.CaseIterable, Swift.Sendable {
                    \(names.joined(separator: "\n"))
                }
                """)
            cases.append("case `\(role)`(\(type))")
            lifted.append("\(type).allCases.map(Property.`\(role)`)")
        }
        let members = lifted.isEmpty ? "[]" : lifted.joined(separator: " + ")
        return (declarations + [surface.source(propertyCases: cases, ownProperties: own, extraProperties: members)])
            .joined(separator: "\n")
    }
}

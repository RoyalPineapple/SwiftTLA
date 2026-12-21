import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompiler
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension ModelExpansion {
    /// A refinement builds a value of another model in the module, with each setting and state property
    /// in declaration order. Use Swift's memberwise initializer whenever it is available to the caller.
    static func modelInitializers(
        _ model: StructDeclSyntax, system: WiredSystemSyntax.System?, syntax: StructModelSyntax? = nil,
        projectsState: Bool = false, positionType: String? = nil, carriesStorage: Bool = false
    ) throws -> [DeclSyntax] {
        let members = model.memberBlock.members
        let links = system?.requirements ?? []
        let required = Set(links.map(\.handle))
        let authored = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        let stored = members.compactMap(Gate.StoredProperty.init)
        // A handwritten init suppresses Swift's memberwise init. A private stored property restricts
        // access to it, and an owned or linked property stores its value in a private backing field.
        let needsInitializer = positionType != nil || !authored.isEmpty || stored.contains { field in
            WiredSystemSyntax.isMarkedMember(field.variable) || field.variable.modifiers.contains {
                $0.detail == nil && ($0.name.tokenKind == .keyword(.private) || $0.name.tokenKind == .keyword(.fileprivate))
            }
        }
        guard needsInitializer || projectsState else { return [] }

        var fields: [InitializerField] = []
        for property in stored {
            let variable = property.variable, binding = property.binding, name = property.identifier
            if required.contains(name.sourceIdentifierName) { continue }
            let held = WiredSystemSyntax.isMarkedMember(variable)
            let type: String
            if let annotation = binding.typeAnnotation {
                type = annotation.type.trimmedDescription
            } else if held, let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) {
                type = call.calledExpression.trimmedDescription
            } else {
                let read = try AuthoredStateField.read(members: [property.member], ownerName: model.name.text,
                    source: Syntax(model), model: syntax)
                guard let field = read.first else { return [] }
                type = field.emittedType
            }
            // The authored getter stays locked. Only the initializer copies the value through
            // the door. The gate carries the matching queues as part of the checked state.
            let linked = WiredSystemSyntax.isLinked(variable)
            let input: String, value: String
            if linked, let element = binding.typeAnnotation?.type.as(DictionaryTypeSyntax.self)?.value {
                input = "SwiftTLA.LinkedCopies<\(element.trimmedDescription)>"
                value = "\(name.text)._assigned(to: \(String(reflecting: name.sourceIdentifierName)))"
            } else {
                input = linked ? "SwiftTLA.LinkedDoor<\(type)>" : type
                value = linked ? "\(name.text)._assigned(to: \(String(reflecting: name.sourceIdentifierName)))" : name.text
            }
            let storage = held ? "_" + name.sourceIdentifierName : name.text
            fields.append(InitializerField(name: name, type: input, setting: property.setting,
                assignment: "self.\(storage) = \(value)"))
        }
        var projection: [DeclSyntax] = []
        if projectsState {
            projection.append(Self.projection(fields, carriesStorage: carriesStorage))
        }
        var signatures = [fields]
        if let positionType {
            // A family can be the target of an identity mapping or a translation between
            // different algorithms. Only the latter supplies the waiting positions.
            projection.append(Self.projection(fields, positionType: positionType))
            signatures.append(fields + [InitializerField(name: .identifier("position"), type: positionType, setting: false,
                assignment: "self._swiftTLAPosition = position")])
        }
        guard needsInitializer else { return projection }

        func initializer(_ parameters: [InitializerField]) -> DeclSyntax {
            let inputs = parameters.map { "\($0.name.text): \($0.type)" }.joined(separator: ", ")
            let assignments = parameters.map(\.assignment).joined(separator: "\n")
            return "init(\(raw: inputs)) { \(raw: assignments) }"
        }
        // Adding a member initializer suppresses the synthesized start. Keep its settings-only call
        // and let Swift evaluate the authored property defaults there.
        let settings = fields.filter(\.setting)
        if authored.isEmpty, fields.count != settings.count {
            signatures.insert(settings, at: 0)
        }
        let existing = Set(authored.map { $0.signature.parameterClause.parameters.map(\.firstName.sourceIdentifierName) })
        let needed = signatures.filter { !existing.contains($0.map(\.name.sourceIdentifierName)) }
        guard !links.isEmpty else { return needed.map(initializer) + projection }
        // The key paths check the endpoint types at the use site. Only the compiled
        // route names survive. Loading a caller never constructs or copies its service.
        let parameters = settings.map { "\($0.name.text): \($0.type)" } + links.map {
            "\($0.handle): Swift.KeyPath<_Owner, SwiftTLA.LinkedDoor<\($0.typeName)>>"
        }
        let body = authored.isEmpty ? settings.map(\.assignment).joined(separator: "\n")
            : "self.init(" + settings.map { "\($0.name.text): \($0.name.text)" }.joined(separator: ", ") + ")"
        let bound: DeclSyntax = "init<_Owner>(\(raw: parameters.joined(separator: ", "))) { \(raw: body) }"
        return needed.map { parameters -> DeclSyntax in
            "private \(initializer(parameters))"
        } + [bound] + projection
    }

    /// Only the target knows which inputs stay fixed. Its setting closures receive no state,
    /// so a mapping that reads a snapshot to bind a setting cannot type-check. A state
    /// property can depend on the snapshot or be a constant.
    private static func projection(
        _ fields: [InitializerField], positionType: String? = nil, carriesStorage: Bool = false
    ) -> DeclSyntax {
        var inputs = fields.enumerated().map { index, field in
            let argument = field.setting ? "(())" : "@escaping (_Source)"
            return "\(field.name.text) _field\(index): \(argument) throws -> \(field.type)"
        }.joined(separator: ", ")
        if let positionType {
            if !inputs.isEmpty { inputs += ", " }
            inputs += "position _position: @escaping (_Source) throws -> \(positionType)"
        }
        if !inputs.isEmpty { inputs += "," }
        func arguments(settings: Bool) -> String {
            fields.enumerated().compactMap { index, field -> String? in
                guard field.setting == settings else { return nil }
                return "\(field.name.sourceIdentifierName): _field\(index)(\(settings ? "()" : "_snapshot"))"
            }.joined(separator: ", ")
        }
        let configuration = arguments(settings: true)
        let setup = configuration.isEmpty ? "" : "let _configuration = try Configuration(\(configuration))"
        let initial = configuration.isEmpty ? "" : "configuration: _configuration"
        let mapped = configuration.isEmpty ? "" : ", configuration: _configuration"
        let factory: String
        if positionType != nil {
            factory = "try Machine._machineForRefinement(state, position: _position(_snapshot))"
        } else if carriesStorage {
            factory = "try Machine._machineForRefinement(state, carrying: _carry(_snapshot)\(mapped))"
        } else {
            factory = "Machine._machineForRefinement(state\(mapped))"
        }
        // The source supplies its hidden fields without exposing them as public API. A target
        // with no hidden state accepts any source. Otherwise the tuple labels and types must agree.
        let storage = carriesStorage ? "@escaping (_Source) -> Machine.Snapshot._Carried" : "(_Source) -> _Storage"
        let generic = carriesStorage ? "" : ", _Storage"
        let attempt = fields.contains { !$0.setting } ? "try " : ""
        return """
            static func _swiftTLAProject<_Source, _Result\(raw: generic)>(
                _ _carry: \(raw: storage), \(raw: inputs)
                _ check: ([Machine], (_Source) throws -> Machine) throws -> _Result
            ) throws -> _Result {
                \(raw: setup)
                return try check(Machine.initialMachines(\(raw: initial))) { _snapshot in
                    let state = \(raw: attempt)State(\(raw: arguments(settings: false)))
                    return \(raw: factory)
                }
            }
            """
    }
}

private struct InitializerField {
    let name: TokenSyntax
    let type: String
    let setting: Bool
    let assignment: String
}

extension ModelExpansion {
    /// Load a snapshot without running the authored initializer or choosing a new start.
    /// The extension preserves Swift's memberwise initializer on the original struct.
    static func loadingInitializer(_ storage: Gate.NativeStorage, members: [WiredSystemSyntax.System.Member] = []) -> String {
        var parameters = ["_swiftTLALoading _swiftTLAState: State"]
        var assignments = storage.state.map { "self.`\($0)` = _swiftTLAState.`\($0)`" }
        if !storage.settings.isEmpty {
            parameters.append("configuration _swiftTLAConfiguration: Configuration")
            assignments += storage.settings.map { "self.`\($0)` = _swiftTLAConfiguration.`\($0)`" }
        }
        // A process turn can only send through a door. The enclosing system
        // installs the actual service from its snapshot when loading the full model.
        for member in members where member.isLinked && member.initializedInInit {
            assignments.append("self.`_\(member.handle)` = .init(_requiring: \(String(reflecting: member.handle)))")
        }
        if let position = storage.position {
            let type = switch position {
            case .single: "Position"
            case .family(let key): "[\(key.trimmedDescription): Position]"
            }
            parameters.append("position _swiftTLALoadedPosition: \(type)? = nil")
            assignments.append("if let _swiftTLALoadedPosition { self._swiftTLAPosition = _swiftTLALoadedPosition }")
        }
        let access = storage.position == nil ? "" : "private "
        return "\(access)init(\(parameters.joined(separator: ", "))) {\n\(assignments.joined(separator: "\n"))\n}"
    }
}

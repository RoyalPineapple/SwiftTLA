import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompiler
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension ModelExpansion {
    static func memberDefaults(_ members: [WiredSystemSyntax.System.Member]) -> [String] {
        members.compactMap { member in
            guard member.site.as(VariableDeclSyntax.self)?.bindings.first?.initializer != nil else { return nil }
            return "self._\(member.handle) = Self._swiftTLAStart_\(member.handle)"
        }
    }

    /// A refinement builds a value of another model in the module, with each setting and state property
    /// in declaration order. Use Swift's memberwise initializer whenever it is available to the caller.
    static func modelInitializers(
        _ model: StructDeclSyntax, system: WiredSystemSyntax.System?, syntax: StructModelSyntax? = nil,
        projectsState: Bool = false, positionType: String? = nil, carriesStorage: Bool = false
    ) throws -> [DeclSyntax] {
        let members = model.memberBlock.members
        let links = system?.requirements ?? []
        let required = Set(links.map(\.handle))
        let held = system?.members ?? []
        let heldNames = Set(held.map(\.handle)).union(required)
        let authored = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        let stored = members.compactMap(Gate.StoredProperty.init)
        // A handwritten init suppresses Swift's memberwise init. A private stored property restricts
        // access to it, and an owned or linked property stores its value in a private backing field.
        // Swift's memberwise initializer is internal at most, so another module builds a public or package model
        // only through an initializer the macro writes (`outsideAccess`).
        let initialized = stored.filter { $0.binding.initializer != nil }
        let defaults = initialized.map {
            "self.\($0.backingName) = Self._swiftTLAStart_\($0.name)"
        }
        let needsExplicitStart = positionType != nil || !authored.isEmpty || stored.contains { field in
            heldNames.contains(field.name) || field.variable.modifiers.contains {
                $0.detail == nil && ($0.name.tokenKind == .keyword(.private) || $0.name.tokenKind == .keyword(.fileprivate))
            }
        } || outsideAccess(model) != nil
        let needsInitializer = needsExplicitStart || !defaults.isEmpty
        guard needsInitializer || projectsState else { return [] }

        var projection: [DeclSyntax] = []
        var fields: [InitializerField] = []
        for property in stored {
            let binding = property.binding, name = property.identifier
            if required.contains(property.name) { continue }
            let member = held.first { $0.handle == property.name }
            let type: String
            if let annotation = binding.typeAnnotation {
                type = annotation.type.trimmedDescription
            } else if let member {
                type = member.typeName
            } else {
                let read = try AuthoredStateField.read(members: [property.member], ownerName: model.name.text,
                    source: Syntax(model), model: syntax)
                guard let field = read.first else { return [] }
                type = field.emittedType
            }
            // The authored getter stays locked. Only the initializer copies the value through
            // the door. The gate carries the matching queues as part of the checked state.
            let input: String, value: String
            if let member, member.isLinked {
                let wrapper = member.isCopies ? "LinkedCopies" : "LinkedDoor"
                input = "SwiftTLA.\(wrapper)<\(member.typeName)>"
                value = "\(name.text)._assigned(to: \(String(reflecting: name.sourceIdentifierName)))"
            } else {
                input = type
                value = name.text
            }
            if member == nil, var start = binding.initializer?.value {
                if let macro = start.as(MacroExpansionExprSyntax.self), macro.macroName.text == "anyOf" {
                    start = ModelWord.anyOf.expression(of: macro)
                }
                projection.append("private var \(raw: property.backingName): \(raw: type)")
                projection.append("private static var _swiftTLAStart_\(raw: property.name): \(raw: type) { \(start) }")
            }
            let storage = property.backingName == property.name ? name.text : property.backingName
            fields.append(InitializerField(name: name, type: input, setting: property.setting,
                assignment: "self.\(storage) = \(value)"))
        }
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

        let settings = fields.filter(\.setting)
        // Moving defaults to backing slots suppresses Swift's ordinary memberwise initializer.
        // Preserve its omitted arguments in declaration order, without evaluating supplied fields.
        let memberwiseDefaults = needsExplicitStart ? Set<String>() : Set(initialized.map(\.name))
        func initializer(_ parameters: [InitializerField]) -> DeclSyntax {
            let inputs = parameters.map { field in
                let name = field.name.sourceIdentifierName
                let value = memberwiseDefaults.contains(name) ? " = \(model.name.text)._swiftTLAStart_\(name)" : ""
                return "\(field.name.text): \(field.type)\(value)"
            }.joined(separator: ", ")
            let starts = parameters.count == settings.count ? defaults : []
            let assignments = (starts + parameters.map(\.assignment)).joined(separator: "\n")
            // The settings-only start is the one another module builds the struct with (`outsideAccess`).
            let start = links.isEmpty && parameters.map(\.name.text) == settings.map(\.name.text)
            let access = start ? outsideAccess(model).map { $0 + " " } ?? "" : ""
            return "\(raw: access)init(\(raw: inputs)) { \(raw: assignments) }"
        }
        // A separate settings-only start is necessary when the full initializer has no defaults.
        if needsExplicitStart, authored.isEmpty, fields.count != settings.count {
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
        let body = authored.isEmpty ? (defaults + settings.map(\.assignment)).joined(separator: "\n")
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
        var assignments = storage.state.map { "self.`\(storage.storedName($0))` = _swiftTLAState.`\($0)`" }
        if !storage.settings.isEmpty {
            parameters.append("configuration _swiftTLAConfiguration: Configuration")
            assignments += storage.settings.map { "self.`\($0)` = _swiftTLAConfiguration.`\($0)`" }
        }
        // The own machine holds no member. The system replaces each one from its snapshot when it loads the whole
        // model. Until then a member that the authored init builds is a stand-in: a linked member gets an empty door,
        // and an owned member is built with the same arguments as in the authored init.
        assignments += memberDefaults(members)
        for member in members where member.initializedInInit {
            if member.isLinked {
                assignments.append("self.`_\(member.handle)` = .init(_requiring: \(String(reflecting: member.handle)))")
                continue
            }
            let arguments = (member.configuration ?? []).map { $0.swift(reading: "_swiftTLAConfiguration") }
                + member.bindings.map { "\($0.label): \\Self.$\($0.target)" }
            assignments.append("self.`_\(member.handle)` = \(member.typeName)(\(arguments.joined(separator: ", ")))")
        }
        for position in storage.positions {
            let loaded = "_swiftTLALoaded" + position.label.prefix(1).uppercased() + position.label.dropFirst()
            parameters.append("\(position.label) \(loaded): \(position.storedType)? = nil")
            assignments.append("if let \(loaded) { self.\(position.storage) = \(loaded) }")
        }
        let access = storage.positions.isEmpty ? "" : "private "
        return "\(access)init(\(parameters.joined(separator: ", "))) {\n\(assignments.joined(separator: "\n"))\n}"
    }
}

extension ModelExpansion {
    /// The access of the settings-only initializer another module builds a public or package model with: the struct's,
    /// or a setting's if that is narrower, so it reaches no further than the author's own declarations. Nil when that
    /// is internal or less, where Swift's memberwise initializer already reaches every caller the struct does.
    static func outsideAccess(_ model: StructDeclSyntax) -> String? {
        let settings = model.memberBlock.members.compactMap(Gate.StoredProperty.init).filter(\.setting)
        let access = ([model.modifiers] + settings.map(\.variable.modifiers)).map(accessRank).min() ?? 2
        return access >= accessRank(.keyword(.public)) ? "public" : access == accessRank(.keyword(.package)) ? "package" : nil
    }

    /// The access a declaration's modifiers give it, ordered from private to public. A setter's own access
    /// (`private(set)`) does not count: the initializer only reads the getter's.
    private static func accessRank(_ modifiers: DeclModifierListSyntax) -> Int {
        modifiers.lazy.filter { $0.detail == nil }.map { accessRank($0.name.tokenKind) }.first { $0 >= 0 }
            ?? accessRank(.keyword(.internal))
    }

    private static func accessRank(_ keyword: TokenKind) -> Int {
        switch keyword {
        case .keyword(.private): 0
        case .keyword(.fileprivate): 1
        case .keyword(.internal): 2
        case .keyword(.package): 3
        case .keyword(.public), .keyword(.open): 4
        default: -1
        }
    }
}

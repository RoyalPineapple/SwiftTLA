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
        projectsState: Bool = false, executable: Bool = false, positionType: String? = nil, carriesStorage: Bool = false,
        targetBinding: Bool = false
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
        let needsInitializer = needsExplicitStart || !defaults.isEmpty || executable
        // A peer accessor cannot see its holder's layout. Bind the declaration
        // here, including generic holders whose owned requests cross a module.
        var projection: [DeclSyntax] = []
        for (index, member) in held.enumerated() {
            if member.isLinked {
                projection.append("""
                    public static var _swiftTLALink_\(raw: member.handle): SwiftTLA._LinkTarget {
                        .member(\(literal: index), \(literal: member.handle))
                    }
                    """)
            } else {
                projection.append("public static var _swiftTLAMember_\(raw: member.handle): Swift.Int { \(literal: index) }")
            }
        }
        for (index, link) in links.enumerated() {
            projection.append("""
                public static var _swiftTLALink_\(raw: link.handle): SwiftTLA._LinkTarget {
                    .requirement(\(literal: index), \(literal: link.handle))
                }
                """)
        }
        guard needsInitializer || projectsState else { return projection }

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
                value = "\(name.text)._assigned(to: Self._swiftTLALink_\(name.sourceIdentifierName))"
            } else {
                input = type
                value = name.text
            }
            if member == nil, let value = binding.initializer?.value {
                var start = StartReads([:]).visit(value)
                if let macro = start.as(MacroExpansionExprSyntax.self), macro.macroName.text == "anyOf" {
                    start = ModelWord.anyOf.expression(of: macro)
                }
                projection.append("private var \(raw: property.backingName): \(raw: type)")
                projection.append("private static var _swiftTLAStart_\(raw: property.name): \(raw: type) { \(start.trimmed) }")
            }
            let storage = property.backingName == property.name ? name.text : property.backingName
            fields.append(InitializerField(name: name, type: input, setting: property.setting,
                assignment: "self.\(storage) = \(value)"))
        }
        if targetBinding, system != nil, held.allSatisfy({ !$0.isLinked }), fields.allSatisfy({ !$0.setting }) {
            let inputs = ["_swiftTLAFields _: ()"] + fields.map { "\($0.name.text): \($0.type)" }
            let assignments = fields.map(\.assignment).joined(separator: "\n")
            projection.append("init(\(raw: inputs.joined(separator: ", "))) { \(raw: assignments) }")
        }
        if executable {
            // A saved projection supplies every field, including values with
            // authored defaults. Rehydration must not run a start or choose.
            let state = fields.filter { !$0.setting }
            let settings = fields.filter(\.setting)
            var inputs = ["_swiftTLAFields _: ()"] + state.map { "\($0.name.text): \($0.type)" }
            if !settings.isEmpty { inputs.append("configuration: Configuration") }
            let assignments = state.map(\.assignment) + settings.map { "self.\($0.name.text) = configuration.\($0.name.text)" }
            let visibility = targetBinding ? "" : "private "
            projection.append("\(raw: visibility)init(\(raw: inputs.joined(separator: ", "))) { \(raw: assignments.joined(separator: "\n")) }")
        }
        if projectsState {
            projection.append(Self.projection(fields, carriesStorage: carriesStorage))
            // A setting with an `@In` domain makes `Configuration.init` check it, so the init throws.
            let checksSettings = members.compactMap(Gate.StoredProperty.init).contains { property in
                property.setting && property.variable.attributes.contains {
                    $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "In"
                }
            }
            projection.append(Self.authoredProjection(fields, carriesStorage: carriesStorage, checksSettings: checksSettings))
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

        let roles = Set(held.filter(\.supplied).map(\.handle))
        let settings = fields.filter { $0.setting || roles.contains($0.name.sourceIdentifierName) }
        let start = StartArguments(stored, initializer: authored.first)
        let selected = !start.labels.isEmpty
        if selected {
            projection.append(start.constructor(authored.first, initialized: initialized, fields: fields, settings: settings,
                linked: Set(held.filter(\.isLinked).map(\.handle)), targetBinding: targetBinding))
        }
        let arguments = settings.map { "\($0.name.text): \($0.name.text)" }
        let forward = "self.init(" + (start.labels.map { $0 + ": nil" } + arguments).joined(separator: ", ") + ")"
        // Moving defaults to backing slots suppresses Swift's ordinary memberwise initializer.
        // Preserve its omitted arguments in declaration order, without evaluating supplied fields.
        let memberwiseDefaults = needsExplicitStart ? Set<String>() : Set(initialized.map(\.name))
        func initializer(_ parameters: [InitializerField]) -> DeclSyntax {
            let inputs = parameters.map { field in
                let name = field.name.sourceIdentifierName
                let value = memberwiseDefaults.contains(name) ? " = \(model.name.text)._swiftTLAStart_\(name)" : ""
                return "\(field.name.text): \(field.type)\(value)"
            }.joined(separator: ", ")
            let starting = parameters.count == settings.count
            let starts = starting ? defaults : []
            let assignments = starting && selected ? forward : (starts + parameters.map(\.assignment)).joined(separator: "\n")
            // The settings-only start is the one another module builds the struct with (`outsideAccess`).
            let start = links.isEmpty && parameters.map(\.name.text) == settings.map(\.name.text)
            let access = start || executable ? outsideAccess(model).map { $0 + " " } ?? "" : ""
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
        // bound slots survive. Loading a caller never constructs or copies its service.
        let parameters = settings.map { "\($0.name.text): \($0.type)" } + links.map {
            "\($0.handle): Swift.KeyPath<_Owner, SwiftTLA.LinkedDoor<\($0.typeName)>>"
        }
        let call = authored.first.map { StartArguments.forward([], parameters: $0.signature.parameterClause.parameters) }
        let body = call ?? (selected ? forward : (defaults + settings.map(\.assignment)).joined(separator: "\n"))
        let bound: DeclSyntax = "init<_Owner>(\(raw: parameters.joined(separator: ", "))) { \(raw: body) }"
        if targetBinding { return needed.map(initializer) + [bound] + projection }
        return needed.map { parameters -> DeclSyntax in
            "private \(initializer(parameters))"
        } + [bound] + projection
    }

    /// A refinement the author wrote as a property that builds this model: `var spec: Target { Target(limit: 3, count: n) }`.
    /// The source's getter runs on each source state, so no part of the mapping is compiled a second time. The settings are
    /// read from the getter's value on `sample`, and every mapped state must agree with them.
    private static func authoredProjection(
        _ fields: [InitializerField], carriesStorage: Bool, checksSettings: Bool
    ) -> DeclSyntax {
        let settings = fields.filter(\.setting)
        let configuration = settings.map { "\($0.name.sourceIdentifierName): _sampled.\($0.name.text)" }.joined(separator: ", ")
        // The settings come from the mapping's value on the sample; with no settings the sample is not read.
        let setup = settings.isEmpty ? "" : "let _sampled = try _mapping(_sample)\n"
            + "let _configuration = \(checksSettings ? "try " : "")Configuration(\(configuration))"
        let initial = settings.isEmpty ? "" : "configuration: _configuration"
        let same = settings.map { "_mapped.\($0.name.text) == _sampled.\($0.name.text)" }.joined(separator: " && ")
        let agree = settings.isEmpty ? "" : "guard \(same) else { throw SwiftTLA.ExplorationError.configurationMismatch }"
        let mapped = settings.isEmpty ? "" : ", configuration: _configuration"
        let copied = fields.filter { !$0.setting }.map { ", \($0.name.sourceIdentifierName): _mapped.\($0.name.text)" }.joined()
        let state = "Self(_swiftTLAFields: ()\(copied)\(mapped))"
        let factory = carriesStorage ? "try Self._machineForRefinement(\(state), carrying: _carry(_snapshot)\(mapped))" : state
        // A model with no fields still runs the getter on every state, so its faults are found.
        let read = settings.isEmpty && copied.isEmpty ? "_ = try _mapping(_snapshot)" : "let _mapped = try _mapping(_snapshot)"
        let storage = carriesStorage ? "@escaping (_Source) -> Self._Carried" : "(_Source) -> _Storage"
        let generic = carriesStorage ? "" : ", _Storage"
        return """
            static func _swiftTLAProjectAuthored<_Source, _Result\(raw: generic)>(
                _ _carry: \(raw: storage), _ _mapping: @escaping (_Source) throws -> Self, from _sample: _Source,
                _ check: ([Self], (_Source) throws -> Self) throws -> _Result
            ) throws -> _Result {
                \(raw: setup)
                return try check(Self.initialMachines(\(raw: initial))) { _snapshot in
                    \(raw: read)
                    \(raw: agree)
                    return \(raw: factory)
                }
            }
            """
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
            factory = "try Self._machineForRefinement(state, position: _position(_snapshot))"
        } else if carriesStorage {
            factory = "try Self._machineForRefinement(state, carrying: _carry(_snapshot)\(mapped))"
        } else {
            factory = "state"
        }
        // The source supplies its hidden fields without exposing them as public API. A target
        // with no hidden state accepts any source. Otherwise the tuple labels and types must agree.
        let storage = carriesStorage ? "@escaping (_Source) -> Self._Carried" : "(_Source) -> _Storage"
        let generic = carriesStorage ? "" : ", _Storage"
        let attempt = fields.contains { !$0.setting } ? "try " : ""
        let supplied = ["_swiftTLAFields: ()", arguments(settings: false), initial].filter { !$0.isEmpty }.joined(separator: ", ")
        return """
            static func _swiftTLAProject<_Source, _Result\(raw: generic)>(
                _ _carry: \(raw: storage), \(raw: inputs)
                _ check: ([Self], (_Source) throws -> Self) throws -> _Result
            ) throws -> _Result {
                \(raw: setup)
                return try check(Self.initialMachines(\(raw: initial))) { _snapshot in
                    let state = \(raw: attempt)Self(\(raw: supplied))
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

/// The start cursor supplies selected values by name. Both the public initializer
/// and the enumerator enter the same body, including its original assignment order.
struct StartArguments {
    let members: Set<String>
    let choices: [String]
    private let values: Set<String>
    var labels: [String] {
        (members.isEmpty ? [] : ["_swiftTLAMembers"]) + choices.map { "_swiftTLAChoice_" + $0 }
    }

    init(_ stored: [Gate.StoredProperty], initializer: InitializerDeclSyntax?) {
        var initialized = Set<String>()
        var offers = Set<String>()
        var beforeChoice = Set<String>()
        // Swift runs stored defaults before init. Only a choice inside init
        // can read fields that already have a value.
        for field in stored {
            guard let value = field.binding.initializer?.value else { continue }
            initialized.insert(field.name)
            if value.as(MacroExpansionExprSyntax.self)?.macroName.text == "anyOf" { offers.insert(field.name) }
        }
        for item in initializer?.body?.statements ?? [] {
            guard let (name, _, value) = Self.assignment(item) else { continue }
            if value.as(MacroExpansionExprSyntax.self)?.macroName.text == "anyOf" {
                beforeChoice = initialized
                offers.insert(name)
            }
            initialized.insert(name)
        }
        members = Set(stored.filter { $0.isMember && initialized.contains($0.name) }.map(\.name))
        choices = stored.map(\.name).filter(offers.contains)
        // The macro can run before sibling declarations are bound. The emitter
        // supplies only the values the checked choice domains actually needed.
        values = Set(stored.filter {
            !$0.setting && !$0.isMember && beforeChoice.contains($0.name) && !offers.contains($0.name)
        }.map(\.name))
    }

    private static func assignment(_ item: CodeBlockItemSyntax) -> (String, ExprSyntax, ExprSyntax)? {
        guard let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression,
              let assignment = Gate.splitAssignment(expression),
              let name = Gate.explicitField(assignment.target) ?? assignment.target.as(DeclReferenceExprSyntax.self)?.baseName
        else { return nil }
        return (name.sourceIdentifierName, assignment.target, assignment.value)
    }

    static func forward(_ labels: [String], parameters: FunctionParameterListSyntax) -> String {
        let arguments = parameters.map { parameter in
            let label = parameter.firstName.text
            return (label == "_" ? "" : label + ": ") + (parameter.secondName ?? parameter.firstName).text
        }
        return "self.init(" + (labels.map { $0 + ": nil" } + arguments).joined(separator: ", ") + ")"
    }

    private func selection(_ name: String) -> String? {
        if members.contains(name) { return "_swiftTLAMembers?._" + name }
        if choices.contains(name) { return "_swiftTLAChoice_" + name }
        if values.contains(name) { return "_swiftTLAValue_" + name }
        return nil
    }

    fileprivate func constructor(
        _ authored: InitializerDeclSyntax?, initialized: [Gate.StoredProperty], fields: [InitializerField],
        settings: [InitializerField], linked: Set<String>, targetBinding: Bool
    ) -> DeclSyntax {
        var inputs = members.isEmpty ? [] : ["_swiftTLAMembers: _SwiftTLAInitialMembers?"]
        for field in fields where choices.contains(field.name.sourceIdentifierName) {
            inputs.append("_swiftTLAChoice_\(field.name.sourceIdentifierName): Swift.Optional<\(field.type)>")
        }
        for field in fields where values.contains(field.name.sourceIdentifierName) {
            inputs.append("_swiftTLAValue_\(field.name.sourceIdentifierName): Swift.Optional<\(field.type)> = nil")
        }
        var body = initialized.map { field -> String in
            let fallback = "Self._swiftTLAStart_\(field.name)"
            let target = "self.\(field.backingName) = "
            guard var selected = selection(field.name) else { return target + fallback }
            if linked.contains(field.name) {
                selected = "_swiftTLAMembers.map { .init($0._\(field.name), role: Self._swiftTLALink_\(field.name)) }"
            }
            return target + selected + " ?? " + fallback
        }
        if let authored {
            inputs += authored.signature.parameterClause.parameters.map {
                $0.with(\.defaultValue, nil).with(\.trailingComma, nil).trimmedDescription
            }
            let reads = StartReads(Dictionary(uniqueKeysWithValues: initialized.filter { !$0.isMember }.map { ($0.name, $0.backingName) }))
            for original in authored.body?.statements ?? [] {
                let item = reads.visit(original)
                guard let (name, target, value) = Self.assignment(item), let selected = selection(name) else {
                    body.append(item.trimmedDescription)
                    continue
                }
                let field = target.as(DeclReferenceExprSyntax.self).map { "self." + $0.baseName.text } ?? target.trimmedDescription
                let expression = value.as(MacroExpansionExprSyntax.self).flatMap {
                    $0.macroName.text == "anyOf" ? ModelWord.anyOf.expression(of: $0) : nil
                } ?? value
                body.append("""
                    if let _selected = \(selected) {
                        \(field) = _selected
                    } else {
                        \(field) = \(expression.trimmedDescription)
                    }
                    """)
            }
        } else {
            inputs += settings.map { "\($0.name.text): \($0.type)" }
            body += settings.map(\.assignment)
        }
        let access = targetBinding ? "" : "private "
        return "\(raw: access)init(\(raw: inputs.joined(separator: ", "))) { \(raw: body.joined(separator: "\n")) }"
    }
}

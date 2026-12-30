import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompiler
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

/// `@Linked var chime = Chime()`: a member the model does not own. The property's getter is locked, so the model's own
/// code cannot read the member or call it; it reaches the member through its front door, `$chime`, which sends it
/// actions. The member is stored in `_chime`.
public protocol LinkedExpansion: AccessorMacro, PeerMacro {}

extension LinkedExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        let (name, _, binding) = try linkedProperty(declaration)
        if binding.initializer != nil {
            return ["""
                @available(*, unavailable, message: "Use the linked door $\(raw: name)")
                get { fatalError() }
                """]
        }
        if let model = Gate.copyModel(in: binding) {
            return [
                """
                @storageRestrictions(initializes: _\(raw: name)) init(initialValue) {
                    _\(raw: name) = SwiftTLA.LinkedCopies<\(model)>(initialValue, role: Self._swiftTLALink_\(raw: name))
                }
                """,
                """
                @available(*, unavailable, message: "Use the linked door $\(raw: name)[id]")
                get { fatalError() }
                """
            ]
        }
        let message = "'\(name)' is @Linked: the model does not own it. "
            + "Send it an action with $\(name).send(_:) and handle its outputs here."
        return [
            """
            @storageRestrictions(initializes: _\(raw: name)) init(initialValue) {
                _\(raw: name) = SwiftTLA.LinkedDoor(initialValue, role: Self._swiftTLALink_\(raw: name))
            }
            """,
            """
            @available(*, unavailable, message: \(literal: message))
            get { fatalError() }
            """
        ]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let (name, type, binding) = try linkedProperty(declaration)
        if let model = Gate.copyModel(in: binding) {
            return [
                "private var _\(raw: name): SwiftTLA.LinkedCopies<\(model)>",
                """
                private(set) var $\(raw: name): SwiftTLA.LinkedCopies<\(model)> {
                    get { _\(raw: name) }
                    set { _\(raw: name) = newValue }
                    _modify {
                        _\(raw: name)._exchangeRequests(&_swiftTLARequests)
                        defer { _\(raw: name)._exchangeRequests(&_swiftTLARequests) }
                        yield &_\(raw: name)
                    }
                }
                """
            ]
        }
        // A peer expansion cannot see an enclosing init. The host resolves whether
        // an uninitialized declaration is constructed there or supplied by its parent.
        let door: DeclSyntax = """
            private(set) var $\(raw: name): SwiftTLA.LinkedDoor<\(raw: type)> {
                get { _\(raw: name) }
                _modify {
                    _\(raw: name)._exchangeRequests(&_swiftTLARequests)
                    defer { _\(raw: name)._exchangeRequests(&_swiftTLARequests) }
                    yield &_\(raw: name)
                }
            }
            """
        guard binding.initializer != nil else { return [door] }
        return ["private var _\(raw: name): SwiftTLA.LinkedDoor<\(raw: type)>", door]
    }
}

extension ModelExpansion {
    static func linkedStorage(_ system: WiredSystemSyntax.System, targetBinding: Bool = false) -> [DeclSyntax] {
        var defaults: [DeclSyntax] = []
        let fields = system.members.map { member in
            let type = member.isCopies ? "[MemberID<\(member.typeName)>: \(member.typeName)]" : member.typeName
            return "let _\(member.handle): \(type)"
        }
        let visibility = targetBinding ? "" : "private "
        if !fields.isEmpty {
            defaults.append("\(raw: visibility)struct _SwiftTLAInitialMembers: Swift.Sendable { \(raw: fields.joined(separator: "\n")) }")
        }
        for member in system.members {
            let expression = member.site.as(VariableDeclSyntax.self)?.bindings.first?.initializer?.value.trimmed
            let name = member.handle
            let type = member.typeName
            // The chosen value is the actual member. Use the same typed door
            // and declaration role for checked and ordinary construction.
            let value = member.isCopies ? "[MemberID<\(type)>: \(type)]" : type
            if let original = expression {
                let expression = StartReads([:]).visit(original)
                let storage: String, build: String
                if member.isLinked {
                    let wrapper = member.isCopies ? "LinkedCopies" : "LinkedDoor"
                    storage = "SwiftTLA.\(wrapper)<\(type)>"
                    build = ".init(\(expression), role: Self._swiftTLALink_\(name))"
                } else {
                    storage = value
                    build = "\(expression)"
                }
                defaults.append("private static var _swiftTLAStart_\(raw: name): \(raw: storage) { \(raw: build) }")
            }
        }
        return defaults + (system.members + system.requirements).compactMap { member in
            guard member.isLinked, !member.isCopies,
                  let variable = member.site.as(VariableDeclSyntax.self),
                  variable.bindings.first?.initializer == nil else { return nil }
            let start = member.requiresLink ? " = .init(_requiring: Self._swiftTLALink_\(member.handle))" : ""
            return "private var _\(raw: member.handle): SwiftTLA.LinkedDoor<\(raw: member.typeName)>\(raw: start)"
        }
    }
}

extension LinkedExpansion {
    private static func linkedProperty(_ declaration: some DeclSyntaxProtocol) throws -> (String, String, PatternBindingSyntax) {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              variable.bindingSpecifier.tokenKind == .keyword(.var) else {
            throw SourceParseDiagnostic(message: "Put @Linked on a stored `var` of a @TLAModel struct that holds another "
                + "model: `@Linked var chime = Chime()`.", source: declaration)
        }
        if let modifier = variable.modifiers.first(where: { $0.detail != nil }) {
            throw SourceParseDiagnostic(message: "Remove '\(modifier.trimmedDescription)': nothing can set a @Linked "
                + "member, and its own model's code cannot read it.", source: modifier)
        }
        if let type = binding.typeAnnotation?.type.trimmedDescription { return (name, type, binding) }
        if let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) {
            return (name, call.calledExpression.trimmedDescription, binding)
        }
        throw SourceParseDiagnostic(message: "Give '\(name)' its model's type: `@Linked var \(name): Chime`.", source: binding)
    }
}

/// In a mutating action, unoptimized Swift can spill a whole copy of the
/// holder for each getter. Expose a direct field read within the module.
/// A serialized getter cannot mention the private backing storage.
private func storageGetter(_ declaration: some DeclSyntaxProtocol, field: String) -> AccessorDeclSyntax {
    if let variable = declaration.as(VariableDeclSyntax.self),
       !variable.modifiers.contains(where: { $0.detail == nil && ["public", "package", "open"].contains($0.name.text) }),
       !variable.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "usableFromInline" }) {
        return "@_transparent get { \(raw: field) }"
    }
    return "get { \(raw: field) }"
}

/// `@Owned private(set) var bell = Bell()`: a member the model owns. The model's own code calls it and reads it, and
/// the model's `@Outputs(of: \Self.bell)` method takes each output the member makes right after the call into the
/// member returns, before the caller's next line: the property's `_modify` accessor hands the member to the call, then
/// passes what the member said to `_swiftTLATakeOutputs_bell()`, which `@TLAModel` generates. The member is stored
/// in `_bell`.
public protocol OwnedExpansion: AccessorMacro, PeerMacro {}

extension OwnedExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        let (name, _, binding) = try ownedProperty(declaration)
        let copy = Gate.copyModel(in: binding)
        let start = copy.map { "\n\($0.trimmedDescription)._swiftTLAStartCopies(&_\(name))" } ?? ""
        var accessors: [AccessorDeclSyntax] = [
            "@storageRestrictions(initializes: _\(raw: name)) init(initialValue) { _\(raw: name) = initialValue }",
            storageGetter(declaration, field: "_" + name),
            // An initializer assigns the member through `init`, which Swift uses only for a property with a setter.
            "set { _\(raw: name) = newValue\(raw: start) }",
            "_modify { yield &self[_swiftTLAChild_\(raw: name): nil, assertions: nil] }"
        ]
        if binding.initializer != nil { accessors.removeFirst() }
        return accessors
    }

    /// One lending accessor covers both direct application calls and checked calls.
    static func childAccess(in declaration: some DeclGroupSyntax) throws -> [DeclSyntax] {
        try declaration.memberBlock.members.compactMap { item in
            guard let variable = item.decl.as(VariableDeclSyntax.self), variable.attributes.contains(where: {
                $0.as(AttributeSyntax.self).flatMap(SourceDeclarationTypes.attributeName) == "Owned"
            }) else { return nil }
            return try childAccess(for: variable)
        }
    }

    private static func childAccess(for declaration: VariableDeclSyntax) throws -> DeclSyntax {
        let (name, type, binding) = try ownedProperty(declaration)
        let copy = Gate.copyModel(in: binding)
        let begin: String, collect: String
        if copy == nil {
            begin = "self._\(name)._swiftTLARequests = _swiftTLARequests?.child"
            collect = "_swiftTLARequests?.take(&self._\(name)._swiftTLARequests, from: Self._swiftTLAMember_\(name))"
        } else {
            begin = """
                for _index in self._\(name).indices {
                    self._\(name).values[_index]._swiftTLARequests = _swiftTLARequests?.child
                }
                """
            collect = """
                for _index in self._\(name).indices {
                    _swiftTLARequests?.take(&self._\(name).values[_index]._swiftTLARequests, from: Self._swiftTLAMember_\(name))
                }
                """
        }
        return """
        subscript(_swiftTLAChild_\(raw: name) _choices: SwiftTLA.ChoiceScript?,
                          assertions _assertions: SwiftTLA._AuthoredAssertions?) -> \(raw: type) {
            get { self._\(raw: name) }
            _modify {
                do {
                    if _swiftTLARequests != nil { \(raw: begin) }
                    _assertions?.enterOwned(\(literal: name))
                    defer {
                        _assertions?.leaveOwned()
                        if _swiftTLARequests != nil { \(raw: collect) }
                    }
                    yield &self._\(raw: name)
                }
                _swiftTLATakeOutputs_\(raw: name)(choices: _choices, assertions: _assertions)
            }
        }
        """
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let (name, type, _) = try ownedProperty(declaration)
        return ["private var _\(raw: name): \(raw: type)"]
    }

    /// The property's name and the member's type: its annotation, or the type its initial value builds, `Bell(...)`.
    private static func ownedProperty(_ declaration: some DeclSyntaxProtocol) throws -> (String, String, PatternBindingSyntax) {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              variable.bindingSpecifier.tokenKind == .keyword(.var) else {
            throw SourceParseDiagnostic(message: "Put @Owned on a stored `var` of a @TLAModel struct that holds another "
                + "model: `@Owned private(set) var bell = Bell()`.", source: declaration)
        }
        if let type = binding.typeAnnotation?.type.trimmedDescription { return (name, type, binding) }
        if let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) {
            return (name, call.calledExpression.trimmedDescription, binding)
        }
        throw SourceParseDiagnostic(message: "Give '\(name)' its model's type: `@Owned private(set) var \(name): Bell`.",
            source: binding)
    }
}

/// Only a real start needs inline member defaults. Swift would otherwise evaluate them
/// before every initializer body, even one restoring a complete state.
public protocol StartMembersExpansion: BodyMacro {}
extension StartMembersExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        providingBodyFor declaration: some DeclSyntaxProtocol & WithOptionalCodeBlockSyntax,
        in context: some MacroExpansionContext
    ) throws -> [CodeBlockItemSyntax] {
        guard let initializer = declaration.as(InitializerDeclSyntax.self), let original = declaration.body,
              let arguments = node.arguments?.as(LabeledExprListSyntax.self) else { return [] }
        if let labels = arguments.last?.expression.as(ArrayExprSyntax.self), !labels.elements.isEmpty {
            let inputs = labels.elements.compactMap { $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue }
            let call = StartArguments.forward(inputs, parameters: initializer.signature.parameterClause.parameters)
            return ["\(raw: call)"]
        }
        var storage: [String: String] = [:]
        var defaults: [CodeBlockItemSyntax] = []
        if let entries = arguments.first?.expression.as(DictionaryExprSyntax.self)?.content.as(DictionaryElementListSyntax.self) {
            for entry in entries {
                guard let name = entry.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                      let field = entry.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return [] }
                defaults.append("self.\(raw: field) = Self._swiftTLAStart_\(raw: name)")
                storage[name] = field
            }
        }
        let fields = StartReads(storage)
        return defaults + original.statements.map { fields.visit($0) }
    }
}

/// An initializer can read a default before it sets its last field. Access the
/// backing slot directly while Swift still forbids a computed getter on self.
/// Gate admits only field assignments and parameters named for settings here.
final class StartReads: SyntaxRewriter {
    let names: [String: String]

    init(_ names: [String: String]) {
        self.names = names
        super.init(viewMode: .sourceAccurate)
    }

    // A word in a generated initializer loses its enclosing model in Swift's
    // macro context. Expand deterministic choices here, including nested ones.
    override func visit(_ node: MacroExpansionExprSyntax) -> ExprSyntax {
        let visited = super.visit(node)
        guard node.macroName.text == ModelWord.choose.rawValue, ModelWord.hasChoiceArguments(node),
              let choice = visited.as(MacroExpansionExprSyntax.self) else { return visited }
        return ModelWord.choose.expression(of: choice)
            .with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> ExprSyntax {
        let field = node.baseName.sourceIdentifierName
        guard let storage = names[field], node.argumentNames == nil else { return ExprSyntax(node) }
        if let parent = node.parent?.as(MemberAccessExprSyntax.self), parent.declName.id == node.id,
           Gate.explicitField(ExprSyntax(parent)) == nil { return ExprSyntax(node) }
        return ExprSyntax(node.with(\.baseName, .identifier(storage,
            leadingTrivia: node.baseName.leadingTrivia, trailingTrivia: node.baseName.trailingTrivia)))
    }
}

/// Move a stored default to the start initializer. Even a simple Swift property
/// initializer would otherwise run before the first assignment of a snapshot.
public protocol StateFieldExpansion: AccessorMacro {}
extension StateFieldExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let field = Gate.StoredProperty(MemberBlockItemSyntax(decl: declaration)) else { return [] }
        return [
            storageGetter(declaration, field: field.backingName),
            "set { \(raw: field.backingName) = newValue }",
            "_modify { yield &\(raw: field.backingName) }"
        ]
    }
}

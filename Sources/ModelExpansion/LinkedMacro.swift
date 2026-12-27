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
        if let model = Gate.copyModel(in: binding) {
            return [
                """
                @storageRestrictions(initializes: _\(raw: name)) init(initialValue) {
                    _\(raw: name) = SwiftTLA.LinkedCopies<\(model)>(initialValue, role: \(literal: name))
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
                _\(raw: name) = SwiftTLA.LinkedDoor(initialValue, role: \(literal: name))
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
                }
                """
            ]
        }
        // A peer expansion cannot see an enclosing init. The host resolves whether
        // an uninitialized declaration is constructed there or supplied by its parent.
        let door: DeclSyntax = "var $\(raw: name): SwiftTLA.LinkedDoor<\(raw: type)> { _\(raw: name) }"
        guard binding.initializer != nil else { return [door] }
        return ["private var _\(raw: name): SwiftTLA.LinkedDoor<\(raw: type)>", door]
    }
}

extension ModelExpansion {
    static func linkedStorage(_ system: WiredSystemSyntax.System) -> [DeclSyntax] {
        (system.members + system.requirements).compactMap { member in
            guard member.isLinked, !member.isCopies,
                  let variable = member.site.as(VariableDeclSyntax.self),
                  variable.bindings.first?.initializer == nil else { return nil }
            let start = member.requiresLink ? " = .init(_requiring: \(String(reflecting: member.handle)))" : ""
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
        // A dictionary of copies marks each copy before the access, so a copy the access adds is marked too.
        let copy = Gate.copyModel(in: binding)
        let marking = copy != nil ? "_swiftTLAMarkCopies_\(name)()\n" : ""
        let start = copy.map { "\n\($0.trimmedDescription)._swiftTLAStartCopies(&_\(name))" } ?? ""
        return [
            "@storageRestrictions(initializes: _\(raw: name)) init(initialValue) { _\(raw: name) = initialValue }",
            "get { _\(raw: name) }",
            // An initializer assigns the member through `init`, which Swift uses only for a property with a setter.
            "set { _\(raw: name) = newValue\(raw: start) }",
            """
            _modify {
                \(raw: marking)yield &_\(raw: name)
                _swiftTLATakeOutputs_\(raw: name)()
            }
            """
        ]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let (name, type, binding) = try ownedProperty(declaration)
        guard Gate.copyModel(in: binding) != nil else { return ["private var _\(raw: name): \(raw: type)"] }
        return [
            "private var _\(raw: name): \(raw: type)",
            """
            /// The mark of the copies in `\(raw: name)`: set by a step of the model's own, so each copy's requests find it.
            private var _swiftTLAMark_\(raw: name): SwiftTLA.TLAValue.IntegerLiteralType = 0
            """
        ]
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

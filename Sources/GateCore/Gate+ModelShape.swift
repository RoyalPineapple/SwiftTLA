import SwiftSyntax

extension Gate {
    /// A declaration with a held model or an output handler uses system wiring.
    package static func hasMembers(_ declaration: some DeclGroupSyntax) -> Bool {
        declaration.memberBlock.members.contains { member in
            if let variable = member.decl.as(VariableDeclSyntax.self) { return isHeld(variable) }
            if let function = member.decl.as(FunctionDeclSyntax.self) { return handlerMark(function) != nil }
            return false
        }
    }

    /// Recognize the authoring form before checking its bodies, so malformed
    /// declarations get their own diagnostic.
    package static func isStructModel(_ declaration: some DeclGroupSyntax, isSystem: Bool? = nil) -> Bool {
        guard let model = declaration.as(StructDeclSyntax.self) else { return false }
        return hasModelDeclarations(model) || (!(isSystem ?? hasMembers(model)) && hasStoredProperty(model, ownOnly: false))
    }

    /// A nested record belongs to the model's own part. For a system with
    /// only handlers, stored own state can require value conformance even
    /// though the handlers will be removed from the native compiler's view.
    package static func supportsNestedRecords(_ declaration: some DeclGroupSyntax) -> Bool {
        guard let model = declaration.as(StructDeclSyntax.self) else { return false }
        if hasModelDeclarations(model) { return true }
        guard hasMembers(model) else { return hasStoredProperty(model, ownOnly: false) }
        let hasHandler = model.memberBlock.members.contains { member in
            member.decl.as(FunctionDeclSyntax.self).map { handlerMark($0) != nil } == true
        }
        return hasHandler && hasStoredProperty(model, ownOnly: true)
    }

    private static func hasModelDeclarations(_ model: StructDeclSyntax) -> Bool {
        (try? outputDeclaration(in: model)) != nil || model.memberBlock.members.contains { member in
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                return function.attributes.has(Vocabulary.action) || function.attributes.has(Vocabulary.process)
            }
            guard let property = member.decl.as(VariableDeclSyntax.self) else { return false }
            return property.attributes.has(Vocabulary.assumption) || property.attributes.has(Vocabulary.constraint)
        }
    }

    private static func hasStoredProperty(_ model: StructDeclSyntax, ownOnly: Bool) -> Bool {
        model.memberBlock.members.contains { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !variable.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  !ownOnly || !isHeld(variable) else { return false }
            // System configuration is loaded separately from the own state.
            return variable.bindings.contains { binding in
                isStored(binding) && (!ownOnly || variable.bindingSpecifier.text != "let" || binding.initializer != nil)
            }
        }
    }

    /// A stored binding has no accessors or only property observers.
    package static func isStored(_ binding: PatternBindingSyntax) -> Bool {
        guard let block = binding.accessorBlock else { return true }
        guard case .accessors(let accessors) = block.accessors else { return false }
        let observers: [TokenKind] = [.keyword(.willSet), .keyword(.didSet)]
        return accessors.allSatisfy { observers.contains($0.accessorSpecifier.tokenKind) }
    }
}

import SwiftSyntax

extension FieldIdentityProjection {
    /// The scalar snapshot uses Swift's memberwise initializer for its single State field.
    static func validateStoredSnapshot(in machine: StructDeclSyntax) throws {
        let diagnostic = "typed dispatch requires direct stored Snapshot state"
        let snapshots = machine.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .filter { $0.name.text == "Snapshot" }
        guard snapshots.count == 1, let snapshot = snapshots.first else { throw invalid(diagnostic, at: machine) }

        let members = snapshot.memberBlock.members.map(\.decl)
        let stored = members.compactMap { $0.as(VariableDeclSyntax.self) }.filter { variable in
            !variable.modifiers.contains { $0.name.text == "static" }
        }
        guard snapshot.attributes.isEmpty,
              !members.contains(where: {
                  $0.is(InitializerDeclSyntax.self) || $0.is(IfConfigDeclSyntax.self) || $0.is(MacroExpansionDeclSyntax.self)
              }),
              stored.count == 1, let declaration = stored.first, declaration.modifiers.map(\.name.text) == ["public"],
              declaration.attributes.isEmpty, declaration.bindingSpecifier.text == "let",
              declaration.bindings.count == 1, let binding = declaration.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "state",
              binding.typeAnnotation?.type.tokens(viewMode: .sourceAccurate).map(\.text) == ["State"],
              binding.initializer == nil, binding.accessorBlock == nil else {
            throw invalid(diagnostic, at: snapshot)
        }
    }
}

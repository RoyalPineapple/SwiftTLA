import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompiler
import SwiftTLACompilerSupport

extension ModelExpansion {
    /// A refinement builds a value of another model in the module, with each setting and state property
    /// in declaration order. Use Swift's memberwise initializer whenever it is available to the caller.
    static func modelInitializers(_ model: StructDeclSyntax, projectsState: Bool = false) throws -> [DeclSyntax] {
        let members = model.memberBlock.members
        let authored = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        let stored = members.compactMap { member -> (MemberBlockItemSyntax, VariableDeclSyntax, PatternBindingSyntax)? in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
                  let binding = variable.bindings.first, binding.accessorBlock == nil,
                  variable.bindingSpecifier.tokenKind == .keyword(.var) || binding.initializer == nil else { return nil }
            return (member, variable, binding)
        }
        // A handwritten init suppresses Swift's memberwise init. A private stored property restricts
        // access to it, and an owned or linked property stores its value in a private backing field.
        let needsInitializer = !authored.isEmpty || stored.contains { _, variable, _ in
            WiredSystemSyntax.isMarkedMember(variable) || variable.modifiers.contains {
                $0.detail == nil && ($0.name.tokenKind == .keyword(.private) || $0.name.tokenKind == .keyword(.fileprivate))
            }
        }
        guard needsInitializer || projectsState else { return [] }

        var fields: [InitializerField] = []
        for (member, variable, binding) in stored {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return [] }
            let held = WiredSystemSyntax.isMarkedMember(variable)
            let type: String
            if let annotation = binding.typeAnnotation {
                type = annotation.type.trimmedDescription
            } else if held, let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) {
                type = call.calledExpression.trimmedDescription
            } else {
                let read = try AuthoredStateField.read(members: [member], ownerName: model.name.text, source: Syntax(model))
                guard let field = read.first else { return [] }
                type = field.emittedType
            }
            // The authored getter stays locked. Only the initializer copies the value through
            // the door. The gate carries the matching queues as part of the checked state.
            let linked = WiredSystemSyntax.isLinked(variable)
            let input = linked ? "SwiftTLA.LinkedDoor<\(type)>" : type
            let value = linked ? "SwiftTLA.look(\(name.text)[dynamicMember: \\.self])" : name.text
            let storage = held ? "_" + name.sourceIdentifierName : name.text
            fields.append(InitializerField(name: name, type: input, setting: variable.bindingSpecifier.tokenKind == .keyword(.let),
                assignment: "self.\(storage) = \(value)"))
        }
        let projection = projectsState ? [Self.projection(fields)] : []
        // A model that keeps only settings can already have exactly this initializer.
        guard needsInitializer, !authored.contains(where: {
            $0.signature.parameterClause.parameters.map(\.firstName.sourceIdentifierName) == fields.map(\.name.sourceIdentifierName)
        }) else { return projection }

        func initializer(_ parameters: [InitializerField]) -> DeclSyntax {
            let inputs = parameters.map { "\($0.name.text): \($0.type)" }.joined(separator: ", ")
            let assignments = parameters.map(\.assignment).joined(separator: "\n")
            return "init(\(raw: inputs)) { \(raw: assignments) }"
        }
        // Adding a member initializer suppresses the synthesized start. Keep its settings-only call
        // and let Swift evaluate the authored property defaults there.
        let settings = fields.filter(\.setting)
        if authored.isEmpty, fields.count != settings.count {
            return [initializer(settings), initializer(fields)] + projection
        }
        return [initializer(fields)] + projection
    }

    /// Only the target knows which inputs stay fixed. Its setting closures receive no state,
    /// so a mapping that reads a snapshot to bind a setting cannot type-check. A state
    /// property can depend on the snapshot or be a constant.
    private static func projection(_ fields: [InitializerField]) -> DeclSyntax {
        let inputs = fields.enumerated().map { index, field in
            let argument = field.setting ? "(())" : "@escaping (_Source)"
            return "\(field.name.text) _field\(index): \(argument) throws -> \(field.type)"
        }.joined(separator: ", ")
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
        return """
            static func _swiftTLAProject<_Source, _Result>(
                _: _Source.Type, \(raw: inputs),
                _ check: ([Machine], (_Source) throws -> Machine) throws -> _Result
            ) throws -> _Result {
                \(raw: setup)
                return try check(Machine.initialMachines(\(raw: initial))) { _snapshot in
                    let state = try State(\(raw: arguments(settings: false)))
                    return Machine._machineForRefinement(state\(raw: mapped))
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

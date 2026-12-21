import SwiftSyntax

extension Gate {
    /// A stored property has a single role, even when a sibling type is unavailable
    /// to the attached macro. The initializer, state loader and exporter share it.
    package enum Storage {
        case state
        case setting
        case constant(ExprSyntax)

        package init?(_ variable: VariableDeclSyntax, _ binding: PatternBindingSyntax) {
            guard binding.accessorBlock == nil else { return nil }
            if variable.bindingSpecifier.tokenKind == .keyword(.let), let value = binding.initializer?.value {
                self = .constant(value)
                return
            }
            guard !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) else { return nil }
            self = variable.bindingSpecifier.tokenKind == .keyword(.var) ? .state : .setting
        }
    }
}

extension Gate {
    /// The fields to copy when resuming an existing machine. The process counter
    /// and saved values belong to the machine, outside the author's State.
    package struct NativeStorage {
        package enum Position {
            case single
            case family(TypeSyntax)
        }

        package let state: [String]
        package let settings: [String]
        package let position: Position?
        package let hasMachine: Bool

        package init(_ declaration: StructDeclSyntax, checked: DeclarationResult) {
            let process = declaration.memberBlock.members.lazy.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
                .first { $0.attributes.has(Vocabulary.process) }
            // Keep the author's spelling of a family key, including type aliases.
            position = process.map { method in
                method.signature.parameterClause.parameters.first.map { Position.family($0.type) } ?? .single
            }
            func unescaped(_ name: String) -> String {
                guard name.hasPrefix("`"), name.hasSuffix("`") else { return name }
                return String(name.dropFirst().dropLast())
            }
            if let model = checked.model {
                let end = checked.process?.position.index ?? model.fields.count
                state = model.fields.prefix(end).compactMap { field in
                    field.name.swift == "$effects" ? nil : unescaped(field.name.swift)
                }
                settings = model.settings.map { unescaped($0.name.swift) }
                hasMachine = !model.fields.isEmpty || !model.actions.isEmpty
                return
            }

            // An adjacent type may be unavailable to a single-declaration macro.
            // Collect only stored names. Swift supplies their types at the call site.
            var fields: [String] = [], inputs: [String] = []
            var action = false
            for member in declaration.memberBlock.members {
                if let method = member.decl.as(FunctionDeclSyntax.self), method.attributes.has(Vocabulary.action) { action = true }
                guard let variable = member.decl.as(VariableDeclSyntax.self), let binding = variable.bindings.first,
                      let token = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { continue }
                let name = unescaped(token.text)
                switch Storage(variable, binding) {
                case .state: fields.append(name)
                case .setting: inputs.append(name)
                case .constant, nil: continue
                }
            }
            state = fields
            settings = inputs
            hasMachine = action || process != nil || !fields.isEmpty
                || Gate.modelAttribute(in: declaration)?.argumentList?.contains(where: { $0.label?.text == "outputs" }) == true
        }
    }
}

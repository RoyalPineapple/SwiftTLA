import SwiftTLA
import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport

/// Swift names and parameters exposed by the generated machine.
package struct GeneratedMachineAPI: Sendable, Equatable {
    package struct Variable: Sendable, Equatable {
        package let swiftIdentifier: String
        package var argumentLabel: String { swiftIdentifier.replacingOccurrences(of: "`", with: "") }
        package let id: VariableID
        init(formalName: String, id: VariableID) throws {
            self.swiftIdentifier = try nativeSourceIdentifier(formalName)
            self.id = id
        }
    }

    package struct Binding: Sendable, Equatable {
        package let swiftIdentifier: String
        package let isPublic: Bool

        var argumentPrefix: String { swiftIdentifier == "_" ? "" : swiftIdentifier + ": " }

        init(formalName: String, isPublic: Bool) throws {
            self.swiftIdentifier = formalName == "_" ? "_" : try nativeSourceIdentifier(formalName)
            self.isPublic = isPublic
        }
    }

    package struct Action: Sendable, Equatable {
        package let compiledAction: ActionID
        package let swiftIdentifier: String
        package let bindings: [Binding]
    }

    package let variables: [Variable]
    package let actions: [Action]

    package init(layout: CompiledLayout, actions: [CompiledAction], authoredActionNames: [String: String] = [:], payloadLabels: [String: [String]] = [:]) throws {
        let variables = try layout.variables.filter {
            $0.declaration.origin == .source
        }.map { variable in
            return try Variable(
                formalName: variable.declaration.name,
                id: variable.id
            )
        }
        let actionIdentifiers = Self.generatedIdentifiers(layout.actions.map {
            authoredActionNames[$0.declaration.name] ?? $0.declaration.name
        }, fallback: "action")
        let compiledActions = Dictionary(uniqueKeysWithValues: actions.map { ($0.id, $0) })
        let actions = try zip(layout.actions, actionIdentifiers).map { layoutAction, identifier in
            guard let action = compiledActions[layoutAction.id] else {
                throw Self.missingDeclaration("action", named: layoutAction.declaration.name)
            }
            let name = authoredActionNames[layoutAction.declaration.name] ?? layoutAction.declaration.name
            let labels = payloadLabels[name]
            let exposesAll = labels?.count == action.bindings.count
            let visible = action.bindings.filter { exposesAll || $0.literalMembers?.count != 1 }
            if let labels, labels.count != visible.count {
                throw SourceParseDiagnostic(message: "Match the action payload to the number of bound arguments.", source: name)
            }
            let publicNames = Dictionary(uniqueKeysWithValues:
                zip(visible.map(\.binder), labels ?? visible.map(\.sourceName)))
            let bindings = try action.bindings.map { binding in
                let publicName = publicNames[binding.binder]
                return try Binding(formalName: publicName ?? binding.sourceName, isPublic: publicName != nil)
            }
            return Action(compiledAction: layoutAction.id, swiftIdentifier: identifier, bindings: bindings)
        }

        self.variables = variables
        self.actions = actions
    }

    private static func missingDeclaration(_ kind: String, named name: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .compilationIdentityMismatch,
            stage: .lowering,
            path: "machineSurfacePlan.\(kind).\(name)",
            expected: "a declaration in the compiled layout",
            actual: "no matching declaration identity",
            nextSafeAction: "Compile the model again from its current source."
        )
    }

    static func generatedIdentifiers(_ names: [String], fallback: String) -> [String] {
        let reserved: Set<String> = ["_", "init", "deinit", "subscript", "rawValue"]
        var used: Set<String> = []
        return names.map { name in
            let scalars = name.unicodeScalars.map { scalar -> Character in
                switch scalar.value {
                case 65...90, 97...122, 48...57, 95: Character(String(scalar))
                default: "_"
                }
            }
            var base = String(scalars)
            if base.isEmpty { base = fallback }
            if base.unicodeScalars.first.map({ (48...57).contains($0.value) }) == true || reserved.contains(base) {
                base = "\(fallback)_\(base)"
            }
            var identifier = base
            var suffix = 2
            while used.contains(identifier) {
                identifier = "\(base)_\(suffix)"
                suffix += 1
            }
            used.insert(identifier)
            if let token = Parser.parse(source: identifier).firstToken(viewMode: .sourceAccurate),
               case .keyword = token.tokenKind {
                return "`\(identifier)`"
            }
            return identifier
        }
    }
}

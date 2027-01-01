import SwiftTLA
import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import typealias SwiftTLACheckedModel.FieldID
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name

/// Swift names and parameters exposed by the generated machine.
package struct GeneratedMachineAPI: Sendable, Equatable {
    /// One of the author's stored properties: its checked field and its Swift name.
    package struct Variable: Sendable, Equatable {
        package let swiftIdentifier: String
        package var argumentLabel: String { swiftIdentifier.replacingOccurrences(of: "`", with: "") }
        package let id: FieldID
        init(name: String, id: FieldID) throws {
            self.swiftIdentifier = try nativeSourceIdentifier(name)
            self.id = id
        }
    }

    package struct Binding: Sendable, Equatable {
        package let binder: BinderID
        package let swiftIdentifier: String
        package let isPublic: Bool

        var declarationPrefix: String { swiftIdentifier == "_" ? "" : swiftIdentifier + ": " }
        var argumentPrefix: String { declarationPrefix.replacingOccurrences(of: "`", with: "") }

        init(binder: BinderID, formalName: String, isPublic: Bool) throws {
            self.binder = binder
            self.swiftIdentifier = formalName == "_" ? "_" : try nativeSourceIdentifier(formalName)
            self.isPublic = isPublic
        }
    }

    package struct Action: Sendable, Equatable {
        package let compiledAction: ActionID
        package let swiftIdentifier: String
        package let bindings: [Binding]

        /// The exposed form of one of the action's own resolved bindings.
        subscript(binder: BinderID) -> Binding { bindings.first { $0.binder == binder }! }
    }

    package let variables: [Variable]
    package let actions: [Action]

    /// `fields` are the gate's checked fields: the author's stored properties are those with `.state` storage.
    package init(
        fields: [Model.Field], actions: CompiledActionCatalog, actionCases: [String: GeneratedSurface.ActionCase] = [:]
    ) throws {
        let variables = try fields.indices.filter { fields[$0].storage == .state }.map { index in
            try Variable(name: fields[index].name.unescapedSwift, id: FieldID(index))
        }
        let actionIdentifiers = Self.generatedIdentifiers(actions.map { $0.declaration.name }, fallback: "action",
            fixed: actionCases.mapValues(\.identifier))
        let generatedActions = try zip(actions, actionIdentifiers).map { action, identifier in
            let name = action.declaration.name
            let labels = actionCases[name]?.labels
            let exposesAll = labels?.count == action.bindings.count
            let visible = action.bindings.filter { exposesAll || $0.literalMembers?.count != 1 }
            if let labels, labels.count != visible.count {
                throw SourceParseDiagnostic(message: "Match the action payload to the number of bound arguments.", source: name)
            }
            let publicNames = Dictionary(uniqueKeysWithValues:
                zip(visible.map(\.binder), labels ?? visible.map(\.sourceName)))
            let bindings = try action.bindings.map { binding in
                let publicName = publicNames[binding.binder]
                return try Binding(binder: binding.binder, formalName: publicName ?? binding.sourceName, isPublic: publicName != nil)
            }
            return Action(compiledAction: action.id, swiftIdentifier: identifier, bindings: bindings)
        }

        self.variables = variables
        self.actions = generatedActions
    }

    static func generatedIdentifiers(
        _ names: [String], fallback: String, fixed: [String: String] = [:]
    ) -> [String] {
        let reserved: Set<String> = ["_", "init", "deinit", "subscript", "rawValue"]
        // An implicit terminal can also add a raw value to a String enum.
        // Leave both the declared identifiers and their formal values free.
        var used = Set(fixed.values.map(Name.unescaped)).union(fixed.keys)
        return names.map { name in
            if let identifier = fixed[name] { return identifier }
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

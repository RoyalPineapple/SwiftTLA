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
        /// The parameter's place in its checked action.
        package let parameter: Int
        /// The author's name of the parameter.
        package let name: String
        /// The argument label of the action's case. Every parameter is in the case.
        package let swiftIdentifier: String

        var declarationPrefix: String { swiftIdentifier == "_" ? "" : swiftIdentifier + ": " }
        var argumentPrefix: String { declarationPrefix.replacingOccurrences(of: "`", with: "") }

        init(parameter: Int, name: String, label: String) throws {
            self.parameter = parameter
            self.name = name
            self.swiftIdentifier = label == "_" ? "_" : try nativeSourceIdentifier(label)
        }
    }

    package struct Action: Sendable, Equatable {
        /// One of the checked model's actions, by its place in `Model.actions`, or the step generated for an algorithm
        /// that can finish: once every process has finished, it leaves the state as it is (`Terminating`).
        package enum Step: Hashable, Sendable {
            case checked(Int)
            case terminating

            /// The name of the generated end step, in TLA+ and in Swift.
            package static let terminatingName = "Terminating"
        }
        package let step: Step
        /// The action's own name: a process turn's label, else the author's method (`@TLAName` first).
        package let name: String
        package let swiftIdentifier: String
        package let bindings: [Binding]

        /// The checked action, unless this is the generated end step.
        package var checkedIndex: Int? {
            if case .checked(let index) = step { return index }
            return nil
        }
        package var isTermination: Bool { step == .terminating }

        /// The exposed form of the action's parameter at `parameter`.
        subscript(parameter: Int) -> Binding { bindings[parameter] }
    }

    package let variables: [Variable]
    package let actions: [Action]

    /// The author's stored properties are the checked fields with `.state` storage. `actionCases` spells each
    /// action's case as the author declared it, by action name.
    package init(
        checked: Model, methods: Set<String>,
        processes: [Model.Process], actionCases: [String: GeneratedSurface.ActionCase] = [:]
    ) throws {
        let fields = checked.fields
        let variables = try fields.indices.filter { fields[$0].storage == .state }.map { index in
            try Variable(name: fields[index].name.unescapedSwift, id: FieldID(index))
        }
        let steps = Self.ownSteps(of: checked, methods: methods, processes: processes)
        let actionIdentifiers = Self.generatedIdentifiers(steps.map(\.name), fallback: "action",
            fixed: actionCases.mapValues(\.identifier))
        let generatedActions = try zip(steps, actionIdentifiers).map { step, identifier in
            let names = step.parameters.map(\.name.unescapedSwift)
            let labels = actionCases[step.name]?.labels ?? names
            guard labels.count == names.count else {
                throw SourceParseDiagnostic(message: "Match the action payload to the number of bound arguments.", source: step.name)
            }
            let bindings = try names.indices.map { try Binding(parameter: $0, name: names[$0], label: labels[$0]) }
            return Action(step: step.step, name: step.name, swiftIdentifier: identifier, bindings: bindings)
        }

        self.variables = variables
        self.actions = generatedActions
    }

    /// The machine's own steps, in the checked model's order: the author's `@Action` methods (`methods`, by Swift name)
    /// and the turns of the model's own `processes`. A held member's operations are the member's steps. An algorithm
    /// that keeps a position, and so can finish, ends with the generated `Terminating` step.
    private static func ownSteps(
        of checked: Model, methods: Set<String>, processes: [Model.Process]
    ) -> [(step: Action.Step, name: String, parameters: [Model.Parameter])] {
        var turnNames: [Int: String] = [:]
        for process in processes {
            for (index, turn) in zip(process.steps, process.turns) { turnNames[index] = turn.action }
        }
        var steps: [(step: Action.Step, name: String, parameters: [Model.Parameter])] = []
        for (index, action) in checked.actions.enumerated() {
            if let turn = turnNames[index] {
                steps.append((.checked(index), turn, action.parameters))
            } else if methods.contains(action.name.unescapedSwift) {
                steps.append((.checked(index), action.name.tla ?? action.name.unescapedSwift, action.parameters))
            }
        }
        if processes.contains(where: { $0.plan?.canOmitPosition == false }) {
            steps.append((.terminating, Action.Step.terminatingName, []))
        }
        return steps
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

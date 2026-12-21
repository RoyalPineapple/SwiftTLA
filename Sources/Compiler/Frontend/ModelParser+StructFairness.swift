import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Name
import enum SwiftTLAGateCore.Gate

extension StructModelSyntax {
    /// A family can be named without any payload, or restricted to a process by
    /// supplying its first argument. These selectors never become sendable action cases.
    func fairnessTargets(access: String) -> String {
        var declarations = ["\(access)static var next: Self { Self() }"]
        for action in actions {
            let name = Name.unescaped(action.swiftName)
            if name != "next" { declarations.append("\(access)static var `\(name)`: Self { Self() }") }
            if let first = action.parameters.first {
                let argument = "\(first.label) _: \(first.type.trimmedDescription)"
                declarations.append("\(access)static func `\(name)`(\(argument)) -> Self { Self() }")
            }
        }
        return "\(access)struct FairnessTarget: Sendable {\n\(declarations.joined(separator: "\n"))\n}\n"
    }
}

extension ParserSession {
    enum ParsedFairness {
        case profile(FairnessProfileDecl)
        case conditions([FairnessCondition])
    }

    func readFairness(
        _ property: StructModelSyntax.CheckingProperty, model: StructModelSyntax
    ) throws(SourceParseDiagnostic) -> ParsedFairness {
        guard let rule = property.check.fairness, let call = Gate.FairnessSelection.call(in: property.body) else {
            throw SourceParseDiagnostic(message: "Write one .weak or .strong fairness rule.", source: property.body)
        }
        var names: [String] = []
        for name in rule.actions {
            guard let action = model.actions.first(where: { Name.unescaped($0.swiftName) == name }) else {
                throw SourceParseDiagnostic(message: "Name an action or process step of this model.", source: call)
            }
            // A declaration can still be waiting for sibling types. Compare the
            // resolved domains locally only when no checked group was available.
            if model.checkedModel == nil, case .group = rule.target, let parameter = property.parameters.first {
                let population = try parameterDomain(parameter, model: model.typeName)
                guard let first = action.parameters.first else {
                    throw SourceParseDiagnostic(message: "A grouped action needs a participant.", source: call)
                }
                let domain = try parameterDomain(first, model: model.typeName)
                guard population.element == domain.element, population.domain == domain.domain else {
                    throw SourceParseDiagnostic(message: "The fairness parameter and each action must range over the same population.", source: call)
                }
            }
            names.append(action.caseName)
        }
        let strong = rule.strong
        switch rule.target {
        case .excluding:
            return .profile(.init(name: property.name, excludedLabels: names.map { .init(name: $0) }))
        case .group:
            return .conditions([fairnessGroup(names, strong: strong, each: !property.parameters.isEmpty)])
        case .projection(let on, let preserving):
            let args = Array(call.arguments)
            let scopes = try projectionScopes(for: property, model: model)
            var conditions: [FairnessCondition] = []
            for scope in scopes {
                let base: FairnessCondition
                if let preserving {
                    guard let value = decodeTypedFacadeValue(args[preserving].expression, scope: scope) else {
                        throw SourceParseDiagnostic(message: "Name a state value to preserve.", source: args[preserving])
                    }
                    base = .weakFairnessNextPreserving(value)
                } else if let name = names.first {
                    base = strong ? .strongFairness(name) : .weakFairness(name)
                } else {
                    base = strong ? .strongFairnessNext : .weakFairnessNext
                }
                if let on {
                    guard let projection = decodeTypedFacadeValue(args[on].expression, scope: scope) else {
                        throw SourceParseDiagnostic(message: "Write the state expression whose changes count as progress.", source: args[on])
                    }
                    conditions.append(.projected(base, projection))
                } else {
                    conditions.append(base)
                }
            }
            return .conditions(conditions)
        }
    }

    private func projectionScopes(
        for property: StructModelSyntax.CheckingProperty, model: StructModelSyntax
    ) throws(SourceParseDiagnostic) -> [TypedFacadeScope] {
        // Projections are evaluated in the root scope. Instantiate a finite enum or Bool here,
        // keeping the action family whole for each projection.
        var scopes = [sourceScope]
        if let parameter = property.parameters.first {
            let choice = try parameterDomain(parameter, model: model.typeName)
            let values: [TLAValue]
            if parameter.domain == nil, case .named(let type) = choice.element, let definition = enumDefinition(named: type) {
                values = definition.finiteValues
            } else if parameter.domain == nil, choice.element == .bool {
                values = [.bool(false), .bool(true)]
            } else {
                throw SourceParseDiagnostic(message: "A projection parameter ranges over a finite enum or Bool. "
                    + "Omit @In or use anyOf: for configured process fairness.", source: parameter.syntax)
            }
            scopes = values.map { sourceScope.extending(binding: parameter.name, to: .value($0), shape: choice.element) }
        }
        return scopes
    }

    func fairnessGroup(_ names: [String], strong: Bool, each: Bool) -> FairnessCondition {
        if each {
            return strong ? .strongFairnessEachActionGroup(names) : .weakFairnessEachActionGroup(names)
        }
        return strong ? .strongFairnessActionGroup(names) : .weakFairnessActionGroup(names)
    }
}

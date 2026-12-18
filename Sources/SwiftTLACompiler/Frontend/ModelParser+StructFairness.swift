import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    /// A family can be named without any payload, or restricted to a process by
    /// supplying its first argument. These selectors never become sendable action cases.
    func fairnessTargets(access: String) -> String {
        var declarations = ["\(access)static var next: Self { Self() }"]
        for action in actions {
            let name = action.function.name.sourceIdentifierName
            if name != "next" { declarations.append("\(access)static var `\(name)`: Self { Self() }") }
            if let first = action.parameters.first {
                let argument = "\(first.label) _: \(first.type.trimmedDescription)"
                declarations.append("\(access)static func `\(name)`(\(argument)) -> Self { Self() }")
            }
        }
        return "\(access)struct FairnessTarget: Swift.Sendable {\n\(declarations.joined(separator: "\n"))\n}\n"
    }
}

extension ParserSession {
    func fairnessProfile(
        _ property: StructModelSyntax.CheckingProperty, model: StructModelSyntax
    ) throws(SourceParseDiagnostic) -> FairnessProfileDecl? {
        let primitives = ModelPrimitiveBindings(model: model.model)
        guard let call = Self.singleExpression(in: property.body)?.as(FunctionCallExprSyntax.self),
              try primitives.fairnessOperation(in: call)?.baseName.text == "excluding" else { return nil }
        guard property.parameters.isEmpty, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
              let list = argument.expression.as(ArrayExprSyntax.self), !list.elements.isEmpty else {
            throw SourceParseDiagnostic(message: "Use a property with .excluding([.action, ...]) for a fairness profile.", source: call)
        }
        var excluded: [AlgorithmLabelModel] = []
        for element in list.elements {
            guard let member = element.expression.as(MemberAccessExprSyntax.self),
                  member.base == nil, member.declName.argumentNames == nil,
                  let action = model.actions.first(where: {
                      $0.function.name.sourceIdentifierName == member.declName.baseName.sourceIdentifierName
                  }) else {
                throw SourceParseDiagnostic(message: "Exclude whole action families declared on this model.", source: element)
            }
            excluded.append(.init(name: action.formalName))
        }
        return .init(name: property.name, excludedLabels: excluded)
    }

    func fairnessConditions(
        _ property: StructModelSyntax.CheckingProperty, model: StructModelSyntax
    ) throws(SourceParseDiagnostic) -> [FairnessCondition] {
        let primitives = ModelPrimitiveBindings(model: model.model)
        let written = Self.singleExpression(in: property.body)?.as(FunctionCallExprSyntax.self)
        var resolved: DeclReferenceExprSyntax?
        if let written { resolved = try primitives.fairnessOperation(in: written) }
        // Fairness is written on the thing that is fair. A process family's fairness is `@Fair` on its `@Process`.
        if let written, let kind = resolved?.baseName.text, ["weakForEachProcess", "strongForEachProcess"].contains(kind) {
            let mark = kind == "strongForEachProcess" ? "@Fair(.strong)" : "@Fair"
            throw SourceParseDiagnostic(message: "Write a process family's fairness as a mark on the process: "
                + "`\(mark) @Process(\"Name\")`, and mark a step that is left out with `@Unfair`.", source: written)
        }
        guard let call = written, let operation = resolved, ["weak", "strong"].contains(operation.baseName.text),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, let target = call.arguments.first else {
            throw SourceParseDiagnostic(message: "Write one .weak or .strong fairness rule.", source: property.body)
        }
        let strong = operation.baseName.text == "strong"
        if target.label?.text == "anyOf", call.arguments.count == 1 {
            return [try fairnessGroup(target.expression, strong: strong, parameter: property.parameters.first, model: model)]
        }
        guard target.label == nil, let family = target.expression.as(MemberAccessExprSyntax.self), family.base == nil,
              family.declName.argumentNames == nil else {
            throw SourceParseDiagnostic(message: "Name .next or an action family, or use anyOf: for a process group.", source: target)
        }
        let arguments = Array(call.arguments)
        let labels = arguments.dropFirst().map { $0.label?.text }
        let name = family.declName.baseName.sourceIdentifierName
        let base: FairnessCondition
        if labels == ["on", "preserving"] || labels == ["preserving"], name == "next", !strong, let last = arguments.last {
            guard let value = decodeTypedFacadeValue(last.expression, scope: sourceScope) else {
                throw SourceParseDiagnostic(message: "Name a state value to preserve.", source: last)
            }
            base = .weakFairnessNextPreserving(value)
        } else if !labels.isEmpty && labels != ["on"] {
            throw SourceParseDiagnostic(message: "Only weak fairness of .next supports preserving:.", source: call)
        } else if name == "next" {
            // Fairness of the whole model is `@Fair` on the struct. A projection or a parameter still needs this property.
            if labels.isEmpty, property.parameters.isEmpty {
                throw SourceParseDiagnostic(message: "Write fairness of the whole model as a mark on the model struct: "
                    + "`@Fair\(strong ? "(.strong)" : "") @TLAModel struct \(model.typeName)`.", source: call)
            }
            base = strong ? .strongFairnessNext : .weakFairnessNext
        } else if let action = model.actions.first(where: { $0.function.name.sourceIdentifierName == name }) {
            try rejectFairnessOfOneAction(action, strong: strong, projection: arguments.dropFirst().first?.expression,
                parameterized: !property.parameters.isEmpty, source: call)
            base = strong ? .strongFairness(action.formalName) : .weakFairness(action.formalName)
        } else {
            throw SourceParseDiagnostic(message: "Select an action declared by this model.", source: family)
        }
        if labels.first != "on" {
            guard property.parameters.isEmpty else {
                throw SourceParseDiagnostic(message: "Use the parameter in a process group or fairness projection.", source: call)
            }
            return [base]
        }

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
        var conditions: [FairnessCondition] = []
        for scope in scopes {
            guard let projection = decodeTypedFacadeValue(arguments[1].expression, scope: scope) else {
                throw SourceParseDiagnostic(message: "Write the state expression whose changes count as progress.", source: arguments[1])
            }
            conditions.append(.projected(base, projection))
        }
        return conditions
    }

    /// Fairness is written on the thing that is fair. `@Fair` on an action lowers one action's rule, and `on:` a model
    /// property, to the same condition, so a property that says only that is a second spelling. A process turn takes no
    /// `@Fair`, a parameter quantifies the rule, and `@Fair(on:)` names only a model property: those stay here.
    private func rejectFairnessOfOneAction(
        _ action: StructModelSyntax.ActionMethod, strong: Bool, projection: ExprSyntax?, parameterized: Bool,
        source: FunctionCallExprSyntax
    ) throws(SourceParseDiagnostic) {
        guard !action.isProcessTurn, !parameterized else { return }
        var options = strong ? [".strong"] : []
        if let projection {
            guard let property = projection.as(DeclReferenceExprSyntax.self), property.argumentNames == nil else { return }
            options.append("on: \\Self.\(property.baseName.text)")
        }
        let mark = "@Fair" + (options.isEmpty ? "" : "(" + options.joined(separator: ", ") + ")")
        throw SourceParseDiagnostic(message: "Write the fairness of one action as a mark on the action: "
            + "`\(mark) @Action(\(String(reflecting: action.formalName)))`.", source: source)
    }

    /// The existing process-group rule quantifies the first argument and existentially
    /// ranges over the remaining payload. Every member must use the declared population.
    private func fairnessGroup(
        _ expression: ExprSyntax, strong: Bool, parameter: StructModelSyntax.Parameter?, model: StructModelSyntax
    ) throws(SourceParseDiagnostic) -> FairnessCondition {
        guard let array = expression.as(ArrayExprSyntax.self), !array.elements.isEmpty else {
            throw SourceParseDiagnostic(message: "List at least one action in anyOf:.", source: expression)
        }
        var names: [String] = []
        for entry in array.elements {
            let invocation = entry.expression.as(FunctionCallExprSyntax.self)
            guard let member = (invocation?.calledExpression ?? entry.expression).as(MemberAccessExprSyntax.self),
                  member.base == nil, member.declName.argumentNames == nil,
                  let action = model.actions.first(where: { $0.function.name.sourceIdentifierName == member.declName.baseName.sourceIdentifierName }),
                  !names.contains(action.formalName) else {
                throw SourceParseDiagnostic(message: "List each action of this model at most once in anyOf:.", source: entry)
            }
            if let parameter {
                guard let first = action.parameters.first, let invocation, invocation.arguments.count == 1,
                      invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty,
                      let argument = invocation.arguments.first, argument.label?.text == first.label,
                      argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter.name else {
                    throw SourceParseDiagnostic(message: "Pass '\(parameter.name)' as the first argument of every grouped action.", source: entry)
                }
                let population = try parameterDomain(parameter, model: model.typeName)
                let domain = try parameterDomain(first, model: model.typeName)
                guard population.element == domain.element, population.domain == domain.domain else {
                    throw SourceParseDiagnostic(message: "The fairness parameter and each action must range over the same population.", source: entry)
                }
            } else if invocation != nil {
                throw SourceParseDiagnostic(message: "Use a fairness method to group invocations by process.", source: entry)
            }
            names.append(action.formalName)
        }
        if parameter != nil {
            return strong ? .strongFairnessEachActionGroup(names) : .weakFairnessEachActionGroup(names)
        }
        return strong ? .strongFairnessActionGroup(names) : .weakFairnessActionGroup(names)
    }
}

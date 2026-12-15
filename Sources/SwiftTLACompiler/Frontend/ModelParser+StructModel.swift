import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ModelParser {
    /// Parses a model written as one struct. The same session reads it as the authored-State form reads `#spec`:
    /// the struct's `var`s are the State fields, its unset `let`s the Configuration, its `@Action` methods the steps.
    static func parseStructModel(
        _ model: StructModelSyntax, input: ParseInput, libraries: [String: ParserSession.LinkedLibrary]
    ) throws -> ParsedSource {
        let configurationFields = try AuthoredStateField.read(members: model.configurationFields,
            ownerName: model.typeName, source: Syntax(model.model), configuration: true,
            typeParameters: input.sourceTypes.typeParameters)
        func session(_ authoredState: ParserSession.AuthoredStateBinding = .init()) -> ParserSession {
            ParserSession(sourceTypes: input.sourceTypes, importedModules: input.importedModules,
                linkedLibraries: libraries, modelTypeName: input.modelTypeName,
                configurationFields: configurationFields, authoredState: authoredState,
                invariantLocation: input.invariantLocation)
        }
        let authoredState: ParserSession.AuthoredStateBinding
        do {
            let reader = session()
            authoredState = try reader.structStateBinding(model)
            if let diagnostic = reader.linkedLibraryDiagnostic { throw diagnostic }
        }
        let parser = session(authoredState)
        let helpers = try parser.helperDefinitions(input.helperFunctions)
        var specification = parser.parseStructModel(named: input.name, model)
        if let diagnostic = parser.linkedLibraryDiagnostic ?? specification.diagnostics.first { throw diagnostic }
        try specification.addHelperDefinitions(helpers, declarations: input.helperFunctions)
        specification.moduleInstances += try parser.linkedLibraryInstances()
        return ParsedSource(specification: specification, authoredActionNames: parser.authoredActionNames,
            configurationFields: parser.configurationFields, configurationParameters: parser.configurationParameters,
            authoredStateFields: authoredState.fields, preferredStart: nil,
            branchLocations: parser.branchLocations, invariantLocations: parser.invariantLocations,
            declarationLocations: parser.declarationLocations)
    }
}

extension ParserSession {
    /// The struct's stored `var`s as State fields. Each starts at its written value, or at every member of `s` when
    /// written `oneOf(s)`.
    func structStateBinding(_ model: StructModelSyntax) throws -> AuthoredStateBinding {
        var binding = AuthoredStateBinding()
        binding.namesFieldsBare = true
        binding.typeName = StructModelSyntax.stateTypeName
        let fields = try AuthoredStateField.read(members: model.stateFields, ownerName: model.typeName,
            source: Syntax(model.model))
        binding.fields = try fields.map { field in
            let set = model.initialValues[field.name]
            if set != nil, field.initial != nil {
                throw SourceParseDiagnostic(message: "'\(field.name)' starts at its declared value; `init` does not set it again.",
                    source: field.identifier)
            }
            guard let initial = field.initial ?? set else {
                throw SourceParseDiagnostic(message: "Give the state property its initial value: `= value` or `= oneOf(values)`, "
                    + "where it is declared or in `init`.", source: field.identifier)
            }
            var input = initial
            var isDomain = false
            if let call = initial.as(FunctionCallExprSyntax.self),
               call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "oneOf",
               call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
               call.trailingClosure == nil {
                (input, isDomain) = (argument.expression, true)
                if let variant = variantOfAllValues(input) {
                    throw SourceParseDiagnostic(message: Self.variantDomainRule(variant), source: input)
                }
            }
            return AuthoredStateBinding.Field(field: field, type: try field.resolvedType(using: sourceTypeResolver),
                authored: try field.authoredSwiftType(using: sourceTypeResolver), input: input, isDomain: isDomain)
        }
        return binding
    }

    func parseStructModel(named name: String, _ model: StructModelSyntax) -> TLASpec {
        var components = TLASpec(name: name, variables: [], actions: [], invariants: [])
        declarationLocations.state = [:]
        declarationLocations.actions = [:]
        authoredActionNames = [:]
        declarationLocations.properties = [:]
        declarationLocations.symmetries = []
        specBindings = .init()
        sourceScope = .empty
        registerConfigurationParameters(into: &components)
        for constant in model.constants {
            parseLocalDeclaration(constant, into: &components)
        }
        registerAuthoredFields(into: &components)
        for (name, body) in model.derived {
            guard body.count == 1, let item = body.first?.item,
                  let expression = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression,
                  let value = decodeTypedFacadeValue(expression, scope: sourceScope) else {
                components.diagnostics.append(.init(
                    message: "A derived property is one expression over the model's properties.", source: body))
                continue
            }
            sourceScope = sourceScope.extending(binding: name.sourceIdentifierName, to: value,
                shape: typedFacadeValueType(expression, scope: sourceScope))
        }
        for action in model.actions {
            guard let step = parseActionMethod(action, model: model.typeName, into: &components) else { continue }
            components.sourceAtomicSteps.append(step)
            let name = step.model.label.name
            let condition: FairnessCondition? = switch action.fairness {
            case "weak"?: .weakFairness(name)
            case "strong"?: .strongFairness(name)
            case "weakForEach"?: .weakFairnessEachAction(name)
            case "strongForEach"?: .strongFairnessEachAction(name)
            default: nil
            }
            guard var condition else { continue }
            if let written = action.fairnessProjection {
                guard let property = Self.modelPropertyName(in: written, model: model.typeName),
                      let value = decodeTypedFacadeValue(ExprSyntax(DeclReferenceExprSyntax(baseName: property)),
                          scope: sourceScope) else {
                    components.diagnostics.append(.init(message: "Name the value fairness looks at with a key path to a "
                        + "model property, as in `on: \\Self.op`.", source: written))
                    continue
                }
                condition = .projected(condition, value)
            }
            components.fairness.append(condition)
        }
        let actionNames = Set(model.actions.map(\.formalName))
        for fairness in model.fairness {
            if let unknown = fairness.actions.first(where: { !actionNames.contains($0) }) {
                components.diagnostics.append(.init(message: "'\(unknown)' is not an @Action of this model.",
                    source: fairness.attribute))
                continue
            }
            switch (fairness.kind, fairness.actions.count == 0) {
            case ("weak", true): components.fairness.append(.weakFairnessNext)
            case ("strong", true): components.fairness.append(.strongFairnessNext)
            case ("weak", false): components.fairness.append(.weakFairnessActionGroup(fairness.actions))
            case ("strong", false): components.fairness.append(.strongFairnessActionGroup(fairness.actions))
            case ("weakForEach", _): components.fairness.append(.weakFairnessEachActionGroup(fairness.actions))
            default: components.fairness.append(.strongFairnessEachActionGroup(fairness.actions))
            }
        }
        for temporal in model.temporals {
            guard let expression = Self.singleExpression(in: temporal.body),
                  let condition = decodeTemporalCondition(expression, scope: sourceScope) else {
                components.diagnostics.append(.init(message: algorithmParseFailure ?? "A @Temporal property is one temporal "
                    + "formula over the model's properties, such as `.leadsTo(a, b)` or `.alwaysStep(on: v) { old, new in ... }`.",
                    source: temporal.body))
                continue
            }
            components.temporalProperties.append(.init(name: temporal.name, expr: condition))
        }
        for invariant in model.invariants {
            do {
                let body = try parseInvariantBody(invariant.body, named: invariant.name, source: Syntax(invariant.declaration))
                components.invariants.append(.init(name: invariant.name, body: body,
                    reference: PropertyReference(name: invariant.name)))
                declarationLocations.properties["invariants.\(invariant.name)", default: []].append(
                    invariant.declaration.positionAfterSkippingLeadingTrivia.utf8Offset)
            } catch {
                components.diagnostics.append(error)
            }
        }
        components.extendsModules = canonicalStandardModules(components.extendsModules)
        components.algorithmPhase = components.sourceAlgorithms.isEmpty ? .lowered : .source
        return components
    }

    /// One `@Action` method as one atomic step: a parameter ranges over the domain written on it as `@In(values)`;
    /// without one, a Bool over both values and a finite enum over its cases. An Int or String needs one.
    private func parseActionMethod(_ action: StructModelSyntax.ActionMethod, model: String, into components: inout TLASpec) -> AtomicStep? {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        var bindings: [ActionBinding] = []
        var bodyScope = sourceScope
        for parameter in action.parameters {
            let domain: StateExpr?
            let element: CompiledValueType?
            let type = try? sourceTypeResolver.resolve(parameter.type)
            if let written = parameter.domain {
                // `\Self.ballots`: the model property of that name.
                let syntax = Self.modelPropertyName(in: written, model: model).map {
                    ExprSyntax(DeclReferenceExprSyntax(baseName: $0))
                } ?? written
                let choice = choiceDomain(syntax, scope: sourceScope)
                (domain, element) = (choice?.domain, choice?.element)
                guard domain != nil, element == type else {
                    components.diagnostics.append(.init(
                        message: "The domain of '\(parameter.name)' is a finite collection of the parameter's type.", source: written))
                    return nil
                }
            } else if type == .bool {
                (element, domain) = (.bool, Bool.all.stateExpr)
            } else if let type, case .named(let name) = type,
               let definition = enumDefinition(named: name), definition.isFiniteDomain {
                element = type
                domain = .value(.set(Set(definition.finiteValues)))
            } else {
                components.diagnostics.append(.init(message: "'\(parameter.name)' has infinitely many values: write the ones the "
                    + "action ranges over on the parameter, as in `@In(0...2) \(parameter.name): Int`.", source: parameter.syntax))
                return nil
            }
            guard let domain, let element else { return nil }
            bindings.append(.init(name: parameter.name, domain: domain, generatedSwiftType: element.swiftType))
            bodyScope = bodyScope.extending(binding: parameter.name, to: .variable(parameter.name), shape: element)
        }
        guard let statements = parseAlgorithmStatements(action.body, macros: specBindings.statementMacros, scope: bodyScope) else {
            components.diagnostics.append(algorithmSourceDiagnostic ?? .init(
                message: algorithmParseFailure ?? "The action's body is not a supported atomic step.", source: action.function))
            return nil
        }
        let step = AtomicStep(model: .init(label: .init(name: action.formalName), statements: statements), bindings: bindings)
        do {
            try step.requireIndependentStep()
        } catch {
            components.diagnostics.append(.init(message: String(describing: error), source: action.function))
            return nil
        }
        authoredActionNames[action.formalName] = action.swiftName
        declarationLocations.actions[action.formalName, default: []].append(
            action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
        return step
    }

    /// The property a key path `\Self.name` or `\Model.name` names.
    static func modelPropertyName(in expression: ExprSyntax, model: String) -> TokenSyntax? {
        guard let path = expression.as(KeyPathExprSyntax.self), path.components.count == 1,
              let root = path.root?.as(IdentifierTypeSyntax.self), ["Self", model].contains(root.name.text),
              let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self) else { return nil }
        return property.declName.baseName.trimmed
    }
}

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
            guard let initial = field.initial else {
                throw SourceParseDiagnostic(message: "Give the state property its initial value: `= value` or `= oneOf(values)`.",
                    source: field.identifier)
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
        for action in model.actions {
            if let step = parseActionMethod(action, into: &components) {
                components.sourceAtomicSteps.append(step)
            }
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

    /// One `@Action` method as one atomic step: a parameter of a finite enum ranges over its cases, any other over
    /// the domain written on the attribute.
    private func parseActionMethod(_ action: StructModelSyntax.ActionMethod, into components: inout TLASpec) -> AtomicStep? {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        var bindings: [ActionBinding] = []
        var bodyScope = sourceScope
        var written = action.domains[...]
        for parameter in action.parameters {
            let domain: StateExpr?
            let element: CompiledValueType?
            if let type = try? sourceTypeResolver.resolve(parameter.type), case .named(let name) = type,
               let definition = enumDefinition(named: name), definition.isFiniteDomain {
                element = type
                domain = .value(.set(Set(definition.finiteValues)))
            } else if let syntax = written.popFirst() {
                let choice = choiceDomain(syntax, scope: sourceScope)
                (domain, element) = (choice?.domain, choice?.element)
                guard domain != nil else {
                    components.diagnostics.append(.init(
                        message: "The domain of '\(parameter.name)' is a finite set of the parameter's type.", source: syntax))
                    return nil
                }
            } else {
                components.diagnostics.append(.init(message: "Give '\(parameter.name)' a domain after the action's name, as in "
                    + "@Action(\"\(action.formalName)\", 0...2), or make its type a finite enum.", source: parameter.syntax))
                return nil
            }
            guard let domain, let element else { return nil }
            bindings.append(.init(name: parameter.name, domain: domain, generatedSwiftType: element.swiftType))
            bodyScope = bodyScope.extending(binding: parameter.name, to: .variable(parameter.name), shape: element)
        }
        if let extra = written.first {
            components.diagnostics.append(.init(message: "This domain has no parameter left to range over.", source: extra))
            return nil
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
}

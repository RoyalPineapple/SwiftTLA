import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ModelParser {
    /// Reads state and configuration from the authored struct. Its `@Action` methods declare independent steps and
    /// its `@Process` method supplies ordered turns.
    static func parseStructModel(
        _ model: StructModelSyntax, input: ParseInput, libraries: [String: ParserSession.LinkedLibrary]
    ) throws -> ParsedSource {
        let configurationFields = try AuthoredStateField.read(members: model.configurationFields,
            ownerName: model.typeName, source: Syntax(model.model), configuration: true)
        func session(_ authoredState: ParserSession.AuthoredStateBinding = .init()) -> ParserSession {
            ParserSession(sourceTypes: input.sourceTypes, importedModules: input.importedModules,
                linkedLibraries: libraries, modelTypeName: model.typeName, effectBinding: input.effectBinding,
                configurationFields: configurationFields, authoredState: authoredState, structActions: model.actions,
                modelDeclaration: model.model,
                armLocation: input.armLocation, invariantLocation: input.invariantLocation)
        }
        let authoredState: ParserSession.AuthoredStateBinding
        do {
            let reader = session()
            authoredState = try reader.structStateBinding(model)
            if let diagnostic = reader.linkedLibraryDiagnostic { throw diagnostic }
        }
        let parser = session(authoredState)
        let helpers = try model.namedHelpers()
        try parser.registerHelperSignatures(helpers, forStructModel: true)
        var specification = parser.parseStructModel(named: input.name, model, namedHelpers: helpers)
        specification.preferredStart = authoredState.preferredStart
        specification.outputCases = input.effectBinding == nil ? nil : parser.outputCases
        if let diagnostic = parser.unorderedFirstDiagnostic ?? parser.extremumDiagnostic ?? parser.enablednessDiagnostic
            ?? parser.linkedLibraryDiagnostic
            ?? specification.diagnostics.first { throw diagnostic }
        specification.moduleInstances += try parser.linkedLibraryInstances()
        return ParsedSource(specification: specification, authoredActionNames: parser.authoredActionNames,
            configurationFields: parser.configurationFields, configurationParameters: parser.configurationParameters,
            authoredStateFields: authoredState.fields,
            branchLocations: parser.branchLocations, invariantLocations: parser.invariantLocations,
            declarationLocations: parser.declarationLocations, processHandedValues: parser.processHandedValues,
            processProcedureCalls: parser.processProcedureCalls, processDestinations: parser.processDestinations)
    }
}

extension ParserSession {
    func preferredStart(_ fields: [AuthoredStateField]) throws -> [(field: String, value: StateExpr)] {
        try fields.map { field in
            guard let syntax = field.preferredInitial,
                  let expression = decodeTypedFacadeValue(syntax, scope: .empty, expectedEnumType: field.type) else {
                throw SourceParseDiagnostic(message: "The default start must supply a closed value for each field.", source: field.identifier)
            }
            return (field.name, expression)
        }
    }

    /// The struct's stored `var`s as State fields. Each starts at its written value, or at every member of `s` when
    /// written `#anyOf(s)`.
    func structStateBinding(_ model: StructModelSyntax) throws -> AuthoredStateBinding {
        var binding = AuthoredStateBinding()
        binding.namesFieldsBare = true
        binding.typeName = StructModelSyntax.stateTypeName
        // `filter` on a syntax collection rebuilds the tree without the other members, which moves every offset, so
        // the members are filtered as an array and keep their authored positions.
        let preference = Array(model.model.memberBlock.members).filter { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.modifiers.contains(where: { $0.name.text == "static" }),
                  let binding = variable.bindings.first else { return false }
            return binding.pattern.trimmedDescription == "initial" && binding.typeAnnotation?.type.trimmedDescription == "State"
        }
        let fields = try AuthoredStateField.read(members: model.stateFields + preference, ownerName: model.typeName,
            source: Syntax(model.model), initialType: StructModelSyntax.stateTypeName)
        if !preference.isEmpty {
            binding.preferredStart = try preferredStart(fields)
        }
        binding.fields = try fields.map { field in
            let set = model.initialValues[field.name]
            if set != nil, field.initial != nil {
                throw SourceParseDiagnostic(message: "'\(field.name)' starts at its declared value; `init` does not set it again.",
                    source: field.identifier)
            }
            guard let initial = field.initial ?? set else {
                throw SourceParseDiagnostic(message: "Give the state property its initial value: `= value` or `= #anyOf(values)`, "
                    + "where it is declared or in `init`.", source: field.identifier)
            }
            let domain = model.initialDomains[field.name]
            if let domain, let variant = variantOfAllValues(domain) {
                throw SourceParseDiagnostic(message: Self.variantDomainRule(variant), source: domain)
            }
            return AuthoredStateBinding.Field(field: field, type: try field.resolvedType(using: sourceTypeResolver),
                authored: try field.authoredSwiftType(using: sourceTypeResolver), input: domain ?? initial, isDomain: domain != nil)
        }
        return binding
    }

    func parseStructModel(named name: String, _ model: StructModelSyntax, namedHelpers: ModelHelperFunctions) -> TLASpec {
        var components = TLASpec(name: name, variables: [], actions: [], invariants: [])
        declarationLocations.state = [:]
        declarationLocations.actions = [:]
        authoredActionNames = [:]
        declarationLocations.properties = [:]
        declarationLocations.symmetries = []
        sourceScope = .empty
        registerConfigurationParameters(into: &components)
        for constant in model.constants {
            parseLocalDeclaration(constant, into: &components)
        }
        registerAuthoredFields(into: &components)
        // The family validator reports an invalid parameter type at its declaration.
        if let parameter = model.process?.parameter, let element = try? sourceTypeResolver.resolve(parameter.type) {
            sourceScope = sourceScope.extending(binding: "positionDomain", to: .domain(.programCounter), shape: .set(element))
        }
        for (name, body) in model.derived {
            guard let expression = Self.singleExpression(in: body),
                  let value = decodeTypedFacadeValue(expression, scope: sourceScope) else {
                components.diagnostics.append(.init(
                    message: "A derived property is one expression over the model's properties.", source: body))
                continue
            }
            sourceScope = sourceScope.extending(binding: name.sourceIdentifierName, to: value,
                shape: typedFacadeValueType(expression, scope: sourceScope))
        }
        let procedureTurnNames = Set(model.procedures.flatMap { $0.turns.map(\.swiftName) })
        let methods = Dictionary(grouping: model.model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }) {
            $0.name.sourceIdentifierName
        }.filter { _, overloads in
            overloads.contains { method in
                method.modifiers.contains { $0.name.text == "mutating" }
                    && StructModelSyntax.attribute(named: "Action", in: method.attributes) == nil
                    && StructModelSyntax.attribute(named: "Process", in: method.attributes) == nil
                    && !StructModelSyntax.isProcedure(method)
                    && model.process?.names.contains(method.name.sourceIdentifierName) != true
                    && !procedureTurnNames.contains(method.name.sourceIdentifierName)
            }
        }
        let helpers = StructActionHelpers(scope: sourceScope, methods: methods, primitives: .init(model: model.model))
        let captures: StructHelperCaptures
        do {
            let definitions = try helperDefinitions(namedHelpers, modelScope: sourceScope)
            try components.addHelperDefinitions(definitions, declarations: namedHelpers)
            captures = StructHelperCaptures(definitions, stateRoots: Set(components.variables.map(\.name)))
        } catch {
            components.diagnostics.append(error)
            return components
        }
        if let process = model.process {
            do {
                try registerProcess(process, model: model, helpers: helpers, captures: captures, into: &components)
            } catch let error as SourceParseDiagnostic {
                components.diagnostics.append(error)
            } catch {
                components.diagnostics.append(.init(message: String(describing: error), source: process.function))
            }
        }
        for action in model.actions where !action.isProcessTurn {
            guard let step = parseActionMethod(action, model: model.typeName, helpers: helpers, into: &components) else { continue }
            if let field = conflictingProcessResult(in: step.model.statements) {
                components.diagnostics.append(.init(message: "This action can change the saved process result in '\(field)' "
                    + "before the next step reads it. Return a field that the action leaves unchanged.", source: action.function))
                continue
            }
            if let conflict = captures.reorderedRead(in: step.model.statements) {
                components.diagnostics.append(.init(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after "
                    + "this action may have written it. Pass the current field as a helper argument.", source: action.function))
                continue
            }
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
        // `@Fair` on the struct comes after the actions' marks, where the `@Fairness` property it replaces stood when it was
        // the model's first one, so the TLA+ text keeps its order.
        if let next = model.nextFairness { components.fairness.append(next) }
        // A model with state and no steps is checked on its starting states. It has no next step to wait for, so a
        // start is not a deadlock.
        if model.actions.isEmpty { components.checkDeadlock = false }
        for property in model.properties {
            do {
                try registerCheckingProperty(property, model: model, into: &components)
            } catch {
                components.diagnostics.append(error)
            }
        }
        parseStructRefinements(model, into: &components)
        registerBoundedZSequences(into: &components)
        if requiresFunctionsModule { components.imports.append(FunctionsModule.module) }
        components.extendsModules = canonicalStandardModules(components.extendsModules)
        components.algorithmPhase = components.sourceAlgorithms.isEmpty ? .lowered : .source
        return components
    }

    private func registerCheckingProperty(
        _ property: StructModelSyntax.CheckingProperty, model: StructModelSyntax, into components: inout TLASpec
    ) throws(SourceParseDiagnostic) {
        let offset = property.declaration.positionAfterSkippingLeadingTrivia.utf8Offset
        let name = property.name
        switch property.role {
        case .stateView:
            guard let type = try? sourceTypeResolver.resolve(property.resultType),
                  let value = Self.singleExpression(in: property.body),
                  let expression = decodeTypedFacadeValue(value, scope: sourceScope, expectedEnumType: type.enumerationType,
                      expectedType: type) else {
                throw SourceParseDiagnostic(message: "@StateView requires one typed state expression.", source: property.declaration)
            }
            components.stateViews.append(.init(name: name, expression: expression))
        case .symmetry:
            func setParameter(_ value: ExprSyntax) -> ParameterReference? {
                guard let field = value.as(DeclReferenceExprSyntax.self),
                      let input = configurationParameters[field.baseName.sourceIdentifierName],
                      case .set = input.type else { return nil }
                return input.reference
            }
            let expression = Self.singleExpression(in: property.body)
            let domain: SymmetryDomain
            if let expression, let input = setParameter(expression) {
                domain = .parameter(input)
            } else if let pair = expression?.as(TupleExprSyntax.self)?.elements, pair.count == 2,
                      let first = pair.first.flatMap({ setParameter($0.expression) }),
                      let second = pair.last.flatMap({ setParameter($0.expression) }) {
                domain = .independentParameters(first, second)
            } else if let expression, let values = parseSymmetryValues(expression) {
                domain = .finite(Set(values))
            } else {
                throw SourceParseDiagnostic(
                    message: "Return one or two configuration sets, or Set(Member.allCases) for symmetry.",
                    source: property.body)
            }
            components.symmetrySets.append(SymmetrySetDecl(name, domain: domain).resolved())
            declarationLocations.symmetries.append(offset)
        case .fairness:
            if let profile = try fairnessProfile(property, model: model) {
                components.fairnessProfiles.append(profile)
                declarationLocations.properties["fairnessProfiles.\(name)", default: []].append(offset)
            } else {
                components.fairness += try fairnessConditions(property, model: model)
            }
        case .temporal:
            var scope = sourceScope
            var bindings: [ActionBinding] = []
            for parameter in property.parameters {
                let (domain, element) = try parameterDomain(parameter, model: model.typeName)
                let binder = structuralBinderName(.statement, of: parameter.syntax)
                scope = scope.extending(binding: parameter.name, to: .variable(binder), shape: element)
                bindings.append(.init(name: binder, domain: domain, generatedSwiftType: element.swiftType))
            }
            // A temporal claim is checked on whole behaviors: there is no one step into the state.
            if let word = property.body.tokens(viewMode: .sourceAccurate).first(where: { $0.text == "wasOnlyRequest" }) {
                throw SourceParseDiagnostic(message: "A @Temporal property is checked on whole behaviors, so it cannot read "
                    + "`wasOnlyRequest`: read it in an @Invariant instead.", source: word)
            }
            // The checker calls the property in every state it asks about and reads only the truth values of the leaves,
            // so the temporal words and their nesting are the same in every state.
            guard let expression = Self.singleExpression(in: property.body),
                  let condition = decodeTemporalCondition(expression, scope: scope) else {
                throw SourceParseDiagnostic(message: algorithmParseFailure ?? "Write one temporal formula such as "
                    + "`.leadsTo(a, b)` or `.alwaysStep(on: v) { old, new in ... }`. Its temporal words cannot depend on "
                    + "the state: choose between two formulas with `.conditional(test, then: ..., else: ...)`, not `if`.",
                    source: property.body)
            }
            let reference = property.displayLabel.map { PropertyReference(name: name, displayLabel: $0) }
            components.temporalProperties.append(.init(name: name, expr: condition, bindings: bindings, reference: reference))
            declarationLocations.properties["temporalProperties.\(name)", default: []].append(offset)
        case .actionConstraint:
            // `self.x` and `x` read the state before the step, `next.x` the state after it: `x` and `x'` in TLA+.
            // Each `next.x` reads through a local bound to `x'`, so every place that reads a local reads it.
            var scope = sourceScope
            for field in authoredStateFields {
                let reference = DeclReferenceExprSyntax(baseName: .identifier(field.field.name))
                guard let value = sourceScope.value(for: reference) else { continue }
                scope = scope.extending(binding: NextStateReads.boundName(field.field.name), to: .nextState(value), shape: field.type)
            }
            let reads = NextStateReads(fields: Set(authoredStateFields.map(\.field.name)))
            let body = reads.rewrite(property.body).cast(CodeBlockItemListSyntax.self)
            if let leftover = NextStateReads.otherUse(in: body) {
                throw SourceParseDiagnostic(message: "In an @ActionConstraint, read the state after the step only through "
                    + "its stored properties, as `next.name`.", source: leftover)
            }
            let predicate = try parsePredicateBody(body, named: name, kind: property.role.rawValue,
                source: Syntax(property.declaration), scope: scope)
            components.actionConstraints.append(.init(predicate, sourceOffset: offset))
        case .invariant, .reachable, .assumption, .constraint:
            recordsEvaluations = property.role == .assumption && !model.hasMachine
            defer { recordsEvaluations = false }
            let body = try parsePredicateBody(property.body, named: name, kind: property.role.rawValue,
                source: Syntax(property.declaration))
            if property.role == .assumption {
                components.assumptions.append(.init(body, sourceOffset: offset))
            } else if property.role == .constraint {
                components.constraints.append(.init(body, sourceOffset: offset))
            } else if property.role == .reachable {
                let reference = PropertyReference(name: name, displayLabel: property.displayLabel)
                components.reachabilityProperties.append(.init(name: name, body: body, reference: reference))
                declarationLocations.properties["reachabilityProperties.\(name)", default: []].append(offset)
            } else {
                let reference = PropertyReference(name: name, displayLabel: property.displayLabel)
                components.invariants.append(.init(name: name, body: body, reference: reference))
                invariantLocations[name] = invariantLocation?(Syntax(property.declaration))
                declarationLocations.properties["invariants.\(name)", default: []].append(offset)
            }
        }
    }

    /// Action, fairness and temporal method parameters all use the same domain rules.
    func parameterDomain(_ parameter: StructModelSyntax.Parameter, model: String)
        throws(SourceParseDiagnostic) -> (domain: StateExpr, element: CompiledValueType) {
        let type = try? sourceTypeResolver.resolve(parameter.type)
        if let written = parameter.domain {
            let syntax = Self.modelPropertyName(in: written, model: model).map {
                ExprSyntax(DeclReferenceExprSyntax(baseName: $0))
            } ?? written
            guard let choice = choiceDomain(syntax, scope: sourceScope), choice.element == type else {
                throw SourceParseDiagnostic(
                    message: "The domain of '\(parameter.name)' is a finite collection of the parameter's type.", source: written)
            }
            return choice
        }
        if type == .bool { return (Bool.all.stateExpr, .bool) }
        // A `MemberID` ranges over the ids the check's bound allows: TLA+'s `CONSTANT` set of them.
        if parameter.isMemberID, let type, case .parameter(let name) = type { return (.typeParameterValues(name), type) }
        if let type, case .named(let name) = type, let definition = enumDefinition(named: name), definition.isFiniteDomain {
            return (.value(.set(Set(definition.finiteValues))), type)
        }
        throw SourceParseDiagnostic(message: "'\(parameter.name)' has infinitely many values: write its domain "
            + "on the parameter, as in `@In(0...2) \(parameter.name): Int`.", source: parameter.syntax)
    }

    /// One `@Action` method as one atomic step: a parameter ranges over the domain written on it as `@In(values)`;
    /// without one, a Bool over both values and a finite enum over its cases. An Int or String needs one.
    private func parseActionMethod(_ action: StructModelSyntax.ActionMethod, model: String, helpers: StructActionHelpers,
                                   into components: inout TLASpec) -> AtomicStep? {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        var bindings: [ActionBinding] = []
        var bodyScope = sourceScope
        for parameter in action.parameters {
            let domain: StateExpr
            let element: CompiledValueType
            do {
                (domain, element) = try parameterDomain(parameter, model: model)
            } catch {
                components.diagnostics.append(error)
                return nil
            }
            // Keep the authored argument label, but resolve a shadowed state field and its parameter separately.
            let binder = components.variables.contains { $0.name == parameter.name }
                ? structuralBinderName(.statement, of: parameter.syntax) : parameter.name
            bindings.append(.init(name: binder, domain: domain, generatedSwiftType: element.swiftType))
            bodyScope = bodyScope.extending(binding: parameter.name, to: .variable(binder), shape: element)
        }
        guard let statements = parseAlgorithmStatements(action.body, scope: bodyScope,
            helpers: helpers) else {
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

/// Rewrites each `next.x` of an `@ActionConstraint` body, where `x` is a stored state property, into one reference to a
/// local the reader binds to `x'`. The local's name is no Swift identifier, so it never meets a name the author wrote.
/// The rewritten text has the same length as the written one, so every node keeps its source position.
private final class NextStateReads: SyntaxRewriter {
    let fields: Set<String>

    init(fields: Set<String>) {
        self.fields = fields
        super.init(viewMode: .sourceAccurate)
    }

    static func boundName(_ field: String) -> String { "next." + field }

    override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
        guard let base = node.base?.as(DeclReferenceExprSyntax.self), base.baseName.text == "next",
              node.declName.argumentNames == nil, fields.contains(node.declName.baseName.sourceIdentifierName) else {
            return super.visit(node)
        }
        let token = TokenSyntax.identifier(Self.boundName(node.declName.baseName.sourceIdentifierName),
            leadingTrivia: node.leadingTrivia, trailingTrivia: node.trailingTrivia)
        return ExprSyntax(DeclReferenceExprSyntax(baseName: token))
    }

    /// A `next` left after the rewrite: the state after the step used whole, or a property that is not stored state.
    static func otherUse(in body: CodeBlockItemListSyntax) -> DeclReferenceExprSyntax? {
        final class Finder: SyntaxVisitor {
            var found: DeclReferenceExprSyntax?
            override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
                if found == nil, node.baseName.text == "next",
                   node.parent?.as(MemberAccessExprSyntax.self)?.declName.id != node.id {
                    found = node
                }
                return .skipChildren
            }
        }
        let finder = Finder(viewMode: .sourceAccurate)
        finder.walk(body)
        return finder.found
    }
}

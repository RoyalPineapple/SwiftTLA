import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension ModelParser {
    /// Reads state and configuration from the authored struct. Its `@Action` methods declare independent steps and
    /// its `@Process` method supplies ordered turns.
    static func parseStructModel(
        _ model: StructModelSyntax, input: ParseInput, libraries: [String: ParserSession.LinkedLibrary]
    ) throws -> ParsedSource {
        let configurationFields = input.configurationFields
        func session(_ authoredState: ParserSession.AuthoredStateBinding = .init()) -> ParserSession {
            ParserSession(sourceTypes: input.sourceTypes, linked: input.linked,
                linkedLibraries: libraries, modelTypeName: model.typeName, effectBinding: input.effectBinding,
                configurationFields: configurationFields, authoredState: authoredState,
                structModel: model,
                armLocation: input.armLocation, invariantLocation: input.invariantLocation)
        }
        let authoredState: ParserSession.AuthoredStateBinding
        do {
            let reader = session()
            authoredState = try reader.structStateBinding(model, fields: input.stateFields)
            if let diagnostic = reader.linkedLibraryDiagnostic { throw diagnostic }
        }
        let parser = session(authoredState)
        let helpers = try model.namedHelpers()
        try parser.registerHelperSignatures(helpers, in: model)
        var specification = parser.parseStructModel(named: input.name, model, namedHelpers: helpers)
        specification.outputCases = input.effectBinding == nil ? nil : parser.outputCases
        if let diagnostic = parser.unorderedFirstDiagnostic ?? parser.extremumDiagnostic ?? parser.enablednessDiagnostic
            ?? parser.linkedLibraryDiagnostic
            ?? specification.diagnostics.first { throw diagnostic }
        specification.moduleInstances += try parser.linkedLibraryInstances()
        return ParsedSource(specification: specification,
            configurationFields: parser.configurationFields, configurationParameters: parser.configurationParameters,
            authoredStateFields: authoredState.fields,
            branchLocations: parser.branchLocations, invariantLocations: parser.invariantLocations,
            declarationLocations: parser.declarationLocations,
            reachedLibrarySources: reachedLibrarySources(of: specification, from: input.linked.librarySources, checked: model.libraryBodies))
    }

    /// Swift getters and process turns call the checked methods directly. Other calls can also
    /// introduce implicit formal instances; both contribute to the generated implementation.
    private static func reachedLibrarySources(of specification: TLASpec, from sources: [String: LinkedDeclarations.LibrarySource],
                                              checked: [String: String])
        -> [String: String]? {
        let builtInImports: Set<String> = [FunctionsModule.module.name, ZSequences.module.name]
        var reached = checked
        var pending = [specification]
        while let module = pending.popLast() {
            guard module.imports.allSatisfy({ builtInImports.contains($0.name) }) else { return nil }
            for instance in module.moduleInstances {
                guard instance.name == instance.module.name, instance.arguments.isEmpty,
                      case .declaration(let source, formalModule: nil) = sources[instance.name] else { return nil }
                reached[instance.name] = source
                pending.append(instance.module)
            }
        }
        return reached
    }
}

private extension SwiftTLACheckedModel.Model {
    /// Register the owner's checked inputs and process turns by their original
    /// action IDs. Member turns have their own selector on the complete holder.
    func nativeActionInputs(of declaration: StructModelSyntax) -> [String: Set<String>] {
        var names: [Int: String] = [:]
        for (index, method) in declaration.actions.compactMap(\.input).enumerated() {
            names[index] = method.name.tla ?? method.name.unescapedSwift
        }
        for process in declaration.processes {
            for (turn, index) in zip(process.plan.turns, process.checked.steps) {
                names[index] = turn.action
            }
        }
        let dependencies = Self.actionQueries(actions, queries: Self.helperQueries(helpers))
        var result: [String: Set<String>] = [:]
        for (index, name) in names {
            result[name] = Set(dependencies[index].compactMap { names[$0] })
        }
        return result
    }
}

extension ParserSession {

    /// The struct's stored `var`s as State fields. Each starts at its written value, or at every member of `s` when
    /// written `#anyOf(s)`.
    func structStateBinding(_ model: StructModelSyntax, fields: [AuthoredStateField]) throws -> AuthoredStateBinding {
        var binding = AuthoredStateBinding()
        binding.namesFieldsBare = true
        binding.typeName = StructModelSyntax.stateTypeName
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
        declarationLocations.properties = [:]
        declarationLocations.symmetries = []
        sourceScope = .empty
        registerConfigurationParameters(into: &components)
        for constant in model.constants {
            parseLocalDeclaration(constant, into: &components)
        }
        // Every action's and step's formal name, @TLAName or not, wins over a field's implicit name, as the
        // exporter decides it (`Names`): `@TLAName("number") @Step func numberNode()` beside `var number`, or
        // `@Action func number(_:)` beside it, leaves the field `number2` in both.
        registerAuthoredFields(into: &components, reserving: Set(model.actions.map(\.formalName)))
        // The family validator reports an invalid parameter type at its declaration.
        if let parameter = model.soleProcess?.parameter, let element = try? sourceTypeResolver.resolve(parameter.type) {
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
        let methods = Dictionary(grouping: model.layoutMembers.compactMap { $0.decl.as(FunctionDeclSyntax.self) }) {
            $0.name.sourceIdentifierName
        }.filter { _, overloads in
            overloads.contains { method in
                StructModelSyntax.runsAsStatement(method)
                    && StructModelSyntax.attribute(named: "Action", in: method.attributes) == nil
                    && StructModelSyntax.attribute(named: "Process", in: method.attributes) == nil
                    && method.signature.effectSpecifiers?.asyncSpecifier == nil
                    && !model.processes.contains { $0.turnsByName[method.name.text] != nil }
            }
        }
        let helpers = StructActionHelpers(scope: sourceScope, methods: methods, primitives: .init(model: model.model))
        if let checked = model.actionOwner {
            components.checkedActionInputs = checked.nativeActionInputs(of: model)
        }
        let captures: StructHelperCaptures?
        do {
            let definitions = try helperDefinitions(namedHelpers, modelScope: sourceScope)
            try components.addHelperDefinitions(definitions, declarations: namedHelpers)
            let needsAssertions = model.checkedModel?.actions.contains { action in
                action.body.contains { !$0.assertionSites.isEmpty }
            } ?? true
            captures = !model.holdsMembers && needsAssertions
                ? StructHelperCaptures(definitions, stateRoots: Set(components.variables.map(\.name))) : nil
        } catch {
            components.diagnostics.append(error)
            return components
        }
        for process in model.processes {
            do {
                try registerProcess(process, model: model, into: &components)
            } catch let error as SourceParseDiagnostic {
                components.diagnostics.append(error)
            } catch {
                components.diagnostics.append(.init(message: String(describing: error), source: process.function))
            }
        }
        for action in model.actions where !action.isProcessTurn {
            guard registerAction(action, model: model, helpers: helpers, captures: captures, into: &components),
                  let input = action.input else { continue }
            let name = action.formalName
            let condition: FairnessCondition? = switch input.fairness {
            case .none: nil
            case .weak: .weakFairness(name)
            case .strong: .strongFairness(name)
            case .weakEach: .weakFairnessEachAction(name)
            case .strongEach: .strongFairnessEachAction(name)
            }
            guard var condition else { continue }
            if let projection = input.projection {
                guard let value = decodeTypedFacadeValue(ExprSyntax(DeclReferenceExprSyntax(baseName: projection.property)),
                    scope: sourceScope) else {
                    components.diagnostics.append(.init(message: "Name the value fairness looks at with a key path to a "
                        + "model property, as in `on: \\Self.op`.", source: projection.path))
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
        registerTurnAssertions(model, into: &components)
        for binding in model.refinements {
            do {
                let refinement = try refinementMapping(binding)
                components.generatedRefinements.append(refinement.mapping)
                for (path, offset) in refinement.locations {
                    declarationLocations.properties[path, default: []].append(offset)
                }
            } catch {
                components.diagnostics.append(error)
            }
        }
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
        func predicateBody() throws(SourceParseDiagnostic) -> PredicateBody<StateExpr> {
            if property.claimIndex != nil, model.checkedModel != nil {
                let swift = property.check.name.unescapedSwift
                let identity = GeneratedSwiftDigest.hash(type: swift, declaration: property.body, members: [],
                    dependencies: model.libraryBodies)
                return .getter(swift: swift, formal: name, identity: identity)
            }
            // The declaration may still need a sibling. Its expression then gives only the claim's dependencies, and an
            // unresolved stateless assumption may still print through `TLCComparison`.
            recordsEvaluations = property.role == .assumption && !model.hasMachine
            defer { recordsEvaluations = false }
            guard property.role == .actionConstraint else {
                return .expression(try parsePredicateBody(property.body, named: name, kind: property.role.rawValue,
                    source: Syntax(property.declaration)))
            }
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
            return .expression(try parsePredicateBody(body, named: name, kind: property.role.rawValue,
                source: Syntax(property.declaration), scope: scope))
        }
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
            switch try readFairness(property, model: model) {
            case .profile(let profile):
                components.fairnessProfiles.append(profile)
                declarationLocations.properties["fairnessProfiles.\(name)", default: []].append(offset)
            case .conditions(let conditions):
                components.fairness.append(contentsOf: conditions)
            }
        case .eventually, .alwaysEventually, .eventuallyAlways, .leadsTo:
            // A temporal mark on a Bool property is the formula with that property as its one leaf.
            if let word = property.body.tokens(viewMode: .sourceAccurate).first(where: { $0.text == "lastOutputs" }) {
                throw SourceParseDiagnostic(message: "An @\(property.role.rawValue) property is checked on whole behaviors, "
                    + "so it cannot read `lastOutputs`: read it in an @Invariant instead.", source: word)
            }
            // One claim per id: the ids are a binding, as the parameter of a `@Temporal` method, and the machine reads
            // the property's Bool for each.
            var bindings: [ActionBinding] = []
            var leafScope = sourceScope
            var body = Self.singleExpression(in: property.body)
            // Ids read from state may come and go. The machine asks about each value of the key type: if it ever shows
            // up, it is later present with its Bool true.
            var comesAndGoes = false
            if let result = Gate.PerIdClaim.Result(property.resultType) {
                var refusal = Gate.PerIdClaim.form
                let claim: Gate.PerIdClaim?, ids: (domain: StateExpr, element: CompiledValueType)?
                switch result {
                case .fixed(let key):
                    claim = body.flatMap(Gate.PerIdClaim.init(totalMap:))
                    if let written = claim?.ids {
                        ids = choiceDomain(written, scope: sourceScope)
                    } else {
                        ids = everyValue(of: key)
                    }
                case .fromState(let key):
                    claim = property.role == .eventually ? body.flatMap(Gate.PerIdClaim.init(dictionary:)) : nil
                    ids = everyValue(of: key)
                    comesAndGoes = true
                    if property.role != .eventually {
                        refusal = Gate.PerIdClaim.fixedForm
                    } else if ids == nil {
                        refusal = Gate.PerIdClaim.finiteKeys
                    }
                }
                guard let claim, let ids else {
                    throw SourceParseDiagnostic(message: algorithmParseFailure ?? refusal, source: property.body)
                }
                let binder = structuralBinderName(.statement, of: claim.closure)
                leafScope = leafScope.extending(binding: claim.id, to: .variable(binder), shape: ids.element)
                bindings.append(.init(name: binder, domain: ids.domain, generatedSwiftType: ids.element.swiftType))
                body = claim.condition
            }
            func leaf(_ expression: ExprSyntax?, at node: some SyntaxProtocol) throws(SourceParseDiagnostic) -> StateExpr {
                guard let expression, let value = decodeTypedFacadeValue(expression, scope: leafScope) else {
                    throw SourceParseDiagnostic(message: algorithmParseFailure ?? "Write the condition as one Bool expression "
                        + "over the model's state.", source: Syntax(node))
                }
                return value
            }
            let condition = try leaf(body, at: property.body)
            let formula: TemporalCondition<StateExpr>
            switch property.role {
            case .alwaysEventually: formula = .alwaysEventually(condition)
            case .eventuallyAlways: formula = .eventuallyAlways(condition)
            case .leadsTo:
                guard let source = property.check.source else {
                    throw SourceParseDiagnostic(message: property.role.propertyForm, source: property.declaration)
                }
                formula = .leadsTo(try leaf(ExprSyntax(source), at: source), condition)
            default:
                // The machine reads both leaves from the property: whether the id is a key, and its Bool.
                formula = comesAndGoes ? .eventuallyIfEver(condition, condition) : .eventually(condition)
            }
            let reference = property.displayLabel.map { PropertyReference(name: name, displayLabel: $0) }
            components.temporalProperties.append(.init(name: name, expr: formula, bindings: bindings, reference: reference))
            declarationLocations.properties["temporalProperties.\(name)", default: []].append(offset)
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
            if let word = property.body.tokens(viewMode: .sourceAccurate).first(where: { $0.text == "lastOutputs" }) {
                throw SourceParseDiagnostic(message: "A @Temporal property is checked on whole behaviors, so it cannot read "
                    + "`lastOutputs`: read it in an @Invariant instead.", source: word)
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
            components.actionConstraints.append(.init(body: try predicateBody(), sourceOffset: offset))
        case .assumption:
            components.assumptions.append(.init(body: try predicateBody(), sourceOffset: offset))
        case .constraint:
            components.constraints.append(.init(body: try predicateBody(), sourceOffset: offset))
        case .invariant where property.check.readsPrevious:
            // A claim about moves: `[][P]_vars`. The machine asks the author's property on each move, with the state
            // before it lent as `previous`; the formula's one leaf stands for that answer.
            let reference = property.displayLabel.map { PropertyReference(name: name, displayLabel: $0) }
            components.temporalProperties.append(.init(name: name, expr: .always(.value(.bool(true))), bindings: [],
                reference: reference))
            declarationLocations.properties["temporalProperties.\(name)", default: []].append(offset)
        case .invariant, .reachable:
            let predicate = NamedStatePredicate(name: name, body: try predicateBody(),
                reference: PropertyReference(name: name, displayLabel: property.displayLabel))
            if property.role == .reachable {
                components.reachabilityProperties.append(predicate)
                declarationLocations.properties["reachabilityProperties.\(name)", default: []].append(offset)
            } else {
                components.invariants.append(predicate)
                invariantLocations[name] = invariantLocation?(Syntax(property.declaration))
                declarationLocations.properties["invariants.\(name)", default: []].append(offset)
            }
        }
    }

    /// Action, fairness and temporal method parameters all use the same domain rules.
    /// Every value of a type with finitely many: `Bool` or a `CaseIterable` enum.
    func wholeTypeDomain(_ type: CompiledValueType) -> StateExpr? {
        if type == .bool { return Bool.all.stateExpr }
        if case .named(let name) = type, let definition = enumDefinition(named: name), definition.isFiniteDomain {
            return .value(.set(Set(definition.finiteValues)))
        }
        return nil
    }

    private func everyValue(of type: TypeSyntax) -> (domain: StateExpr, element: CompiledValueType)? {
        guard let element = try? sourceTypeResolver.resolve(type), let domain = wholeTypeDomain(element) else { return nil }
        return (domain, element)
    }

    func parameterDomain(_ parameter: StructModelSyntax.Parameter, model: String, holderSends: Bool = false)
        throws(SourceParseDiagnostic) -> (domain: StateExpr, element: CompiledValueType) {
        let type = try? sourceTypeResolver.resolve(parameter.type)
        if let written = parameter.domain {
            let syntax = Gate.modelPropertyName(in: written, model: model).map {
                ExprSyntax(DeclReferenceExprSyntax(baseName: $0))
            } ?? written
            guard let choice = choiceDomain(syntax, scope: sourceScope, element: type), choice.element == type else {
                throw SourceParseDiagnostic(
                    message: "The domain of '\(parameter.name)' is a finite collection of the parameter's type.", source: written)
            }
            return choice
        }
        // A `MemberID` ranges over the ids the check's bound allows: TLA+'s `CONSTANT` set of them.
        if parameter.isMemberID, let type, case .parameter(let name) = type { return (.typeParameterValues(name), type) }
        if let type, let domain = wholeTypeDomain(type) { return (domain, type) }
        // Only the holder calls the action and runs the author's method with the value it computed. The model alone
        // has no value to try, and `#check` of it alone is refused (`_swiftTLASentByHolder`).
        if holderSends, let type { return (.value(.set([])), type) }
        throw SourceParseDiagnostic(message: "'\(parameter.name)' has infinitely many values: write its domain "
            + "on the parameter, as in `@In(0...2) \(parameter.name): Int`.", source: parameter.syntax)
    }

    /// One `@Action` method as one atomic step: a parameter ranges over the domain written on it as `@In(values)`;
    /// without one, a Bool over both values and a finite enum over its cases. An Int or String needs one.
    private func registerAction(_ action: StructModelSyntax.ActionMethod, model: StructModelSyntax, helpers: StructActionHelpers,
                                captures: StructHelperCaptures?, into components: inout TLASpec) -> Bool {
        algorithmParseFailure = nil
        algorithmFailureSite = nil
        algorithmSourceDiagnostic = nil
        var bindings: [ActionBinding] = []
        var bodyScope = sourceScope
        for (index, parameter) in action.parameters.enumerated() {
            let domain: StateExpr
            let element: CompiledValueType
            if parameter.domain == nil, !parameter.isMemberID,
               (try? sourceTypeResolver.resolve(parameter.type)).flatMap(wholeTypeDomain) == nil {
                declarationLocations.sentByHolder[action.swiftName, default: []].append(index)
            }
            do throws(SourceParseDiagnostic) {
                if let written = parameter.domain,
                   let property = Gate.modelPropertyName(in: written, model: model.typeName),
                   model.memberGetters.contains(property.sourceIdentifierName),
                   let input = action.input {
                    // A standalone expansion may not see the member's declaration. Never
                    // let a layout-only domain stand in for the values of a fairness group.
                    let grouped = model.properties.contains { property in
                        guard !property.parameters.isEmpty, let rule = property.check.fairness,
                              case .group = rule.target else { return false }
                        return rule.actions.contains(input.name.unescapedSwift)
                    }
                    if grouped || input.fairness == .weakEach || input.fairness == .strongEach {
                        throw SourceParseDiagnostic(message: Gate.fixedFairnessDomain(Name.unescaped(parameter.name)),
                                                    source: parameter.syntax)
                    }
                    // A holder binds an authored turn. Its @In function on the complete
                    // owner supplies both enumeration and membership. There are no
                    // independent values to enumerate from the owner's scalar layout.
                    guard let resolved = try? sourceTypeResolver.resolve(parameter.type) else {
                        throw SourceParseDiagnostic(message: "The holder needs a known input type.", source: parameter.type)
                    }
                    element = resolved
                    domain = .value(.set([]))
                } else {
                    (domain, element) = try parameterDomain(parameter, model: model.typeName, holderSends: true)
                }
            } catch {
                components.diagnostics.append(error)
                return false
            }
            // Keep the authored argument label, but resolve a shadowed state field and its parameter separately.
            let name = (parameter.syntax.secondName ?? parameter.syntax.firstName).sourceIdentifierName
            let binder = components.variables.contains { $0.name == name }
                ? structuralBinderName(.statement, of: parameter.syntax) : name
            bindings.append(.init(name: binder, domain: domain, generatedSwiftType: element.swiftType))
            bodyScope = bodyScope.extending(binding: name, to: .variable(binder), shape: element)
        }
        declarationLocations.actions[action.formalName, default: []].append(
            action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
        // The holder already owns the complete checked operation, including all
        // synchronous child calls. Bind the typed input directly to that body.
        if model.holdsMembers {
            guard let identity = model.turnIdentity, let input = action.input else {
                components.diagnostics.append(.init(message: "Missing the checked holder input.", source: action.function))
                return false
            }
            let reference = AuthoredTurn(position: .input, method: input.name.unescapedSwift, identity: identity)
            components.actions.append(.init(name: action.formalName, body: .authoredTurn(reference), bindings: bindings))
            return true
        }
        guard let statements = parseAlgorithmStatements(action.updates, scope: bodyScope,
            helpers: helpers) else {
            let message = algorithmParseFailure ?? "The action's body is not a supported atomic step."
            components.diagnostics.append(algorithmSourceDiagnostic
                ?? algorithmFailureSite.map { .init(message: message, source: $0) }
                ?? .init(message: message, source: action.function))
            return false
        }
        let step = AtomicStep(model: .init(label: .init(name: action.formalName), statements: statements), bindings: bindings)
        do {
            try step.requireIndependentStep()
        } catch {
            components.diagnostics.append(.init(message: String(describing: error), source: action.function))
            return false
        }
        if let conflict = captures?.reorderedAssertionRead(in: step.model.statements) {
            components.diagnostics.append(.init(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after "
                + "this action may have written it. Pass the current field as a helper argument.", source: action.function))
            return false
        }
        components.sourceAtomicSteps.append(step)
        return true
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

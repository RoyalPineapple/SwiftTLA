import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftBasicFormat

package func requestedTLAName(_ call: FunctionCallExprSyntax, declaration: String) throws(SourceParseDiagnostic) -> String? {
    let arguments: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "tlaName" }
    guard let argument = arguments.first else { return nil }
    guard arguments.count == 1, let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
        throw .init(message: "Declaration '\(declaration)' requires one literal tlaName; received \(argument.expression.trimmedDescription).", source: argument)
    }
    return name
}

extension ParserSession {
    /// Reads the registered State's fields and their initializers. Decodes each preferred start value in this session.
    func authoredStateBinding(_ header: SpecTypeHeader, state: StructDeclSyntax, closure: ClosureExprSyntax) throws -> AuthoredStateBinding {
        var binding = AuthoredStateBinding()
        let fields = try AuthoredStateField.read(state)
        let parameters = ModelSpecificationSyntax.parameterNames(in: closure)
        guard (parameters.count == (header.effects == nil ? 1 : 2) || header.hasScope(parameterCount: parameters.count)), let receiver = parameters.first else {
            throw SourceParseDiagnostic(message: "Name the state argument and, when declared, the effects argument.", source: closure)
        }
        let scoped = try header.scopedFields(in: closure)
        if header.configuration != nil {
            guard parameters.count >= 2 else {
                throw SourceParseDiagnostic(message: "Name the configuration argument.", source: closure)
            }
            binding.configurationReceiver = parameters[1]
        }
        var arguments = scoped?.arguments ?? []
        if let domains = header.domains {
            guard let call = domains.as(FunctionCallExprSyntax.self),
                  let constructor = call.calledExpression.as(MemberAccessExprSyntax.self),
                  constructor.base == nil, constructor.declName.baseName.text == "init" else {
                throw SourceParseDiagnostic(message: "Supply initial domains with .init(field: range).", source: domains)
            }
            arguments = call.arguments
        }
        var ranges: [String: ExprSyntax] = [:]
        for arg in arguments {
                guard let name = arg.label?.sourceIdentifierName, ranges.updateValue(arg.expression, forKey: name) == nil else {
                    throw SourceParseDiagnostic(message: "Supply each initial domain once.", source: arg)
                }
        }
        let required = Set(fields.filter { $0.fixedInitial == nil }.map(\.name))
        let configurable = Set(fields.filter { $0.initial == nil || $0.preferredInitial != nil }.map(\.name))
        guard required.isSubset(of: ranges.keys), Set(ranges.keys).isSubset(of: configurable) else {
            throw SourceParseDiagnostic(message: "Supply exactly one initial domain for each field without an initializer.", source: state)
        }
        binding.fieldsAreScoped = scoped != nil
        binding.scopeReceiver = scoped != nil ? receiver : (header.hasScope(parameterCount: parameters.count) ? parameters[1] : nil)
        binding.typeName = header.state
        binding.stateReceiver = scoped?.receiver ?? receiver
        if !ranges.isEmpty, fields.first?.preferredInitial != nil {
            binding.preferredStart = try fields.map { field in
                let type = try field.resolvedType(using: sourceTypeResolver)
                guard let syntax = field.preferredInitial,
                      let expression = decodeTypedFacadeValue(syntax, scope: .empty, expectedEnumType: field.type) else {
                    throw SourceParseDiagnostic(message: "The default start must supply a closed value for each field.", source: field.identifier)
                }
                return (field.identifier.text, expression, type)
            }
        }
        binding.fields = try fields.map { field in
            let type = try field.resolvedType(using: sourceTypeResolver)
            let input: ExprSyntax
            let isDomain: Bool
            if ranges[field.name] == nil, let value = field.fixedInitial {
                (input, isDomain) = (value, false)
            } else if let range = ranges[field.name], scoped == nil && field.type == "Int" && type == .int {
                (input, isDomain) = (range, true)
            } else if let call = ranges[field.name]?.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
                      ["value", "oneOf"].contains(member.declName.baseName.text),
                      call.arguments.count == 1, let value = call.arguments.first, value.label == nil,
                      call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
                (input, isDomain) = (value.expression, member.declName.baseName.text == "oneOf")
                if isDomain, let variant = variantOfAllValues(input) {
                    throw SourceParseDiagnostic(message: Self.variantDomainRule(variant), source: input)
                }
            } else {
                throw SourceParseDiagnostic(message: "Initialize this field with .value(expression) or .oneOf(domain).", source: field.identifier)
            }
            return AuthoredStateBinding.Field(field: field, type: type,
                authored: try field.authoredSwiftType(using: sourceTypeResolver), input: input, isDomain: isDomain)
        }
        return binding
    }

    // MARK: - Unified spec builder parser

    func parseSpecClosure(named name: String, _ closure: ClosureExprSyntax) -> TLASpec {
        var components = TLASpec(name: name, variables: [], actions: [], invariants: [])
        declarationLocations.state = [:]
        declarationLocations.actions = [:]
        authoredActionNames = [:]
        declarationLocations.properties = [:]
        declarationLocations.symmetries = []
        let outerSymmetry = symmetryDeclarations
        symmetryDeclarations = []
        defer { symmetryDeclarations = outerSymmetry }
        let outerBindings = specBindings
        specBindings = .init()
        defer { specBindings = outerBindings }
        sourceScope = .empty
        let receivers = closureParameterNames(in: closure)
        let declarationScope = authoredScopeReceiver ?? receivers.first
        if let authoredStateReceiver, authoredStateReceiver != declarationScope {
            sourceScope = sourceScope.extendingCheckingScope(authoredStateReceiver)
        }
        if let configurationReceiver, configurationReceiver != declarationScope {
            sourceScope = sourceScope.extendingCheckingScope(configurationReceiver)
        }
        if let declarationScope { sourceScope = sourceScope.extendingCheckingScope(declarationScope) }
        registerConfigurationParameters(into: &components)
        func registerFields() { registerAuthoredFields(into: &components) }
        if !authoredFieldsAreScoped { registerFields() }
        var declarationFailed = false
        for (statement, binding) in specBuilderItems(in: closure) {
            if authoredFieldsAreScoped, let variable = statement.item.as(VariableDeclSyntax.self),
               variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == authoredStateReceiver {
                registerFields()
                continue
            }
            if binding != nil && declarationFailed { continue }
            declarationFailed = false
            if case .expr(let expression) = statement.item,
               let fc = expression.as(FunctionCallExprSyntax.self) {
                parseBuilderCall(fc, into: &components)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let action = specBindings.publicActions[reference.baseName.sourceIdentifierName] {
                components.register(publicAction: action)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let property = specBindings.properties[reference.baseName.sourceIdentifierName] {
                registerProperty(property, into: &components)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let instance = specBindings.generatedInstances[reference.baseName.sourceIdentifierName] {
                if components.generatedModelInstances.contains(where: { $0.name == instance.name }) {
                    components.diagnostics.append(.init(message: "A generated-model Instance is registered more than once.", source: reference))
                } else {
                    components.generatedModelInstances.append(instance)
                }
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      specBindings.instances[reference.baseName.sourceIdentifierName] != nil {
                continue
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let step = specBindings.atomicSteps[reference.baseName.sourceIdentifierName] {
                components.sourceAtomicSteps.append(step)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let action = specBindings.actions[reference.baseName.sourceIdentifierName] {
                components.actions.append(action)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let bound = specBindings.algorithms[reference.baseName.sourceIdentifierName] {
                components.sourceAlgorithms.append(bound.algorithm)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let validation = specBindings.validations[reference.baseName.sourceIdentifierName] {
                components.validationScenarios.append(validation)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let profile = specBindings.fairnessProfiles[reference.baseName.sourceIdentifierName] {
                components.fairnessProfiles.append(profile)
            } else if case .expr(let expression) = statement.item,
                      let reference = expression.as(DeclReferenceExprSyntax.self),
                      let symmetry = specBindings.symmetries[reference.baseName.sourceIdentifierName] {
                symmetryDeclarations.append(symmetry)
                declarationLocations.symmetries.append((binding ?? reference.baseName).positionAfterSkippingLeadingTrivia.utf8Offset)
            } else if let forStmt = statement.item.as(ForStmtSyntax.self) {
                parseForLoop(forStmt, into: &components)
            } else if case .decl(let decl) = statement.item,
                      let varDecl = decl.as(VariableDeclSyntax.self) {
                let diagnosticCount = components.diagnostics.count
                parseLocalDeclaration(
                    varDecl,
                    into: &components,
                    declarationScope: declarationScope
                )
                declarationFailed = components.diagnostics.count > diagnosticCount
            } else {
                components.diagnostics.append(.init(
                    message: "Specification body contains an unsupported item.",
                    source: statement.item
                ))
            }
        }
        for refinement in components.generatedRefinements where !components.generatedModelInstances.contains(where: {
            $0.name == refinement.instanceName
        }) {
            components.diagnostics.append(.init(
                message: "A generated-model Refinement requires its Instance to be registered first.",
                source: closure))
        }
        components.symmetrySets = symmetryDeclarations.map { $0.resolved() }
        components.extendsModules = canonicalStandardModules(components.extendsModules)
        components.algorithmPhase = components.sourceAlgorithms.isEmpty ? .lowered : .source
        return components
    }

    /// Registers each Configuration input as a parameter, in declaration order.
    func registerConfigurationParameters(into components: inout TLASpec) {
        for field in configurationFields {
            let reference = ParameterReference(name: field.name, tlaName: field.tlaName, displayLabel: field.displayLabel,
                sourceOffset: field.identifier.positionAfterSkippingLeadingTrivia.utf8Offset, sourceLength: field.identifier.trimmedLength.utf8Length)
            var domainScope = sourceScope
            if case .expression(let index, let binder) = field.domainDependency {
                guard let earlier = configurationParameters[configurationFields[index].name] else {
                    components.diagnostics.append(.init(message: "The domain input must be an earlier Configuration field.", source: field.identifier))
                    continue
                }
                domainScope = domainScope.extending(binding: binder, to: .parameter(earlier.reference), shape: earlier.type)
            }
            let domainExpression: StateExpr?
            if let syntax = field.configurationDomain {
                domainExpression = decodeTypedFacadeValue(syntax, scope: domainScope)
            } else {
                domainExpression = field.implicitDomain?.expression(using: sourceTypeResolver) { name in
                    guard let info = enumDefinition(named: name), info.isFiniteDomain else { return nil }
                    return info.finiteValues
                }
            }
            guard var domain = domainExpression,
                  let shape = try? field.resolvedType(using: sourceTypeResolver) else {
                components.diagnostics.append(.init(message: "Invalid Configuration input domain.", source: field.identifier))
                continue
            }
            if case .named(let name) = shape, enumDefinition(named: name)?.isFiniteDomain != true {
                components.diagnostics.append(.init(message: "A named Configuration input requires a finite enum domain.", source: field.identifier))
                continue
            }
            if case .keys(let index) = field.domainDependency {
                guard let (input, _) = configurationParameters[configurationFields[index].name] else {
                    components.diagnostics.append(.init(message: "The dictionary keys must be an earlier Configuration input.", source: field.identifier))
                    continue
                }
                domain = .functionSet(.parameter(input), domain)
            }
            components.parameters.append(.init(reference: reference, swiftType: field.type, domain: domain))
            configurationParameters[field.name] = (reference, shape)
            if authoredState.namesFieldsBare {
                sourceScope = sourceScope.extending(binding: field.name, to: .parameter(reference), shape: shape)
            }
        }
    }

    /// Registers each authored State field as a variable and declares it in the source scope.
    func registerAuthoredFields(into components: inout TLASpec) {
        defer { initializingStateField = nil }
        for (index, entry) in authoredStateFields.enumerated() {
            initializingStateField = index
            let field = entry.field
            // A struct model's `oneOf(values)` takes any Swift collection, as `oneOf` in a step does.
            let initialization = entry.isDomain
                ? (authoredState.namesFieldsBare
                    ? choiceDomain(entry.input, scope: sourceScope)?.domain
                    : finiteStateVariableDomain(entry.input, declaredElementType: field.type, scope: sourceScope)?.expression)
                    .map { VariableInitialization.memberOf($0) }
                : decodeTypedFacadeValue(entry.input, scope: sourceScope, expectedEnumType: field.type)
                    .map(VariableInitialization.expression)
            guard let initialization else {
                components.diagnostics.append(.init(message: "Unsupported initializer for State.\(field.name).", source: entry.input))
                continue
            }
            let storage = sourceTypeResolver.normalizedStateType(field.type, resolved: entry.type)
            components.variables.append(.init(name: field.name, initialization: initialization, tlaName: field.tlaName,
                displayLabel: field.displayLabel, generatedSwiftType: entry.authored?.isCollection == true ? field.type : storage.spelling,
                resolvedValueType: storage.resolved, authoredSwiftType: entry.authored, origin: .source, isControl: field.isControl))
            declarationLocations.state[field.name, default: []].append(field.identifier.positionAfterSkippingLeadingTrivia.utf8Offset)
            sourceScope = sourceScope.declaringField(authoredState.namesFieldsBare ? field.name : nil,
                root: field.name, shape: entry.type)
        }
    }

    func parseScopedValidationBinding(_ item: CodeBlockItemSyntax, into components: inout TLASpec) -> Bool {
        if let reference = item.item.as(DeclReferenceExprSyntax.self),
           let validation = specBindings.validations[reference.baseName.sourceIdentifierName] {
            components.validationScenarios.append(validation)
            return true
        }
        guard let declaration = item.item.as(VariableDeclSyntax.self),
              declaration.bindings.count == 1, let binding = declaration.bindings.first,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
              validationRoot(call) != nil else { return false }
        parseLocalDeclaration(declaration, into: &components)
        return true
    }

    func parseLocalDeclaration(
        _ declaration: VariableDeclSyntax,
        into components: inout TLASpec,
        declarationScope: String? = nil
    ) {
        for binding in declaration.bindings {
            // A published configuration may bind a parameter the algorithm never reads.
            if declaration.bindingSpecifier.text == "let", binding.pattern.is(WildcardPatternSyntax.self),
               let reference = binding.initializer?.value.as(DeclReferenceExprSyntax.self),
               components.parameters.contains(where: { $0.reference.name == reference.baseName.sourceIdentifierName }) {
                continue
            }
            guard let bindingToken = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let initializer = binding.initializer?.value
            else {
                components.diagnostics.append(.init(
                    message: "Specification body contains an unsupported local declaration.",
                    source: binding
                ))
                continue
            }
            let sourceName = bindingToken.sourceIdentifierName
            guard let call = initializer.as(FunctionCallExprSyntax.self) else {
                if let value = decodeTypedFacadeValue(initializer, scope: sourceScope,
                    requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation)) {
                    sourceScope = sourceScope.extending(binding: sourceName, to: value,
                        shape: typedFacadeValueType(initializer, scope: sourceScope))
                } else {
                    components.diagnostics.append(.init(
                        message: "Specification body contains an unsupported local declaration.",
                        source: binding
                    ))
                }
                continue
            }
            if validationRoot(call) != nil {
                guard declaration.bindingSpecifier.text == "let", specBindings.validations[sourceName] == nil else {
                    components.diagnostics.append(.init(message: "A validation requires a unique immutable let binding.", source: binding))
                    continue
                }
                var parsed = TLASpec(name: components.name, variables: [], actions: [], invariants: [])
                _ = parseValidation(call, into: &parsed, boundName: sourceName)
                components.diagnostics.append(contentsOf: parsed.diagnostics)
                if let validation = parsed.validationScenarios.first {
                    specBindings.validations[sourceName] = validation
                    declarationLocations.properties["validation.\(sourceName)", default: []].append(
                        binding.pattern.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            } else if compilerGrammarName(in: call.calledExpression) == "Macro" {
                guard declaration.bindingSpecifier.text == "let",
                      specBindings.statementMacros[sourceName] == nil,
                      let macro = parseAlgorithmMacroDeclaration(declaration, scope: sourceScope, macros: specBindings.statementMacros) else {
                    components.diagnostics.append(algorithmSourceDiagnostic ?? .init(
                        message: algorithmParseFailure ?? "A statement macro requires a unique let binding and a supported body.",
                        source: binding))
                    continue
                }
                specBindings.statementMacros[sourceName] = macro
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.sourceIdentifierName == "checkingRegister",
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == declarationScope {
                guard declaration.bindingSpecifier.text == "let",
                      let type = call.arguments.first(where: { $0.label?.text == "as" })?.expression.as(MemberAccessExprSyntax.self),
                      type.declName.baseName.sourceIdentifierName == "self", let base = type.base,
                      let initialSyntax = call.arguments.first(where: { $0.label?.text == "initial" })?.expression,
                      let initial = decodeTypedFacadeValue(initialSyntax, scope: sourceScope,
                        expectedEnumType: base.trimmedDescription) else {
                    components.diagnostics.append(.init(
                        message: "A checking register requires a named let binding, an explicit value type, and a typed initial value.", source: binding))
                    continue
                }
                do {
                    let type = try sourceTypeResolver.resolve(base.trimmedDescription)
                    let reference = CheckingRegisterReference(name: sourceName,
                        sourceOffset: binding.positionAfterSkippingLeadingTrivia.utf8Offset,
                        sourceLength: binding.trimmedDescription.utf8.count)
                    components.checkingRegisters.append(.init(reference: reference,
                        swiftType: base.trimmedDescription, initial: initial))
                    sourceScope = sourceScope.extending(binding: sourceName, to: .checkingRegister(reference), shape: type)
                } catch {
                    components.diagnostics.append(.init(message: "Invalid checking register type: \(error)", source: binding))
                }
            } else if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.sourceIdentifierName == "parameter",
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == declarationScope {
                guard declaration.bindingSpecifier.text == "let",
                      let type = call.arguments.first(where: { $0.label?.text == "as" })?.expression.as(MemberAccessExprSyntax.self),
                      type.declName.baseName.sourceIdentifierName == "self", let base = type.base else {
                    components.diagnostics.append(.init(message: "A parameter requires a named let binding and an explicit value type.", source: binding))
                    continue
                }
                let typeName = base.trimmedDescription
                let domain: StateExpr?
                if let argument = call.arguments.first(where: { $0.label?.text == "in" }) {
                    domain = decodeTypedFacadeValue(argument.expression, scope: sourceScope)
                } else if typeName == "Bool" || typeName == "Swift.Bool" {
                    domain = .setLiteral([.value(.bool(false)), .value(.bool(true))])
                } else { domain = nil }
                guard let domain else {
                    components.diagnostics.append(.init(message: "A parameter requires a supported typed legal domain.", source: binding))
                    continue
                }
                do {
                    let displayLabel = try declarationDisplayLabel(call, kind: "parameter")
                    let shape = try sourceTypeResolver.resolve(typeName)
                    let reference = ParameterReference(name: sourceName, tlaName: try requestedTLAName(call, declaration: sourceName), displayLabel: displayLabel,
                        sourceOffset: binding.positionAfterSkippingLeadingTrivia.utf8Offset,
                        sourceLength: binding.trimmedDescription.utf8.count)
                    components.parameters.append(.init(reference: reference, swiftType: typeName, domain: domain))
                    sourceScope = sourceScope.extending(binding: sourceName, to: .parameter(reference), shape: shape)
                } catch let diagnostic as SourceParseDiagnostic {
                    components.diagnostics.append(diagnostic)
                } catch {
                    components.diagnostics.append(.init(message: "Invalid parameter type: \(error)", source: binding))
                }
            } else if compilerGrammarName(in: call.calledExpression) == "Expect" {
                let labels = call.arguments.map { $0.label?.text }
                guard declaration.bindingSpecifier.text == "let", specBindings.publicActions[sourceName] == nil,
                      labels == ["sending", "from", "toProduce"] || labels == ["sending", "from", "toFailWith"] else {
                    components.diagnostics.append(.init(message: "Expect requires a unique let binding, sending:, from:, and toProduce: or toFailWith:.", source: binding))
                    continue
                }
                specBindings.publicActions[sourceName] = ParsedPublicAction(
                    name: sourceName, arguments: call.arguments.trimmedDescription)
            } else if ["Invariant", "Reachable", "Always", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Temporal", "Refinement"].contains(compilerGrammarName(in: call.calledExpression) ?? "") {
                guard declaration.bindingSpecifier.text == "let", specBindings.properties[sourceName] == nil else {
                    components.diagnostics.append(.init(message: "A property requires a unique let binding.", source: binding))
                    continue
                }
                if compilerGrammarName(in: call.calledExpression) != "Refinement" {
                    if let property = parseDeclaredProperty(call, binding: sourceName, into: &components) {
                        specBindings.properties[sourceName] = property
                    }
                    continue
                }
                var parsed = TLASpec(name: components.name, variables: [], actions: [], invariants: [])
                if call.arguments.contains(where: { $0.label?.text == "instance" })
                    && !call.arguments.contains(where: { $0.label?.text == "mappings" }) {
                    if let refinement = parseGeneratedModelRefinement(call, named: sourceName, into: &parsed) {
                        specBindings.properties[sourceName] = refinement
                    }
                } else {
                    parseRefinement(call, named: sourceName, into: &parsed)
                    if let refinement = parsed.refinements.first { specBindings.properties[sourceName] = refinement }
                }
                components.diagnostics.append(contentsOf: parsed.diagnostics)
            } else if compilerGrammarName(in: call.calledExpression) == "ActionParameter" {
                guard declaration.bindingSpecifier.text == "let", specBindings.parameters[sourceName] == nil else {
                    components.diagnostics.append(.init(
                        message: "Action parameter binding '\(sourceName)' must be declared once with let.",
                        source: binding
                    ))
                    continue
                }
                specBindings.parameters[sourceName] = actionParameter(
                    ExprSyntax(call), context: "Action parameter binding '\(sourceName)'", position: 1,
                    diagnostics: &components.diagnostics
                )
            } else if compilerGrammarName(in: call.calledExpression) == "Instance",
                      call.arguments.first?.label?.text == "of" {
                guard declaration.bindingSpecifier.text == "let",
                      specBindings.generatedInstances[sourceName] == nil else {
                    components.diagnostics.append(.init(message: "A generated-model Instance requires a unique immutable let binding.", source: binding))
                    continue
                }
                if let instance = parseGeneratedModelInstance(call, named: sourceName, into: &components) {
                    specBindings.generatedInstances[sourceName] = instance
                    declarationLocations.properties["generatedModelInstances.\(sourceName)", default: []].append(
                        binding.pattern.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            } else if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Instance" {
                let count = components.moduleInstances.count
                parseFormalModuleInstance(
                    call,
                    into: &components,
                    scope: sourceScope
                )
                guard components.moduleInstances.count == count + 1,
                      let instance = components.moduleInstances.last
                else { continue }
                specBindings.instances[sourceName] = instance
            } else if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "TLASpec" {
                parseFormalModuleBinding(
                    sourceName: sourceName,
                    call: call,
                    into: &components
                )
            } else if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Do" {
                guard declaration.bindingSpecifier.text == "let", specBindings.atomicSteps[sourceName] == nil else {
                    components.diagnostics.append(.init(message: "An atomic step requires a unique immutable let binding.", source: binding))
                    continue
                }
                if let step = parseIndependentStep(call, into: &components) {
                    specBindings.atomicSteps[sourceName] = step
                }
            } else if compilerGrammarName(in: call.calledExpression) == "Action" {
                guard specBindings.actions[sourceName] == nil else {
                    components.diagnostics.append(.init(
                        message: "Action binding '\(sourceName)' is declared more than once.",
                        source: binding
                    ))
                    continue
                }
                if let action = parseAction(call, into: &components, loopVar: nil, loopValue: nil) {
                    specBindings.actions[sourceName] = action
                }
            } else if compilerGrammarName(in: call.calledExpression) == "Symmetry" {
                guard declaration.bindingSpecifier.text == "let", specBindings.symmetries[sourceName] == nil else {
                    components.diagnostics.append(.init(message: "Symmetry requires a unique immutable let binding.", source: binding))
                    continue
                }
                if let symmetry = parseSymmetry(call, named: sourceName, into: &components) {
                    specBindings.symmetries[sourceName] = symmetry
                }
            } else if compilerGrammarName(in: call.calledExpression) == "FairnessProfile" {
                guard declaration.bindingSpecifier.text == "let", specBindings.fairnessProfiles[sourceName] == nil else {
                    components.diagnostics.append(.init(message: "A fairness profile requires a unique immutable let binding.", source: binding))
                    continue
                }
                if let profile = parseFairnessProfile(call, named: sourceName, into: &components) {
                    specBindings.fairnessProfiles[sourceName] = profile
                    declarationLocations.properties["fairnessProfiles.\(sourceName)", default: []].append(
                        binding.pattern.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
            } else if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Algorithm" {
                guard declaration.bindingSpecifier.text == "let", specBindings.algorithms[sourceName] == nil else {
                    components.diagnostics.append(.init(
                        message: "Specification algorithm requires a unique immutable let binding.",
                        source: binding
                    ))
                    continue
                }
                if let parsed = parseAlgorithm(call, into: &components, boundName: sourceName) {
                    let copySyntax = parsed.copyEvents.map { DirectCopyParserSyntax(binding: bindingToken, events: $0) }
                    specBindings.algorithms[sourceName] = (parsed.algorithm, copySyntax)
                }
            } else if let constructor = resolveVarCall(call) {
                parseVariableBinding(binding, call: call, constructor: constructor, into: &components)
            } else if let value = decodeTypedFacadeValue(
                ExprSyntax(call),
                scope: sourceScope,
                requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation)
            ) {
                sourceScope = sourceScope.extending(binding: sourceName, to: value,
                    shape: typedFacadeValueType(ExprSyntax(call), scope: sourceScope))
            } else {
                let calledName = call.calledExpression.trimmedDescription
                components.diagnostics.append(.init(
                    message: "Model source cannot call unsupported function '\(calledName)'.",
                    source: call,
                    expected: "a supported SwiftTLA model expression",
                    actual: "no model-expression contract for '\(calledName)'",
                    nextSafeAction: "Replace this call with a supported model expression; Swift function bodies are not imported into generated machines or TLA+."
                ))
            }
        }
    }

    private func parseFormalModuleBinding(
        sourceName: String,
        call: FunctionCallExprSyntax,
        into components: inout TLASpec
    ) {
        guard specBindings.modules[sourceName] == nil else {
            components.diagnostics.append(.init(
                message: "Formal module binding '\(sourceName)' is declared more than once.",
                source: call
            ))
            return
        }
        guard let moduleName = extractStringArg(call, index: 0),
              let body = call.trailingClosure
        else {
            components.diagnostics.append(.init(
                message: "A formal module binding requires a literal module name and declaration body.",
                source: call,
                expected: "let support = TLASpec(\"Support\") { declarations }"
            ))
            return
        }

        let nested = ParserSession(sourceTypes: sourceTypes, importedModules: importedModules)
        let parsed = nested.parseSpecClosure(named: moduleName, body)
        if let diagnostic = nested.linkedLibraryDiagnostic ?? parsed.diagnostics.first {
            components.diagnostics.append(diagnostic)
        } else {
            specBindings.modules[sourceName] = parsed
        }
    }

    func parseForLoop(_ forStmt: ForStmtSyntax, into components: inout TLASpec) {
        guard let pattern = forStmt.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let range = parseIntegerClosedRange(forStmt.sequence)
        else {
            components.diagnostics.append(.init(
                message: "Specification for-loop requires a literal closed integer range.",
                source: forStmt,
                expected: "for item in 1...3 { Action(\"name\") { ... } }"
            ))
            return
        }

        if var condition = forStmt.whereClause?.condition {
            while let tuple = condition.as(TupleExprSyntax.self), tuple.elements.count == 1,
                  let element = tuple.elements.first, element.label == nil {
                condition = element.expression
            }
            if let literal = condition.as(BooleanLiteralExprSyntax.self), literal.literal.text == "false" {
                return
            }
            if let reference = condition.as(DeclReferenceExprSyntax.self),
               case .value(.bool(false))? = sourceScope.value(for: reference) {
                return
            }
        }
        let body = forStmt.body.statements
        for i in range {
            if let condition = forStmt.whereClause?.condition,
               case .bool(false)? = decodeSwiftScalarValue(condition,
                    scope: sourceScope.extending(binding: pattern, to: .int(i), shape: .int)) {
                continue
            }
            // shortcut: opaque, non-scalar or trapping filters still need source-outcome lowering.
            for bodyStmt in body {
                guard case .expr(let expr) = bodyStmt.item,
                      let fc = expr.as(FunctionCallExprSyntax.self)
                else {
                    components.diagnostics.append(.init(
                        message: "Specification for-loop body contains an unsupported item.",
                        source: bodyStmt.item
                    ))
                    continue
                }
                parseBuilderCall(fc, into: &components, loopVar: pattern, loopValue: i)
            }
        }
    }

    func declarationDisplayLabel(_ call: FunctionCallExprSyntax, kind: String) throws(SourceParseDiagnostic) -> String? {
        let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
        guard labels.count <= 1 else {
            throw .init(message: "A \(kind) label requires one nonempty string literal without interpolation.", source: call)
        }
        guard let label = labels.first else { return nil }
        guard let value = label.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !value.isEmpty else {
            throw .init(message: "A \(kind) label requires one nonempty string literal without interpolation.", source: label)
        }
        return value
    }

    /// Resolves and registers each variable before parsing the following binding.
    private func parseVariableBinding(
        _ binding: PatternBindingSyntax,
        call fc: FunctionCallExprSyntax,
        constructor: (name: String, valueType: String?),
        into components: inout TLASpec
    ) {
        guard let patternName = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName else { return }
        let domain = fc.arguments.first { $0.label?.text == "in" }
        let existingVariableCount = components.variables.count
        defer {
            if components.variables.count > existingVariableCount,
               let variable = components.variables.last {
                recordStateDeclaration(named: variable.name, at: binding)
                let initial = domain ?? fc.arguments.first { $0.label?.text == "initial" }
                    ?? fc.arguments.dropFirst().first
                let valueType: CompiledValueType?
                do {
                    if variable.generatedSwiftType == "TLAValue" {
                        // Formal-engine values have no native Swift binding type.
                        valueType = nil
                    } else if let declarationType = variable.generatedSwiftType {
                        valueType = try sourceTypeResolver.resolve(declarationType)
                    } else {
                        let initialType = initial.flatMap { typedFacadeValueType($0.expression, scope: sourceScope) }
                        valueType = domain == nil ? initialType : initialType?.selectedElement
                    }
                } catch {
                    components.diagnostics.append(.init(
                        message: "Variable '\(variable.name)' has an invalid value type: \(error)",
                        source: fc
                    ))
                    valueType = nil
                }
                let stateType = sourceTypeResolver.normalizedStateType(variable.generatedSwiftType, resolved: valueType)
                components.variables[components.variables.count - 1] = .init(
                    name: variable.name, initialization: variable.initialization,
                    tlaName: variable.tlaName, displayLabel: variable.displayLabel,
                    generatedSwiftType: stateType.spelling,
                    resolvedValueType: stateType.resolved,
                    origin: variable.origin, isControl: variable.isControl)
                // Authored fields are addressed through their receiver. A bare name can still refer to a local.
                let localName = initializingStateField == nil ? patternName : nil
                sourceScope = sourceScope.declaringField(localName, root: variable.name, shape: valueType)
            }
        }

        let annotatedValueType = swiftValueTypeSyntax(from: binding.typeAnnotation)
        let varTypeName = annotatedValueType.flatMap(Self.sourceTypeSpelling) ?? constructor.valueType
        let callName = constructor.name

        let args = Array(fc.arguments)
        if callName == "Var", args.count == 1,
           let name = args.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            if components.formalParameters.contains(where: { $0.name == name }) {
                do {
                    let valueType = try varTypeName.map { try sourceTypeResolver.resolve($0) }
                    sourceScope = sourceScope.extending(binding: patternName, to: .variable(name), shape: valueType)
                } catch {
                    components.diagnostics.append(.init(
                        message: "Formal parameter '\(name)' has an invalid value type: \(error)",
                        source: fc
                    ))
                }
                return
            }
            components.variables.append(.init(
                name: name,
                initialization: .expression(.sourceIssue(.missingVariableInitializer(
                    name: name,
                    type: varTypeName ?? "formal value"
                ))),
                generatedSwiftType: varTypeName,
                origin: .source
            ))
            return
        }

        if let rangeExpr = args.first(where: { $0.label?.text == "in" })?.expression {
            components.diagnostics.append(.init(
                message: "Declare a finite initial domain in the authored State.",
                source: rangeExpr
            ))
            return
        }

        guard !args.isEmpty else { return }

        if let stringLit = args[0].expression.as(StringLiteralExprSyntax.self) {
            guard let varName = stringLit.representedLiteralValue else { return }
            guard args.count >= 2 else {
                components.diagnostics.append(.init(
                    message: "Var requires a supported initial formal value.",
                    source: fc
                ))
                return
            }
            guard let initial = parsedInitialValue(args[1].expression) else {
                components.diagnostics.append(.init(
                    message: "Var requires a supported initial formal value.",
                    source: fc
                ))
                return
            }
            let inferredType = initialValueTypeName(from: args[1].expression)
            components.variables.append(.init(
                name: varName,
                initialization: initial,
                generatedSwiftType: varTypeName ?? inferredType,
                origin: .source
            ))
        } else {
            guard let initial = parsedInitialValue(args[0].expression) else {
                components.diagnostics.append(.init(
                    message: "Var requires a supported initial formal value.",
                    source: fc
                ))
                return
            }
            let inferredType = initialValueTypeName(from: args[0].expression)
            components.variables.append(.init(
                name: patternName,
                initialization: initial,
                generatedSwiftType: varTypeName ?? inferredType,
                origin: .source
            ))
        }
    }

    /// Resolves a supported low-level variable constructor.
    func resolveVarCall(_ fc: FunctionCallExprSyntax) -> (name: String, valueType: String?)? {
        if let type = typedFacadeType(fc.calledExpression) {
            guard type.name == "Var" else { return nil }
            return (type.name, type.argument(at: 0).flatMap(Self.sourceTypeSpelling))
        }
        if compilerGrammarName(in: fc.calledExpression) == "Var" {
            return ("Var", nil)
        }
        return nil
    }

    /// Extracts the value type structurally from a variable declaration
    /// annotation. `SharedVariable<Mode>` contributes
    /// `Mode`; an explicit value annotation contributes itself.
    func swiftValueTypeSyntax(from annotation: TypeAnnotationSyntax?) -> TypeSyntax? {
        guard let type = annotation?.type else { return nil }
        if let generic = type.as(IdentifierTypeSyntax.self),
           ["Var", "SharedVariable", "LocalVariable"].contains(generic.name.text),
           let argument = generic.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self) {
            return argument
        }
        if let generic = type.as(MemberTypeSyntax.self),
           ["Var", "SharedVariable", "LocalVariable"].contains(generic.name.text),
           let argument = generic.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self) {
            return argument
        }
        return type
    }

    func parseIntegerClosedRange(_ expression: ExprSyntax) -> ClosedRange<Int>? {
        guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
        let elements = Array(sequence.elements)
        guard elements.count == 3,
              elements[1].as(BinaryOperatorExprSyntax.self)?.operator.text == "...",
              let lowerSyntax = elements[0].as(IntegerLiteralExprSyntax.self),
              let upperSyntax = elements[2].as(IntegerLiteralExprSyntax.self),
              let lower = SourceIntegerLiteral.value(lowerSyntax),
              let upper = SourceIntegerLiteral.value(upperSyntax),
              lower <= upper
        else { return nil }
        return lower...upper
    }

    func finiteStateVariableDomain(
        _ expression: ExprSyntax, declaredElementType: String?, scope: TypedFacadeScope
    ) -> (expression: StateExpr, elementType: String)? {
        if let range = parseIntegerClosedRange(expression) {
            return (
                expression: .integerRange(.int(range.lowerBound), .int(range.upperBound)),
                elementType: "Int"
            )
        }
        let resolvedElement = typedFacadeValueType(expression, scope: scope)?.selectedElement
        guard let decoded = decodeTypedFacadeValue(expression, scope: scope),
              let elementType = declaredElementType ?? setExpressionElementTypeName(expression)
                ?? resolvedElement.flatMap({ $0.resolved ? $0.swiftType : nil })
        else { return nil }
        // An eager Swift Set<Int> denotes one closed value in the typed builder.
        if resolvedElement == .int,
           let constructor = expression.as(FunctionCallExprSyntax.self),
           isCollectionConstructor(constructor, named: "Set"),
           constructor.arguments.count == 1, let argument = constructor.arguments.first,
           argument.expression.is(ArrayExprSyntax.self),
           let members = finiteDomain(argument.expression), !members.isEmpty,
           members.allSatisfy({ if case .int = $0 { return true }; return false }) {
            return (expression: .value(.set(Set(members))), elementType: elementType)
        }
        return (expression: decoded, elementType: elementType)
    }

    /// Reads the formal element type from the `SetExpr<Element>.literal(...)`
    /// SwiftSyntax nodes.
    func setExpressionElementTypeName(_ expression: ExprSyntax) -> String? {
        if let domain = finiteAlgorithmDomain(expression) { return domain.typeName }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           compilerGrammarName(in: member.base) == "ZSequences",
           member.declName.baseName.sourceIdentifierName == "sequences",
           call.arguments.count == 1, call.arguments.first?.label?.text == "over",
           let members = call.arguments.first?.expression,
           let element = setExpressionElementTypeName(members) {
            return "ZeroBasedSequence<\(element)>"
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Where",
           let candidates = call.arguments.first?.expression {
            return setExpressionElementTypeName(candidates)
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
           name == "Subsets" || name == "NonEmptySubsets",
           let values = call.arguments.first(where: { $0.label?.text == "of" })?.expression {
            if let constructor = values.as(FunctionCallExprSyntax.self),
               isCollectionConstructor(constructor, named: "Set"),
               constructor.calledExpression.is(GenericSpecializationExprSyntax.self) {
                return constructor.calledExpression.trimmedDescription
            }
            guard let element = setExpressionElementTypeName(values) else { return nil }
            return "SetExpr<\(element)>"
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Functions",
           let domainSyntax = call.arguments.first(where: { $0.label?.text == "from" })?.expression,
           let domain = finiteAlgorithmDomain(domainSyntax),
           let rangeSyntax = call.arguments.first(where: { $0.label?.text == "to" })?.expression,
           let range = setExpressionElementTypeName(rangeSyntax) {
            return "Function<\(domain.typeName), \(range)>"
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
           name == "Sequences" || name == "SortedSequences" || name == "ZeroBasedSequences",
           let members = call.arguments.first(where: { $0.label?.text == "of" })?.expression,
           let element = setExpressionElementTypeName(members) {
            return name == "ZeroBasedSequences"
                ? "ZeroBasedSequence<\(element)>"
                : "TupleExpr<\(element)>"
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "literal",
              let base = member.base
        else { return nil }
        guard let type = typedFacadeType(base), type.name == "SetExpr" else { return nil }
        return type.argument(at: 0).flatMap(Self.sourceTypeSpelling)
    }

    /// Converts a Swift initializer expression to a TLAValue.
    func parseInitialExpr(_ expression: ExprSyntax) -> TLAValue? {
        if let decoded = decodeStateExpr(expression), case .value(let value) = decoded {
            return value
        }
        if let intVal = expression.as(IntegerLiteralExprSyntax.self) {
            return SourceIntegerLiteral.value(intVal).map(TLAValue.int)
        }
        if let boolVal = expression.as(BooleanLiteralExprSyntax.self) {
            return .bool(boolVal.literal.text == "true")
        }
        if let stringLit = expression.as(StringLiteralExprSyntax.self) {
            return stringLit.representedLiteralValue.map(TLAValue.canonicalSwiftString)
        }
        if let fc = expression.as(FunctionCallExprSyntax.self),
           let memberAccess = fc.calledExpression.as(MemberAccessExprSyntax.self),
           let base = memberAccess.base?.as(DeclReferenceExprSyntax.self),
           base.baseName.sourceIdentifierName == "TLAValue" {
            return parseTLAValueConstructor(name: memberAccess.declName.baseName.sourceIdentifierName, call: fc)
        }
        return nil
    }

    /// Returns the enum type name if `expression` is an enum case reference.
    /// `.idle` → `nil` (implicit member, type unknown from this AST).
    /// `CameraMode.idle` → `"CameraMode"` (explicit member, type known).
    func enumCaseTypeName(from expression: ExprSyntax) -> String? {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let type = terminalTypeName(in: member.base),
              let definition = enumDefinition(named: type),
              definition.value(named: member.declName.baseName.sourceIdentifierName) != nil
        else { return nil }
        return type
    }

    func initialValueTypeName(from expression: ExprSyntax) -> String? {
        var expression = expression
        while let parentheses = expression.as(TupleExprSyntax.self),
              parentheses.elements.count == 1,
              let element = parentheses.elements.first,
              element.label == nil {
            expression = element.expression
        }
        if let array = expression.as(ArrayExprSyntax.self), let first = array.elements.first,
           let element = initialValueTypeName(from: first.expression),
           array.elements.allSatisfy({ initialValueTypeName(from: $0.expression) == element }) {
            return "Array<\(element)>"
        }
        if let call = expression.as(FunctionCallExprSyntax.self), let record = nominalStructType(call.calledExpression) {
            return record.swiftType
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           (isCollectionConstructor(call, named: "Set") || isCollectionConstructor(call, named: "Array")),
           call.calledExpression.is(GenericSpecializationExprSyntax.self) {
            return call.calledExpression.trimmedDescription
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["first", "second"].contains(member.declName.baseName.sourceIdentifierName),
           call.arguments.count == 1 {
            if let type = typedFacadeType(member.base), type.name == "OneOf" {
                return type.renderedSourceName
            }
            if let name = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
               sourceTypes.aliases[name] != nil {
                return name
            }
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "IntRange" {
            return "Set<Int>"
        }
        if let member = expression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.sourceIdentifierName == "empty",
           let type = typedFacadeType(member.base), type.name == "PartialFunction" {
            return type.renderedSourceName
        }
        if expression.is(IntegerLiteralExprSyntax.self) || SourceIntegerLiteral.value(expression) != nil {
            return sourceTypeResolver.normalizedStateType("Swift.Int", resolved: .int).spelling
        }
        if expression.is(BooleanLiteralExprSyntax.self) {
            return sourceTypeResolver.normalizedStateType("Swift.Bool", resolved: .bool).spelling
        }
        if expression.is(StringLiteralExprSyntax.self) {
            return sourceTypeResolver.normalizedStateType("Swift.String", resolved: .string).spelling
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.trailingClosure == nil,
           let constructor = typedFacadeType(call.calledExpression),
           call.arguments.isEmpty || constructor.name == "SetExpr" {
            switch constructor.name {
            case "SetExpr", "TupleExpr", "ZeroBasedSequence":
                return constructor.renderedSourceName
            default:
                break
            }
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let base = member.base,
           let type = typedFacadeType(base) {
            switch (type.name, member.declName.baseName.sourceIdentifierName) {
            case ("SetExpr", "literal"), ("TupleExpr", "literal"), ("Pair", "literal"), ("Triple", "literal"),
                 ("Quadruple", "literal"), ("Quintuple", "literal"),
                 ("Record", "literal"), ("Function", "literal"), ("PartialFunction", "literal"),
                 ("ZeroBasedSequence", "literal"), ("ZeroBasedSequence", "filled"), ("Function", "mapping"),
                 ("Dictionary", "mapping"), ("FormalDictionary", "mapping"):
                return type.renderedSourceName
            default: break
            }
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let memberAccess = call.calledExpression.as(MemberAccessExprSyntax.self),
           memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "TLAValue" {
            return "TLAValue"
        }
        return enumCaseTypeName(from: expression)
    }

    /// A `Var` initial value as written: a closed expression, which the lowerer folds to a literal, or a literal.
    func parsedInitialValue(_ expression: ExprSyntax) -> VariableInitialization? {
        if let decoded = decodeStateExpr(expression) { return .closed(decoded) }
        return parseInitialExpr(expression).map(VariableInitialization.value)
    }

    func parseBuilderCall(
        _ call: FunctionCallExprSyntax,
        into components: inout TLASpec,
        loopVar: String? = nil,
        loopValue: Int? = nil
    ) {
        if parseValidation(call, into: &components) { return }
        if let kind = compilerGrammarName(in: call.calledExpression), completePropertyConstructors.contains(kind) {
            if let property = parseDeclaredProperty(call, into: &components) {
                registerProperty(property, into: &components)
            }
            return
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.sourceIdentifierName == "localVar" {
            components.diagnostics.append(.init(
                message: "A state handle must be an immutable named let binding. Use Assign to update its value.",
                source: call
            ))
            return
        }
        guard let name = builderCallName(call.calledExpression) else {
            components.diagnostics.append(.init(
                message: "Specification body contains an unsupported call.",
                source: call
            ))
            return
        }

        switch name {
        case "Do":
            if let step = parseIndependentStep(call, into: &components) {
                components.sourceAtomicSteps.append(step)
            }
        case "Algorithm":
            if let parsed = parseAlgorithm(call, into: &components) {
                components.sourceAlgorithms.append(parsed.algorithm)
            }
        case "Variable":
            let existingVariable = call.arguments.first.flatMap { parsedVariableName($0.expression) }
            parseVariableDecl(call, into: &components)
            if let existingVariable {
                mergeVariableDeclaration(named: existingVariable, into: &components)
            }
        case "Action":
            if let action = parseAction(call, into: &components, loopVar: loopVar, loopValue: loopValue) {
                components.actions.append(action)
            }
        case "InitialStates":
            if call.arguments.count == 1, let argument = call.arguments.first,
               argument.label?.text == "satisfying",
               let reference = argument.expression.as(DeclReferenceExprSyntax.self),
               let invariant = specBindings.properties[reference.baseName.sourceIdentifierName] as? InvDecl {
                components.initialInvariantSelections.append(invariant.reference)
            } else {
                components.diagnostics.append(.init(
                    message: "InitialStates requires a model-owned invariant handle.", source: call
                ))
            }
        case "Constraint", "Assume":
            let previousFailure = algorithmParseFailure
            let expression = call.arguments.count == 1
                ? call.arguments.first.flatMap { decodeTypedFacadeValue($0.expression, scope: sourceScope) }
                : nil
            if let expression {
                if name == "Assume" {
                    components.assumptions.append(.init(expression,
                        sourceOffset: call.positionAfterSkippingLeadingTrivia.utf8Offset))
                } else {
                    components.constraints.append(.init(expression,
                        sourceOffset: call.positionAfterSkippingLeadingTrivia.utf8Offset))
                }
            } else {
                components.diagnostics.append(.init(
                    message: algorithmParseFailure != previousFailure
                        ? algorithmParseFailure! : "\(name) requires one supported state expression.",
                    source: call
                ))
            }
        case "ActionConstraint":
            let arguments = Array(call.arguments)
            guard arguments.count == 1, arguments[0].label?.text == "on",
                  let value = decodeTypedFacadeValue(arguments[0].expression, scope: sourceScope),
                  let closure = call.trailingClosure, closure.statements.count == 1,
                  case .expr(let body) = closure.statements.first?.item else {
                components.diagnostics.append(.init(
                    message: "ActionConstraint requires one typed value and a two-parameter predicate closure.",
                    source: call))
                return
            }
            let parameters = closureParameterNames(in: closure)
            guard parameters.count == 2, Set(parameters).count == 2 else {
                components.diagnostics.append(.init(
                    message: "ActionConstraint requires distinct before and after parameters.", source: call))
                return
            }
            let shape = typedFacadeValueType(arguments[0].expression, scope: sourceScope)
            let nested = sourceScope.extending(binding: parameters[0], to: value, shape: shape)
                .extending(binding: parameters[1], to: .nextState(value), shape: shape)
            guard let predicate = decodeTypedFacadeValue(body, scope: nested) else {
                components.diagnostics.append(.init(
                    message: "ActionConstraint requires a supported Boolean transition predicate.", source: call))
                return
            }
            components.actionConstraints.append(.init(predicate,
                sourceOffset: call.positionAfterSkippingLeadingTrivia.utf8Offset))
        case "StateView":
            guard call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
                  let name = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let value = call.arguments.last?.expression, let expression = decodeTypedFacadeValue(value, scope: sourceScope) else {
                components.diagnostics.append(.init(message: "StateView requires a literal name and a typed state expression.", source: call))
                return
            }
            components.stateViews.append(.init(name: name, expression: expression))
        case "Constant":
            parseConstantDecl(call, into: &components)
        case "Extends":
            let modules = call.arguments.compactMap { argument -> StandardModule? in
                guard let member = argument.expression.as(MemberAccessExprSyntax.self) else { return nil }
                switch member.declName.baseName.sourceIdentifierName {
                case "integers": return .integers
                case "naturals": return .naturals
                case "finiteSets": return .finiteSets
                case "sequences": return .sequences
                case "randomization": return .randomization
                case "tlc": return .tlc
                default: return nil
                }
            }
            guard modules.count == call.arguments.count else {
                components.diagnostics.append(.init(message: "Extends requires standard modules such as .integers.", source: call))
                return
            }
            components.extendsModules.append(contentsOf: modules)
        case "Parameter":
            guard let name = extractStringArg(call, index: 0), !name.isEmpty else {
                components.diagnostics.append(.init(message: "Parameter requires a name.", source: call))
                return
            }
            guard components.formalParameters.map(\.name).contains(name) == false else {
                components.diagnostics.append(.init(message: "Parameter '\(name)' is declared more than once.", source: call))
                return
            }
            let kind: FormalModuleParameterKind
            if let kindExpression = call.arguments.first(where: { $0.label?.text == "kind" })?.expression {
                guard let member = kindExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName,
                      let parsedKind = FormalModuleParameterKind(rawValue: member)
                else {
                    components.diagnostics.append(.init(message: "Parameter kind must be .constant or .variable.", source: kindExpression))
                    return
                }
                kind = parsedKind
            } else {
                kind = .constant
            }
            components.formalParameters.append(FormalModuleParameter(name, kind: kind))
        case "FormalDefinition":
            parseFormalDefinition(call, into: &components)
        case "LeadsTo", "Eventually", "Always", "AlwaysEventually", "EventuallyAlways":
            guard let declarationName = extractStringArg(call, index: 0) else {
                components.diagnostics.append(.init(
                    message: "Temporal declaration requires a literal name.",
                    source: call
                ))
                return
            }
            guard let temporal = decodeTemporal(call, scope: sourceScope) else {
                components.diagnostics.append(.init(
                    message: "Temporal declaration requires supported state expressions.",
                    source: call
                ))
                return
            }
            components.temporalProperties.append(.init(name: declarationName, expr: temporal))
        case "WeakFairness", "StrongFairness", "WeakFairnessNext", "StrongFairnessNext":
            if let fc = decodeFairness(call, scope: sourceScope) {
                components.fairness.append(fc)
            } else {
                if let group = call.arguments.first?.label?.text,
                   group == "anyOf" || group == "eachOf" {
                    components.diagnostics.append(.init(
                        message: "Fairness \(group) requires a nonempty list of distinct locally bound Do steps.",
                        source: call,
                        expected: "WeakFairness(\(group): [firstStep, secondStep]) with each step bound by let"
                    ))
                    return
                }
                let action = call.arguments.first?.expression
                    .as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
                let each = call.arguments.first?.label?.text == "each"
                components.diagnostics.append(.init(
                    message: action.map { each
                        ? "Per-instance fairness reference '\($0)' is not bound by a local Do declaration."
                        : "Fairness action reference '\($0)' is not bound by a local Action declaration." }
                        ?? "Fairness declaration requires a structural action reference.",
                    source: call,
                    expected: "WeakFairness(action), WeakFairness(anyOf: [steps]), WeakFairness(eachOf: [steps]), WeakFairness(each: step), StrongFairness(action), StrongFairness(anyOf: [steps]), StrongFairness(eachOf: [steps]), StrongFairness(each: step), WeakFairnessNext(), or StrongFairnessNext()"
                ))
            }
        case "Import":
            guard let argument = call.arguments.first?.expression else {
                components.diagnostics.append(.init(message: "Import requires a concrete typed formal module.", source: call))
                return
            }
            guard let module = formalModule(from: argument, bindings: specBindings.modules) else {
                components.diagnostics.append(.init(message: "Import requires a named formal module.", source: call))
                return
            }
            components.imports.append(module)
            if call.arguments.contains(where: { $0.label?.text == "configuring" }) {
                guard let configuration = parseFormalModuleConfiguration(call, importing: module)
                else {
                    components.diagnostics.append(.init(
                        message: "Import configuration requires a supported typed module configuration.",
                        source: call
                    ))
                    return
                }
                components.importConfigurations.append(configuration)
            }
        case "Instance":
            parseFormalModuleInstance(call, into: &components)
        case "Refinement":
            if let first = call.arguments.first, first.label == nil, call.trailingClosure != nil,
               let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty {
                var declaration = call
                declaration.arguments = LabeledExprListSyntax(call.arguments.dropFirst())
                if let property = parseGeneratedModelRefinement(declaration, named: name, into: &components) {
                    registerProperty(property, into: &components)
                }
            } else {
                parseRefinement(call, into: &components)
            }
        case "FairnessProfile":
            if let first = call.arguments.first, first.label == nil,
               let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty {
                var declaration = call
                declaration.arguments = LabeledExprListSyntax(call.arguments.dropFirst())
                if let profile = parseFairnessProfile(declaration, named: name, into: &components) {
                    components.fairnessProfiles.append(profile)
                    declarationLocations.properties["fairnessProfiles.\(name)", default: []].append(
                        first.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
                return
            }
            components.diagnostics.append(.init(
                message: "A fairness profile requires a named let binding or an inline literal name.",
                source: call,
                expected: "FairnessProfile(\"NonCriticalMayStutter\", excluding: [Step.nonCritical])"
            ))
        case "Symmetry":
            if call.arguments.count >= 2, let first = call.arguments.first, first.label == nil,
               let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty {
                var declaration = call
                declaration.arguments = LabeledExprListSyntax(call.arguments.dropFirst())
                if let symmetry = parseSymmetry(declaration, named: name, into: &components) {
                    symmetryDeclarations.append(symmetry)
                    declarationLocations.symmetries.append(first.positionAfterSkippingLeadingTrivia.utf8Offset)
                }
                return
            }
            components.diagnostics.append(.init(
                message: "Symmetry requires a named let binding or an inline literal name.",
                source: call,
                expected: "let TxId = Symmetry(Set(Transaction.all))"
            ))
        default:
            components.diagnostics.append(.init(
                message: "Specification body contains an unsupported declaration '\(name)'.",
                source: call
            ))
        }
    }

    package func isMissingPropertyCondition(_ call: FunctionCallExprSyntax) -> Bool {
        guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let name = compilerGrammarName(in: call.calledExpression),
              ["Invariant", "Reachable", "Always", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Temporal"].contains(name)
        else { return false }
        return call.arguments.allSatisfy { $0.label?.text == "label" }
    }

    /// Recognizes specification builders by their SwiftSyntax shape. The
    /// qualified formal-core `SwiftTLA.Action` spelling avoids collision with
    /// a generated machine's nested `Action` type.
    private func builderCallName(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.sourceIdentifierName
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "SwiftTLA",
              member.declName.baseName.sourceIdentifierName == "Action"
        else {
            return nil
        }
        return "Action"
    }

    private func parseSymmetry(
        _ call: FunctionCallExprSyntax,
        named bindingName: String,
        into components: inout TLASpec
    ) -> SymmetrySetDecl? {
        func setParameter(_ expression: ExprSyntax) -> ParameterReference? {
            if let field = configurationParameter(expression, in: sourceScope),
               case .set(let element) = field.type, element.resolved {
                return field.reference
            }
            guard let name = expression.as(DeclReferenceExprSyntax.self),
                  case .parameter(let reference)? = sourceScope.value(for: name),
                  case .set(let member)? = sourceScope.shape(for: name), member.resolved else { return nil }
            return reference
        }
        if let first = call.arguments.first(where: { $0.label?.text == "independently" }) {
            let arguments: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text != "_name" }
            guard arguments.count == 2, let last = arguments.last, last.label == nil,
                  let a = setParameter(first.expression), let b = setParameter(last.expression) else {
                components.diagnostics.append(.init(message: "Independent symmetry requires two typed set parameters.", source: call))
                return nil
            }
            return .init(bindingName, domain: .independentParameters(a, b))
        }
        guard call.arguments.lazy.filter({ $0.label == nil }).count == 1,
              let valuesSyntax = call.arguments.first(where: { $0.label == nil })?.expression
        else {
            components.diagnostics.append(.init(
                message: "Symmetry requires a finite domain or a typed set parameter.",
                source: call,
                expected: "let TxId = Symmetry(Set(Transaction.all)), or Symmetry(typedSetParameter)"
            ))
            return nil
        }
        if let values = parseSymmetryValues(valuesSyntax) {
            return .init(bindingName, Set(values))
        }
        if let reference = setParameter(valuesSyntax) {
            return .init(bindingName, domain: .parameter(reference))
        }
        components.diagnostics.append(.init(
            message: "Symmetry requires a finite domain or a typed set parameter.",
            source: valuesSyntax,
            expected: "Symmetry(Set(Transaction.all)) or Symmetry(typedSetParameter)"
        ))
        return nil
    }

    private func parseRefinement(
        _ call: FunctionCallExprSyntax,
        named bindingName: String? = nil,
        into components: inout TLASpec
    ) {
        let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
        let label = labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        guard labels.isEmpty || (labels.count == 1 && label?.isEmpty == false) else {
            components.diagnostics.append(.init(message: "A property label requires one nonempty string literal without interpolation.", source: call))
            return
        }
        let explicitName = call.arguments.first { $0.label == nil || $0.label?.text == "_name" }?
            .expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        guard let name = bindingName ?? explicitName, !name.isEmpty,
              let instanceSyntax = call.arguments.first(where: { $0.label?.text == "instance" })?.expression,
              let sourceName = instanceSyntax.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              let instance = specBindings.instances[sourceName]
        else {
            components.diagnostics.append(.init(
                message: "Refinement requires a declared Instance binding.",
                source: call,
                expected: "let C = Instance(\"C\", of: Module.module); Refinement(\"Refines\", instance: C, operator: .spec, mappings: mappings)",
                nextSafeAction: "Declare the instance in this specification, then pass that binding to Refinement."
            ))
            return
        }
        let target: RefinementDecl.Operator
        if let operatorSyntax = call.arguments.first(where: { $0.label?.text == "operator" })?.expression,
           let operatorName = operatorSyntax.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName,
           let parsedTarget = RefinementDecl.Operator(sourceName: operatorName) {
            target = parsedTarget
        } else if call.arguments.contains(where: { $0.label?.text == "operator" }) {
            components.diagnostics.append(.init(
                message: "Refinement requires a supported target operator.",
                source: call,
                expected: "operator: .spec",
                nextSafeAction: "Use one of RefinementDecl.Operator's declared cases."
            ))
            return
        }
        else {
            target = .spec
        }
        let mappings: [RefinementMapping]
        if let mappingExpression = call.arguments.first(where: { $0.label?.text == "mappings" })?.expression {
            guard let array = mappingExpression.as(ArrayExprSyntax.self) else {
                components.diagnostics.append(.init(
                    message: "Refinement mappings require an array of RefinementMapping values.",
                    source: mappingExpression
                ))
                return
            }
            var parsed: [RefinementMapping] = []
            let scope = sourceScope
            for element in array.elements {
                guard let mapping = element.expression.as(FunctionCallExprSyntax.self),
                      (mapping.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "RefinementMapping"
                        || mapping.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName == "init"),
                      let target = mapping.arguments.first?.expression,
                      let mappedName = refinementTargetName(target),
                      let source = mapping.arguments.first(where: { $0.label?.text == "from" })?.expression,
                      let expression = decodeTypedFacadeValue(source, scope: scope) ?? decodeStateExpr(source)
                else {
                    components.diagnostics.append(.init(
                        message: "Each refinement mapping must name an abstract declaration and provide a source expression.",
                        source: element.expression
                    ))
                    return
                }
                parsed.append(.init(target: mappedName, source: expression))
                recordRefinementMapping(named: name, target: mappedName, at: source)
            }
            mappings = parsed
        } else {
            components.diagnostics.append(.init(
                message: "Refinement requires an explicit mapping for every abstract variable and parameter.",
                source: call
            ))
            return
        }
        components.refinements.append(.init(name: name, instance: instance.reference, operator: target,
            mappings: mappings, reference: .init(name: name, displayLabel: label)))
        recordRefinementDeclaration(named: name, at: call)
    }

    private func refinementTargetName(_ expression: ExprSyntax) -> String? {
        if let call = expression.as(FunctionCallExprSyntax.self) {
            let constructor = compilerGrammarName(in: call.calledExpression)
            if constructor == "FormalModuleParameter" || constructor == "Parameter" {
                return extractStringArg(call, index: 0)
            }
            if typedFacadeType(call.calledExpression)?.name == "Var" {
                return extractStringArg(call, index: 0)
            }
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           case .variable(let formalName) = sourceScope.value(for: reference) {
            return formalName
        }
        return nil
    }

    func parseSymmetryValues(_ expression: ExprSyntax) -> [TLAValue]? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Set",
              call.arguments.count == 1, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let argument = call.arguments.first, argument.label == nil else { return nil }
        if let domain = finiteAlgorithmDomain(argument.expression) { return domain.values }
        guard let member = argument.expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "allCases",
              let type = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else { return nil }
        return enumDefinition(named: type)?.finiteValues
    }

    private func parseFormalDefinition(
        _ call: FunctionCallExprSyntax,
        into components: inout TLASpec
    ) {
        guard let definition = decodeFormalDefinition(call)
        else {
            components.diagnostics.append(.init(
                message: "FormalDefinition requires a name, supported formal parameters, and a formal body expression.",
                source: call,
                expected: "FormalDefinition(\"name\", parameters: [.value(\"value\")], body: expression) or FormalDefinition(\"name\", taking: Int.self) { value in expression }",
                nextSafeAction: "Use the formal-parameter form or a unary/binary typed closure with supported formal expressions."
            ))
            return
        }
        let name = definition.name
        let parameters = definition.parameters
        guard components.formalOperatorDefinitions.contains(where: { $0.name == name }) == false else {
            components.diagnostics.append(.init(
                message: "FormalDefinition '\(name)' is declared more than once.",
                source: call
            ))
            return
        }
        guard Set(parameters.map(\.name)).count == parameters.count else {
            components.diagnostics.append(.init(
                message: "FormalDefinition '\(name)' cannot repeat a parameter name.",
                source: call
            ))
            return
        }
        components.formalOperatorDefinitions.append(definition)
        if let dependencies = call.arguments.first(where: { $0.label?.text == "dependsOn" })?.expression.as(ArrayExprSyntax.self) {
            for element in dependencies.elements {
                guard let target = element.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { continue }
                recordFormalDependency(named: name, target: target, at: element.expression)
            }
        }
    }

    func decodeFormalDefinition(
        _ call: FunctionCallExprSyntax
    ) -> FormalOperatorDefinition? {
        guard let name = extractStringArg(call, index: 0), !name.isEmpty,
              let phase = plusCalPhase(call), let dependencies = plusCalDependencies(call)
        else { return nil }

        if let parametersSyntax = call.arguments.first(where: { $0.label?.text == "parameters" })?.expression,
           let bodySyntax = call.arguments.first(where: { $0.label?.text == "body" })?.expression,
           let parameters = parseFormalParameters(parametersSyntax),
           let body = decodeTypedFacadeValue(bodySyntax, scope: sourceScope) ?? decodeStateExpr(bodySyntax) {
            return FormalOperatorDefinition(name: name, parameters: parameters, body: body,
                plusCalPhase: phase, plusCalDependencies: dependencies)
        }

        guard let closure = call.trailingClosure,
              closure.statements.count == 1,
              case .expr(let bodySyntax) = closure.statements.first?.item
        else { return nil }
        let parameters = closureParameterNames(in: closure)
        let typeWitnesses = call.arguments.dropFirst().filter { argument in
            argument.label?.text != "plusCalPhase" && argument.label?.text != "dependsOn"
        }
        guard (1...2).contains(parameters.count),
              parameters.count == typeWitnesses.count,
              typeWitnesses.first?.label?.text == "taking",
              typeWitnesses.dropFirst().allSatisfy({ $0.label == nil }),
              typeWitnesses.allSatisfy({ isMetatype($0.expression) })
        else { return nil }
        var formalParameters: [FormalParameter] = []
        var scope = sourceScope
        for (index, pair) in zip(parameters, typeWitnesses).enumerated() {
            guard let metatype = pair.1.expression.as(MemberAccessExprSyntax.self),
                  let typeSyntax = metatype.base else { return nil }
            let typeName = typeSyntax.trimmedDescription
            let shape: CompiledValueType?
            do { shape = try sourceTypeResolver.resolve(typeName) }
            catch { return nil }
            let formalName = "value\(index)"
            formalParameters.append(.value(formalName, typeName: typeName))
            scope = scope.extending(binding: pair.0, to: .variable(formalName), shape: shape)
        }
        guard let body = decodeTypedFacadeValue(bodySyntax, scope: scope) else { return nil }
        return FormalOperatorDefinition(
            name: name,
            parameters: formalParameters,
            body: body,
            plusCalPhase: phase,
            plusCalDependencies: dependencies
        )
    }

    private func parseFormalParameters(_ expression: ExprSyntax) -> [FormalParameter]? {
        guard let array = expression.as(ArrayExprSyntax.self) else { return nil }
        let parameters: [FormalParameter?] = array.elements.map { element -> FormalParameter? in
            guard let call = element.expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  call.arguments.first?.label == nil,
                  let name = extractStringArg(call, index: 0)
            else { return nil }
            switch member.declName.baseName.sourceIdentifierName {
            case "value":
                if call.arguments.count == 1 { return .value(name) }
                guard call.arguments.count == 2,
                      let type = call.arguments.last, type.label?.text == "typeName" else { return nil }
                if type.expression.is(NilLiteralExprSyntax.self) { return .value(name) }
                guard let typeName = type.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return nil }
                return .value(name, typeName: typeName)
            case "operator":
                guard call.arguments.count == 2,
                      let arityExpression = call.arguments.first(where: { $0.label?.text == "arity" })?.expression,
                      let arityLiteral = arityExpression.as(IntegerLiteralExprSyntax.self),
                      let arity = SourceIntegerLiteral.value(arityLiteral), arity >= 0
                else { return nil }
                return .operator(name, arity: arity)
            default: return nil
            }
        }
        guard parameters.allSatisfy({ $0 != nil }) else { return nil }
        return parameters.compactMap { $0 }
    }

    private func parseFormalModuleInstance(
        _ call: FunctionCallExprSyntax,
        into components: inout TLASpec,
        scope: TypedFacadeScope = .empty
    ) {
        guard let name = extractStringArg(call, index: 0),
              let moduleArgument = call.arguments.first(where: { $0.label?.text == "of" })?.expression
        else {
            components.diagnostics.append(.init(message: "Instance requires a name and a named formal module.", source: call))
            return
        }
        guard let module = formalModule(from: moduleArgument, bindings: specBindings.modules) else {
            components.diagnostics.append(.init(message: "Instance requires a concrete typed formal module.", source: call))
            return
        }
        let arguments: [ModuleArgument]
        if let withExpression = call.arguments.first(where: { $0.label?.text == "with" })?.expression {
            guard let array = withExpression.as(ArrayExprSyntax.self) else {
                components.diagnostics.append(.init(message: "Instance 'with' requires an array of ModuleArgument values.", source: call))
                return
            }
            var parsedArguments: [ModuleArgument] = []
            for element in array.elements {
                guard let argumentCall = element.expression.as(FunctionCallExprSyntax.self),
                      (argumentCall.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "ModuleArgument"
                        || argumentCall.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName == "init"),
                      let parameter = extractStringArg(argumentCall, index: 0),
                      let valueSyntax = argumentCall.arguments.first(where: { $0.label?.text == "value" })?.expression
                else {
                    components.diagnostics.append(.init(
                        message: "Each Instance argument must be ModuleArgument(\"parameter\", value: expression).",
                        source: element.expression
                    ))
                    return
                }
                guard let value = decodeTypedFacadeValue(valueSyntax, scope: scope) ?? decodeStateExpr(valueSyntax) else {
                    components.diagnostics.append(.init(
                        message: "Each Instance argument needs a supported typed value expression.",
                        source: valueSyntax
                    ))
                    return
                }
                parsedArguments.append(ModuleArgument(parameter, expression: value))
            }
            arguments = parsedArguments
        } else {
            arguments = []
        }
        guard Set(arguments.map(\.parameter)).count == arguments.count else {
            components.diagnostics.append(.init(message: "An Instance cannot bind the same parameter twice.", source: call))
            return
        }
        let bound = Set(arguments.map(\.parameter))
        let parameters = Set(module.formalParameters.map(\.name))
        guard bound.isSubset(of: parameters.union(module.variables.map(\.name))) else {
            components.diagnostics.append(.init(message: "Instance arguments must name declarations exported by '\(module.name)'.", source: call))
            return
        }
        let missing = parameters.subtracting(bound).sorted()
        if module.requiresCompleteInstanceBindings, !missing.isEmpty {
            components.diagnostics.append(.init(
                message: "Instance of '\(module.name)' is missing bindings for: \(missing.joined(separator: ", ")).", source: call))
            return
        }
        guard let phase = plusCalPhase(call), let dependencies = plusCalDependencies(call) else {
            components.diagnostics.append(.init(
                message: "Instance requires a literal PlusCal phase and an array of dependency names.", source: call))
            return
        }
        components.moduleInstances.append(FormalModuleInstance(
            name, of: module, with: arguments,
            plusCalPhase: phase, dependsOn: dependencies
        ))
    }

    private func plusCalPhase(_ call: FunctionCallExprSyntax) -> AuthoredPlusCalDeclarationPhase? {
        guard let syntax = call.arguments.first(where: { $0.label?.text == "plusCalPhase" })?.expression
        else { return .prelude }
        switch syntax.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName {
        case "prelude": return .prelude
        case "define": return .define
        case "postTranslation": return .postTranslation
        default: return nil
        }
    }

    private func plusCalDependencies(_ call: FunctionCallExprSyntax) -> [String]? {
        guard let syntax = call.arguments.first(where: { $0.label?.text == "dependsOn" })?.expression
        else { return [] }
        guard let array = syntax.as(ArrayExprSyntax.self) else { return nil }
        let names = array.elements.compactMap { $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue }
        guard names.count == array.elements.count else { return nil }
        return names
    }

    /// The one supported configuration is `ZSequences.boundedNaturalNumbers(through:)`. The configuration's type
    /// must name the same registry entry as the imported module, and that entry must be the ZSequences module.
    private func parseFormalModuleConfiguration(
        _ call: FunctionCallExprSyntax,
        importing module: TLASpec
    ) -> FormalModuleConfiguration? {
        guard let argument = call.arguments.first(where: { $0.label?.text == "configuring" })?.expression
        else { return nil }
        guard module.name == ZSequences.module.name,
              let call = argument.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let configurationType = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              linkedFormalModule(named: configurationType, source: ExprSyntax(member))?.name == module.name,
              member.declName.baseName.sourceIdentifierName == "boundedNaturalNumbers",
              call.arguments.count == 1,
              call.arguments.first?.label?.text == "through",
              let bounds = call.arguments.first?.expression,
              let upperBound = decodeTypedFacadeValue(bounds, scope: sourceScope)
        else { return nil }
        return ZSequences.boundedNaturalNumbers(through: Expr<Int>(upperBound))
    }

    private func formalModule(
        from expression: ExprSyntax,
        bindings: [String: TLASpec]
    ) -> TLASpec? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return bindings[reference.baseName.sourceIdentifierName]
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "module",
              let type = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else { return nil }
        return explicitFormalLibrary(named: type, source: expression) ?? linkedFormalModule(named: type, source: expression)
    }

    func linkedFormalModule(named name: String, source: ExprSyntax) -> TLASpec? {
        switch importedModules[name] {
        case .declaration(let module):
            return module
        case .ambiguous(let names):
            linkedLibraryDiagnostic = linkedLibraryDiagnostic ?? SourceParseDiagnostic(
                message: "Ambiguous linked formal module '\(name)'.", source: source,
                expected: "one linked formal module named '\(name)'", actual: names.joined(separator: ", "),
                nextSafeAction: "Link only the intended module or give the modules distinct Swift names."
            )
            return nil
        case nil:
            return nil
        }
    }

    func mergeVariableDeclaration(
        named name: String,
        into components: inout TLASpec
    ) {
        let matchingIndices = components.variables.indices.filter { components.variables[$0].name == name }
        guard matchingIndices.count > 1, let latest = matchingIndices.last else { return }
        let existing = components.variables[matchingIndices[0]]
        let replacement = components.variables[latest]
        components.variables.remove(at: latest)
        components.variables[matchingIndices[0]] = .init(
            name: replacement.name,
            initialization: replacement.initialization,
            generatedSwiftType: replacement.generatedSwiftType ?? existing.generatedSwiftType,
            resolvedValueType: replacement.resolvedValueType ?? existing.resolvedValueType,
            authoredSwiftType: replacement.authoredSwiftType ?? existing.authoredSwiftType,
            origin: replacement.origin, isControl: replacement.isControl
        )
    }

    func parseAction(
        _ call: FunctionCallExprSyntax,
        into components: inout TLASpec,
        loopVar: String?,
        loopValue: Int?
    ) -> NamedAction? {
        guard let actionName = extractStringArg(call, index: 0, loopVar: loopVar, loopValue: loopValue),
              let closure = call.trailingClosure
        else {
            components.diagnostics.append(.init(
                message: "Action requires a name and a supported action body.",
                source: call
            ))
            return nil
        }
        let arguments = Array(call.arguments)
        let bindingArguments = arguments.dropFirst()
        if bindingArguments.isEmpty {
            do {
                let body = try decodeActionFromClosure(closure, scope: sourceScope, context: "Action '\(actionName)'")
                return .init(name: actionName, body: body)
            } catch {
                components.diagnostics.append(error)
                return nil
            }
        }
        guard bindingArguments.count == 1,
              let argument = bindingArguments.first,
              argument.label?.text == "parameters",
              let parameterList = argument.expression.as(ArrayExprSyntax.self)
        else {
            components.diagnostics.append(.init(
                message: "Parameterized action '\(actionName)' requires a parameters list of ActionParameter descriptors.",
                source: call
            ))
            return nil
        }
        var bindings: [ActionBinding] = []
        var parameterReferences: [(sourceName: String, value: StateExpr)] = []
        for (index, element) in parameterList.elements.enumerated() {
            guard let binding = actionParameter(
                element.expression,
                context: "Parameterized action '\(actionName)'",
                position: index + 1,
                diagnostics: &components.diagnostics
            ) else {
                continue
            }
            if bindings.contains(where: { $0.name == binding.name }) {
                components.diagnostics.append(.init(
                    message: "Parameterized action '\(actionName)' parameter '\(binding.name)' duplicates an earlier parameter name.",
                    source: element.expression
                ))
                continue
            }
            bindings.append(binding)
            let sourceName = element.expression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName ?? binding.name
            parameterReferences.append((sourceName: sourceName, value: .variable(binding.name)))
        }
        guard components.diagnostics.isEmpty else { return nil }
        guard !bindings.isEmpty else {
            components.diagnostics.append(.init(
                message: "Parameterized action '\(actionName)' requires at least one ActionParameter descriptor.",
                source: parameterList
            ))
            return nil
        }
        guard closureParameterNames(in: closure).isEmpty else {
            components.diagnostics.append(.init(
                message: "Parameterized action '\(actionName)' uses the removed closure-parameter syntax; bind values through its parameters list.",
                source: closure
            ))
            return nil
        }
        let actionScope = sourceScope.extending(bindings: parameterReferences)
        do {
            let body = try decodeActionFromClosure(closure, scope: actionScope,
                context: "Parameterized action '\(actionName)'")
            return .init(name: actionName, body: body, bindings: bindings)
        } catch {
            components.diagnostics.append(error)
            return nil
        }
    }

    func typedUpdateExpression(in expression: ExprSyntax) -> ExprSyntax? {
        if let call = expression.as(FunctionCallExprSyntax.self) {
            if call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName == "updating" {
                return expression
            }
            for argument in call.arguments {
                if let update = typedUpdateExpression(in: argument.expression) {
                    return update
                }
            }
            if let closure = call.trailingClosure {
                for statement in closure.statements {
                    guard case .expr(let nested) = statement.item else { continue }
                    if let update = typedUpdateExpression(in: nested) {
                        return update
                    }
                }
            }
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            return typedUpdateExpression(in: infix.leftOperand)
                ?? typedUpdateExpression(in: infix.rightOperand)
        }
        if let sequence = expression.as(SequenceExprSyntax.self) {
            for element in sequence.elements {
                if let update = typedUpdateExpression(in: ExprSyntax(element)) {
                    return update
                }
            }
        }
        if let tuple = expression.as(TupleExprSyntax.self) {
            for element in tuple.elements {
                if let update = typedUpdateExpression(in: element.expression) {
                    return update
                }
            }
        }
        return nil
    }

    func actionParameter(
        _ expression: ExprSyntax,
        context: String,
        position: Int,
        diagnostics: inout [SourceParseDiagnostic]
    ) -> ActionBinding? {
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let binding = specBindings.parameters[reference.baseName.sourceIdentifierName] {
            return binding
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              compilerGrammarName(in: call.calledExpression) == "ActionParameter"
        else {
            diagnostics.append(.init(
                message: "\(context) parameter #\(position) requires an ActionParameter descriptor.",
                source: expression
            ))
            return nil
        }
        guard let name = extractStringArg(call, index: 0), !name.isEmpty else {
            diagnostics.append(.init(
                message: "\(context) parameter #\(position) requires a non-empty name.",
                source: call
            ))
            return nil
        }
        guard let valuesExpression = call.arguments.first(where: { $0.label?.text == "values" })?.expression else {
            diagnostics.append(.init(
                message: "\(context) parameter '\(name)' requires an explicitly written finite values array.",
                source: call
            ))
            return nil
        }
        guard let values = finiteDomain(valuesExpression) else {
            diagnostics.append(.init(
                message: "\(context) parameter '\(name)' requires an explicitly written finite values array.",
                source: valuesExpression
            ))
            return nil
        }
        guard !values.isEmpty else {
            diagnostics.append(.init(
                message: "\(context) parameter '\(name)' requires a non-empty finite values array.",
                source: valuesExpression
            ))
            return nil
        }
        guard Set(values).count == values.count else {
            diagnostics.append(.init(
                message: "\(context) parameter '\(name)' has duplicate finite-domain values.",
                source: valuesExpression
            ))
            return nil
        }
        return ActionBinding(
            name: name,
            values: values,
            generatedSwiftType: actionParameterSwiftType(valuesExpression)
        )
    }

    private func actionParameterSwiftType(_ expression: ExprSyntax) -> String? {
        if let member = expression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.sourceIdentifierName == "finiteValues",
           let base = member.base {
            return terminalTypeName(in: base)
        }
        guard let array = expression.as(ArrayExprSyntax.self),
              let first = array.elements.first?.expression
        else { return nil }
        return initialValueTypeName(from: first)
    }

    func closureParameterNames(in closure: ClosureExprSyntax) -> [String] {
        ModelSpecificationSyntax.parameterNames(in: closure)
    }

    func finiteDomain(_ expression: ExprSyntax) -> [TLAValue]? {
        if let array = expression.as(ArrayExprSyntax.self) {
            let values = array.elements.compactMap { element -> TLAValue? in
                guard case .value(let value)? = decodeStateExpr(element.expression) else { return nil }
                return value
            }
            return values.count == array.elements.count ? values : nil
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "finiteValues",
              let type = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
        else { return nil }
        return enumDefinition(named: type)?.finiteValues
    }

    private func parseDeclaredProperty(
        _ call: FunctionCallExprSyntax, binding: String? = nil, into components: inout TLASpec
    ) -> (any ModelProperty)? {
        do {
            _ = try declarationDisplayLabel(call, kind: "property")
            guard let property = try completedProperty(call, binding: binding, scope: sourceScope, atSpecRoot: true) else {
                components.diagnostics.append(.init(message: "Supply the property condition in its declaration. Use a name literal or an immutable binding.", source: call))
                return nil
            }
            return property
        } catch {
            components.diagnostics.append(error)
            return nil
        }
    }

    func parseFairnessProfile(_ call: FunctionCallExprSyntax, named name: String,
                              into components: inout TLASpec) -> FairnessProfileDecl? {
        guard call.arguments.count == 1,
              let argument = call.arguments.first, argument.label?.text == "excluding",
              let labels = argument.expression.as(ArrayExprSyntax.self) else {
            components.diagnostics.append(.init(message: "A fairness profile requires excluding: [Step.label].", source: call))
            return nil
        }
        var excluded: [AlgorithmLabelModel] = []
        for element in labels.elements {
            guard let label = registeredStringEnumCase(element.expression) else {
                components.diagnostics.append(.init(
                    message: "Fairness exclusions require qualified cases of a registered String-backed step enum.", source: element))
                return nil
            }
            excluded.append(.init(name: label))
        }
        return .init(name: name, excludedLabels: excluded)
    }
    func registerProperty(_ property: any ModelProperty, into components: inout TLASpec) {
        if let property = property as? InvDecl {
            components.invariants.append(.init(name: property.name, body: property.body, reference: property.reference))
        } else if let property = property as? ReachableDecl {
            components.reachabilityProperties.append(.init(name: property.name, body: property.body, reference: property.reference))
        } else if let property = property as? TemporalDecl {
            components.temporalProperties.append(.init(name: property.name, expr: property.expr, bindings: property.bindings, reference: property.reference))
        } else if let property = property as? RefinementDecl {
            components.refinements.append(property)
        } else if let property = property as? any GeneratedModelRefinementSource {
            components.generatedRefinements.append(property)
        }
    }

    func parseInvariantBody(
        _ closure: ClosureExprSyntax,
        named name: String
    ) throws(SourceParseDiagnostic) -> StateExpr {
        try parsePredicateBody(closure.statements, named: name, kind: "Invariant", source: Syntax(closure))
    }

    /// The conjunction of a predicate's expressions, after its local `let`s. A `return` gives the last one.
    func parsePredicateBody(
        _ statements: CodeBlockItemListSyntax, named name: String, kind: String, source: Syntax,
        scope: TypedFacadeScope? = nil
    ) throws(SourceParseDiagnostic) -> StateExpr {
        func unsupported(_ source: some SyntaxProtocol) -> SourceParseDiagnostic {
            .init(message: "\(kind) '\(name)' contains an unsupported \(kind.lowercased()) expression.", source: source)
        }
        var expressions: [StateExpr] = []
        var scope = scope ?? sourceScope
        for statement in statements {
            if let returned = statement.item.as(ReturnStmtSyntax.self)?.expression {
                guard let parsed = decodeTypedFacadeValue(returned, scope: scope) else { throw unsupported(returned) }
                expressions.append(parsed)
                continue
            }
            switch statement.item {
            case .decl(let declaration):
                guard let binding = typedLocalBinding(declaration, scope: scope) else {
                    throw unsupported(declaration)
                }
                scope = scope.extending(binding: binding.name, to: binding.value, shape: binding.shape)
            case .expr(let expression):
                guard let parsed = decodeTypedFacadeValue(expression, scope: scope) else {
                    throw unsupported(expression)
                }
                expressions.append(parsed)
            default:
                throw unsupported(statement.item)
            }
        }
        guard let first = expressions.first else { throw unsupported(source) }
        return expressions.dropFirst().reduce(first, StateExpr.and)
    }

    static func collectionPredicateParameter(in closure: ClosureExprSyntax) -> String? {
        guard let parameters = closure.signature?.parameterClause else { return "$0" }
        switch parameters {
        case .simpleInput(let list):
            guard list.count == 1 else { return nil }
            return list.first?.name.sourceIdentifierName
        case .parameterClause(let clause):
            guard clause.parameters.count == 1, let parameter = clause.parameters.first else { return nil }
            return parameter.secondName?.sourceIdentifierName ?? parameter.firstName.sourceIdentifierName
        }
    }

}

package let completePropertyConstructors: Set<String> = [
    "Invariant", "Reachable", "Always", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Temporal"
]

/// Expand completed top-level declarations into result-builder components. Keep the original
/// binding token for diagnostics and lexical receipts. A `let` binding of a declaration registers it.
package func specBuilderItems(in closure: ClosureExprSyntax, algorithm: Bool = false) -> [(syntax: CodeBlockItemSyntax, binding: TokenSyntax?)] {
    let explicit = Set(closure.statements.compactMap { item -> String? in
        item.item.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
    })
    var items: [(CodeBlockItemSyntax, TokenSyntax?)] = []
    for item in closure.statements {
        items.append((item, nil))
        for identifier in registeringBindings(in: item, algorithm: algorithm)
            where !explicit.contains(identifier.sourceIdentifierName) {
            let reference = DeclReferenceExprSyntax(baseName: identifier.trimmed)
            items.append((CodeBlockItemSyntax(leadingTrivia: .newline, item: .expr(ExprSyntax(reference)),
                trailingTrivia: .newline), identifier))
        }
    }
    return items
}

/// Bare references that repeat the registration a `let` binding already made in the same builder.
package func redundantRegistrations(in closure: ClosureExprSyntax, algorithm: Bool = false) -> [CodeBlockItemSyntax] {
    var registered: Set<String> = []
    var redundant: [CodeBlockItemSyntax] = []
    for item in closure.statements {
        registered.formUnion(registeringBindings(in: item, algorithm: algorithm).map(\.sourceIdentifierName))
        if let reference = item.item.as(DeclReferenceExprSyntax.self),
           registered.contains(reference.baseName.sourceIdentifierName) {
            redundant.append(item)
        }
    }
    return redundant
}
private func registeringBindings(in item: CodeBlockItemSyntax, algorithm: Bool) -> [TokenSyntax] {
    guard let declaration = item.item.as(VariableDeclSyntax.self), declaration.bindingSpecifier.text == "let" else { return [] }
    let parser = ParserSession()
    return declaration.bindings.compactMap { binding in
        guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) else { return nil }
        if algorithm, !parser.isCompletePropertyDeclaration(call) && parser.validationRoot(call) == nil { return nil }
        switch parser.compilerGrammarName(in: call.calledExpression) {
        case "Do", "Algorithm", "Refinement", "Instance", "FairnessProfile", "Symmetry", "Expect": return identifier
        case _ where parser.isCompletePropertyDeclaration(call): return identifier
        default: return parser.validationRoot(call) != nil ? identifier : nil
        }
    }
}

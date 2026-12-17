import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax

struct AlgorithmMacroDefinition: Sendable {
    let parameters: [String]
    let formalNames: [String]
    let statements: [AlgorithmStatementModel]
    let assignmentParameters: Set<String>
}

private enum AlgorithmSourceConstruct: Equatable {
    case formalDefinition
    case macro
    case scopedLocal(scope: String)
    case procedure
    case each
    case fixedProcess
    case doStep
    case whileStep
    case loopStep
    case invariant
    case reachable
    case leadsTo
    case eventually
    case always
    case alwaysEventually
    case eventuallyAlways
    case fairness
    case assume
    case stateConstraint
    case actionConstraint
    case choiceArm
    case whenCondition
    case assert
    case assign
    case goto
    case call
    case `return`
    case stop
    case skip
    case ifElse
    case either
    case choose
    case with
    case letBinding

    var invalidPlacement: InvalidAlgorithmComponent? {
        switch self {
        case .fairness: .genericFairness
        case .assume: .assumption
        default: nil
        }
    }

    // A collection update assigns the corresponding expression to the same location.
    static let collectionUpdateExpressions = [
        "append": "appending", "insert": "inserting", "remove": "removing", "formUnion": "union",
        "updateValue": "updatingValue", "removeValue": "removingValue"
    ]

    init?(_ expression: ExprSyntax) {
        if let reference = Self.reference(in: expression) {
            self.init(reference)
            return
        }
        guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
        let name = member.declName.baseName.sourceIdentifierName
        if name == "ElseIf", member.base?.is(FunctionCallExprSyntax.self) == true {
            self = .ifElse
            return
        }
        if member.declName.argumentNames == nil, member.base != nil,
           name == "set" || name == "swapAt" || Self.collectionUpdateExpressions[name] != nil {
            self = .assign
            return
        }
        guard let scope = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else { return nil }
        switch member.declName.baseName.sourceIdentifierName {
        case "localVar": self = .scopedLocal(scope: scope)
        default: return nil
        }
    }

    static func referenceName(in expression: ExprSyntax) -> String? {
        reference(in: expression)?.baseName.sourceIdentifierName
    }

    func isLocal(in scope: String?) -> Bool {
        switch self {
        case .scopedLocal(let owner): owner == scope
        default: false
        }
    }

    private init?(_ reference: DeclReferenceExprSyntax) {
        switch reference.baseName.sourceIdentifierName {
        case "FormalDefinition": self = .formalDefinition
        case "Macro": self = .macro
        case "Procedure": self = .procedure
        case "Each": self = .each
        case "Process": self = .fixedProcess
        case "Do": self = .doStep
        case "While": self = .whileStep
        case "Loop": self = .loopStep
        case "Invariant": self = .invariant
        case "Reachable": self = .reachable
        case "LeadsTo": self = .leadsTo
        case "Eventually": self = .eventually
        case "Always": self = .always
        case "AlwaysEventually": self = .alwaysEventually
        case "EventuallyAlways": self = .eventuallyAlways
        case "WeakFairness", "StrongFairness", "WeakFairnessNext", "StrongFairnessNext":
            self = .fairness
        case "Assume": self = .assume
        case "StateConstraint": self = .stateConstraint
        case "ActionConstraint": self = .actionConstraint
        case "When": self = .choiceArm
        case "Guard": self = .whenCondition
        case "Assert": self = .assert
        case "Assign": self = .assign
        case "Goto": self = .goto
        case "Call": self = .call
        case "Return": self = .return
        case "Stop": self = .stop
        case "Skip": self = .skip
        case "If": self = .ifElse
        case "Either": self = .either
        case "Choose": self = .choose
        case "With": self = .with
        case "Let": self = .letBinding
        default: return nil
        }
    }

    private static func reference(in expression: ExprSyntax) -> DeclReferenceExprSyntax? {
        expression.as(DeclReferenceExprSyntax.self)
            ?? expression.as(GenericSpecializationExprSyntax.self)?
                .expression.as(DeclReferenceExprSyntax.self)
    }
}

extension ParserSession {
    private func unsupportedAlgorithmSourceDiagnostic<Node: SyntaxProtocol>(
        named sourceName: String,
        source: Node
    ) -> SourceParseDiagnostic {
        let sourceText = source.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let structModel = authoredState.namesFieldsBare
        let construct = structModel ? "model statement" : "Algorithm declaration"
        return .init(
            code: .unsupportedLanguageConstruct,
            message: "\(structModel ? "Model statement" : "Algorithm declaration") '\(sourceName)' is not supported.",
            source: sourceText,
            sourcePath: [structModel ? "turn" : "Algorithm", sourceName],
            sourceSpan: .init(
                location: .utf8Offset(source.positionAfterSkippingLeadingTrivia.utf8Offset),
                utf8Length: sourceText.utf8.count
            ),
            expected: "a supported \(construct)",
            actual: "unknown \(construct) '\(sourceName)'",
            nextSafeAction: structModel
                ? "Write the turn using supported Swift statements or move shared calculations into a pure helper method."
                : "Use a declaration supported by Algorithm."
        )
    }

    private func unsupportedAlgorithmSourceDiagnostic<Node: SyntaxProtocol>(
        in expression: ExprSyntax,
        source: Node
    ) -> SourceParseDiagnostic? {
        guard let sourceName = AlgorithmSourceConstruct.referenceName(in: expression) else { return nil }
        return unsupportedAlgorithmSourceDiagnostic(named: sourceName, source: source)
    }

    private func recordAlgorithmSourceDiagnostic<Node: SyntaxProtocol>(
        named sourceName: String,
        source: Node
    ) {
        if algorithmSourceDiagnostic == nil {
            algorithmSourceDiagnostic = unsupportedAlgorithmSourceDiagnostic(
                named: sourceName,
                source: source
            )
        }
    }

    private func recordInvalidAlgorithmPlacement<Node: SyntaxProtocol>(
        _ component: InvalidAlgorithmComponent,
        named sourceName: String,
        source: Node
    ) {
        guard algorithmSourceDiagnostic == nil else { return }
        let sourceText = source.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let structModel = authoredState.namesFieldsBare
        let attribute = component == .assumption ? "@Assumption" : "@Fairness"
        algorithmSourceDiagnostic = .init(
            code: .invalidLanguagePlacement,
            message: structModel ? "'\(sourceName)' is not a statement in a model turn."
                : "Algorithm declaration '\(sourceName)' is not valid in this position.",
            source: sourceText,
            sourcePath: [structModel ? "turn" : "Algorithm", sourceName],
            sourceSpan: .init(
                location: .utf8Offset(source.positionAfterSkippingLeadingTrivia.utf8Offset),
                utf8Length: sourceText.utf8.count
            ),
            expected: structModel ? "a \(attribute) declaration on the model struct" : component.expectedPlacement,
            actual: structModel ? "a call inside a model turn" : component.actualPlacement,
            nextSafeAction: structModel
                ? "Declare the rule on the model struct using \(attribute)."
                : component.nextSafeAction
        )
    }

    func parseIndependentStep(_ call: FunctionCallExprSyntax, into components: inout TLASpec) -> AtomicStep? {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        if call.arguments.contains(where: { $0.label?.text == "over" }) {
            return parseParameterizedIndependentStep(call, into: &components)
        }
        guard call.arguments.first?.label == nil, call.additionalTrailingClosures.isEmpty,
              case .step(let model)? = parseEachComponent(call, construct: .doStep,
                macros: specBindings.statementMacros, scope: sourceScope) else {
            components.diagnostics.append(algorithmSourceDiagnostic ?? .init(
                message: algorithmParseFailure ?? "Do requires a typed label, an optional when guard, and an atomic body.",
                source: call))
            return nil
        }
        let step = AtomicStep(model: model)
        do {
            try step.requireIndependentStep()
            return step
        } catch {
            components.diagnostics.append(.init(message: String(describing: error), source: call))
            return nil
        }
    }

    private func parseParameterizedIndependentStep(_ call: FunctionCallExprSyntax, into components: inout TLASpec) -> AtomicStep? {
        let arguments = Array(call.arguments)
        guard (2...4).contains(arguments.count), arguments[0].label == nil,
              arguments[1].label?.text == "over",
              arguments.dropFirst(2).allSatisfy({ $0.label == nil }),
              call.additionalTrailingClosures.isEmpty,
              let label = algorithmLabel(arguments[0].expression),
              let closure = call.trailingClosure else {
            components.diagnostics.append(.init(
                message: "Parameterized Do requires a typed label and one through three domains after over:.", source: call))
            return nil
        }
        let names = closureParameterNames(in: closure)
        guard names.count == arguments.count - 1, Set(names).count == names.count,
              names.allSatisfy({ !$0.isEmpty && $0 != "_" }) else {
            components.diagnostics.append(.init(
                message: "Name each Do argument once in its closure, with one name per domain.", source: closure))
            return nil
        }
        var bindings: [ActionBinding] = []
        var bodyScope = sourceScope
        for (name, argument) in zip(names, arguments.dropFirst()) {
            guard case .set(let element)? = typedFacadeValueType(argument.expression, scope: sourceScope),
                  element.resolved,
                  let domain = decodeTypedFacadeValue(argument.expression, scope: sourceScope) else {
                components.diagnostics.append(.init(
                    message: "Do requires a typed finite set with a resolved element type for each domain.", source: argument))
                return nil
            }
            bindings.append(.init(name: name, domain: domain, generatedSwiftType: element.swiftType))
            bodyScope = bodyScope.extending(binding: name, to: .variable(name), shape: element)
        }
        guard let statements = parseAlgorithmStatements(closure.statements,
            macros: specBindings.statementMacros, scope: bodyScope) else {
            components.diagnostics.append(algorithmSourceDiagnostic ?? .init(
                message: algorithmParseFailure ?? "Do requires a supported atomic body.", source: closure))
            return nil
        }
        let step = AtomicStep(model: .init(label: .init(name: label), statements: statements), bindings: bindings)
        do {
            try step.requireIndependentStep()
            recordActionDeclaration(label: label, at: call)
            return step
        } catch {
            components.diagnostics.append(.init(message: String(describing: error), source: call))
            return nil
        }
    }

    package static func inlineAlgorithmName(_ call: FunctionCallExprSyntax) -> String? {
        guard let first = call.arguments.first, first.label == nil,
              let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !name.isEmpty, call.arguments.dropFirst().allSatisfy({ $0.label != nil }) else { return nil }
        return name
    }

    /// Parses the bounded PlusCal-shaped authoring layer into an `AlgorithmModel`.
    func parseAlgorithm(
        _ call: FunctionCallExprSyntax,
        into components: inout TLASpec,
        boundName: String? = nil
    ) -> (algorithm: Algorithm, copyEvents: [DirectCopyParserSyntax.Event]?)? {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        guard let name = boundName ?? Self.inlineAlgorithmName(call),
              boundName == nil || call.arguments.allSatisfy({ $0.label != nil }),
              !call.arguments.contains(where: { $0.label?.text == "_name" }),
              let closure = ModelSpecificationSyntax.algorithmBody(call)
        else {
            components.diagnostics.append(.init(
                message: "Algorithm requires an immutable let binding or an inline literal name, and a builder body.",
                source: call
            ))
            return nil
        }
        let displayLabel: String?
        do {
            displayLabel = try declarationDisplayLabel(call, kind: "algorithm")
        } catch {
            components.diagnostics.append(error)
            return nil
        }
        let fairness: SequentialAlgorithmFairness
        if let expression = call.arguments.first(where: { $0.label?.text == "fairness" })?.expression {
            guard let access = expression.as(MemberAccessExprSyntax.self) else {
                components.diagnostics.append(.init(
                    message: "Algorithm fairness must be .none or .weak.",
                    source: expression
                ))
                return nil
            }
            switch access.declName.baseName.sourceIdentifierName {
            case "none": fairness = .none
            case "weak": fairness = .weak
            default:
                components.diagnostics.append(.init(
                    message: "Algorithm fairness must be .none or .weak.",
                    source: expression
                ))
                return nil
            }
        } else {
            fairness = .none
        }

        var algorithmComponents: [AlgorithmComponentModel] = []
        var copyEvents: [DirectCopyParserSyntax.Event]? = closure.signature?.capture == nil
            ? authoredStateFields.filter { $0.type == .int }.map { .shared(binding: $0.field.identifier, explicit: nil) }
            : nil
        func recordCopyEvent(_ event: DirectCopyParserSyntax.Event?) {
            guard let event else { copyEvents = nil; return }
            copyEvents?.append(event)
        }
        var macros = specBindings.statementMacros
        var localMacroNames: Set<String> = []
        let outerConstants = constants
        let outerPropertyBindings = specBindings.properties
        let outerValidations = specBindings.validations
        specBindings.validations = [:]
        defer {
            specBindings.properties = outerPropertyBindings
            specBindings.validations = outerValidations
        }
        let outerSourceScope = sourceScope
        let outerAllowsUnboundNames = allowsUnboundValueNames
        allowsUnboundValueNames = false
        defer {
            sourceScope = outerSourceScope
            allowsUnboundValueNames = outerAllowsUnboundNames
            constants = outerConstants
        }
        var localProperties: [String: any ModelProperty] = [:]
        for (statement, _) in specBuilderItems(in: closure, algorithm: true) {
            if parseScopedValidationBinding(statement, into: &components) {
                recordCopyEvent(nil)
                continue
            }
            if case .decl(let declaration) = statement.item, let variable = declaration.as(VariableDeclSyntax.self),
               variable.bindings.count == 1, let binding = variable.bindings.first,
               let local = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
               let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), isCompletePropertyDeclaration(call) {
                guard variable.bindingSpecifier.text == "let", localProperties[local] == nil,
                      let property = try? completedProperty(call, binding: local, scope: sourceScope) else {
                    components.diagnostics.append(.init(message: "A property requires a unique immutable binding and a complete condition.", source: binding))
                    return nil
                }
                localProperties[local] = property
                specBindings.properties[local] = property
                continue
            }
            if case .expr(let expression) = statement.item,
               let reference = expression.as(DeclReferenceExprSyntax.self),
               let property = localProperties[reference.baseName.sourceIdentifierName],
               let component = algorithmProperty(property) {
                algorithmComponents.append(component)
                recordCopyEvent(nil)
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let macro = parseAlgorithmMacroDeclaration(variable, scope: sourceScope, macros: macros) {
                let name = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName ?? ""
                guard localMacroNames.insert(name).inserted else {
                    components.diagnostics.append(.init(message: "Algorithm macro '\(name)' is declared more than once.", source: statement))
                    return nil
                }
                macros[name] = macro
                recordCopyEvent(nil)
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let value = parseAlgorithmLexicalValue(variable, scope: sourceScope) {
                recordCopyEvent(value.copySyntax)
                sourceScope = sourceScope.extending(binding: value.name,
                    to: value.value,
                    shape: value.shape)
                continue
            }
            if let diagnostic = algorithmSourceDiagnostic {
                components.diagnostics.append(diagnostic)
                return nil
            }
            guard case .expr(let expression) = statement.item else {
                let detail = algorithmParseFailure.map { " \($0)" } ?? ""
                components.diagnostics.append(.init(
                    message: "Unsupported Algorithm declaration '\(statement.description.trimmingCharacters(in: .whitespacesAndNewlines))'. "
                        + "Declare shared fields in State. Algorithm supports Macro, Procedure, Each, Do, While, Loop, and properties.\(detail)",
                    source: statement
                ))
                return nil
            }
            guard let call = expression.as(FunctionCallExprSyntax.self) else {
                if let diagnostic = unsupportedAlgorithmSourceDiagnostic(in: expression, source: expression) {
                    components.diagnostics.append(diagnostic)
                    return nil
                }
                let detail = algorithmParseFailure.map { " \($0)" } ?? ""
                components.diagnostics.append(.init(
                    message: "Unsupported Algorithm declaration '\(expression.description.trimmingCharacters(in: .whitespacesAndNewlines))'. "
                        + "Declare shared fields in State. Algorithm supports Macro, Procedure, Each, Do, While, Loop, and properties.\(detail)",
                    source: expression
                ))
                return nil
            }
            if parseValidation(call, into: &components) {
                recordCopyEvent(nil)
                continue
            }
            if compilerGrammarName(in: call.calledExpression) == "InitialStates" {
                parseBuilderCall(call, into: &components)
                recordCopyEvent(nil)
                continue
            }
            if let property = try? completedProperty(call, scope: sourceScope), let component = algorithmProperty(property) {
                algorithmComponents.append(component)
                recordCopyEvent(nil)
                continue
            }
            if let failure = algorithmParseFailure {
                components.diagnostics.append(.init(message: failure, source: call))
                return nil
            }
            guard let construct = AlgorithmSourceConstruct(call.calledExpression) else {
                if let diagnostic = unsupportedAlgorithmSourceDiagnostic(
                    in: call.calledExpression, source: call
                ) {
                    components.diagnostics.append(diagnostic)
                    return nil
                }
                let detail = algorithmParseFailure.map { " \($0)" } ?? ""
                components.diagnostics.append(.init(
                    message: "Unsupported Algorithm declaration '\(expression.description.trimmingCharacters(in: .whitespacesAndNewlines))'. "
                        + "Declare shared fields in State. Algorithm supports Macro, Procedure, Each, Do, While, Loop, and properties.\(detail)",
                    source: expression
                ))
                return nil
            }
            if case .formalDefinition = construct {
                guard let definition = decodeFormalDefinition(call) else {
                    algorithmParseFailure = algorithmParseFailure
                        ?? "FormalDefinition could not decode its typed parameters or formal body."
                    let detail = algorithmParseFailure.map { " \($0)" } ?? ""
                    components.diagnostics.append(.init(
                        message: "Unsupported Algorithm declaration '\(expression.description.trimmingCharacters(in: .whitespacesAndNewlines))'. "
                            + "Declare shared fields in State. Algorithm supports Macro, Procedure, Each, Do, While, Loop, and properties.\(detail)",
                        source: expression
                    ))
                    return nil
                }
                algorithmComponents.append(.formalOperator(definition))
                recordCopyEvent(nil)
                continue
            }
            var copyStep: DirectCopyParserSyntax.Event?
            let observeStep: ((DirectCopyParserSyntax.Event) -> Void)? = copyEvents == nil ? nil : { copyStep = $0 }
            guard let component = parseAlgorithmComponent(
                call,
                construct: construct,
                macros: macros,
                scope: sourceScope,
                specification: &components,
                observeCopyStep: observeStep
            ) else {
                if let diagnostic = algorithmSourceDiagnostic {
                    components.diagnostics.append(diagnostic)
                    return nil
                }
                let detail = algorithmParseFailure.map { " \($0)" } ?? ""
                components.diagnostics.append(.init(
                    message: "Unsupported Algorithm declaration '\(expression.description.trimmingCharacters(in: .whitespacesAndNewlines))'. "
                        + "Declare shared fields in State. Algorithm supports Macro, Procedure, Each, Do, While, Loop, and properties.\(detail)",
                    source: expression
                ))
                return nil
            }
            if case .procedure(let procedure) = component,
               algorithmComponents.contains(where: {
                   if case .procedure(let earlier) = $0 { return earlier.name == procedure.name }
                   return false
               }) {
                components.diagnostics.append(.init(
                    message: "Procedure '\(procedure.name)' is declared more than once in Algorithm '\(name)'.",
                    source: call
                ))
                return nil
            }
            algorithmComponents.append(component)
            recordCopyEvent(copyStep)
        }

        let model = AlgorithmModel(name: name, displayLabel: displayLabel,
            sequentialFairness: fairness, components: algorithmComponents)
        let diagnostics = AlgorithmValidator.validate(model)
        guard diagnostics.isEmpty else {
            components.diagnostics.append(.init(
                message: "Invalid Algorithm '\(name)': \(diagnostics.map(\.description).joined(separator: "; "))",
                source: call
            ))
            return nil
        }

        return (Algorithm(model: model), copyEvents)
    }

    private func parseAlgorithmComponent(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        macros: [String: AlgorithmMacroDefinition],
        scope: TypedFacadeScope,
        specification: inout TLASpec,
        observeCopyStep: ((DirectCopyParserSyntax.Event) -> Void)?
    ) -> AlgorithmComponentModel? {
        if isMissingPropertyCondition(call) {
            algorithmParseFailure = "Supply the property condition in its declaration."
            return nil
        }
        switch construct {
        case .scopedLocal:
            algorithmParseFailure = "A state handle must be an immutable named let binding. Use Assign to update its value."
            return nil
        case .procedure:
            return parseProcedure(call, macros: macros, scope: scope)
        case .each, .fixedProcess:
            let component = parseProcess(call, fixed: construct == .fixedProcess, macros: macros, scope: scope, specification: &specification)
            if component == nil, algorithmParseFailure == nil {
                algorithmParseFailure = "Each requires a finite enum domain and a decodable process body."
            }
            return component
        case .doStep, .whileStep, .loopStep:
            return parseEachComponent(
                call,
                construct: construct,
                macros: macros,
                scope: scope,
                observeCopyStep: observeCopyStep
            )
        case .invariant, .reachable:
            guard let predicate = parseAlgorithmStateProperty(call, scope: scope,
                reachability: construct == .reachable) else { return nil }
            return construct == .reachable ? .reachable(predicate) : .invariant(predicate)
        case .leadsTo, .eventually, .always, .alwaysEventually, .eventuallyAlways:
            guard let temporal = parseAlgorithmTemporal(call, construct: construct, scope: scope) else { return nil }
            return .temporal(temporal)
        case .fairness, .assume:
            guard let invalidPlacement = construct.invalidPlacement else { return nil }
            return .invalidPlacement(invalidPlacement)
        case .stateConstraint:
            guard let argument = call.arguments.first,
                  let condition = decodeAlgorithmStateExpression(argument.expression, scope: scope)
            else { return nil }
            return .stateConstraint(.init(condition,
                sourceOffset: call.positionAfterSkippingLeadingTrivia.utf8Offset))
        case .actionConstraint:
            guard let predicate = parseAlgorithmActionConstraint(call, scope: scope) else { return nil }
            return .actionConstraint(predicate)
        default:
            return nil
        }
    }

    private func parseProcedure(
        _ call: FunctionCallExprSyntax,
        macros: [String: AlgorithmMacroDefinition],
        scope: TypedFacadeScope
    ) -> AlgorithmComponentModel? {
        guard let name = procedureName(call.arguments.first?.expression, construct: "Procedure"),
              let closure = ModelSpecificationSyntax.algorithmBody(call) else {
            if algorithmParseFailure == nil {
                algorithmParseFailure = "Procedure requires a name and a builder body."
            }
            return nil
        }
        let bindings = closureParameterNames(in: closure)
        let parameterArguments = call.arguments.dropFirst().filter { $0.label?.text != "scoped" }
        guard parameterArguments.count <= 4 else {
            algorithmParseFailure = "Procedure '\(name)' has arity \(parameterArguments.count); SwiftTLA supports 0 through 4 typed parameters. Use a Record parameter or add a typed overload."
            return nil
        }
        let parameterTypes = parameterArguments.compactMap { procedureParameterType($0.expression) }
        guard parameterTypes.count == parameterArguments.count else {
            algorithmParseFailure = "Procedure '\(name)' parameter types could not be decoded. Expected metatype arguments such as Int.self."
            return nil
        }
        let declarationScope = bindings.count == parameterTypes.count + 1 ? bindings.last : nil
        let parameterBindings = declarationScope == nil ? bindings : Array(bindings.dropLast())
        guard parameterBindings.count == parameterTypes.count else {
            algorithmParseFailure = "Procedure '\(name)' expected \(parameterTypes.count) typed parameter binding(s), found \(parameterBindings.count)."
            return nil
        }
        let parameters = parameterTypes.enumerated().map { index, type in
            AlgorithmProcedureParameterModel(root: AlgorithmProcedureParameterModel.rootName(at: index),
                initial: type.defaultValue, swiftTypeName: type.renderedName)
        }
        var procedureScope = scope.extending(bindings: parameterBindings.enumerated().map { index, sourceName in
            (sourceName: sourceName, value: .variable(parameters[index].root))
        })
        var components: [AlgorithmComponentModel] = []
        for item in closure.statements {
            if case .decl(let declaration) = item.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let parsedVariable = parseLocalVariable(
                    variable,
                    scope: procedureScope,
                    declarationScope: declarationScope
               ),
               case .local(let local) = parsedVariable.component {
                components.append(parsedVariable.component)
                procedureScope = procedureScope.extending(binding: parsedVariable.sourceName,
                    to: .variable(local.root),
                    shape: parsedVariable.shape)
                continue
            }
            guard case .expr(let expression) = item.item,
                  let call = expression.as(FunctionCallExprSyntax.self)
            else {
                algorithmParseFailure = "Procedure '\(name)' accepts LocalVar declarations and Do, While, or Loop blocks."
                return nil
            }
            guard let construct = AlgorithmSourceConstruct(call.calledExpression) else {
                guard let sourceName = AlgorithmSourceConstruct.referenceName(in: call.calledExpression) else {
                    return nil
                }
                recordAlgorithmSourceDiagnostic(named: sourceName, source: call)
                algorithmParseFailure = "Procedure '\(name)' accepts LocalVar declarations and Do, While, or Loop blocks."
                return nil
            }
            if let invalidPlacement = construct.invalidPlacement {
                components.append(.invalidPlacement(invalidPlacement))
                continue
            }
            guard let component = parseEachComponent(
                    call,
                    construct: construct,
                    macros: macros,
                    scope: procedureScope,
                    actionOwner: name
                  ),
                  case .step = component
            else {
                if algorithmParseFailure == nil {
                    algorithmParseFailure = "Procedure '\(name)' accepts LocalVar declarations and Do, While, or Loop blocks."
                }
                return nil
            }
            components.append(component)
        }
        return .procedure(.init(name: name, parameters: parameters, components: components))
    }

    private struct ProcedureParameterType {
        let renderedName: String
        let defaultValue: StateExpr
    }

    private func procedureParameterType(_ expression: ExprSyntax) -> ProcedureParameterType? {
        guard let metatype = expression.as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.sourceIdentifierName == "self",
              let type = metatype.base,
              let terminalName = terminalTypeName(in: type)
        else { return nil }
        return .init(renderedName: terminalName, defaultValue: Self.procedureParameterInitialValue(terminalName))
    }

    static func procedureParameterInitialValue(_ type: String) -> StateExpr {
        switch type {
        case "Int": .value(.int(0))
        case "Bool": .value(.bool(false))
        case "String": .value(.string(""))
        default: .value(.constant("default_\(type)"))
        }
    }

    private func parseAlgorithmTemporal(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        scope: TypedFacadeScope
    ) -> NamedTemporal? {
        guard let name = extractStringArg(call, index: 0) else { return nil }
        let arguments = Array(call.arguments).map(\.expression)
        let expression: TemporalCondition<StateExpr>?
        switch construct {
        case .leadsTo:
            guard arguments.count == 3,
                  let from = decodeTypedFacadeValue(arguments[1], scope: scope),
                  let to = decodeTypedFacadeValue(arguments[2], scope: scope)
            else { return nil }
            expression = .leadsTo(from, to)
        case .eventually:
            expression = arguments.count == 2 ? decodeTypedFacadeValue(arguments[1], scope: scope).map(TemporalCondition<StateExpr>.eventually) : nil
        case .always:
            expression = arguments.count == 2 ? decodeTypedFacadeValue(arguments[1], scope: scope).map(TemporalCondition<StateExpr>.always) : nil
        case .alwaysEventually:
            expression = arguments.count == 2 ? decodeTypedFacadeValue(arguments[1], scope: scope).map(TemporalCondition<StateExpr>.alwaysEventually) : nil
        case .eventuallyAlways:
            expression = arguments.count == 2 ? decodeTypedFacadeValue(arguments[1], scope: scope).map(TemporalCondition<StateExpr>.eventuallyAlways) : nil
        default:
            return nil
        }
        guard let expression else { return nil }
        recordTemporalDeclaration(named: name, at: call)
        return .init(name: name, expr: expression)
    }

    func isCompletePropertyDeclaration(_ call: FunctionCallExprSyntax) -> Bool {
        guard let kind = compilerGrammarName(in: call.calledExpression), completePropertyConstructors.contains(kind)
        else { return false }
        if kind == "Invariant" || kind == "Reachable" { return call.trailingClosure != nil }
        return !isMissingPropertyCondition(call)
    }

    func completedProperty(
        _ call: FunctionCallExprSyntax, binding: String? = nil, scope: TypedFacadeScope, atSpecRoot: Bool = false
    ) throws(SourceParseDiagnostic) -> (any ModelProperty)? {
        guard let kind = compilerGrammarName(in: call.calledExpression),
              completePropertyConstructors.contains(kind), !isMissingPropertyCondition(call),
              call.additionalTrailingClosures.isEmpty else { return nil }
        var arguments = Array(call.arguments)
        let explicit = arguments.first.flatMap { argument in
            argument.label == nil ? argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue : nil
        }
        guard let name = explicit ?? binding, !name.isEmpty else { return nil }
        if explicit != nil { arguments.removeFirst() }
        var label: String?
        if arguments.first?.label?.text == "label" {
            label = arguments.removeFirst().expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            guard label?.isEmpty == false else { return nil }
        }
        let reference = PropertyReference(name: name, displayLabel: label)
        if kind == "Invariant" || kind == "Reachable" {
            guard arguments.isEmpty, let closure = call.trailingClosure else { return nil }
            let body: StateExpr
            if atSpecRoot {
                body = try parseInvariantBody(closure, named: name)
                recordPropertyDeclaration(named: name, reachability: kind == "Reachable", at: call)
            } else {
                guard let predicate = parseAlgorithmStateProperty(call, scope: scope,
                    reachability: kind == "Reachable", reference: reference) else { return nil }
                body = predicate.body
            }
            if kind == "Invariant" { return InvDecl(reference: reference, body: body) }
            return ReachableDecl(reference: reference, body: body)
        }
        let condition: TemporalCondition<StateExpr>
        var bindings: [ActionBinding] = []
        if kind == "Temporal", arguments.count == 1, let argument = arguments.first {
            if argument.label?.text == "forEach", let closure = call.trailingClosure {
                let parameters = closureParameterNames(in: closure)
                guard (parameters.count == 1 || closure.signature?.parameterClause == nil),
                      closure.statements.count == 1, case .expr(let body) = closure.statements.first?.item,
                      let domain = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
                let binder = structuralBinderName(.statement, of: closure)
                let inner = scope.extending(binding: parameters.first ?? "$0", to: .variable(binder),
                    shape: typedFacadeValueType(argument.expression, scope: scope)?.selectedElement)
                guard let value = decodeTemporalCondition(body, scope: inner) else { return nil }
                condition = value
                bindings = [.init(name: binder, domain: domain, generatedSwiftType: nil)]
            } else {
                guard call.trailingClosure == nil, argument.label == nil,
                      let value = decodeTemporalCondition(argument.expression, scope: scope) else { return nil }
                condition = value
            }
        } else {
            guard call.trailingClosure == nil, arguments.allSatisfy({ $0.label == nil }) else { return nil }
            var namedCall = call
            namedCall.calledExpression = ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(kind)))
            namedCall.arguments = LabeledExprListSyntax([LabeledExprSyntax(expression: StringLiteralExprSyntax(content: name))] + arguments)
            guard let value = decodeTemporal(namedCall, scope: scope) else { return nil }
            condition = value
        }
        recordTemporalDeclaration(named: name, at: call)
        return TemporalDecl(reference: reference, expr: condition, bindings: bindings)
    }

    private func algorithmProperty(_ property: any ModelProperty) -> AlgorithmComponentModel? {
        if let property = property as? InvDecl {
            return .invariant(.init(name: property.name, body: property.body, reference: property.reference))
        }
        if let property = property as? ReachableDecl {
            return .reachable(.init(name: property.name, body: property.body, reference: property.reference))
        }
        if let property = property as? TemporalDecl {
            return .temporal(.init(name: property.name, expr: property.expr, bindings: property.bindings, reference: property.reference))
        }
        return nil
    }

    private func parseAlgorithmStateProperty(
        _ call: FunctionCallExprSyntax,
        scope: TypedFacadeScope,
        reachability: Bool,
        reference: PropertyReference? = nil
    ) -> NamedStatePredicate? {
        guard let name = reference?.name ?? extractStringArg(call, index: 0),
              let closure = call.trailingClosure
        else { return nil }

        var bodyScope = scope
        var expressions: [StateExpr] = []
        for (index, statement) in closure.statements.enumerated() {
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let binding = parseFormalLet(variable, scope: bodyScope) {
                bodyScope = bodyScope.extending(binding: binding.name, to: binding.value, shape: binding.shape)
                continue
            }
            let expression: ExprSyntax?
            if case .expr(let value) = statement.item {
                expression = value
            } else if let returned = statement.item.as(ReturnStmtSyntax.self) {
                expression = returned.expression
            } else {
                expression = nil
            }
            guard let expression else {
                algorithmParseFailure = "State property '\(name)' statement \(index + 1) is not a formal expression."
                return nil
            }
            guard let decoded = decodeTypedFacadeValue(expression, scope: bodyScope) else {
                algorithmParseFailure = "State property '\(name)' statement \(index + 1) could not be decoded: "
                    + "'\(expression.description.trimmingCharacters(in: .whitespacesAndNewlines))'."
                return nil
            }
            expressions.append(decoded)
        }
        guard !expressions.isEmpty else { return nil }
        let body = expressions.dropFirst().reduce(expressions[0], StateExpr.and)
        recordPropertyDeclaration(named: name, reachability: reachability, at: call)
        return .init(name: name, body: body, reference: reference)
    }

    private func parseProcess(
        _ call: FunctionCallExprSyntax,
        fixed: Bool,
        macros: [String: AlgorithmMacroDefinition],
        scope: TypedFacadeScope, specification: inout TLASpec
    ) -> AlgorithmComponentModel? {
        guard let domainSyntax = call.arguments.first?.expression,
              let closure = ModelSpecificationSyntax.algorithmBody(call)
        else {
            let knownDomains = sourceTypes.enums.map(\.typeName).sorted()
            let known = knownDomains.isEmpty ? "none" : knownDomains.joined(separator: ", ")
            algorithmParseFailure = "Each could not resolve its finite domain. Known finite domains: \(known)."
            return nil
        }
        let population: AlgorithmProcessPopulation
        let typeName: String
        let elementType: CompiledValueType
        if fixed {
            guard call.arguments.first?.label?.text == "id", closureParameterNames(in: closure).isEmpty,
                  let type = typedFacadeValueType(domainSyntax, scope: scope), type.resolved,
                  let id = decodeTypedFacadeValue(domainSyntax, scope: scope) else {
                algorithmParseFailure = "Process requires a typed id and a parameterless body."
                return nil
            }
            population = .fixed(id)
            typeName = type.swiftType
            elementType = type
        } else if let finite = finiteAlgorithmDomain(domainSyntax) {
            population = .family(.setLiteral(finite.values.map(StateExpr.value)))
            typeName = finite.typeName
            do {
                elementType = try sourceTypeResolver.resolve(typeName)
            } catch {
                algorithmParseFailure = "Each has an invalid element type: \(error)"
                return nil
            }
        } else if case .set(let element)? = typedFacadeValueType(domainSyntax, scope: scope),
                  element.resolved,
                  let expression = decodeTypedFacadeValue(domainSyntax, scope: scope) {
            population = .family(expression)
            typeName = element.swiftType
            elementType = element
        } else {
            algorithmParseFailure = "Each requires a typed set with a resolved element type."
            return nil
        }
        let closureParameters = closureParameterNames(in: closure)
        let parameter = closureParameters.first ?? "self"
        let declarationScope = closureParameters.count > 1 ? closureParameters.last : nil
        var processScope = fixed ? scope : scope.extending(binding: parameter,
            to: .currentProcess, shape: elementType)
        var components: [AlgorithmComponentModel] = []
        var processMacros = macros
        var localMacroNames: Set<String> = []
        let outerProperties = specBindings.properties
        let outerValidations = specBindings.validations
        specBindings.validations = [:]
        defer {
            specBindings.properties = outerProperties
            specBindings.validations = outerValidations
        }
        var localProperties: [String: any ModelProperty] = [:]
        for (index, item) in specBuilderItems(in: closure, algorithm: true).enumerated() {
            let statement = item.syntax
            if parseScopedValidationBinding(statement, into: &specification) { continue }
            if case .decl(let declaration) = statement.item, let variable = declaration.as(VariableDeclSyntax.self),
               variable.bindings.count == 1, let binding = variable.bindings.first,
               let local = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
               let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), isCompletePropertyDeclaration(call) {
                guard variable.bindingSpecifier.text == "let", localProperties[local] == nil,
                      let property = try? completedProperty(call, binding: local, scope: processScope) else {
                    specification.diagnostics.append(.init(message: "A property requires a unique immutable binding and a complete condition.", source: binding))
                    return nil
                }
                localProperties[local] = property
                specBindings.properties[local] = property
                continue
            }
            if case .expr(let expression) = statement.item,
               let reference = expression.as(DeclReferenceExprSyntax.self),
               let property = localProperties[reference.baseName.sourceIdentifierName],
               let component = algorithmProperty(property) {
                components.append(component)
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let macro = parseAlgorithmMacroDeclaration(variable, scope: processScope, macros: processMacros) {
                let name = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?
                    .identifier.sourceIdentifierName ?? ""
                guard localMacroNames.insert(name).inserted else {
                    algorithmParseFailure = "Process macro '\(name)' is declared more than once."
                    return nil
                }
                processMacros[name] = macro
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let parsedVariable = parseLocalVariable(
                    variable,
                    scope: processScope,
                    declarationScope: declarationScope
               ) {
                guard case .local(let state) = parsedVariable.component else { return nil }
                components.append(parsedVariable.component)
                processScope = processScope.extending(binding: parsedVariable.sourceName,
                    to: .variable(state.root),
                    shape: parsedVariable.shape)
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self),
               let binding = parseAlgorithmLexicalValue(variable, scope: processScope) {
                processScope = processScope.extending(binding: binding.name,
                    to: binding.value, shape: binding.shape)
                continue
            }
            guard case .expr(let expression) = statement.item,
                  let componentCall = expression.as(FunctionCallExprSyntax.self)
            else {
                return nil
            }
            if parseValidation(componentCall, into: &specification) { continue }
            if compilerGrammarName(in: componentCall.calledExpression) == "InitialStates" {
                parseBuilderCall(componentCall, into: &specification)
                continue
            }
            if let property = try? completedProperty(componentCall, scope: processScope),
               let component = algorithmProperty(property) {
                components.append(component)
                continue
            }
            if algorithmParseFailure != nil { return nil }
            guard let construct = AlgorithmSourceConstruct(componentCall.calledExpression) else {
                guard let sourceName = AlgorithmSourceConstruct.referenceName(in: componentCall.calledExpression) else {
                    return nil
                }
                recordAlgorithmSourceDiagnostic(named: sourceName, source: componentCall)
                return nil
            }
            if let invalidPlacement = construct.invalidPlacement {
                components.append(.invalidPlacement(invalidPlacement))
                continue
            }
            guard let component = parseEachComponent(
                componentCall,
                construct: construct,
                macros: processMacros,
                scope: processScope
            ) else {
                if algorithmParseFailure == nil {
                    algorithmParseFailure = "Process component \(index + 1) could not be decoded: "
                        + "'\(expression.description.trimmingCharacters(in: .whitespacesAndNewlines))'."
                }
                return nil
            }
            components.append(component)
        }
        let name: String?
        if let expression = call.arguments.first(where: { $0.label?.text == "named" })?.expression {
            guard let parsedName = algorithmLabel(expression) else {
                algorithmParseFailure = "Each named: requires a typed String-backed case label."
                return nil
            }
            name = parsedName
        } else {
            name = nil
        }
        let fairness: AlgorithmFairness
        var fairnessExcludedLabels: [AlgorithmLabelModel] = []
        if let expression = call.arguments.first(where: { $0.label?.text == "fairness" })?.expression {
            let factory = expression.as(FunctionCallExprSyntax.self)
            guard let access = (factory?.calledExpression ?? expression).as(MemberAccessExprSyntax.self) else {
                algorithmParseFailure = "Each fairness must be .none, .weak, .strong, or a weak/strong policy excluding typed labels."
                return nil
            }
            if let base = access.base?.trimmedDescription,
               base != "ProcessFairness" && base != "SwiftTLA.ProcessFairness" {
                algorithmParseFailure = "Each fairness must use ProcessFairness."
                return nil
            }
            switch access.declName.baseName.sourceIdentifierName {
            case "none": fairness = .none
            case "weak": fairness = .weak
            case "strong": fairness = .strong
            default:
                algorithmParseFailure = "Each fairness must be .none, .weak, or .strong."
                return nil
            }
            if let factory {
                guard fairness != .none, factory.trailingClosure == nil,
                      factory.arguments.count == 1,
                      let argument = factory.arguments.first, argument.label?.text == "excluding",
                      let labels = argument.expression.as(ArrayExprSyntax.self) else {
                    algorithmParseFailure = "Fairness exclusions require .weak(excluding: [Step.label]) or .strong(excluding: [Step.label])."
                    return nil
                }
                for element in labels.elements {
                    guard let name = algorithmLabel(element.expression) else { return nil }
                    fairnessExcludedLabels.append(.init(name: name))
                }
            }
        } else {
            fairness = .none
        }
        declarationLocations.processDomains.append(domainSyntax.positionAfterSkippingLeadingTrivia.utf8Offset)
        return .process(.init(typeName: typeName, name: name, population: population, fairness: fairness,
            components: components, resolvedElementType: elementType,
            fairnessExcludedLabels: fairnessExcludedLabels))
    }

    /// Parses one PlusCal-shaped state declaration into the source model.
    private func parseLocalVariable(
        _ declaration: VariableDeclSyntax,
        scope: TypedFacadeScope = .empty,
        declarationScope: String? = nil
    ) -> (sourceName: String, component: AlgorithmComponentModel, shape: CompiledValueType?)? {
        guard declaration.bindings.count == 1,
              let binding = declaration.bindings.first,
              let bindingToken = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let initializer = binding.initializer?.value.as(FunctionCallExprSyntax.self),
              let construct = AlgorithmSourceConstruct(initializer.calledExpression),
              construct.isLocal(in: declarationScope)
        else { return nil }

        guard declaration.bindingSpecifier.text == "let" else {
            algorithmParseFailure = "A state handle must be an immutable named let binding. Use Assign to update its value."
            return nil
        }
        let sourceName = bindingToken.sourceIdentifierName
        let nameArgument = initializer.arguments.first { $0.label?.text == "_name" }
        let nameLiteral = nameArgument?.expression.as(StringLiteralExprSyntax.self)
        let explicit = nameLiteral.flatMap { literal in
            literal.representedLiteralValue.map { (syntax: literal, value: $0) }
        }
        let declaredName = explicit?.value ?? sourceName
        guard let parsed = parseAlgorithmState(initializer, named: declaredName, scope: scope,
                annotation: binding.typeAnnotation?.type) else { return nil }
        recordStateDeclaration(named: declaredName, at: binding)
        return (sourceName, parsed.component, parsed.shape)
    }

    private func parseAlgorithmState(
        _ initializer: FunctionCallExprSyntax, named declaredName: String,
        scope: TypedFacadeScope, annotation: TypeSyntax? = nil
    ) -> (component: AlgorithmComponentModel, shape: CompiledValueType?)? {
        let exposed: Bool
        if let argument = initializer.arguments.first(where: { $0.label?.text == "exposed" }) {
            guard let value = argument.expression.as(BooleanLiteralExprSyntax.self) else {
                algorithmParseFailure = "Only a process localVar may use exposed: with a Boolean literal."
                return nil
            }
            exposed = value.literal.text == "true"
        } else {
            exposed = false
        }
        let displayLabel: String?
        let tlaName: String?
        do throws(SourceParseDiagnostic) {
            tlaName = try requestedTLAName(initializer, declaration: declaredName)
            if let tlaName {
                throw SourceParseDiagnostic(message: "Local '\(declaredName)' cannot request '\(tlaName)' because local storage is scope-qualified.", source: initializer)
            }
            displayLabel = try declarationDisplayLabel(initializer, kind: "state")
        } catch {
            algorithmSourceDiagnostic = error
            return nil
        }

        let declaredType = annotation?.as(IdentifierTypeSyntax.self)
        let declaredValueTypeSyntax = declaredType?.name.text == "LocalVariable"
            ? declaredType?.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self)
            : nil
        let declaredValueType = declaredValueTypeSyntax.flatMap(Self.sourceTypeSpelling)
        if let declaredValueTypeSyntax {
            do {
                _ = try sourceTypeResolver.resolve(declaredValueTypeSyntax)
            } catch {
                algorithmSourceDiagnostic = .init(
                    message: "State '\(declaredName)' has an invalid value type: \(error)",
                    source: declaredValueTypeSyntax)
                return nil
            }
        }
        let state: AlgorithmStateModel
        let inferredType: CompiledValueType?
        if let initialSyntax = initializer.arguments.first(where: { $0.label?.text == "initial" })?.expression,
           let initial = decodeTypedFacadeValue(
               initialSyntax,
               scope: scope,
               expectedEnumType: declaredValueType
            ) {
            state = AlgorithmStateModel(
                root: declaredName,
                initialization: .expression(initial),
                displayLabel: displayLabel,
                swiftTypeName: declaredValueType ?? initialValueTypeName(from: initialSyntax),
                exposed: exposed
            )
            inferredType = state.swiftTypeName == nil ? typedFacadeValueType(initialSyntax, scope: scope) : nil
        } else if let domainSyntax = initializer.arguments.first(where: {
            $0.label?.text == "in"
        })?.expression {
            guard let domain = finiteStateVariableDomain(domainSyntax, declaredElementType: declaredValueType, scope: scope)
            else {
                algorithmParseFailure = algorithmParseFailure
                    ?? ("A state domain requires a supported finite formal set expression; "
                        + "could not decode '\(domainSyntax.description.trimmingCharacters(in: .whitespacesAndNewlines))'.")
                return nil
            }
            state = AlgorithmStateModel(
                root: declaredName,
                initialization: .memberOf(domain.expression),
                displayLabel: displayLabel,
                swiftTypeName: domain.elementType,
                exposed: exposed
            )
            inferredType = state.swiftTypeName == nil ? typedFacadeValueType(domainSyntax, scope: scope)?.selectedElement : nil
        } else {
            algorithmParseFailure = "Local declaration must use an explicit initial value or finite domain."
            return nil
        }
        let valueType: CompiledValueType?
        do {
            valueType = try state.swiftTypeName.map(sourceTypeResolver.resolve) ?? inferredType
        } catch {
            algorithmParseFailure = "State '\(declaredName)' has an invalid value type: \(error)"
            return nil
        }
        let stateType = sourceTypeResolver.normalizedStateType(state.swiftTypeName, resolved: valueType)
        let resolvedState = AlgorithmStateModel(root: state.root, initialization: state.initialization,
            tlaName: tlaName, displayLabel: state.displayLabel, swiftTypeName: stateType.spelling,
            resolvedValueType: stateType.resolved, exposed: state.exposed)
        return (.local(resolvedState), valueType)
    }

    func parseAlgorithmMacroDeclaration(
        _ declaration: VariableDeclSyntax,
        scope: TypedFacadeScope,
        macros: [String: AlgorithmMacroDefinition]
    ) -> AlgorithmMacroDefinition? {
        guard let initializer = declaration.bindings.first?.initializer?.value.as(FunctionCallExprSyntax.self),
              let closure = initializer.trailingClosure
        else { return nil }
        let parameters = closureParameterNames(in: closure)
        guard Set(parameters).count == parameters.count else {
            algorithmParseFailure = "Statement macro parameters must have distinct names."
            return nil
        }
        guard declaration.bindings.count == 1,
              let construct = AlgorithmSourceConstruct(initializer.calledExpression),
              construct == .macro
        else { return nil }
        let declaredShapes: [CompiledValueType?]
        if case .parameterClause(let clause) = closure.signature?.parameterClause {
            declaredShapes = clause.parameters.map { parameter in
                guard let type = parameter.type?.as(IdentifierTypeSyntax.self),
                      type.name.text == "MacroParameter",
                      let argument = type.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self)
                else { return nil }
                return try? sourceTypeResolver.resolve(argument)
            }
        } else {
            declaredShapes = Array(repeating: nil, count: parameters.count)
        }
        let formalNames = parameters.indices.map {
            structuralBinderName(.statementMacro, of: closure, ordinal: $0)
        }
        var macroScope = scope
        for index in parameters.indices {
            macroScope = macroScope.extending(binding: parameters[index], to: .variable(formalNames[index]),
                shape: declaredShapes[index])
        }
        guard let statements = parseAlgorithmStatements(
            closure.statements,
            macros: macros,
            scope: macroScope
        ) else { return nil }
        return .init(
            parameters: parameters,
            formalNames: formalNames,
            statements: AlgorithmStatementModel.plusCalMacroBody(statements),
            assignmentParameters: Set(parameters.indices.filter { macroAssigns(to: formalNames[$0], in: statements) }.map { parameters[$0] })
        )
    }

    /// Arrays and fixed-arity tuples share a formal literal. At a local binding there is no
    /// assignment target to tell the type checker which representation Swift declared.
    private func localArrayType(_ binding: PatternBindingSyntax) -> CompiledValueType? {
        guard binding.initializer?.value.is(ArrayExprSyntax.self) == true,
              let type = binding.typeAnnotation?.type, let resolved = try? sourceTypeResolver.resolve(type),
              case .array = resolved else { return nil }
        return resolved
    }

    private func localArrayValue(_ expression: StateExpr, type: CompiledValueType?, binding: PatternBindingSyntax) -> StateExpr {
        guard type != nil, let annotation = binding.typeAnnotation,
              let shape = try? sourceTypeResolver.formalShape(for: annotation.type.trimmedDescription),
              shape.isSupported else { return expression }
        if case .value(.tuple(let values)) = expression {
            return .assertView(.tupleLiteral(values.map(StateExpr.value)), shape)
        }
        return .assertView(expression, shape)
    }

    private func parseAlgorithmLexicalValue(
        _ declaration: VariableDeclSyntax,
        scope: TypedFacadeScope
    ) -> (name: String, value: StateExpr, shape: CompiledValueType?, copySyntax: DirectCopyParserSyntax.Event?)? {
        guard declaration.bindings.count == 1,
              let binding = declaration.bindings.first,
              let bindingToken = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let initializer = binding.initializer?.value
        else { return nil }

        guard declaration.bindingSpecifier.text == "let" else {
            algorithmParseFailure = "Algorithm values must be immutable let bindings. Declare shared fields in State and use Assign to update them."
            return nil
        }
        let name = bindingToken.sourceIdentifierName
        let arrayType = localArrayType(binding)
        guard let expression = decodeTypedFacadeValue(initializer, scope: scope, expectedType: arrayType,
                requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation))
            ?? decodeStateExpr(initializer) else {
            algorithmParseFailure = algorithmParseFailure
                ?? "Algorithm let '\(name)' requires a supported formal expression."
            return nil
        }
        let copySyntax: DirectCopyParserSyntax.Event?
        if case .variable = expression, let source = copyReference(initializer, in: scope) {
            copySyntax = .alias(binding: bindingToken, source: source)
        } else {
            copySyntax = nil
        }
        return (name, localArrayValue(expression, type: arrayType, binding: binding),
            arrayType ?? typedFacadeValueType(initializer, scope: scope), copySyntax)
    }

    private func parseEachComponent(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        macros: [String: AlgorithmMacroDefinition],
        scope: TypedFacadeScope,
        actionOwner: String? = nil,
        observeCopyStep: ((DirectCopyParserSyntax.Event) -> Void)? = nil
    ) -> AlgorithmComponentModel? {
        if isMissingPropertyCondition(call) {
            algorithmParseFailure = "Supply the property condition in its declaration."
            return nil
        }
        switch construct {
        case .scopedLocal:
            algorithmParseFailure = "A state handle must be an immutable named let binding. Use Assign to update its value."
            return nil
        case .doStep, .whileStep, .loopStep:
            if call.arguments.contains(where: { $0.label?.text == "over" }) {
                algorithmParseFailure =
                    "In a legacy fixture, parameterized Do belongs at the top level. Use Each for a process or With for a local choice."
                return nil
            }
            var copies: [DirectCopyParserSyntax.Copy] = []
            let observeCopy: DirectCopyParserSyntax.CopyObserver? = observeCopyStep == nil ? nil : { copies.append($0) }
            let labelSyntax = call.arguments.first?.expression
            guard let label = algorithmLabel(labelSyntax),
                  let closure = call.trailingClosure else { return nil }
            var statements: [AlgorithmStatementModel]
            let copyBlock = StateCopySyntax.matches(call)
            if copyBlock {
                do {
                    statements = []
                    for write in try StateCopySyntax.fields(in: call) {
                        let target = write.target.sourceIdentifierName
                        guard scope.hasField(target) else {
                            algorithmSourceDiagnostic = .init(message: "Declare the state field '\(target)' before this assignment.", source: write.target)
                            return nil
                        }
                        if write.adds && !scope.hasField(target, ofType: .int) {
                            algorithmSourceDiagnostic = .init(message: "The target of += must be an Int state field.", source: write.target)
                            return nil
                        }
                        let operand: StateExpr
                        switch write.source {
                        case .field(let field):
                            let source = field.sourceIdentifierName
                            if !write.adds { observeCopy?((target: write.target, read: field)) }
                            guard scope.hasField(source) else {
                                algorithmSourceDiagnostic = .init(message: "Declare the state field '\(source)' before this assignment.", source: field)
                                return nil
                            }
                            if write.adds && !scope.hasField(source, ofType: .int) {
                                algorithmSourceDiagnostic = .init(message: "The amount added by += must be an Int.", source: field)
                                return nil
                            }
                            operand = .variable(source)
                        case .integer(let value):
                            guard scope.hasField(target, ofType: .int) else {
                                algorithmSourceDiagnostic = .init(message: "An integer literal requires an Int state field.", source: write.target)
                                return nil
                            }
                            operand = .value(.int(value))
                        }
                        let value = write.adds ? StateExpr.add(.variable(target), operand) : operand
                        statements.append(.set(target: .root(target), value: value))
                    }
                } catch {
                    algorithmSourceDiagnostic = .init(message: error.message, source: error.node)
                    return nil
                }
            } else {
                guard closureParameterNames(in: closure).isEmpty,
                      let body = parseAlgorithmStatements(closure.statements,
                        macros: macros, scope: scope, observeCopy: observeCopy) else { return nil }
                statements = body
            }
            let loopCondition: StateExpr?
            if construct == .loopStep {
                guard call.arguments.count == 1, call.arguments.first?.label == nil,
                      call.additionalTrailingClosures.isEmpty else { return nil }
                loopCondition = .value(.bool(true))
            } else if construct == .whileStep {
                guard let conditionSyntax = call.arguments.dropFirst().first?.expression,
                      let condition = decodeAlgorithmStateExpression(conditionSyntax, scope: scope)
                else { return nil }
                loopCondition = condition
            } else {
                let arguments = call.arguments.dropFirst().dropLast(copyBlock ? 1 : 0)
                guard arguments.count <= 1,
                      arguments.allSatisfy({ $0.label?.text == "when" })
                else { return nil }
                if let argument = arguments.first {
                    guard let condition = decodeAlgorithmStateExpression(argument.expression, scope: scope)
                    else { return nil }
                    statements.insert(.when(condition), at: 0)
                }
                loopCondition = nil
            }
            recordActionDeclaration(label: label, procedure: actionOwner, at: call)
            if construct == .doStep, call.arguments.count == (copyBlock ? 2 : 1), call.arguments.first?.label == nil,
               closure.signature?.capture == nil, call.additionalTrailingClosures.isEmpty,
               let caseAccess = labelSyntax?.as(MemberAccessExprSyntax.self),
               let enumName = caseAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName,
               copies.count == closure.statements.count, copies.count == statements.count {
                observeCopyStep?(.step(enumName: enumName, caseName: caseAccess.declName.baseName, copies: copies))
            }
            return .step(.init(label: .init(name: label), statements: statements, loopCondition: loopCondition))
        case .invariant, .reachable:
            guard let predicate = parseAlgorithmStateProperty(call, scope: scope,
                reachability: construct == .reachable) else { return nil }
            return construct == .reachable ? .reachable(predicate) : .invariant(predicate)
        case .leadsTo, .eventually, .always, .alwaysEventually, .eventuallyAlways:
            guard let temporal = parseAlgorithmTemporal(call, construct: construct, scope: scope) else { return nil }
            return .temporal(temporal)
        case .stateConstraint:
            guard let argument = call.arguments.first,
                  let condition = decodeAlgorithmStateExpression(argument.expression, scope: scope)
            else { return nil }
            return .stateConstraint(.init(condition,
                sourceOffset: call.positionAfterSkippingLeadingTrivia.utf8Offset))
        case .actionConstraint:
            guard let predicate = parseAlgorithmActionConstraint(call, scope: scope) else { return nil }
            return .actionConstraint(predicate)
        default:
            return nil
        }
    }

    func parseEffectCall(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> TransitionEffectCall? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = member.base?.as(DeclReferenceExprSyntax.self),
              receiver.baseName.sourceIdentifierName == effectBinding, !scope.containsBinding(named: effectBinding),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        var arguments: [TransitionEffectOperand] = []
        var labels: [String] = []
        for argument in call.arguments {
            guard let label = argument.label,
                  let value = decodeAlgorithmStateExpression(argument.expression, scope: scope) else { return nil }
            labels.append(label.sourceIdentifierName + ":")
            switch typedFacadeValueType(argument.expression, scope: scope) {
            case .int: arguments.append(.integer(value))
            case .string: arguments.append(.string(value))
            case .bool: arguments.append(.boolean(value))
            default: return nil
            }
        }
        let signature = member.declName.baseName.sourceIdentifierName + "(" + labels.joined() + ")"
        return TransitionEffectCall(signature, arguments: arguments)
    }

    func effectObservation(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard effectBinding != nil, let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "wasOnlyRequest",
              let call = member.base?.as(FunctionCallExprSyntax.self) else { return nil }
        return parseEffectCall(call, scope: scope)?.wasOnlyRequest.stateExpr
    }

    private enum AlgorithmStatementParse {
        case complete(AlgorithmStatementModel)
        case inlineStatements([AlgorithmStatementModel])
        case body(CodeBlockItemListSyntax, TypedFacadeScope, finish: ([AlgorithmStatementModel]) -> AlgorithmStatementParse?)
    }

    struct StructActionHelpers {
        let scope: TypedFacadeScope
        let methods: [String: [FunctionDeclSyntax]]
        let primitives: ModelPrimitiveBindings
    }

    private struct AlgorithmParseBlock {
        var iterator: CodeBlockItemListSyntax.Iterator
        var isAtEnd: Bool {
            var remaining = iterator
            return remaining.next() == nil
        }
        var scope: TypedFacadeScope
        var parsed: [AlgorithmStatementModel] = []
        /// A `let` binds the rest of its block: to one value, or to each element of a `oneOf` source.
        var bindings: [(prefix: [AlgorithmStatementModel], name: String, value: StateExpr, chooses: Bool)] = []
        var position = 0
        var statement: CodeBlockItemSyntax?
        let finish: (([AlgorithmStatementModel]) -> AlgorithmStatementParse?)?
        let helperName: String?

        init(_ statements: CodeBlockItemListSyntax, scope: TypedFacadeScope,
             helperName: String? = nil,
             finish: (([AlgorithmStatementModel]) -> AlgorithmStatementParse?)? = nil) {
            iterator = statements.makeIterator()
            self.scope = scope
            self.finish = finish
            self.helperName = helperName
        }

        mutating func completeBindings() {
            while var binding = bindings.popLast() {
                binding.prefix.append(binding.chooses
                    ? .with(variable: binding.name, source: binding.value, parsed)
                    : .letBinding(variable: .local(binding.name), value: binding.value, parsed))
                parsed = binding.prefix
            }
        }
    }

    func parseAlgorithmStatements(
        _ statements: CodeBlockItemListSyntax,
        macros: [String: AlgorithmMacroDefinition],
        scope: TypedFacadeScope,
        helpers: StructActionHelpers? = nil,
        processReturn: ((ExprSyntax, TypedFacadeScope) -> [AlgorithmStatementModel]?)? = nil,
        processProcedures: [String: AuthoredProcessProcedure] = [:],
        observeCopy: DirectCopyParserSyntax.CopyObserver? = nil
    ) -> [AlgorithmStatementModel]? {
        var block = AlgorithmParseBlock(statements, scope: scope)
        var parents: [AlgorithmParseBlock] = []
        var next: AlgorithmStatementParse?

        func fail(_ block: AlgorithmParseBlock) -> [AlgorithmStatementModel]? {
            if algorithmParseFailure == nil, let statement = block.statement {
                algorithmParseFailure = "Statement \(block.position) could not be decoded: "
                    + "'\(statement.description.trimmingCharacters(in: .whitespacesAndNewlines))'."
            }
            return nil
        }

        func failNestedStatement() -> [AlgorithmStatementModel]? {
            parents.last.flatMap(fail)
        }

        // A body suspends its parent until both the body and its lexical LETs are complete.
        while true {
            if let pending = next {
                next = nil
                switch pending {
                case .complete(let parsed): block.parsed.append(parsed)
                case .inlineStatements(let parsed): block.parsed += parsed
                case .body(let statements, let scope, let finish):
                    parents.append(block)
                    block = AlgorithmParseBlock(statements, scope: scope, finish: finish)
                }
                continue
            }
            guard let statement = block.iterator.next() else {
                block.completeBindings()
                guard let finish = block.finish else { return block.parsed }
                let parsed = block.parsed
                block = parents.removeLast()
                guard let resumed = finish(parsed) else { return fail(block) }
                next = resumed
                continue
            }
            block.position += 1
            block.statement = statement
            let copyObserver = parents.isEmpty && block.bindings.isEmpty ? observeCopy : nil
            if let processReturn, let returned = statement.item.as(ReturnStmtSyntax.self) {
                guard block.helperName == nil, block.isAtEnd,
                      parents.allSatisfy({ $0.helperName == nil && $0.isAtEnd }),
                      let value = returned.expression,
                      let result = processReturn(value, block.scope) else {
                    rejectActionStatement(returned, "Return the step result at the end of each branch.")
                    return fail(block)
                }
                block.parsed += result
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self) {
                guard variable.bindingSpecifier.text == "let" else {
                    rejectActionStatement(variable, "A step has no mutable local: declare it with `let`, "
                        + "or keep the value in a State field.")
                    return fail(block)
                }
                let saved = structuralBinderName(.statement, of: variable)
                do {
                    if let choice = try parseChoiceLet(variable, scope: block.scope, primitives: helpers?.primitives) {
                        block.bindings.append((block.parsed, saved, choice.source, true))
                        block.parsed = []
                        block.scope = block.scope.extending(binding: choice.name, to: .variable(saved), shape: choice.shape,
                            dependsOnChoice: true)
                        continue
                    }
                } catch {
                    algorithmSourceDiagnostic = error
                    return fail(block)
                }
                guard let binding = parseFormalLet(variable, scope: block.scope) else { return fail(block) }
                block.bindings.append((block.parsed, saved, binding.value, false))
                block.parsed = []
                block.scope = block.scope.extending(binding: binding.name, to: .variable(saved), shape: binding.shape,
                    dependsOnChoice: block.scope.dependsOnChoice(binding.value))
                continue
            }
            let expression: ExprSyntax
            switch statement.item {
            case .expr(let item): expression = item
            case .stmt(let item):
                if let wrapped = item.as(ExpressionStmtSyntax.self) {
                    expression = wrapped.expression
                } else {
                    if item.is(ForStmtSyntax.self) || item.is(WhileStmtSyntax.self) || item.is(RepeatStmtSyntax.self) {
                        rejectActionStatement(item, "A step is one atomic transition and has no loop: "
                            + "write the state it reaches with a collection expression, or split the loop into steps.")
                    }
                    return fail(block)
                }
            default: return fail(block)
            }
            if let choice = expression.as(IfExprSyntax.self) {
                guard let parsed = planIfStatement(choice, scope: block.scope, primitives: helpers?.primitives)
                else { return fail(block) }
                next = parsed
                continue
            }
            if let choice = expression.as(SwitchExprSyntax.self) {
                guard let parsed = planSwitchStatement(choice, scope: block.scope) else { return fail(block) }
                next = parsed
                continue
            }
            let awaited = expression.as(AwaitExprSyntax.self)
            guard let call = (awaited?.expression ?? expression).as(FunctionCallExprSyntax.self) else {
                guard let update = parseArithmeticAssignment(expression, scope: block.scope)
                    ?? parsePlainAssignment(expression, scope: block.scope, observeCopy: copyObserver)
                else { return fail(block) }
                block.parsed.append(update)
                continue
            }
            if let callee = Self.instanceMethodName(call.calledExpression), let procedure = processProcedures[callee] {
                guard parents.isEmpty, block.isAtEnd else {
                    rejectActionStatement(call, "A @Procedure call ends its caller's labeled turn.")
                    return fail(block)
                }
                guard let transfer = processProcedureCall(call, awaited: awaited != nil, procedure: procedure, scope: block.scope) else {
                    rejectActionStatement(call, "Use the declared @Procedure signature and await it when it is asynchronous.")
                    return fail(block)
                }
                block.parsed.append(transfer)
                continue
            }
            if let awaited {
                rejectActionStatement(awaited, "Only a call to a declared @Procedure may be awaited inside a turn.")
                return fail(block)
            }
            if let effect = parseEffectCall(call, scope: block.scope) {
                block.parsed.append(effect.append)
                continue
            }
            if let helpers, let name = Self.instanceMethodName(call.calledExpression), let methods = helpers.methods[name] {
                if call.calledExpression.is(DeclReferenceExprSyntax.self), block.scope.containsBinding(named: name) {
                    rejectActionStatement(call, "The local '\(name)' shadows this model's helper. Qualify the call with self.")
                    return fail(block)
                }
                if block.helperName == name || parents.contains(where: { $0.helperName == name }) {
                    rejectActionStatement(call, "The mutating helper '\(name)' recurses. A step helper cannot call itself directly or indirectly.")
                    return fail(block)
                }
                guard let helper = planStructHelperCall(call, named: name, methods: methods,
                    caller: block.scope, model: helpers.scope) else { return fail(block) }
                parents.append(block)
                block = helper
                continue
            }
            if let name = AlgorithmSourceConstruct.referenceName(in: call.calledExpression), macros[name] != nil {
                guard let expanded = parseMacroInvocation(expression, macros: macros, scope: block.scope)
                else { return failNestedStatement() }
                block.parsed += expanded
                continue
            }
            let construct: AlgorithmSourceConstruct
            if let helpers, let reference = ModelPrimitive.require.call(in: call.calledExpression)
                ?? ModelPrimitive.assert.call(in: call.calledExpression) {
                do {
                    try helpers.primitives.validate(reference, at: call.calledExpression,
                        lexical: block.scope.containsBinding(named: reference.lookupName))
                } catch {
                    algorithmSourceDiagnostic = error
                    return fail(block)
                }
                construct = reference.primitive == .require ? .whenCondition : .assert
                if reference.primitive == .require, let argument = call.arguments.first,
                   let field = swiftAssumptionField(argument.expression, scope: block.scope), field.type == .bool {
                    recordSwiftOperation(.guardField(field.field.name), at: argument.expression)
                }
            } else if let parsed = AlgorithmSourceConstruct(call.calledExpression) {
                construct = parsed
            } else {
                if let callee = Self.instanceMethodName(call.calledExpression), callee.first?.isLowercase == true {
                    rejectActionStatement(call, "A step cannot call '\(callee)': each action is its own step. "
                        + "Write the shared statements in this step, or move a shared value into a helper function.")
                    return failNestedStatement()
                }
                guard let sourceName = AlgorithmSourceConstruct.referenceName(in: call.calledExpression) else { return failNestedStatement() }
                recordAlgorithmSourceDiagnostic(named: sourceName, source: call)
                return failNestedStatement()
            }
            if let invalidPlacement = construct.invalidPlacement {
                recordInvalidAlgorithmPlacement(
                    invalidPlacement,
                    named: AlgorithmSourceConstruct.referenceName(in: call.calledExpression) ?? "Algorithm declaration",
                    source: call
                )
                return failNestedStatement()
            }
            guard let parsed = planAlgorithmStatement(call, construct: construct, scope: block.scope, observeCopy: copyObserver)
            else { return fail(block) }
            next = parsed
        }
    }

    private func parseArithmeticAssignment(_ expression: ExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementModel? {
        let lhs: ExprSyntax
        let rhs: [ExprSyntax]
        let operation: String
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let op = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text {
            lhs = infix.leftOperand
            rhs = [infix.rightOperand]
            operation = op
        } else if let sequence = expression.as(SequenceExprSyntax.self),
                  sequence.elements.count >= 3, let first = sequence.elements.first,
                  let op = sequence.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator.text {
            lhs = first
            rhs = Array(sequence.elements.dropFirst(2))
            operation = op
        } else {
            return nil
        }
        guard operation == "+=" || operation == "-=", let target = algorithmTarget(lhs, scope: scope),
              let amount = decodeTypedInfix(rhs, scope: scope) else { return nil }
        if operation == "-=" { return .set(target: target, value: .subtract(target.expression, amount)) }
        if case .array = typedFacadeValueType(lhs, scope: scope) {
            return .set(target: target, value: .tupleConcatenate(target.expression, amount))
        }
        if let field = swiftAssumptionField(lhs, scope: scope), field.type == .int,
           rhs.count == 1, let syntax = rhs.first, let operand = swiftAssumptionInteger(syntax, scope: scope) {
            recordSwiftOperation(.addition(target: field.field.name, operand: operand), at: expression)
        }
        return .set(target: target, value: .add(target.expression, amount))
    }

    /// Decodes assignments to a state property, keyed element, or record field.
    private func parsePlainAssignment(
        _ expression: ExprSyntax, scope: TypedFacadeScope, observeCopy: DirectCopyParserSyntax.CopyObserver?
    ) -> AlgorithmStatementModel? {
        guard let (lhs, rhs) = StructModelSyntax.splitAssignment(expression) else { return nil }
        return parseCopyAssignment(lhs, rhs, scope: scope, observeCopy: observeCopy)
            ?? parseValueAssignment(lhs, rhs, scope: scope)
    }

    /// A state field assigned another state field, which the direct-copy observer records.
    private func parseCopyAssignment(
        _ targetSyntax: ExprSyntax, _ readSyntax: ExprSyntax,
        scope: TypedFacadeScope, observeCopy: DirectCopyParserSyntax.CopyObserver?
    ) -> AlgorithmStatementModel? {
        guard let targetReference = copyReference(targetSyntax, in: scope),
              let readReference = copyReference(readSyntax, in: scope),
              case .variable(let target)? = decodeTypedFacadeValue(targetSyntax, scope: scope),
              case .variable(let read)? = decodeTypedFacadeValue(readSyntax, scope: scope) else { return nil }
        observeCopy?((target: targetReference, read: readReference))
        if let written = swiftAssumptionField(targetSyntax, scope: scope),
           let loaded = swiftAssumptionField(readSyntax, scope: scope),
           written.type == loaded.type, written.type == .int || written.type == .bool {
            recordSwiftOperation(.copy(target: written.field.name, source: loaded.field.name), at: readSyntax)
        }
        return .set(target: .root(target), value: .variable(read))
    }

    private func parseValueAssignment(
        _ targetSyntax: ExprSyntax, _ valueSyntax: ExprSyntax, scope: TypedFacadeScope
    ) -> AlgorithmStatementModel? {
        guard let target = algorithmTarget(targetSyntax, scope: scope),
              let value = decodeTypedFacadeValue(valueSyntax, scope: scope,
                expectedType: typedFacadeValueType(targetSyntax, scope: scope))
        else { return nil }
        switch value {
        case .lessThan, .add:
            recordSwiftBinaryAssignment(value, target: targetSyntax, value: valueSyntax, scope: scope)
        default:
            break
        }
        return .set(target: target, value: value)
    }

    /// For `let x = oneOf(s)`, evaluate the rest of the block once for every member of `s`.
    private func parseChoiceLet(
        _ declaration: VariableDeclSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
    ) throws(SourceParseDiagnostic) -> (name: String, source: StateExpr, shape: CompiledValueType?)? {
        guard declaration.bindings.count == 1, let binding = declaration.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let initial = binding.initializer?.value,
              let argument = try parseChoiceArgument(initial, scope: scope, primitives: primitives)
        else { return nil }
        if decodesHelperBody {
            guard let choice = choiceDomain(argument, scope: scope) else { return nil }
            return (name, choice.domain, choice.element)
        }
        guard let source = algorithmWithSource(argument, scope: scope) else { return nil }
        return (name, source, typedFacadeValueType(argument, scope: scope)?.selectedElement)
    }

    private func parseChoiceArgument(
        _ expression: ExprSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
    ) throws(SourceParseDiagnostic) -> ExprSyntax? {
        try (primitives ?? .init(model: nil)).oneOfArgument(in: expression) { scope.containsBinding(named: $0) }
    }

    /// The members `oneOf(s)` chooses among, for any Swift collection `s`: a set as it is, a range of integers as
    /// the formal range, an array as the set of its elements.
    func choiceDomain(_ syntax: ExprSyntax, scope: TypedFacadeScope) -> (domain: StateExpr, element: CompiledValueType)? {
        guard let value = decodeTypedFacadeValue(syntax, scope: scope) else { return nil }
        if case .integerRange = value { return (value, .int) }
        switch typedFacadeValueType(syntax, scope: scope) {
        case .set(let element)? where element.resolved:
            return (value, element)
        case .array(let element)? where element.resolved:
            let index = structuralBinderName(.expression, of: syntax)
            return (.setMap(.tupleDynamicAccess(value, .variable(index)), index, .domain(value)), element)
        default:
            return nil
        }
    }

    /// The action or function a call statement names: `name(...)` or `self.name(...)`.
    private static func instanceMethodName(_ callee: ExprSyntax) -> String? {
        let name: String
        if let reference = callee.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName.sourceIdentifierName
        } else if let member = callee.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            name = member.declName.baseName.sourceIdentifierName
        } else {
            return nil
        }
        return name
    }

    private func planStructHelperCall(
        _ call: FunctionCallExprSyntax, named name: String, methods: [FunctionDeclSyntax],
        caller: TypedFacadeScope, model: TypedFacadeScope
    ) -> AlgorithmParseBlock? {
        guard methods.count == 1, let method = methods.first, let body = method.body,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              method.signature.returnClause == nil, method.signature.effectSpecifiers == nil,
              method.genericParameterClause == nil, method.genericWhereClause == nil, method.attributes.isEmpty,
              !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else {
            rejectActionStatement(call, "Use a single non-generic mutating helper method with no result, throws, async or trailing closures.")
            return nil
        }
        let parameters = method.signature.parameterClause.parameters
        guard call.arguments.count == parameters.count else {
            rejectActionStatement(call, "The mutating helper '\(name)' takes \(parameters.count) arguments.")
            return nil
        }
        var scope = model
        var names: Set<String> = []
        var bindings: [(name: String, value: StateExpr)] = []
        for (parameter, argument) in zip(parameters, call.arguments) {
            let label = parameter.firstName.sourceIdentifierName
            let local = (parameter.secondName ?? parameter.firstName).sourceIdentifierName
            guard parameter.attributes.isEmpty, parameter.ellipsis == nil, parameter.defaultValue == nil,
                  !parameter.type.is(AttributedTypeSyntax.self), local != "_", names.insert(local).inserted,
                  argument.label?.sourceIdentifierName == (label == "_" ? nil : label),
                  let type = try? sourceTypeResolver.resolve(parameter.type), type.resolved,
                  let supplied = typedFacadeValueType(argument.expression, scope: caller), supplied == type,
                  let value = decodeTypedFacadeValue(argument.expression, scope: caller, expectedType: type) else {
                rejectActionStatement(argument, "Use the declared label and type for the value parameter '\(local)'. "
                    + "Mutating helper arguments cannot be variadic, defaulted, or inout.")
                return nil
            }
            let binder = structuralBinderName(.statement, of: parameter)
            bindings.append((binder, value))
            scope = scope.extending(
                binding: local, to: .variable(binder), shape: type,
                dependsOnChoice: caller.dependsOnChoice(value))
        }
        // Arguments read the caller's working state in source order. The helper sees only the model and its own bindings.
        return AlgorithmParseBlock(body.statements, scope: scope, helperName: name) { statements in
            .inlineStatements(bindings.reversed().reduce(statements) { body, binding in
                [.letBinding(variable: .local(binding.name), value: binding.value, body)]
            })
        }
    }

    private func rejectActionStatement(_ source: some SyntaxProtocol, _ message: String) {
        guard algorithmSourceDiagnostic == nil else { return }
        algorithmSourceDiagnostic = .init(message: message, source: source)
    }

    /// Decodes a lexical value. Algorithm declarations use it as an alias;
    /// step statements bind its value at that position in the transition.
    func parseFormalLet(
        _ declaration: VariableDeclSyntax,
        scope: TypedFacadeScope
    ) -> (name: String, value: StateExpr, shape: CompiledValueType?)? {
        guard declaration.bindingSpecifier.text == "let",
              declaration.bindings.count == 1,
              let binding = declaration.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let initializer = binding.initializer?.value else { return nil }
        let arrayType = localArrayType(binding)
        guard let value = decodeTypedFacadeValue(initializer, scope: scope, expectedType: arrayType,
                requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation))
        else { return nil }
        return (name, localArrayValue(value, type: arrayType, binding: binding),
            arrayType ?? typedFacadeValueType(initializer, scope: scope))
    }

    private func copyReference(_ expression: ExprSyntax, in scope: TypedFacadeScope) -> TokenSyntax? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) { return reference.baseName }
        if authoredField(expression, scope: scope) != nil {
            return expression.as(MemberAccessExprSyntax.self)?.declName.baseName
        }
        return nil
    }

    private func parseAlgorithmLeaf(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        scope: TypedFacadeScope,
        observeCopy: DirectCopyParserSyntax.CopyObserver?
    ) -> AlgorithmStatementModel? {
        switch construct {
        case .whenCondition:
            guard call.arguments.count == 1, call.arguments.first?.label == nil, call.trailingClosure == nil,
                  call.additionalTrailingClosures.isEmpty, let expression = call.arguments.first?.expression,
                  let condition = decodeAlgorithmStateExpression(expression, scope: scope)
            else { return nil }
            return .when(condition)
        case .assert:
            guard call.arguments.count == 1, call.arguments.first?.label == nil,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  let expression = call.arguments.first?.expression,
                  let condition = decodeAlgorithmStateExpression(expression, scope: scope)
            else { return nil }
            return .assert(condition)
        case .assign:
            if call.arguments.count == 2,
               let targetArgument = call.arguments.first, targetArgument.label == nil,
               let readArgument = call.arguments.last, readArgument.label?.text == "to",
               call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
               let copy = parseCopyAssignment(targetArgument.expression, readArgument.expression,
                 scope: scope, observeCopy: observeCopy) {
                return copy
            }
            let targetSyntax: ExprSyntax?
            let valueSyntax: ExprSyntax?
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.sourceIdentifierName == "swapAt" {
                // A swap assigns the receiver the sequence with two elements exchanged.
                guard call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
                      call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                      let receiver = member.base, case .array(let element) = typedFacadeValueType(receiver, scope: scope),
                      let target = algorithmTarget(receiver, scope: scope),
                      let first = call.arguments.first.flatMap({
                          typedSelection(of: target.expression, type: .array(element), at: $0.expression, scope: scope)
                      }),
                      let second = call.arguments.last.flatMap({
                          typedSelection(of: target.expression, type: .array(element), at: $0.expression, scope: scope)
                      })
                else { return nil }
                return .set(target: target, value: .tupleSwapping(target.expression, first.selector, second.selector))
            }
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
                guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
                let update = AlgorithmSourceConstruct.collectionUpdateExpressions[member.declName.baseName.sourceIdentifierName]
                if decodesHelperBody, call.arguments.count == 1, let argument = call.arguments.first, argument.label != nil,
                   let receiver = member.base, case .array(let element) = typedFacadeValueType(receiver, scope: scope),
                   let target = algorithmTarget(receiver, scope: scope) {
                    switch (update, argument.label?.text) {
                    case ("removing", "at"):
                        guard let selection = typedSelection(of: target.expression, type: .array(element),
                            at: argument.expression, scope: scope) else { return nil }
                        return .set(target: target, value: .tupleRemoving(target.expression, selection.selector))
                    case ("appending", "contentsOf"):
                        guard case .array = typedFacadeValueType(argument.expression, scope: scope),
                              let batch = decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: .array(element))
                        else { return nil }
                        return .set(target: target, value: .tupleConcatenate(target.expression, batch))
                    default: break
                    }
                }
                if let update, ["updatingValue", "removingValue"].contains(update) {
                    guard let receiver = member.base, let target = algorithmTarget(receiver, scope: scope),
                          let value = decodeDictionaryKeyChange(update, base: target.expression, arguments: call.arguments,
                            type: typedFacadeValueType(receiver, scope: scope), scope: scope)
                    else { return nil }
                    return .set(target: target, value: value)
                }
                guard call.arguments.count == 1, call.arguments.first?.label == nil else { return nil }
                targetSyntax = member.base
                valueSyntax = call.arguments.first?.expression
                if let name = update {
                    guard let receiver = member.base, let target = algorithmTarget(receiver, scope: scope),
                          let valueSyntax, let value = decodeCollectionUpdate(name, base: target.expression,
                            operand: valueSyntax, type: typedFacadeValueType(receiver, scope: scope), scope: scope)
                    else { return nil }
                    if member.declName.baseName.sourceIdentifierName == "insert",
                       let field = swiftAssumptionField(receiver, scope: scope), case .swiftSet = field.authored,
                       case .set(let elementType) = field.type,
                       let element = swiftAssumptionField(valueSyntax, scope: scope), element.type == elementType {
                        recordSwiftOperation(.setInsertion(target: field.field.name, element: element.field.name), at: call)
                    }
                    return .set(target: target, value: value)
                }
            } else {
                targetSyntax = call.arguments.first?.expression
                valueSyntax = call.arguments.first(where: { $0.label?.text == "to" })?.expression
            }
            guard let targetSyntax, let valueSyntax else { return nil }
            return parseValueAssignment(targetSyntax, valueSyntax, scope: scope)
        case .goto:
            guard let label = algorithmLabel(call.arguments.first?.expression) else { return nil }
            return .goto(.init(name: label))
        case .call:
            guard let target = procedureName(call.arguments.first?.expression, construct: "Call") else { return nil }
            let arguments = call.arguments.dropFirst().compactMap { argument in
                decodeAlgorithmStateExpression(argument.expression, scope: scope)
            }
            guard arguments.count == call.arguments.count - 1 else {
                algorithmParseFailure = "Call '\(target)' has an argument that is not a formal expression."
                return nil
            }
            return .call(target: target, arguments: arguments)
        case .return:
            guard call.arguments.isEmpty else {
                algorithmParseFailure = "Return takes no arguments."
                return nil
            }
            return .return
        case .stop:
            return .stop
        case .skip:
            return .skip
        default:
            return nil
        }
    }

    private func planAlgorithmStatement(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        scope: TypedFacadeScope,
        observeCopy: DirectCopyParserSyntax.CopyObserver?
    ) -> AlgorithmStatementParse? {
        switch construct {
        case .ifElse:
            return planConditional(call, scope: scope)
        case .either:
            return planEither(call, scope: scope)
        case .choose:
            guard let closure = call.trailingClosure,
                  !call.arguments.isEmpty
            else { return nil }
            let choices = closureParameterNames(in: closure)
            guard choices.count == call.arguments.count else { return nil }
            let domains = call.arguments.map(\.expression).compactMap { syntax -> StateExpr? in
                finiteAlgorithmDomain(syntax).map { .setLiteral($0.values.map(StateExpr.value)) }
                    ?? parseIntegerClosedRange(syntax).map { .integerRange(.int($0.lowerBound), .int($0.upperBound)) }
            }
            guard domains.count == choices.count else { return nil }
            let replacements = choices.indices.map { structuralBinderName(.statement, of: call, ordinal: $0) }
            let choiceBindings = choices.indices.map { index in
                (sourceName: choices[index], value: StateExpr.variable(replacements[index]))
            }
            return .body(closure.statements, scope.extending(bindings: choiceBindings)) { body in
                var nested = body
                for index in choices.indices.reversed() {
                    nested = [.choose(variable: replacements[index], domain: domains[index], nested)]
                }
                return .complete(nested[0])
            }
        case .with:
            guard let closure = call.trailingClosure
            else { return nil }
            let sources = call.arguments.compactMap { algorithmWithSource($0.expression, scope: scope) }
            guard sources.count == call.arguments.count else { return nil }
            let selectedShapes = call.arguments.map {
                typedFacadeValueType($0.expression, scope: scope)?.selectedElement
            }
            let bindings = closureParameterNames(in: closure)
            switch (sources.count, bindings.count) {
            case (1, 1):
                let replacement = structuralBinderName(.statement, of: call)
                let boundScope = scope.extending(binding: bindings[0], to: .variable(replacement), shape: selectedShapes[0])
                return .body(closure.statements, boundScope) { .complete(.with(variable: replacement, source: sources[0], $0)) }
            case (1, 2):
                // `With(SetExpr<Pair<A, B>>) { first, second in ... }` is
                // PlusCal's `with <<first, second>> \in Pairs`. Keep one
                // formal selection, then bind both tuple positions inside its
                // scope so every source path retains the same tuple binding.
                let tupleBinding = structuralBinderName(.statement, of: call)
                let firstBinding = structuralBinderName(.statement, of: call, ordinal: 1)
                let secondBinding = structuralBinderName(.statement, of: call, ordinal: 2)
                let pairScope = scope.extending(bindings: [
                        (sourceName: bindings[0], value: .variable(firstBinding)),
                        (sourceName: bindings[1], value: .variable(secondBinding))
                    ])
                return .body(closure.statements, pairScope) { body in
                    let second = AlgorithmStatementModel.letBinding(variable: .local(secondBinding),
                        value: .tupleAccess(.variable(tupleBinding), 2), body)
                    let first = AlgorithmStatementModel.letBinding(variable: .local(firstBinding),
                        value: .tupleAccess(.variable(tupleBinding), 1), [second])
                    return .complete(.with(variable: tupleBinding, source: sources[0], [first]))
                }
            default:
                guard sources.count == bindings.count, (1...4).contains(sources.count) else {
                    algorithmParseFailure = "What failed: With binding pattern. Where: With closure. "
                        + "Expected one binding, a two-member Pair pattern, or one formal source per binding (up to four); "
                        + "found \(bindings.count) binding(s) and \(sources.count) source(s). "
                        + "Next safe action: use independent With sources or a Pair."
                    return nil
                }
                let replacements = bindings.indices.map { structuralBinderName(.statement, of: call, ordinal: $0) }
                var boundScope = scope
                for (index, binding) in bindings.enumerated() {
                    boundScope = boundScope.extending(binding: binding,
                        to: .variable(replacements[index]),
                        shape: selectedShapes[index])
                }
                return .body(closure.statements, boundScope) { body in
                    var nested = body
                    for index in bindings.indices.reversed() {
                        nested = [.with(variable: replacements[index], source: sources[index], nested)]
                    }
                    return .complete(nested[0])
                }
            }
        case .letBinding:
            guard let valueSyntax = call.arguments.first?.expression,
                  let value = decodeAlgorithmStateExpression(valueSyntax, scope: scope),
                  let closure = call.trailingClosure,
                  let bound = closureParameterNames(in: closure).first
            else { return nil }
            let replacement = structuralBinderName(.statement, of: call)
            let shape = typedFacadeValueType(valueSyntax, scope: scope)
            let boundScope = scope.extending(binding: bound, to: .variable(replacement), shape: shape)
            return .body(closure.statements, boundScope) { .complete(.letBinding(variable: .local(replacement), value: value, $0)) }
        default:
            return parseAlgorithmLeaf(call, construct: construct, scope: scope, observeCopy: observeCopy)
                .map(AlgorithmStatementParse.complete)
        }
    }

    private func planConditional(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementParse? {
        var calls = [call]
        var first = call
        while let member = first.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "ElseIf",
              let previous = member.base?.as(FunctionCallExprSyntax.self) {
            calls.append(previous)
            first = previous
        }
        guard AlgorithmSourceConstruct.referenceName(in: first.calledExpression) == "If" else { return nil }
        let ordered = Array(calls.reversed())
        var arms: [(StateExpr, [AlgorithmStatementModel])] = []

        func nextArm(_ index: Int) -> AlgorithmStatementParse? {
            let arm = ordered[index]
            guard let argument = arm.arguments.first, argument.label == nil,
                  let condition = decodeAlgorithmStateExpression(argument.expression, scope: scope),
                  let closure = arm.trailingClosure else { return nil }
            return .body(closure.statements, scope) { statements in
                arms.append((condition, statements))
                let extra = arm.arguments.dropFirst()
                guard extra.allSatisfy({ $0.label?.text == "else" }),
                      arm.additionalTrailingClosures.allSatisfy({ $0.label.text == "else" }),
                      extra.count + arm.additionalTrailingClosures.count <= 1 else { return nil }
                if !extra.isEmpty || !arm.additionalTrailingClosures.isEmpty {
                    guard arms.count == ordered.count,
                          let fallback = arm.additionalTrailingClosures.first?.closure ?? extra.first?.expression.as(ClosureExprSyntax.self)
                    else { return nil }
                    return .body(fallback.statements, scope) { .complete(.conditional(arms, otherwise: $0)) }
                }
                if arms.count < ordered.count { return nextArm(index + 1) }
                return .complete(.conditional(arms, otherwise: []))
            }
        }
        return nextArm(0)
    }

    private struct SwiftIfConditions {
        let predicate: StateExpr
        let choices: [(variable: String, source: StateExpr)]
        let observesChoice: Bool

        func branch(_ body: [AlgorithmStatementModel], otherwise fallback: [AlgorithmStatementModel]) -> AlgorithmStatementModel {
            choices.reversed().reduce(.ifElse(predicate, body, fallback)) { branch, choice in
                .with(variable: choice.variable, source: choice.source, [branch])
            }
        }
    }

    private func parseSwiftIfConditions(
        _ elements: ConditionElementListSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
    ) -> SwiftIfConditions? {
        var prefix: StateExpr?
        var choices: [(variable: String, source: StateExpr)] = []
        var observesChoice = false
        for element in elements {
            guard case .expression(let syntax) = element.condition else {
                rejectActionStatement(element, "An `if` in a step tests Boolean conditions; it binds no value.")
                return nil
            }
            do {
                if let argument = try parseChoiceArgument(syntax, scope: scope, primitives: primitives) {
                    guard let choice = choiceDomain(argument, scope: scope), choice.element == .bool else {
                        rejectActionStatement(syntax, "An `if` condition must choose from a collection of Boolean values.")
                        return nil
                    }
                    // A false prefix reaches the else arm once. A reached empty domain has no successor.
                    let source = prefix.map { StateExpr.ifThenElse($0, choice.domain, .setLiteral([.bool(false)])) }
                        ?? choice.domain
                    let variable = structuralBinderName(.expression, of: syntax)
                    choices.append((variable, source))
                    prefix = .variable(variable)
                    observesChoice = true
                    continue
                }
            } catch {
                algorithmSourceDiagnostic = error
                return nil
            }
            guard let predicate = decodeAlgorithmStateExpression(syntax, scope: scope) else {
                rejectActionStatement(element, "An `if` in a step tests Boolean conditions; it binds no value.")
                return nil
            }
            prefix = prefix.map { .and($0, predicate) } ?? predicate
            observesChoice = observesChoice || scope.dependsOnChoice(predicate)
        }
        guard let prefix else { return nil }
        return .init(predicate: prefix, choices: choices, observesChoice: observesChoice)
    }

    /// Keep a later arm's choices inside the preceding arm's fallback.
    private func planIfStatement(
        _ statement: IfExprSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
    ) -> AlgorithmStatementParse? {
        var arms: [(SwiftIfConditions, [AlgorithmStatementModel])] = []

        // Record which arm a choice reached without evaluating its condition again.
        func marked(_ statements: [AlgorithmStatementModel], at site: TokenSyntax,
                    through end: some SyntaxProtocol) -> [AlgorithmStatementModel] {
            guard let offset = locateArm(site, from: site, through: end) else { return statements }
            return [.when(.bool(true), armOffset: offset)] + statements
        }

        func complete(otherwise fallback: [AlgorithmStatementModel]) -> AlgorithmStatementParse {
            let nested = arms.reversed().reduce(fallback) { tail, arm in
                [arm.0.branch(arm.1, otherwise: tail)]
            }
            return .inlineStatements(nested)
        }

        func nextArm(_ arm: IfExprSyntax, followsChoice: Bool = false) -> AlgorithmStatementParse? {
            guard let conditions = parseSwiftIfConditions(arm.conditions, scope: scope, primitives: primitives)
            else { return nil }
            let observesChoice = followsChoice || conditions.observesChoice
            return .body(arm.body.statements, scope) { statements in
                let selected = observesChoice ? marked(statements, at: arm.ifKeyword, through: arm.conditions) : statements
                arms.append((conditions, selected))
                switch arm.elseBody {
                case .ifExpr(let next)?: return nextArm(next, followsChoice: observesChoice)
                case .codeBlock(let fallback)?:
                    return .body(fallback.statements, scope) { statements in
                        let branch = observesChoice
                            ? arm.elseKeyword.map { marked(statements, at: $0, through: $0) } ?? statements
                            : statements
                        return complete(otherwise: branch)
                    }
                case nil: return complete(otherwise: [])
                }
            }
        }
        return nextArm(statement)
    }

    /// `switch v { case .a, .b: ... default: ... }`: a conditional with one arm for each case. Over an enum whose
    /// cases carry payloads, an arm tests the tag and binds each payload value its pattern names.
    private func planSwitchStatement(_ choice: SwitchExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementParse? {
        struct Arm {
            let condition: StateExpr
            let scope: TypedFacadeScope
            let bindings: [(name: String, value: StateExpr)]
            let statements: CodeBlockItemListSyntax
        }
        func failure(_ source: some SyntaxProtocol, _ reason: String) -> AlgorithmStatementParse? {
            rejectActionStatement(source, reason)
            return nil
        }
        // A case whose only statement is `break` does nothing.
        func body(_ statements: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax {
            guard statements.count == 1, case .stmt(let only)? = statements.first?.item,
                  only.is(BreakStmtSyntax.self) else { return statements }
            return []
        }
        guard let subject = decodeAlgorithmStateExpression(choice.subject, scope: scope) else { return nil }
        let subjectType = typedFacadeValueType(choice.subject, scope: scope)
        var variant: CompiledVariantType?
        if case .named(let name)? = subjectType { variant = sourceTypeResolver.enums.variants[name] }
        var arms: [Arm] = []
        var fallback: CodeBlockItemListSyntax?
        for item in choice.cases {
            guard let branch = item.as(SwitchCaseSyntax.self) else {
                return failure(item, "A `switch` in a step has no `#if` among its cases.")
            }
            if branch.label.is(SwitchDefaultLabelSyntax.self) {
                fallback = body(branch.statements)
                continue
            }
            guard let label = branch.label.as(SwitchCaseLabelSyntax.self),
                  label.caseItems.allSatisfy({ $0.whereClause == nil }) else {
                return failure(branch.label, "A case of a `switch` in a step names values, with no `where`.")
            }
            if let variant {
                guard label.caseItems.count == 1, let caseItem = label.caseItems.first,
                      let pattern = variantPattern(caseItem.pattern),
                      let declared = variant.variantCase(named: pattern.caseName),
                      pattern.payload.count == declared.payload.count || pattern.bare,
                      !pattern.payload.contains(where: { if case .compared = $0 { true } else { false } }) else {
                    return failure(label, "Each case of a `switch` over \(variant.name) names one of its cases, "
                        + "as in `case .node(let left, _, let right):`, binding each payload value or `_`.")
                }
                // The generated machine reads a payload only through Swift's own `switch`, so the test is a switch
                // to a Boolean, and each payload value is the one element of a switch to a set.
                func armSwitch(_ body: (CompiledVariantCase) -> (bindings: [String?], value: StateExpr)) -> StateExpr {
                    .variantSwitch(subject, variant.cases.map { other in
                        let arm = body(other)
                        return .init(caseName: other.name, labels: other.labels, bindings: arm.bindings, body: arm.value,
                            tag: other.tag, tagField: other.tagField)
                    })
                }
                let unbound = { (other: CompiledVariantCase) in [String?](repeating: nil, count: other.payload.count) }
                let condition = armSwitch { (unbound($0), .bool($0.name == declared.name)) }
                var armScope = scope
                var bindings: [(name: String, value: StateExpr)] = []
                for (index, name) in pattern.bindings(declared).enumerated() {
                    guard let name else { continue }
                    let binder = structuralBinderName(.statement, of: caseItem, ordinal: 2 * index)
                    let payload = structuralBinderName(.statement, of: caseItem, ordinal: 2 * index + 1)
                    bindings.append((binder, armSwitch { other in
                        guard other.name == declared.name else { return (unbound(other), .setLiteral([])) }
                        var named = unbound(other)
                        named[index] = payload
                        return (named, .setLiteral([.variable(payload)]))
                    }))
                    armScope = armScope.extending(binding: name, to: .variable(binder), shape: declared.payload[index])
                }
                arms.append(.init(condition: condition, scope: armScope, bindings: bindings,
                    statements: body(branch.statements)))
                continue
            }
            var condition: StateExpr?
            for caseItem in label.caseItems {
                guard let syntax = caseItem.pattern.as(ExpressionPatternSyntax.self)?.expression,
                      let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: subjectType) else {
                    return failure(caseItem, "A case of a `switch` in a step names values of the subject's type.")
                }
                let test = StateExpr.equal(subject, value)
                condition = condition.map { .or($0, test) } ?? test
            }
            guard let condition else { return nil }
            arms.append(.init(condition: condition, scope: scope, bindings: [], statements: body(branch.statements)))
        }
        guard !arms.isEmpty else { return failure(choice, "A `switch` in a step names at least one case.") }
        var parsed: [(StateExpr, [AlgorithmStatementModel])] = []

        func nextArm(_ index: Int) -> AlgorithmStatementParse? {
            guard index < arms.count else {
                guard let fallback else { return .complete(.conditional(parsed, otherwise: [])) }
                return .body(fallback, scope) { .complete(.conditional(parsed, otherwise: $0)) }
            }
            let arm = arms[index]
            return .body(arm.statements, arm.scope) { statements in
                var bound = statements
                for binding in arm.bindings.reversed() {
                    bound = [.with(variable: binding.name, source: binding.value, bound)]
                }
                parsed.append((arm.condition, bound))
                return nextArm(index + 1)
            }
        }
        return nextArm(0)
    }

    private func planEither(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementParse? {
        if call.arguments.isEmpty, call.additionalTrailingClosures.isEmpty, let alternatives = call.trailingClosure {
            var items = alternatives.statements.makeIterator()
            var branches: [[AlgorithmStatementModel]] = []

            func nextBranch() -> AlgorithmStatementParse? {
                guard let item = items.next() else {
                    guard branches.count >= 2, alternatives.signature == nil else {
                        algorithmSourceDiagnostic = .init(message: "Give Either at least two When alternatives.", source: alternatives)
                        return nil
                    }
                    return .complete(.guardedChoice(branches[0], branches[1], remaining: Array(branches.dropFirst(2))))
                }
                guard let branch = item.item.as(FunctionCallExprSyntax.self),
                      AlgorithmSourceConstruct(branch.calledExpression) == .choiceArm,
                      let body = branch.trailingClosure, body.signature == nil,
                      branch.additionalTrailingClosures.isEmpty, !branch.arguments.isEmpty,
                      branch.arguments.allSatisfy({ $0.label == nil }) else {
                    algorithmSourceDiagnostic = .init(message: "Each alternative in Either needs a When condition and a body.", source: item)
                    return nil
                }
                var guards: [AlgorithmStatementModel] = []
                for argument in branch.arguments {
                    guard let predicate = decodeAlgorithmStateExpression(argument.expression, scope: scope) else { return nil }
                    guards.append(.when(predicate, armOffset: guards.isEmpty ? locateArm(branch) : nil))
                }
                return .body(body.statements, scope) { updates in
                    branches.append(guards + updates)
                    return nextBranch()
                }
            }
            return nextBranch()
        }
        guard let first = call.trailingClosure else { return nil }
        return .body(first.statements, scope) { first in
            guard let second = call.additionalTrailingClosures.first?.closure
                ?? call.arguments.first(where: { $0.label?.text == "or" })?.expression.as(ClosureExprSyntax.self)
            else { return nil }
            return .body(second.statements, scope) { .complete(.either(first, $0)) }
        }
    }

    private func algorithmWithSource(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        finiteAlgorithmDomain(syntax).map { domain in
            StateExpr.setLiteral(domain.values.map(StateExpr.value))
        } ?? decodeAlgorithmStateExpression(syntax, scope: scope)
    }

    private func parseAlgorithmActionConstraint(
        _ call: FunctionCallExprSyntax, scope: TypedFacadeScope
    ) -> ModelPredicateClause? {
        let arguments = Array(call.arguments)
        guard arguments.count == 1, arguments[0].label?.text == "on",
              let value = decodeTypedFacadeValue(arguments[0].expression, scope: scope),
              let closure = call.trailingClosure, closure.statements.count == 1,
              case .expr(let body) = closure.statements.first?.item else {
            algorithmParseFailure = "ActionConstraint requires one typed value and a two-parameter predicate closure."
            return nil
        }
        let parameters = closureParameterNames(in: closure)
        guard parameters.count == 2, Set(parameters).count == 2 else {
            algorithmParseFailure = "ActionConstraint requires distinct before and after parameters."
            return nil
        }
        let shape = typedFacadeValueType(arguments[0].expression, scope: scope)
        let nested = scope.extending(binding: parameters[0], to: value, shape: shape)
            .extending(binding: parameters[1], to: .nextState(value), shape: shape)
        guard let predicate = decodeTypedFacadeValue(body, scope: nested) else {
            algorithmParseFailure = "ActionConstraint requires a supported Boolean transition predicate."
            return nil
        }
        return .init(predicate, sourceOffset: call.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    private func decodeAlgorithmStateExpression(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        decodeTypedFacadeValue(syntax, scope: scope)
    }

    /// Parses a bounded statement macro in the lexical scope of its invocation.
    private func parseMacroInvocation(
        _ expression: ExprSyntax,
        macros: [String: AlgorithmMacroDefinition],
        scope: TypedFacadeScope
    ) -> [AlgorithmStatementModel]? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let name = AlgorithmSourceConstruct.referenceName(in: call.calledExpression),
              let macro = macros[name]
        else { return nil }

        guard call.arguments.count == macro.parameters.count else {
            algorithmParseFailure = "Statement macro '\(name)' expects \(macro.parameters.count) arguments but received \(call.arguments.count)."
            return nil
        }
        var arguments: [StateExpr] = []
        for (index, argumentSyntax) in call.arguments.enumerated() {
            guard let argument = decodeAlgorithmStateExpression(argumentSyntax.expression, scope: scope) else {
                algorithmParseFailure = "Statement macro '\(name)' argument \(index + 1) is not a formal expression. Use an expression understood by the SwiftTLA DSL."
                return nil
            }
            arguments.append(argument)
        }
        for (parameter, argument) in zip(macro.parameters, arguments) {
            let isVariable: Bool
            if case .variable = argument { isVariable = true } else { isVariable = false }
            guard !macro.assignmentParameters.contains(parameter) || isVariable else {
                algorithmParseFailure = "What failed: statement macro '\(name)' assigns through parameter '\(parameter)'. "
                    + "Where: its invocation argument. Expected a formal variable assignment target; found \(argument). "
                    + "Next safe action: pass an authored State field or a process localVar, "
                    + "or make the parameter read-only in the macro body."
                return nil
            }
        }
        return AlgorithmStatementModel.expandingStatementMacro(
            macro.statements, parameters: macro.formalNames, arguments: arguments)
    }

    private func macroAssigns(
        to parameter: String,
        in statements: [AlgorithmStatementModel]
    ) -> Bool {
        for statement in statements {
            switch statement {
            case .rejected:
                continue
            case .set(let target, _):
                if target.root == parameter { return true }
            case .parallel(let assignments):
                if assignments.contains(where: { $0.target.root == parameter }) { return true }
            case .letBinding(let definition, _, let body):
                if definition.writeTarget == parameter { return true }
                if definition.name != parameter, macroAssigns(to: parameter, in: body) { return true }
            case .with(let binder, _, let body),
                 .choose(let binder, _, let body):
                if binder == parameter { continue }
                if macroAssigns(to: parameter, in: body) { return true }
            case .ifElse(_, let then, let otherwise):
                if macroAssigns(to: parameter, in: then) || macroAssigns(to: parameter, in: otherwise) { return true }
            case .either(let first, let second):
                if macroAssigns(to: parameter, in: first) || macroAssigns(to: parameter, in: second) { return true }
            case .when, .assert, .call, .goto, .return, .stop, .skip:
                continue
            }
        }
        return false
    }

    private func algorithmTarget(
        _ expression: ExprSyntax?,
        scope: TypedFacadeScope
    ) -> AlgorithmLValueModel? {
        guard let expression else { return nil }
        if let field = authoredField(expression, scope: scope) { return .root(field.0) }
        // Plain Swift `dict[key]!.field = v` and `dict[k]![k2]! = v` write through the unwrapped entry.
        if decodesHelperBody, let unwrap = expression.as(ForceUnwrapExprSyntax.self),
           unwrap.expression.is(SubscriptCallExprSyntax.self) {
            return algorithmTarget(unwrap.expression, scope: scope)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           case .dictionary = typedFacadeValueType(subscriptCall.calledExpression, scope: scope),
           let base = algorithmTarget(subscriptCall.calledExpression, scope: scope),
           case .functionApply(_, let key) = decodeTypedFacadeValue(expression, scope: scope) {
            return .function(base: base, key: key)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           case .array = typedFacadeValueType(subscriptCall.calledExpression, scope: scope),
           let base = algorithmTarget(subscriptCall.calledExpression, scope: scope),
           case .tupleDynamicAccess(_, let index) = decodeTypedFacadeValue(expression, scope: scope) {
            return .element(base: base, index: index)
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            if let bound = scope.value(for: reference) {
                guard case .variable(let root) = bound else { return nil }
                return .root(root)
            }
            return .root(reference.baseName.sourceIdentifierName)
        }
        if let access = expression.as(MemberAccessExprSyntax.self),
           let base = access.base,
           let type = typedFacadeValueType(base, scope: scope),
           let target = algorithmTarget(base, scope: scope) {
            let name = access.declName.baseName.sourceIdentifierName
            if let field = type.recordFields?.first(where: { $0.name == name }) { return .field(target, field.name) }
        }
        if let access = expression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.sourceIdentifierName == "algorithmLValue",
           let base = access.base?.as(DeclReferenceExprSyntax.self) {
            if let bound = scope.value(for: base) {
                guard case .variable(let root) = bound else { return nil }
                return .root(root)
            }
            return .root(base.baseName.sourceIdentifierName)
        }
        return nil
    }

    private func algorithmLabel(_ expression: ExprSyntax?) -> String? {
        guard let label = registeredStringEnumCase(expression) else {
            let source = expression?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? "missing"
            algorithmParseFailure = "Algorithm control label '\(source)' must be a qualified case of a registered String-backed enum."
            return nil
        }
        return label
    }

    private func procedureName(_ expression: ExprSyntax?, construct: String) -> String? {
        if let name = registeredStringEnumCase(expression) { return name }
        guard let expression,
              let access = expression.as(MemberAccessExprSyntax.self),
              let type = access.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else {
            let source = expression?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? "missing"
            algorithmParseFailure = "\(construct) procedure name '\(source)' must be a qualified enum case."
            return nil
        }
        guard let definition = enumDefinition(named: type) else {
            algorithmParseFailure = "\(construct) procedure-name enum '\(type)' is not registered."
            return nil
        }
        let member = access.declName.baseName.sourceIdentifierName
        guard let value = definition.value(named: member) else {
            algorithmParseFailure = "\(construct) procedure name '\(member)' is not declared in registered enum '\(type)'."
            return nil
        }
        algorithmParseFailure = "\(construct) procedure name '\(type).\(member)' must have a String raw value; found \(value)."
        return nil
    }

    func finiteAlgorithmDomain(_ expression: ExprSyntax) -> (typeName: String, values: [TLAValue])? {
        guard let access = expression.as(MemberAccessExprSyntax.self),
              access.declName.baseName.sourceIdentifierName == "all",
              let type = access.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              let values = enumDefinition(named: type)?.finiteValues, !values.isEmpty
        else { return nil }
        return (type, values)
    }

}

import SwiftTLA
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftBasicFormat

extension ParserSession {

    /// Registers each Configuration input as a parameter, in declaration order.
    func registerConfigurationParameters(into components: inout TLASpec) {
        for field in configurationFields {
            let reference = ParameterReference(name: field.name, tlaName: field.tlaName, displayLabel: field.displayLabel,
                sourceOffset: field.identifier.positionAfterSkippingLeadingTrivia.utf8Offset, sourceLength: field.identifier.trimmedLength.utf8Length)
            guard let shape = try? field.resolvedType(using: sourceTypeResolver) else {
                components.diagnostics.append(.init(message: "Invalid Configuration input type.", source: field.identifier))
                continue
            }
            var domainScope = sourceScope
            if let dependency = field.domainDependency {
                guard let earlier = configurationParameters[configurationFields[dependency.input].name] else {
                    components.diagnostics.append(.init(
                        message: "The domain input must be an earlier Configuration field.",
                        source: field.identifier
                    ))
                    continue
                }
                domainScope = domainScope.extending(binding: dependency.binder, to: .parameter(earlier.reference), shape: earlier.type)
            }
            // A field without `@In` has no domain: its value is always given.
            var domain: StateExpr?
            if let syntax = field.configurationDomain {
                // `@In(values)` means what it means on a parameter: a finite collection of the field's type.
                guard let choice = choiceDomain(syntax, scope: domainScope), choice.element == shape else {
                    components.diagnostics.append(.init(
                        message: "The values in `@In` on '\(field.name)' are a finite collection of the field's type.", source: syntax))
                    continue
                }
                domain = choice.domain
            }
            components.parameters.append(.init(reference: reference, swiftType: field.type, domain: domain,
                typeModelValues: typeModelValues(of: shape)))
            configurationParameters[field.name] = (reference, shape)
            if authoredState.namesFieldsBare {
                sourceScope = sourceScope.extending(binding: field.name, to: .parameter(reference), shape: shape)
            }
        }
    }

    /// The model values of every finite enum `type` holds, in name order.
    func typeModelValues(of type: CompiledValueType) -> [String] {
        var members: [CompiledValue] = []
        var pending = [type]
        while let type = pending.popLast() {
            members += sourceTypeResolver.enums.declaredMembers(of: type) ?? []
            pending.append(contentsOf: type.components)
        }
        return CompiledValue.modelValueNames(in: members).sorted()
    }

    /// Registers each authored State field as a variable and declares it in the source scope.
    func registerAuthoredFields(into components: inout TLASpec, reserving actions: Set<String>) {
        let fields = authoredStateFields.map { ($0.field.tlaName ?? $0.field.name, $0.field.tlaName != nil, Model.Field.Storage.state) }
        let spellings = Name.fieldSpellings(fields, reserving: actions)
        defer { initializingStateField = nil }
        for (index, entry) in authoredStateFields.enumerated() {
            initializingStateField = index
            let field = entry.field
            // A struct model's `#anyOf(values)` takes any Swift collection, as `#oneOf` in an action does.
            let initialization = entry.isDomain
                ? choiceDomain(entry.input, scope: sourceScope).map { VariableInitialization.memberOf($0.domain) }
                : decodeTypedFacadeValue(entry.input, scope: sourceScope, expectedEnumType: field.type)
                    .map(VariableInitialization.expression)
            guard let initialization else {
                components.diagnostics.append(.init(message: "Unsupported initializer for State.\(field.name).", source: entry.input))
                continue
            }
            let storage = sourceTypeResolver.normalizedStateType(field.type, resolved: entry.type)
            let spelling = spellings[index] == field.name ? field.tlaName : spellings[index]
            components.variables.append(.init(name: field.name, initialization: initialization, tlaName: spelling,
                displayLabel: field.displayLabel, generatedSwiftType: entry.authored?.isCollection == true ? field.type : storage.spelling,
                resolvedValueType: storage.resolved, authoredSwiftType: entry.authored, origin: .source))
            declarationLocations.state[field.name, default: []].append(field.identifier.positionAfterSkippingLeadingTrivia.utf8Offset)
            sourceScope = sourceScope.declaringField(authoredState.namesFieldsBare ? field.name : nil,
                root: field.name, shape: entry.type)
        }
    }

    /// Reads a model constant, `static let name = value`, into the scope its uses resolve in.
    func parseLocalDeclaration(_ declaration: VariableDeclSyntax, into components: inout TLASpec) {
        for binding in declaration.bindings {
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
            if let value = decodeTypedFacadeValue(initializer, scope: sourceScope,
                requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation)) {
                sourceScope = sourceScope.extending(binding: sourceName, to: value,
                    shape: typedFacadeValueType(initializer, scope: sourceScope))
            } else if let call = initializer.as(FunctionCallExprSyntax.self) {
                let calledName = call.calledExpression.trimmedDescription
                components.diagnostics.append(.init(
                    message: "Model source cannot call unsupported function '\(calledName)'.",
                    source: call,
                    expected: "a supported SwiftTLA model expression",
                    actual: "no model-expression contract for '\(calledName)'",
                    nextSafeAction: "Replace this call with a supported model expression; "
                        + "Swift function bodies are not imported into generated machines or TLA+."
                ))
            } else {
                components.diagnostics.append(.init(
                    message: "Specification body contains an unsupported local declaration.",
                    source: binding
                ))
            }
        }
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

    func closureParameterNames(in closure: ClosureExprSyntax) -> [String] {
        ModelSpecificationSyntax.parameterNames(in: closure)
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

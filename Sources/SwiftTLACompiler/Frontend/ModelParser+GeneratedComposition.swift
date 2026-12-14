import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

extension ParserSession {
    func parseGeneratedModelInstance(
        _ call: FunctionCallExprSyntax, named name: String, into components: inout TLASpec
    ) -> ParsedGeneratedModelInstance? {
        guard call.arguments.count == 1,
              let argument = call.arguments.first, argument.label?.text == "of",
              let metatype = argument.expression.as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.sourceIdentifierName == "self",
              let type = metatype.base,
              let typePath = Self.sourceTypePath(type), !typePath.isEmpty,
              let body = call.trailingClosure, call.additionalTrailingClosures.isEmpty else {
            components.diagnostics.append(.init(
                message: "A generated-model Instance requires a static model type and Bind key paths.", source: call))
            return nil
        }
        var bindings: [GeneratedModelFieldBinding] = []
        var seen: Set<String> = []
        for statement in body.statements {
            guard case .expr(let expression) = statement.item,
                  let binding = expression.as(FunctionCallExprSyntax.self),
                  compilerGrammarName(in: binding.calledExpression) == "Bind",
                  binding.arguments.count == 2,
                  let target = binding.arguments.first,
                  let field = generatedFieldName(target.expression),
                  let value = binding.arguments.last,
                  value.label?.text == "to" || value.label?.text == "projecting",
                  let source = decodeTypedFacadeValue(value.expression, scope: sourceScope),
                  seen.insert(field).inserted else {
                components.diagnostics.append(.init(
                    message: "Instance bindings require distinct Bind(\\.field, to: typedValue) entries.",
                    source: statement))
                return nil
            }
            declarationLocations.properties["generatedModelInstances.\(name).bindings.\(field)", default: []].append(
                value.expression.positionAfterSkippingLeadingTrivia.utf8Offset)
            let projected = value.label?.text == "projecting"
            bindings.append(.init(fieldName: field, source: source, projected: projected,
                valueType: projected ? nil : enumValueType(value.expression)))
        }
        return .init(name: name, targetModelType: typePath.joined(separator: "."), fieldBindings: bindings)
    }

    func parseGeneratedModelRefinement(
        _ call: FunctionCallExprSyntax, named name: String, into components: inout TLASpec
    ) -> ParsedGeneratedModelRefinement? {
        let labels: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "label" }
        let label = labels.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        let behaviors: [LabeledExprSyntax] = call.arguments.filter { $0.label?.text == "behavior" }
        let behavior = behaviors.first?.expression.as(MemberAccessExprSyntax.self)
            .flatMap { ModelBehavior(rawValue: $0.declName.baseName.sourceIdentifierName) }
        guard call.arguments.count == 1 + labels.count + behaviors.count,
              labels.isEmpty || (labels.count == 1 && label?.isEmpty == false),
              behaviors.isEmpty || (behaviors.count == 1 && behavior != nil),
              let instanceArgument = call.arguments.first(where: { $0.label?.text == "instance" }),
              let reference = instanceArgument.expression.as(DeclReferenceExprSyntax.self),
              let instance = specBindings.generatedInstances[reference.baseName.sourceIdentifierName],
              let body = call.trailingClosure, call.additionalTrailingClosures.isEmpty else {
            components.diagnostics.append(.init(
                message: "A generated-model Refinement requires a declared Instance and Map key paths.",
                source: call))
            return nil
        }
        var mappings: [GeneratedModelFieldBinding] = []
        var seen: Set<String> = []
        for statement in body.statements {
            guard case .expr(let expression) = statement.item,
                  let mapping = expression.as(FunctionCallExprSyntax.self),
                  compilerGrammarName(in: mapping.calledExpression) == "Map",
                  mapping.arguments.count == 2 || mapping.arguments.count == 3,
                  let target = mapping.arguments.first,
                  let field = generatedFieldName(target.expression),
                  let value = mapping.arguments.dropFirst().first,
                  value.label?.text == "from" || value.label?.text == "projecting",
                  let source = generatedSourceFieldName(value.expression).map(StateExpr.variable)
                    ?? decodeTypedFacadeValue(value.expression, scope: sourceScope) else {
                components.diagnostics.append(.init(
                    message: "Refinement mappings require distinct Map(\\.field, from: typedValue) entries.",
                    source: statement))
                return nil
            }
            let inferredProjection = value.label?.text == "projecting"
            let projection = mapping.arguments.dropFirst(2).first
            guard
                  (projection == nil && mapping.arguments.count == 2)
                    || (!inferredProjection && projection?.label?.text == "projecting" && mapping.arguments.count == 3),
                  projection == nil || projection?.expression.as(MemberAccessExprSyntax.self)?
                    .declName.baseName.sourceIdentifierName == "self",
                  seen.insert(field).inserted else {
                components.diagnostics.append(.init(
                    message: "Refinement mappings require distinct Map(\\.field, from: typedValue) entries.",
                    source: statement))
                return nil
            }
            declarationLocations.properties["generatedRefinements.\(name).mappings.\(field)", default: []].append(
                value.expression.positionAfterSkippingLeadingTrivia.utf8Offset)
            let projected = inferredProjection || projection != nil
            mappings.append(.init(fieldName: field, source: source, projected: projected,
                valueType: projected ? nil : enumValueType(value.expression)))
        }
        declarationLocations.properties["generatedRefinements.\(name)", default: []].append(
            call.positionAfterSkippingLeadingTrivia.utf8Offset)
        return .init(name: name, reference: .init(name: name, displayLabel: label),
            instanceName: instance.name, behavior: behavior ?? .specification, fieldMappings: mappings)
    }

    /// The enum type of a value passed unconverted to the abstract model. Only an enum needs it: its literal's formal
    /// encoding (a string or a model value) does not say which Swift enum it belongs to.
    private func enumValueType(_ expression: ExprSyntax) -> CompiledValueType? {
        guard case .named(let name)? = typedFacadeValueType(expression, scope: sourceScope), !name.hasSuffix("?")
        else { return nil }
        return .named(name)
    }

    func generatedFieldName(_ expression: ExprSyntax) -> String? {
        guard let keyPath = expression.as(KeyPathExprSyntax.self),
              keyPath.root == nil, keyPath.components.count == 1,
              let field = keyPath.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
              field.genericArgumentClause == nil else { return nil }
        return field.declName.baseName.sourceIdentifierName
    }

    private func generatedSourceFieldName(_ expression: ExprSyntax) -> String? {
        guard let sourceModelTypeName,
              expression.as(KeyPathExprSyntax.self) != nil else { return nil }
        let source = expression.trimmedDescription
        guard source.hasPrefix("\\") else { return nil }
        let components = source.dropFirst().split(separator: ".")
        guard components.count == 3,
              components[0] == sourceModelTypeName,
              components[1] == "State",
              !components[2].isEmpty else { return nil }
        let field = components[2]
        return field.first == "`" && field.last == "`"
            ? String(field.dropFirst().dropLast()) : String(field)
    }
}

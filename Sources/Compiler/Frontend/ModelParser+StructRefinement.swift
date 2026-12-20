import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension StructModelSyntax {
    var refinementProperties: [VariableDeclSyntax] {
        model.memberBlock.members.compactMap { member in
            guard let property = member.decl.as(VariableDeclSyntax.self),
                  Self.attribute(named: "Refinement", in: property.attributes) != nil else { return nil }
            return property
        }
    }
}

extension ParserSession {
    /// Resolve the target from the declared result type. Both backends receive the
    /// same instance and field bindings, including the behavior selected by the author.
    func parseStructRefinements(_ model: StructModelSyntax, into components: inout TLASpec) {
        for property in model.refinementProperties {
            do {
                try parseRefinementProperty(property, into: &components)
            } catch {
                components.diagnostics.append(error)
            }
        }
    }

    private func parseRefinementProperty(
        _ property: VariableDeclSyntax, into components: inout TLASpec
    ) throws(SourceParseDiagnostic) {
        guard let attribute = StructModelSyntax.attribute(named: "Refinement", in: property.attributes),
              !property.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
              property.bindings.count == 1, let binding = property.bindings.first,
              let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let result = binding.typeAnnotation?.type,
              let statements = binding.accessorBlock?.getterBody,
              let expression = Self.singleExpression(in: statements) else {
            throw .init(message: "@Refinement requires one computed instance property returning the target model.", source: property)
        }
        let projection = try StateProjection(result: result, expression: expression)
        // A refinement is named by its property. `@TLAName("Name")` gives it another name in TLA+.
        if let leftover = StructModelSyntax.writtenName(in: attribute, owner: "claim", by: "property") { throw leftover }
        let name = try StructModelSyntax.formalName(in: property.attributes, swiftName: identifier.sourceIdentifierName)
        var behavior = ModelBehavior.specification
        if let arguments = attribute.arguments?.as(LabeledExprListSyntax.self) {
            var labels = Set<String>()
            for argument in arguments {
                let key = argument.label?.text ?? ""
                guard labels.insert(key).inserted else {
                    throw .init(message: "Duplicate @Refinement argument.", source: argument)
                }
                if key == "behavior", let member = argument.expression.as(MemberAccessExprSyntax.self),
                          member.base == nil, let selected = ModelBehavior(rawValue: member.declName.baseName.text) {
                    behavior = selected
                } else {
                    throw .init(message: "Use @Refinement(behavior: .specification) or @Refinement(behavior: .initialAndNext).", source: argument)
                }
            }
        }
        let displayLabel = try StructModelSyntax.propertyDisplayLabel(in: property.attributes)
        let instance = "RefinementTarget_" + identifier.sourceIdentifierName
        let configPath = "generatedModelInstances.\(instance)"
        let statePath = "generatedRefinements.\(name)"
        let mappings = try projectionFields(projection.state, path: statePath + ".mappings")
        components.generatedModelInstances.append(ParsedGeneratedModelInstance(
            name: instance, targetModelType: projection.model + ".Machine", fieldBindings: []))
        components.generatedRefinements.append(ParsedGeneratedModelRefinement(name: name,
            reference: .init(name: name, displayLabel: displayLabel),
            instanceName: instance, behavior: behavior, fieldMappings: mappings, destination: projection.destination))
        for path in [configPath, statePath] {
            declarationLocations.properties[path, default: []].append(property.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
    }

    private func projectionFields(
        _ arguments: LabeledExprListSyntax, path: String
    ) throws(SourceParseDiagnostic) -> [GeneratedModelFieldBinding] {
        var seen = Set<String>()
        var fields: [GeneratedModelFieldBinding] = []
        for argument in arguments {
            guard let name = argument.label?.sourceIdentifierName, seen.insert(name).inserted else {
                throw .init(message: "Supply each refinement field once with its Swift label.", source: argument)
            }
            var value = argument.expression
            let call = value.as(FunctionCallExprSyntax.self)
            let projecting = call.map {
                [["formalProjection"], ["SwiftTLA", "formalProjection"]].contains(Self.sourceTypePath($0.calledExpression))
            } ?? false
            if projecting {
                guard let call, call.arguments.count == 1, let first = call.arguments.first,
                      first.label == nil, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
                    throw .init(message: "formalProjection requires one field value.", source: argument)
                }
                value = first.expression
            }
            guard let source = decodeTypedFacadeValue(value, scope: sourceScope) else {
                throw .init(message: "Cannot read the refinement expression for '\(name)'.", source: value)
            }
            declarationLocations.properties[path + "." + name, default: []].append(value.positionAfterSkippingLeadingTrivia.utf8Offset)
            fields.append(.init(fieldName: name, source: source, projected: projecting,
                valueType: projecting ? nil : enumValueType(value)))
        }
        return fields
    }
}

private struct StateProjection {
    let model: String
    let destination: RefinementDestination
    let state: LabeledExprListSyntax

    init(result: TypeSyntax, expression: ExprSyntax) throws(SourceParseDiagnostic) {
        if let call = Gate.refinementInitializer(result: result, expression: expression) {
            model = result.trimmedDescription
            destination = .model
            state = call.arguments
        } else {
            guard let member = result.as(MemberTypeSyntax.self), member.name.text == "RefinementState",
                  let machine = member.baseType.as(MemberTypeSyntax.self), machine.name.text == "Machine" else {
                throw .init(message: "Construct the declared refinement type directly with every setting and state property, "
                    + "as in `Target(limit: limit, count: value)`.", source: result)
            }
            model = machine.baseType.trimmedDescription
            destination = .refinementState
            state = try Self.arguments(expression, type: result.trimmedDescription)
        }
    }

    private static func arguments(_ expression: ExprSyntax, type: String) throws(SourceParseDiagnostic) -> LabeledExprListSyntax {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              call.additionalTrailingClosures.isEmpty else {
            throw .init(message: "Construct \(type) with labeled field values.", source: expression)
        }
        let callee = call.calledExpression
        if let member = callee.as(MemberAccessExprSyntax.self), member.base == nil,
           member.declName.baseName.text == "init" { return call.arguments }
        guard ParserSession.sourceTypePath(callee)?.joined(separator: ".") == type else {
            throw .init(message: "Construct the declared refinement type \(type) directly.", source: callee)
        }
        return call.arguments
    }
}

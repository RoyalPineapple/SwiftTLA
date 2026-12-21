import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension StructModelSyntax {
    static func refinementBehavior(_ attribute: AttributeSyntax) throws(SourceParseDiagnostic) -> ModelBehavior {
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
        return behavior
    }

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
        guard let projection = Gate.refinementInitializer(result: result, expression: expression) else {
            throw .init(message: "Construct the declared refinement type directly with every setting and state property, "
                + "as in `Target(limit: limit, count: value)`.", source: result)
        }
        // A refinement is named by its property. `@TLAName("Name")` gives it another name in TLA+.
        if let leftover = StructModelSyntax.writtenName(in: attribute, owner: "claim", by: "property") { throw leftover }
        let name = try StructModelSyntax.formalName(in: property.attributes, swiftName: identifier.sourceIdentifierName)
        let behavior = try StructModelSyntax.refinementBehavior(attribute)
        let displayLabel = try StructModelSyntax.propertyDisplayLabel(in: property.attributes)
        let instance = "RefinementTarget_" + identifier.sourceIdentifierName
        let configPath = "generatedModelInstances.\(instance)"
        let statePath = "generatedRefinements.\(name)"
        let mappings = try projectionFields(projection.arguments, path: statePath + ".mappings")
        components.generatedModelInstances.append(ParsedGeneratedModelInstance(
            name: instance, targetModelType: result.trimmedDescription + ".Machine", fieldBindings: []))
        components.generatedRefinements.append(ParsedGeneratedModelRefinement(name: name,
            reference: .init(name: name, displayLabel: displayLabel),
            instanceName: instance, behavior: behavior, fieldMappings: mappings, destination: .model))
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
            guard let (value, projecting) = Gate.refinementArgument(argument.expression) else {
                throw .init(message: "formalProjection requires one field value.", source: argument)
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

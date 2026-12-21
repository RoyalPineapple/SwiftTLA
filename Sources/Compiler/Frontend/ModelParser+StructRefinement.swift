import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension Gate.RefinementDeclaration {
    var modelBehavior: ModelBehavior {
        switch behavior {
        case .specification: .specification
        case .initialAndNext: .initialAndNext
        }
    }
}

extension ParserSession {
    /// A sibling's fields are checked in the complete module. Generate Swift from
    /// the same ordered arguments even when expanding just this declaration.
    func refinementMapping(
        _ binding: Gate.RefinementDeclaration.Binding
    ) throws(SourceParseDiagnostic) -> (
        instance: ParsedGeneratedModelInstance, mapping: ParsedGeneratedModelRefinement, locations: [String: Int]
    ) {
        let projection = binding.declaration
        let name = projection.formalName
        let instance = "RefinementTarget_" + projection.name.unescapedSwift
        let statePath = "generatedRefinements.\(name)"
        let offset = binding.variable.positionAfterSkippingLeadingTrivia.utf8Offset
        var locations = ["generatedModelInstances.\(instance)": offset, statePath: offset]
        var fields: [GeneratedModelFieldBinding] = []
        for (field, argument) in zip(projection.fields, binding.call.arguments) {
            guard let value = field.value(in: argument), let source = decodeTypedFacadeValue(value, scope: sourceScope) else {
                throw .init(message: "Cannot read the refinement expression for '\(field.label)'.", source: argument.expression)
            }
            locations[statePath + ".mappings." + field.label] = value.positionAfterSkippingLeadingTrivia.utf8Offset
            fields.append(.init(fieldName: field.label, source: source, projected: field.projected,
                valueType: field.projected ? nil : enumValueType(value)))
        }
        return (
            .init(name: instance, targetModelType: projection.target + ".Machine", fieldBindings: []),
            .init(name: name, reference: .init(name: name, displayLabel: projection.name.displayLabel),
                instanceName: instance, behavior: projection.modelBehavior, fieldMappings: fields, destination: .model),
            locations
        )
    }
}

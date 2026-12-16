import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    var typedInstanceProperties: [VariableDeclSyntax] {
        model.memberBlock.members.compactMap { member in
            guard let property = member.decl.as(VariableDeclSyntax.self),
                  Self.attribute(named: "TLAInstance", in: property.attributes) != nil else { return nil }
            return property
        }
    }
}

extension ParserSession {
    struct TypedInstanceOperator {
        let instance: String
        let name: String
        let labels: [String?]
        let arguments: [CompiledValueType]
        let result: CompiledValueType
        let resultSpelling: String
    }

    func registerTypedInstances(_ properties: [VariableDeclSyntax], into specification: inout TLASpec) {
        for property in properties {
            do {
                try registerTypedInstance(property, into: &specification)
            } catch let diagnostic as SourceParseDiagnostic {
                specification.diagnostics.append(diagnostic)
            } catch {
                specification.diagnostics.append(.init(message: "Formal instance: \(error)", source: property))
            }
        }
    }

    private func registerTypedInstance(_ property: VariableDeclSyntax, into specification: inout TLASpec) throws {
        let marker = "Give @TLAInstance a computed property whose getter imports a linked module or initializes its typed interface."
        let attributes = property.attributes.compactMap { $0.as(AttributeSyntax.self) }
        let instances = attributes.filter { SourceDeclarationTypes.attributeName($0) == "TLAInstance" }
        let names = attributes.filter { SourceDeclarationTypes.attributeName($0) == "TLAName" }
        guard instances.count == 1, names.count <= 1, attributes.count == instances.count + names.count,
              property.bindingSpecifier.text == "var", !property.modifiers.contains(where: { $0.name.text == "static" }),
              property.bindings.count == 1, let binding = property.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let type = binding.typeAnnotation?.type, let body = binding.accessorBlock?.getterBody,
              let expression = Self.singleExpression(in: body) else {
            throw SourceParseDiagnostic(message: marker, source: property)
        }
        if let importType = type.as(MetatypeTypeSyntax.self),
           let owner = importType.baseType.as(IdentifierTypeSyntax.self),
           let metatype = expression.as(MemberAccessExprSyntax.self), metatype.declName.baseName.text == "self",
           metatype.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == owner.name.sourceIdentifierName,
           names.isEmpty, let module = typedModule(named: owner.name.sourceIdentifierName, at: expression) {
            specification.imports.append(module)
            return
        }
        guard let interfaceType = type.as(MemberTypeSyntax.self),
              let owner = interfaceType.baseType.as(IdentifierTypeSyntax.self), owner.genericArgumentClause == nil,
              let construction = expression.as(FunctionCallExprSyntax.self),
              let initializer = construction.calledExpression.as(MemberAccessExprSyntax.self), initializer.base == nil,
              initializer.declName.baseName.text == "init", construction.trailingClosure == nil,
              construction.additionalTrailingClosures.isEmpty else {
            throw SourceParseDiagnostic(message: marker, source: property)
        }
        let library = owner.name.sourceIdentifierName
        guard case .declaration(let syntax, formalModule: .some) = resolveLinkedLibrary(named: library),
              let module = typedModule(named: library, at: expression),
              let interface = syntax.memberBlock.members.compactMap({ $0.decl.as(StructDeclSyntax.self) })
                .first(where: { $0.name.sourceIdentifierName == interfaceType.name.sourceIdentifierName }) else {
            throw SourceParseDiagnostic(message: "Use a typed interface declared by a linked formal library.", source: type)
        }
        let formalName = try instanceName(name, attribute: names.first)
        guard typedInstances[name] == nil else {
            throw SourceParseDiagnostic(message: "Declare each formal instance property once.", source: property)
        }
        let parameters = interface.genericParameterClause?.parameters.map { $0.name.sourceIdentifierName } ?? []
        let types = interfaceType.genericArgumentClause?.arguments.compactMap { $0.argument.as(TypeSyntax.self) } ?? []
        guard parameters.count == types.count else {
            throw SourceParseDiagnostic(message: "Specialize each type parameter of the formal instance interface.", source: type)
        }
        let substitution = InstanceTypeSubstitution(Dictionary(uniqueKeysWithValues: zip(parameters, types)))
        let arguments = try typedInstanceArguments(construction, interface: interface, substitution: substitution, module: module)
        let operators = try typedInstanceOperators(interface, substitution: substitution, module: module, instance: formalName)
        specification.moduleInstances.append(.init(formalName, of: module, with: arguments))
        typedInstances[name] = operators
    }

    private func typedModule(named name: String, at syntax: ExprSyntax) -> TLASpec? {
        guard sourceTypes.aliases[name] == nil, sourceTypes.structs[name] == nil,
              !sourceTypes.enums.contains(where: { $0.typeName == name }), !sourceScope.containsBinding(named: name) else { return nil }
        return explicitFormalLibrary(named: name, source: syntax) ?? linkedFormalModule(named: name, source: syntax)
    }

    private func instanceName(_ swiftName: String, attribute: AttributeSyntax?) throws(SourceParseDiagnostic) -> String {
        guard let attribute else { return swiftName }
        guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
              let argument = arguments.first, argument.label == nil,
              let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty else {
            throw SourceParseDiagnostic(message: "Name the formal instance with @TLAName(\"Name\").", source: attribute)
        }
        return name
    }

    private func typedInstanceArguments(_ construction: FunctionCallExprSyntax, interface: StructDeclSyntax,
                                        substitution: InstanceTypeSubstitution, module: TLASpec) throws -> [ModuleArgument] {
        let expected = Set(module.formalParameters.map(\.name)).union(module.variables.map(\.name))
        let labels = construction.arguments.compactMap { $0.label?.sourceIdentifierName }
        let provided = Set(labels)
        guard provided.count == construction.arguments.count, provided == expected else {
            throw SourceParseDiagnostic(message: "Bind each formal parameter of \(module.name) once: \(expected.sorted().joined(separator: ", ")).",
                source: construction)
        }
        let initializers = interface.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }.filter { initializer in
            initializer.signature.parameterClause.parameters.map(\.firstName.sourceIdentifierName) == labels
        }
        guard initializers.count == 1, let initializer = initializers.first,
              initializer.signature.effectSpecifiers == nil else {
            throw SourceParseDiagnostic(message: "Use the typed interface initializer for these formal parameters.", source: construction)
        }
        return try zip(construction.arguments, initializer.signature.parameterClause.parameters).map { argument, parameter in
            let type = try sourceTypeResolver.resolve(substitution.rewrite(parameter.type).trimmedDescription)
            if let actual = typedFacadeValueType(argument.expression, scope: sourceScope), actual.resolved, actual != type {
                throw SourceParseDiagnostic(message: "Formal parameter '\(parameter.firstName.text)' requires \(type.swiftType).", source: argument)
            }
            guard let label = argument.label?.sourceIdentifierName,
                  let value = decodeTypedFacadeValue(argument.expression, scope: sourceScope, expectedType: type) else {
                throw SourceParseDiagnostic(message: "Bind the module parameter to a typed configuration or constant expression.", source: argument)
            }
            return ModuleArgument(label, expression: value)
        }
    }

    private func typedInstanceOperators(_ interface: StructDeclSyntax, substitution: InstanceTypeSubstitution,
                                        module: TLASpec, instance: String) throws -> [String: TypedInstanceOperator] {
        var operators: [String: TypedInstanceOperator] = [:]
        for member in interface.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self),
                  !method.modifiers.contains(where: { ["static", "class", "private", "fileprivate"].contains($0.name.text) }) else { continue }
            let name = method.name.sourceIdentifierName
            let parameters = try StructModelSyntax.parameters(of: method)
            let count = parameters.count
            let signatures = module.formalOperatorDefinitions.filter { definition in
                definition.name == name && definition.parameters.count == count && definition.parameters.allSatisfy { parameter in
                    if case .value = parameter { return true }
                    return false
                }
            }
            guard signatures.count == 1, operators[name] == nil,
                  method.genericParameterClause == nil, method.signature.effectSpecifiers == nil,
                  parameters.allSatisfy({ $0.domain == nil }), let result = method.signature.returnClause?.type else {
                throw SourceParseDiagnostic(message: "A typed instance method must declare one matching value operator of \(module.name).",
                    source: method)
            }
            let resultSpelling = substitution.rewrite(result).trimmedDescription
            operators[name] = .init(instance: instance, name: "\(instance)!\(name)",
                labels: parameters.map { $0.syntax.firstName.text == "_" ? nil : $0.label },
                arguments: try parameters.map { try sourceTypeResolver.resolve(substitution.rewrite($0.type).trimmedDescription) },
                result: try sourceTypeResolver.resolve(resultSpelling), resultSpelling: resultSpelling)
        }
        return operators
    }

    func typedInstanceOperator(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> TypedInstanceOperator? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = member.base,
              let name = typedInstanceReceiver(receiver, scope: scope),
              let operation = typedInstances[name]?[member.declName.baseName.sourceIdentifierName],
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.map({ $0.label?.sourceIdentifierName }) == operation.labels else { return nil }
        return operation
    }

    private func typedInstanceReceiver(_ syntax: ExprSyntax, scope: TypedFacadeScope) -> String? {
        if let reference = syntax.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.sourceIdentifierName
            return scope.containsBinding(named: name) ? nil : name
        }
        return ModelHelperFunctions.instanceMember(in: syntax)?.baseName.sourceIdentifierName
    }

    func decodeTypedInstanceCall(_ call: FunctionCallExprSyntax, operation: TypedInstanceOperator,
                                 scope: TypedFacadeScope) -> StateExpr? {
        let values = zip(call.arguments, operation.arguments).compactMap { argument, type in
            decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: type)
        }
        guard values.count == call.arguments.count else { return nil }
        helperLibraryDependencies?.insert(operation.instance)
        let value = StateExpr.operatorApplication(.reference(operation.name, arity: values.count), values.map(FormalCallArgument.value))
        return projectImportedRecord(value, as: operation.result, typeSpelling: operation.resultSpelling)
    }
}

private final class InstanceTypeSubstitution: SyntaxRewriter {
    let substitutions: [String: TypeSyntax]

    init(_ substitutions: [String: TypeSyntax]) {
        self.substitutions = substitutions
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        if node.genericArgumentClause == nil, let replacement = substitutions[node.name.sourceIdentifierName] {
            return replacement.with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
        }
        return super.visit(node)
    }
}

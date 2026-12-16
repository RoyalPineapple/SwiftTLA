import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA
import SwiftTLACompilerSupport

/// The field's State member and the nominal identity that owns its direct projection.
package struct FieldIdentityProjection: Sendable {
    package let field: String
    let spelling: String
    package let type: String
    package let marker: String

    static func catalog(_ source: [SwiftStorageAssumption.Source]) -> [Self] {
        var prefix = "_SwiftTLAField"
        while source.contains(where: { $0.name.hasPrefix(prefix) }) { prefix += "_" }
        return source.enumerated().map { index, declaration in
            .init(field: declaration.name, spelling: declaration.spelling, type: declaration.emittedType, marker: prefix + String(index))
        }
    }

    package static func members(
        state: StructDeclSyntax, fields: [AuthoredStateField], expected: [(name: String, type: String)]
    ) throws -> [DeclSyntax] {
        guard fields.count == expected.count, zip(fields, expected).allSatisfy({ field, registered in
            field.name.utf8.elementsEqual(registered.name.utf8) && field.emittedType == registered.type
        }) else { throw invalid("field declarations differ from the registered State", at: state) }
        let fields = catalog(fields.map { .init(field: $0, role: .state) })
        let generated = try fields.map { try $0.member(state: state.name.trimmed) }
        try validate(generated, for: fields, state: state)
        return generated
    }

    private func member(state: TokenSyntax) throws -> DeclSyntax {
        let field = TokenSyntax.identifier(spelling)
        let access = ExprSyntax(MemberAccessExprSyntax(base: DeclReferenceExprSyntax(baseName: .identifier("state")),
            declName: DeclReferenceExprSyntax(baseName: field)))
        let project = try FunctionDeclSyntax("public static func _project(_ state: Root) -> Value") {
            access
        }
        let assignment = SequenceExprSyntax(elements: ExprListSyntax([
            access, ExprSyntax(AssignmentExprSyntax()), ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier("value")))
        ]))
        let assign = try FunctionDeclSyntax("public static func _assign(_ value: Value, to state: inout Root)") {
            assignment
        }
        let update = FunctionCallExprSyntax(calledExpression: DeclReferenceExprSyntax(baseName: .identifier("mutate")),
            leftParen: .leftParenToken(), arguments: [LabeledExprSyntax(expression: InOutExprSyntax(expression: access))],
            rightParen: .rightParenToken())
        let modify = try FunctionDeclSyntax("public static func _modify(_ state: inout Root, _ mutate: (inout Value) -> Void)") {
            update
        }
        return DeclSyntax(try EnumDeclSyntax(
            "@_documentation(visibility: internal) public enum \(raw: marker): SwiftTLA._NativeWritableFieldProjection"
        ) {
            try TypeAliasDeclSyntax("public typealias Root = \(state)")
            try TypeAliasDeclSyntax("public typealias Value = \(raw: type)")
            project
            assign
            modify
        })
    }

    /// Check the final State in a complete expansion against the original compiler return.
    package static func validate(in model: StructDeclSyntax, for compilation: MacroCompilation) throws {
        guard !compilation.fieldIdentityProjections.isEmpty else { return }
        guard model.name.sourceIdentifierName == compilation.typeName,
              let state = model.memberBlock.members.compactMap({ $0.decl.as(StructDeclSyntax.self) })
                .only(where: { $0.name.sourceIdentifierName == "State" }) else {
            throw invalid("expected the model's generated State", at: model)
        }
        let stored = state.memberBlock.members.filter { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { return false }
            return !variable.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
        }
        let fields = try AuthoredStateField.read(members: Array(stored), ownerName: "State", source: Syntax(state))
        let expected = compilation.fieldIdentityProjections
        guard catalog(fields.map({ .init(field: $0, role: .state) })) == expected else {
            throw invalid("field declarations differ from the registered State", at: state)
        }
        let markers = state.memberBlock.members.compactMap { member -> DeclSyntax? in
            guard member.decl.asProtocol(NamedDeclSyntax.self)?.name.text.hasPrefix("_SwiftTLAField") == true else { return nil }
            return member.decl
        }
        try validate(markers, for: expected, state: state)
        guard let machine = model.memberBlock.members.compactMap({ $0.decl.as(StructDeclSyntax.self) })
            .only(where: { $0.name.sourceIdentifierName == "Machine" }) else {
            throw invalid("expected the generated Machine for the registered State", at: model)
        }
        try validateMachine(machine, for: compilation)
    }

    private static func validate(_ declarations: [DeclSyntax], for fields: [Self], state: StructDeclSyntax) throws {
        guard declarations.count == fields.count else { throw invalid("expected one marker per stored field", at: state) }
        for (declaration, field) in zip(declarations, fields) {
            guard let marker = declaration.as(EnumDeclSyntax.self), marker.name.text == field.marker,
                  marker.genericParameterClause == nil, marker.genericWhereClause == nil,
                  marker.modifiers.map({ $0.name.text }) == ["public"],
                  marker.inheritanceClause?.inheritedTypes.map({ tokens($0.type) }) == [["SwiftTLA", ".", "_NativeWritableFieldProjection"]],
                  marker.memberBlock.members.count == 5 else { throw invalid("wrong marker for '\(field.field)'", at: declaration) }
            let aliases = marker.memberBlock.members.compactMap { $0.decl.as(TypeAliasDeclSyntax.self) }
            guard aliases.count == 2, aliases.allSatisfy({
                $0.genericParameterClause == nil && $0.genericWhereClause == nil && $0.modifiers.map(\.name.text) == ["public"]
            }),
                  aliases[0].name.text == "Root", tokens(aliases[0].initializer.value) == [state.name.text],
                  aliases[1].name.text == "Value", tokens(aliases[1].initializer.value) == tokens(TypeSyntax(stringLiteral: field.type)) else {
                throw invalid("wrong Root or Value for '\(field.field)'", at: marker)
            }
            let methods = marker.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            let projectionSignature = ["(", "_", "state", ":", "Root", ")", "->", "Value"]
            guard methods.count == 3,
                  let projected = body(of: methods[0], named: "_project", signature: projectionSignature),
                  directField(projected, field: field.field) else {
                throw invalid("projection must read 'state.\(field.field)' directly", at: marker)
            }
            let assignmentSignature = ["(", "_", "value", ":", "Value", ",", "to", "state", ":", "inout", "Root", ")"]
            guard let assigned = body(of: methods[1], named: "_assign", signature: assignmentSignature),
                  let parts = assigned.as(SequenceExprSyntax.self).map({ Array($0.elements) }), parts.count == 3,
                  directField(parts[0], field: field.field), parts[1].is(AssignmentExprSyntax.self),
                  directName(parts[2], "value") else {
                throw invalid("destination must assign 'value' directly to 'state.\(field.field)'", at: marker)
            }
            let modifySignature = ["(", "_", "state", ":", "inout", "Root", ",", "_", "mutate", ":", "(", "inout", "Value", ")", "->", "Void", ")"]
            guard let modified = body(of: methods[2], named: "_modify", signature: modifySignature)?.as(FunctionCallExprSyntax.self),
                  directName(modified.calledExpression, "mutate"), modified.arguments.count == 1,
                  modified.trailingClosure == nil, modified.additionalTrailingClosures.isEmpty,
                  let argument = modified.arguments.first, argument.label == nil,
                  let reference = argument.expression.as(InOutExprSyntax.self), directField(reference.expression, field: field.field) else {
                throw invalid("buffer mutation must take 'state.\(field.field)' directly inout", at: marker)
            }
        }
    }

    private static func body(of method: FunctionDeclSyntax, named name: String, signature: [String]) -> ExprSyntax? {
        guard method.name.text == name, method.attributes.isEmpty, method.modifiers.map({ $0.name.text }) == ["public", "static"],
              method.genericParameterClause == nil, method.genericWhereClause == nil,
              tokens(method.signature) == signature, let statements = method.body?.statements,
              statements.count == 1 else { return nil }
        return statements.first?.item.as(ExprSyntax.self)
    }

    private static func directField(_ expr: ExprSyntax, field: String) -> Bool {
        guard let member = expr.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              let receiver = member.base?.as(DeclReferenceExprSyntax.self), receiver.argumentNames == nil else { return false }
        return receiver.baseName.text == "state" && member.declName.baseName.sourceIdentifierName.utf8.elementsEqual(field.utf8)
    }

    static func directName(_ expression: ExprSyntax, _ name: String) -> Bool {
        guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return false }
        return reference.baseName.text == name
    }

    private static func tokens(_ syntax: some SyntaxProtocol) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).map(\.text)
    }

    static func invalid(_ reason: String, at syntax: some SyntaxProtocol) -> SourceParseDiagnostic {
        .init(message: "Invalid generated State field identity: \(reason).", source: syntax)
    }
}

extension FieldIdentityProjection: Equatable {}

private extension Array {
    func only(where predicate: (Element) -> Bool) -> Element? {
        let matches = filter(predicate)
        return matches.count == 1 ? matches.first : nil
    }
}

import struct SwiftTLACheckedModel.Model
import SwiftSyntax

extension Gate {
    /// The macro sees the same signatures after plain `throws` or `throws(Refusal)` has been stripped.
    static func hasPlainThrows(_ method: FunctionDeclSyntax) -> Bool {
        guard let clause = method.signature.effectSpecifiers?.throwsClause else { return true }
        return clause.throwsSpecifier.tokenKind == .keyword(.throws) && throwsRefusal(clause)
    }

    /// Whether `clause` throws the library's refusal: plain `throws`, or `throws(Refusal)`.
    package static func throwsRefusal(_ clause: ThrowsClauseSyntax) -> Bool {
        guard let type = clause.type?.trimmedDescription else { return true }
        return type == "Refusal" || type == "SwiftTLA.Refusal"
    }

    enum AwaitedMethod { case step, procedure }

    static func awaitedBody(_ method: FunctionDeclSyntax, as kind: AwaitedMethod) throws(HeaderError) -> CodeBlockSyntax {
        let isAsync = method.signature.effectSpecifiers?.asyncSpecifier != nil
        if let clause = method.signature.effectSpecifiers?.throwsClause, !hasPlainThrows(method) {
            throw HeaderError(message: "Write `throws(Refusal)` on a step or procedure that can say no.", source: clause)
        }
        guard let body = method.body, isAsync == (kind == .procedure),
              method.genericParameterClause == nil, method.genericWhereClause == nil,
              !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else {
            if kind == .procedure {
                throw HeaderError(message: "A procedure is a `private func name() async throws` and may return a value.", source: method.name)
            }
            throw HeaderError(message: "An awaited step must be a synchronous instance method. Give its inputs at the call site.",
                source: method.signature)
        }
        var names: Set<String> = []
        for parameter in method.signature.parameterClause.parameters {
            guard parameter.attributes.isEmpty, parameter.defaultValue == nil, parameter.ellipsis == nil,
                  (parameter.secondName ?? parameter.firstName).text != "_" else {
                throw HeaderError(message: "Name each input and pass its value at the await, without a default or a domain.",
                    source: parameter)
            }
            let name = parameter.secondName ?? parameter.firstName
            if !names.insert(name.identifier?.name ?? name.text).inserted {
                let owner = kind == .procedure ? "procedure" : "step"
                throw HeaderError(message: "Give each \(owner) parameter a distinct name.", source: name)
            }
        }
        return body
    }

    package static func underlyingType(of written: TypeSyntax, in model: StructDeclSyntax?) throws(HeaderError) -> TypeSyntax {
        guard let model else { return written }
        var type = written
        var seen = Set<String>()
        while let identifier = type.as(IdentifierTypeSyntax.self),
              let alias = model.memberBlock.members.compactMap({ $0.decl.as(TypeAliasDeclSyntax.self) })
                .first(where: { $0.name.text == identifier.name.text }) {
            guard seen.insert(alias.name.text).inserted else {
                throw HeaderError(message: "A model type alias cannot refer to itself.", source: written)
            }
            if alias.genericParameterClause != nil || identifier.genericArgumentClause != nil { break }
            type = alias.initializer.value
        }
        return type
    }

    static func isUnit(_ type: TypeSyntax) -> Bool {
        ["Void", "Swift.Void", "()"].contains(type.trimmedDescription)
    }

    package struct StepResult: Sendable {
        package let payload: TypeSyntax?
        package let kind: Model.Process.TurnResult
        package var qualified = false
        package private(set) var body: StepBody?

        package static var unit: Self { .init(payload: nil, kind: .unit) }

        static func region(_ items: [CodeBlockItemSyntax]) throws(HeaderError) -> Self {
            var result = Self.unit
            result.body = try StepBody.read(items, result: result, at: CodeBlockItemListSyntax(items))
            return result
        }

        static func read(_ step: FunctionDeclSyntax, in model: StructDeclSyntax?) throws(HeaderError) -> Self {
            let block = try awaitedBody(step, as: .step)
            var result = try signature(of: step, in: model)
            result.body = try StepBody.read(Array(block.statements), result: result, at: block, implicit: true)
            return result
        }

        private static func signature(of step: FunctionDeclSyntax, in model: StructDeclSyntax?) throws(HeaderError) -> Self {
            guard (step.name.identifier?.name ?? step.name.text) != "finished" else {
                throw HeaderError(message: "`finished` is the position after the last step; name the step something else.", source: step.name)
            }
            guard let written = step.signature.returnClause?.type else { return .unit }
            let type = try underlyingType(of: written, in: model)
            let arguments: GenericArgumentListSyntax?
            let qualified: Bool
            if let named = type.as(IdentifierTypeSyntax.self), named.name.text == "Progress" {
                qualified = false
                arguments = named.genericArgumentClause?.arguments
            } else if let member = type.as(MemberTypeSyntax.self), member.name.text == "Progress",
                      member.genericArgumentClause != nil {
                guard member.baseType.trimmedDescription == "SwiftTLA" else {
                    throw HeaderError(message: "Use `SwiftTLA.Progress` for pending or completed process turns.", source: written)
                }
                qualified = true
                arguments = member.genericArgumentClause?.arguments
            } else {
                if isUnit(type) { return .unit }
                if type.is(OptionalTypeSyntax.self) { return .init(payload: type, kind: .optional) }
                return .init(payload: type, kind: isBoolean(type) ? .boolean : .value)
            }
            guard let arguments, arguments.count == 1, case .type(let payload) = arguments.first?.argument else {
                throw HeaderError(message: "Progress takes one payload type, as in `SwiftTLA.Progress<Void>`.", source: written)
            }
            let result = try underlyingType(of: payload, in: model)
            let kind: Model.Process.TurnResult = isUnit(result) ? .progressUnit : (isBoolean(result) ? .progressBoolean : .progressValue)
            return .init(payload: result, kind: kind, qualified: qualified)
        }

        private static func isBoolean(_ type: TypeSyntax) -> Bool {
            ["Bool", "Swift.Bool"].contains(type.trimmedDescription)
        }
    }
}

import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    func fairness(_ attributes: AttributeListSyntax, hasParameters: Bool) throws(Refusal) -> Model.Fairness {
        guard let mark = attributes.attribute(Vocabulary.fair) else { return .none }
        let arguments = mark.argumentList?.map { $0.label == nil ? $0.expression.trimmedDescription : "" } ?? []
        switch arguments {
        case []: return .weak
        case [".strong"]: return .strong
        case [".each"] where hasParameters: return .weakEach
        case [".strong", ".each"] where hasParameters: return .strongEach
        default: throw refuse(mark, "Use `@Fair` or `@Fair(.strong)`. Add `.each` only for an action with parameters.")
        }
    }

    /// Resolve whole action families after the process has added its steps.
    func fairnessGroup(_ variable: VariableDeclSyntax, actions: [Model.Action]) throws(Refusal) -> Model.FairnessGroup {
        let form = "List actions in `.weak(anyOf: [.first, .second])` or `.strong(anyOf: [.first, .second])`."
        guard let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
            case .getter(let body)? = binding.accessorBlock?.accessors, body.count == 1, let item = body.first,
            let call = (item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression)?.as(FunctionCallExprSyntax.self),
            let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
            ["weak", "strong"].contains(member.declName.baseName.text), call.arguments.count == 1, call.trailingClosure == nil,
            let argument = call.arguments.first, argument.label?.text == "anyOf",
            let list = argument.expression.as(ArrayExprSyntax.self), !list.elements.isEmpty
        else { throw refuse(variable, form) }
        var indices: [Int] = []
        for element in list.elements {
            guard let reference = element.expression.as(MemberAccessExprSyntax.self), reference.base == nil,
                let index = actions.firstIndex(where: { $0.name.swift == reference.declName.baseName.text }) else {
                throw refuse(element.expression, "Name an action or process step of this model.")
            }
            if !indices.contains(index) { indices.append(index) }
        }
        let label = Name(name.text, tla: try ModelReader.rename(variable.attributes, self))
        return .init(name: label, strong: member.declName.baseName.text == "strong", actions: indices, span: span(variable))
    }
}

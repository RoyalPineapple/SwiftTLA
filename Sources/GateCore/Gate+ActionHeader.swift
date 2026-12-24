import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    /// These facts are independent of sibling declarations. A macro can use
    /// the same header as the module reader even before a service is visible.
    package struct ActionHeader: Sendable {
        private(set) var method: FunctionDeclSyntax
        package private(set) var parameters: [InputParameter]
        package let name: Name
        package let fairness: Model.Fairness
        package let projection: (property: TokenSyntax, path: ExprSyntax)?
        package let result: TypeSyntax?
        package let present: TypeSyntax?

        func bound(to function: FunctionDeclSyntax) -> Self {
            var copy = self
            copy.method = function
            copy.parameters = zip(parameters, function.signature.parameterClause.parameters).map { $0.bound(to: $1) }
            return copy
        }

        init(_ method: FunctionDeclSyntax, mark: AttributeSyntax, parameters: [InputParameter], in model: StructDeclSyntax) throws(HeaderError) {
            self.method = method
            self.parameters = parameters
            // An action that changes nothing is a question: it is asked only for the value it returns.
            let mutating = method.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) })
            guard mutating || method.signature.returnClause != nil, method.body != nil else {
                throw HeaderError(message: "An action is a `mutating func` with a body, or a `func` that returns a value "
                    + "and changes nothing.", source: method.name)
            }
            guard !method.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
                  method.signature.effectSpecifiers?.asyncSpecifier == nil, hasPlainThrows(method),
                  method.genericParameterClause == nil, method.genericWhereClause == nil else {
                throw HeaderError(message: "An @Action is synchronous and mutating, with no typed throws or generics.",
                    source: method.signature)
            }
            if let extra = mark.argumentList?.first {
                if extra.label == nil, let literal = extra.expression.as(StringLiteralExprSyntax.self) {
                    let written = String(reflecting: literal.representedLiteralValue ?? "X")
                    throw HeaderError(message: "Name the action by its method. Write `@TLAName(\(written))` to give it "
                        + "another name in TLA+.", source: mark)
                }
                if ["fairness", "on"].contains(extra.label?.text) { throw Self.oldActionFairness(in: mark) }
                throw HeaderError(message: "An @Action takes nothing; write a parameter's domain on the "
                    + "parameter, `@In(0...2) ballot: Int`, and fairness as a mark, `@Fair @Action`.", source: extra)
            }
            name = Name(method.name.text, tla: try spellings(method.attributes, acceptsLabel: false).formal)
            if let fair = try fairMark(in: method.attributes) {
                if fair.each, parameters.isEmpty {
                    throw HeaderError(message: "`.each` makes an action fair to each choice of its parameters, and "
                        + "this action has none. Write `@Fair\(fair.strong ? "(.strong)" : "")`.", source: fair.attribute)
                }
                fairness = fair.each ? (fair.strong ? .strongEach : .weakEach) : (fair.strong ? .strong : .weak)
                if let path = fair.projection {
                    guard let property = modelPropertyName(in: path, model: model.name.text) else {
                        throw HeaderError(message: "Use a key path to a property of the model for action fairness.", source: path)
                    }
                    projection = (property, path)
                } else { projection = nil }
            } else {
                fairness = .none
                projection = nil
            }
            if let written = method.signature.returnClause?.type {
                let type = try underlyingType(of: written, in: model)
                result = isUnit(type) ? nil : written
                present = type.as(OptionalTypeSyntax.self)?.wrappedType
            } else {
                result = nil
                present = nil
            }
        }

        /// `fairness:` and `on:` as arguments of `@Action` are the old spelling.
        private static func oldActionFairness(in attribute: AttributeSyntax) -> HeaderError {
            let arguments = Array(attribute.arguments?.as(LabeledExprListSyntax.self) ?? [])
            let written = arguments.first(where: { $0.label?.text == "fairness" })?.expression
                .as(MemberAccessExprSyntax.self)?.declName.baseName.text ?? ""
            var options: [String] = []
            if written.hasPrefix("strong") { options.append(".strong") }
            if written.hasSuffix("ForEach") { options.append(".each") }
            if let projection = arguments.first(where: { $0.label?.text == "on" }) {
                options.append("on: " + projection.expression.trimmedDescription)
            }
            let mark = "@Fair" + (options.isEmpty ? "" : "(" + options.joined(separator: ", ") + ")")
            return HeaderError(message: "Write fairness as a mark on the action, not as an argument: `\(mark) @Action`.",
                source: attribute)
        }
    }
}

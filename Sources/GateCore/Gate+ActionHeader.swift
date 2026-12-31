import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLAFormalStrings

extension Gate {
    /// Storing either dispatch enum requires value witnesses on both. Ordinary
    /// dispatch still accepts Sendable payloads without projecting them.
    package static func stepValueIssue(
        action: String, result: String?, tag: String?, fields: [(label: String, scalar: Bool)]
    ) -> String? {
        if action == "defaultValue" || action == "tlaValue" {
            return "The action '\(action)' conflicts with a generated dispatch value witness."
        }
        for field in fields {
            if field.label == tag {
                return "The request label '\(field.label)' is reserved for the action case."
            }
            if !field.scalar {
                return "The request field '\(field.label)' of '\(action)' must be Bool, Int or String for checked storage."
            }
        }
        switch result {
        case nil, "Bool", "Int", "String", "Swift.Bool", "Swift.Int", "Swift.String": return nil
        default: return "The reply of '\(action)' must be void, Bool, Int or String for checked storage."
        }
    }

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
            guard method.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) }), method.body != nil else {
                throw HeaderError(message: "An action is a `mutating func` with a body.", source: method.name)
            }
            guard !method.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
                  method.signature.effectSpecifiers?.asyncSpecifier == nil, hasPlainThrows(method),
                  method.genericParameterClause == nil, method.genericWhereClause == nil else {
                throw HeaderError(message: "An @Action is synchronous and mutating, with no generics.",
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
            let formal = try spellings(method.attributes, acceptsLabel: false).formal
            // The action keeps this exact name in TLA+: an identifier there that no standard module defines.
            if let formal {
                guard DeclarationNames.isTLADeclarationName(formal), DeclarationNames.tlaDeclarationStem(formal) == formal else {
                    throw HeaderError(message: "`\(formal)` is not a TLA+ identifier. Give the action a TLA+ name of "
                        + "letters, digits and underscores, and not a TLA+ keyword.", source: method.attributes)
                }
                let standard = DeclarationNames.integers.union(DeclarationNames.sequences)
                    .union(DeclarationNames.finiteSets).union(DeclarationNames.tlaPredefinedIdentifierNames)
                guard !standard.contains(formal) else {
                    throw HeaderError(message: "`\(formal)` is a TLA+ standard module's name. Give the action "
                        + "another @TLAName.", source: method.attributes)
                }
            }
            name = Name(method.name.text, tla: formal)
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

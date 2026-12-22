import SwiftSyntax

extension Gate {
    /// A claim made once for each id: `@Eventually var everyoneEats: [Customer: Bool] { ... }`.
    ///
    /// Ids from settings, constants or a type's cases are the same in every state, and each id keeps its own promise.
    /// `@Eventually` may also read its ids from state, such as the customers in line: an id that ever shows up is at
    /// some later point present with its Bool true, and an id that never shows up owes nothing.
    package struct PerIdClaim {
        /// The fixed ids, as written: `customers`.
        package let ids: ExprSyntax
        /// The name the closure gives each id: `customer`.
        package let id: TokenSyntax
        /// The Bool the claim makes about that id.
        package let condition: ExprSyntax

        /// `Dictionary(uniqueKeysWithValues: ids.map { id in (id, condition) })`.
        package init?(_ expression: ExprSyntax) {
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Dictionary",
                  call.arguments.count == 1, let argument = call.arguments.first,
                  argument.label?.text == "uniqueKeysWithValues",
                  let map = argument.expression.as(FunctionCallExprSyntax.self), map.arguments.isEmpty,
                  let member = map.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "map", let ids = member.base,
                  let closure = map.trailingClosure, map.additionalTrailingClosures.isEmpty,
                  let parameters = closure.signature?.parameterClause?.as(ClosureShorthandParameterListSyntax.self),
                  parameters.count == 1, let id = parameters.first?.name,
                  closure.statements.count == 1, let pair = closure.statements.first?.item.as(TupleExprSyntax.self),
                  pair.elements.count == 2, pair.elements.allSatisfy({ $0.label == nil }),
                  let key = pair.elements.first?.expression.as(DeclReferenceExprSyntax.self),
                  key.baseName.text == id.text, key.argumentNames == nil,
                  let condition = pair.elements.last?.expression else { return nil }
            self.ids = ids
            self.id = id
            self.condition = condition
        }

        /// The key type of `[Key: Bool]`, the type a claim per id declares.
        package static func key(of type: TypeSyntax) -> TypeSyntax? {
            guard let dictionary = type.as(DictionaryTypeSyntax.self), dictionary.value.trimmedDescription == "Bool" else { return nil }
            return dictionary.key
        }

        static let form = "A claim per id gives one Bool for each id: "
            + "`Dictionary(uniqueKeysWithValues: customers.map { customer in (customer, condition) })`."
        static let fixedForm = "Only `@Eventually` may read its ids from state. The ids of this claim come from settings, "
            + "constants or a type's cases, so every state has the same ones."
        static let finiteKeys = "Ids read from state need a key type with finitely many values: Bool or a `CaseIterable` enum."
    }
}

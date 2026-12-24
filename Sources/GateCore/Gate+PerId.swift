import SwiftSyntax

extension Gate {
    /// A claim made once for each id. `TotalMap` gives a fixed set of ids, the same in every state, and each id keeps
    /// its own promise: `@AlwaysEventually var everyoneEats: TotalMap<Customer, Bool> { TotalMap { ... } }`.
    ///
    /// `@Eventually` may also read its ids from state, such as the customers in line, and then returns `[Customer: Bool]`:
    /// an id that ever shows up is at some later point present with its Bool true, and one that never shows up owes nothing.
    package struct PerIdClaim {
        /// The ids, as written, or nil for `TotalMap { ... }`: every case of the key type.
        package let ids: ExprSyntax?
        /// The name the closure gives each id: `customer`, or `$0`.
        package let id: String
        /// The Bool the claim makes about that id.
        package let condition: ExprSyntax
        package let closure: ClosureExprSyntax

        /// `TotalMap { id in condition }` or `TotalMap(keys: ids) { id in condition }`.
        package init?(totalMap expression: ExprSyntax) {
            guard let call = expression.as(FunctionCallExprSyntax.self), call.additionalTrailingClosures.isEmpty else { return nil }
            // `TotalMap(keys: ids, { id in condition })` passes the same closure in the parentheses.
            var arguments = Array(call.arguments), closure = call.trailingClosure
            if closure == nil, let last = arguments.last, last.label == nil {
                closure = last.expression.as(ClosureExprSyntax.self)
                arguments.removeLast()
            }
            guard let closure,
                  Self.isTotalMap(call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? call.calledExpression),
                  arguments.count <= 1, arguments.allSatisfy({ $0.label?.text == "keys" }),
                  let condition = Self.value(of: closure) else { return nil }
            var name = "$0"
            if let parameters = closure.signature?.parameterClause {
                guard let shorthand = parameters.as(ClosureShorthandParameterListSyntax.self), shorthand.count == 1,
                      let only = shorthand.first?.name.text else { return nil }
                name = only
            }
            self.init(ids: arguments.first?.expression, id: name, condition: condition, closure: closure)
        }

        /// `Dictionary(uniqueKeysWithValues: ids.map { id in (id, condition) })`.
        package init?(dictionary expression: ExprSyntax) {
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Dictionary",
                  call.arguments.count == 1, let argument = call.arguments.first,
                  argument.label?.text == "uniqueKeysWithValues",
                  let map = argument.expression.as(FunctionCallExprSyntax.self), map.arguments.isEmpty,
                  let member = map.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "map", let ids = member.base,
                  let closure = map.trailingClosure, map.additionalTrailingClosures.isEmpty,
                  let parameters = closure.signature?.parameterClause?.as(ClosureShorthandParameterListSyntax.self),
                  parameters.count == 1, let id = parameters.first?.name.text,
                  let pair = Self.value(of: closure)?.as(TupleExprSyntax.self),
                  pair.elements.count == 2, pair.elements.allSatisfy({ $0.label == nil }),
                  let key = pair.elements.first?.expression.as(DeclReferenceExprSyntax.self),
                  key.baseName.text == id, key.argumentNames == nil,
                  let condition = pair.elements.last?.expression else { return nil }
            self.init(ids: ids, id: id, condition: condition, closure: closure)
        }

        private init(ids: ExprSyntax?, id: String, condition: ExprSyntax, closure: ClosureExprSyntax) {
            self.ids = ids
            self.id = id
            self.condition = condition
            self.closure = closure
        }

        private static func value(of closure: ClosureExprSyntax) -> ExprSyntax? {
            guard closure.statements.count == 1, let item = closure.statements.first?.item else { return nil }
            return item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression
        }

        private static func isTotalMap(_ name: some SyntaxProtocol) -> Bool {
            ["TotalMap", "SwiftTLA.TotalMap"].contains(name.trimmedDescription)
        }

        /// The type a claim per id declares.
        package enum Result {
            /// `TotalMap<Key, Bool>`: the ids are fixed.
            case fixed(key: TypeSyntax)
            /// `[Key: Bool]`: the ids are read from state.
            case fromState(key: TypeSyntax)

            package init?(_ type: TypeSyntax) {
                if let dictionary = type.as(DictionaryTypeSyntax.self) {
                    guard dictionary.value.trimmedDescription == "Bool" else { return nil }
                    self = .fromState(key: dictionary.key)
                    return
                }
                let name: TokenSyntax, generic: GenericArgumentClauseSyntax?
                if let plain = type.as(IdentifierTypeSyntax.self) {
                    (name, generic) = (plain.name, plain.genericArgumentClause)
                } else if let member = type.as(MemberTypeSyntax.self), member.baseType.trimmedDescription == "SwiftTLA" {
                    (name, generic) = (member.name, member.genericArgumentClause)
                } else {
                    return nil
                }
                guard name.text == "TotalMap", let arguments = generic?.arguments, arguments.count == 2,
                      arguments.last?.argument.trimmedDescription == "Bool",
                      let key = arguments.first?.argument.as(TypeSyntax.self) else { return nil }
                self = .fixed(key: key)
            }
        }

        package static let form = "A claim per id gives one Bool for each id: `TotalMap { customer in condition }`. When "
            + "`@Eventually` reads the ids from state, write "
            + "`Dictionary(uniqueKeysWithValues: customers.map { customer in (customer, condition) })`."
        package static let fixedForm = "The ids of this claim must be the same in every state: return `TotalMap<Customer, Bool>` and "
            + "write `TotalMap { customer in condition }`, or `TotalMap(keys: customers) { ... }` for ids from a setting or a "
            + "constant. For ids read from state, use `@Eventually` and return `[Customer: Bool]`."
        package static let finiteKeys = "Ids read from state need a key type with finitely many values: Bool or an enum without payloads."
    }
}

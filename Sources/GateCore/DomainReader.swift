import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    /// A setting and a parameter spell their domain the same way. Their scopes
    /// determine which earlier values may be used in that domain.
    func declaredDomain(_ mark: AttributeSyntax, of name: String, type: ModelType, scope: inout Scope) throws(Refusal) -> Expr {
        guard let arguments = mark.argumentList, arguments.count == 1, let only = arguments.first, only.label == nil else {
            throw self.refuse(mark, "Write `@In(values)`.")
        }
        // `@In(\Self.name)` names a property of the model; it reads as `self.name`, never as a parameter or local.
        var values = only.expression
        if values.is(KeyPathExprSyntax.self) {
            guard let property = Gate.modelPropertyName(in: values, model: modelName) else {
                throw refuse(values, "Name a property of this model, as in `@In(\\Self.values)`.")
            }
            values = ExprSyntax(MemberAccessExprSyntax(base: DeclReferenceExprSyntax(baseName: .keyword(.self)), name: property))
        }
        var members: Expr
        do throws(Refusal) {
            members = try self.read(values, &scope, expecting: .set(type))
        } catch {
            // A value of another type: say what the values must be, at the values the author wrote.
            guard error.message.hasPrefix("This does not type-check") else { throw error }
            throw self.refuse(only, "The domain of '\(name)' is a finite collection of the parameter's type.")
        }
        if case .range = members.type { members = try self.apply(.rangeMembers, [members], only, members.span) }
        if case .array = members.type {
            do { members = try Expr.apply(.arrayElements, [members], at: members.span) } catch {
                throw self.refuse(only, error.description)
            }
        }
        guard members.type == .set(type) else {
            throw self.refuse(only, "`\(name)` is \(type) but its values are \(members.type).")
        }
        return members
    }

    /// ZSequences.words includes the empty function at length zero. A negative maximum
    /// leaves the family empty. Both cases follow from the interval of lengths in TLA+.
    func words(_ call: FunctionCallExprSyntax, _ scope: inout Scope, element: ModelType?) throws(Refusal) -> Expr? {
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "words",
            let base = access.base, ["ZSequences", "SwiftTLA.ZSequences"].contains(base.trimmedDescription) else { return nil }
        guard call.arguments.count == 2, let first = call.arguments.first, first.label?.text == "over",
            let last = call.arguments.last, last.label?.text == "maximumLength", call.trailingClosure == nil,
            call.additionalTrailingClosures.isEmpty else { throw refuse(call, "Give the alphabet and maximum word length.") }
        let alphabet = try collection(first.expression, &scope, element: element?.mapTypes?.value)
        let maximum = try read(last.expression, &scope, expecting: .int)
        return try apply(.zeroBasedWords, [alphabet, maximum], call, span(call))
    }

    /// A fixed-domain function has the same formal choices as a dictionary,
    /// but only the latter permits adding a key later.
    func totalMaps(_ call: FunctionCallExprSyntax, _ scope: inout Scope, element: ModelType?) throws(Refusal) -> Expr? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "all",
            let base = member.base else { return nil }
        let generic = base.as(GenericSpecializationExprSyntax.self)
        guard ["TotalMap", "SwiftTLA.TotalMap"].contains((generic?.expression ?? base).trimmedDescription) else { return nil }
        guard call.arguments.count == 2, let from = call.arguments.first, let to = call.arguments.last,
            from.label?.text == "from", to.label?.text == "to", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
        else { throw refuse(call, "Write `TotalMap.all(from: keys, to: values)`.") }
        var wanted = element
        if let generic {
            wanted = try TypeReader(expressions: self).totalMap(generic.genericArgumentClause, at: generic)
        }
        let keys = try collection(from.expression, &scope, element: wanted?.mapTypes?.key)
        let values = try collection(to.expression, &scope, element: wanted?.mapTypes?.value)
        let result = try apply(.totalMapAll, [keys, values], call, span(call))
        guard wanted == nil || result.type.element == wanted else {
            throw refuse(call, "Give the keys and values of the declared total map type.")
        }
        return result
    }

    /// Membership in Seq needs no bound. For an empty alphabet its only
    /// member is the empty array. Otherwise TLC cannot enumerate it.
    func unboundedArrays(_ node: ExprSyntax, _ scope: inout Scope, initial: Bool = false, element: ModelType? = nil) throws(Refusal) -> Expr? {
        guard let call = node.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
            let domain = try arrays(call, &scope, element: element, unbounded: true) else { return nil }
        guard initial else { return domain }
        // A supplied start only needs membership. The exporter refuses an unbounded
        // search, except that the empty alphabet gives exactly the empty sequence.
        guard case .apply(.sequences, let parts) = domain.kind, case .setLiteral(let alphabet) = parts[0].kind, alphabet.isEmpty,
            case .set(.array(let member)) = domain.type else { return domain }
        let at = span(node)
        return try malformed(node) { () throws(Expr.Malformed) in
            try .setLiteral([.arrayLiteral([], of: member, at: at)], of: .array(member), at: at)
        }
    }

    func arrays(
        _ call: FunctionCallExprSyntax, _ scope: inout Scope, element: ModelType?, unbounded: Bool = false
    ) throws(Refusal) -> Expr? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
            ["all", "allSorted"].contains(member.declName.baseName.text) else { return nil }
        let generic = base.as(GenericSpecializationExprSyntax.self)
        guard ["Array", "Swift.Array"].contains((generic?.expression ?? base).trimmedDescription) else { return nil }
        let sorted = member.declName.baseName.text == "allSorted"
        guard let first = call.arguments.first, first.label?.text == "of", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
        else { throw refuse(call, "Give the array's elements with `of:` and lengths with `counts:`.") }
        var wanted = sorted ? ModelType.int : element?.element
        if let generic {
            let arguments = generic.genericArgumentClause.arguments
            guard arguments.count == 1, case .type(let type)? = arguments.first?.argument else {
                throw refuse(generic, "Write `Array<Element>` with one element type.")
            }
            wanted = try TypeReader(expressions: self).read(type)
        }
        let members = try collection(first.expression, &scope, element: wanted)
        guard wanted == nil || members.type.element == wanted else { throw refuse(first, "Give values of the array's element type.") }
        if unbounded && !sorted { return try apply(.sequences, [members], call, span(call)) }
        guard call.arguments.count == 2, let last = call.arguments.last, last.label?.text == "counts" else {
            throw refuse(call, "Give the array lengths with `counts:`. Without lengths, use `Array.all(of:)` only with `#anyOf` or `.contains`.")
        }
        let lengths = try collection(last.expression, &scope, element: .int)
        return try apply(sorted ? .sortedArrays : .arrays, [members, lengths], call, span(call))
    }
}

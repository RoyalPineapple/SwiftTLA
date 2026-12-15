import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// A `OneOf` has no tag in TLA+. Project its payload with the existing checked view.
    /// A presence test over records with distinct fields uses their domains to distinguish them.
    func decodeOneOfPayload(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr?? {
        if let unwrap = expression.as(ForceUnwrapExprSyntax.self),
           let payload = oneOfPayloadMember(unwrap.expression, scope: scope) {
            guard let subject = decodeTypedFacadeValue(payload.subject, scope: scope),
                  let shape = try? sourceTypeResolver.formalShape(for: payload.selected.swiftType), shape.isSupported else {
                return .some(nil)
            }
            return .assertView(subject, shape)
        }
        guard let comparison = Self.oneOfPresenceSyntax(expression),
              let payload = oneOfPayloadMember(comparison.member, scope: scope) else { return .none }
        guard let selected = Self.recordDomains(payload.selected), let other = Self.recordDomains(payload.other),
              selected.isDisjoint(with: other) else {
            algorithmParseFailure = "Test a OneOf payload against nil only when the alternatives have distinguishable record field sets."
            return .some(nil)
        }
        guard let subject = decodeTypedFacadeValue(payload.subject, scope: scope) else { return .some(nil) }
        let domain = StateExpr.domain(subject)
        let present = if selected.count == 1, let fields = selected.first {
            StateExpr.equal(domain, .value(fields))
        } else {
            StateExpr.in(domain, .value(.set(selected)))
        }
        return comparison.present ? present : .not(present)
    }

    private static func recordDomains(_ type: CompiledValueType) -> Set<TLAValue>? {
        if let fields = type.recordFields { return [.set(Set(fields.map { .string($0.name) }))] }
        guard let alternatives = type.unionAlternatives else { return nil }
        let domains = alternatives.compactMap(recordDomains)
        guard domains.count == alternatives.count else { return nil }
        return domains.reduce(into: []) { $0.formUnion($1) }
    }

    func oneOfPayloadValueType(_ expression: ExprSyntax, scope: TypedFacadeScope) -> CompiledValueType? {
        if let unwrap = expression.as(ForceUnwrapExprSyntax.self) {
            return oneOfPayloadMember(unwrap.expression, scope: scope)?.selected
        }
        if let comparison = Self.oneOfPresenceSyntax(expression), oneOfPayloadMember(comparison.member, scope: scope) != nil {
            return .bool
        }
        return nil
    }

    private func oneOfPayloadMember(_ expression: ExprSyntax, scope: TypedFacadeScope)
        -> (subject: ExprSyntax, selected: CompiledValueType, other: CompiledValueType)? {
        guard let member = expression.as(MemberAccessExprSyntax.self), let subject = member.base,
              case .oneOf(let first, let second)? = typedFacadeValueType(subject, scope: scope) else { return nil }
        switch member.declName.baseName.sourceIdentifierName {
        case "firstValue": return (subject, first, second)
        case "secondValue": return (subject, second, first)
        default: return nil
        }
    }

    private static func oneOfPresenceSyntax(_ expression: ExprSyntax) -> (member: ExprSyntax, present: Bool)? {
        let lhs: ExprSyntax
        let rhs: ExprSyntax
        let operation: BinaryOperatorExprSyntax?
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            (lhs, rhs, operation) = (infix.leftOperand, infix.rightOperand, infix.operator.as(BinaryOperatorExprSyntax.self))
        } else if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 {
            let elements = Array(sequence.elements)
            (lhs, rhs, operation) = (elements[0], elements[2], elements[1].as(BinaryOperatorExprSyntax.self))
        } else { return nil }
        guard let op = operation?.operator.text, op == "==" || op == "!=" else { return nil }
        if rhs.is(NilLiteralExprSyntax.self) { return (lhs, op == "!=") }
        if lhs.is(NilLiteralExprSyntax.self) { return (rhs, op == "!=") }
        return nil
    }
}

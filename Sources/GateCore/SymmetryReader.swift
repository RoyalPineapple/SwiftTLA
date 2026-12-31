import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    func symmetry(
        _ label: Name, _ body: CodeBlockItemListSyntax, _ declaration: VariableDeclSyntax, _ scope: inout Scope
    ) throws(Refusal) -> Model.Symmetry {
        let form = "Return one or two settings containing sets of model values, integers, strings or Booleans, or `Set(Member.allCases)`."
        guard body.count == 1, let item = body.first,
              let value = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression
        else { throw refuse(declaration, form) }
        let nodes = value.as(TupleExprSyntax.self)?.elements.map(\.expression) ?? [value]
        guard (1...2).contains(nodes.count) else { throw refuse(value, form) }
        var domains: [Expr] = []
        for node in nodes {
            let domain = try read(node, &scope)
            guard Model.Symmetry.accepts(domain, sole: nodes.count == 1) else { throw refuse(node, form) }
            domains.append(domain)
        }
        return .init(name: label, domains: domains, span: span(declaration))
    }
}

/// What a symmetry permutes must be known before checking: each set nonempty, and no value in two symmetries or in
/// both sets of one. A setting without `@In` is given whole by whoever makes the model, so it is not looked at here.
struct SymmetryDomains {
    let settings: [Model.Setting], constants: [Model.Constant]

    private struct Member: Hashable { let type: ModelType, kind: Expr.Kind }
    private enum Members { case given, possible(Set<Member>, mayBeEmpty: Bool) }

    func refusal(_ symmetries: [Model.Symmetry]) -> Refusal? {
        var owner: [Member: Name] = [:]
        for symmetry in symmetries {
            var all: Set<Member> = []
            for domain in symmetry.domains {
                let members: Members
                do throws(Refusal) { members = try self.members(of: domain) } catch { return error }
                guard case .possible(let values, let mayBeEmpty) = members else { continue }
                if mayBeEmpty {
                    return Refusal(message: "`\(text(domain))` can be empty, and a symmetry permutes a nonempty set. "
                        + "Leave the empty set out of its `@In` values.", span: domain.span)
                }
                if let shared = values.intersection(all).min(by: order) {
                    return Refusal(message: "Both sets of `\(symmetry.name.unescapedSwift)` can hold \(text(shared)). "
                        + "The two sets are permuted separately, so no value can be in both.", span: domain.span)
                }
                if let shared = values.filter({ owner[$0] != nil }).min(by: order), let first = owner[shared] {
                    return Refusal(message: "`\(symmetry.name.unescapedSwift)` permutes \(text(shared)), which the symmetry "
                        + "`\(first.unescapedSwift)` permutes too. Each value belongs to one symmetry.", span: domain.span)
                }
                all.formUnion(values)
            }
            for value in all { owner[value] = symmetry.name }
        }
        return nil
    }

    private func members(of domain: Expr) throws(Refusal) -> Members {
        switch domain.kind {
        case .setting(let id):
            guard let values = settings[id.index].domain else { return .given }
            switch values.kind {
            case .apply(.powerSet, _):
                return .possible([], mayBeEmpty: true)
            default:
                let sets = alternatives(values)
                guard let sets else {
                    throw Refusal(message: "Write the values of `\(text(domain))` as sets of literals, as in `@In([[1, 2], [3]])`, "
                        + "so the symmetry's members are known.", span: values.span)
                }
                return .possible(sets.reduce(into: []) { $0.formUnion($1) }, mayBeEmpty: sets.contains(where: \.isEmpty))
            }
        default:
            // `Set(Member.allCases)`: every case of the enum.
            guard case .set(.enumeration(let family)) = domain.type else { return .given }
            let cases = family.cases.indices.map { Member(type: .enumeration(family), kind: .enumCase($0, [])) }
            return .possible(Set(cases), mayBeEmpty: cases.isEmpty)
        }
    }

    /// The sets a domain lists, when each is a literal.
    private func alternatives(_ values: Expr) -> [Set<Member>]? {
        switch values.kind {
        case .constant(let id): return alternatives(constants[id.index].value)
        case .setLiteral(let sets):
            let literal = sets.map(literalSet)
            return literal.contains { $0 == nil } ? nil : literal.compactMap { $0 }
        default: return nil
        }
    }

    private func literalSet(_ value: Expr) -> Set<Member>? {
        switch value.kind {
        case .constant(let id): return literalSet(constants[id.index].value)
        case .setLiteral(let members):
            var result: Set<Member> = []
            for member in members {
                switch member.kind {
                case .int, .string, .bool, .enumCase(_, []): result.insert(Member(type: member.type, kind: member.kind))
                default: return nil
                }
            }
            return result
        default: return nil
        }
    }

    private func order(_ left: Member, _ right: Member) -> Bool { text(left) < text(right) }

    private func text(_ member: Member) -> String {
        switch member.kind {
        case .int(let value): "`\(value)`"
        case .bool(let value): "`\(value)`"
        case .string(let value): "`\(String(reflecting: value))`"
        case .enumCase(let index, _):
            if case .enumeration(let family) = member.type { "`.\(family.cases[index].name)`" } else { "a case" }
        default: "a value"
        }
    }

    private func text(_ domain: Expr) -> String {
        if case .setting(let id) = domain.kind { return settings[id.index].name.unescapedSwift }
        if case .set(.enumeration(let family)) = domain.type { return "Set(\(family.name).allCases)" }
        return "the set"
    }
}

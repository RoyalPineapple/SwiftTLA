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

import SwiftSyntax
import SwiftTLACheckedModel

/// A temporal formula has a fixed shape, even when its initial condition varies from run to run.
struct TemporalReader {
    let expressions: ExprReader
    static let form = "Use a temporal operator such as `.eventually(p)`, `.eventuallyIfEver(p, q)` or `.all([first, second])`."

    func read(_ value: ExprSyntax, _ scope: inout Scope) throws(Refusal) -> Model.Temporal.Shape {
        guard let call = value.as(FunctionCallExprSyntax.self), call.additionalTrailingClosures.isEmpty,
            let callee = call.calledExpression.as(MemberAccessExprSyntax.self), callee.base == nil
        else { throw expressions.refuse(value, Self.form) }
        let name = callee.declName.baseName.text
        let arguments = Array(call.arguments)
        func condition(_ argument: LabeledExprSyntax) throws(Refusal) -> Expr {
            let read = try expressions.read(argument.expression, &scope, expecting: .bool)
            guard read.type == .bool else { throw expressions.refuse(argument, "This is \(read.type), not a Bool.") }
            return read
        }
        if name == "alwaysStep" {
            let form = "Write `.alwaysStep(on: value) { before, after in condition }`."
            guard arguments.count == 1, arguments[0].label?.text == "on", let closure = call.trailingClosure,
                  let signature = closure.signature, signature.capture == nil, signature.effectSpecifiers == nil else {
                throw expressions.refuse(call, form)
            }
            let selected = try expressions.read(arguments[0].expression, &scope)
            let names: [TokenSyntax]
            let reader = TypeReader(expressions: expressions)
            switch signature.parameterClause {
            case .simpleInput(let parameters)?: names = parameters.map(\.name)
            case .parameterClause(let clause)?:
                for parameter in clause.parameters {
                    guard parameter.secondName == nil, let type = parameter.type, try reader.read(type) == selected.type else {
                        throw expressions.refuse(parameter, "Each parameter takes the selected value of type \(selected.type).")
                    }
                }
                names = clause.parameters.map(\.firstName)
            default: throw expressions.refuse(call, form)
            }
            if let result = signature.returnClause, try reader.read(result.type) != .bool {
                throw expressions.refuse(result, "A step predicate returns Bool.")
            }
            guard names.count == 2, names[0].text != names[1].text else { throw expressions.refuse(call, form) }
            return try scope.block { (inner: inout Scope) throws(Refusal) -> Model.Temporal.Shape in
                let before = inner.bind(names[0].text, selected.type, at: expressions.span(names[0]))
                let after = inner.bind(names[1].text, selected.type, at: expressions.span(names[1]))
                let predicate = try HelperReader(expressions: expressions).value(of: closure.statements, &inner, giving: .bool, at: closure)
                return .alwaysStep(on: selected, before: before, after: after, predicate: predicate)
            }
        }
        guard call.trailingClosure == nil else { throw expressions.refuse(call, Self.form) }
        if name == "conditional" {
            guard arguments.map({ $0.label?.text }) == [nil, "then", "else"] else {
                throw expressions.refuse(call, "Write `.conditional(condition, then: claim, else: otherClaim)`.")
            }
            let test = try condition(arguments[0])
            let yes = try read(arguments[1].expression, &scope)
            let no = try read(arguments[2].expression, &scope)
            return .conditional(test, then: yes, else: no)
        }
        guard arguments.allSatisfy({ $0.label == nil }) else { throw expressions.refuse(call, Self.form) }
        switch (name, arguments.count) {
        case ("all", 1):
            guard let list = arguments[0].expression.as(ArrayExprSyntax.self) else {
                throw expressions.refuse(arguments[0], "Write the claims in order inside `.all([first, second])`.")
            }
            var children: [Model.Temporal.Shape] = []
            for item in list.elements { children.append(try read(item.expression, &scope)) }
            return .all(children)
        case ("eventuallyIfEver", 2): return .eventuallyIfEver(try condition(arguments[0]), try condition(arguments[1]))
        case ("always", 1): return .always(try condition(arguments[0]))
        case ("eventually", 1): return .eventually(try condition(arguments[0]))
        case ("alwaysEventually", 1): return .alwaysEventually(try condition(arguments[0]))
        case ("eventuallyAlways", 1): return .eventuallyAlways(try condition(arguments[0]))
        case ("leadsTo", 2): return .leadsTo(try condition(arguments[0]), try condition(arguments[1]))
        default: throw expressions.refuse(call, Self.form)
        }
    }
}

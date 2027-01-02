import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    /// The two consumers may see differently folded expression trees. Keep the
    /// resolved selectors and argument indices, never a second parse of a rule.
    package struct FairnessSelection: Sendable {
        package enum Target: Sendable {
            case excluding
            case group
            case projection(on: Int?, preserving: Int?)
        }
        package let typeQualified: Bool
        package let operationQualified: Bool?
        package let strong: Bool
        package let actions: [String]
        package let target: Target

        package static func call(in body: CodeBlockItemListSyntax) -> FunctionCallExprSyntax? {
            guard body.count == 1, let item = body.first else { return nil }
            return (item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression)?.as(FunctionCallExprSyntax.self)
        }

        init(_ declaration: DeclSyntax, in model: StructDeclSyntax, inputs: Inputs) throws(HeaderError) {
            let method = declaration.as(FunctionDeclSyntax.self)
            let body: CodeBlockItemListSyntax?
            if let method {
                body = method.body?.statements
            } else if case .getter(let statements)? = declaration.as(VariableDeclSyntax.self)?.bindings.first?.accessorBlock?.accessors {
                body = statements
            } else {
                body = nil
            }
            guard let body, let call = Self.call(in: body), let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.argumentNames == nil, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  let argument = call.arguments.first else {
                throw HeaderError(message: "Write one .weak or .strong fairness rule.", source: declaration)
            }
            let result = method?.signature.returnClause?.type
                ?? declaration.as(VariableDeclSyntax.self)?.bindings.first?.typeAnnotation?.type
            guard let result, let qualification = try Self.qualification(result, in: model) else {
                let role = CheckingRole.fairness
                throw HeaderError(.checkingShape(method == nil ? role.propertyForm : role.methodForm), source: declaration)
            }
            typeQualified = qualification
            if let base = member.base {
                operationQualified = try Self.operation(base, in: model)
            } else {
                operationQualified = nil
            }
            let kind = member.declName.baseName.text
            if kind == "weakForEachProcess" || kind == "strongForEachProcess" {
                let spelling = kind == "strongForEachProcess" ? "@Fair(.strong) @Process" : "@Process"
                throw HeaderError(message: "Use `\(spelling)` for process fairness. Mark a step that may wait forever with `@Unfair`.", source: call)
            }
            strong = kind == "strong"
            let excluding = kind == "excluding"
            guard strong || kind == "weak" || excluding else {
                throw HeaderError(message: "Write one .weak or .strong fairness rule.", source: member)
            }
            let parameter = method.flatMap { inputs.otherParameters[Inputs.key($0, in: model)]?.first }
            if excluding || argument.label?.text == "anyOf" {
                guard call.arguments.count == 1, !excluding || (parameter == nil && argument.label == nil),
                      let list = argument.expression.as(ArrayExprSyntax.self), !list.elements.isEmpty else {
                    throw HeaderError(message: "List at least one action in the fairness group.", source: argument)
                }
                actions = try Self.group(list, parameter: parameter, inputs: inputs)
                target = excluding ? .excluding : .group
                return
            }
            guard argument.label == nil, let family = argument.expression.as(MemberAccessExprSyntax.self),
                  family.base == nil, family.declName.argumentNames == nil else {
                throw HeaderError(message: "Name .next or an action family, or use anyOf: for a process group.", source: argument)
            }
            let name = Name.unescaped(family.declName.baseName.text)
            let labels = call.arguments.dropFirst().map { $0.label?.text }
            let on = labels.first == "on"
            let preserving = labels.last == "preserving"
            guard labels.count == (on ? 1 : 0) + (preserving ? 1 : 0), !preserving || (name == "next" && !strong) else {
                throw HeaderError(message: "Only weak fairness of .next supports preserving:.", source: call)
            }
            if parameter == nil {
                if name == "next", labels.isEmpty {
                    throw HeaderError(message: "Write fairness of the whole model as a mark on the model struct: "
                        + "`@Fair\(strong ? "(.strong)" : "") @TLAModel struct \(model.name.text)`.", source: call)
                }
                if name != "next", inputs.actions.values.contains(where: { $0.name.unescapedSwift == name }) {
                    try Self.requireProjection(call, name: name, strong: strong)
                }
            } else if !on {
                throw HeaderError(message: "Use the parameter in a process group or fairness projection.", source: call)
            }
            actions = name == "next" ? [] : [name]
            target = .projection(on: on ? 1 : nil, preserving: preserving ? labels.count : nil)
        }

        private static func takesAction(_ clause: GenericArgumentClauseSyntax?) -> Bool {
            guard let arguments = clause?.arguments, arguments.count == 1,
                  let action = arguments.first?.argument.as(IdentifierTypeSyntax.self) else { return false }
            return Name.unescaped(action.name.text) == "Action" && action.genericArgumentClause == nil
        }

        private static func qualification(_ written: TypeSyntax, in model: StructDeclSyntax) throws(HeaderError) -> Bool? {
            let type = try Gate.underlyingType(of: written, in: model)
            if let id = type.as(IdentifierTypeSyntax.self), Name.unescaped(id.name.text) == "FairnessRule",
               takesAction(id.genericArgumentClause) { return false }
            guard let member = type.as(MemberTypeSyntax.self), Name.unescaped(member.name.text) == "FairnessRule",
                  let module = member.baseType.as(IdentifierTypeSyntax.self), Name.unescaped(module.name.text) == "SwiftTLA",
                  module.genericArgumentClause == nil, takesAction(member.genericArgumentClause) else { return nil }
            return true
        }

        private static func operation(_ base: ExprSyntax, in model: StructDeclSyntax) throws(HeaderError) -> Bool {
            if let generic = base.as(GenericSpecializationExprSyntax.self), takesAction(generic.genericArgumentClause) {
                if let id = generic.expression.as(DeclReferenceExprSyntax.self), id.argumentNames == nil,
                   Name.unescaped(id.baseName.text) == "FairnessRule" { return false }
                if let member = generic.expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                   Name.unescaped(member.declName.baseName.text) == "FairnessRule",
                   let module = member.base?.as(DeclReferenceExprSyntax.self), Name.unescaped(module.baseName.text) == "SwiftTLA" {
                    return true
                }
            } else if let id = base.as(DeclReferenceExprSyntax.self), id.argumentNames == nil,
                      let qualified = try qualification(TypeSyntax(IdentifierTypeSyntax(name: id.baseName)), in: model) {
                return qualified
            }
            throw HeaderError(message: "Write one .weak or .strong fairness rule.", source: base)
        }

        private static func requireProjection(_ call: FunctionCallExprSyntax, name: String, strong: Bool) throws(HeaderError) {
            var options = strong ? [".strong"] : []
            if var projection = call.arguments.dropFirst().first?.expression {
                // `self.count` is `count`. A projection beyond one property, such as `counter.value`, has no mark.
                if let access = projection.as(MemberAccessExprSyntax.self), access.declName.argumentNames == nil,
                   access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                    projection = ExprSyntax(DeclReferenceExprSyntax(baseName: access.declName.baseName))
                }
                guard let property = projection.as(DeclReferenceExprSyntax.self), property.argumentNames == nil else { return }
                options.append("on: \\Self.\(property.baseName.text)")
            }
            let mark = "@Fair" + (options.isEmpty ? "" : "(" + options.joined(separator: ", ") + ")")
            throw HeaderError(message: "Write the fairness of one action as a mark on the action: "
                + "`\(mark) @Action mutating func \(name)`.", source: call)
        }

        private static func group(
            _ list: ArrayExprSyntax, parameter: InputParameter?, inputs: Inputs
        ) throws(HeaderError) -> [String] {
            var names: [String] = []
            for entry in list.elements {
                let invocation = entry.expression.as(FunctionCallExprSyntax.self)
                guard let member = (invocation?.calledExpression ?? entry.expression).as(MemberAccessExprSyntax.self),
                      member.base == nil, member.declName.argumentNames == nil else {
                    throw HeaderError(message: "Name an action or process step of this model.", source: entry)
                }
                let name = Name.unescaped(member.declName.baseName.text)
                guard !names.contains(name) else { throw HeaderError(message: "List each action once.", source: entry) }
                if let parameter {
                    guard let invocation, let first = inputs.participant(of: name), invocation.arguments.count == 1,
                          invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty,
                          let argument = invocation.arguments.first, argument.label.map({ Name.unescaped($0.text) }) == Name.unescaped(first.label),
                          argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == parameter.name else {
                        throw HeaderError(message: "Pass '\(parameter.name)' as the first argument of every grouped action.", source: entry)
                    }
                } else if invocation != nil {
                    throw HeaderError(message: "Use a fairness method to group invocations by participant.", source: entry)
                }
                names.append(name)
            }
            return names
        }
    }
}

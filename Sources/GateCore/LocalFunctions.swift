import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLAFormalStrings

/// A leading local function becomes a private operator. Its enclosing parameters are explicit
/// trailing arguments, so shadowing at a call site cannot change what the function captures.
struct LocalFunctions {
    struct Declaration {
        let id: HelperID
        let function: Scope.Helper
        let parameters: [(name: String, type: ModelType)]
        /// Only parameters visible at declaration travel with a call from a deeper scope.
        let captures: Int
        let body: CodeBlockItemListSyntax
        let node: TokenSyntax
    }

    var declarations: [Declaration] = []

    init(
        in body: CodeBlockItemListSyntax, from base: Int, captures: Int, expressions: ExprReader
    ) throws(Refusal) {
        let reader = TypeReader(expressions: expressions)
        for (index, item) in body.enumerated() {
            guard let function = item.item.as(FunctionDeclSyntax.self) else { continue }
            guard index == declarations.count else {
                throw expressions.refuse(function.name, "Declare local functions before the helper’s other statements.")
            }
            let name = function.name.text
            guard let code = function.body, let result = function.signature.returnClause?.type,
                function.signature.effectSpecifiers == nil, function.genericParameterClause == nil,
                function.genericWhereClause == nil, function.modifiers.isEmpty, function.attributes.isEmpty,
                !declarations.contains(where: { $0.function.name == name }) else {
                throw expressions.refuse(function.name, "Give each local function its own name, value parameters and a result type.")
            }
            var parameters: [(name: String, type: ModelType)] = []
            var labels: [String?] = []
            for parameter in function.signature.parameterClause.parameters {
                let name = (parameter.secondName ?? parameter.firstName).text
                guard parameter.attributes.isEmpty, parameter.ellipsis == nil, parameter.defaultValue == nil,
                    !parameter.type.is(AttributedTypeSyntax.self), parameter.modifiers.isEmpty, name != "_",
                    !parameters.contains(where: { $0.name == name }) else {
                    throw expressions.refuse(parameter, "A local function takes named value parameters without defaults.")
                }
                labels.append(parameter.firstName.text == "_" ? nil : parameter.firstName.text)
                parameters.append((name, try reader.read(parameter.type)))
            }
            let signature = Scope.Helper(name: name, labels: labels, types: parameters.map(\.type), result: try reader.read(result))
            declarations.append(.init(id: HelperID(base + declarations.count), function: signature,
                parameters: parameters, captures: captures, body: code.statements, node: function.name))
        }
    }

    func read(with reader: ExprReader, in scope: inout Scope, parent: Name) throws(Refusal) {
        for item in declarations {
            scope.specializations.generated.append(.init(node: item.node))
        }
        let captures = scope.parameters
        defer { scope.parameters = captures }
        for item in declarations {
            scope.parameters = item.parameters + captures
            var seen: Set<String> = []
            let parameters = scope.parameters.map { parameter in
                var name = parameter.name
                while !seen.insert(name).inserted { name += "_captured" }
                return Model.Helper.Parameter(name: Name(name), type: parameter.type)
            }
            let qualified = (parent.tla ?? parent.swift) + "_" + item.function.name
            let name = Name(parent.swift + "." + item.function.name, tla: DeclarationNames.tlaDeclarationStem(qualified))
            let value = try scope.reserving(parameters.map { $0.name.swift }) { (inner: inout Scope) throws(Refusal) in
                try Self.value(of: item.body, at: item.node, name: name, result: item.function.result, reader: reader, scope: &inner)
            }
            let helper = Model.Helper(name: name, parameters: parameters, value: value, span: reader.span(item.node))
            scope.specializations.generated[item.id.index - scope.helpers.count].helper = helper
        }
    }

    /// A named helper and a concrete instance of a generic helper share the same lexical rules.
    static func value(
        of body: CodeBlockItemListSyntax, at node: some SyntaxProtocol, name: Name, result: ModelType,
        reader: ExprReader, scope: inout Scope
    ) throws(Refusal) -> Expr {
        try withDeclarations(in: body, name: name, reader: reader, scope: &scope) { (inner: inout Scope, skip: Int) throws(Refusal) in
            try HelperReader(expressions: reader).value(of: body, &inner, giving: result, at: node, skipping: skip)
        }
    }

    static func withDeclarations<Result>(
        in body: CodeBlockItemListSyntax, name: Name, reader: ExprReader, scope: inout Scope,
        read: (inout Scope, Int) throws(Refusal) -> Result
    ) throws(Refusal) -> Result {
        let local = try LocalFunctions(in: body, from: scope.nextHelper, captures: scope.parameters.count, expressions: reader)
        let saved = scope.localFunctions
        scope.localFunctions = local.declarations + saved
        defer { scope.localFunctions = saved }
        try local.read(with: reader, in: &scope, parent: name)
        return try read(&scope, local.declarations.count)
    }
}

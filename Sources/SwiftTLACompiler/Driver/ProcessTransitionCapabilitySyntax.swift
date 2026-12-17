import SwiftSyntax
import SwiftTLA

extension ProcessTransitionValidation {
    static let freshnessType = ["SwiftTLA", ".", "_NativeProcessFreshness"]

    private static let controlParameters = [
        "<", "Process", ",", "From", ":", "SwiftTLA", ".", "_NativeProcessLocation",
        ",", "To", ":", "SwiftTLA", ".", "_NativeProcessLocation", ">"
    ]
    private static let controlRequirements = [
        "where", "From", ".", "Location", "==", "_ControlLocation", ",", "To", ".", "Location", "==", "_ControlLocation"
    ]
    private static let preparedParameters = ["(", "state", ":", "State", ",", "entry", ":", "Snapshot", ",", "freshness", ":"]
        + freshnessType + [")"]

    static func validateCapability(_ declaration: StructDeclSyntax, edges: [ActionID: NativeProcessTransitionPlan.Edge]) throws {
        guard declaration.modifiers.map(\.name.text) == ["private"], declaration.attributes.isEmpty,
              declaration.genericParameterClause.map(tokens) == controlParameters,
              declaration.genericWhereClause.map(tokens) == controlRequirements,
              declaration.inheritanceClause.map(tokens) == [":", "~", "Copyable"] else {
            throw invalid("expected the private, noncopyable prepared edge type", at: declaration)
        }
        let members = declaration.memberBlock.members.map(\.decl)
        let fields = members.compactMap { $0.as(VariableDeclSyntax.self) }
        let initializers = members.compactMap { $0.as(InitializerDeclSyntax.self) }
        let functions = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        guard members.count == fields.count + initializers.count + functions.count,
              fields.count == 3, stored(fields[0], name: "state", type: ["State"], modifiers: ["private"]),
              stored(fields[1], name: "entry", type: ["Snapshot"], modifiers: ["private"]),
              stored(fields[2], name: "freshness", type: freshnessType, modifiers: ["private"]),
              initializers.count == 1, let initializer = initializers.first, initializersAreSealed(initializer),
              functions.count == edges.count + 1 else {
            throw invalid("prepared transitions must retain their private state, entry and freshness", at: declaration)
        }
        for (action, edge) in edges {
            let name = "complete\(action.ordinal)"
            let factories = functions.filter { $0.name.text == name }
            guard factories.count == 1, let factory = factories.first, factory.modifiers.map(\.name.text) == ["static"],
                  factory.attributes.isEmpty, factory.genericParameterClause == nil,
                  tokens(factory.signature) == preparedParameters + ["->", "Self"],
                  factory.genericWhereClause.map(tokens) == [
                    "where", "Process", "==", "_Process0", ",", "From", "==", marker(edge.from), ",", "To", "==", marker(edge.to)
                  ],
                  let body = factory.body?.statements, body.count == 1,
                  let expression = body.first.flatMap(FieldIdentityProjection.expression),
                  let result = call(expression, named: "Self", labels: ["state", "entry", "freshness"]),
                  result.arguments.map({ tokens($0.expression) }) == [["state"], ["entry"], ["freshness"]] else {
                throw invalid("factory '\(name)' must authorize only its authored edge", at: declaration)
            }
        }
    }

    static func validatePreparationType(_ declaration: EnumDeclSyntax) throws {
        guard declaration.modifiers.map(\.name.text) == ["private"], declaration.attributes.isEmpty,
              declaration.genericParameterClause.map(tokens) == controlParameters,
              declaration.genericWhereClause.map(tokens) == controlRequirements,
              declaration.inheritanceClause.map(tokens) == [":", "~", "Copyable"],
              declaration.memberBlock.members.map({ tokens($0.decl) }) == [
                ["case", "disabled"], ["case", "completed", "(", "PreparedTransition", "<", "Process", ",", "From", ",", "To", ">", ")"]
              ] else { throw invalid("the preparation result must carry only its exact completed edge", at: declaration) }
    }

    private static func initializersAreSealed(_ initializer: InitializerDeclSyntax) -> Bool {
        guard initializer.modifiers.map(\.name.text) == ["private"], initializer.attributes.isEmpty,
              initializer.genericParameterClause == nil, initializer.genericWhereClause == nil,
              initializer.optionalMark == nil, tokens(initializer.signature) == preparedParameters,
              let body = initializer.body, body.statements.count == 3 else { return false }
        for (statement, field) in zip(body.statements, ["state", "entry", "freshness"]) {
            guard let expression = FieldIdentityProjection.expression(statement),
                  tokens(expression) == ["self", ".", field, "=", field] else { return false }
        }
        return true
    }
}

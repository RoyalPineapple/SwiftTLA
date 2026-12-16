import SwiftSyntax
import SwiftTLA

/// The location declarations and executable commit must express the edge authorized by the authored process.
package enum ProcessTransitionValidation {
    package static func validate(in model: StructDeclSyntax, for compilation: MacroCompilation) throws {
        guard !compilation.processTransitionPlans.isEmpty else { return }
        let machines = model.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }.filter { $0.name.text == "Machine" }
        guard model.name.text == compilation.typeName, machines.count == 1, let machine = machines.first else {
            throw invalid("expected the generated Machine for the authored process", at: model)
        }
        try validateMachine(machine, for: compilation)
    }

    static func validateMachine(_ machine: StructDeclSyntax, for compilation: MacroCompilation) throws {
        let edges = compilation.processTransitionPlans
        guard let edge = edges.values.first else { return }
        let slots = nativeVariableSlots(compilation.program.layout)
        guard let counter = slots[edge.counter] else {
            throw invalid("the authored process has no generated counter slot", at: machine)
        }
        let members = machine.memberBlock.members.map(\.decl)
        let markers = members.compactMap { $0.as(EnumDeclSyntax.self) }
        let owner = markers.filter { $0.name.text == "_Process0" }
        guard owner.count == 1, let owner = owner.first, owner.modifiers.map(\.name.text) == ["private"],
              owner.genericParameterClause == nil, owner.inheritanceClause == nil, owner.memberBlock.members.isEmpty else {
            throw invalid("expected the private marker for the authored process", at: machine)
        }
        try validateControlLocations(markers, for: compilation.program.layout.controlLocations, machine: machine)
        let used = Set(edges.values.flatMap { [$0.from, $0.to] })
        for id in used.sorted(by: { $0.ordinal < $1.ordinal }) {
            try validateMarker(id, in: markers, machine: machine)
        }
        let snapshot = try structure("Snapshot", in: members, machine: machine)
        try validateSnapshot(snapshot, counter: counter)
        let prepared = try structure("PreparedTransition", in: members, machine: machine)
        try validateCapability(prepared, edges: edges)
        let preparations = markers.filter { $0.name.text == "_TurnPreparation" }
        guard preparations.count == 1, let preparation = preparations.first else {
            throw invalid("expected the generated preparation result", at: machine)
        }
        try validatePreparationType(preparation)
        try validateSuccessor(in: prepared, counter: counter)
        let functions = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        try validateRoutes(functions, machine: machine, edges: edges, compilation: compilation, slots: slots, counter: counter)
    }

    private static func validateControlLocations(
        _ enums: [EnumDeclSyntax], for locations: [CompiledControlLocation], machine: StructDeclSyntax
    ) throws {
        let candidates = enums.filter { $0.name.text == "_ControlLocation" }
        guard candidates.count == 1, let declaration = candidates.first,
              declaration.memberBlock.members.count == locations.count else {
            throw invalid("expected one generated enum containing the resolved control locations", at: machine)
        }
        for (member, location) in zip(declaration.memberBlock.members, locations) {
            guard let cases = member.decl.as(EnumCaseDeclSyntax.self), cases.elements.count == 1,
                  let entry = cases.elements.first, entry.name.text == "location\(location.id.ordinal)",
                  entry.parameterClause == nil, entry.rawValue.map({ tokens($0.value) }) == [String(location.id.ordinal)] else {
                throw invalid("incorrect generated case for the resolved control location", at: member)
            }
        }
    }

    private static func validateMarker(_ id: ControlLocationID, in enums: [EnumDeclSyntax], machine: StructDeclSyntax) throws {
        let name = marker(id)
        let candidates = enums.filter { $0.name.text == name }
        guard candidates.count == 1, let declaration = candidates.first, declaration.modifiers.map(\.name.text) == ["private"],
              declaration.attributes.isEmpty, declaration.genericParameterClause == nil, declaration.genericWhereClause == nil,
              declaration.inheritanceClause?.inheritedTypes.map({ tokens($0.type) }) == [["SwiftTLA", ".", "_NativeProcessLocation"]],
              declaration.memberBlock.members.count == 1,
              let property = declaration.memberBlock.members.first?.decl.as(VariableDeclSyntax.self),
              property.bindingSpecifier.text == "let", property.modifiers.map(\.name.text) == ["static"],
              property.attributes.isEmpty, property.bindings.count == 1, let binding = property.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "location", binding.accessorBlock == nil,
              (binding.typeAnnotation.map({ tokens($0.type) }) ?? ["_ControlLocation"]) == ["_ControlLocation"],
              let value = binding.initializer?.value,
              FieldIdentityProjection.qualified(value, root: "_ControlLocation", member: "location\(id.ordinal)") else {
            throw invalid("location marker '\(name)' must name its resolved control case", at: machine)
        }
    }

    private static func validateSnapshot(_ snapshot: StructDeclSyntax, counter: String) throws {
        let members = snapshot.memberBlock.members.map(\.decl)
        guard snapshot.attributes.isEmpty,
              !members.contains(where: {
                  $0.is(InitializerDeclSyntax.self) || $0.is(IfConfigDeclSyntax.self) || $0.is(MacroExpansionDeclSyntax.self)
              }) else {
            throw invalid("the process snapshot must directly store the committed state and location", at: snapshot)
        }
        let fields = members.compactMap { $0.as(VariableDeclSyntax.self) }
        guard fields.count == 2, stored(fields[0], name: "state", type: ["State"], modifiers: ["public"]),
              stored(fields[1], name: counter, type: ["_ControlLocation"], modifiers: []) else {
            throw invalid("the process snapshot must directly store the committed state and location", at: snapshot)
        }
    }

    private static func validateSuccessor(in prepared: StructDeclSyntax, counter: String) throws {
        let functions = prepared.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let candidates = functions.filter { $0.name.text == "successor" }
        guard candidates.count == 1, let successor = candidates.first, successor.modifiers.map(\.name.text) == ["consuming"],
              tokens(successor.signature) == ["(", "from", "live", ":", "Snapshot", ",", "freshness", "liveFreshness", ":"]
                + freshnessType + [")", "throws", "->", "Snapshot"],
              let body = successor.body, body.statements.count == 2,
              let guardStatement = body.statements.first?.item.as(GuardStmtSyntax.self),
              let returned = body.statements.last?.item.as(ReturnStmtSyntax.self)?.expression,
              let snapshot = call(returned, named: "Snapshot", labels: ["state", counter]) else {
            throw invalid("the consuming commit must construct its successor snapshot", at: prepared)
        }
        let predicates = guardStatement.conditions.compactMap { element -> ExprSyntax? in
            if case .expression(let condition) = element.condition { return condition }
            return nil
        }
        guard guardStatement.conditions.count == 3, predicates.count == 3,
              checkPair(predicates[0], "_nativeProcessFreshnessMatches", ["freshness"], ["liveFreshness"]),
              checkPair(predicates[1], "_nativeEqual", ["entry"], ["live"]),
              checkPair(predicates[2], "_nativeEqual", ["live", ".", counter], ["From", ".", "location"]),
              guardStatement.body.statements.count == 1,
              let rejection = guardStatement.body.statements.first?.item.as(ThrowStmtSyntax.self),
              FieldIdentityProjection.qualified(rejection.expression, root: "GeneratedMachineError", member: "noMatchingSuccessor") else {
            throw invalid("the consuming commit must check live freshness, snapshot and source location", at: guardStatement)
        }
        let operands = Array(snapshot.arguments)
        guard FieldIdentityProjection.directName(operands[0].expression, "state"),
              FieldIdentityProjection.qualified(operands[1].expression, root: "To", member: "location") else {
            throw invalid("the consuming commit must store the prepared state at its typed destination", at: returned)
        }
    }

    private static func checkPair(_ expression: ExprSyntax, _ name: String, _ left: [String], _ right: [String]) -> Bool {
        guard let comparison = call(expression, named: name, labels: [nil, nil], root: "SwiftTLA") else { return false }
        return comparison.arguments.map { tokens($0.expression) } == [left, right]
    }

    static func marker(_ id: ControlLocationID) -> String { "_TurnLocation\(id.ordinal)" }

    private static func structure(_ name: String, in members: [DeclSyntax], machine: StructDeclSyntax) throws -> StructDeclSyntax {
        let candidates = members.compactMap { $0.as(StructDeclSyntax.self) }.filter { $0.name.text == name }
        guard candidates.count == 1, let declaration = candidates.first else {
            throw invalid("expected one generated '\(name)' declaration", at: machine)
        }
        return declaration
    }

    static func stored(_ field: VariableDeclSyntax, name: String, type: [String], modifiers: [String]) -> Bool {
        guard field.bindingSpecifier.text == "let", field.modifiers.map(\.name.text) == modifiers,
              field.attributes.isEmpty, field.bindings.count == 1, let binding = field.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name,
              binding.initializer == nil, binding.accessorBlock == nil else { return false }
        return binding.typeAnnotation.map { tokens($0.type) } == type
    }

    static func call(_ expression: ExprSyntax, named name: String, labels: [String?], root: String? = nil) -> FunctionCallExprSyntax? {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.map({ $0.label?.text }) == labels else { return nil }
        if let root {
            return FieldIdentityProjection.qualified(call.calledExpression, root: root, member: name) ? call : nil
        }
        return FieldIdentityProjection.directName(call.calledExpression, name) ? call : nil
    }

    static func tokens(_ syntax: some SyntaxProtocol) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).map(\.text)
    }

    static func invalid(_ reason: String, at syntax: some SyntaxProtocol) -> SourceParseDiagnostic {
        .init(message: "Invalid generated process transition: \(reason).", source: syntax)
    }
}

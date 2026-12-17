import SwiftSyntax
import SwiftTLA

extension FieldIdentityProjection {
    /// Check the real operands before returning the machine syntax to either Swift host.
    static func validateMachine(_ machine: StructDeclSyntax, for compilation: MacroCompilation) throws {
        guard !compilation.fieldIdentityPlans.isEmpty else { return }
        let aliases = machine.memberBlock.members.compactMap { $0.decl.as(TypeAliasDeclSyntax.self) }.filter { $0.name.text == "State" }
        guard aliases.count == 1, let alias = aliases.first,
              let type = alias.initializer.value.as(MemberTypeSyntax.self), type.name.text == "State", type.genericArgumentClause == nil,
              let owner = type.baseType.as(IdentifierTypeSyntax.self), owner.name.text == compilation.typeName,
              owner.genericArgumentClause == nil else {
            throw invalid("typed actions must use the model's original State type", at: machine)
        }
        let functions = machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        try validatePublicSend(in: functions, machine: machine)
        if compilation.fieldIdentityPlans.values.contains(where: { !$0.deferredCollectionWrites.isEmpty }) {
            try validateSnapshotBacking(in: machine)
        } else {
            try validateStoredSnapshot(in: machine)
        }
        for (id, plan) in compilation.fieldIdentityPlans.sorted(by: { $0.key.ordinal < $1.key.ordinal }) {
            let name = "_step\(id.ordinal)"
            let parameter = plan.parameter.map { FieldIdentityParameterSyntax(source: $0, action: id) }
            let candidates = functions.filter { $0.name.text == name }
            guard candidates.count == 1, let step = candidates.first, let body = step.body,
                  step.modifiers.map({ $0.name.text }) == ["private", "static"],
                  validParameters(step.signature.parameterClause.parameters, argument: parameter) else {
                throw invalid("expected one direct State parameter for '\(name)'", at: machine)
            }
            try parameter?.validateSite(in: machine)
            try validateCaptures(plan, body: body)
            try validateDestinations(plan, action: id, body: body)
            try FieldIdentityOperationSyntax.validate(plan, action: compilation.program.behavior.actions[id.ordinal],
                body: body, machine: machine,
                qualifiesSet: compilation.surface.shadowedSwiftCollections.contains("Set"))
            guard let action = compilation.api.actions.first(where: { $0.compiledAction == id }) else {
                throw invalid("missing public action for '\(name)'", at: step)
            }
            try validatePublications(of: step, action: action.swiftIdentifier, visitorName: "_visitSuccessors\(id.ordinal)",
                in: functions, machine: machine, directCommit: !plan.deferredCollectionWrites.isEmpty, parameter: parameter)
            try parameter?.validateEnabledness(in: functions, step: step, required: compilation.nativeEnabledActionIDs.contains(id), machine: machine)
        }
    }

    private static func validParameters(_ parameters: FunctionParameterListSyntax, argument: FieldIdentityParameterSyntax?) -> Bool {
        var values = Array(parameters)
        if let argument {
            guard values.count >= 2, argument.typedParameter(values.remove(at: 1)) else { return false }
        }
        guard values.count == 1 || values.count == 2, let root = values.first,
              root.firstName.text == "_", root.secondName?.text == "state",
              root.type.tokens(viewMode: .sourceAccurate).map(\.text) == ["inout", "State"] else { return false }
        if values.count == 1 { return true }
        let context = values[1]
        return context.firstName.text == "checking" && context.secondName?.text == "context"
            && context.type.tokens(viewMode: .sourceAccurate).map(\.text) == ["inout", "CheckingContext", "<", "CheckingRegisters", ">", "?"]
    }

    private static func validateCaptures(_ plan: NativeFieldIdentityPlan, body: CodeBlockSyntax) throws {
        var expected = Dictionary(uniqueKeysWithValues: plan.entryReads.map { ("_entry\($0.ordinal)", $0) })
        let calls = FieldIdentityCalls(name: "_nativeCaptureField")
        calls.walk(body)
        guard calls.matches.count == expected.count else { throw invalid("wrong number of entry captures", at: body) }
        for statement in body.statements {
            guard let variable = statement.item.as(VariableDeclSyntax.self),
                  let binding = variable.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  name.hasPrefix("_entry") else { continue }
            guard let id = expected.removeValue(forKey: name), let marker = plan.markers[id],
                  variable.bindingSpecifier.text == "let", variable.bindings.count == 1, variable.modifiers.isEmpty,
                  binding.typeAnnotation == nil, binding.accessorBlock == nil, let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                  libraryCall(call, named: "_nativeCaptureField"), call.arguments.count == 2,
                  let first = call.arguments.first, let second = call.arguments.last, first.label == nil, second.label == nil,
                  directName(first.expression, "state"),
                  let type = metatypeBase(second.expression), qualified(type, root: "State", member: marker) else {
                throw invalid("entry '\(name)' must capture its own field of the original State", at: variable)
            }
        }
        guard expected.isEmpty else { throw invalid("missing direct entry capture", at: body) }
    }

    private static func validateDestinations(_ plan: NativeFieldIdentityPlan, action: ActionID, body: CodeBlockSyntax) throws {
        var expected = Dictionary(uniqueKeysWithValues: plan.terminal.map { ("_write\($0.value)", $0.key) })
        let finalScope = "_scope\(plan.writeCount)"
        let calls = FieldIdentityCalls(name: "_nativePublishField")
        let mutations = FieldIdentityCalls(name: "_nativePublishFieldMutation")
        calls.walk(body)
        mutations.walk(body)
        guard calls.matches.count + mutations.matches.count == expected.count,
              let returned = body.statements.last?.item.as(ReturnStmtSyntax.self),
              returned.expression?.as(BooleanLiteralExprSyntax.self)?.literal.text == String(!plan.hasDisabledExit) else {
            throw invalid("wrong number of terminal field writes or incorrect terminal result", at: body)
        }
        if plan.hasDisabledExit && plan.writeCount != 0 {
            guard body.statements.dropLast().last?.tokens(viewMode: .sourceAccurate).map(\.text) == ["_", "=", "consume", finalScope] else {
                throw invalid("disabled exit must discard its final write scope", at: body)
            }
        }
        let publications = body.statements.dropLast().suffix(expected.count)
        for statement in publications {
            guard let call = statement.item.as(FunctionCallExprSyntax.self) else { continue }
            let arguments = Array(call.arguments)
            guard arguments.count == 4, arguments.map({ $0.label?.text }) == [nil, "at", "to", "in"],
                  let write = arguments[0].expression.as(DeclReferenceExprSyntax.self), write.argumentNames == nil,
                  let field = expected.removeValue(forKey: write.baseName.text), let index = plan.terminal[field],
                  libraryCall(call, named: plan.deferredCollectionWrites[index] != nil ? "_nativePublishFieldMutation" : "_nativePublishField"),
                  let marker = plan.markers[field],
                  matchesWrite(arguments[1].expression, marker: marker, position: "_FieldPosition\(action.ordinal)_\(index)"),
                  let destination = arguments[2].expression.as(InOutExprSyntax.self), directName(destination.expression, "state"),
                  directName(arguments[3].expression, finalScope) else {
                throw invalid("terminal write must use its last write position and original State", at: call)
            }
        }
        guard expected.isEmpty else { throw invalid("missing terminal write to the original State", at: body) }
    }

    private static func matchesWrite(_ expression: ExprSyntax, marker: String, position: String) -> Bool {
        guard let generic = metatypeBase(expression)?.as(GenericSpecializationExprSyntax.self),
              qualified(generic.expression, root: "SwiftTLA", member: "_NativeWrite") else { return false }
        let arguments = generic.genericArgumentClause.arguments
        guard arguments.count == 2, let field = arguments.first?.argument.as(MemberTypeSyntax.self),
              field.baseType.as(IdentifierTypeSyntax.self)?.name.text == "State", field.name.text == marker,
              field.genericArgumentClause == nil, let write = arguments.last?.argument.as(IdentifierTypeSyntax.self) else { return false }
        return write.name.text == position && write.genericArgumentClause == nil
    }

    static func libraryCall(_ call: FunctionCallExprSyntax, named name: String) -> Bool {
        qualified(call.calledExpression, root: "SwiftTLA", member: name)
            && call.trailingClosure == nil && call.additionalTrailingClosures.isEmpty
    }

    private static func metatypeBase(_ expression: ExprSyntax) -> ExprSyntax? {
        guard let reference = expression.as(MemberAccessExprSyntax.self), reference.declName.baseName.text == "self",
              reference.declName.argumentNames == nil else { return nil }
        return reference.base
    }

    static func qualified(_ expression: ExprSyntax, root: String, member: String) -> Bool {
        guard let access = expression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == member,
              access.declName.argumentNames == nil, let receiver = access.base else { return false }
        return directName(receiver, root)
    }
}

private final class FieldIdentityCalls: SyntaxVisitor {
    let name: String
    var matches: [FunctionCallExprSyntax] = []

    init(name: String) {
        self.name = name
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callee = node.calledExpression
        if callee.as(MemberAccessExprSyntax.self)?.declName.baseName.text == name
            || callee.as(DeclReferenceExprSyntax.self)?.baseName.text == name { matches.append(node) }
        return .visitChildren
    }
}

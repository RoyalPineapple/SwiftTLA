import SwiftSyntax
import SwiftTLACheckedModel

extension ProcessReader {
    /// A method the gate writes in the model's own scope for a step whose arguments are more than kept values, literals and
    /// the process identifier. It takes the live values those arguments read and calls the step with the author's argument
    /// text, so the machine runs the author's own expressions.
    struct Entry {
        let method: FunctionDeclSyntax
        /// The kept values it takes, by their place among the process's locals, in that order.
        let locals: [Int]
        /// It takes the process identifier last.
        let family: Bool
        /// The process is static: the method is static too, and takes the model `inout` first.
        let isStatic: Bool
    }

    /// What the machine passes as it is: a literal, or a kept value or the process identifier named alone.
    private func passesAsIs(_ argument: Argument, locals: [Local], family: Model.Parameter?) -> Bool {
        let expression = argument.actual.expression
        if expression.is(IntegerLiteralExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) { return true }
        if let text = expression.as(StringLiteralExprSyntax.self) { return text.segments.allSatisfy { $0.is(StringSegmentSyntax.self) } }
        guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return false }
        let name = reference.baseName
        let at = name.positionAfterSkippingLeadingTrivia.utf8Offset
        return name.text == family?.name.swift || locals.contains { $0.name == name.text && $0.visible.contains(at) }
    }

    /// Writes the entry of an awaited step or service call whose arguments the machine cannot pass as they are. A call
    /// through procedures binds each procedure's parameters to the caller's argument text, one scope for each call, as
    /// Swift does.
    func writeEntry(_ site: inout Site, locals: [Local], process: FunctionDeclSyntax, family: Model.Parameter?) throws(Refusal) {
        guard site.region == nil, site.linked == nil, let arguments = site.calls.last, !arguments.isEmpty else { return }
        if site.calls.count == 1, arguments.allSatisfy({ passesAsIs($0, locals: locals, family: family) }) { return }
        let isStatic = process.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
        let references = site.calls[0].flatMap(\.references)
        let kept = locals.indices.filter { index in
            references.contains { $0.text == locals[index].name && locals[index].visible.contains($0.positionAfterSkippingLeadingTrivia.utf8Offset) }
        }
        let identifier = family.flatMap { family in
            references.contains { $0.text == family.name.swift } ? process.signature.parameterClause.parameters.first?.type : nil
        }
        var parameters = isStatic ? ["_ _swiftTLAModel: inout Self"] : []
        parameters += kept.map { "_ \(locals[$0].name): \(locals[$0].typeSyntax.trimmedDescription)" }
        if let identifier, let family { parameters.append("_ \(family.name.swift): \(identifier.trimmedDescription)") }
        // A service call's step is the one the gate wrote, which asks the app's gateway through `_swiftTLACalls`.
        var service: FunctionDeclSyntax?
        if site.service {
            let step = site.step.name.text
            service = serviceCalls.values.lazy.compactMap { call in
                if call.checked.name.text == step { return call.executable }
                return call.failure.flatMap { $0.checked.name.text == step ? $0.executable : nil }
            }.first
            guard service != nil else { throw expressions.refuse(site.step.name, "The gate lost the step it wrote for this service call.") }
            parameters.append("_swiftTLACalls: SwiftTLA.ServiceCalls?")
        }
        var lines: [String] = []
        var scopes = 0
        for level in site.calls.dropLast() where !level.isEmpty {
            let names = level.map { ($0.parameter.secondName ?? $0.parameter.firstName).text }
            let types = level.map { $0.parameter.type.trimmedDescription }
            let values = level.map { $0.actual.expression.trimmedDescription }
            lines.append("do {")
            lines.append(level.count == 1 ? "let \(names[0]): \(types[0]) = \(values[0])"
                : "let (\(names.joined(separator: ", "))): (\(types.joined(separator: ", "))) = (\(values.joined(separator: ", ")))")
            scopes += 1
        }
        // The model rewrites an instance call of the step to pass the check's choices and assertions. A call on the model
        // as a value, or of a step the gate wrote, passes them itself.
        var actuals = arguments.map { $0.actual.with(\.trailingComma, nil).trimmedDescription }
        if site.service { actuals.append("_swiftTLACalls: _swiftTLACalls") }
        if isStatic || site.service { actuals += ["_swiftTLAChoices: _swiftTLAChoices", "_swiftTLAAssertions: _swiftTLAAssertions"] }
        let call = (isStatic ? "_swiftTLAModel." : "") + site.step.name.text + "(" + actuals.joined(separator: ", ") + ")"
        lines.append("return try SwiftTLA._authoredResult(\(call))")
        lines += Array(repeating: "}", count: scopes)
        let mutates = site.service || site.step.modifiers.contains { $0.name.tokenKind == .keyword(.mutating) }
        let kind = isStatic ? "static " : mutates ? "mutating " : ""
        let result = (service ?? site.step).signature.returnClause.map { " -> " + $0.type.trimmedDescription } ?? ""
        let name = "_swiftTLAEnter_" + Name.unescaped(site.step.name.text)
        let source = "\(kind)func \(name)(\(parameters.joined(separator: ", "))) throws\(result) {\n"
            + lines.joined(separator: "\n") + "\n}"
        guard let method = Gate.parse(source).statements.first?.item.as(DeclSyntax.self)?.as(FunctionDeclSyntax.self) else {
            throw expressions.refuse(site.step.name, "The gate could not write the call of this step.")
        }
        site.entry = Entry(method: method, locals: kept, family: identifier != nil, isStatic: isStatic)
    }
}

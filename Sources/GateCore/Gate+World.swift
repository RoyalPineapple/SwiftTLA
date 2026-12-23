import SwiftSyntax

extension Gate {
    /// `@World var bank: any Bank`, with `Bank` a protocol the model declares. Each call a process awaits on it is a
    /// world call: a step the gate writes, which gives any value of the call's return type.
    package struct WorldProperty: Sendable {
        package let name: String
        /// The protocol, as the model names it: `Bank`.
        package let requirement: String
        /// `@World @Fair`: every call is answered. Without it a call may never be.
        package let fair: Bool

        package init?(_ variable: VariableDeclSyntax) {
            guard variable.attributes.has(Vocabulary.world), variable.bindings.count == 1, let binding = variable.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let existential = binding.typeAnnotation?.type.as(SomeOrAnyTypeSyntax.self),
                  existential.someOrAnySpecifier.tokenKind == .keyword(.any),
                  let named = existential.constraint.as(IdentifierTypeSyntax.self), named.genericArgumentClause == nil else {
                return nil
            }
            self.name = name
            requirement = named.name.text
            fair = variable.attributes.has(Vocabulary.fair)
        }

        package static func all(in model: StructDeclSyntax) -> [WorldProperty] {
            model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self).flatMap(WorldProperty.init) }
        }
    }

    /// One awaited world call and the step the gate writes for it. `checked` is the step the gate reads: it gives
    /// `try #oneOf` of every value of the return type. `executable` is the same step as the machine runs it: in a check it
    /// gives the same values; on an actor it asks the app's gateway and gives the answer.
    package struct WorldCall: Sendable {
        package let checked: FunctionDeclSyntax
        package let executable: FunctionDeclSyntax
    }

    /// The world calls the processes of `model` await, keyed by the awaited call, with the step written for each.
    package static func worldCalls(in model: StructDeclSyntax) throws(HeaderError) -> [SyntaxIdentifier: WorldCall] {
        let properties = Dictionary(WorldProperty.all(in: model).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        guard !properties.isEmpty else { return [:] }
        let protocols = Dictionary(model.memberBlock.members.compactMap { $0.decl.as(ProtocolDeclSyntax.self) }.map {
            ($0.name.text, $0)
        }, uniquingKeysWith: { first, _ in first })
        var calls: [SyntaxIdentifier: WorldCall] = [:]
        var count = 0
        for member in model.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self), let body = function.body,
                  function.signature.effectSpecifiers?.asyncSpecifier != nil else { continue }
            for awaited in AwaitedCalls(in: body).linked {
                guard let receiver = awaited.receiver, let property = properties[receiver.text] else { continue }
                guard let declared = protocols[property.requirement] else {
                    throw HeaderError(message: "Declare `protocol \(property.requirement)` inside the model, so the gate can read "
                        + "what the world can answer.", source: awaited.call)
                }
                let name = "_world_\(property.name)_\(awaited.name)_\(count)"
                count += 1
                calls[awaited.call.id] = try worldCall(awaited, property: property, declared: declared, step: name)
            }
        }
        return calls
    }

    private static func worldCall(
        _ awaited: AwaitedCall, property: WorldProperty, declared: ProtocolDeclSyntax, step name: String
    ) throws(HeaderError) -> WorldCall {
        let candidates = declared.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .filter { $0.name.text == awaited.name }
        guard candidates.count == 1, let requirement = candidates.first else {
            throw HeaderError(message: candidates.isEmpty
                ? "`\(property.requirement)` has no requirement `\(awaited.name)`."
                : "`\(property.requirement)` has several requirements named `\(awaited.name)`; give each its own name.",
                source: awaited.call)
        }
        guard requirement.signature.effectSpecifiers?.asyncSpecifier != nil,
              requirement.signature.effectSpecifiers?.throwsClause == nil else {
            throw HeaderError(message: "A world call is `async` and does not throw: write `func \(awaited.name)(...) async`. "
                + "A failure the world can report is a case of the answer's type.", source: requirement)
        }
        let parameters = requirement.signature.parameterClause.parameters
        var arguments: [String] = []
        for parameter in parameters {
            let inner = (parameter.secondName ?? parameter.firstName).text
            arguments.append(parameter.firstName.tokenKind == .wildcard ? inner : "\(parameter.firstName.text): \(inner)")
        }
        let returned = requirement.signature.returnClause?.type.trimmedDescription
        let unfair = property.fair ? "" : "@Unfair "
        let signature = "private mutating func \(name)\(requirement.signature.parameterClause.trimmedDescription) throws"
        let head = "\(unfair)@Step " + signature
        let call = "await (gateway as! any \(property.requirement)).\(awaited.name)(\(arguments.joined(separator: ", ")))"
        let checkedSource: String
        let executableSource: String
        let site = String(reflecting: name)
        if let returned, returned != "Void", returned != "()" {
            let domain = returned == "Bool" ? "[false, true]" : "\(returned).allCases"
            checkedSource = "\(head) -> \(returned) {\n    return try #oneOf(\(domain))\n}"
            executableSource = "\(signature) -> \(returned) {\n    return try SwiftTLA._worldAnswer(\(domain), site: \(site)) "
                + "{ gateway in \(call) }\n}"
        } else {
            checkedSource = "\(head) {\n}"
            executableSource = "\(signature) {\n    try SwiftTLA._worldReturn(site: \(site)) { gateway in \(call) }\n}"
        }
        func declaration(_ source: String) -> FunctionDeclSyntax? {
            Gate.parse(source).statements.first?.item.as(DeclSyntax.self)?.as(FunctionDeclSyntax.self)
        }
        guard let checked = declaration(checkedSource), let executable = declaration(executableSource) else {
            throw HeaderError(message: "The gate could not write the step for this world call.", source: awaited.call)
        }
        return WorldCall(checked: checked, executable: executable)
    }
}

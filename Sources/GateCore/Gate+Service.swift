import SwiftSyntax

extension Gate {
    /// `@Service var payments: any PaymentProcessor`, with `PaymentProcessor` a protocol the model declares. Each call a process awaits on it is a
    /// service call: a step the gate writes, which gives any value of the call's return type.
    package struct ServiceProperty: Sendable {
        package let name: String
        /// The protocol, as the model names it: `PaymentProcessor`.
        package let requirement: String
        /// `@Service @Fair`: every call is answered. Without it a call may never be.
        package let fair: Bool

        package init?(_ variable: VariableDeclSyntax) {
            guard variable.attributes.has(Vocabulary.service), variable.bindings.count == 1, let binding = variable.bindings.first,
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

        package static func all(in model: StructDeclSyntax) -> [ServiceProperty] {
            model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self).flatMap(ServiceProperty.init) }
        }
    }

    /// One awaited service call and the step the gate writes for it. `checked` is the step the gate reads: it gives
    /// `try #oneOf` of every value of the return type. `executable` is the same step as the machine runs it: in a check it
    /// gives the same values; on an actor it asks the app's gateway and gives the answer.
    package struct ServiceCall: Sendable {
        package let checked: FunctionDeclSyntax
        package let executable: FunctionDeclSyntax
    }

    /// What the first version of service calls supports, refused at the authored line: anything else that compiled would
    /// not check, run or export.
    static func checkServices(in model: StructDeclSyntax, processes: [ProcessHeader], holdsMembers: Bool) throws(HeaderError) {
        var names: Set<String> = []
        for member in model.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self), let mark = variable.attributes.attribute(Vocabulary.service)
            else { continue }
            guard let property = ServiceProperty(variable), variable.bindings.first?.initializer == nil else {
                throw HeaderError(message: "Write a @Service property as `@Service var name: any Protocol`, with a protocol the "
                    + "model declares and no value: the app's gateway answers its calls.", source: variable)
            }
            if holdsMembers {
                throw HeaderError(message: "A model that holds members can't make service calls yet. Make the service call in "
                    + "a model that holds no members and runs on its own actor.", source: mark)
            }
            names.insert(property.name)
        }
        guard !names.isEmpty else { return }
        _ = try serviceCalls(in: model)
        let processNames = Set(processes.map { $0.function.name.text })
        for member in model.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                let isProcess = processNames.contains(function.name.text)
                if isProcess, !function.signature.parameterClause.parameters.isEmpty,
                   let body = function.body, let call = serviceCall(in: body, names: names) {
                    throw HeaderError(message: "A process family can't make service calls yet. Make the call in a process "
                        + "without a parameter.", source: call)
                }
                // A process and its async procedures make service calls; nothing else may read the property.
                if function.signature.effectSpecifiers?.asyncSpecifier == nil, let body = function.body,
                   let read = reference(in: body, names: names) {
                    throw HeaderError(message: "`\(read.baseName.text)` is a service: only a process sends it a request, "
                        + "with `await \(read.baseName.text).call(...)`.", source: read)
                }
            } else if let variable = member.decl.as(VariableDeclSyntax.self), !variable.attributes.has(Vocabulary.service),
                      let read = reference(in: variable, names: names) {
                throw HeaderError(message: "`\(read.baseName.text)` is a service: only a process sends it a request, "
                    + "with `await \(read.baseName.text).call(...)`.", source: read)
            }
        }
    }

    private static func serviceCall(in body: CodeBlockSyntax, names: Set<String>) -> FunctionCallExprSyntax? {
        AwaitedCalls(in: body).linked.first { $0.receiver.map { names.contains($0.text) } ?? false }?.call
    }

    private static func reference(in node: some SyntaxProtocol, names: Set<String>) -> DeclReferenceExprSyntax? {
        node.tokens(viewMode: .sourceAccurate).lazy.compactMap { token -> DeclReferenceExprSyntax? in
            guard names.contains(token.text), let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return nil }
            // `x.payments` names a member of something else; `self.payments` and `payments` name the property.
            if let access = reference.parent?.as(MemberAccessExprSyntax.self), access.declName.id == reference.id,
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind != .keyword(.self) { return nil }
            return reference
        }.first
    }

    /// The service calls the processes of `model` await, keyed by the awaited call, with the step written for each.
    package static func serviceCalls(in model: StructDeclSyntax) throws(HeaderError) -> [SyntaxIdentifier: ServiceCall] {
        let properties = Dictionary(ServiceProperty.all(in: model).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        guard !properties.isEmpty else { return [:] }
        let protocols = Dictionary(model.memberBlock.members.compactMap { $0.decl.as(ProtocolDeclSyntax.self) }.map {
            ($0.name.text, $0)
        }, uniquingKeysWith: { first, _ in first })
        var calls: [SyntaxIdentifier: ServiceCall] = [:]
        var count = 0
        var formal: [String: Int] = [:]
        for member in model.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self), let body = function.body,
                  function.signature.effectSpecifiers?.asyncSpecifier != nil else { continue }
            for awaited in AwaitedCalls(in: body).linked {
                guard let receiver = awaited.receiver, let property = properties[receiver.text] else { continue }
                guard let declared = protocols[property.requirement] else {
                    throw HeaderError(message: "Declare `protocol \(property.requirement)` inside the model, so the gate can read "
                        + "what the service can reply.", source: awaited.call)
                }
                let name = "_service_\(property.name)_\(awaited.name)_\(count)"
                count += 1
                // The formal name reads as the call: `payments_charge`, then `payments_charge_2` for a second call site.
                let base = "\(property.name)_\(awaited.name)"
                formal[base, default: 0] += 1
                let label = formal[base] == 1 ? base : "\(base)_\(formal[base] ?? 0)"
                calls[awaited.call.id] = try serviceCall(awaited, property: property, declared: declared, step: name, label: label,
                    in: model)
            }
        }
        return calls
    }

    private static func serviceCall(
        _ awaited: AwaitedCall, property: ServiceProperty, declared: ProtocolDeclSyntax, step name: String, label: String,
        in model: StructDeclSyntax
    ) throws(HeaderError) -> ServiceCall {
        let candidates = declared.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .filter { $0.name.text == awaited.name }
        guard candidates.count == 1, let requirement = candidates.first else {
            throw HeaderError(message: candidates.isEmpty
                ? "`\(property.requirement)` has no requirement `\(awaited.name)`."
                : "`\(property.requirement)` has several requirements named `\(awaited.name)`; give each its own name.",
                source: awaited.call)
        }
        guard requirement.signature.effectSpecifiers?.asyncSpecifier != nil else {
            throw HeaderError(message: "A request to a service waits for the reply: write `func \(awaited.name)(...) async`.",
                source: requirement)
        }
        if let thrown = requirement.signature.effectSpecifiers?.throwsClause {
            // Typed throws are the spelling for a service that fails; until they are built they are refused here.
            throw HeaderError(message: thrown.type == nil
                ? "`\(awaited.name)` throws any error, so a check can't try every failure. Write `throws(SomeError)` with an "
                    + "error type a check can list, or make the failure a case of the reply's type."
                : "A service that throws a typed error isn't built yet. Make the failure a case of the reply's type for now.",
                source: thrown)
        }
        let parameters = requirement.signature.parameterClause.parameters
        var arguments: [String] = []
        for parameter in parameters {
            let inner = (parameter.secondName ?? parameter.firstName).text
            arguments.append(parameter.firstName.tokenKind == .wildcard ? inner : "\(parameter.firstName.text): \(inner)")
        }
        let returned = requirement.signature.returnClause?.type.trimmedDescription
        if let returned, !["Void", "()", "Bool"].contains(returned) {
            let finite = model.memberBlock.members.contains { member in
                guard let declared = member.decl.as(EnumDeclSyntax.self), declared.name.text == returned else { return false }
                return declared.inheritanceClause?.inheritedTypes.contains { $0.type.trimmedDescription == "CaseIterable" } == true
            }
            guard finite else {
                throw HeaderError(message: "A service replies with `Bool`, nothing, or a `CaseIterable` enum the model declares, "
                    + "so a check can try every reply. `\(returned)` is none of these.", source: requirement)
            }
        }
        let unfair = property.fair ? "" : "@Unfair "
        let signature = "private mutating func \(name)\(requirement.signature.parameterClause.trimmedDescription) throws"
        let head = "@TLAName(\(String(reflecting: label))) \(unfair)@Step " + signature
        let call = "await (gateway as! any \(property.requirement)).\(awaited.name)(\(arguments.joined(separator: ", ")))"
        let checkedSource: String
        let executableSource: String
        let site = String(reflecting: name)
        if let returned, returned != "Void", returned != "()" {
            let domain = returned == "Bool" ? "[false, true]" : "\(returned).allCases"
            checkedSource = "\(head) -> \(returned) {\n    let answer = try #oneOf(\(domain))\n    return answer\n}"
            executableSource = "\(signature) -> \(returned) {\n    return try SwiftTLA._serviceAnswer(\(domain), site: \(site)) "
                + "{ gateway in \(call) }\n}"
        } else {
            checkedSource = "\(head) {\n}"
            executableSource = "\(signature) {\n    try SwiftTLA._serviceReturn(site: \(site)) { gateway in \(call) }\n}"
        }
        func declaration(_ source: String) -> FunctionDeclSyntax? {
            Gate.parse(source).statements.first?.item.as(DeclSyntax.self)?.as(FunctionDeclSyntax.self)
        }
        guard let checked = declaration(checkedSource), let executable = declaration(executableSource) else {
            throw HeaderError(message: "The gate could not write the step for this service call.", source: awaited.call)
        }
        return ServiceCall(checked: checked, executable: executable)
    }
}

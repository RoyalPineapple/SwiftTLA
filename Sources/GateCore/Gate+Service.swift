import SwiftSyntax

extension Gate {
    /// `@Service var payments: any PaymentProcessor`, with `PaymentProcessor` a protocol the model declares. Each call a process awaits on it is a
    /// service call: a step the gate writes, which gives any value of the call's return type.
    package struct ServiceProperty: Sendable {
        package let name: String
        /// The protocol, as the model names it: `PaymentProcessor`.
        package private(set) var requirement: String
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

        /// A protocol the model doesn't declare but the library does is the library's, spelled `SwiftTLA.TurnOrder`, so
        /// Swift refuses an author's own type of that name where the generated code asks for the library's.
        package static func all(in model: StructDeclSyntax) -> [ServiceProperty] {
            let declared = Set(model.memberBlock.members.compactMap { $0.decl.as(ProtocolDeclSyntax.self)?.name.text })
            return model.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self).flatMap(ServiceProperty.init) }
                .map { property in
                    guard !declared.contains(property.requirement), libraryServices[property.requirement] != nil else {
                        return property
                    }
                    var library = property
                    library.requirement = "SwiftTLA." + property.requirement
                    return library
                }
        }

        /// The protocol the property names: the model's own, or the library's.
        package func declared(in model: StructDeclSyntax) -> ProtocolDeclSyntax? {
            if requirement.hasPrefix("SwiftTLA.") { return libraryServices[String(requirement.dropFirst("SwiftTLA.".count))] }
            return model.memberBlock.members.lazy.compactMap { $0.decl.as(ProtocolDeclSyntax.self) }
                .first { $0.name.text == requirement } ?? libraryServices[requirement]
        }
    }

    /// One awaited service call and the step the gate writes for it. `checked` is the step the gate reads: it gives
    /// `try #oneOf` of every value of the return type. `executable` is the same step as the machine runs it: in a check it
    /// gives the same values; on an actor it asks the app's gateway and gives the answer.
    package struct ServiceCall: Sendable {
        package let checked: FunctionDeclSyntax
        package let executable: FunctionDeclSyntax
        /// A service that throws a typed error: `checked` gives no reply when the call fails, for a `catch` that does not
        /// read the error. This step is the same request for a `catch` that does: it gives the reply or the error, as a
        /// pair. Nil for a service that never fails.
        package let failure: Failure?

        package struct Failure: Sendable {
            /// The error type, as the model names it: `PaymentError`.
            package let type: String
            /// The service replies with a value, which the process must keep.
            package let replies: Bool
            package let checked: FunctionDeclSyntax
            package let executable: FunctionDeclSyntax
        }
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
                    + "model declares or the library's `TurnOrder`, and no value: the app's gateway answers its calls.", source: variable)
            }
            // A holder's own requests answered in place run in its own steps, like its members'. One awaited by a
            // process would need the holder's machine to wait, which it cannot yet.
            if holdsMembers, property.declared(in: model)?.memberBlock.members.contains(where: {
                    $0.decl.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.asyncSpecifier != nil
                }) != false {
                throw HeaderError(message: "A model that holds members can't await a service yet. Answer its requests "
                    + "inside the step (a requirement without `async`), or await it in a model that holds no members.",
                    source: mark)
            }
            names.insert(property.name)
            if property.fair, let declared = property.declared(in: model),
               !declared.memberBlock.members.contains(where: {
                   $0.decl.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.asyncSpecifier != nil
               }) {
                throw HeaderError(message: "`\(property.requirement)` answers every request inside the step that asks it, so "
                    + "every request is answered: remove `@Fair`.", source: variable)
            }
        }
        guard !names.isEmpty else { return }
        _ = try serviceCalls(in: model)
        let requests = try inPlaceRequests(in: model)
        let processNames = Set(processes.map { $0.function.name.text })
        for member in model.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                let isProcess = processNames.contains(function.name.text)
                if isProcess, !function.signature.parameterClause.parameters.isEmpty,
                   let body = function.body, let call = serviceCall(in: body, names: names) {
                    throw HeaderError(message: "A process family can't make service calls yet. Make the call in a process "
                        + "without a parameter.", source: call)
                }
                // An @Action makes requests answered in place: it runs once, in place, when the app takes it. A step of a
                // process and an output handler run on a copy first, so they would ask the gateway more than once.
                if !function.attributes.has(Vocabulary.action), let body = function.body,
                   let call = requestCall(in: body, requests: requests) {
                    throw HeaderError(message: "Only an @Action makes a request answered in place, for now: it runs once, "
                        + "when the app takes it. Make the request in an @Action, or make it `async` and await it in a "
                        + "process.", source: call)
                }
                // A process and its async procedures await requests. Nothing else may read the property.
                if function.signature.effectSpecifiers?.asyncSpecifier == nil, let body = function.body,
                   let read = reference(in: body, names: names, besides: requests) {
                    throw HeaderError(message: "`\(read.baseName.text)` is a service: a step calls one of its requests "
                        + "answered in place, and only a process awaits the others, with `await \(read.baseName.text).call(...)`.",
                        source: read)
                }
            } else if let variable = member.decl.as(VariableDeclSyntax.self), !variable.attributes.has(Vocabulary.service),
                      let read = reference(in: variable, names: names) {
                throw HeaderError(message: "`\(read.baseName.text)` is a service, and a claim is a question about one state: "
                    + "only a step or a process sends a service a request.", source: read)
            }
        }
    }

    private static func serviceCall(in body: CodeBlockSyntax, names: Set<String>) -> FunctionCallExprSyntax? {
        AwaitedCalls(in: body).linked.first { $0.receiver.map { names.contains($0.text) } ?? false }?.call
    }

    /// The first call in `node` of a request answered in place.
    private static func requestCall(in node: some SyntaxProtocol, requests: [String: [String: InPlaceRequest]]) -> FunctionCallExprSyntax? {
        guard !requests.isEmpty else { return nil }
        return node.tokens(viewMode: .sourceAccurate).lazy.compactMap { token -> FunctionCallExprSyntax? in
            guard requests[token.text] != nil, let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return nil }
            return InPlaceRequest.called(at: reference, in: requests)?.call
        }.first
    }

    /// The first read of a service property in `node`, other than a call of one of `requests`, the requests answered in
    /// place.
    private static func reference(
        in node: some SyntaxProtocol, names: Set<String>, besides requests: [String: [String: InPlaceRequest]] = [:]
    ) -> DeclReferenceExprSyntax? {
        node.tokens(viewMode: .sourceAccurate).lazy.compactMap { token -> DeclReferenceExprSyntax? in
            guard names.contains(token.text), let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return nil }
            // `x.payments` names a member of something else; `self.payments` and `payments` name the property.
            if let access = reference.parent?.as(MemberAccessExprSyntax.self), access.declName.id == reference.id,
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind != .keyword(.self) { return nil }
            if let request = InPlaceRequest.called(at: reference, in: requests), request.call != nil { return nil }
            return reference
        }.first
    }

    /// A request a model makes on a `@Service` property that the service answers inside the step that asks it: a
    /// requirement without `async`. A check reads the call as a choice of every reply, in the same step.
    package struct InPlaceRequest: Sendable {
        /// The reply's type as the protocol names it, nil for a request that replies with nothing.
        package let reply: String?
        /// The replies a check tries, as an array literal the gate reads: `[Answer.yes, Answer.no]`. Nil for a request
        /// that replies with nothing, and for a reply a check cannot list, such as `[Arrival]`: a check of the model
        /// then needs a stand-in that answers the request.
        package let replies: String?
        /// For a reply whose type a check cannot list, such as `Int`: the parameter, counted from 0, whose collection the
        /// reply is drawn from (`func next(of ready: [Int]) -> Int`). A check tries every member of that argument, and an
        /// app stops when the gateway replies with a value outside it.
        package var repliesFromArgument: Int?
        /// Each parameter's type as the protocol writes it, in order: what the step's arguments are read against.
        package var parameters: [TypeSyntax] = []

        /// The request `reference` names, when it is `service.request(...)` or `self.service.request(...)`, with the call.
        package static func called(at reference: DeclReferenceExprSyntax, in requests: [String: [String: InPlaceRequest]])
            -> (request: InPlaceRequest, call: FunctionCallExprSyntax?)? {
            var base = ExprSyntax(reference)
            if let access = reference.parent?.as(MemberAccessExprSyntax.self), access.declName.id == reference.id,
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) { base = ExprSyntax(access) }
            guard let property = requests[reference.baseName.text], let named = base.parent?.as(MemberAccessExprSyntax.self),
                  named.base?.id == base.id, let request = property[named.declName.baseName.text] else { return nil }
            let call = named.parent?.as(FunctionCallExprSyntax.self).flatMap { $0.calledExpression.id == named.id ? $0 : nil }
            return (request, call)
        }

        /// The request `call` makes, when it is a request answered in place.
        package static func request(_ call: FunctionCallExprSyntax, in requests: [String: [String: InPlaceRequest]]) -> InPlaceRequest? {
            guard !requests.isEmpty, let named = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
            var base = named.base
            if let access = base?.as(MemberAccessExprSyntax.self),
               access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                base = ExprSyntax(access.declName)
            }
            guard let property = base?.as(DeclReferenceExprSyntax.self)?.baseName.text else { return nil }
            return requests[property]?[named.declName.baseName.text]
        }
    }

    /// For each `@Service` property, the requests of its protocol that are answered in place, by name.
    package static func inPlaceRequests(in model: StructDeclSyntax) throws(HeaderError) -> [String: [String: InPlaceRequest]] {
        let properties = ServiceProperty.all(in: model)
        guard !properties.isEmpty else { return [:] }
        var requests: [String: [String: InPlaceRequest]] = [:]
        for property in properties {
            guard let declared = property.declared(in: model) else { continue }
            let functions = declared.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            for requirement in functions where requirement.signature.effectSpecifiers?.asyncSpecifier == nil {
                let name = requirement.name.text
                guard functions.filter({ $0.name.text == name }).count == 1 else {
                    throw HeaderError(message: "`\(property.requirement)` has several requirements named `\(name)`; give each "
                        + "its own name.", source: requirement)
                }
                if requirement.signature.effectSpecifiers?.throwsClause != nil {
                    throw HeaderError(message: "A request answered in place can't fail yet. Make the failure a case of the "
                        + "reply's type, or make `\(name)` `async` and await it in a process.", source: requirement)
                }
                for parameter in requirement.signature.parameterClause.parameters where !takesValue(parameter.type) {
                    throw HeaderError(message: "A request answered in place takes values: the service cannot change "
                        + "the model's state or run its code. Make `\(parameter.firstName.text)` a plain value, and "
                        + "return what the service says.", source: parameter)
                }
                var reply = requirement.signature.returnClause?.type.trimmedDescription
                var replies: String?
                switch reply {
                case nil, "Void", "()": reply = nil
                case "Bool": replies = "[false, true]"
                case let type? where declaresFiniteEnum(type, in: model):
                    replies = try caseList(of: type, in: model, at: requirement)
                case let type?:
                    // A reply of a type a check cannot list is one of the values the request is handed: the one
                    // parameter that is a collection of the reply's type.
                    let parameters = Array(requirement.signature.parameterClause.parameters)
                    let sources = parameters.indices.filter { collectionElement(parameters[$0].type) == type }
                    guard sources.count == 1, let source = sources.first else {
                        throw HeaderError(message: "A request answered in place replies with `Bool`, nothing, a "
                            + "`CaseIterable` enum the model declares, or one of the values it is handed: a parameter "
                            + "`[\(type)]` or `Set<\(type)>`, so a check can try every reply. `\(name)` has "
                            + (sources.isEmpty ? "no such parameter." : "several; keep one."), source: requirement)
                    }
                    var drawn = InPlaceRequest(reply: reply, replies: nil)
                    drawn.repliesFromArgument = source
                    drawn.parameters = requirement.signature.parameterClause.parameters.map(\.type)
                    requests[property.name, default: [:]][name] = drawn
                    continue
                }
                var request = InPlaceRequest(reply: reply, replies: replies)
                request.parameters = requirement.signature.parameterClause.parameters.map(\.type)
                requests[property.name, default: [:]][name] = request
            }
        }
        // A model's requests are answered all in place or all by await: an app runs the two on different paths, and
        // the in-place one does not yet carry the replies a process waits for.
        if !requests.isEmpty, let awaited = properties.lazy.compactMap({ $0.declared(in: model) })
            .flatMap({ $0.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) } })
            .first(where: { $0.signature.effectSpecifiers?.asyncSpecifier != nil }) {
            throw HeaderError(message: "A model's services answer every request inside the step that asks it, or every "
                + "request by `await`, not both yet. `\(awaited.name.text)` is `async`; the model's other requests are not.",
                source: awaited)
        }
        return requests
    }

    /// The element type of `[T]`, `Array<T>` or `Set<T>`, as written; nil for any other type.
    private static func collectionElement(_ type: TypeSyntax) -> String? {
        if let array = type.as(ArrayTypeSyntax.self) { return array.element.trimmedDescription }
        guard let named = type.as(IdentifierTypeSyntax.self), ["Array", "Set"].contains(named.name.text),
              let arguments = named.genericArgumentClause?.arguments, arguments.count == 1 else { return nil }
        return arguments.first?.argument.trimmedDescription
    }

    /// Whether a request's parameter of type `type` is a value: not `inout`, and not a function the service could call.
    private static func takesValue(_ type: TypeSyntax) -> Bool {
        var type = type
        if let attributed = type.as(AttributedTypeSyntax.self) {
            if attributed.specifiers.contains(where: { $0.trimmedDescription.hasPrefix("inout") }) { return false }
            type = attributed.baseType
        }
        while let wrapped = type.as(TupleTypeSyntax.self), wrapped.elements.count == 1, let only = wrapped.elements.first {
            type = only.type
        }
        if let optional = type.as(OptionalTypeSyntax.self) { type = optional.wrappedType }
        return !type.is(FunctionTypeSyntax.self)
    }

    /// Whether every request the model's services take is answered in place: the model has services, and none of their
    /// requirements is `async`. An app runs such a model on its own struct, with the gateway connected to it.
    package static func answersEveryRequestInPlace(_ model: StructDeclSyntax) -> Bool {
        let properties = ServiceProperty.all(in: model)
        guard !properties.isEmpty else { return false }
        return properties.compactMap { $0.declared(in: model) }.flatMap { $0.memberBlock.members }
            .allSatisfy { $0.decl.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.asyncSpecifier == nil }
    }

    /// The service calls the processes of `model` await, keyed by the awaited call, with the step written for each.
    package static func serviceCalls(in model: StructDeclSyntax) throws(HeaderError) -> [SyntaxIdentifier: ServiceCall] {
        let properties = Dictionary(ServiceProperty.all(in: model).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        guard !properties.isEmpty else { return [:] }
        var calls: [SyntaxIdentifier: ServiceCall] = [:]
        var count = 0
        var formal: [String: Int] = [:]
        for member in model.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self), let body = function.body,
                  function.signature.effectSpecifiers?.asyncSpecifier != nil else { continue }
            for awaited in AwaitedCalls(in: body).linked {
                guard let receiver = awaited.receiver, let property = properties[receiver.text] else { continue }
                guard let declared = property.declared(in: model) else {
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
            throw HeaderError(message: "`\(awaited.name)` is answered inside the step that asks it: call it without `await`.",
                source: awaited.call)
        }
        var failureType: String?
        if let thrown = requirement.signature.effectSpecifiers?.throwsClause {
            guard let type = thrown.type?.trimmedDescription else {
                throw HeaderError(message: "`\(awaited.name)` throws any error, so a check can't try every failure. Write "
                    + "`throws(SomeError)` with an error enum the model declares, or make the failure a case of the reply's type.",
                    source: thrown)
            }
            guard declaresFiniteEnum(type, in: model, conformingTo: "Error") else {
                throw HeaderError(message: "A service throws an error enum the model declares, `CaseIterable` and `Error`, so "
                    + "a check can try every failure. `\(type)` is not one.", source: thrown)
            }
            failureType = type
        }
        let parameters = requirement.signature.parameterClause.parameters
        var arguments: [String] = []
        for parameter in parameters {
            let inner = (parameter.secondName ?? parameter.firstName).text
            arguments.append(parameter.firstName.tokenKind == .wildcard ? inner : "\(parameter.firstName.text): \(inner)")
        }
        let returned = requirement.signature.returnClause?.type.trimmedDescription
        if let returned, !["Void", "()", "Bool"].contains(returned) {
            guard declaresFiniteEnum(returned, in: model) else {
                throw HeaderError(message: "A service replies with `Bool`, nothing, or a `CaseIterable` enum the model declares, "
                    + "so a check can try every reply. `\(returned)` is none of these.", source: requirement)
            }
        }
        let unfair = property.fair ? "" : "@Unfair "
        let call = "await (gateway as! any \(property.requirement)).\(awaited.name)(\(arguments.joined(separator: ", ")))"
        let site = String(reflecting: name)
        let reply = returned.flatMap { ["Void", "()"].contains($0) ? nil : $0 }
        // The cases as the model declares them, written out: what the check tries is what the enum says, never an
        // `allCases` the app might work out differently.
        var domain: String?
        if let reply { domain = reply == "Bool" ? "[false, true]" : try caseList(of: reply, in: model, at: awaited.call) }
        // A step that fails gives no reply: `nil`, or `false` for a request that replies with nothing.
        let given = failureType == nil ? reply : (reply.map { "\($0)?" } ?? "Bool")
        let signature = "private mutating func \(name)\(requirement.signature.parameterClause.trimmedDescription) throws"
            + (given.map { " -> \($0)" } ?? "")
        let head = "@TLAName(\(String(reflecting: label))) \(unfair)@Step " + signature
        let ask = "{ gateway\(failureType.map { " async throws(\($0)) -> \(reply ?? "Void") in try" } ?? " in") \(call) }"
        var checkedBody: [String] = []
        let executableBody: String
        switch (failureType, domain) {
        case (nil, let domain?):
            checkedBody = ["let answer = try #oneOf(\(domain))", "return answer"]
            executableBody = "return try SwiftTLA._serviceAnswer(\(domain), site: \(site)) \(ask)"
        case (nil, nil):
            executableBody = "try SwiftTLA._serviceReturn(site: \(site)) \(ask)"
        case (_?, let domain?):
            checkedBody = ["let failed = try #oneOf([false, true])", "guard !failed else { return nil }",
                           "let answer = try #oneOf(\(domain))", "return answer"]
            executableBody = "return try SwiftTLA._serviceAttempt(\(domain), site: \(site)) \(ask)"
        case (_?, nil):
            checkedBody = ["let failed = try #oneOf([false, true])", "return !failed"]
            executableBody = "return try SwiftTLA._serviceAttemptReturn(site: \(site)) \(ask)"
        }
        let checkedSource = "\(head) {\n" + checkedBody.map { "    \($0)\n" }.joined() + "}"
        let executableSource = "\(signature) {\n    \(executableBody)\n}"
        func declaration(_ source: String) -> FunctionDeclSyntax? {
            Gate.parse(source).statements.first?.item.as(DeclSyntax.self)?.as(FunctionDeclSyntax.self)
        }
        guard let checked = declaration(checkedSource), let executable = declaration(executableSource) else {
            throw HeaderError(message: "The gate could not write the step for this service call.", source: awaited.call)
        }
        var failure: ServiceCall.Failure?
        if let failureType {
            // The same request for a `catch` that reads the error: one step gives whether a reply came, the reply and the
            // error, as a tuple. The value that did not come is a stand-in the process never keeps.
            let caughtName = name + "_caught"
            let parameters = "private mutating func \(caughtName)\(requirement.signature.parameterClause.trimmedDescription) throws"
            let firstError = try firstCase(of: failureType, in: model, at: awaited)
            let parts = ["Bool"] + (reply.map { [$0] } ?? []) + [failureType]
            let tuple = parts.count == 2 ? "Pair" : "Triple"
            let labels = ["first", "second", "third"]
            func made(_ values: [String]) -> String {
                "\(tuple)(" + zip(labels, values).map { "\($0): \($1)" }.joined(separator: ", ") + ")"
            }
            // The gate reads a `Pair` or `Triple`; the machine runs a Swift tuple of the same values.
            let caughtSignature = parameters + " -> (" + parts.joined(separator: ", ") + ")"
            let caughtHead = "@TLAName(\(String(reflecting: label))) \(unfair)@Step " + parameters
                + " -> \(tuple)<" + parts.joined(separator: ", ") + ">"
            let failures = try caseList(of: failureType, in: model, at: awaited.call)
            var caughtBody = ["let failed = try #oneOf([false, true])", "guard failed else {"]
            if let reply, let domain {
                let firstReply = reply == "Bool" ? "false" : try firstCase(of: reply, in: model, at: awaited)
                caughtBody += ["    let answer = try #oneOf(\(domain))", "    return \(made(["true", "answer", firstError]))", "}",
                               "let error = try #oneOf(\(failures))", "return \(made(["false", firstReply, "error"]))"]
            } else {
                caughtBody += ["    return \(made(["true", firstError]))", "}",
                               "let error = try #oneOf(\(failures))", "return \(made(["false", "error"]))"]
            }
            let caughtExecutable = reply == nil
                ? "return try SwiftTLA._serviceAttemptReturn(\(failures), site: \(site)) \(ask)"
                : "return try SwiftTLA._serviceAttempt(\(domain ?? ""), \(failures), site: \(site)) \(ask)"
            guard let checkedCaught = declaration("\(caughtHead) {\n" + caughtBody.map { "    \($0)\n" }.joined() + "}"),
                  let executableCaught = declaration("\(caughtSignature) {\n    \(caughtExecutable)\n}") else {
                throw HeaderError(message: "The gate could not write the step for this service call.", source: awaited.call)
            }
            failure = .init(type: failureType, replies: reply != nil, checked: checkedCaught, executable: executableCaught)
        }
        return ServiceCall(checked: checked, executable: executable, failure: failure)
    }

    /// The first case of the enum `name` the model declares, as `.name`.
    private static func firstCase(of name: String, in model: StructDeclSyntax, at awaited: AwaitedCall) throws(HeaderError) -> String {
        ".\(try cases(of: name, in: model, at: awaited.call)[0])"
    }

    /// Every case of the enum `name` as the model declares it, as an array literal: `[Receipt.approved, Receipt.declined]`.
    package static func caseList(of name: String, in model: StructDeclSyntax, at source: some SyntaxProtocol) throws(HeaderError) -> String {
        "[" + (try cases(of: name, in: model, at: source)).map { "\(name).\($0)" }.joined(separator: ", ") + "]"
    }

    private static func cases(of name: String, in model: StructDeclSyntax, at source: some SyntaxProtocol) throws(HeaderError) -> [String] {
        for member in model.memberBlock.members {
            guard let declared = member.decl.as(EnumDeclSyntax.self), declared.name.text == name else { continue }
            let names = declared.memberBlock.members.flatMap { item in
                item.decl.as(EnumCaseDeclSyntax.self)?.elements.map(\.name.text) ?? []
            }
            if !names.isEmpty { return names }
        }
        throw HeaderError(message: "`\(name)` has no case, so a check has nothing to try.", source: Syntax(source))
    }

    /// Whether the model declares `name` as an enum that is `CaseIterable`, and `conformance` too when given.
    private static func declaresFiniteEnum(_ name: String, in model: StructDeclSyntax, conformingTo conformance: String? = nil) -> Bool {
        model.memberBlock.members.contains { member in
            guard let declared = member.decl.as(EnumDeclSyntax.self), declared.name.text == name else { return false }
            let inherited = Set(declared.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? [])
            return inherited.contains("CaseIterable") && conformance.map { inherited.contains($0) } != false
        }
    }
}

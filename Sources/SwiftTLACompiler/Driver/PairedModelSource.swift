import Foundation
import SwiftSyntax
import SwiftTLA
import SwiftTLAStandardLibraries
import SwiftTLACompilerSupport

/// Reads a pair of machines from the declaration that holds both models and their wires.
///
/// The result is the input of the combining pass, `PairedMachines.combined()`.
package enum PairedModelSource {
    /// A pair as its declaration states it: the input of the combining pass, and each member's own declarations.
    struct Reading {
        let machines: PairedMachines
        let first: Member
        let second: Member
        let ownInvariantLocations: [String: String]

        /// The enums of both members. A type of the pair is named through its model: `Asker.Phase`.
        var enums: [SourceEnum] { first.enums + second.enums }

        var invariantLocations: [String: String] {
            var locations = ownInvariantLocations
            for member in [first, second] {
                for (name, location) in member.model.parsed.invariantLocations {
                    locations[PairedMachines.stepName(role: member.handle, label: name)] = location
                }
            }
            return locations
        }
    }

    /// The pair written in `declaration`, or nil when its `spec` is an ordinary one.
    package static func machines(in declaration: some DeclGroupSyntax & NamedDeclSyntax,
                                 linked: [any TLALinked.Type] = TLAStandardLibrary.linked) throws -> PairedMachines? {
        try read(in: declaration, linked: LinkedDeclarations(linked))?.machines
    }

    static func read(in declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
                     invariantLocation: ((FunctionCallExprSyntax) -> String?)? = nil) throws -> Reading? {
        let members = declaration.memberBlock.members
        guard let specification = try PairedSpecificationSyntax.find(in: members) else { return nil }
        guard let pairDeclaration = declaration.as(EnumDeclSyntax.self),
              !members.contains(where: { $0.decl.is(EnumCaseDeclSyntax.self) }) else {
            throw SourceParseDiagnostic(message: "Declare a pair as a case-less enum that holds its two models.",
                source: specification.closure)
        }
        let pair = pairDeclaration.name.text
        let first = try member(specification.first, handle: specification.firstHandle, in: members, pair: pair,
            closure: specification.closure, linked: linked, invariantLocation: invariantLocation)
        let second = try member(specification.second, handle: specification.secondHandle, in: members, pair: pair,
            closure: specification.closure, linked: linked, invariantLocation: invariantLocation)

        let qualifiedPair = SourceTypeResolver.qualifiedName(of: pairDeclaration).split(separator: ".").map(String.init)
        let pairQualifiers: Set<[String]> = [[], ["Self"], [pair], qualifiedPair]
        var localNames: Set<String> = [specification.firstHandle, specification.secondHandle, specification.linkHandle]
        var wires: [PairedMachines.Wire] = []
        for item in specification.closure.statements {
            guard let call = PairedSpecificationSyntax.deliveryCall(item) else {
                if let declaration = item.item.as(VariableDeclSyntax.self) {
                    localNames.formUnion(declaration.bindings.compactMap {
                        $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
                    })
                }
                continue
            }
            let delivery = try PairedSpecificationSyntax.delivery(call, in: specification)
            let fromFirst = delivery.senderHandle == first.handle
            let sender = fromFirst ? first : second, receiver = fromFirst ? second : first
            guard sender.model.source.effects != nil else {
                throw SourceParseDiagnostic(message: "'\(sender.typeName)' declares no effects, so it has nothing to deliver.",
                    source: call)
            }
            guard let actions = receiver.model.source.header?.actions,
                  let declared = receiver.model.sourceMetadata.enums.first(where: {
                      $0.typeName == actions || $0.typeName == actions + ".Label"
                  }) else {
                throw SourceParseDiagnostic(message: "'\(receiver.typeName)' registers no actions, so it cannot take a message.",
                    source: call)
            }
            guard case .string(let label)? = declared.value(named: delivery.action) else {
                throw SourceParseDiagnostic(
                    message: "'\(delivery.action)' is not an action of '\(receiver.typeName)'. Its actions: "
                        + declared.cases.map(\.name).joined(separator: ", ") + ".",
                    source: call)
            }
            let receiverStep = receiver.specification.sourceAtomicSteps.first { $0.model.label.name == label }
            let hasPayload = receiverStep?.bindings.isEmpty == false
            let hasActionAlias = receiver.hasGeneratedActionAlias(registering: actions)
            let actionDeclaration = receiver.model.members.lazy.compactMap { $0.decl.as(EnumDeclSyntax.self) }
                .first { $0.name.sourceIdentifierName == actions }
            let allowsPayloadReference = hasPayload && actionDeclaration.map { action in
                SourceDeclarationTypes.payloadDeliveryCases(in: action).contains { $0.name.sourceIdentifierName == delivery.action }
            } == true
            if let owner = delivery.actionOwner {
                guard owner.model == receiver.typeName,
                      owner.actionType == actions || (owner.actionType == "Action" && hasActionAlias) else {
                    throw SourceParseDiagnostic(message: "Name a payload action of '\(receiver.typeName).\(actions)'.", source: call)
                }
                guard allowsPayloadReference else {
                    throw SourceParseDiagnostic(message: "'\(delivery.action)' is not a generated payload action of '\(receiver.typeName)'.",
                        source: call)
                }
            } else if hasPayload {
                guard allowsPayloadReference else {
                    let hasOccupiedDelivery = actionDeclaration.map {
                        SourceDeclarationTypes.declaresMember(named: "Delivery", in: $0.memberBlock.members)
                    } == true
                    let nextSafeAction = hasOccupiedDelivery
                        ? "Rename 'Delivery' in '\(receiver.typeName).\(actions)' to make room for the generated payload references."
                        : "Declare one unambiguous receiver action case and its Do step."
                    throw SourceParseDiagnostic(message: "This receiver action has no generated payload reference.",
                        source: delivery.actionExpression, expected: "a generated payload delivery reference",
                        nextSafeAction: nextSafeAction)
                }
                let receiverName = try nativeSourceIdentifier(receiver.typeName)
                let registeredQualifier = receiverName + "." + (try nativeSourceIdentifier(actions))
                let aliasQualifier = receiverName + ".Action"
                let action = try nativeSourceIdentifier(delivery.action)
                let spelling = delivery.actionExpression.trimmedDescription
                let qualifier = hasActionAlias && spelling == "\(aliasQualifier).\(action)" ? aliasQualifier : registeredQualifier
                let reference = "\(qualifier).Delivery.\(action)"
                let replacement = spelling == "\(qualifier).\(action)" || spelling == ".\(action)" ? reference : nil
                throw SourceParseDiagnostic(message: "A payload wire requires the generated delivery reference.",
                    source: delivery.actionExpression, expected: reference, nextSafeAction: "Replace this reference with \(reference).",
                    replacementExpression: replacement)
            } else if let base = delivery.actionExpression.base {
                // A qualified member expression can compute a different action despite sharing a case name.
                // Bind the qualifier to the receiver declaration before using that name.
                guard let path = ParserSession.sourceTypePath(base), let root = path.first, !localNames.contains(root),
                      path.dropLast().last == receiver.typeName,
                      path.last == actions || (path.last == "Action" && hasActionAlias),
                      pairQualifiers.contains(Array(path.dropLast(2))) else {
                    let receiverType = "\(receiver.typeName).\(actions)"
                    throw SourceParseDiagnostic(message: "Name a declared payload-free action of '\(receiverType)'.",
                        source: delivery.actionExpression, expected: "a case of \(receiverType)",
                        nextSafeAction: "Use a contextual action case or qualify it with '\(receiverType)'.")
                }
            }
            wires.append(.init(from: fromFirst ? .first : .second, effect: delivery.effect, action: label,
                unaccepted: delivery.discardsUnaccepted ? .discard : .fail))
        }
        let wired = PairedMachines(name: pair,
            first: .init(role: first.handle, model: first.specification),
            second: .init(role: second.handle, model: second.specification),
            wires: wires, capacity: specification.capacity ?? PairedMachines.defaultCapacity)
        let read = try Rules(specification: specification, first: first, second: second, quiet: wired.isQuiet,
            linked: linked, invariantLocation: invariantLocation)
        return Reading(machines: PairedMachines(name: wired.name, first: wired.first, second: wired.second,
            wires: wired.wires, capacity: wired.capacity, invariants: read.invariants,
            reachabilityProperties: read.reachabilityProperties, temporalProperties: read.temporalProperties,
            ruleLibraryInstances: read.libraryInstances),
            first: first, second: second, ownInvariantLocations: read.invariantLocations)
    }

    // MARK: Rules over both machines

    /// The name a rule's expression uses, after rewriting, for `machine.state.field` or `link.isQuiet`.
    fileprivate static func bindingName(_ handle: String, _ member: String) -> String {
        "__pair_" + handle + "_" + member
    }

    /// The rules of a pair: `Always`, `Invariant`, `Reachable`, `LeadsTo`, and `let` bindings they share.
    ///
    /// A rule reads `machine.state.field` and `link.isQuiet`. Each is rewritten to one name and bound to the
    /// combined model's variable, so that the expression decoder for a single model reads the rule unchanged.
    private struct Rules {
        var invariants: [NamedStatePredicate] = []
        var invariantLocations: [String: String] = [:]
        var reachabilityProperties: [NamedStatePredicate] = []
        var temporalProperties: [NamedTemporal] = []
        var libraryInstances: [FormalModuleInstance] = []

        init(specification: PairedSpecificationSyntax.Specification, first: Member, second: Member, quiet: StateExpr,
             linked: LinkedDeclarations, invariantLocation: ((FunctionCallExprSyntax) -> String?)?) throws {
            // The two models may each declare a type with the same name, so the pair names a type through its model.
            let handles = [first.handle, second.handle, specification.linkHandle]
            let parser = ParserSession(sourceTypes: SourceTypeMetadata(enums: first.enums + second.enums),
                importedModules: linked.modules, linkedLibraries: ParserSession.readLinkedLibraries(linked.librarySources),
                scope: .empty.extending(bindings: handles.map { ($0, .variable($0)) }))
            var scope = ParserSession.TypedFacadeScope.empty
                .extending(binding: PairedModelSource.bindingName(specification.linkHandle, "isQuiet"), to: quiet, shape: .bool)
            var known = quiet.freeVariableNames
            for member in [first, second] {
                for entry in member.model.parsed.authoredStateFields {
                    let shape: CompiledValueType
                    switch entry.type {
                    case .int, .bool, .string: shape = entry.type
                    case .named(let name) where member.model.sourceMetadata.enums.contains(where: { $0.typeName == name }):
                        shape = .named(member.typeName + "." + name)
                    default: continue
                    }
                    let variable = PairedMachines.variableName(role: member.handle, field: entry.field.name)
                    known.insert(variable)
                    scope = scope.extending(binding: PairedModelSource.bindingName(member.handle, entry.field.name),
                        to: .variable(variable), shape: shape)
                }
            }
            let rewriter = HandleRewriter(machines: [first.handle, second.handle], link: specification.linkHandle)
            guard let rewritten = rewriter.rewrite(specification.closure).as(ClosureExprSyntax.self),
                  rewritten.statements.count == specification.closure.statements.count else {
                throw SourceParseDiagnostic(message: "The pair's closure could not be read.", source: specification.closure)
            }
            func value(_ expression: ExprSyntax, at source: some SyntaxProtocol) throws -> StateExpr {
                let decoded = parser.decodeTypedFacadeValue(expression, scope: scope)
                if let diagnostic = parser.linkedLibraryDiagnostic { throw diagnostic }
                guard let value = decoded else {
                    throw SourceParseDiagnostic(
                        message: parser.algorithmParseFailure ?? "A rule of a pair reads Int, Bool, String and enum state fields "
                            + "of the two machines, link.isQuiet and earlier let bindings.",
                        source: source)
                }
                // The decoder reads an unbound name as a variable. A rule may name the pair's state only.
                if let unknown = value.freeVariableNames.subtracting(known).min() {
                    throw SourceParseDiagnostic(
                        message: "'\(unknown.replacingOccurrences(of: "__pair_", with: ""))' is not a state field of the pair "
                            + "that a rule can read.",
                        source: source)
                }
                return value
            }
            for (source, item) in zip(specification.closure.statements, rewritten.statements) {
                if PairedSpecificationSyntax.deliveryCall(source) != nil { continue }
                if let declaration = item.item.as(VariableDeclSyntax.self) {
                    guard declaration.bindingSpecifier.text == "let", declaration.bindings.count == 1,
                          let binding = declaration.bindings.first,
                          let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                          let initializer = binding.initializer?.value else {
                        throw SourceParseDiagnostic(message: "Bind one shared condition with let name = expression.", source: source)
                    }
                    scope = scope.extending(binding: name, to: try value(initializer, at: source),
                        shape: parser.typedFacadeValueType(initializer, scope: scope))
                    continue
                }
                guard case .expr(let expression) = item.item, let call = expression.as(FunctionCallExprSyntax.self),
                      let kind = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
                      let first = call.arguments.first, first.label == nil,
                      let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty else {
                    throw SourceParseDiagnostic(
                        message: "A pair reads Deliver, Always, Invariant, Reachable, LeadsTo and let, each rule with a literal name.",
                        source: source)
                }
                func predicate() throws -> StateExpr {
                    guard call.arguments.count == 1, let closure = call.trailingClosure, call.additionalTrailingClosures.isEmpty,
                          closure.statements.count == 1, case .expr(let body)? = closure.statements.first?.item else {
                        throw SourceParseDiagnostic(message: "Write the rule as \(kind)(\"\(name)\") { condition }.", source: source)
                    }
                    return try value(body, at: source)
                }
                switch kind {
                case "Always", "Invariant":
                    invariants.append(.init(name: name, body: try predicate(), reference: .init(name: name)))
                    if let original = source.item.as(FunctionCallExprSyntax.self), let location = invariantLocation?(original) {
                        invariantLocations[name] = location
                    }
                case "Reachable":
                    reachabilityProperties.append(.init(name: name, body: try predicate(), reference: .init(name: name)))
                case "LeadsTo":
                    let arguments = Array(call.arguments)
                    guard arguments.count == 3, arguments[1].label == nil, arguments[2].label == nil,
                          call.trailingClosure == nil else {
                        throw SourceParseDiagnostic(message: "Write LeadsTo(\"\(name)\", condition, result).", source: source)
                    }
                    temporalProperties.append(NamedTemporal(name: name,
                        expr: .leadsTo(try value(arguments[1].expression, at: source), try value(arguments[2].expression, at: source)),
                        bindings: [], reference: .init(name: name)))
                default:
                    throw SourceParseDiagnostic(
                        message: "A pair reads Deliver, Always, Invariant, Reachable, LeadsTo and let. '\(kind)' is not one of them.",
                        source: source)
                }
            }
            libraryInstances = try parser.linkedLibraryInstances()
        }
    }

    /// Replaces `machine.state.field` and `link.isQuiet` with one name each.
    private final class HandleRewriter: SyntaxRewriter {
        private let machines: Set<String>
        private let link: String

        init(machines: Set<String>, link: String) {
            self.machines = machines
            self.link = link
            super.init()
        }

        override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
            let member = node.declName.baseName.sourceIdentifierName
            var handle: String?
            if let state = node.base?.as(MemberAccessExprSyntax.self), state.declName.baseName.text == "state",
               let machine = state.base?.as(DeclReferenceExprSyntax.self)?.baseName.text, machines.contains(machine) {
                handle = machine
            } else if member == "isQuiet", node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == link {
                handle = link
            }
            guard let handle else { return super.visit(node) }
            return ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(PairedModelSource.bindingName(handle, member)))
                .with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia))
        }
    }

    struct Member {
        let typeName: String
        let handle: String
        let model: ModelSourceCompiler.ParsedModel
        /// The member's enums, each named through the member: `Asker.Phase`.
        let enums: [SourceEnum]
        /// The member's parsed model with each state field's type named through the member.
        let specification: TLASpec

        /// A pair member is a nested model enum. Its generated host alias is available when it has a
        /// registered machine state and the source has left that name available to the emitter.
        func hasGeneratedActionAlias(registering actionType: String) -> Bool {
            guard model.source.header?.state != nil,
                  SwiftBackend.hostTypeAlias("Action", registered: actionType) == actionType else { return false }
            return !SourceDeclarationTypes.declaresMember(named: "Action", in: model.members)
        }
    }

    private static func member(_ name: String, handle: String, in members: MemberBlockItemListSyntax, pair: String,
                               closure: ClosureExprSyntax, linked: LinkedDeclarations,
                               invariantLocation: ((FunctionCallExprSyntax) -> String?)?) throws -> Member {
        let declaration = try PairedSpecificationSyntax.nestedModel(named: name, in: members, pair: pair, at: closure)
        let model = try ModelSourceCompiler.parsedModel(declaration, linked: linked, invariantLocation: invariantLocation)
        let enums = try SourceDeclarationTypes.collectEnumVariables(from: model.members, prefix: name + ".")
        var specification = model.specification
        // Both models may declare a type with the same name, so the combined model names each type through its model.
        specification.variables = try specification.variables.map { variable in
            let type = try variable.resolvedValueType
                ?? variable.generatedSwiftType.map(model.sourceTypeResolver.resolve)
            let qualified: CompiledValueType
            switch type {
            case .int?, .bool?, .string?: qualified = type!
            case .named(let local)? where enums.contains(where: { $0.typeName == name + "." + local }):
                qualified = .named(name + "." + local)
            default:
                throw SourceParseDiagnostic(
                    message: "State field '\(variable.name)' of '\(name)' has a type that a pair does not combine yet. "
                        + "A model in a pair has Int, Bool, String and enum state fields.",
                    source: declaration.name)
            }
            return NamedVar(name: variable.name, initialization: variable.initialization, tlaName: variable.tlaName,
                displayLabel: variable.displayLabel, resolvedValueType: qualified, origin: variable.origin, isControl: variable.isControl)
        }
        for step in specification.sourceAtomicSteps {
            for binding in step.bindings where !PairedMachines.isDeliveryPayloadType(binding.generatedSwiftType) {
                throw SourceParseDiagnostic(
                    message: "Argument '\(binding.name)' of action '\(step.model.label.name)' of '\(name)' has a type that "
                        + "a pair does not combine yet. An action of a model in a pair takes Int, String and Bool arguments.",
                    source: declaration.name)
            }
        }
        return Member(typeName: name, handle: handle, model: model, enums: enums, specification: specification)
    }
}

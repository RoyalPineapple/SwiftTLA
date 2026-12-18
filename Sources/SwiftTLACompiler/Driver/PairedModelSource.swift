import Foundation
import SwiftSyntax
import SwiftTLA
import SwiftTLAStandardLibraries
import SwiftTLACompilerSupport

/// Reads a pair of machines from the declaration that holds both models and their wires.
///
/// The result is the input of the combining pass, `PairedMachines.combined()`.
package enum PairedModelSource {
    /// A pair as its declaration states it: the input of the combining pass, and each member's own declarations,
    /// in the order of `machines.members`.
    struct Reading {
        let machines: PairedMachines
        let members: [Member]
        let ownInvariantLocations: [String: String]

        /// The enums of every member. A type of the composition is named through its model: `Asker.Phase`.
        var enums: [SourceEnum] { members.flatMap(\.enums) }

        var invariantLocations: [String: String] {
            var locations = ownInvariantLocations
            for member in members {
                for (name, location) in member.model.parsed.invariantLocations {
                    locations[PairedMachines.stepName(role: member.handle, label: name)] = location
                }
            }
            return locations
        }
    }

    /// The pair written in `declaration`, if it declares two paired machines.
    package static func machines(in declaration: some DeclGroupSyntax & NamedDeclSyntax,
                                 linked: [any TLALinked.Type] = TLAStandardLibrary.linked) throws -> PairedMachines? {
        try read(in: declaration, linked: LinkedDeclarations(linked))?.machines
    }

    static func read(in declaration: some DeclGroupSyntax, linked: LinkedDeclarations,
                     invariantLocation: ((Syntax) -> String?)? = nil) throws -> Reading? {
        let members = declaration.memberBlock.members
        guard let specification = try PairedSpecificationSyntax.find(in: members) else { return nil }
        guard let pairDeclaration = declaration.as(StructDeclSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare the pair as a struct holding its two models.",
                source: specification.source)
        }
        let pair = pairDeclaration.name.text
        let first = try member(specification.first, handle: specification.firstHandle, in: members, pair: pair,
            site: specification.source, linked: linked, invariantLocation: invariantLocation)
        let second = try member(specification.second, handle: specification.secondHandle, in: members, pair: pair,
            site: specification.source, linked: linked, invariantLocation: invariantLocation)

        let qualifiedPair = SourceTypeResolver.qualifiedName(of: pairDeclaration).split(separator: ".").map(String.init)
        let pairQualifiers: Set<[String]> = [[], ["Self"], [pair], qualifiedPair]
        var localNames: Set<String> = [specification.firstHandle, specification.secondHandle, specification.linkHandle]
        var wires: [PairedMachines.Wire] = []
        for item in specification.statements {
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
            let label = try receiverStep(delivery.action, owner: delivery.actionOwner,
                expression: delivery.actionExpression, from: fromFirst ? first : second, to: fromFirst ? second : first,
                localNames: localNames, qualifiers: pairQualifiers, at: call)
            wires.append(.init(from: fromFirst ? .first : .second, effect: delivery.effect, action: label,
                unaccepted: delivery.discardsUnaccepted ? .discard : .fail))
        }
        let wired = PairedMachines(name: pair,
            first: .init(role: first.handle, model: first.specification),
            second: .init(role: second.handle, model: second.specification),
            wires: wires, capacity: specification.capacity ?? PairedMachines.defaultCapacity)
        let read = try Rules(specification: specification, members: [first, second], quiet: wired.isQuiet,
            linked: linked, invariantLocation: invariantLocation)
        return Reading(machines: wired.with(invariants: read.invariants,
            reachabilityProperties: read.reachabilityProperties, temporalProperties: read.temporalProperties,
            ruleLibraryInstances: read.libraryInstances),
            members: [first, second], ownInvariantLocations: read.invariantLocations)
    }

    /// The label of the receiver's step that `action` names, after the checks that the name binds to the receiver.
    private static func receiverStep(_ action: String, owner: PairedSpecificationSyntax.Delivery.ActionOwner?,
                                     expression: MemberAccessExprSyntax, from sender: Member, to receiver: Member,
                                     localNames: Set<String>, qualifiers: Set<[String]>,
                                     at call: some SyntaxProtocol) throws -> String {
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
        guard case .string(let label)? = declared.value(named: action) else {
            throw SourceParseDiagnostic(
                message: "'\(action)' is not an action of '\(receiver.typeName)'. Its actions: "
                    + declared.cases.map(\.name).joined(separator: ", ") + ".",
                source: call)
        }
        let receiverStep = receiver.specification.sourceAtomicSteps.first { $0.model.label.name == label }
        let hasPayload = receiverStep?.bindings.isEmpty == false
        let actionDeclaration = receiver.model.members.lazy.compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.sourceIdentifierName == actions }
        let allowsPayloadReference = hasPayload && actionDeclaration.map { declaration in
            SourceDeclarationTypes.payloadDeliveryCases(in: declaration).contains { $0.name.sourceIdentifierName == action }
        } == true
        if let owner {
            guard owner.model == receiver.typeName, !localNames.contains(owner.model),
                  owner.actionType == actions else {
                throw SourceParseDiagnostic(message: "Name a payload action of '\(receiver.typeName).\(actions)'.", source: call)
            }
            guard allowsPayloadReference else {
                throw SourceParseDiagnostic(message: "'\(action)' is not a generated payload action of '\(receiver.typeName)'.",
                    source: call)
            }
        } else if hasPayload {
            guard allowsPayloadReference else {
                throw SourceParseDiagnostic(message: "This receiver action has no generated payload reference.",
                    source: expression, expected: "a generated payload delivery reference",
                    nextSafeAction: "Declare one unambiguous receiver @Action method.")
            }
            let receiverName = try nativeSourceIdentifier(receiver.typeName)
            let qualifier = receiverName + "." + (try nativeSourceIdentifier(actions))
            let name = try nativeSourceIdentifier(action)
            let spelling = expression.trimmedDescription
            let reference = "\(qualifier).Delivery.\(name)"
            let replacement = spelling == "\(qualifier).\(name)" || spelling == ".\(name)" ? reference : nil
            throw SourceParseDiagnostic(message: "A payload wire requires the generated delivery reference.",
                source: expression, expected: reference, nextSafeAction: "Replace this reference with \(reference).",
                replacementExpression: replacement)
        } else if let base = expression.base {
            // A qualified member expression can compute a different action despite sharing a case name.
            // Bind the qualifier to the receiver declaration before using that name.
            guard let path = ParserSession.sourceTypePath(base), let root = path.first, !localNames.contains(root),
                  path.dropLast().last == receiver.typeName,
                  path.last == actions,
                  qualifiers.contains(Array(path.dropLast(2))) else {
                let receiverType = "\(receiver.typeName).\(actions)"
                throw SourceParseDiagnostic(message: "Name a declared payload-free action of '\(receiverType)'.",
                    source: expression, expected: "a case of \(receiverType)",
                    nextSafeAction: "Use a contextual action case or qualify it with '\(receiverType)'.")
            }
        }
        return label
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

        init(specification: PairedSpecificationSyntax.Specification, members: [Member], quiet: StateExpr,
             linked: LinkedDeclarations, invariantLocation: ((Syntax) -> String?)?) throws {
            let reader = ClaimReader(members: members, link: specification.linkHandle, quiet: quiet, linked: linked)
            let parser = reader.parser
            var scope = reader.scope
            let rewriter = reader.rewriter
            guard let rewritten = rewriter.rewrite(specification.statements).as(CodeBlockItemListSyntax.self),
                  rewritten.count == specification.statements.count else {
                throw SourceParseDiagnostic(message: "The pair's body could not be read.", source: specification.source)
            }
            func value(_ expression: ExprSyntax, at source: some SyntaxProtocol) throws -> StateExpr {
                try reader.value(expression, scope: scope, at: source)
            }
            for (source, item) in zip(specification.statements, rewritten) {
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
                    if let original = source.item.as(FunctionCallExprSyntax.self), let location = invariantLocation?(Syntax(original)) {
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

    /// What reads a rule of a pair: the parser, and the names bound to the members' state fields.
    ///
    /// A rule reads `machine.state.field` and `link.isQuiet`.
    /// Each is rewritten to one name and bound to the combined model's variable, so that the expression decoder for a
    /// single model reads the claim unchanged.
    private struct ClaimReader {
        let parser: ParserSession
        let scope: ParserSession.TypedFacadeScope
        let rewriter: HandleRewriter
        private let known: Set<String>

        init(members: [Member], link: String?, quiet: StateExpr, linked: LinkedDeclarations) {
            // The members may each declare a type with the same name, so a claim names a type through its model.
            let handles = members.map(\.handle) + (link.map { [$0] } ?? [])
            parser = ParserSession(sourceTypes: SourceTypeMetadata(enums: members.flatMap(\.enums)),
                importedModules: linked.modules, linkedLibraries: ParserSession.readLinkedLibraries(linked.librarySources),
                scope: .empty.extending(bindings: handles.map { ($0, .variable($0)) }))
            var scope = ParserSession.TypedFacadeScope.empty
            var known = quiet.freeVariableNames
            if let link {
                scope = scope.extending(binding: PairedModelSource.bindingName(link, "isQuiet"), to: quiet, shape: .bool)
            }
            for member in members {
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
            self.scope = scope
            self.known = known
            rewriter = HandleRewriter(machines: Set(members.map(\.handle)), link: link)
        }

        /// The value of a rewritten expression. It may read the members' state only.
        func value(_ expression: ExprSyntax, scope: ParserSession.TypedFacadeScope, at source: some SyntaxProtocol)
            throws -> StateExpr {
            let decoded = parser.decodeTypedFacadeValue(expression, scope: scope)
            if let diagnostic = parser.unorderedFirstDiagnostic ?? parser.linkedLibraryDiagnostic { throw diagnostic }
            guard let value = decoded else {
                throw SourceParseDiagnostic(
                    message: parser.algorithmParseFailure ?? "A claim reads Int, Bool, String and enum state fields "
                        + "of the machines, and earlier let bindings.",
                    source: source)
            }
            try requireKnown(value.freeVariableNames, at: source)
            return value
        }

        /// The decoder reads an unbound name as a variable. A claim may name the composition's state only.
        func requireKnown(_ names: Set<String>, at source: some SyntaxProtocol) throws {
            if let unknown = names.subtracting(known).min() {
                throw SourceParseDiagnostic(
                    message: "'\(unknown.replacingOccurrences(of: "__pair_", with: ""))' is not a state field of the pair "
                        + "that a rule can read.",
                    source: source)
            }
        }
    }

    /// Replaces `machine.state.field` and `link.isQuiet` with one name each.
    private final class HandleRewriter: SyntaxRewriter {
        private let machines: Set<String>
        private let link: String?

        init(machines: Set<String>, link: String?) {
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
            } else if let link, member == "isQuiet", node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == link {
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
        /// What the generated machine needs to build the member's struct and call its methods.
        let authored: GeneratedSurface.AuthoredStruct?
    }

    private static func member(_ name: String, handle: String, in members: MemberBlockItemListSyntax, pair: String,
                               site: Syntax, linked: LinkedDeclarations,
                               invariantLocation: ((Syntax) -> String?)?) throws -> Member {
        let declaration = try PairedSpecificationSyntax.nestedModel(named: name, in: members, pair: pair, at: site)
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
        return Member(typeName: name, handle: handle, model: model, enums: enums, specification: specification,
            authored: (try? StructModelSyntax.read(declaration))?.generatedMachineFacts)
    }
}

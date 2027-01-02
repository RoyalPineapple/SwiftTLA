import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import enum SwiftTLACheckedModel.Stmt
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.InPlaceStepSyntax

/// A model written as one Swift struct. Stored properties declare configuration and state,
/// mutating methods declare actions and marked getters declare the checks.
package struct StructModelSyntax {
    package typealias Parameter = Gate.InputParameter

    package struct ActionMethod {
        let function: FunctionDeclSyntax
        let formalName: String
        let swiftName: String
        let parameters: [Parameter]
        let input: Gate.ActionHeader?
        var processTurn: SwiftTLACheckedModel.Model.Process.Plan.Turn?
        var isProcessTurn: Bool { processTurn != nil }
        var caseName: String { processTurn?.action ?? formalName }
        var turnResult = Gate.StepResult.unit
        var body: CodeBlockItemListSyntax { function.body?.statements ?? [] }

        /// Gate has checked the terminal result expression. Only the preceding statements
        /// update state. The native turn records the result of that same method invocation.
        var updates: CodeBlockItemListSyntax {
            guard input?.result != nil, body.last?.item.is(ReturnStmtSyntax.self) == true else { return body }
            return CodeBlockItemListSyntax(body.dropLast())
        }
    }

    struct CheckingProperty {
        typealias Role = Gate.CheckingRole
        let check: Gate.CheckingDeclaration
        let claimIndex: Int?
        let declaration: DeclSyntax
        let parameters: [Parameter]
        var role: Role { check.role }
        var name: String { check.name.tla ?? check.name.unescapedSwift }
        var displayLabel: String? { check.name.displayLabel }
        let resultType: TypeSyntax
        let body: CodeBlockItemListSyntax

        /// The author's method name of a `@Temporal` method, whose parameters the claim is made for.
        var temporalMethod: String? {
            guard role == .temporal else { return nil }
            return declaration.as(FunctionDeclSyntax.self)?.name.text
        }

        /// The author's method name of a `@Fairness` method, one promise for each value of its parameter.
        var fairnessMethod: String? {
            guard role == .fairness else { return nil }
            return declaration.as(FunctionDeclSyntax.self)?.name.text
        }

        /// The key type and the ids of a claim per id written `TotalMap(keys: ids) { ... }`: ids fixed by the author.
        var perIdKeys: (key: TypeSyntax, ids: ExprSyntax)? {
            guard role.temporalWord != nil, case .fixed(let key)? = Gate.PerIdClaim.Result(resultType),
                  body.count == 1, let item = body.first?.item else { return nil }
            let expression = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression
            guard let ids = expression.flatMap(Gate.PerIdClaim.init(totalMap:))?.ids else { return nil }
            return (key, ids)
        }
    }

    package let model: StructDeclSyntax
    /// Retain the original syntax nodes and owner ordinals, including every method body.
    let layoutMembers: [MemberBlockItemSyntax]
    let state: [Gate.StoredProperty]
    let settings: [Gate.StoredProperty]
    var stateFields: [MemberBlockItemSyntax] { state.map(\.member) }
    /// `static var initial: State`, as written. `filter` on a syntax collection moves every offset, so the members are
    /// filtered as an array and keep their authored positions.
    var preferredStart: [MemberBlockItemSyntax] {
        Array(model.memberBlock.members).filter { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  variable.modifiers.contains(where: { $0.name.text == "static" }),
                  let binding = variable.bindings.first else { return false }
            return binding.pattern.trimmedDescription == "initial"
                && binding.typeAnnotation?.type.trimmedDescription == Self.stateTypeName
        }
    }
    var configurationFields: [MemberBlockItemSyntax] { settings.map(\.member) }
    let constants: [VariableDeclSyntax]
    /// Computed instance properties: values derived from the configuration, constants or state, read by name.
    let derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)]
    /// The model's processes in reading order.
    let processes: [ProcessMethod]
    /// The model's one process, when it has exactly one. Its claims read `position` itself.
    var soleProcess: ProcessMethod? { processes.count == 1 ? processes.first : nil }
    let enabledSites: [Gate.EnabledSite]
    let checkedModel: SwiftTLACheckedModel.Model?
    /// Action queries belong to the complete holder, whose field indices
    /// include owned roles outside the local layout.
    let actionOwner: SwiftTLACheckedModel.Model?
    let checkedInputs: [SwiftTLACheckedModel.Model.Action]?
    let libraryBodies: [String: String]
    /// The methods the author wrote with `throws` or awaited with `try`. Their async twins throw too.
    var throwingMethods: Set<String> = []
    let procedures: [FunctionDeclSyntax]
    let effectDeclaration: String?
    let memberGetters: Set<String>
    /// Whether the model holds members (`@Owned` or `@Linked`). Such a model keeps no outputs in its state: what it says
    /// leaves it, so it has no `lastOutputs` a claim could read.
    let holdsMembers: Bool
    let actions: [ActionMethod]
    let actionCases: [String: GeneratedSurface.ActionCase]
    let properties: [CheckingProperty]
    let refinements: [Gate.RefinementDeclaration.Binding]
    /// The start of each state property that `init` sets, by name.
    let initialValues: [String: ExprSyntax]
    /// State declarations whose initializers call the model choice primitive.
    let initialDomains: [String: ExprSyntax]

    package var typeName: String { model.name.text }

    /// What the generated machine needs to build the author's struct and call its `@Action` methods.
    var generatedMachineFacts: GeneratedSurface.AuthoredStruct {
        let methods = actions.compactMap { action -> (String, GeneratedSurface.AuthoredStruct.Method)? in
            guard let input = action.input else { return nil }
            let checked = checkedInputs?.first { $0.name.unescapedSwift == input.name.unescapedSwift }
            let sent = Set(checked?.parameters.indices.filter { checked?.parameters[$0].domain == .sentByHolder } ?? [])
            return (input.name.unescapedSwift, GeneratedSurface.AuthoredStruct.Method(labels: action.parameters.map(\.callLabel),
                domains: action.parameters.indices.map {
                    let parameter = action.parameters[$0]
                    let name = Name.unescaped(parameter.name)
                    if parameter.domain != nil {
                        return (name, .authored(Self.domainFunctionName(method: action.swiftName, parameter: $0)))
                    }
                    return (name, parameter.isMemberID ? .copyID(parameter.type.trimmedDescription) : nil)
                }, sentByHolder: sent, resultType: input.result?.trimmedDescription, presentType: input.present?.trimmedDescription,
                parameterTypes: action.parameters.map(\.type.trimmedDescription),
                parameterModelTypes: checked?.parameters.map(\.type) ?? []))
        }
        var facts = GeneratedSurface.AuthoredStruct(
            actions: Dictionary(methods) { first, _ in first }, processes: processes.map(\.checked))
        facts.reads = Gate.EnabledReads(model)
        let dependencies = checkedModel?.claimDependencies
        var moveNames: [String: String] = [:]
        for property in properties {
            let checked = property.claimIndex.flatMap { dependencies?[$0] }
            let name = checked?.name ?? property.check.name
            let key = name.tla ?? name.unescapedSwift
            switch property.role {
            case .invariant where property.check.readsPrevious:
                facts.moveClaims.insert(key)
                moveNames[key] = name.unescapedSwift
            case .invariant:
                facts.invariants[key] = .init(getter: name.unescapedSwift,
                    query: property.query(requirements: checked?.requirements))
            case .reachable:
                facts.reachable[key] = .init(getter: name.unescapedSwift, query: nil)
            default: break
            }
        }
        for process in processes {
            for (region, call) in process.linkedCalls {
                facts.linkedReplies[region] = (call.serviceType.trimmedDescription, call.invocation.name)
            }
        }
        facts.hasPreferredStart = !preferredStart.isEmpty
        facts.emptyValues = InPlaceStepSyntax.emptyValues(of: stateFields)
        facts.stateTypes = Dictionary(state.compactMap { field in
            field.binding.typeAnnotation.map { (field.name, $0.type.trimmedDescription) }
        }) { first, _ in first }
        facts.processFamilyTypes = processes.map { $0.parameter?.type.trimmedDescription }
        facts.constraints = claimNames(.constraint)
        facts.actionConstraints = claimNames(.actionConstraint)
        facts.assumptions = claimNames(.assumption).map(\.swiftName)
        if let checkedModel {
            for helper in checkedModel.helpers where helper.isStateView {
                let swift = helper.name.unescapedSwift
                facts.views[helper.name.tla ?? swift] = swift
            }
        } else {
            for property in properties where property.role == .stateView {
                facts.views[property.name] = property.check.name.unescapedSwift
            }
        }
        // A computed property always declares its type.
        for property in model.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }) {
            for binding in property.bindings {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      facts.views.values.contains(Name.unescaped(name.text)),
                      let type = binding.typeAnnotation?.type.trimmedDescription else { continue }
                facts.viewTypes[Name.unescaped(name.text)] = type
            }
        }
        facts.fairnessGroups = claimProperties(.fairness)
        facts.fairnessProjections = fairnessProjections
        facts.claimSwiftNames = facts.invariants.mapValues(\.getter)
        facts.claimSwiftNames.merge(moveNames) { first, _ in first }
        facts.claimSwiftNames.merge(facts.reachable.mapValues(\.getter)) { first, _ in first }
        facts.claimSwiftNames.merge(claimProperties(.temporal)) { first, _ in first }
        for role in [CheckingProperty.Role.eventually, .alwaysEventually, .eventuallyAlways, .leadsTo] {
            facts.claimSwiftNames.merge(claimProperties(role)) { first, _ in first }
            guard let word = role.temporalWord else { continue }
            for (formal, swift) in claimNames(role) {
                let property = properties.first { $0.check.name.unescapedSwift == swift }
                facts.temporalMarks[formal] = .init(word: word, source: property?.check.source?.baseName.text,
                    perId: property.map { Gate.PerIdClaim.Result($0.resultType) != nil } ?? false)
            }
        }
        // A `@Temporal` method takes its parameters by the labels the machine calls it with.
        facts.temporalLabels = Dictionary(properties.filter { $0.role == .temporal }.compactMap { property -> (String, [String?])? in
            guard property.declaration.is(FunctionDeclSyntax.self) else { return nil }
            return (property.name, property.parameters.map(\.callLabel))
        }) { first, _ in first }
        for property in properties where property.role == .temporal {
            if let method = property.temporalMove(in: model) {
                facts.temporalMoves[property.name] = method.name
            }
        }
        for property in properties {
            if let method = property.temporalMethod {
                facts.temporalDomains[property.name] = property.parameters.indices.map {
                    property.parameters[$0].domain == nil ? nil : Self.domainFunctionName(method: method, parameter: $0)
                }
            } else if property.perIdKeys != nil {
                facts.temporalDomains[property.name] = [Self.domainFunctionName(method: property.check.name.unescapedSwift, parameter: 0)]
            }
        }
        let entry = layoutMembers.compactMap { $0.decl.as(InitializerDeclSyntax.self) }.first
        facts.startParameters = entry?.signature.parameterClause.parameters.map { Name.unescaped($0.firstName.text) }
            ?? settings.map(\.name)
        // The selecting initializer takes a choice for each stored field that makes one, in declaration order.
        let started = Set(state.filter { $0.binding.initializer != nil }.map(\.name)).union(initialValues.keys)
        facts.startChoices = state.map(\.name).filter { initialDomains[$0] != nil && started.contains($0) }
        return facts
    }

    /// The Swift name of each `@Invariant` or `@Reachable` property, by its formal name: the machine reads the property itself.
    private func claimProperties(_ role: CheckingProperty.Role) -> [String: String] {
        Dictionary(claimNames(role).map { ($0.formalName, $0.swiftName) }) { first, _ in first }
    }

    /// The claims of `role` the machine reads from the author's struct, in source order.
    private func claimNames(_ role: CheckingProperty.Role) -> [(formalName: String, swiftName: String)] {
        if let checkedModel {
            func names(_ name: SwiftTLACheckedModel.Name) -> (String, String) {
                let swift = name.unescapedSwift
                return (name.tla ?? swift, swift)
            }
            switch role {
            case .fairness:
                // Fairness methods are called with their population, not as zero-argument getters.
                let getters = Set(properties.filter { $0.declaration.is(VariableDeclSyntax.self) }.map(\.name))
                return checkedModel.fairnessGroups.map { names($0.name) }.filter { getters.contains($0.0) }
            case .temporal, .eventually, .alwaysEventually, .eventuallyAlways, .leadsTo:
                // The checked model holds both kinds as temporal claims; the mark on the property tells them apart.
                let marked = Set(properties.filter { $0.role == role }.map(\.check.name.unescapedSwift))
                return checkedModel.temporals.map { names($0.name) }.filter { marked.contains($0.1) }
            case .symmetry: return []
            default:
                guard let kind = role.claimRole else { return [] }
                return checkedModel.claims.filter { $0.role == kind }.map { names($0.name) }
            }
        }
        // A holder's own part has no checked model of its own (`checkedModel` is nil). The holder's
        // check covers the body, while Swift still needs call sites for the declared properties.
        return properties.filter { $0.role == role }.compactMap { property -> (formalName: String, swiftName: String)? in
            if property.declaration.is(FunctionDeclSyntax.self), role == .fairness { return nil }
            return (property.name, property.check.name.unescapedSwift)
        }
    }

    /// The values written in a setting's `@In(values)`.
    static func settingDomain(_ setting: Gate.StoredProperty) -> ExprSyntax? {
        setting.variable.attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }
            .first { $0.attributeName.trimmedDescription == "In" }?
            .arguments?.as(LabeledExprListSyntax.self)?.first?.expression
    }

    /// The earlier setting whose values a setting's `@In(\Self.name)` names, if its domain is such a key path.
    package static func settingDomainSetting(_ setting: Gate.StoredProperty) -> String? {
        guard let path = settingDomain(setting)?.as(KeyPathExprSyntax.self), path.components.count == 1,
              let property = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self) else { return nil }
        return property.declName.baseName.sourceIdentifierName
    }

    private static func fairnessValueName(_ rule: String, label: String) -> String {
        "_swiftTLAFairness_\(label)_\(rule)"
    }

    /// The fairness rules that count only steps changing a value (`on:`) or keeping one (`preserving:`), in source
    /// order: `@Fairness` getters and `@Fair(on: \Self.value)` actions. Each value is a member of the author's struct.
    package var fairnessProjections: [GeneratedSurface.FairnessProjection] {
        var rules: [GeneratedSurface.FairnessProjection] = []
        for action in actions where !action.isProcessTurn {
            for attribute in action.function.attributes.compactMap({ $0.as(AttributeSyntax.self) })
            where attribute.attributeName.trimmedDescription == "Fair" {
                let arguments = attribute.arguments?.as(LabeledExprListSyntax.self) ?? []
                guard let path = arguments.first(where: { $0.label?.text == "on" })?.expression.as(KeyPathExprSyntax.self)
                else { continue }
                let member = path.components.map { $0.component.trimmedDescription }.joined()
                let strong = arguments.contains { $0.label == nil && $0.expression.trimmedDescription == ".strong" }
                rules.append(.init(action: action.swiftName.filter { $0 != "`" }, strong: strong,
                    on: member.hasPrefix(".") ? String(member.dropFirst()) : member, preserving: nil))
            }
        }
        for property in properties where property.role == .fairness {
            guard let call = Gate.FairnessSelection.call(in: property.body),
                  let kind = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text,
                  let target = call.arguments.first?.expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
            else { continue }
            let labels = Set(call.arguments.compactMap { $0.label?.text })
            guard labels.contains("on") || labels.contains("preserving") else { continue }
            let name = property.check.name.unescapedSwift
            var rule = GeneratedSurface.FairnessProjection(action: target == "next" ? nil : target.filter { $0 != "`" },
                strong: kind == "strong", on: labels.contains("on") ? Self.fairnessValueName(name, label: "on") : nil,
                preserving: labels.contains("preserving") ? Self.fairnessValueName(name, label: "preserving") : nil)
            if let method = property.fairnessMethod, let participant = property.parameters.first {
                rule.participant = (participant.type.trimmedDescription,
                    participant.domain.map { _ in Self.domainFunctionName(method: method, parameter: 0) })
            }
            rules.append(rule)
        }
        return rules
    }

    /// The static form of the domain method `name`, which reads only the settings it takes.
    package static func fixedDomainFunctionName(_ name: String) -> String {
        name + "_fixed"
    }

    package static func settingDomainFunctionName(_ setting: String) -> String {
        "_swiftTLASettingDomain_\(setting)"
    }

    /// The method that returns the values of parameter `parameter` of the author's method `method`.
    static func domainFunctionName(method: String, parameter: Int) -> String {
        "_swiftTLADomain_\(method.filter { $0 != "`" })_\(parameter)"
    }

    /// The `members` of a getter or domain that is exactly `Set.all(subsetsOf: members)`, as written.
    static func subsetsMembers(of body: CodeBlockItemListSyntax) -> String? {
        guard body.count == 1, let item = body.first?.item else { return nil }
        if let expression = item.as(ExprSyntax.self) { return subsetsMembers(of: expression) }
        if let statement = item.as(ReturnStmtSyntax.self), let expression = statement.expression {
            return subsetsMembers(of: expression)
        }
        return nil
    }

    static func subsetsMembers(of expression: ExprSyntax) -> String? {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              call.arguments.count == 1, let argument = call.arguments.first, argument.label?.text == "subsetsOf",
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "all",
              let base = member.base else { return nil }
        let receiver = base.as(GenericSpecializationExprSyntax.self)?.expression ?? base
        guard receiver.as(DeclReferenceExprSyntax.self)?.baseName.text == "Set" else { return nil }
        return argument.expression.trimmedDescription
    }

    /// For each parameter with `@In(values)`, of an `@Action` method or of the process function, two methods of the
    /// author's struct that evaluate the author's own expression on the struct the machine loads the state into, so a key
    /// path `\Self.name` reads the property of that state and its configuration. `name()` gives the values the checker
    /// walks, each once in TLA+'s order of formal values (`SwiftTLA._authoredDomain`): two equal `Set`s can list their
    /// members in different orders. `name(contains:)` decides whether a sent argument is a member with the collection's own
    /// `contains`, so a range is never walked to test one value; `Set.all(subsetsOf: members)` tests `isSubset(of: members)`.
    ///
    /// The methods are members of the author's struct, so `Self` is that struct and a name the domain reads resolves as
    /// it does where the author wrote it.
    /// The computed properties and plain helper methods that `root` reads, and what they read in turn, as local
    /// declarations of a static method: each comes after what it reads, a property as a lazy value. A fixed domain runs
    /// before any state exists, and the gate has checked that it reads only settings and constants.
    private func fixedLocals(reachedFrom root: Syntax) -> [String] {
        // Every overload of a name: the domain may call any of them.
        let helpers = Dictionary(grouping: model.memberBlock.members.compactMap { item -> FunctionDeclSyntax? in
            guard let function = item.decl.as(FunctionDeclSyntax.self), function.attributes.isEmpty, function.body != nil,
                  !function.modifiers.contains(where: { ["static", "mutating"].contains($0.name.text) }) else { return nil }
            return function
        }, by: { $0.name.sourceIdentifierName })
        let properties = Dictionary(derived.map { ($0.name.sourceIdentifierName, $0.body) }, uniquingKeysWith: { first, _ in first })
        var emitted: Set<String> = [], declarations: [String] = []
        func visit(_ node: Syntax) {
            for reference in node.tokens(viewMode: .sourceAccurate).compactMap({ $0.parent?.as(DeclReferenceExprSyntax.self) }) {
                // `x.name` names a member of `x`, except `self.name`.
                if let access = reference.parent?.as(MemberAccessExprSyntax.self), access.declName == reference,
                   access.base?.trimmedDescription != "self" { continue }
                let name = reference.baseName.sourceIdentifierName
                guard !emitted.contains(name) else { continue }
                if let body = properties[name] {
                    emitted.insert(name)
                    visit(Syntax(body))
                    // Lazy, as the property is: it runs only when read.
                    declarations.append("lazy var `\(name)` = { \(body.trimmedDescription) }()")
                } else if let overloads = helpers[name] {
                    emitted.insert(name)
                    for function in overloads {
                        visit(Syntax(function))
                        declarations.append(function.with(\.modifiers, []).with(\.leadingTrivia, []).trimmedDescription)
                    }
                }
            }
        }
        visit(root)
        return declarations
    }

    package var domainFunctions: [String] {
        let constantNames = Set(constants.compactMap {
            $0.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
        })
        // Each method is its own string: one string is parsed as one declaration.
        func function(_ name: String, _ parameter: Parameter) -> [String] {
            guard let domain = parameter.domain else { return [] }
            // The author may name a `static let` constant bare, `@In(ballots)`; in an instance method Swift wants `Self.`.
            let constant = domain.as(DeclReferenceExprSyntax.self).flatMap { reference in
                constantNames.contains(reference.baseName.sourceIdentifierName) ? "Self.\(reference.trimmedDescription)" : nil
            }
            let property = Gate.modelPropertyName(in: domain, model: typeName)
            let values = property.map { "self." + $0.text } ?? constant ?? domain.trimmedDescription
            let type = parameter.type.trimmedDescription
            // A set is in `Set.all(subsetsOf: members)` when it is a subset of `members`: the test reads `members`
            // instead of building every subset, which is exponential in their number.
            let members = property.flatMap { name in derived.first { $0.name.text == name.text } }
                .flatMap { Self.subsetsMembers(of: $0.body) } ?? Self.subsetsMembers(of: domain)
            let membership = members.map { "_swiftTLAValue.isSubset(of: \($0))" } ?? "(\(values)).contains(_swiftTLAValue)"
            return ["""
            private func \(name)() -> [\(type)] {
                SwiftTLA._authoredDomain(\(values))
            }
            """, """
            private func \(name)(contains _swiftTLAValue: \(type)) -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(membership)
            }
            """]
        }
        let settingNames = Set(settings.map(\.name))
        let settingParameters = settings.compactMap { setting in
            setting.binding.typeAnnotation.map { "`\(setting.name)`: \($0.type.trimmedDescription)" }
        }.joined(separator: ", ")
        // A fairness promise for each value is made before any state exists: a fair action's and a process family's
        // domains are also written as static methods of the settings, which a domain may read and nothing else may.
        func fixed(_ name: String, _ parameter: Parameter) -> [String] {
            guard let domain = parameter.domain else { return [] }
            let constant = domain.as(DeclReferenceExprSyntax.self).flatMap { reference in
                constantNames.contains(reference.baseName.sourceIdentifierName) ? "Self.\(reference.trimmedDescription)" : nil
            }
            // A setting is a parameter here. A computed property is its own body, which reads only settings and
            // constants: it runs before any state exists.
            let property = Gate.modelPropertyName(in: domain, model: typeName).map { name in
                if settingNames.contains(Name.unescaped(name.text)) { return "`\(Name.unescaped(name.text))`" }
                guard let body = derived.first(where: { $0.name.text == name.text })?.body else { return "self." + name.text }
                return "{ \(body.trimmedDescription) }()"
            }
            let values = property ?? constant ?? domain.trimmedDescription
            // What the domain reads: the property's body, or the expression as written.
            let read = Gate.modelPropertyName(in: domain, model: typeName).flatMap { name in
                derived.first { $0.name.text == name.text }.map { Syntax($0.body) }
            } ?? Syntax(domain)
            let locals = fixedLocals(reachedFrom: read).map { "\($0)\n" }.joined()
            return ["""
            static func \(Self.fixedDomainFunctionName(name))(\(settingParameters)) -> [\(parameter.type.trimmedDescription)] {
                \(locals)return SwiftTLA._authoredDomain(\(values))
            }
            """]
        }
        // A `@Fairness` group for each participant also makes its promises before any state exists.
        let groupedActions = Set(checkedModel?.fairnessGroups.flatMap { group -> [String] in
            guard case .each = group.target else { return [] }
            return group.actions.compactMap { checkedModel?.actions[$0].name.unescapedSwift }
        } ?? [])
        var functions = actions.filter { !$0.isProcessTurn }.flatMap { action in
            let fair = action.function.attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Fair" }
                || action.input.map { groupedActions.contains($0.name.unescapedSwift) } == true
            return action.parameters.indices.flatMap {
                let name = Self.domainFunctionName(method: action.swiftName, parameter: $0)
                return function(name, action.parameters[$0]) + (fair ? fixed(name, action.parameters[$0]) : [])
            }
        }
        for process in processes {
            guard let parameter = process.parameter else { continue }
            let name = GeneratedSurface.AuthoredStruct.processDomainFunctionName + process.position.suffix
            functions += function(name, parameter) + fixed(name, parameter)
        }
        // A `@Fairness` method is one promise for each value of its participant, which may be `@In(values)`.
        for property in properties {
            guard let method = property.fairnessMethod, let participant = property.parameters.first else { continue }
            let name = Self.domainFunctionName(method: method, parameter: 0)
            functions += function(name, participant) + fixed(name, participant)
        }
        // A `@Temporal` method is one claim for each value of its `@In` parameters.
        for property in properties {
            guard let method = property.temporalMethod else { continue }
            functions += property.parameters.indices.flatMap {
                function(Self.domainFunctionName(method: method, parameter: $0), property.parameters[$0])
            }
        }
        // A setting's `@In(values)` is read without a state: one static test the configuration's validation calls.
        for setting in settings {
            // A key path names an earlier setting: the configuration's validation reads that setting's values itself.
            guard let domain = Self.settingDomain(setting), Self.settingDomainSetting(setting) == nil,
                  let type = setting.binding.typeAnnotation?.type else { continue }
            let membership = Self.subsetsMembers(of: domain).map { "_swiftTLAValue.isSubset(of: \($0))" }
                ?? "(\(domain.trimmedDescription)).contains(_swiftTLAValue)"
            functions.append("""
            static func \(Self.settingDomainFunctionName(setting.name))(contains _swiftTLAValue: \(type.trimmedDescription)) -> Swift.Bool {
                \(membership)
            }
            """)
        }
        // A fairness rule's `on:` and `preserving:` values, read on the state as the author wrote them in the rule. A rule
        // for each participant reads them with the participant it is given.
        for property in properties where property.role == .fairness {
            guard let call = Gate.FairnessSelection.call(in: property.body) else { continue }
            let participant = property.declaration.as(FunctionDeclSyntax.self)?.signature.parameterClause.parameters.first
            for argument in call.arguments {
                guard let label = argument.label?.text, label == "on" || label == "preserving" else { continue }
                let name = Self.fairnessValueName(property.check.name.unescapedSwift, label: label)
                let declaration = participant.map {
                    "func \(name)(_ \(($0.secondName ?? $0.firstName).text): \($0.type.trimmedDescription)) -> Swift.AnyHashable"
                } ?? "var \(name): Swift.AnyHashable"
                functions.append("""
                \(declaration) {
                    Swift.AnyHashable(\(argument.expression.trimmedDescription))
                }
                """)
            }
        }
        // A claim per id over `TotalMap(keys: ids)` is one claim for each of the author's ids.
        for property in properties {
            guard let keys = property.perIdKeys else { continue }
            functions.append("""
            private func \(Self.domainFunctionName(method: property.check.name.unescapedSwift, parameter: 0))() -> [\(keys.key.trimmedDescription)] {
                SwiftTLA._authoredDomain(\(keys.ids.trimmedDescription))
            }
            """)
        }
        return functions
    }

    /// Every part of the model the parser reads, for finding the helper functions it calls.
    var definitionNodes: [Syntax] {
        var nodes: [Syntax] = []
        for field in stateFields { nodes.append(Syntax(field)) }
        for constant in constants { nodes.append(Syntax(constant)) }
        for value in derived { nodes.append(Syntax(value.body)) }
        // Helpers are numbered in the order these nodes first name them.
        for value in initialValues.values.sorted(by: { $0.position < $1.position }) {
            nodes.append(Syntax(value))
        }
        for action in actions {
            nodes.append(holdsMembers ? Syntax(action.function.signature) : Syntax(action.function))
        }
        if !holdsMembers {
            for procedure in procedures { nodes.append(Syntax(procedure)) }
        }
        for property in properties { nodes.append(Syntax(property.declaration)) }
        for refinement in refinements { nodes.append(Syntax(refinement.variable)) }
        return nodes
    }
    package static let stateTypeName = "Self"
    package static let configurationTypeName = "Configuration"
    package static let actionTypeName = "Action"

    /// Whether the model has a machine: state, steps, outputs or more. A model with state and no steps is checked on its
    /// starting states; its `Action` has no cases. The own part of a model with members whose `@Outputs` methods send
    /// its outputs may have neither state nor steps. A model with none is a stateless assumption module.
    var hasMachine: Bool { !processes.isEmpty || !actions.isEmpty || !state.isEmpty || effectDeclaration != nil }

    package var header: SpecTypeHeader {
        var header = SpecTypeHeader(state: hasMachine ? Self.stateTypeName : nil, actions: hasMachine ? Self.actionTypeName : nil,
            configuration: settings.isEmpty ? nil : Self.configurationTypeName,
            effects: effectDeclaration)
        header.serviceNeeds = serviceNeeds
        return header
    }

    /// Keep the app's nonthrowing protocol intact. Its checked call site must
    /// be able to reject a stale choice before the action can use the reply.
    static func serviceAnswers(
        for property: Gate.ServiceProperty, requests: [String: Gate.InPlaceRequest], in model: StructDeclSyntax, access: String
    ) -> String {
        guard let declared = model.memberBlock.members.lazy.compactMap({ $0.decl.as(ProtocolDeclSyntax.self) })
            .first(where: { $0.name.text == property.requirement }) else { return "" }
        let connected = "_swiftTLAConnected_\(property.name)"
        let service = "(any \(property.requirement) & Swift.Sendable)?"
        let storage = "\(access)var \(connected): \(service) = nil\n"
        guard !requests.isEmpty else { return storage }
        let witness = "_SwiftTLAChoices_\(property.name)"
        var witnesses: [String] = []
        for requirement in declared.memberBlock.members.compactMap({ $0.decl.as(FunctionDeclSyntax.self) }) {
            let name = requirement.name.text
            guard let request = requests[name] else { continue }
            // Bind the arguments once, in Swift order, even when checking without a gateway.
            var parameters: [String] = [], arguments: [String] = []
            for (index, parameter) in requirement.signature.parameterClause.parameters.enumerated() {
                let label = parameter.firstName.text
                parameters.append("\(label) _v\(index): \(parameter.type.trimmedDescription)")
                arguments.append(label == "_" ? "_v\(index)" : "\(label): _v\(index)")
            }
            let availability = requirement.attributes.compactMap { $0.as(AttributeSyntax.self) }
                .filter { SourceDeclarationTypes.attributeName($0) == "available" }
                .map { $0.trimmedDescription + " " }.joined()
            let reply = request.reply.map { " -> " + $0 } ?? ""
            let body = request.replies.map { "return try SwiftTLA._inPlaceRequest(\($0), choices: _choices)" }
                ?? "SwiftTLA._inPlaceRequest(choices: _choices)"
            witnesses.append("""
                \(availability)func \(name)(\(parameters.joined(separator: ", "))) throws(SwiftTLA.Refusal)\(reply) {
                    if let _gateway { return _gateway.\(name)(\(arguments.joined(separator: ", "))) }
                    \(body)
                }
                """)
        }
        return storage + """
            private func _swiftTLAGateway_\(property.name)(choices: SwiftTLA.ChoiceScript?) -> \(witness) {
                \(witness)(_gateway: \(connected), _choices: choices)
            }
            private struct \(witness) {
                let _gateway: \(service)
                let _choices: SwiftTLA.ChoiceScript?
            \(witnesses.joined(separator: "\n"))
            }

            """
    }

    /// The protocols of the model's `@Service` properties, each once, in reading order.
    var serviceNeeds: [String] {
        var seen: Set<String> = []
        return Gate.ServiceProperty.all(in: model).map(\.requirement).filter { seen.insert($0).inserted }
    }

    /// The driver has already normalized throwing methods and model words.
    static func read(
        _ declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult, holder: WiredSystemSyntax.System.Own?
    ) throws -> Self? {
        guard let model = declaration.as(StructDeclSyntax.self),
              holder != nil || Gate.isStructModel(model, isSystem: checked.header?.isSystem) else { return nil }
        let members = model.memberBlock.members.enumerated().filter { holder?.layout.contains($0.offset) != false }
        let primitives = ModelPrimitiveBindings(model: model)
        guard let header = checked.header else {
            if let diagnostic = checked.diagnostics.first {
                throw SourceParseDiagnostic(message: diagnostic.message, source: diagnostic.node)
            }
            throw ModelMacroError.invalidHost
        }
        let processes = try processMethods(header, in: model, checked: checked, memberSteps: holder?.memberSteps ?? [])
        func owner(of method: FunctionDeclSyntax) -> ProcessMethod? {
            processes.first { $0.turnsByName[method.name.text] != nil }
        }
        var procedures: [FunctionDeclSyntax] = []
        let effects = header.output
        var state: [Gate.StoredProperty] = []
        var configuration: [Gate.StoredProperty] = []
        var constants: [VariableDeclSyntax] = []
        var derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)] = []
        var actions: [ActionMethod] = []
        // A refusal for the requests themselves comes from the gate's reading of the header.
        let requests = holder == nil ? (try? Gate.inPlaceRequests(in: model)) ?? [:] : [:]
        var properties: [CheckingProperty] = []
        var refinements: [Gate.RefinementDeclaration.Binding] = []
        for (index, member) in members {
            if let check = header.checks[index] {
                let inputs = member.decl.as(FunctionDeclSyntax.self).map { header.parameters(of: $0, in: model) } ?? []
                properties.append(try checkingDeclaration(member.decl, check: check, claimIndex: checked.claimIndices[index],
                    primitives: primitives, inputs: inputs))
                continue
            }
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                if let action = header.action(of: function, in: model) {
                    guard owner(of: function) == nil else {
                        throw SourceParseDiagnostic(message: "Remove @Action from process steps. Use @TLAName for a formal label.",
                            source: actionAttribute(function).map(Syntax.init) ?? Syntax(function.name))
                    }
                    // The machine a check runs reads each request answered in place as a choice of its replies.
                    let checked = InPlaceRequestRewriter.checked(function, requests: requests)
                    actions.append(ActionMethod(function: checked, formalName: action.name.tla ?? action.name.unescapedSwift,
                        swiftName: action.name.swift, parameters: action.parameters, input: action))
                } else if checked.procedureNames.contains(function.name.text) {
                    procedures.append(function)
                } else if let process = owner(of: function) {
                    actions.append(try process.turn(function, primitives: primitives))
                }
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            if let projection = header.refinements[index] {
                guard let binding = projection.bind(to: variable) else { throw ModelMacroError.invalidHost }
                refinements.append(binding)
                continue
            }
            if variable.modifiers.contains(where: { $0.name.text == "static" }) {
                if variable.bindings.count == 1, let binding = variable.bindings.first,
                   case .constant = Gate.Storage(variable, binding) { constants.append(variable) }
                continue
            }
            guard variable.bindings.count == 1, let binding = variable.bindings.first else {
                throw SourceParseDiagnostic(message: "Declare one model property per line.", source: variable)
            }
            // A service: each request to it is a step of the process, and it holds no state.
            if Gate.ServiceProperty(variable) != nil { continue }
            if let accessors = binding.accessorBlock, !Gate.isStored(binding) {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let body = accessors.getterBody else {
                    throw SourceParseDiagnostic(message: "A derived model property has only a getter.", source: binding)
                }
                derived.append((name, body))
                continue
            }
            if let stored = Gate.StoredProperty(member) {
                if stored.setting { configuration.append(stored) } else { state.append(stored) }
            } else if case .constant = Gate.Storage(variable, binding) {
                constants.append(variable)
            } else {
                throw SourceParseDiagnostic(message: "A model property has no observers.", source: binding)
            }
        }
        for process in processes {
            for method in try process.implicitMethods() {
                let normalized = ThrowingActionSyntax<StructDeclSyntax>.normalizedRegion(method)
                actions.append(try process.turn(normalized, primitives: primitives))
            }
        }
        // A model with state and no steps is valid: it is checked on its starting states.
        if actions.isEmpty, processes.isEmpty {
            // Outputs are sent by steps. With neither steps nor state, the struct is the own part of a model with members,
            // whose `@Outputs(of:)` methods send them; anything else is refused later for holding no state.
            if let effects, !state.isEmpty {
                throw SourceParseDiagnostic(message: "Outputs require independent @Action methods.", source: effects.syntax)
            }
            if state.isEmpty, let property = properties.first(where: { $0.role != .assumption }) {
                throw SourceParseDiagnostic(message: "A model without state or actions can only check @Assumption properties.",
                    source: property.declaration)
            }
        }
        var initialValues: [String: ExprSyntax] = [:]
        if !header.isSystem {
            do {
                for start in try header.initialization(in: model).state { initialValues[Name.unescaped(start.name)] = start.value }
            } catch {
                throw SourceParseDiagnostic(message: error.message, source: error.source)
            }
        }
        var initialDomains: [String: ExprSyntax] = [:]
        let fieldOwner = holder == nil ? checked.model : nil
        let choices = fieldOwner.map { resolved in
            Set(resolved.fields.compactMap { field -> String? in
                guard case .anyOf = field.start else { return nil }
                return Name.unescaped(field.name.swift)
            })
        }
        for field in state {
            guard let initial = field.binding.initializer?.value ?? initialValues[field.name] else { continue }
            if let choices, !choices.contains(field.name) { continue }
            initialDomains[field.name] = try primitives.anyOfArgument(in: initial)
        }
        let memberGetters = Set(model.memberBlock.members.enumerated().compactMap { index, item -> String? in
            guard holder?.layout.contains(index) == false,
                  let binding = item.decl.as(VariableDeclSyntax.self)?.bindings.first,
                  binding.accessorBlock != nil else { return nil }
            return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
        })
        return Self(model: model, layoutMembers: members.map(\.element), state: state, settings: configuration, constants: constants,
            derived: derived, processes: processes,
            enabledSites: checked.enabledSites.filter { holder == nil || $0.site.path.isEmpty },
            checkedModel: fieldOwner, actionOwner: checked.model,
            checkedInputs: checked.authoredInputs,
            libraryBodies: checked.libraryBodies,
            procedures: procedures, effectDeclaration: effects?.name, memberGetters: memberGetters,
            holdsMembers: holder != nil || header.isSystem,
            actions: actions, actionCases: actionCases(for: actions), properties: properties,
            refinements: refinements,
            initialValues: initialValues, initialDomains: initialDomains)
    }

    private static func isIntegerOrBooleanLiteral(_ initial: ExprSyntax?) -> Bool {
        guard let initial else { return false }
        return initial.is(BooleanLiteralExprSyntax.self) || SourceIntegerLiteral.value(initial) != nil
    }

    /// Swift records use the original type spellings. A chosen start is already a value
    /// when State is loaded, so its initializer must not run the choice again.
    private func recordField(_ field: Gate.StoredProperty) -> DeclSyntax {
        var variable = field.variable
        let kept = variable.modifiers.filter { !["private", "fileprivate"].contains($0.name.text) }
        if kept.count != variable.modifiers.count {
            variable = variable.with(\.modifiers, kept).with(\.leadingTrivia, variable.leadingTrivia)
        }
        var binding = field.binding
        // Carry the checked
        // type when its initializer is not an integer or Boolean literal.
        if !field.setting, binding.typeAnnotation == nil,
           let checked = checkedModel?.fields.first(where: { $0.name.swift == field.identifier.text }),
           let type = CompiledValueType.checkedStorage(checked.type), !Self.isIntegerOrBooleanLiteral(binding.initializer?.value) {
            let spelling = TypeSyntax(stringLiteral: type.inferredSpelling).with(\.trailingTrivia, .space)
            binding.typeAnnotation = TypeAnnotationSyntax(colon: .colonToken(trailingTrivia: .space), type: spelling)
        }
        if initialDomains[field.name] != nil { binding.initializer = nil }
        // `Self` in the author's declaration is the model. Inside the nested record it would be the record.
        binding = SelfReferences(model: model.name.trimmed).rewrite(binding).cast(PatternBindingSyntax.self)
        variable.bindings = PatternBindingListSyntax([binding])
        return DeclSyntax(variable)
    }

    /// The same position type used by the process loader. Explicit refinements can change
    /// the waiting step of each family member when they translate one algorithm into another.
    package var refinementPositionType: String? {
        Self.refinementPositionType(for: model, position: soleProcess?.position)
    }

    package static func refinementPositionType(
        for model: StructDeclSyntax, position: Gate.NativeStorage.Position?
    ) -> String? {
        guard let position, position.family != nil, ModelSourceCompiler.isParameterlessRefinementTarget(model) else { return nil }
        return position.storedType
    }

    /// The action enum and the dispatch table share the same case names and labels.
    package var linkedOperations: [FunctionDeclSyntax] {
        actions.compactMap { $0.input?.result != nil ? $0.function : nil }
    }

    /// Only framed procedures need a synthesized spelling. Reserve the actual
    /// methods first, even when their declarations follow the procedure.
    private static func actionCases(for actions: [ActionMethod]) -> [String: GeneratedSurface.ActionCase] {
        let fixed = Dictionary(actions.compactMap { action -> (String, String)? in
            guard action.processTurn?.frame == nil else { return nil }
            return (action.caseName, action.function.name.text)
        }, uniquingKeysWith: { first, _ in first })
        let identifiers = GeneratedMachineAPI.generatedIdentifiers(actions.map(\.caseName), fallback: "action", fixed: fixed)
        return Dictionary(zip(actions, identifiers).map { action, identifier in
            (action.caseName, GeneratedSurface.ActionCase(identifier: identifier, labels: action.parameters.map { Name.unescaped($0.label) }))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The nested `State`, `Configuration` and `Action` declarations the generated machine runs on.
    package func generatedDeclarations(targetBinding: Bool) throws -> [DeclSyntax] {
        let access = model.modifiers.first { ["public", "package"].contains($0.name.text) }.map { $0.name.text + " " } ?? ""
        func members(_ declarations: [DeclSyntax]) -> String {
            declarations.map { "    " + $0.trimmedDescription }.joined(separator: "\n")
        }
        var source = ""
        if !settings.isEmpty {
            source += "\(access)struct \(Self.configurationTypeName) {\n\(members(settings.map(recordField)))\n}\n"
        }
        let allActions = try actions.map { action -> (formalName: String, swiftName: String, parameters: [Parameter]) in
            guard let item = actionCases[action.caseName] else { throw ModelMacroError.invalidHost }
            return (action.caseName, item.identifier, action.parameters)
        }
        let cases = allActions.map { action in
            let payload = action.parameters.isEmpty ? ""
                : "(" + action.parameters.map { "\($0.label): \($0.type.trimmedDescription)" }.joined(separator: ", ") + ")"
            return "    @TLAName(\(String(reflecting: action.formalName))) case \(action.swiftName)\(payload)"
        }
        let hasFairness = properties.contains { $0.role == .fairness }
        let conformance = hasFairness ? ", SwiftTLA.FairnessAction" : ""
        let selectors = hasFairness ? fairnessTargets(access: access) : ""
        if !allActions.isEmpty && allActions.allSatisfy(\.parameters.isEmpty) {
            source += "\(access)enum \(Self.actionTypeName): SwiftTLA.TLAValue.StringLiteralType, CaseIterable, Sendable\(conformance) {\n"
                + allActions.map { "    case \($0.swiftName) = \(String(reflecting: $0.formalName))" }.joined(separator: "\n")
                + "\n\(selectors)}\n"
        } else if hasMachine {
            // A model with state and no steps has an `Action` with no cases: nothing can be sent to it.
            source += "\(access)enum \(Self.actionTypeName): Hashable, Sendable\(conformance) {\n\(cases.joined(separator: "\n"))\n\(selectors)}\n"
        }
        if !allActions.isEmpty && !holdsMembers { source += Self.enablednessDeclarations(targetBinding: targetBinding, holder: false) }
        if !serviceNeeds.isEmpty {
            source += """
                /// The services this model sends requests to: the protocols of its `@Service` properties. The app's gateway
                /// conforms to it, and Swift refuses a gateway that leaves out a call.
                \(holdsMembers ? "" : "\(access)typealias Services = \(serviceNeeds.joined(separator: " & ")) & Sendable")

                """
            // Swift checks each service call in the process against the model's protocol, as it checks a linked call.
            let requests = (try? Gate.inPlaceRequests(in: model)) ?? [:]
            let properties = Gate.ServiceProperty.all(in: model)
            for property in properties {
                source += "typealias _SwiftTLAService_\(property.name) = \(property.requirement)\n"
                source += Self.serviceAnswers(for: property, requests: requests[property.name] ?? [:], in: model, access: access)
            }
        }
        if let reason = notHoldableReason(typeName: typeName) {
            // A holder names each member's `_SwiftTLAHoldable`, so Swift refuses, at the holder, a member it cannot hold.
            // It has the model's access, or a holder in another module would find the library's public default.
            source += """
                @available(*, unavailable, message: \(String(reflecting: reason)))
                \(access)typealias _SwiftTLAHoldable = Void

                """
        }
        if let effectDeclaration {
            let requests = effectDeclaration + "Requests"
            // What the model says in a step is stored on the model itself, typed. A model holding this one takes it
            // right after each call into it returns (`@Owned`'s accessor); the machine takes a top model's after a step.
            source += """

            private var outputs: \(requests)._ModelBinding {
                get { _swiftTLAOutputs }
                _modify { yield &_swiftTLAOutputs }
            }
            \(access)var _swiftTLAOutputs = \(requests)._ModelBinding()
            \(lastOutputsDeclaration(effectDeclaration, requests: requests))
            var _swiftTLAArriving: [SwiftTLA.TransitionEffectObservation]?
            """
        }
        for process in processes {
            source += process.declarations(actions.filter(\.isProcessTurn), procedures: procedures,
                throwing: throwingMethods, exposesPosition: refinementPositionType != nil, several: processes.count > 1,
                access: access)
        }
        let reads = Gate.EnabledReads(model)
        for property in properties where property.role == .invariant && property.check.readsPrevious {
            source += "\n" + PreviousReads.method(property.check.name.unescapedSwift, body: property.body, reads: reads) + "\n"
        }
        for property in properties where property.role == .temporal {
            if let method = property.temporalMove(in: model) { source += "\n" + method.declaration + "\n" }
        }
        if processes.count > 1 { source += positionsDeclaration }
        return Parser.parse(source: source).statements.compactMap { $0.item.as(DeclSyntax.self) }
            + (try processes.flatMap { try $0.executableImplicitMethods() }.map(DeclSyntax.init))
    }

    /// With several processes, `position` reads where each one stands: `position.coordinator` for a process,
    /// `position.participant[id]` for a member of a family. One `_swiftTLATerminating` waits until every one has finished.
    private var positionsDeclaration: String {
        let fields = processes.map { process in
            "let \(process.function.name.text): \(process.position.storedType)"
        }.joined(separator: "\n")
        let values = processes.map { "\($0.function.name.text): \($0.position.storage)" }.joined(separator: ", ")
        let finished = processes.map { process in
            process.parameter == nil ? "\(process.position.storage) == .finished"
                : "\(process.position.storage).values.allSatisfy { $0 == .finished }"
        }.joined(separator: " && ")
        return """
        /// Where each process stands: the step it awaits next, or `.finished`. A family has one position for each member.
        struct Positions: Hashable, Sendable {
            \(fields)
        }
        /// Where each process stands. The machine sets it; a step cannot move a process.
        var position: Positions { Positions(\(values)) }
        /// The step the machine takes once every process has finished: it changes nothing.
        mutating func _swiftTLATerminating() throws {
            try SwiftTLA._when(\(finished), "A process has not finished")
        }
        """
    }

    static func attribute(named name: String, in attributes: AttributeListSyntax) -> AttributeSyntax? {
        attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { SourceDeclarationTypes.attributeName($0) == name }
    }

    private static func actionAttribute(_ function: FunctionDeclSyntax) -> AttributeSyntax? {
        attribute(named: "Action", in: function.attributes)
    }

    private static func checkingDeclaration(
        _ declaration: DeclSyntax, check: Gate.CheckingDeclaration, claimIndex: Int?, primitives: ModelPrimitiveBindings, inputs: [Parameter]
    ) throws -> CheckingProperty {
        let type: TypeSyntax
        let statements: CodeBlockItemListSyntax
        let form: String
        if let function = declaration.as(FunctionDeclSyntax.self) {
            form = check.role.methodForm
            guard let result = function.signature.returnClause?.type, let body = function.body else {
                throw SourceParseDiagnostic(message: form, source: function.signature)
            }
            type = result
            statements = body.statements
        } else {
            form = check.role.propertyForm
            guard let binding = declaration.as(VariableDeclSyntax.self)?.bindings.first,
                  let result = binding.typeAnnotation?.type, let body = binding.accessorBlock?.getterBody else {
                throw SourceParseDiagnostic(message: form, source: declaration)
            }
            type = result
            statements = body
        }
        if let rule = check.fairness {
            try primitives.validate(.init(primitive: .fairnessRule, qualified: rule.typeQualified), at: type)
            if let qualified = rule.operationQualified {
                try primitives.validate(.init(primitive: .fairnessRule, qualified: qualified), at: statements)
            }
        }
        return CheckingProperty(check: check, claimIndex: claimIndex, declaration: declaration,
            parameters: inputs, resultType: type, body: statements)
    }

    static func spellings(
        in attributes: AttributeListSyntax, acceptsLabel: Bool
    ) throws(SourceParseDiagnostic) -> (formal: String?, label: String?) {
        do { return try Gate.spellings(attributes, acceptsLabel: acceptsLabel) } catch {
            throw SourceParseDiagnostic(message: error.message, source: error.source)
        }
    }
}

extension AccessorBlockSyntax {
    var getterBody: CodeBlockItemListSyntax? {
        switch accessors {
        case .getter(let statements): return statements
        case .accessors(let list):
            guard list.count == 1, let getter = list.first, getter.accessorSpecifier.text == "get" else { return nil }
            return getter.body?.statements
        }
    }
}

/// Writes the model's own name for `Self`, for a declaration copied into a type nested in the model.
private final class SelfReferences: SyntaxRewriter {
    private let model: TokenSyntax

    init(model: TokenSyntax) {
        self.model = model
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ token: TokenSyntax) -> TokenSyntax {
        guard token.tokenKind == .keyword(.Self) else { return token }
        return token.with(\.tokenKind, model.tokenKind)
    }
}

extension StructModelSyntax {
    /// Why a holder cannot hold this model yet, if it cannot: the gate refuses the same members.
    func notHoldableReason(typeName: String) -> String? {
        if !serviceNeeds.isEmpty, !Gate.answersEveryRequestInPlace(model) {
            return "\(typeName) awaits the reply of a service, so it cannot be a member yet. Run it on its own actor, started "
                + "with `services:`."
        }
        // A holder keeps no member's outputs, so a member's claim would read an empty `lastOutputs` in every state.
        if effectDeclaration != nil, !holdsMembers,
           model.memberBlock.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "lastOutputs" }) {
            return "\(typeName) reads `lastOutputs` in a claim, so it cannot be a member yet: a holder does not keep "
                + "the outputs of its members. Check it on its own."
        }
        return nil
    }

    /// `lastOutputs`, what the move into a state said. A model with members keeps no outputs in its state, so there it is
    /// unavailable, and Swift refuses a claim that reads it at the authored line.
    func lastOutputsDeclaration(_ effects: String, requests: String) -> String {
        guard !holdsMembers else {
            return """
                @available(*, unavailable, message: "A model with members keeps no outputs in its state, so a claim cannot read them.")
                var lastOutputs: [\(effects)] { [] }
                """
        }
        return """
            /// What the move into this state said, in order. Only the checker knows it: read it in an @Invariant.
            var lastOutputs: [\(effects)] {
                guard let _arriving = _swiftTLAArriving else {
                    preconditionFailure("`lastOutputs` is what the move into this state said. Read it only in an @Invariant.")
                }
                return _arriving.map { try! \(requests)._output($0) }
            }
            """
    }
}

/// An action's body as the machine a check runs reads it: each request answered in place becomes `try #oneOf` of its
/// replies, and a request that replies with nothing is no statement. The app runs the author's own body, whose call
/// goes to the gateway. The gate reads the same calls the same way (`Stmt.request`).
private final class InPlaceRequestRewriter: SyntaxRewriter {
    let requests: [String: [String: Gate.InPlaceRequest]]

    init(requests: [String: [String: Gate.InPlaceRequest]]) {
        self.requests = requests
        super.init(viewMode: .sourceAccurate)
    }

    static func checked(_ function: FunctionDeclSyntax, requests: [String: [String: Gate.InPlaceRequest]]) -> FunctionDeclSyntax {
        guard !requests.isEmpty, let body = function.body,
              body.tokens(viewMode: .sourceAccurate).contains(where: { requests[$0.text] != nil }) else { return function }
        let rewritten = function.with(\.body, InPlaceRequestRewriter(requests: requests).rewrite(body).cast(CodeBlockSyntax.self))
        // The written `try #oneOf` is read the way every other model word is.
        return ThrowingActionSyntax<StructDeclSyntax>.normalizedRegion(rewritten)
    }

    private func request(_ node: some SyntaxProtocol) -> Gate.InPlaceRequest? {
        var expression = ExprSyntax(node)
        if let attempt = expression?.as(TryExprSyntax.self) { expression = attempt.expression }
        guard let call = expression?.as(FunctionCallExprSyntax.self) else { return nil }
        return Gate.InPlaceRequest.request(call, in: requests)
    }

    override func visit(_ node: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax {
        let kept = node.filter { item in
            let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
            guard let expression, let request = request(expression) else { return true }
            return request.replies != nil
        }
        return super.visit(kept)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
        guard let request = Gate.InPlaceRequest.request(node, in: requests), let replies = request.replies else {
            return super.visit(node)
        }
        return ExprSyntax("try #oneOf(\(raw: replies))").with(\.leadingTrivia, node.leadingTrivia)
            .with(\.trailingTrivia, node.trailingTrivia)
    }
}

/// Run the original getter body on the arriving value. Only a read through
/// previous uses the source, including inside arguments to private helpers.
final class PreviousReads: SyntaxRewriter {
    private let parameter: String

    private init(_ parameter: String) {
        self.parameter = parameter
        super.init(viewMode: .sourceAccurate)
    }

    static func method(_ name: String, body: CodeBlockItemListSyntax, reads: Gate.EnabledReads, access: String = "fileprivate ") -> String {
        var parameter = "_swiftTLAPrevious"
        let used = Set(body.tokens(viewMode: .sourceAccurate).map { Name.unescaped($0.text) })
        while used.contains(parameter) { parameter += "_" }
        let block = CodeBlockSyntax(statements: PreviousReads(parameter).visit(body))
        let statements = reads.rewriting(block.statements, query: "_query", endpoint: parameter)
        return """
            \(access)func _swiftTLAPrevious_\(name)(_ \(parameter): Self, reading _query: SwiftTLA._AuthoredCursor.Query) -> Swift.Bool {
                \(statements.trimmedDescription)
            }
            """
    }

    override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
        guard let base = node.base, Gate.previousBase(base) else { return super.visit(node) }
        let source = DeclReferenceExprSyntax(baseName: .identifier(parameter,
            leadingTrivia: base.leadingTrivia, trailingTrivia: base.trailingTrivia))
        return ExprSyntax(node.with(\.base, ExprSyntax(source)))
    }
}

extension StructModelSyntax.CheckingProperty {
    func temporalMove(in owner: StructDeclSyntax) -> (name: String, declaration: String)? {
        guard let expression = ModelSpecificationSyntax.singleExpression(in: body),
              let move = TemporalSyntax(expression, owner: owner, parameters: parameters)?.move else { return nil }
        let name = "_swiftTLAMove_" + check.name.unescapedSwift
        return (name, move.declaration(name, parameters: parameters))
    }
}

/// Keep each step relation in its original lexical scope. Only its selected
/// expression reads both receivers. The remaining arguments are ordinary Swift.
package struct TemporalSyntax: Sendable {
    package let shape: String
    package let move: Move?

    package struct Move: Sendable {
        let successor: String
        let expression: String

        package func declaration(_ name: String, parameters: [Gate.InputParameter], access: String = "fileprivate ") -> String {
            let inputs = ["_ \(successor): Self"] + parameters.map { "_ " + $0.name + ": " + $0.type.trimmedDescription }
            return """
                \(access)func \(name)(\(inputs.joined(separator: ", ")),
                                         reading _query: SwiftTLA._AuthoredCursor.Query) -> SwiftTLA.TemporalProperty {
                    \(expression)
                }
                """
        }
    }

    package init?(_ expression: ExprSyntax, owner: StructDeclSyntax, parameters: [Gate.InputParameter] = []) {
        var steps = Set<SyntaxIdentifier>()
        func layout(_ expression: ExprSyntax) -> String? {
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
            let word = member.declName.baseName.text
            if member.base != nil { return ".leadsTo(.state, .state)" }
            let values = Array(call.arguments)
            switch word {
            case "alwaysStep":
                guard values.count == 1, call.trailingClosure != nil else { return nil }
                steps.insert(call.id)
                return ".always(.move)"
            case "conditional":
                guard values.count == 3, let yes = layout(values[1].expression), let no = layout(values[2].expression) else { return nil }
                return ".conditional(.state, then: \(yes), else: \(no))"
            case "all":
                guard let list = values.first?.expression.as(ArrayExprSyntax.self) else { return nil }
                let children = list.elements.compactMap { layout($0.expression) }
                guard children.count == list.elements.count else { return nil }
                return ".all([\(children.joined(separator: ", "))])"
            case "leadsTo", "eventuallyIfEver": return ".\(word)(.state, .state)"
            default: return ".\(word)(.state)"
            }
        }
        guard let shape = layout(expression) else { return nil }
        self.shape = shape
        guard !steps.isEmpty else { move = nil; return }

        var fields: Set<String> = ["position", "lastOutputs", "isIdle", "pendingDeliveries", "isEnabled"]
        for item in owner.memberBlock.members {
            if let variable = item.decl.as(VariableDeclSyntax.self),
               !variable.modifiers.contains(where: { $0.name.text == "static" }) {
                for binding in variable.bindings {
                    if let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier {
                        fields.insert(Name.unescaped(id.text))
                    }
                }
            } else if let method = item.decl.as(FunctionDeclSyntax.self),
                      !method.modifiers.contains(where: { $0.name.text == "static" }) {
                fields.insert(Name.unescaped(method.name.text))
            }
        }
        let names = Set(parameters.map { Name.unescaped($0.name) })
        var successor = "_swiftTLANext"
        let used = Set(expression.tokens(viewMode: .sourceAccurate).map { Name.unescaped($0.text) }).union(names)
        while used.contains(successor) { successor += "_" }
        let read = StepReads(steps, fields: fields.subtracting(names), successor: successor)
        let bound = Gate.EnabledReads(owner).rewriting(
            read.rewrite(expression), query: "_query", endpoint: successor, parameters: names
        )
        move = Move(successor: successor, expression: bound.trimmedDescription)
    }

    private final class StepReads: SyntaxRewriter {
        let steps: Set<SyntaxIdentifier>
        let fields: Set<String>
        let successor: String

        init(_ steps: Set<SyntaxIdentifier>, fields: Set<String>, successor: String) {
            self.steps = steps
            self.fields = fields
            self.successor = successor
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
            guard steps.contains(node.id), let selected = node.arguments.first?.expression,
                  let relation = node.trailingClosure else { return super.visit(node) }
            let next = Gate.boundValue(selected, fields: fields, reading: successor)
            return ExprSyntax("._alwaysStep(on: \(selected.trimmed), next: \(raw: next)) \(relation.trimmed)")
                .with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
        }
    }
}

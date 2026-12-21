import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.InPlaceStepSyntax

/// A model written as one Swift struct. Stored properties declare configuration and state,
/// mutating methods declare actions and marked getters declare the checks.
package struct StructModelSyntax {
    package struct Parameter {
        /// The action case's payload label: the argument label, or the local name when the label is `_`.
        let label: String
        let name: String
        let type: TypeSyntax
        /// The domain written on the parameter as `@In(domain)`, when there is one.
        let domain: ExprSyntax?
        let syntax: FunctionParameterSyntax

        /// Whether the parameter is the id of a copy of a member, `MemberID<Device>`.
        var isMemberID: Bool { StructModelSyntax.isMemberID(type) }
    }

    /// Whether `type` is `MemberID<Model>`, the key of a dictionary member.
    package static func isMemberID(_ type: TypeSyntax) -> Bool {
        let spelling = type.trimmedDescription
        return spelling.hasPrefix("MemberID<") || spelling.hasPrefix("SwiftTLA.MemberID<")
    }

    package struct ActionMethod {
        let function: FunctionDeclSyntax
        let formalName: String
        let swiftName: String
        let parameters: [Parameter]
        /// `@Fair` on the method: `weak`, `strong`, `weakForEach` or `strongForEach`.
        let fairness: String?
        /// `@Fair(on: \Self.value)`: fair only to steps that change the value.
        let fairnessProjection: ExprSyntax?
        var isProcessTurn = false
        var turnResult = ProcessTurnResult.unit
        var body: CodeBlockItemListSyntax { function.body?.statements ?? [] }
    }

    struct CheckingProperty {
        enum Role: String {
            case assumption = "Assumption"
            case constraint = "Constraint"
            case actionConstraint = "ActionConstraint"
            case stateView = "StateView"
            case symmetry = "Symmetry"
            case invariant = "Invariant"
            case reachable = "Reachable"
            case temporal = "Temporal"
            case fairness = "Fairness"

            var result: String {
                switch self {
                case .temporal: "TemporalProperty"
                case .stateView: "Value"
                case .symmetry: "Set<Element>"
                case .fairness: "FairnessRule<Action>"
                default: "Bool"
                }
            }
        }

        let role: Role
        let declaration: DeclSyntax
        let parameters: [Parameter]
        let name: String
        let displayLabel: String?
        let resultType: TypeSyntax
        let body: CodeBlockItemListSyntax
    }

    package let model: StructDeclSyntax
    let stateFields: [MemberBlockItemSyntax]
    let configurationFields: [MemberBlockItemSyntax]
    let constants: [VariableDeclSyntax]
    /// Computed instance properties: values derived from the configuration, constants or state, read by name.
    let derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)]
    let process: ProcessMethod?
    let checkedModel: SwiftTLACheckedModel.Model?
    /// The methods the author wrote with `throws` or awaited with `try`. Their async twins throw too.
    var throwingMethods: Set<String> = []
    let procedures: [ProcedureMethod]
    let effectDeclaration: String?
    let actions: [ActionMethod]
    let properties: [CheckingProperty]
    /// `@Fair` on the model struct: weak or strong fairness of the whole next step.
    let nextFairness: FairnessCondition?
    /// The start of each state property that `init` sets, by name.
    let initialValues: [String: ExprSyntax]
    /// State declarations whose initializers call the model choice primitive.
    let initialDomains: [String: ExprSyntax]

    package var typeName: String { model.name.text }

    /// What the generated machine needs to build the author's struct and call its `@Action` methods.
    var generatedMachineFacts: GeneratedSurface.AuthoredStruct {
        func identifier(_ field: MemberBlockItemSyntax) -> TokenSyntax? {
            field.decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
        }
        func name(_ field: MemberBlockItemSyntax) -> String? { identifier(field)?.text }
        let initializer = model.memberBlock.members.lazy.compactMap { $0.decl.as(InitializerDeclSyntax.self) }.first
        let inputs = initializer.map { $0.signature.parameterClause.parameters.map(\.firstName.text) }
            ?? configurationFields.compactMap(name)
        let methods = actions.map { action in
            (action.function.name.text, GeneratedSurface.AuthoredStruct.Method(labels: action.function.signature.parameterClause
                .parameters.map { $0.firstName.tokenKind == .wildcard ? nil : $0.firstName.text },
                domains: action.isProcessTurn ? [] : action.parameters.indices.map {
                    action.parameters[$0].domain == nil && !action.parameters[$0].isMemberID ? nil
                        : Self.domainFunctionName(method: action.swiftName, parameter: $0)
                }))
        }
        var facts = GeneratedSurface.AuthoredStruct(inputs: inputs, state: stateFields.compactMap { identifier($0)?.sourceIdentifierName },
            actions: Dictionary(methods) { first, _ in first }, process: processFacts,
            invariants: claimProperties(.invariant), reachable: claimProperties(.reachable))
        facts.emptyValues = InPlaceStepSyntax.emptyValues(of: stateFields)
        facts.isGeneric = model.genericParameterClause != nil
        facts.constraints = claimNames(.constraint).map(\.swiftName)
        facts.actionConstraints = claimNames(.actionConstraint).map(\.swiftName)
        facts.stateConstraintNames = properties.filter { $0.role == .constraint }.map(\.name)
        facts.actionConstraintNames = properties.filter { $0.role == .actionConstraint }.map(\.name)
        facts.assumptions = claimNames(.assumption).map(\.swiftName)
        facts.views = claimProperties(.stateView)
        facts.fairnessGroups = claimProperties(.fairness)
        facts.claimSwiftNames = Dictionary(properties.filter { [.invariant, .reachable, .temporal].contains($0.role) }
            .compactMap { property -> (String, String)? in
                if let method = property.declaration.as(FunctionDeclSyntax.self) {
                    return (property.name, method.name.sourceIdentifierName)
                }
                guard let token = property.declaration.as(VariableDeclSyntax.self)?.bindings.first?.pattern
                    .as(IdentifierPatternSyntax.self)?.identifier else { return nil }
                return (property.name, token.sourceIdentifierName)
            }) { first, _ in first }
        // A `@Temporal` method takes its parameters by the labels the machine calls it with.
        facts.temporalLabels = Dictionary(properties.filter { $0.role == .temporal }.compactMap { property -> (String, [String?])? in
            guard let method = property.declaration.as(FunctionDeclSyntax.self) else { return nil }
            return (property.name, method.signature.parameterClause.parameters.map { parameter -> String? in
                parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.text
            })
        }) { first, _ in first }
        facts.defaultsChoose = stateFields.contains { field in
            field.decl.as(VariableDeclSyntax.self)?.bindings.first?.initializer?.tokens(viewMode: .sourceAccurate)
                .contains { $0.text == ModelPrimitive.anyOf.rawValue } == true
        }
        return facts
    }

    /// The initializer the generated machine builds the author's struct with: it stores one state the machine holds and
    /// runs nothing of the author's. The author's `init` sets where the model starts; a state the machine already holds
    /// needs none of it, and running it again for every step would also run each of its failures again.
    ///
    /// It lives in an extension, so the struct keeps the memberwise initializer Swift gives it. It takes `State` and
    /// `Configuration` whole: they hold each field with the author's own type. Where the process stands comes as its own
    /// parameter. Its type can be private to the struct, and then the initializer is too.
    package var loadingInitializer: String? {
        guard hasMachine, let fields = try? AuthoredStateField.read(members: stateFields, ownerName: typeName,
            source: Syntax(model), initialType: Self.stateTypeName) else { return nil }
        var parameters = ["_swiftTLALoading _swiftTLAState: \(Self.stateTypeName)"]
        var assignments = fields.map { "self.`\($0.name)` = _swiftTLAState.`\($0.name)`" }
        if !configurationFields.isEmpty {
            parameters.append("configuration _swiftTLAConfiguration: \(Self.configurationTypeName)")
            assignments += configurationFields.compactMap {
                $0.decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
            }.map { "self.`\($0.sourceIdentifierName)` = _swiftTLAConfiguration.`\($0.sourceIdentifierName)`" }
        }
        // A process whose machine keeps no position, a loop of one turn, stands where it starts.
        if let process {
            let type = process.parameter.map { "[\($0.type.trimmedDescription): Position]" } ?? "Position"
            parameters.append("position _swiftTLALoadedPosition: \(type)? = nil")
            assignments.append("if let _swiftTLALoadedPosition { self._swiftTLAPosition = _swiftTLALoadedPosition }")
        }
        let access = process == nil ? "" : "private "
        return "\(access)init(\(parameters.joined(separator: ", "))) {\n\(assignments.joined(separator: "\n"))\n}"
    }

    /// The Swift name of each `@Invariant` or `@Reachable` property, by its formal name: the machine reads the property itself.
    private func claimProperties(_ role: CheckingProperty.Role) -> [String: String] {
        Dictionary(claimNames(role).map { ($0.formalName, $0.swiftName) }) { first, _ in first }
    }

    /// The claims of `role` the machine reads from the author's struct, in source order. Empty when the model keeps
    /// its generated claims.
    private func claimNames(_ role: CheckingProperty.Role) -> [(formalName: String, swiftName: String)] {
        if let checkedModel {
            func names(_ name: SwiftTLACheckedModel.Name) -> (String, String) {
                let swift = TokenSyntax.identifier(name.swift).sourceIdentifierName
                return (name.tla ?? swift, swift)
            }
            switch role {
            case .stateView:
                return checkedModel.helpers.filter { $0.isStateView && $0.value.queriedActions.isEmpty }.map { names($0.name) }
            case .fairness:
                // Fairness methods are called with their population, not as zero-argument getters.
                let getters = Set(properties.filter { $0.declaration.is(VariableDeclSyntax.self) }.map(\.name))
                return checkedModel.fairnessGroups.map { names($0.name) }.filter { getters.contains($0.0) }
            case .temporal, .symmetry: return []
            default:
                let kind: SwiftTLACheckedModel.Model.Claim.Role
                switch role {
                case .invariant: kind = .invariant
                case .reachable: kind = .reachable
                case .assumption: kind = .assumption
                case .actionConstraint: kind = .actionConstraint
                case .constraint: kind = .constraint
                default: return []
                }
                return checkedModel.claims.filter { $0.role == kind }.map { names($0.name) }
            }
        }
        // A macro callback can lack sibling declarations. In that case the module gate
        // checks the body, while Swift still needs call sites for the declared properties.
        return properties.filter { $0.role == role }.compactMap { property -> (formalName: String, swiftName: String)? in
            if let method = property.declaration.as(FunctionDeclSyntax.self) {
                return role == .actionConstraint ? (property.name, method.name.sourceIdentifierName) : nil
            }
            guard let variable = property.declaration.as(VariableDeclSyntax.self),
                  let token = variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return nil }
            // A view has no answer for `isEnabled(.action(...))`: the machine wraps only Bool claims with its enabledness.
            if role == .stateView, variable.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "isEnabled" }) {
                return nil
            }
            return (property.name, token.sourceIdentifierName)
        }
    }

    /// A void call between two ordinary steps has an observable stack frame.
    /// A procedure at the entry has no calling step to create a frame. The
    /// checked plan already identifies its first step and its return site.
    var checkedProcess: SwiftTLACheckedModel.Model.Process? {
        guard let own = checkedModel?.processes.first(where: { $0.path.isEmpty && $0.plan != nil }),
              let plan = own.plan else { return nil }
        if !procedures.isEmpty, procedures.allSatisfy({ $0.function.signature.returnClause == nil }),
           !plan.locals.contains(where: { $0.start != nil }), let entry = plan.entry,
           actions.contains(where: { $0.isProcessTurn && $0.function.name.text == own.positions.cases[entry].name }) {
            return nil
        }
        return own
    }

    var procedureTurns: [(turn: ActionMethod, action: String)] {
        let inlined = checkedProcess != nil
        return procedures.flatMap { procedure in
            procedure.turns.map { ($0, inlined ? $0.formalName : procedure.actionName($0)) }
        }
    }

    /// The same action names identify the turns for execution and fairness, including procedure calls.
    var processTurns: [(turn: ActionMethod, action: String)] {
        actions.filter(\.isProcessTurn).map { ($0, $0.formalName) } + procedureTurns
    }

    /// The process function as the machine runs it. A turn inside a procedure follows the process function's own turns.
    /// The parser adds where the calls stand at each of them.
    private var processFacts: GeneratedSurface.AuthoredStruct.Process? {
        guard let process else { return nil }
        let immediate: Set<String>
        if let checked = checkedProcess, let plan = checked.plan {
            immediate = Set(plan.turns.indices.compactMap { index in
                plan.immediateDecision(plan.turns[index]) == nil ? nil : checked.positions.cases[index].name
            })
        } else {
            immediate = Self.immediateBooleanResultSteps(process: process.function, procedures: procedures.map(\.function))
        }
        let turns = processTurns.map { turn, action -> GeneratedSurface.ProcessTurn in
            let result: GeneratedSurface.ProcessTurnKind
            switch turn.resultKind {
            case .unit: result = .unit
            case .boolean: result = .boolean
            case .progressUnit: result = .progressUnit
            case .progressBoolean: result = .progressBoolean
            case .value: result = .value
            case .optional: result = immediate.contains(turn.swiftName) ? .optionalBoolean : .optionalValue
            case .progressValue: result = .progressValue
            }
            let labels = turn.function.signature.parameterClause.parameters.map {
                $0.firstName.tokenKind == .wildcard ? nil : $0.firstName.text
            }
            return .init(name: turn.function.name.text, result: result, action: action, labels: labels,
                payload: turn.payloadType?.trimmedDescription)
        }
        let parameter = process.function.signature.parameterClause.parameters.first
        return .init(name: process.function.name.text, hasParameter: parameter != nil,
            label: parameter.flatMap { $0.firstName.tokenKind == .wildcard ? nil : $0.firstName.text },
            memberDomain: process.parameter?.domain == nil ? nil : Self.processDomainFunctionName, turns: turns,
            checked: checkedProcess)
    }

    /// The method that returns the values of parameter `parameter` of the author's method `method`.
    static func domainFunctionName(method: String, parameter: Int) -> String {
        "_swiftTLADomain_\(method.filter { $0 != "`" })_\(parameter)"
    }

    /// The method that returns the values of a process family's identifier.
    static let processDomainFunctionName = "_swiftTLAProcessDomain"

    /// For each parameter with `@In(values)`, of an `@Action` method or of the process function, two methods of the
    /// author's struct that evaluate the author's own expression on the struct the machine loads the state into, so a key
    /// path `\Self.name` reads the property of that state and its configuration. `name()` gives the values the checker
    /// walks, each once in TLA+'s order of formal values (`SwiftTLA._authoredDomain`): two equal `Set`s can list their
    /// members in different orders. `name(contains:)` decides whether a sent argument is a member with the collection's own
    /// `contains`, so a range is never walked to test one value.
    ///
    /// The methods are members of the author's struct, so `Self` is that struct and a name the domain reads resolves as
    /// it does where the author wrote it.
    /// Reads the key path `\Self.name` on `self`. A path of plain property names is read as `self.name`: Swift builds a
    /// key path object each time a subscript by key path runs, and a domain is read in every state.
    private static func keyPathRead(_ keyPath: String) -> String {
        let prefix = "\\Self."
        let path = keyPath.dropFirst(prefix.count)
        let isPlain = keyPath.hasPrefix(prefix) && !path.isEmpty && path.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { name in
            !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
        }
        return isPlain ? "self.\(path)" : "self[keyPath: \(keyPath)]"
    }

    package var domainFunctions: [String] {
        let constantNames = Set(constants.compactMap {
            $0.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
        })
        // Each method is its own string: one string is parsed as one declaration.
        func function(_ name: String, _ parameter: Parameter) -> [String] {
            // An id parameter without `@In` ranges over the check's pool of ids. The app may send any id it made.
            if parameter.domain == nil, parameter.isMemberID {
                let type = parameter.type.trimmedDescription
                return ["""
                private func \(name)() -> [\(type)] {
                    SwiftTLA._memberIDPool(\(type).self)
                }
                """, """
                private func \(name)(contains _: \(type)) -> SwiftTLA.TLAValue.BooleanLiteralType {
                    true
                }
                """]
            }
            guard let domain = parameter.domain else { return [] }
            // The author may name a `static let` constant bare, `@In(ballots)`; in an instance method Swift wants `Self.`.
            let constant = domain.as(DeclReferenceExprSyntax.self).flatMap { reference in
                constantNames.contains(reference.baseName.sourceIdentifierName) ? "Self.\(reference.trimmedDescription)" : nil
            }
            let values = domain.is(KeyPathExprSyntax.self) ? Self.keyPathRead(domain.trimmedDescription)
                : constant ?? domain.trimmedDescription
            let type = parameter.type.trimmedDescription
            return ["""
            private func \(name)() -> [\(type)] {
                SwiftTLA._authoredDomain(\(values))
            }
            """, """
            private func \(name)(contains _swiftTLAValue: \(type)) -> SwiftTLA.TLAValue.BooleanLiteralType {
                (\(values)).contains(_swiftTLAValue)
            }
            """]
        }
        var functions = actions.filter { !$0.isProcessTurn }.flatMap { action in
            action.parameters.indices.flatMap {
                function(Self.domainFunctionName(method: action.swiftName, parameter: $0), action.parameters[$0])
            }
        }
        if let parameter = process?.parameter {
            functions += function(Self.processDomainFunctionName, parameter)
        }
        return functions
    }

    /// The steps whose `Bool?` result the process function or a procedure tests at once. Each step has one name, so one
    /// set serves the process function and every procedure.
    static func immediateBooleanResultSteps(process: FunctionDeclSyntax, procedures: [FunctionDeclSyntax]) -> Set<String> {
        ([process] + procedures).compactMap(\.body).reduce(into: []) {
            $0.formUnion(ProcessFlow.immediateBooleanResultSteps(in: $1.statements))
        }
    }

    /// Every part of the model the parser reads, for finding the helper functions it calls.
    var definitionNodes: [Syntax] {
        stateFields.map { Syntax($0) } + constants.map { Syntax($0) } + derived.map { Syntax($0.body) }
            // In source order: helpers are numbered in the order these nodes first name them.
            + initialValues.values.sorted { $0.position < $1.position }.map { Syntax($0) }
            + actions.map { Syntax($0.function) }
            + procedures.flatMap { [Syntax($0.function)] + $0.turns.map { Syntax($0.function) } }
            + properties.map { Syntax($0.declaration) }
            + refinementProperties.map { Syntax($0) }
    }
    package static let stateTypeName = "State"
    package static let configurationTypeName = "Configuration"
    package static let actionTypeName = "Action"

    /// Whether the model has a machine: state, steps, outputs or more. A model with state and no steps is checked on its
    /// starting states; its `Action` has no cases. The own part of a model with members whose `@Outputs` methods send
    /// its outputs may have neither state nor steps. A model with none is a stateless assumption module.
    var hasMachine: Bool { process != nil || !actions.isEmpty || !stateFields.isEmpty || effectDeclaration != nil }

    package var header: SpecTypeHeader {
        SpecTypeHeader(state: hasMachine ? Self.stateTypeName : nil, actions: hasMachine ? Self.actionTypeName : nil,
            configuration: configurationFields.isEmpty ? nil : Self.configurationTypeName,
            effects: effectDeclaration)
    }

    /// A struct model has an action, a process, an assumption, a constraint, a stored property or outputs. A struct
    /// holding member models marked `@Owned` or `@Linked` is a model with members, read by `WiredSystemSyntax`.
    static func recognizes(_ model: StructDeclSyntax) -> Bool {
        (try? effectDeclaration(in: model)) != nil || model.memberBlock.members.contains { member in
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                return actionAttribute(function) != nil || attribute(named: "Process", in: function.attributes) != nil
            }
            guard let property = member.decl.as(VariableDeclSyntax.self) else { return false }
            return attribute(named: "Assumption", in: property.attributes) != nil
                || attribute(named: "Constraint", in: property.attributes) != nil
        } || (!WiredSystemSyntax.recognizes(model) && model.memberBlock.members.contains { member in
            guard let property = member.decl.as(VariableDeclSyntax.self),
                  !property.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else { return false }
            return property.bindings.contains { binding in
                binding.accessorBlock.map { $0.isObserverOnly } ?? true
            }
        })
    }

    package static func read(
        _ declaration: some DeclGroupSyntax, checkedModel: SwiftTLACheckedModel.Model? = nil
    ) throws -> Self? {
        guard let model = declaration.as(StructDeclSyntax.self), recognizes(model) else { return nil }
        // Every reader of a model reads it without `throws` and `try`, and with its model words as calls, whichever
        // entry it came through.
        try ModelWordSyntax.rejectOldSpellings(in: model)
        if let throwing = ThrowingActionSyntax(model) {
            var read = try read(throwing.declaration, checkedModel: checkedModel)
            read?.throwingMethods = throwing.throwingMethods
            return read
        }
        try validateTransitionPlacement(in: model)
        let members = model.memberBlock.members
        let primitives = ModelPrimitiveBindings(model: model)
        let process = try processMethod(in: model)
        let nextFairness = try modelFairness(model)
        let procedures = try procedureMethods(in: model, process: process)
        try validateFairnessMarks(in: model, process: process, procedures: procedures)
        let effects = try effectDeclaration(in: model)
        // A step of the process requests outputs like an action. The process function and its procedures only order the
        // steps, so a request there belongs to no step.
        if effects != nil, let process,
           let request = EffectRequestBetweenSteps.first(in: [process.function] + procedures.map(\.function)) {
            throw SourceParseDiagnostic(message: "Request an output inside a step. Code between steps is only order.",
                source: request)
        }
        if let effects, SourceDeclarationTypes.declaresMember(named: "outputs", in: members) {
            throw SourceParseDiagnostic(message: "A model with outputs cannot declare a member named outputs.", source: effects.syntax)
        }
        var state: [MemberBlockItemSyntax] = []
        var configuration: [MemberBlockItemSyntax] = []
        var constants: [VariableDeclSyntax] = []
        var derived: [(name: TokenSyntax, body: CodeBlockItemListSyntax)] = []
        var actions: [ActionMethod] = []
        var properties: [CheckingProperty] = []
        for member in members {
            if let function = member.decl.as(FunctionDeclSyntax.self) {
                if let property = try checkingDeclaration(member.decl, attributes: function.attributes, primitives: primitives) {
                    properties.append(property)
                } else if let attribute = actionAttribute(function) {
                    guard process?.names.contains(function.name.sourceIdentifierName) != true else {
                        throw SourceParseDiagnostic(message: "Remove @Action from process steps. Use @TLAName for a formal label.",
                            source: attribute)
                    }
                    actions.append(try actionMethod(function, attribute: attribute))
                } else if let process, process.names.contains(function.name.sourceIdentifierName),
                          !procedures.contains(where: { $0.swiftName == function.name.sourceIdentifierName }) {
                    actions.append(try process.turn(function, primitives: primitives))
                }
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            if let refinement = attribute(named: "Refinement", in: variable.attributes) {
                guard try checkingDeclaration(member.decl, attributes: variable.attributes, primitives: primitives) == nil,
                      variable.attributes.compactMap({ $0.as(AttributeSyntax.self) })
                        .filter({ SourceDeclarationTypes.attributeName($0) == "Refinement" }).count == 1 else {
                    throw SourceParseDiagnostic(message: "Give a refinement property only one checking role.", source: refinement)
                }
                continue
            }
            if let property = try checkingDeclaration(member.decl, attributes: variable.attributes, primitives: primitives) {
                properties.append(property)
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
            if let accessors = binding.accessorBlock, !accessors.isObserverOnly {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let body = accessors.getterBody else {
                    throw SourceParseDiagnostic(message: "A derived model property has only a getter.", source: binding)
                }
                derived.append((name, body))
                continue
            }
            switch Gate.Storage(variable, binding) {
            case .state: state.append(member)
            case .setting: configuration.append(member)
            case .constant: constants.append(variable)
            case nil: throw SourceParseDiagnostic(message: "A model property has no observers.", source: binding)
            }
        }
        // A model with state and no steps is valid: it is checked on its starting states.
        if actions.isEmpty, process == nil {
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
        let initializers = members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        if initializers.count > 1 {
            throw SourceParseDiagnostic(message: "A model has one `init`: it takes the configuration and sets the initial state.",
                source: initializers[1])
        }
        let initialValues = try initializers.first.map { try Self.initialValues($0, configuration: configuration) } ?? [:]
        var initialDomains: [String: ExprSyntax] = [:]
        for field in state {
            guard let binding = field.decl.as(VariableDeclSyntax.self)?.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                  let initial = binding.initializer?.value ?? initialValues[name] else { continue }
            initialDomains[name] = try primitives.anyOfArgument(in: initial)
        }
        return Self(model: model, stateFields: state, configurationFields: configuration, constants: constants,
            derived: derived, process: process, checkedModel: checkedModel, procedures: procedures, effectDeclaration: effects?.name,
            actions: actions, properties: properties, nextFairness: nextFairness,
            initialValues: initialValues, initialDomains: initialDomains)
    }

    private static func effectDeclaration(in model: StructDeclSyntax) throws -> (name: String, syntax: LabeledExprSyntax)? {
        let arguments = ModelSourceCompiler.modelAttribute(in: model)?.arguments?.as(LabeledExprListSyntax.self)
        let effects = arguments?.filter { $0.label?.text == "outputs" } ?? []
        guard let argument = effects.first else { return nil }
        guard effects.count == 1 else {
            throw SourceParseDiagnostic(message: "Register one @Outputs declaration.", source: argument)
        }
        if argument.expression.is(NilLiteralExprSyntax.self) { return nil }
        guard let name = SpecTypeHeader.metatype(argument.expression) else {
            throw SourceParseDiagnostic(message: "Use an explicit @Outputs declaration metatype, as in outputs: CameraOutputs.self.",
                source: argument)
        }
        return (name, argument)
    }

    /// An `init` takes each configuration input by name and sets each state property it does not declare a value for:
    /// `self.limit = limit` stores an input; `tokens = Dictionary(...)` or `ballot = #anyOf(values)` is a start.
    private static func initialValues(
        _ initializer: InitializerDeclSyntax, configuration: [MemberBlockItemSyntax]
    ) throws -> [String: ExprSyntax] {
        let inputs = Set(configuration.compactMap {
            $0.decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
        })
        let parameters = initializer.signature.parameterClause.parameters.map {
            ($0.firstName.sourceIdentifierName, ($0.secondName ?? $0.firstName).sourceIdentifierName)
        }
        guard parameters.allSatisfy({ $0.0 == $0.1 && inputs.contains($0.0) }), Set(parameters.map(\.0)) == inputs else {
            throw SourceParseDiagnostic(message: "A model's `init` takes each configuration input once, labelled with its name, "
                + "as in `init(limit: Int)`.", source: initializer.signature)
        }
        var values: [String: ExprSyntax] = [:]
        for item in initializer.body?.statements ?? [] {
            guard let assignment = Self.assignment(item),
                  let name = Self.assignedName(assignment.target) else {
                throw SourceParseDiagnostic(message: "A model's `init` only stores its inputs and sets initial state values, "
                    + "one `name = value` per line.", source: item)
            }
            if inputs.contains(name) {
                guard assignment.value.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == name else {
                    throw SourceParseDiagnostic(message: "Store a configuration input as it is given: `self.\(name) = \(name)`.",
                        source: item)
                }
                continue
            }
            guard values.updateValue(assignment.value, forKey: name) == nil else {
                throw SourceParseDiagnostic(message: "Set '\(name)' once in `init`.", source: item)
            }
        }
        return values
    }

    private static func assignment(_ item: CodeBlockItemSyntax) -> (target: ExprSyntax, value: ExprSyntax)? {
        let expression: ExprSyntax? = switch item.item {
        case .expr(let expression): expression
        case .stmt(let statement): statement.as(ExpressionStmtSyntax.self)?.expression
        default: nil
        }
        guard let expression else { return nil }
        return splitAssignment(expression)
    }

    /// The parser can return either a folded assignment or a flat sequence of operators.
    static func splitAssignment(_ expression: ExprSyntax) -> (target: ExprSyntax, value: ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count >= 3 else { return nil }
        let elements = Array(sequence.elements)
        guard elements[1].is(AssignmentExprSyntax.self) else { return nil }
        let value = elements.count == 3 ? elements[2] : ExprSyntax(sequence.with(\.elements, ExprListSyntax(elements.dropFirst(2))))
        return (elements[0], value)
    }

    private static func assignedName(_ target: ExprSyntax) -> String? {
        if let reference = target.as(DeclReferenceExprSyntax.self) { return reference.baseName.sourceIdentifierName }
        guard let member = target.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return nil }
        return member.declName.baseName.sourceIdentifierName
    }

    private func generatedStateField(_ member: MemberBlockItemSyntax) -> DeclSyntax {
        guard let variable = member.decl.as(VariableDeclSyntax.self) else { return member.decl }
        let field = Self.withoutPrivateAccess(variable)
        guard let binding = field.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              binding.initializer != nil, initialDomains[name] != nil else { return DeclSyntax(field) }
        // Generated State stores the chosen value. Its Swift initializer must not execute the DSL choice.
        return DeclSyntax(field.with(\.bindings, PatternBindingListSyntax([binding.with(\.initializer, nil)])))
    }

    /// The author's field without `private`, `fileprivate`, `private(set)` or `fileprivate(set)`. The model keeps its
    /// state private, but the generated State and Configuration are plain records that the machine builds and reads.
    private static func withoutPrivateAccess(_ variable: VariableDeclSyntax) -> VariableDeclSyntax {
        let kept = variable.modifiers.filter { !["private", "fileprivate"].contains($0.name.text) }
        guard kept.count != variable.modifiers.count else { return variable }
        return variable.with(\.modifiers, kept).with(\.leadingTrivia, variable.leadingTrivia)
    }

    private func generatedConfigurationField(_ member: MemberBlockItemSyntax) -> DeclSyntax {
        member.decl.as(VariableDeclSyntax.self).map { DeclSyntax(Self.withoutPrivateAccess($0)) } ?? member.decl
    }

    /// The same position type used by the process loader. Explicit refinements can change
    /// the waiting step of each family member when they translate one algorithm into another.
    package var refinementPositionType: String? {
        guard let parameter = process?.parameter, ModelSourceCompiler.isParameterlessRefinementTarget(model) else { return nil }
        return "[\(parameter.type.trimmedDescription): Position]"
    }

    /// The nested `State`, `Configuration` and `Action` declarations the generated machine runs on.
    package func generatedDeclarations() -> [DeclSyntax] {
        let access = model.modifiers.first { ["public", "package"].contains($0.name.text) }.map { $0.name.text + " " } ?? ""
        func members(_ declarations: [DeclSyntax]) -> String {
            declarations.map { "    " + $0.trimmedDescription }.joined(separator: "\n")
        }
        let publicState = stateFields.map(generatedStateField)
        var source = hasMachine ? "\(access)struct \(Self.stateTypeName) {\n\(members(publicState))\n}\n" : ""
        if !configurationFields.isEmpty {
            source += "\(access)struct \(Self.configurationTypeName) {\n\(members(configurationFields.map(generatedConfigurationField)))\n}\n"
        }
        let procedureCases = procedureTurns.map { turn, name in
            ActionMethod(function: turn.function, formalName: name,
                swiftName: name == turn.formalName ? turn.swiftName : GeneratedMachineAPI.generatedIdentifiers([name], fallback: "action")[0],
                parameters: turn.parameters, fairness: nil, fairnessProjection: nil)
        }
        let allActions = actions + procedureCases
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
        if !allActions.isEmpty { source += Self.enablednessDeclarations }
        if let effectDeclaration {
            let requests = effectDeclaration + "Requests"
            // `_swiftTLARequester` marks which model makes a request. It is 0 except while a model holding this one
            // takes one of its own actions, which may call this model's actions (`_systemRequesting`).
            source += """

            private var outputs: \(requests)._ModelBinding {
                let _: \(requests).Declaration.Type = \(effectDeclaration).self
                return .init(_requester: _swiftTLARequester, arriving: _swiftTLAArriving)
            }
            var _swiftTLAArriving: [SwiftTLA.TransitionEffectObservation]?
            var _swiftTLARequester: SwiftTLA.TLAValue.IntegerLiteralType = 0
            """
        }
        if let process {
            source += process.declarations(actions.filter(\.isProcessTurn), procedureTurns: procedures.flatMap(\.turns),
                procedures: procedures.map(\.function), throwing: throwingMethods, mapsPosition: refinementPositionType != nil,
                checked: checkedModel?.processes.first { $0.path.isEmpty && $0.plan != nil })
        }
        return Parser.parse(source: source).statements.compactMap { $0.item.as(DeclSyntax.self) }
    }

    static func attribute(named name: String, in attributes: AttributeListSyntax) -> AttributeSyntax? {
        attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { SourceDeclarationTypes.attributeName($0) == name }
    }

    private static func actionAttribute(_ function: FunctionDeclSyntax) -> AttributeSyntax? {
        attribute(named: "Action", in: function.attributes)
    }

    private static func actionMethod(
        _ function: FunctionDeclSyntax, attribute: AttributeSyntax
    ) throws -> ActionMethod {
        guard function.modifiers.contains(where: { $0.name.text == "mutating" }),
              !function.modifiers.contains(where: { $0.name.text == "static" }),
              function.signature.returnClause == nil, ThrowingActionSyntax<StructDeclSyntax>.hasPlainEffects(function),
              function.genericParameterClause == nil, function.body != nil else {
            throw SourceParseDiagnostic(message: "An @Action is a mutating method with no result, async, thrown type or generics.",
                source: function.signature)
        }
        if let leftover = writtenName(in: attribute, owner: "action", by: "method") { throw leftover }
        if let extra = attribute.arguments?.as(LabeledExprListSyntax.self)?.first {
            if ["fairness", "on"].contains(extra.label?.text) {
                throw oldActionFairness(in: attribute)
            }
            throw SourceParseDiagnostic(message: "An @Action takes nothing; write a parameter's domain on the "
                + "parameter, `@In(0...2) ballot: Int`, and fairness as a mark, `@Fair @Action`.", source: extra)
        }
        let formalName = try Self.formalName(in: function.attributes, swiftName: function.name.sourceIdentifierName)
        let parameters = try parameters(of: function)
        var fairness: String?
        var fairnessProjection: ExprSyntax?
        if let mark = try fairMark(in: function.attributes) {
            // `.each` quantifies over the parameters. Without any it would say the same as `@Fair`, so it is a second spelling.
            if mark.each, parameters.isEmpty {
                throw SourceParseDiagnostic(message: "`.each` makes an action fair to each choice of its parameters, and "
                    + "this action has none. Write `@Fair\(mark.strong ? "(.strong)" : "")`.", source: mark.attribute)
            }
            fairness = (mark.strong ? "strong" : "weak") + (mark.each ? "ForEach" : "")
            fairnessProjection = mark.projection
        }
        return ActionMethod(function: function, formalName: formalName, swiftName: function.name.text, parameters: parameters,
            fairness: fairness, fairnessProjection: fairnessProjection)
    }

    static func parameters(of function: FunctionDeclSyntax) throws -> [Parameter] {
        var parameters: [Parameter] = []
        for parameter in function.signature.parameterClause.parameters {
            let name = (parameter.secondName ?? parameter.firstName).text
            let label = parameter.firstName.text == "_" ? name : parameter.firstName.text
            guard parameter.defaultValue == nil, parameter.ellipsis == nil, name != "_" else {
                throw SourceParseDiagnostic(message: "Name each parameter, with no default value.", source: parameter)
            }
            var domain: ExprSyntax?
            for entry in parameter.attributes {
                guard let wrapper = entry.as(AttributeSyntax.self), wrapper.attributeName.trimmedDescription == "In",
                      let values = wrapper.arguments?.as(LabeledExprListSyntax.self), values.count == 1,
                      let value = values.first, value.label == nil, domain == nil else {
                    throw SourceParseDiagnostic(message: "A parameter takes one attribute: its domain, `@In(values)`.",
                        source: entry)
                }
                domain = value.expression
            }
            parameters.append(Parameter(label: label, name: name, type: parameter.type, domain: domain, syntax: parameter))
        }
        return parameters
    }

    private static func validateTransitionPlacement(in model: StructDeclSyntax) throws {
        let nonMethods = model.memberBlock.members.compactMap { member -> AttributeListSyntax? in
            guard !member.decl.is(FunctionDeclSyntax.self) else { return nil }
            return member.decl.asProtocol(WithAttributesSyntax.self)?.attributes
        }
        let methodMarkers: Set<String> = ["Action", "Process", "Step"]
        for attributes in [model.attributes] + nonMethods {
            for entry in attributes {
                guard let attribute = entry.as(AttributeSyntax.self), let name = SourceDeclarationTypes.attributeName(attribute),
                      methodMarkers.contains(name) else { continue }
                throw SourceParseDiagnostic(message: "Put @\(name) on an instance method of a @TLAModel struct.", source: attribute)
            }
        }
    }

    private static func checkingDeclaration(
        _ declaration: DeclSyntax, attributes: AttributeListSyntax, primitives: ModelPrimitiveBindings
    ) throws -> CheckingProperty? {
        var property: CheckingProperty?
        for entry in attributes {
            guard let attribute = entry.as(AttributeSyntax.self) else { continue }
            guard let kind = SourceDeclarationTypes.attributeName(attribute) else {
                if let name = attribute.attributeName.as(MemberTypeSyntax.self)?.name.sourceIdentifierName,
                   CheckingProperty.Role(rawValue: name) != nil {
                    throw SourceParseDiagnostic(message: "Use @\(name) or @SwiftTLAMacros.\(name).", source: attribute)
                }
                continue
            }
            guard let role = CheckingProperty.Role(rawValue: kind) else { continue }
            guard property == nil else {
                throw SourceParseDiagnostic(message: "Give each checking property only one role.", source: attribute)
            }
            let identifier: TokenSyntax
            let resultType: TypeSyntax
            let body: CodeBlockItemListSyntax
            let parameters: [Parameter]
            func matchesResult(_ type: TypeSyntax) throws(SourceParseDiagnostic) -> Bool {
                if role == .fairness { return try primitives.isFairnessRuleType(type) }
                return type.trimmedDescription == role.result
            }
            if role == .actionConstraint, attribute.arguments?.as(LabeledExprListSyntax.self)?.isEmpty == false {
                // `@ActionConstraint(on: \Self.value) func f(_ before: T, _ after: T)` is the old spelling.
                throw SourceParseDiagnostic(message: actionConstraintForm, source: attribute)
            }
            if let function = declaration.as(FunctionDeclSyntax.self) {
                let actionConstraint = role == .actionConstraint
                let arity = function.signature.parameterClause.parameters.count
                guard [.temporal, .fairness, .actionConstraint].contains(role), actionAttribute(function) == nil,
                      !function.modifiers.contains(where: { ["static", "mutating"].contains($0.name.text) }),
                      function.genericParameterClause == nil, function.signature.effectSpecifiers == nil,
                      role == .temporal ? arity > 0 : arity == 1,
                      !actionConstraint || Self.takesNextState(function),
                      let type = function.signature.returnClause?.type, try matchesResult(type),
                      let statements = function.body?.statements else {
                    let message = actionConstraint ? actionConstraintForm
                        : role == .temporal ? "Use @Temporal on a nonmutating method with finite parameters and result TemporalProperty."
                        : "Use @Fairness on a nonmutating method with one parameter and result \(role.result)."
                    throw SourceParseDiagnostic(message: message, source: function.signature)
                }
                identifier = function.name
                resultType = type
                body = statements
                parameters = try Self.parameters(of: function)
            } else {
                if role == .actionConstraint {
                    throw SourceParseDiagnostic(message: actionConstraintForm, source: declaration)
                }
                guard let variable = declaration.as(VariableDeclSyntax.self), !variable.modifiers.contains(where: { $0.name.text == "static" }),
                      variable.bindingSpecifier.text == "var", variable.bindings.count == 1, let binding = variable.bindings.first,
                      let token = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      let type = binding.typeAnnotation?.type,
                      try (role == .symmetry || role == .stateView || matchesResult(type)),
                      let statements = binding.accessorBlock?.getterBody else {
                    throw SourceParseDiagnostic(message: "@\(kind) requires an instance `var name: \(role.result) { ... }` with only a getter.",
                        source: declaration)
                }
                identifier = token
                resultType = type
                body = statements
                parameters = []
            }
            let arguments = attribute.arguments?.as(LabeledExprListSyntax.self) ?? []
            var name = identifier.sourceIdentifierName
            switch role {
            case .invariant, .reachable, .temporal, .stateView, .symmetry, .actionConstraint, .fairness:
                // A claim is named by its property. `@TLAName("Name")` gives it another name in TLA+.
                if let leftover = writtenName(in: attribute, owner: "claim", by: "property") { throw leftover }
                guard arguments.isEmpty else {
                    throw SourceParseDiagnostic(message: "@\(kind) takes no arguments.", source: attribute)
                }
                name = try Self.formalName(in: attributes, swiftName: name)
            case .assumption, .constraint:
                guard arguments.isEmpty else {
                    throw SourceParseDiagnostic(message: "@\(kind) takes no arguments.", source: attribute)
                }
            }
            let displayLabel = [.invariant, .reachable, .temporal].contains(role)
                ? try Self.propertyDisplayLabel(in: attributes) : nil
            property = CheckingProperty(role: role, declaration: declaration, parameters: parameters, name: name,
                displayLabel: displayLabel, resultType: resultType, body: body)
        }
        return property
    }

    /// The one form of an action constraint, which every diagnostic about one shows.
    static let actionConstraintForm = "Write an action constraint as a nonmutating method that takes the state after the "
        + "step and returns Bool: `@ActionConstraint func allowed(next: Self) -> Bool { next.sent <= sent + 1 }`. "
        + "`self` is the state before the step."

    /// `func f(next: Self)`: one parameter labelled `next`, of the model's own type, with no other name and no domain.
    static func takesNextState(_ function: FunctionDeclSyntax) -> Bool {
        guard let parameter = function.signature.parameterClause.parameters.first,
              function.signature.parameterClause.parameters.count == 1,
              parameter.firstName.text == "next", parameter.secondName == nil, parameter.attributes.isEmpty,
              parameter.defaultValue == nil, parameter.ellipsis == nil,
              parameter.type.trimmedDescription == "Self" else { return false }
        return true
    }

    /// The formal name of a claim or an action: the one `@TLAName("Name")` gives, or else its Swift name.
    /// `@TLAName(label:)` is a report label, not a name, so it is not read here.
    static func formalName(in attributes: AttributeListSyntax, swiftName: String) throws(SourceParseDiagnostic) -> String {
        let names = attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { name in
            SourceDeclarationTypes.attributeName(name) == "TLAName"
                && name.arguments?.as(LabeledExprListSyntax.self)?.first?.label == nil
        }
        guard let name = names.first else { return swiftName }
        guard names.count == 1, let arguments = name.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
              let text = arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !text.isEmpty else {
            throw SourceParseDiagnostic(message: "Give one formal name with one @TLAName(\"Name\").", source: name)
        }
        return text
    }

    /// A name written in the mark, as in `@Invariant("Safe")`, is the old spelling. The message shows the new one.
    static func writtenName(in attribute: AttributeSyntax, owner: String, by declaration: String) -> SourceParseDiagnostic? {
        guard let first = attribute.arguments?.as(LabeledExprListSyntax.self)?.first, first.label == nil,
              let literal = first.expression.as(StringLiteralExprSyntax.self) else { return nil }
        let written = String(reflecting: literal.representedLiteralValue ?? "X")
        return SourceParseDiagnostic(message: "Name the \(owner) by its \(declaration). Write `@TLAName(\(written))` to give it "
            + "another name in TLA+.", source: attribute)
    }

    static func propertyDisplayLabel(in attributes: AttributeListSyntax) throws(SourceParseDiagnostic) -> String? {
        let labels = attributes.compactMap { $0.as(AttributeSyntax.self) }.filter { label in
            SourceDeclarationTypes.attributeName(label) == "TLAName"
                && label.arguments?.as(LabeledExprListSyntax.self)?.first?.label?.text == "label"
        }
        guard let label = labels.first else { return nil }
        guard labels.count == 1, let arguments = label.arguments?.as(LabeledExprListSyntax.self),
              arguments.count == 1,
              let text = arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              !text.isEmpty else {
            throw SourceParseDiagnostic(message: "A property label requires one nonempty string literal without interpolation.",
                source: label)
        }
        return text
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

    var isObserverOnly: Bool {
        guard case .accessors(let list) = accessors else { return false }
        return list.allSatisfy { ["willSet", "didSet"].contains($0.accessorSpecifier.text) }
    }
}

/// Finds a request `outputs.name(...)` in the process function or a procedure, outside every step.
private final class EffectRequestBetweenSteps: SyntaxVisitor {
    private var found: FunctionCallExprSyntax?

    static func first(in functions: [FunctionDeclSyntax]) -> FunctionCallExprSyntax? {
        let finder = EffectRequestBetweenSteps(viewMode: .sourceAccurate)
        for body in functions.compactMap(\.body) where finder.found == nil {
            finder.walk(body)
        }
        return finder.found
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard found == nil else { return .skipChildren }
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "outputs" {
            found = node
        }
        return .visitChildren
    }
}

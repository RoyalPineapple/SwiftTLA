import SwiftOperators
import SwiftParser
import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLAFormalStrings

/// One `@TLAModel` struct to a checked model. A member that is refused is reported and left out;
/// the model is returned only when nothing was refused.
struct ModelReader {
    let file: String
    var declarationOnly = false
    private(set) var refusals: [Refusal] = []
    /// What an accepted model will do that its author may not mean, where it is.
    private(set) var warnings: [Refusal] = []
    /// A declaration can resolve its own process even when its refinement
    /// target is in a different file. This never grants a model a success record.
    private(set) var resolvedProcesses: [Model.Process] = []
    private(set) var resolvedStorage = false
    private(set) var resolvedSites: [Gate.OwnerSite] = []
    /// Swift also needs async signatures for procedures whose turns were inlined.
    private(set) var procedureNames: Set<String> = []
    private(set) var stepResults: [String: Gate.StepResult] = [:]
    private(set) var implicitSteps: [String: FunctionDeclSyntax] = [:]
    /// The steps written for service calls, as the machine runs them.
    private(set) var serviceSteps: [String: FunctionDeclSyntax] = [:]
    private(set) var linkedCalls: [String: Gate.LinkedAwaitSyntax] = [:]
    /// Values for settings, by name, as Swift text.
    var values: [String: String] = [:]
    /// The bound on each property that holds copies, by its name, as `#check` takes `copies: [\.lights: 3]`.
    var copies: [String: Int] = [:]
    var declarationFiles: [SyntaxIdentifier: String] = [:]

    /// The target’s file-level enum and struct declarations.
    private(set) var libraryBodies: [String: String] = [:]
    let shared: [EnumDeclSyntax]
    let sharedStructs: [StructDeclSyntax]
    var imports: [SharedTypes] = []
    var libraryModules: [SyntaxIdentifier: String] = [:]
    private(set) var usedModules: Set<String> = []
    private(set) var usedSharedValues: Set<String> = []
    private(set) var usesTargetDeclarations = false
    private(set) var needsTargetBody = false
    /// The members this model holds whose owned state alone cannot rebuild them (`Member.loadsOwnedState`).
    private(set) var unloadableRoles: Set<String> = []
    /// The models already read, by type name, as another model holds them.
    var members: [String: Member] = [:]
    var lessVisibleTypes: Set<String> = []
    var boundValues: [String: ModelType] = [:]
    private(set) var receiverValues: [String: [Gate.Result.StoredFamily]] = [:]
    typealias Template = (declaration: StructDeclSyntax, header: Gate.ModelHeader, receivers: [Int: String])
    /// Lookup uses the declaring module. Resolve payloads in the enclosing specialization.
    var templates: [String: Template] = [:]
    /// The models already read, by type name, as a refinement names them.
    var targets: [String: Model] = [:]

    init(file: String, shared: [EnumDeclSyntax] = [], sharedStructs: [StructDeclSyntax] = []) {
        self.file = file
        self.shared = shared
        self.sharedStructs = sharedStructs
    }

    /// The model to export, and the same model as another model holds it.
    struct Read {
        let model: Model
        let member: Member
        let claimIndices: [Int: Int]
        var effects: OperationEffects?
    }

    mutating func read(_ declaration: StructDeclSyntax, header: Gate.ModelHeader) -> Read? {
        let name = header.name
        resolvedProcesses = []
        resolvedStorage = false
        unloadableRoles = []
        resolvedSites = []
        procedureNames = []
        stepResults = [:]
        implicitSteps = [:]
        serviceSteps = [:]
        linkedCalls = [:]
        var expressions = ExprReader(file: file, modelName: declaration.name.text, declarationFiles: declarationFiles)
        // A refusal for the requests themselves comes from the model's header.
        // Carried child queries already belong to their own declarations.
        // Generate cases for this declaration's selections only.
        var importedModules = Set<String>()
        var sharedValues = Set<String>()
        // The attached declaration sees nested targets. A sibling projection
        // needs the target's checked fields and process plan in the module read.
        var usesSibling = header.refinements.values.contains { projection in
            !declaration.memberBlock.members.contains { member in
                member.decl.as(StructDeclSyntax.self)?.name.text == projection.target
            }
        }
        needsTargetBody = false
        let libraries = LibraryReader(shared).used(by: declaration, holder: header.isSystem, targetBody: &needsTargetBody)
        if declarationOnly && usesSibling { needsTargetBody = true }
        defer {
            usedModules = importedModules
            usedSharedValues = sharedValues
            usesTargetDeclarations = needsTargetBody || usesSibling || !importedModules.isEmpty
        }
        var queriedTurns = Set<Int>()
        expressions.recordTurnSelection = { queriedTurns.insert($0) }
        expressions.requests = (try? Gate.inPlaceRequests(in: declaration)) ?? [:]
        for parameter in header.keyParameters { expressions.aliases[parameter] = .key(parameter) }
        for parameter in header.valueParameters {
            guard let actual = boundValues[parameter] else {
                refusals.append(expressions.refuse(declaration.name, "Supply the concrete stored type for '\(parameter)'."))
                return nil
            }
            expressions.aliases[parameter] = actual
        }
        // A consumer names the actor's public input and the bound holder's
        // nested values through the specialization it actually holds.
        for role in members.keys.sorted() {
            guard let child = members[role] else { continue }
            for (qualified, value) in child.boundSurface {
                if let old = expressions.aliases[qualified], old != value {
                    refusals.append(expressions.refuse(declaration.name, "Ambiguous nested type '\(qualified)'."))
                    return nil
                }
                expressions.aliases[qualified] = value
            }
        }

        var payloadMembers: [PayloadBinding: Member] = [:]
        let stored = Set(header.projections(in: declaration, includingPayloads: true))
        for parameter in header.modelParameters {
            let input = parameter + ".Input", reply = parameter + ".Reply", output = parameter + ".Output"
            guard let member = members[parameter] else {
                refusals.append(expressions.refuse(declaration.name, "Supply the concrete receiver for '\(parameter)'."))
                return nil
            }
            if stored.contains(parameter + ".StepInput") || stored.contains(parameter + ".StepReply") {
                if member.requests.cases.isEmpty {
                    refusals.append(expressions.refuse(declaration.name, "The receiver has no public actions."))
                    return nil
                }
                if let issue = member.stepValueIssue {
                    refusals.append(expressions.refuse(declaration.name, issue))
                    return nil
                }
            }
            if stored.contains(parameter + ".StepInput") {
                // A holder hashes StepInput through its own action. Only a leaf
                // with separate process cases needs a new request identity.
                let needsHash = member.ownedRoles.isEmpty && member.authored != member.model.actions.count
                receiverValues[parameter, default: []].append(.init(
                    role: "StepInput", shape: member.requests, needsHash: needsHash))
            }
            if stored.contains(parameter + ".StepReply") {
                receiverValues[parameter, default: []].append(.init(role: "StepReply", shape: member.replies, needsHash: true))
            }
            expressions.receivers[parameter] = member
            expressions.aliases[input] = .enumeration(member.requests)
            expressions.aliases[reply] = .enumeration(member.replies)
            if let field = member.outputs, case .array(let event) = member.model.fields[field.index].type {
                expressions.aliases[output] = event
                if stored.contains(output), case .enumeration(let events) = event {
                    receiverValues[parameter, default: []].append(.init(role: events.name, shape: events, needsHash: false))
                }
            } else if stored.contains(output) {
                refusals.append(expressions.refuse(declaration.name, "This receiver has no storable output cases."))
                return nil
            }
        }
        // A struct may contain an enum and an enum may carry a struct declared later.
        let nested = declaration.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        let ownStructs = declaration.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .filter { Gate.modelAttribute(in: $0) == nil }
        expressions.nestedRecords = Set(ownStructs.map(\.name.text))
        let aliases = declaration.memberBlock.members.compactMap { $0.decl.as(TypeAliasDeclSyntax.self) }
        // A model's own type hides a shared one of the same name, as it does in Swift.
        let ownNames = Set(nested.map(\.name.text) + ownStructs.map(\.name.text) + aliases.map { Name.unescaped($0.name.text) })
        let enums = shared.filter { !$0.attributes.has(Vocabulary.library) && !ownNames.contains($0.name.text) } + nested
        let sharedStructs = sharedStructs.filter { !ownNames.contains($0.name.text) }
        let local = enums.map(\.name.text) + (sharedStructs + ownStructs).map(\.name.text) + aliases.map { Name.unescaped($0.name.text) }
        let sources = SharedTypes.install(imports, hiding: Set(local), in: &expressions)
        let siblings = Set(shared.filter { $0.attributes.has(Vocabulary.shared) }.map(\.name.text)
            + sharedStructs.filter { $0.attributes.has(Vocabulary.shared) }.map(\.name.text)).subtracting(ownNames)
        if !sources.isEmpty || !siblings.isEmpty {
            expressions.recordType = { name in
                if let module = sources[name] {
                    importedModules.insert(module)
                } else if siblings.contains(name) {
                    usesSibling = true
                } else {
                    return
                }
                sharedValues.insert(Name.unescaped(name))
            }
        }
        // Both Void and SwiftTLA.Progress<Void> name control results with no stored payload.
        // Leave them out of the state type environment. The step reader binds each use.
        let valueAliases = aliases.filter { alias in
            guard alias.genericParameterClause == nil,
                  let result = try? Gate.StepResult.signature(of: alias.initializer.value, in: declaration) else { return true }
            return result.kind != .unit && !(result.kind == .progressUnit && result.qualified)
        }
        let declarations = enums.map(DeclSyntax.init) + (sharedStructs + ownStructs).map(DeclSyntax.init) + valueAliases.map(DeclSyntax.init)
        let own = Set(nested.map(\.id) + ownStructs.map(\.id) + aliases.map(\.id))
        let problems = expressions.readTypes(declarations, recording: own)
        for node in declarations where own.contains(node.id) {
            if let problem = problems[node.id] { refusals.append(problem) }
        }
        let types = TypeReader(expressions: expressions)
        // A library function is declared outside the model, so it never sees the model's own types.
        let libraryTypes = TypeReader(expressions: expressions.hidingTypes(ownNames))
        var statements = StmtReader(expressions: expressions)
        var scope = Scope()
        scope.libraryTypes = Set((shared + LibraryReader.standard).filter { $0.attributes.has(Vocabulary.library) }.map(\.name.text))
        var constants: [Model.Constant] = []
        var fields: [Model.Field] = []
        var settings: [Model.Setting] = []
        var directSettings: [(name: String, type: TypeSyntax)] = []
        let initialization: Gate.Initialization
        do { initialization = try header.initialization(in: declaration) } catch {
            refusals.append(expressions.refuse(error.source, error.message))
            return nil
        }
        // A property and how it starts; `nil` until its default or `init` says.
        struct Slot {
            let name: Name
            var type: ModelType
            var start: Model.Start?
            let at: SourceSpan, node: VariableDeclSyntax
            var storage = Model.Field.Storage.state
        }
        var slots: [Slot] = []
        var claims: [Model.Claim] = []
        var claimIndices: [Int: Int] = [:]
        var checks: [SyntaxIdentifier: Gate.CheckingDeclaration] = [:]
        var projections: [SyntaxIdentifier: Gate.RefinementDeclaration] = [:]
        typealias Constructor = (type: String, settings: [[String]: LabeledExprSyntax])
        struct Declared {
            let name: String, field: FieldID, member: Member, node: VariableDeclSyntax
            var widths: Gate.LinkWidths?
            var queues: Held.Queues?
            /// Copies of the member keyed by `MemberID`, rather than one member.
            var copies = false
            var constructor: Constructor?
        }
        var owned: [Declared] = []
        var requirements: [String: String] = [:]
        var bindings: [String: [String: String]] = [:]
        /// One immutable binding map for a constructed member role. A copy's
        /// runtime ID does not change the service referenced by its constructor.
        func bind(_ made: FunctionCallExprSyntax, of member: Member, role: String) throws(Refusal)
            -> (links: [String: String], settings: [[String]: LabeledExprSyntax]) {
            var arguments: [[String]: LabeledExprSyntax] = [:]
            var resolved: [String: String] = [:]
            var supplied: Set<String> = []
            for argument in made.arguments {
                guard let label = argument.label?.text, supplied.insert(label).inserted else {
                    throw expressions.refuse(argument, "Give each constructor argument its declared label once.")
                }
                if let child = member.suppliedRoles[label] {
                    try child.bind(argument, at: [label], in: expressions, to: &arguments)
                    continue
                }
                if member.model.settings.indices.contains(where: {
                    member.settingPaths[$0] == nil && member.model.settings[$0].name.swift == label
                }) {
                    arguments[[label]] = argument
                    continue
                }
                guard let link = Gate.LinkedBinding(argument), let expected = member.requirements[link.label],
                      resolved[link.label] == nil, link.target != role, header.members.linkedNames.contains(link.target),
                      declaration.memberBlock.members.contains(where: {
                          guard let property = $0.decl.as(VariableDeclSyntax.self)?.bindings.first,
                                property.pattern.trimmedDescription == link.target else { return false }
                          let actual = property.typeAnnotation?.type.trimmedDescription
                              ?? property.initializer?.value.as(FunctionCallExprSyntax.self)?.calledExpression.trimmedDescription
                          return actual == expected
                      }) else {
                    throw expressions.refuse(argument, "Bind a required link to a projected @Linked role of the requested type.")
                }
                resolved[link.label] = "$" + link.target
            }
            guard resolved.count == member.requirements.count else {
                throw expressions.refuse(made, "Supply every required @Linked argument of '\(member.model.name.swift)'.")
            }
            return (resolved, arguments)
        }

        // Stored properties first, so a body can name a property declared below it.
        var computed: [VariableDeclSyntax] = []
        var functions: [FunctionDeclSyntax] = []
        var handlers: [(String, Gate.OutputHandler.Bound)] = []
        for (index, member) in declaration.memberBlock.members.enumerated() {
            checks[member.decl.id] = header.checks[index]
            projections[member.decl.id] = header.refinements[index]
            do throws(Refusal) {
                if let variable = member.decl.as(VariableDeclSyntax.self) {
                    guard variable.bindings.count == 1, let binding = variable.bindings.first,
                        let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                    else { throw expressions.refuse(variable, "Declare one property per line, with a plain name.") }
                    if Gate.ServiceProperty(variable) != nil { continue }
                    if binding.accessorBlock != nil {
                        computed.append(variable)
                        continue
                    }
                    let at = expressions.span(variable)
                    if let role = header.memberRoles[index] {
                        let member: Member
                        let key: ModelType?
                        var constructor: Constructor?
                        if let copy = header.copyType(of: name) {
                            guard let held = copy.as(IdentifierTypeSyntax.self), held.genericArgumentClause == nil else {
                                throw expressions.refuse(copy, "Name the model held by these copies.")
                            }
                            guard let found = members[held.name.text] else {
                                throw expressions.refuse(held, "'\(held.name.text)' is not a model the gate accepted.")
                            }
                            member = found
                            key = .identifier(held.name.text)
                            guard found.model.settings.isEmpty else {
                                throw expressions.refuse(variable, "Configured copies require their settings at each insertion.")
                            }
                            if !found.requirements.isEmpty {
                                let writes = Gate.copyWrites(in: declaration, copies: name, of: held.name.text)
                                if let indirect = writes.indirect {
                                    throw expressions.refuse(indirect, Gate.inPlaceCopies(name, of: held.name.text))
                                }
                                let constructors = writes.constructors
                                guard let first = constructors.first else {
                                    throw expressions.refuse(variable, "Insert copies with each of their required @Linked arguments.")
                                }
                                let routes = try bind(first, of: found, role: name).links
                                for made in constructors.dropFirst() {
                                    guard try bind(made, of: found, role: name).links == routes else {
                                        throw expressions.refuse(made, "Every copy of `\(name)` uses the same service bindings.")
                                    }
                                }
                                bindings[name] = routes
                            }
                        } else if initialization.initializer == nil, let supplied = header.suppliedType(at: index) {
                            let parameter = Name.unescaped(supplied.name.text)
                            if let clause = supplied.genericArgumentClause {
                                member = try payloadMember(parameter, clause: clause, in: expressions, cache: &payloadMembers)
                            } else {
                                guard let concrete = members[parameter], concrete.requirements.isEmpty else {
                                    throw expressions.refuse(variable, "Supply a concrete model with no required links for '\(parameter)'.")
                                }
                                member = concrete
                            }
                            key = nil
                            bindings[name] = [:]
                        } else {
                            let assigned = initialization.members[Name.unescaped(name)]
                            guard binding.initializer == nil || assigned == nil else {
                                throw expressions.refuse(variable, .memberBuiltTwice)
                            }
                            let source = binding.initializer?.value ?? assigned.map(ExprSyntax.init)
                            if source == nil, role.isLinked, let type = binding.typeAnnotation?.type.trimmedDescription {
                                guard role.bound == nil, members[type] != nil else {
                                    throw expressions.refuse(variable, "A required link names a linked model. Set capacity on its owner.")
                                }
                                requirements[name] = type
                                continue
                            }
                            guard let made = source?.as(FunctionCallExprSyntax.self),
                                made.trailingClosure == nil, let type = made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
                            else { throw expressions.refuse(variable, "A member starts here as `Model()`.") }
                            guard let found = members[type] else {
                                throw expressions.refuse(made, "`\(type)` is not a `@TLAModel` the gate accepted, so it cannot be a member.")
                            }
                            let bound = try bind(made, of: found, role: name)
                            bindings[name] = bound.links
                            constructor = (type, bound.settings)
                            member = found
                            key = nil
                        }
                        // Installed links appear in the holder's generated Actions and Services.
                        // A required link instead belongs to the installing model.
                        if role.isLinked, let type = constructor?.type ?? header.copyType(of: name)?.trimmedDescription,
                           lessVisibleTypes.contains(type) {
                            refusals.append(expressions.refuse(binding.pattern,
                                "The @Linked model `\(type)` must be at least as visible as its holder `\(declaration.name.text)`."))
                        }
                        let door = role.isLinked ? "$" + name : name
                        // An owned member's field holds the hidden storage of its parts; a linked member's is its door.
                        let storage: Model.Field.Storage = role.isLinked ? .linked
                            : .owned(member.model.fields.enumerated().compactMap { index, part in
                                member.positions[index] == nil ? nil : part.storage
                            })
                        let stored = key.map { ModelType.dictionary($0, .record(member.record)) } ?? .record(member.record)
                        var empty: Model.Start?
                        if let key {
                            do { empty = .value(try .dictionaryLiteral([], key: key, value: .record(member.record), at: at)) } catch {
                                throw expressions.refuse(variable, error.description)
                            }
                        }
                        slots.append(Slot(name: Name(door, tla: role.isLinked ? name : nil), type: stored, start: empty, at: at,
                            node: variable, storage: storage))
                        scope.declare(field: door, stored, storage: storage)
                        let field = FieldID(slots.count - 1)
                        guard role.isLinked else {
                            owned.append(.init(name: name, field: field, member: member, node: variable, queues: nil,
                                copies: key != nil, constructor: constructor))
                            continue
                        }
                        // A linked member takes each message through its own machine, which tries a holder-sent value
                        // against values it does not have. Until that delivery carries the value as sent, refuse it.
                        if let sent = member.model.actions.first(where: { $0.parameters.contains { $0.domain == .sentByHolder } }),
                           let parameter = sent.parameters.first(where: { $0.domain == .sentByHolder }) {
                            throw expressions.refuse(variable, "`\(member.model.name.swift)` is linked, so `\(sent.name.swift)` "
                                + "needs the values of `\(parameter.name.swift)`: give them with `@In(...)`, or hold it `@Owned`.")
                        }
                        owned.append(.init(name: door, field: field, member: member, node: variable, widths: role.bound ?? .init(),
                            copies: key != nil, constructor: constructor))
                        continue
                    }
                    var declared: ModelType?
                    if let annotation = binding.typeAnnotation { declared = try types.read(annotation.type) }
                    // A bad spelling is refused here, and the property still declares its name for the code that reads it.
                    let label: Name
                    do { label = try ModelReader.propertyName(name, variable.attributes, expressions) } catch {
                        refusals.append(error)
                        label = Name(name)
                    }
                    switch Gate.Storage(variable, binding) {
                    case nil:
                        throw expressions.refuse(variable, "A static property is a constant: `static let name = value`.")
                    case .state:
                        // A property wrapper stores something other than the value the model reads and writes.
                        if let mark = variable.attributes.unknown(besides: [Vocabulary.rename]).first {
                            if attributeName(mark) == Vocabulary.domain {
                                throw expressions.refuse(mark, "`@In` gives the values of a configuration `let` or a parameter. "
                                    + "A state `var` starts at its value, or at each of `#anyOf(values)`.")
                            }
                            throw expressions.refuse(mark, "`@\(mark.attributeName.trimmedDescription)` is not in the subset on a state property.")
                        }
                    case .constant(let value):
                        let read = try expressions.read(value, &scope, expecting: declared)
                        constants.append(.init(name: label, value: read, span: at))
                        scope.declare(constant: name, read.type)
                        continue
                    case .setting:
                        guard let declared, let syntax = binding.typeAnnotation?.type else {
                            throw expressions.refuse(variable, "Write the type: `let \(name): Type`.")
                        }
                        var given: Expr?
                        if let text = values[name] {
                            // A bad value is reported and the setting stays, so nothing else is refused for it.
                            let parsed = Gate.parse(text)
                            let folded = OperatorTable.standardOperators.foldAll(parsed) { _ in }.as(SourceFileSyntax.self) ?? parsed
                            var empty = Scope()
                            if folded.statements.count == 1, let value = folded.statements.first?.item.as(ExprSyntax.self),
                                let read = try? expressions.read(value, &empty, expecting: declared), read.type == declared {
                                given = read
                            } else {
                                refusals.append(expressions.refuse(variable, "The value given for `\(name)` (\(text)) is not \(declared)."))
                            }
                        }
                        var domain: Expr?
                        if let mark = variable.attributes.attribute(Vocabulary.domain) {
                            let values = try expressions.declaredDomain(mark, of: name, type: declared, scope: &scope)
                            guard values.readFields.isEmpty, values.calledHelpers.isEmpty, values.queriedActions.isEmpty else {
                                throw expressions.refuse(mark, "A setting's domain reads only constants and earlier settings.")
                            }
                            domain = values
                        }
                        directSettings.append((label.unescapedSwift, syntax))
                        settings.append(.init(name: label, type: declared, value: given, span: at, domain: domain))
                        scope.declare(setting: name, declared)
                        continue
                    }
                    var start: Model.Start?
                    let type: ModelType
                    if let value = binding.initializer?.value {
                        if let macro = value.as(MacroExpansionExprSyntax.self), macro.macroName.text == Vocabulary.anyOf {
                            guard macro.arguments.count == 1, let only = macro.arguments.first else {
                                throw expressions.refuse(macro, "Write `#anyOf(collection)`.")
                            }
                            let choices = try expressions.initialChoices(only.expression, &scope, element: declared)
                            guard let element = choices.type.element else { throw expressions.refuse(only, "`#anyOf` takes a collection.") }
                            if let declared, element != declared {
                                throw expressions.refuse(only, "`\(name)` is \(declared), not a member of \(choices.type).")
                            }
                            start = .anyOf(choices)
                            type = declared ?? element
                        } else {
                            let read = try expressions.read(value, &scope, expecting: declared)
                            if let declared, read.type != declared {
                                throw expressions.refuse(value, "`\(name)` is \(declared), not \(read.type).")
                            }
                            start = .value(read)
                            type = declared ?? read.type
                        }
                    } else if let declared, case .optional(let wrapped) = declared {
                        // `var x: T?` starts as `nil`, as in Swift.
                        do { start = .value(try Expr.none(wrapped, at: at)) } catch {
                            throw expressions.refuse(variable, error.description)
                        }
                        type = declared
                    } else if let declared {
                        // `init` gives it.
                        type = declared
                    } else {
                        throw expressions.refuse(variable, "Give the property its starting value here, or its type here and its value in `init`.")
                    }
                    slots.append(Slot(name: label, type: type, start: start, at: at, node: variable))
                    scope.declare(field: name, type)
                } else if let function = member.decl.as(FunctionDeclSyntax.self) {
                    if let handler = header.outputHandlers[index] {
                        guard let method = handler.bind(function) else {
                            throw expressions.refuse(function, "An output handler needs an output and a body.")
                        }
                        handlers.append((handler.role, method))
                    } else {
                        functions.append(function)
                    }
                } else if member.decl.is(InitializerDeclSyntax.self) {
                    continue
                } else if member.decl.is(EnumDeclSyntax.self) || member.decl.is(StructDeclSyntax.self) || member.decl.is(TypeAliasDeclSyntax.self) {
                    continue
                } else if let declared = member.decl.as(ProtocolDeclSyntax.self),
                          Gate.ServiceProperty.all(in: declaration).contains(where: { $0.requirement == declared.name.text }) {
                    // What a `@Service` property can be asked: its calls become steps of the process.
                    continue
                } else {
                    throw expressions.refuse(member.decl, "This kind of member is not accepted by the new reader yet.")
                }
            } catch { refusals.append(error) }
        }

        // A binding contributes one physical destination and as many
        // continuations as the caller actually waits at. Keep source order
        // within one requirement, even when two requirements alias.
        var transfers: [LinkedWire.Binding] = []
        var recipients: [String: [LinkedCalls.Route]] = [:]
        for member in owned {
            let role = String(member.name.drop(while: { $0 == "$" }))
            guard let arguments = bindings[role], !arguments.isEmpty else { continue }
            let demands = Set(member.member.pendingCalls.map(\.service))
            for (label, target) in arguments.sorted(by: { $0.key < $1.key }) {
                transfers.append(.init(caller: member.name, requirement: label, target: target,
                    use: demands.contains(label) ? .awaited : .oneWay))
            }
            for invocation in member.member.pendingCalls {
                guard let target = arguments[invocation.service] else { continue }
                let copy = member.copies ? ModelType.identifier(member.member.model.name.swift) : invocation.copyType
                recipients[target, default: []].append(.init(path: [role] + invocation.path, process: invocation.process,
                    site: invocation.site, copy: copy, family: invocation.family?.type))
            }
        }
        // A service's directed addresses come from the already checked processes
        // that bind one of its requirements here. The holder's own process has
        // one address shape; its exact site is recorded when the plan is read.
        do throws(Refusal) {
            let ownRoutes = try header.processes.map { process throws(Refusal) in
                let family = try process.function.signature.parameterClause.parameters.first.map { parameter throws(Refusal) in
                    try types.read(parameter.type)
                }
                return LinkedCalls.Route(path: [], process: process.function.name.text, site: nil, copy: nil, family: family)
            }
            for index in owned.indices {
                guard let widths = owned[index].widths else { continue }
                let routes = ownRoutes + (recipients[owned[index].name] ?? [])
                let delivery = LinkedDelivery(member: owned[index].member, address: LinkedCalls.address(routes))
                owned[index].queues = Held.Queues(widths: widths, delivery: delivery)
            }
        } catch { refusals.append(error) }

        var steps: [Gate.ActionHeader] = []
        /// `@In` parameters: each with the values it can take. Leaves them in scope. An action's parameter without
        /// `@In` takes what the model's holder sends: inside a holder only the holder calls the action.
        func domains(_ inputs: [Gate.InputParameter], holderSends: Bool = false) throws(Refusal) -> [Model.Parameter] {
            var parameters: [Model.Parameter] = []
            scope.parameters = []
            for input in inputs {
                let parameter = input.syntax
                let name = input.name
                let type = try types.read(input.type)
                let domain: Model.Domain
                if let mark = input.mark {
                    let members = try expressions.declaredDomain(mark, of: name, type: type, scope: &scope)
                    domain = .members(members)
                } else if type == .bool {
                    domain = .wholeType
                } else if case .identifier = type {
                    // Every id of the check's pool.
                    domain = .wholeType
                } else if case .enumeration(let declared) = type, expressions.enums[declared.name]?.isCaseIterable == true {
                    domain = .wholeType
                } else if holderSends {
                    domain = .sentByHolder
                } else {
                    throw expressions.refuse(parameter, Gate.missingDomain(name))
                }
                parameters.append(.init(name: Name(name), type: type, domain: domain, span: expressions.span(parameter)))
                scope.parameters.append((name, type))
            }
            return parameters
        }
        var temporals: [Model.Temporal] = []
        var memberOffers: [Model.Action] = []
        var refinements: [Model.Refinement] = []
        /// `@Refinement var name: Target { Target(setting: value, ..., field: value, ...) }`.
        var helpers: [Model.Helper?] = []
        func readsOnlyValues(_ expression: Expr, allowingFields: Bool = false) -> Bool {
            var pending = [expression], seen: Set<Int> = []
            while let next = pending.popLast() {
                guard allowingFields || next.readFields.isEmpty, !next.asksEnabledness else { return false }
                for index in next.calledHelpers where seen.insert(index).inserted {
                    guard helpers.indices.contains(index), let helper = helpers[index] else { return false }
                    pending.append(helper.value)
                }
            }
            return true
        }

        func refinement(_ binding: Gate.RefinementDeclaration.Binding) throws(Refusal) -> Model.Refinement {
            let variable = binding.variable
            let projection = binding.declaration
            let type = projection.target
            let call = binding.call
            guard let annotation = variable.bindings.first?.typeAnnotation?.type else {
                throw expressions.refuse(variable, "A refinement needs its target type.")
            }
            guard let target = targets[type] else {
                throw expressions.refuse(
                    annotation, "`\(type)` is not a `@TLAModel` of this module that the gate accepted, so nothing can refine it.")
            }
            // An explicit position maps different step labels. Otherwise carry the
            // position and the rest of the generated state by identity.
            let positions = Set(target.processes.filter { $0.path.isEmpty }.map(\.position.index))
            var parts = target.settings.enumerated().map { index, setting in
                (name: setting.name.swift, type: setting.type, span: setting.span, slot: index)
            }
            var position: (name: String, type: ModelType, span: SourceSpan, slot: Int)?
            var values: [Int: Expr] = [:]
            if positions.count > 1, projection.fields.last?.label == "position" {
                throw expressions.refuse(annotation, "`\(target.name.swift)` has several processes, so one `position:` "
                    + "can't map them. Map the positions by identity: give the simpler model the same processes.")
            }
            for (index, field) in target.fields.enumerated() {
                let name = field.name.swift
                let slot = target.settings.count + index
                if positions.contains(index), projection.fields.last?.label == "position" {
                    position = (name, field.type, field.span, slot)
                } else if positions.contains(index) || [.effects, .carried, .queue].contains(field.storage) {
                    guard let source = scope.member(name, at: expressions.span(annotation)), source.type == field.type else {
                        throw expressions.refuse(annotation, "The simpler model needs matching generated state for `\(name)`.")
                    }
                    values[slot] = source
                } else {
                    parts.append((String(name.drop(while: { $0 == "$" })), field.type, field.span, slot))
                }
            }
            parts.sort { $0.span.utf8.lowerBound < $1.span.utf8.lowerBound }
            if let position { parts.append(position) }
            let expected = parts.map { "\($0.name):" }.joined()
            guard projection.fields.map(\.label) == parts.map({ Name.unescaped($0.name) }) else {
                throw expressions.refuse(
                    call, "Give every setting and state property of `\(type)`, by name, in the order declared: `\(type)(\(expected))`.")
            }
            scope.parameters = []
            var mapping = expressions
            mapping.selectedActions = steps
            for ((argument, field), part) in zip(zip(call.arguments, projection.fields), parts) {
                let read: Expr
                let projecting = field.projected
                guard let input = field.value(in: argument) else {
                    throw expressions.refuse(argument, "Give `formalProjection` one field value.")
                }
                if position?.slot == part.slot {
                    read = try expressions.mappedPositions(argument.expression, labels: projecting ? input : nil, to: part.type, scope: &scope)
                } else if members[type]?.ownedRoles.contains(part.name) == true {
                    guard let source = field.member,
                        let held = owned.first(where: { $0.name == source && $0.queues == nil }),
                        let (_, type) = scope.field(source) else {
                        throw expressions.refuse(argument, "Map `\(part.name)` to one owned member, so its process and state stay together.")
                    }
                    read = .field(held.field, type, at: expressions.span(argument.expression))
                } else if part.slot >= target.settings.count, target.fields[part.slot - target.settings.count].storage == .linked {
                    let door = "$" + part.name
                    guard field.member == door,
                        let linked = scope.member(door, at: expressions.span(argument.expression)) else {
                        throw expressions.refuse(argument, "Map a linked member with its own door and queues. Write `\(part.name): \(door)`.")
                    }
                    read = linked
                } else {
                    read = try mapping.read(input, &scope, expecting: projecting ? nil : part.type)
                }
                guard read.type == part.type || (projecting && read.type.canProject(to: part.type)) else {
                    throw expressions.refuse(argument.expression, "`\(part.name)` is \(part.type), not \(read.type).")
                }
                if part.slot < target.settings.count && !readsOnlyValues(read) {
                    throw expressions.refuse(argument.expression, "A setting of the simpler model must stay fixed throughout the run.")
                }
                values[part.slot] = read
            }
            let ordered = values.keys.sorted().compactMap { values[$0] }
            return .init(name: projection.name, target: target, settings: Array(ordered.prefix(target.settings.count)),
                fields: Array(ordered.dropFirst(target.settings.count)), behavior: projection.behavior,
                mapsPosition: position != nil, span: expressions.span(variable))
        }
        // Helpers: what each one takes and gives first, so their bodies can call each other.
        var pending: [(index: Int, body: CodeBlockItemListSyntax, node: Syntax, tla: String?)] = []
        func declare(
            _ name: String, _ labels: [String?]?, _ parameters: [(name: String, type: ModelType)], _ result: ModelType,
            _ body: CodeBlockItemListSyntax, _ node: some SyntaxProtocol, _ marks: AttributeListSyntax
        ) throws(Refusal) {
            let types = parameters.map(\.type)
            let property = scope.member(name, at: expressions.span(node)) != nil
            let functions = scope.functions(name)
            guard !(property && labels == nil), !functions.contains(where: { $0.1.labels == labels && $0.1.types == types }) else {
                throw expressions.refuse(node, "`\(name)` is declared twice with the same argument labels and types.")
            }
            var tla: String?
            if let check = checks[node.id] {
                tla = check.name.tla
            } else {
                tla = try ModelReader.rename(marks, expressions)
            }
            if tla == nil, property || !functions.isEmpty {
                let base = name.split(separator: ".").joined(separator: "_")
                tla = base + "_function" + (functions.isEmpty ? "" : String(functions.count + 1))
            }
            scope.declare(helper: .init(name: name, labels: labels, types: types, result: result))
            pending.append((helpers.count, body, Syntax(node), tla))
            helpers.append(nil)
        }
        // Each member: its helpers and claims carried in, and its starting state.
        let staticReads = Self.typeMemberReads(in: declaration)
        var holding = Holding()
        let settingFields = Set(settings.map { $0.name.unescapedSwift })
        var memberSettings: [Gate.MemberSettings] = []
        var suppliedPaths: [Int: [String]] = [:]
        var suppliedRoles: [String: Member.SuppliedRole] = [:]
        holding.modelRoles = Set(header.members.targets.compactMap { $0.value.receiver == nil ? nil : $0.key })
        holding.requiredLinks = requirements.compactMapValues { members[$0] }
        var refusedMember = false
        for declared in owned {
            let (name, field, member, node, queues) = (declared.name, declared.field, declared.member, declared.node, declared.queues)
            do throws(Refusal) {
                var held = Held(name: name, field: field, member: member, helperBase: helpers.count, queues: queues)
                held.bindings = bindings[String(name.drop(while: { $0 == "$" }))] ?? [:]
                if declared.copies, let fixed = member.model.claims.first(where: { $0.role == .assumption }) {
                    throw expressions.refuse(node, "The @Assumption `\(fixed.name.swift)` of `\(name)` needs one fixed "
                        + "member at startup. A dictionary of copies can be empty, so it cannot supply that receiver.")
                }
                if declared.copies {
                    // What the member's code reads as its own state is the copy under this id, for each id the
                    // dictionary holds.
                    held.copies = scope.block { (inner: inout Scope) in
                        let type = ModelType.identifier(member.model.name.swift)
                        return Held.Copies(key: inner.bind("id", type, at: expressions.span(node)), type: type)
                    }
                }
                let name = queues == nil ? name : String(name.dropFirst())
                let at = expressions.span(node)
                // `Member.name`: the member type's own `static let`, when its value stands alone and this model
                // writes it.
                for constant in member.model.constants where constant.value.standsAlone {
                    let label = "\(member.model.name.swift).\(constant.name.swift)"
                    guard staticReads.contains(label), scope.member(label, at: at) == nil else { continue }
                    let tla = "\(member.model.name.tla ?? member.model.name.swift)_\(constant.name.tla ?? constant.name.swift)"
                    constants.append(.init(name: Name(label, tla: tla), value: constant.value, span: constant.span))
                    scope.declare(constant: label, constant.type)
                }
                if declared.constructor == nil, !declared.copies, queues == nil, !header.modelParameters.isEmpty {
                    suppliedRoles[name] = Member.SuppliedRole(member)
                }
                // A supplied role can have an empty configuration. Its constructor
                // still needs the checked projection, which in that case returns .init().
                if !member.model.settings.isEmpty || !member.suppliedRoles.isEmpty {
                    var projection = declared.constructor.flatMap { call -> Gate.MemberSettings? in
                        guard !member.suppliedRoles.isEmpty || call.settings.values.contains(where: {
                            Gate.ConfigurationValue($0.expression).needsProjection
                        }) else { return nil }
                        return .init(role: name, type: call.type, fields: settingFields)
                    }
                    for (index, setting) in member.model.settings.enumerated() {
                        let address = member.settingPaths[index] ?? [setting.name.swift]
                        let label = Name("\(name).\(setting.name.swift)", tla: "\(name)_\(setting.name.tla ?? setting.name.swift)")
                        guard let made = declared.constructor else {
                            // A supplied value brings its settings with it. Keep separate constants for distinct roles.
                            guard !declared.copies, queues == nil, !header.modelParameters.isEmpty else {
                                throw expressions.refuse(node, "Construct the configured model with each of its settings.")
                            }
                            let id = SettingID(settings.count)
                            suppliedPaths[id.index] = [name] + address
                            settings.append(.init(name: label, type: setting.type, value: nil, span: at))
                            scope.declare(setting: label.swift, setting.type)
                            held.settings.append(.setting(id, setting.type, at: at))
                            continue
                        }
                        guard let argument = made.settings[address] else {
                            throw expressions.refuse(node, .memberSetting(setting.name.swift))
                        }
                        let value = try expressions.read(argument.expression, &scope, expecting: setting.type)
                        guard value.type == setting.type, readsOnlyValues(value) else {
                            throw expressions.refuse(argument, "A member's setting is a fixed \(setting.type) value.")
                        }
                        projection?.leaves.append((address, Gate.boundValue(argument.expression,
                            fields: settingFields, reading: "_configuration")))
                        // Give the constructor's fixed expression one checked definition.
                        let id = ConstantID(constants.count)
                        constants.append(.init(name: label, value: value, span: value.span))
                        scope.declare(constant: label.swift, value.type)
                        held.settings.append(.constant(id, value.type, at: value.span))
                    }
                    if let projection { memberSettings.append(projection) }
                    for (index, setting) in member.model.settings.enumerated() {
                        guard let domain = setting.domain else { continue }
                        let allowed = held.carried(domain, &scope)
                        let condition = try built(at) { () throws(Expr.Malformed) in
                            try Expr.apply(.setContains, [allowed, held.settings[index]], at: at)
                        }
                        let label = Name("\(name).\(setting.name.swift).domain", tla: "\(name)_\(setting.name.tla ?? setting.name.swift)_domain")
                        claims.append(.init(name: label, role: .assumption, condition: condition, span: at))
                    }
                }
                // Only observation bindings move into a holder. A query
                // reached by an operation would also affect its admission.
                let queries = Model.helperQueries(member.model.helpers)
                guard Model.actionQueries(member.model.actions, queries: queries).allSatisfy(\.isEmpty),
                      member.model.claims.allSatisfy({ claim in
                          claim.role == .invariant || claim.role == .reachable
                              || (claim.condition.queriedActions.isEmpty && claim.condition.calledHelpers.allSatisfy { queries[$0].isEmpty })
                      }) else {
                    throw expressions.refuse(node, "A member that queries its own actions cannot move those queries into a holder.")
                }
                try held.bindOffers(into: &memberOffers, using: statements, &scope)
                let outputs = member.outputs.map(\.index)
                for (index, helper) in member.model.helpers.enumerated() {
                    guard !declared.copies else { throw expressions.refuse(node, "A member with helpers is not exported in copies yet.") }
                    guard outputs.map({ !helper.value.readFields.contains($0) }) ?? true else {
                        throw expressions.refuse(node, "`\(helper.name.swift)` of `\(name)` reads its outputs; that is not exported yet.")
                    }
                    let label = "\(name).\(helper.name.swift)"
                    var labels: [String?]?
                    if queues == nil {
                        switch member.queries[index] {
                        case .function(let arguments): labels = arguments
                        case .property: scope.ownedProperties.insert(HelperID(helpers.count))
                        case nil: break
                        }
                    }
                    scope.declare(helper: .init(name: label, labels: labels, types: helper.parameters.map(\.type), result: helper.value.type))
                    helpers.append(.init(name: Name(label, tla: "\(name)_\(helper.name.tla ?? helper.name.swift)"), parameters: helper.parameters,
                        value: held.carried(helper.value, parameters: helper.parameters, &scope), span: helper.span))
                }
                // Each fixed role owns one start binding. Linked aliases address that
                // same role. A dynamic insertion still requires a single fresh value.
                let start = try held.start(in: &scope, at: at, allowChoices: !declared.copies)
                if declared.copies, case .value(let value) = start {
                    held.copies?.fresh = value
                } else {
                    slots[field.index].start = start
                }
                for (id, claim) in member.model.claims.enumerated() {
                    // A member's own steps are not the holder's: `[][P]_vars` over the holder's variables would fail on
                    // a step that leaves the member as it is.
                    guard claim.role != .step else {
                        throw expressions.refuse(node, "`\(claim.name.swift)` of `\(name)` reads `previous`; a member's check "
                            + "about moves is not exported to TLA+ yet.")
                    }
                    guard outputs.map({ !claim.condition.readFields.contains($0) }) ?? true else {
                        throw expressions.refuse(node, "`\(claim.name.swift)` of `\(name)` reads its outputs; that is not exported yet.")
                    }
                    let transition = claim.role.readsMove
                    var condition = held.carried(claim.condition, next: transition, &scope)
                    if let copies = held.copies {
                        do {
                            let at = claim.span
                            var keys = try Expr.apply(.dictKeys, [held.whole(at: at)], at: at)
                            // A transition compares the same live copy before and after the step.
                            if transition {
                                let after = try Expr.apply(.dictKeys, [held.whole(at: at, next: true)], at: at)
                                keys = try .apply(.setIntersection, [keys, after], at: at)
                            }
                            condition = try .quantified(claim.role == .reachable ? .containsWhere : .allSatisfy,
                                copies.key, over: keys, body: condition, at: at)
                        } catch { throw expressions.refuse(node, error.description) }
                    }
                    claims.append(.init(name: Name("\(name).\(claim.name.swift)", tla: "\(name)_\(claim.name.tla ?? claim.name.swift)",
                        displayLabel: claim.name.displayLabel), role: claim.role, condition: condition, span: claim.span,
                        origin: .member(field: field, owner: member.model.name, claim: id, origin: claim.origin)))
                }
                // A member's claim about runs is a claim about the holder's runs, which take the member's steps with the holder's.
                for temporal in member.model.temporals {
                    guard !declared.copies else {
                        throw expressions.refuse(node, "`\(temporal.name.swift)` of `\(name)` is a temporal claim; "
                            + "a temporal claim of copies is not exported to TLA+ yet.")
                    }
                    guard outputs.map({ output in !temporal.shape.conditions.contains { $0.readFields.contains(output) } }) ?? true else {
                        throw expressions.refuse(node, "`\(temporal.name.swift)` of `\(name)` reads its outputs; that is not exported yet.")
                    }
                    let parameters = temporal.parameters.map { Model.Helper.Parameter(name: $0.name, type: $0.type) }
                    func carried(_ shape: Model.Temporal.Shape) throws(Refusal) -> Model.Temporal.Shape {
                        func moved(_ value: Expr) -> Expr { held.carried(value, parameters: parameters, &scope) }
                        switch shape {
                        case .all(let children):
                            var result: [Model.Temporal.Shape] = []
                            for child in children { result.append(try carried(child)) }
                            return .all(result)
                        case .always(let one): return .always(moved(one))
                        case .eventually(let one): return .eventually(moved(one))
                        case .alwaysEventually(let one): return .alwaysEventually(moved(one))
                        case .eventuallyAlways(let one): return .eventuallyAlways(moved(one))
                        case .leadsTo(let from, let to): return .leadsTo(moved(from), moved(to))
                        case .eventuallyIfEver(let from, let to): return .eventuallyIfEver(moved(from), moved(to))
                        case .conditional(let test, let yes, let no): return .conditional(moved(test), then: try carried(yes), else: try carried(no))
                        case .alwaysStep(let selected, let before, let after, let predicate):
                            if let outputs, selected.readFields.contains(outputs) {
                                throw expressions.refuse(node, "\(temporal.name.swift) of \(name) selects outputs consumed by the holder.")
                            }
                            // The two argument slots belong to this particular occurrence.
                            // Allocate both even when the closure ignores one of them.
                            let used = Stmt.locals(in: [.when(predicate, predicate.span)])
                            let names = Held.fresh([before, after] + used, of: member.model, &scope)
                            let move = held.move(parameter: { id, span in
                                .parameter(id, parameters[id.index].type, at: span)
                            }, local: { names[$0]! })
                            return .alwaysStep(on: moved(selected), before: names[before]!, after: names[after]!,
                                               predicate: predicate.moved(move))
                        }
                    }
                    let domains = temporal.parameters.map { parameter -> Model.Parameter in
                        guard case .members(let ids) = parameter.domain else { return parameter }
                        return .init(name: parameter.name, type: parameter.type, domain: .members(held.carried(ids, parameters: parameters, &scope)),
                            span: parameter.span)
                    }
                    temporals.append(.init(name: Name("\(name).\(temporal.name.swift)", tla: "\(name)_\(temporal.name.tla ?? temporal.name.swift)",
                        displayLabel: temporal.name.displayLabel), parameters: domains, shape: try carried(temporal.shape), span: temporal.span))
                }
                // Resolve an alias before pricing alternatives in the already checked
                // handler. Different logical links may name the same physical inbox.
                if Set(held.bindings.values).count != held.bindings.count, !held.member.responseBodies.isEmpty {
                    var targets = Set(held.member.queues.compactMap { queue -> MessageDestination? in
                        guard let first = queue.path.first, let field = member.positions.firstIndex(of: first) else { return nil }
                        return .queue(FieldID(field), path: Array(queue.path.dropFirst()))
                    })
                    if let effects = held.member.outputs { targets.insert(.queue(effects, path: [])) }
                    targets.formUnion(held.bindings.keys.map(MessageDestination.requirement))
                    // A nested receipt has already resolved its symbolic rates here.
                    targets.formUnion(held.bindings.values.map(MessageDestination.requirement))
                    held.aliasedResponses = Stmt.responseBounds(handlers: held.member.responseBodies,
                                                               destinations: targets, bindings: held.bindings, outputs: held.member.outputs)
                }
                holding.owned[held.name] = held
            } catch {
                refusals.append(error)
                refusedMember = true
            }
        }
        // Without the member the holder's start, sends and output handler cannot be read; each would only repeat the
        // member's refusal.
        guard !refusedMember else { return nil }

        for (role, method) in handlers {
            guard let held = holding.owned[role] else {
                refusals.append(expressions.refuse(method.declaration.name, "Handle the outputs of a member constructed by this model."))
                continue
            }
            holding.handlers[role] = method
            if held.queues != nil { holding.linkedHandlers.append(role) }
        }

        var queries: [Int: Member.Query] = [:]
        var preferred: [String: ExprSyntax]?
        var others: [VariableDeclSyntax] = []
        for variable in computed {
            do throws(Refusal) {
                if !variable.attributes.unknown(besides: [Vocabulary.rename, Vocabulary.stateView]).isEmpty {
                    others.append(variable)
                    continue
                }
                // `didSet` and `willSet` run on every write, which no step of the model says: a stored property is plain.
                if case .accessors(let accessors)? = variable.bindings.first?.accessorBlock?.accessors,
                   let observer = accessors.first(where: { [.keyword(.didSet), .keyword(.willSet)].contains($0.accessorSpecifier.tokenKind) }) {
                    throw expressions.refuse(observer, "A model property has no observers.")
                }
                guard let binding = variable.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                    case .getter(let body)? = binding.accessorBlock?.accessors, let annotation = binding.typeAnnotation
                else { throw expressions.refuse(variable, "A computed property is `var name: Type { value }` in the subset.") }
                let isStatic = variable.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
                if isStatic, name == "initial", annotation.type.trimmedDescription == "Self" {
                    guard preferred == nil, variable.attributes.isEmpty else { throw expressions.refuse(variable, "Declare one preferred start.") }
                    preferred = try expressions.preferredStart(body, fields: Set(slots.map { $0.name.swift }))
                    continue
                }
                if checks[variable.id]?.role == .stateView, isStatic {
                    throw expressions.refuse(variable, "A state view reads the current instance.")
                }
                try declare(name, nil, [], try types.read(annotation.type), body, variable, variable.attributes)
                if !isStatic, checks[variable.id] == nil, variable.modifiers.contains(where: { $0.name.text == "public" }) {
                    queries[helpers.count - 1] = .property
                }
            } catch { refusals.append(error) }
        }
        var fairnessFunctions: [(FunctionDeclSyntax, Gate.CheckingDeclaration)] = []
        var temporalFunctions: [(FunctionDeclSyntax, Gate.CheckingDeclaration)] = []
        var actionConstraints: [(FunctionDeclSyntax, Gate.CheckingDeclaration)] = []
        var processFunctions: [FunctionDeclSyntax] = []
        var stepFunctions: [String: FunctionDeclSyntax] = [:]
        var procedureFunctions: [String: FunctionDeclSyntax] = [:]
        var signatures: [Int: [(name: String, type: ModelType)]] = [:]
        var owners: [SyntaxIdentifier: String] = [:]
        for method in libraries {
            owners[method.function.id] = method.owner
            if let module = libraryModules[method.function.root.id] {
                importedModules.insert(module)
            } else if shared.contains(where: { $0.root.id == method.function.root.id }) {
                usesSibling = true
            }
            // The engine's complete owner and an attached declaration both
            // emit Swift calls to these exact, transitively reached helpers.
            libraryBodies[method.name] = method.function.trimmedDescription
        }
        // Each pass has its own stack frame. A nested initializer or helper
        // does not need the temporaries of unrelated declarations on the stack.
        func readSignature(_ function: FunctionDeclSyntax) throws(Refusal) {
            let types = owners[function.id] == nil ? types : libraryTypes
            if owners[function.id] != nil {
                guard function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
                    function.attributes.unknown(besides: [Vocabulary.rename]).isEmpty else {
                    throw expressions.refuse(function.name, "A `@TLALibrary` helper is a static function.")
                }
            }
            if let check = checks[function.id] {
                if let mark = function.attributes.unknown(besides: [check.role.rawValue, Vocabulary.rename]).first {
                    throw expressions.refuse(mark, "A checking method has only its role and an optional `@TLAName`.")
                }
                switch check.role {
                case .actionConstraint: actionConstraints.append((function, check))
                case .fairness: fairnessFunctions.append((function, check))
                case .temporal: temporalFunctions.append((function, check))
                default: throw expressions.refuse(function, .checkingShape(check.role.methodForm))
                }
                return
            }
            if let input = header.action(of: function, in: declaration) {
                steps.append(input)
                return
            }
            if function.attributes.has(Vocabulary.process) {
                processFunctions.append(function)
                return
            }
            // A procedure: an `async` method that awaits steps, read where the process awaits it.
            if function.signature.effectSpecifiers?.asyncSpecifier != nil, !function.attributes.has(Vocabulary.process) {
                if let mark = function.attributes.unknown(besides: [Vocabulary.rename]).first {
                    let name = mark.attributeName.trimmedDescription
                    throw expressions.refuse(mark, "`@\(name)` on a procedure is not accepted by the new reader yet.")
                }
                guard function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.private) }),
                    !function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) })
                else {
                    throw expressions.refuse(function.name, "A procedure is a `private func name() async throws` and may return a value.")
                }
                procedureFunctions[function.name.text] = function
                return
            }
            if function.attributes.has(Vocabulary.step) {
                if let mark = function.attributes.unknown(besides: [Vocabulary.step, Vocabulary.unfair, Vocabulary.rename]).first {
                    throw expressions.refuse(mark,
                        "`@\(mark.attributeName.trimmedDescription)` on a step is not accepted by the new reader yet.")
                }
                guard function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.private) }) else {
                    throw expressions.refuse(function.name, "A step is `private`: only its process runs it.")
                }
                guard stepFunctions[function.name.text] == nil else {
                    throw expressions.refuse(function.name, "`\(function.name.text)` is declared twice; a step has one form.")
                }
                stepFunctions[function.name.text] = function
                return
            }
            if let mark = function.attributes.unknown(besides: [Vocabulary.rename]).first {
                throw expressions.refuse(mark,
                    "`@\(mark.attributeName.trimmedDescription)` on a function is not accepted by the new reader yet.")
            }
            // A mutating method that is not a statement helper gets the helper's own refusal.
            // An empty one can still shadow a standard word.
            let statement = Gate.runsAsStatement(function)
            let empty = function.signature.returnClause == nil && function.body?.statements.isEmpty == true
            if empty || statement || function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) }) {
                let name = function.name.text
                guard statements.mutations[name] == nil else {
                    throw expressions.refuse(function.name, .mutatingHelperName)
                }
                statements.mutations[name] = try MutatingHelper(function, expressions: expressions)
                return
            }
            if function.genericParameterClause != nil || function.signature.parameterClause.parameters.contains(where: {
                $0.type.is(FunctionTypeSyntax.self)
            }) {
                try scope.specializations.declare(function, owner: owners[function.id],
                    reader: owners[function.id] == nil ? expressions : expressions.hidingTypes(ownNames))
                return
            }
            guard let body = function.body,
                let result = function.signature.returnClause?.type, function.signature.effectSpecifiers == nil,
                function.genericParameterClause == nil
            else {
                throw expressions.refuse(function.name, .helperResult)
            }
            var parameters: [(name: String, type: ModelType)] = []
            var labels: [String?] = []
            for parameter in function.signature.parameterClause.parameters {
                labels.append(parameter.firstName.text == "_" ? nil : parameter.firstName.text)
                parameters.append(((parameter.secondName ?? parameter.firstName).text, try types.read(parameter.type)))
            }
            if owners[function.id] == nil, function.modifiers.contains(where: { $0.name.text == "public" }),
                !function.modifiers.contains(where: { $0.name.text == "static" }) {
                queries[helpers.count] = .function(labels)
            }
            signatures[helpers.count] = parameters
            let name = (owners[function.id].map { $0 + "." } ?? "") + function.name.text
            try declare(name, labels, parameters, try types.read(result), body.statements, function.name, function.attributes)
        }
        for function in functions + libraries.map(\.function) {
            do { try readSignature(function) } catch { refusals.append(error) }
        }

        // `init`: each parameter is a setting of the same name, handed over unchanged; every
        // other line gives a state property its starting value.
        func initializeFields() {
            if let initializer = initialization.initializer {
                do throws(Refusal) {
                    scope.parameters = []
                    for parameter in initializer.signature.parameterClause.parameters {
                        let name = parameter.firstName.text
                        let type = try types.read(parameter.type)
                        guard scope.settings.contains(where: { Name.unescaped($0.name) == Name.unescaped(name) && $0.type == type }) else {
                            throw expressions.refuse(parameter, "A parameter of `init` is a `let \(name)` of the model, with the same name and type.")
                        }
                    }
                    for assignment in initialization.state {
                        let target = assignment.name
                        guard let (id, type) = scope.field(target), slots[id.index].start == nil else {
                            throw expressions.refuse(assignment.target,
                                "`\(target)` is not a state property that still needs its starting value.")
                        }
                        let start: Model.Start
                        if let macro = assignment.value.as(MacroExpansionExprSyntax.self), macro.macroName.text == Vocabulary.anyOf {
                            guard macro.arguments.count == 1, let only = macro.arguments.first else {
                                throw expressions.refuse(macro, "Write `#anyOf(collection)`.")
                            }
                            var choices = try expressions.initialChoices(only.expression, &scope, element: type)
                            if case .range = choices.type { choices = try expressions.apply(.rangeMembers, [choices], only, choices.span) }
                            if case .array = choices.type {
                                do { choices = try Expr.apply(.arrayElements, [choices], at: choices.span) } catch {
                                    throw expressions.refuse(only, error.description)
                                }
                            }
                            guard choices.type == .set(type) else {
                                throw expressions.refuse(only, "`\(target)` is \(type), not a member of \(choices.type).")
                            }
                            start = .anyOf(choices)
                        } else {
                            let read = try expressions.read(assignment.value, &scope, expecting: type)
                            guard read.type == type else {
                                throw expressions.refuse(assignment.value, "`\(target)` is \(type), not \(read.type).")
                            }
                            start = .value(read)
                        }
                        if let missing = start.input.readFields.sorted().first(where: { slots[$0].start == nil }) {
                            throw expressions.refuse(assignment.value,
                                "Give `\(slots[missing].name.swift)` its starting value before using it.")
                        }
                        slots[id.index].start = start
                    }
                } catch { refusals.append(error) }
            }
            for slot in slots {
                guard let start = slot.start else {
                    refusals.append(expressions.refuse(slot.node, "Give the property its starting value here or in `init`."))
                    continue
                }
                var value: Expr?
                if let preferred {
                    if let source = preferred[slot.name.swift] {
                        var closed = Scope()
                        do { value = try expressions.read(source, &closed, expecting: slot.type) } catch { refusals.append(error) }
                    } else if case .value(let fixed) = start {
                        value = fixed
                    } else {
                        refusals.append(expressions.refuse(slot.node, .preferredStartMissing(field: slot.name.swift)))
                    }
                }
                fields.append(.init(name: slot.name, type: slot.type, start: start, span: slot.at, preferred: value,
                    storage: slot.storage))
            }
        }
        initializeFields()

        // The process: where it waits is a field of the state, named `position`.
        var processes = ProcessReader(expressions: expressions, constants: constants, declaration: declaration, holding: holding,
            declarationOnly: declarationOnly)
        processes.several = processFunctions.count > 1
        do {
            processes.serviceCalls = try Gate.serviceCalls(in: declaration)
            for call in processes.serviceCalls.values {
                serviceSteps[call.checked.name.text] = call.executable
                if let failure = call.failure { serviceSteps[failure.checked.name.text] = failure.executable }
            }
        } catch {
            refusals.append(expressions.refuse(error.source, error.message))
        }
        // Each process: where it waits is a field of the state. One process names it `position`;
        // several name theirs `position.name`, read in Swift as `position.name`.
        var checkedShapes: [ProcessReader.Shape] = []
        let several = processFunctions.count > 1
        let awaitedAnywhere = header.processes.reduce(into: Set<String>()) { $0.formUnion($1.awaited) }
        if several {
            let idle = (Array(stepFunctions.values) + Array(procedureFunctions.values)).filter { !awaitedAnywhere.contains($0.name.text) }
            for method in idle.sorted(by: { $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia }) {
                refusals.append(expressions.refuse(method.name,
                    "No process awaits `\(method.name.text)`, so it never runs. Await it in one @Process, or remove it."))
            }
            if scope.field("position") != nil, let first = processFunctions.first {
                refusals.append(expressions.refuse(first.name,
                    "`position` is where each process waits; name the property something else."))
            }
        }
        var reservedStorage: Set<String> = []
        for function in processFunctions {
            guard let body = function.body,
                  let signature = header.processes.first(where: { $0.function.name.text == function.name.text }) else { continue }
            do throws(Refusal) {
                let parameters = function.signature.parameterClause.parameters
                let family = try domains(header.parameters(of: function, in: declaration)).first
                if case .members(let members)? = family?.domain, !members.readFields.isEmpty {
                    var refusal = expressions.refuse(parameters, "A process family's members come from constants and settings, not state.")
                    refusal.evidence = .local
                    throw refusal
                }
                guard several || scope.field("position") == nil else {
                    throw expressions.refuse(function.name, "`position` is where the process waits; name the property something else.")
                }
                let name = Name(function.name.text, tla: try ModelReader.rename(function.attributes, expressions))
                // With one process, every step and procedure is offered to it, and it refuses one it never awaits.
                func owns(_ method: String) -> Bool { !several || signature.awaited.contains(method) }
                let shape = try processes.shape(function, body: body, strong: signature.strong, family: family,
                    steps: stepFunctions.filter { owns($0.key) }, procedures: procedureFunctions.filter { owns($0.key) },
                    name: name, positionType: several ? ProcessReader.positionType(of: name) : "Position",
                    reserved: reservedStorage, state: scope)
                for local in shape.locals { reservedStorage.formUnion([local.storage, "process_" + local.storage, "process." + local.storage]) }
                if let waiting = shape.waitingStorageName { reservedStorage.insert(waiting) }
                for site in shape.sites where site.region != nil || site.service { reservedStorage.insert(site.step.name.text) }
                for site in shape.sites {
                    stepResults[site.step.name.text] = site.result.signature
                    if site.region != nil || site.service { implicitSteps[site.step.name.text] = site.step }
                    if let entry = site.entry { implicitSteps[entry.method.name.text] = entry.method }
                    if let linked = site.linked { linkedCalls[site.step.name.text] = linked.source }
                }
                if several { try processes.refuseWithOthers(shape) }
                checkedShapes.append(shape)
            } catch { refusals.append(error) }
        }
        if !checkedShapes.isEmpty, let action = steps.first(where: { ($0.name.tla ?? $0.name.swift) == Model.Process.finished }) {
            refusals.append(expressions.refuse(action.method.name, Model.Process.finishedNameTaken(by: "action")))
        }
        if !processFunctions.isEmpty {
            procedureNames = Set(procedureFunctions.keys)
        } else if let procedure = procedureFunctions.values.min(by: {
            $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia
        }) {
            refusals.append(expressions.refuse(procedure.name, "A procedure is awaited by the model's `@Process`; this model has none."))
        } else if let step = stepFunctions.values.min(by: { $0.positionAfterSkippingLeadingTrivia < $1.positionAfterSkippingLeadingTrivia }) {
            refusals.append(expressions.refuse(step.name, "A `@Step` is awaited by the model's `@Process`; this model has none."))
        }

        let localWires: [Holding.Wire]
        do {
            let calls = Set(linkedCalls.values.compactMap { $0.invocation.receiver.map { "$" + $0.text } })
            localWires = try holding.allocateWires(routes: .init(transfers), hasOwnSteps: !steps.isEmpty || !checkedShapes.isEmpty, calls: calls,
                fields: &fields, scope: &scope)
        } catch {
            refusals.append(error)
            return nil
        }

        var ownProcesses: [(shape: ProcessReader.Shape, position: FieldID)] = []
        for shape in checkedShapes {
            let function = shape.process
            do throws(Refusal) {
                let start = try processes.start(shape, &scope)
                let at = expressions.span(function.name)
                ownProcesses.append((shape, FieldID(fields.count)))
                let position = several ? Name("position.\(shape.name.swift)", tla: "position_\(shape.name.tla ?? shape.name.swift)")
                    : Name("position")
                if several, let formal = position.tla, let taken = fields.first(where: { ($0.name.tla ?? $0.name.swift) == formal }) {
                    let owner = taken.storage == .position ? "another process's position" : "`\(taken.name.swift)`"
                    throw expressions.refuse(function.name, "`\(formal)` is the formal name of `\(position.swift)`, and of "
                        + "\(owner). Give this process another @TLAName, or rename the other.")
                }
                fields.append(.init(name: position, type: processes.fieldType(shape), start: start, span: at,
                    storage: .position))
                scope.declare(field: position.swift, processes.fieldType(shape), storage: .position)
                // The generated nested Position is in scope for the same claims as the field.
                expressions.enums[shape.positions.name] = .init(type: shape.positions, isCaseIterable: true, isFiniteDomain: false)
                if shape.family != nil, !several {
                    let field = Expr.field(FieldID(fields.count - 1), processes.fieldType(shape), at: at)
                    scope.positionDomain = try expressions.apply(.dictKeys, [field], function.name, at)
                }
                // The values the process keeps between steps follow `position`. No Swift name
                // outside the process reaches them.
                for (index, local) in shape.locals.enumerated() {
                    let type = processes.fieldType(shape, local: index)
                    let start = try processes.start(shape, local: index, &scope)
                    fields.append(.init(name: Name("process.\(local.storage)", tla: local.storage), type: type, start: start, span: local.span,
                        storage: .carried))
                    scope.declare(field: "process.\(local.storage)", type, storage: .carried)
                }
                if let waitingStorageName = shape.waitingStorageName {
                    let type = processes.waitingType(shape)
                    let start = try processes.startWaiting(shape, &scope)
                    let name = "process." + String(waitingStorageName.dropFirst("process_".count))
                    fields.append(.init(name: Name(name, tla: waitingStorageName), type: type, start: start, span: at, storage: .carried))
                    scope.declare(field: name, type, storage: .carried)
                }
            } catch { refusals.append(error) }
        }

        // A helper or guard can ask for a later step. Reserve each body once in
        // checked action order. The same address feeds the query and its process.
        var bodies: [Model.Action?] = []
        func reserve(_ count: Int) -> Range<Int> {
            let first = bodies.count
            bodies.append(contentsOf: repeatElement(nil, count: count))
            return first..<bodies.count
        }
        let inputSlots = reserve(steps.count)
        let roles = holding.owned.values.sorted { $0.field.index < $1.field.index }
        let inheritedTakes = roles.map { ($0, reserve($0.member.model.takes.count)) }
        let wireSlots = localWires.compactMap { wire in
            holding.owned[wire.role].map { ($0, wire.field, reserve(1).lowerBound) }
        }
        let carriedTurns = roles.flatMap { held in
            held.member.model.processes.map { process in (held, process, reserve(process.steps.count)) }
        }
        let ownSites = ownProcesses.enumerated().map { index, entry in
            reserve(entry.shape.sites.count).enumerated().map { ordinal, action in
                Gate.OwnerSite(path: [], process: index, ordinal: ordinal, action: action)
            }
        }
        for (entry, sites) in zip(ownProcesses, ownSites) where entry.shape.family == nil {
            for binding in sites {
                let site = entry.shape.sites[binding.ordinal]
                guard site.region == nil, site.frame == nil, !site.service, site.linked == nil else { continue }
                expressions.selectedTurns.append(.init(name: Name.unescaped(site.step.name.text),
                    site: binding, handles: [], ownBox: header.isSystem))
            }
        }
        // Carry only plain owned roles. A linked process or a copy requires a
        // different observer or a binding. Neither can supply this target.
        for (held, process, slots) in carriedTurns where held.queues == nil && held.copies == nil && !process.linked {
            for target in held.member.enabledSites {
                let origin = target.site
                guard process.steps.indices.contains(origin.ordinal), process.steps[origin.ordinal] == origin.action else { continue }
                let site = Gate.OwnerSite(path: [held.field.index] + origin.path, process: origin.process,
                    ordinal: origin.ordinal, action: slots.lowerBound + origin.ordinal)
                expressions.selectedTurns.append(.init(name: target.name, site: site,
                    handles: [held.name] + target.handles, ownBox: target.ownBox))
            }
        }

        let pendingFields = localWires.isEmpty ? nil : localWires
        // A fixed linked process without its own queues has exactly the same
        // local guard here as in its standalone model. Reuse an existing offer
        // where the member itself queries the site. Reserve any others now,
        // but only carry their bodies when a claim actually asks for idle.
        var idleOffers: [(Held, Model.Action)] = []
        if !localWires.isEmpty, checkedShapes.isEmpty, requirements.isEmpty,
           inheritedTakes.allSatisfy({ $0.1.isEmpty }),
           carriedTurns.allSatisfy({ held, process, _ in
               held.queues != nil && held.copies == nil && held.member.queues.isEmpty && held.member.requirements.isEmpty
                   && process.path.isEmpty && process.family == nil && process.copy == nil
                   && process.steps.allSatisfy { held.member.model.actions[$0].parameters.isEmpty }
           }) {
            var turns: [MemberOfferID] = []
            for (held, process, _) in carriedTurns {
                for step in process.steps {
                    if let id = held.offers[ActionID(step)] {
                        turns.append(id)
                    } else {
                        turns.append(MemberOfferID(memberOffers.count + idleOffers.count))
                        idleOffers.append((held, held.member.model.actions[step]))
                    }
                }
            }
            scope.idleTurns = turns
        }

        // A computed property can inspect the process's current position. Its signature
        // is already available to the process domain, but its body needs the position field.
        func readable(_ decl: DeclSyntax) -> Bool {
            if let variable = decl.as(VariableDeclSyntax.self) {
                return variable.bindings.first?.typeAnnotation.map { (try? types.read($0.type)) != nil } ?? false
            }
            guard let function = decl.as(FunctionDeclSyntax.self), let result = function.signature.returnClause?.type,
                  (try? types.read(result)) != nil else { return false }
            return function.signature.parameterClause.parameters.allSatisfy { (try? types.read($0.type)) != nil }
        }
        // Only the enum members this model reaches, directly or through another such member: an unused one is
        // never read, so code beside the models (a demo's runner, say) is not held to the subset.
        func helperName(_ decl: DeclSyntax) -> String? {
            decl.as(FunctionDeclSyntax.self)?.name.text
                ?? decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
        }
        let enumHelpers = enums.flatMap { $0.memberBlock.members.map(\.decl).filter { EnumReader.isHelper($0) } }
        let helperIDs = Set(enumHelpers.map(\.id))
        func names(in node: Syntax) -> Set<String> {
            var found: Set<String> = []
            var stack = [node]
            while let next = stack.popLast() {
                if helperIDs.contains(next.id), next.id != node.id { continue }
                if let token = next.as(TokenSyntax.self), case .identifier(let text) = token.tokenKind { found.insert(text) }
                stack.append(contentsOf: next.children(viewMode: .sourceAccurate))
            }
            return found
        }
        var reached = names(in: Syntax(declaration))
        var usedHelpers: Set<SyntaxIdentifier> = []
        var grew = true
        while grew {
            grew = false
            for decl in enumHelpers where !usedHelpers.contains(decl.id) {
                guard let name = helperName(decl), reached.contains(name) else { continue }
                usedHelpers.insert(decl.id)
                reached.formUnion(names(in: Syntax(decl)))
                grew = true
            }
        }
        // An enum's computed properties and methods: helpers that take the enum value first, as `self`.
        for enumeration in enums where enumeration.memberBlock.members.contains(where: { usedHelpers.contains($0.decl.id) }) {
            do throws(Refusal) {
                // An enum the subset can't hold, or a member whose types it can't read, is left out: a model that
                // calls it is refused at the call.
                let named = TypeSyntax(IdentifierTypeSyntax(name: .identifier(enumeration.name.text)))
                guard let own = try? types.read(named), case .enumeration = own else { continue }
                for member in enumeration.memberBlock.members where usedHelpers.contains(member.decl.id) && readable(member.decl) {
                    let name = enumeration.name.text + "."
                    if let variable = member.decl.as(VariableDeclSyntax.self), let binding = variable.bindings.first,
                       let property = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                       case .getter(let body)? = binding.accessorBlock?.accessors, let annotation = binding.typeAnnotation {
                        signatures[helpers.count] = [("self", own)]
                        try declare(name + property, nil, [("self", own)], try types.read(annotation.type), body, variable, variable.attributes)
                    } else if let function = member.decl.as(FunctionDeclSyntax.self), let body = function.body,
                              let result = function.signature.returnClause?.type {
                        var parameters: [(name: String, type: ModelType)] = [("self", own)]
                        var labels: [String?] = []
                        for parameter in function.signature.parameterClause.parameters {
                            labels.append(parameter.firstName.text == "_" ? nil : parameter.firstName.text)
                            parameters.append(((parameter.secondName ?? parameter.firstName).text, try types.read(parameter.type)))
                        }
                        signatures[helpers.count] = parameters
                        try declare(name + function.name.text, labels, parameters, try types.read(result), body.statements,
                                    function.name, function.attributes)
                    }
                    if pending.last?.tla == nil, let last = pending.indices.last {
                        pending[last].tla = DeclarationNames.tlaDeclarationStem(scope.helpers[pending[last].index].name
                            .split(separator: ".").joined(separator: "_"))
                    }
                }
            } catch { refusals.append(error) }
        }
        var checked = pending.map { ($0.index, $0.node) }
        for (index, body, node, tla) in pending {
            do throws(Refusal) {
                let declared = scope.helpers[index]
                scope.parameters = signatures[index] ?? []
                scope.library = node.parent.flatMap { owners[$0.id] }
                // A claim's source may be a getter declared anywhere in the owner.
                // Keep the owner's queues out of library bodies and subsequent actions.
                if scope.library == nil, checks[node.id] == nil { scope.pendingDeliveryQueues = pendingFields }
                defer {
                    scope.library = nil
                    scope.pendingDeliveryQueues = nil
                }
                var reader = scope.library == nil ? expressions : expressions.hidingTypes(ownNames)
                if scope.library == nil { reader.selectedActions = steps } else { reader.selectedTurns = [] }
                let qualified = scope.library.map { _ in
                    DeclarationNames.tlaDeclarationStem(declared.name.split(separator: ".").joined(separator: "_"))
                }
                let check = checks[node.id]
                let name = Name(declared.name, tla: tla ?? qualified, displayLabel: check?.name.displayLabel)
                let read = try LocalFunctions.value(of: body, at: node, name: name, result: declared.result, reader: reader, scope: &scope)
                let parameters = scope.parameters.map { Model.Helper.Parameter(name: Name($0.name), type: $0.type) }
                helpers[index] = .init(name: name, parameters: parameters,
                    value: read, span: expressions.span(node),
                    isStateView: check?.role == .stateView)
            } catch { refusals.append(error) }
        }

        func checkHelpers() {
            for generated in scope.specializations.generated.dropFirst(helpers.count - scope.helpers.count) {
                checked.append((helpers.count, Syntax(generated.node)))
                helpers.append(generated.helper)
            }
            for (index, node) in checked {
                guard let helper = helpers[index], helper.hasUnboundedCycle(at: index, helper: {
                    helpers.indices.contains($0) ? helpers[$0] : nil
                }) else { continue }
                let name = helper.name.swift
                refusals.append(
                    expressions.refuse(node, .helperCycle(name)))
            }
            checked.removeAll()
        }
        checkHelpers()

        for shape in ownProcesses.map(\.shape) {
            guard case .members(let members)? = shape.family?.domain, !readsOnlyValues(members) else { continue }
            refusals.append(expressions.refuse(shape.process.signature.parameterClause,
                "A process family's members come from constants and settings, not state."))
        }

        var reset: [Stmt] = []
        // The model's `@Outputs` enum is one of its nested enums: a field of requests of that enum.
        func readOutputs(_ output: Gate.OutputDeclaration) {
            let name = output.name
            let at = output.span(in: declaration, file: file)
            guard let family = nested.first(where: { $0.name.text == name && $0.attributes.has(Vocabulary.outputs) }) else {
                refusals.append(Refusal(message: "Declare the model's @Outputs enum inside its struct.", span: at))
                return
            }
            guard let resolved = expressions.enums[name] else {
                refusals.append(problems[family.id] ?? Refusal(message: "Check the output declaration.", span: at))
                return
            }
            do {
                let empty = try Expr.arrayLiteral([], of: .enumeration(resolved.type), at: at)
                var name = "requestedEffects"
                while slots.contains(where: { ($0.name.tla ?? $0.name.swift) == name }) { name += "_" }
                reset = [.assign(FieldID(fields.count), empty, at)]
                fields.append(.init(name: Name("$effects", tla: name), type: empty.type, start: .value(empty), span: at,
                    storage: .effects))
                scope.declare(field: "$effects", empty.type, storage: .effects)
            } catch {
                refusals.append(Refusal(message: error.description, span: at))
            }
        }
        if let output = header.output { readOutputs(output) }

        func shape(_ body: CodeBlockItemListSyntax, _ node: some SyntaxProtocol) throws(Refusal) -> Model.Temporal.Shape {
            var value = body.first?.item.as(ExprSyntax.self)
            if let returned = body.first?.item.as(ReturnStmtSyntax.self) { value = returned.expression }
            guard body.count == 1, let value else { throw expressions.refuse(node, TemporalReader.form) }
            var reader = expressions
            reader.selectedActions = steps
            scope.pendingDeliveryQueues = pendingFields
            defer { scope.pendingDeliveryQueues = nil }
            return try TemporalReader(expressions: reader).read(value, &scope)
        }
        var symmetries: [Model.Symmetry] = []
        var groups: [(CodeBlockItemListSyntax, Gate.CheckingDeclaration)] = []
        /// An `@Invariant` that reads `previous`: a claim about every move, read like an action constraint, with the
        /// state before the move as fields and the state after it as parameters.
        func moveClaim(_ body: CodeBlockItemListSyntax, _ variable: VariableDeclSyntax, _ label: Name) throws(Refusal) -> Model.Claim {
            var reader = expressions
            reader.readsPrevious = true
            scope.parameters = []
            let read = try LocalFunctions.value(of: body, at: variable, name: label, result: .bool, reader: reader, scope: &scope)
            guard readsOnlyValues(read, allowingFields: true) else {
                throw expressions.refuse(variable, "A move invariant cannot ask which actions are enabled.")
            }
            let types = fields.map(\.type)
            let swapped = read.moved(Move(
                field: { id, at in .parameter(ParameterID(id.index), types[id.index], at: at) },
                constant: { id, at in .constant(id, constants[id.index].type, at: at) },
                setting: { id, at in .setting(id, settings[id.index].type, at: at) },
                parameter: { id, at in .field(FieldID(id.index), types[id.index], at: at) },
                local: { $0 }, helper: { $0 }))
            claimIndices[checks[variable.id]!.member] = claims.count
            return .init(name: label, role: .step, condition: swapped, span: expressions.span(variable))
        }
        /// A claim per id: one parameter for the ids, the Bool for one id, and, when the ids are read from state,
        /// whether that id is present.
        func perId(
            _ body: CodeBlockItemListSyntax, _ variable: VariableDeclSyntax, _ label: Name,
            result: Gate.PerIdClaim.Result, reader: ExprReader, role: Gate.CheckingRole
        ) throws(Refusal) -> (parameters: [Model.Parameter], condition: Expr, present: Expr?) {
            let isFixed: Bool, key: TypeSyntax
            switch result {
            case .fixed(let type): (isFixed, key) = (true, type)
            case .fromState(let type):
                guard role == .eventually else { throw expressions.refuse(body, Gate.PerIdClaim.fixedForm) }
                (isFixed, key) = (false, type)
            }
            let keyType = try types.read(key)
            var read = try LocalFunctions.value(
                of: body, at: variable, name: label, result: isFixed ? .totalMap(keyType, .bool) : .dictionary(keyType, .bool),
                reader: reader, scope: &scope)
            // A `TotalMap` is a dictionary whose keys are closed.
            if isFixed, case .apply(.fixedDomain, let inputs) = read.kind, let entries = inputs.first { read = entries }
            guard case .dictionaryFrom(let id, let ids, let value) = read.kind else {
                throw expressions.refuse(body, Gate.PerIdClaim.form)
            }
            let span = expressions.span(variable)
            guard readsOnlyValues(ids) == isFixed else { throw expressions.refuse(body, Gate.PerIdClaim.fixedForm) }
            let domain: Model.Domain
            if isFixed {
                domain = .members(ids)
            } else if keyType == .bool {
                domain = .wholeType
            } else if case .enumeration(let declared) = keyType, expressions.enums[declared.name]?.isCaseIterable == true {
                domain = .wholeType
            } else {
                throw expressions.refuse(key, Gate.PerIdClaim.finiteKeys)
            }
            let parameter = Model.Parameter(name: scope.locals[id.index].name, type: keyType, domain: domain, span: span)
            let types = fields.map(\.type)
            let move = Move(
                field: { field, at in .field(field, types[field.index], at: at) },
                constant: { constant, at in .constant(constant, constants[constant.index].type, at: at) },
                setting: { setting, at in .setting(setting, settings[setting.index].type, at: at) },
                parameter: { parameter, at in .parameter(parameter, keyType, at: at) },
                local: { $0 }, helper: { $0 },
                localValue: { local, at in local == id ? .parameter(ParameterID(0), keyType, at: at) : nil })
            let condition = value.moved(move)
            guard !isFixed else { return ([parameter], condition, nil) }
            let present = try built(span) { () throws(Expr.Malformed) in
                let held = Expr.parameter(ParameterID(0), keyType, at: span)
                return try Expr.apply(.setContains, [ids, held], at: span)
            }
            return ([parameter], condition, present)
        }
        func readClaim(_ variable: VariableDeclSyntax) throws(Refusal) {
            let check = checks[variable.id]
            let allowed = [check?.role.rawValue ?? Vocabulary.refinement, Vocabulary.rename]
            if let other = variable.attributes.unknown(besides: allowed).first {
                let named = other.attributeName.trimmedDescription
                throw expressions.refuse(variable, "`@\(named)` on a computed property is not accepted by the new reader yet.")
            }
            scope.parameters = []
            guard let check else {
                guard let binding = projections[variable.id]?.bind(to: variable) else {
                    throw expressions.refuse(variable, "A refinement must construct the declared model.")
                }
                refinements.append(try refinement(binding))
                return
            }
            guard case .getter(let body)? = variable.bindings.first?.accessorBlock?.accessors
            else { throw expressions.refuse(variable, "A claim is one expression: `@Invariant var name: Bool { condition }`.") }
            let label = check.name
            switch check.role {
            case .fairness:
                groups.append((body, check))
                return
            case .symmetry:
                symmetries.append(try expressions.symmetry(label, body, variable, &scope))
                return
            case .temporal:
                temporals.append(.init(name: label, parameters: [], shape: try shape(body, variable), span: expressions.span(variable)))
                return
            case .eventually, .alwaysEventually, .eventuallyAlways, .leadsTo:
                // The same Bool a leaf of `@Temporal` reads: no arrival, since a run has no single step into a state.
                var reader = expressions
                reader.selectedActions = steps
                scope.pendingDeliveryQueues = pendingFields
                defer { scope.pendingDeliveryQueues = nil }
                var parameters: [Model.Parameter] = []
                var condition: Expr
                var present: Expr?
                if let type = variable.bindings.first?.typeAnnotation?.type, let result = Gate.PerIdClaim.Result(type) {
                    (parameters, condition, present) = try perId(
                        body, variable, label, result: result, reader: reader, role: check.role)
                } else {
                    condition = try LocalFunctions.value(of: body, at: variable, name: label, result: .bool, reader: reader, scope: &scope)
                }
                let shape: Model.Temporal.Shape
                switch check.role {
                case .alwaysEventually: shape = .alwaysEventually(condition)
                case .eventuallyAlways: shape = .eventuallyAlways(condition)
                case .leadsTo:
                    // The key path's own name, read where the author wrote it.
                    guard let source = check.source else { throw expressions.refuse(variable, .checkingShape(check.role.propertyForm)) }
                    let start = try reader.read(ExprSyntax(source), &scope, expecting: .bool)
                    guard start.type == .bool else {
                        throw expressions.refuse(source, "`\(source.baseName.text)` is \(start.type), not a Bool.")
                    }
                    shape = .leadsTo(start, condition)
                default:
                    if let present {
                        // Once the id shows up, it is at some point present with its Bool true.
                        condition = try built(condition.span) { () throws(Expr.Malformed) in
                            try Expr.apply(.and, [present, condition], at: condition.span)
                        }
                        shape = .eventuallyIfEver(present, condition)
                    } else {
                        shape = .eventually(condition)
                    }
                }
                temporals.append(.init(name: label, parameters: parameters, shape: shape, span: expressions.span(variable)))
                return
            default: break
            }
            guard let role = check.role.claimRole else { throw expressions.refuse(variable, .checkingShape(check.role.propertyForm)) }
            if role == .invariant, check.readsPrevious {
                claims.append(try moveClaim(body, variable, label))
                return
            }
            var claim = expressions
            claim.readsArrival = true
            claim.recordsEvaluations = role == .assumption && fields.isEmpty && steps.isEmpty && processFunctions.isEmpty
            if role == .assumption {
                claim.selectedTurns = []
            } else {
                claim.selectedActions = steps
                scope.pendingDeliveryQueues = pendingFields
            }
            defer { scope.pendingDeliveryQueues = nil }
            let condition = try LocalFunctions.value(of: body, at: variable, name: label, result: .bool, reader: claim, scope: &scope)
            // An assumption is about the constants and settings: it is asked once, before any state.
            if role == .assumption {
                checkHelpers()
                guard readsOnlyValues(condition) else {
                    throw expressions.refuse(body, .stateDependentAssumption)
                }
            }
            claimIndices[check.member] = claims.count
            claims.append(.init(name: label, role: role, condition: condition, span: expressions.span(variable)))
        }
        func readActionConstraint(_ function: FunctionDeclSyntax, _ check: Gate.CheckingDeclaration) throws(Refusal) {
            guard let body = function.body else { throw expressions.refuse(function.name, .checkingShape(check.role.methodForm)) }
            var reader = expressions
            reader.readsNext = true
            scope.parameters = []
            let condition = try HelperReader(expressions: reader).value(of: body.statements, &scope, giving: .bool, at: function.name)
            claimIndices[check.member] = claims.count
            claims.append(.init(name: check.name, role: .actionConstraint, condition: condition, span: expressions.span(function)))
        }
        // Claims keep the order the author wrote them in, whether a property or an `@ActionConstraint` method.
        let claimDeclarations = others.map { (at: $0.position, variable: Optional($0), constraint: Int?.none) }
            + actionConstraints.indices.map { (at: actionConstraints[$0].0.position, variable: VariableDeclSyntax?.none, constraint: Optional($0)) }
        for declaration in claimDeclarations.sorted(by: { $0.at < $1.at }) {
            do throws(Refusal) {
                if let variable = declaration.variable { try readClaim(variable) }
                if let index = declaration.constraint { try readActionConstraint(actionConstraints[index].0, actionConstraints[index].1) }
            } catch { refusals.append(error) }
        }
        func readTemporal(_ function: FunctionDeclSyntax, _ check: Gate.CheckingDeclaration) throws(Refusal) {
            guard let body = function.body else { throw expressions.refuse(function.name, .checkingShape(check.role.methodForm)) }
            let inputs = header.parameters(of: function, in: declaration)
            let parameters = try domains(inputs)
            // TLA+ binds a claim's parameters once, before the run; a domain that read state would change along it.
            for (parameter, input) in zip(parameters, inputs) {
                if case .members(let values) = parameter.domain, !readsOnlyValues(values) {
                    throw expressions.refuse(input.syntax, "A `@Temporal` parameter's values come from constants and settings, "
                        + "not state: a claim about the whole run binds its parameters once, before the run starts.")
                }
            }
            temporals.append(
                .init(name: check.name, parameters: parameters, shape: try shape(body.statements, function.name),
                    span: expressions.span(function)))
        }
        for (function, check) in temporalFunctions {
            do { try readTemporal(function, check) } catch { refusals.append(error) }
        }

        if scope.readsIdle {
            do throws(Refusal) {
                for (held, action) in idleOffers {
                    try held.appendOffers([action], into: &memberOffers, using: statements, &scope)
                }
            } catch { refusals.append(error) }
        }

        // Resolve synchronous cycles at the responsible handler before carrying its body.
        let locations = SourceLocationConverter(fileName: file, tree: declaration.root)
        var sites: [Int: Syntax] = [:]
        let ownedHeld = holding.owned.values.filter { $0.queues == nil }
        let synchronousMembers = Dictionary(uniqueKeysWithValues: ownedHeld.map { ($0.name, $0.member.outputGraph) })
        let outputGraph = OutputGraphReader.read(declaration, header: header, members: synchronousMembers) { site in
            let line = locations.location(for: site.positionAfterSkippingLeadingTrivia).line
            sites[line] = site
            return (file, line)
        }
        do {
            try outputGraph.refuseLoops()
        } catch {
            refusals.append(expressions.refuse(sites[error.line] ?? Syntax(declaration.name), error.message))
            return nil
        }

        statements.holding = holding
        statements.helpers = HelperFacts.of(helpers)
        var actionExpressions = expressions
        actionExpressions.selectedActions = steps
        let actionReader = StmtReader(expressions: actionExpressions, holding: statements.holding, helpers: statements.helpers,
            mutations: statements.mutations)
        do throws(Refusal) {
            try actionReader.checkMutations(in: scope)
        } catch {
            refusals.append(error)
            // Read alone, a helper can stop at a type or property another file declares. The process is still planned,
            // so the model's own file declares its continuation turns; a step that calls the helper stays unread.
            if !declarationOnly { return nil }
        }
        var batchReads: [Int: [BatchRead]] = [:]
        for (id, input) in zip(inputSlots, steps) {
            do throws(Refusal) {
                let function = input.method
                guard let body = function.body else {
                    throw expressions.refuse(function.name, "An action is a `mutating func` with a body.")
                }
                var resultType: ModelType?
                if let type = input.result { resultType = try types.read(type) }
                let parameters = try domains(input.parameters, holderSends: true)
                if [.weakEach, .strongEach].contains(input.fairness),
                   let sent = zip(parameters, input.parameters).first(where: { $0.0.domain == .sentByHolder }) {
                    throw expressions.refuse(sent.1.syntax, "`@Fair(.each)` makes a promise for each value of `\(sent.1.name)`: "
                        + "say which values it can take with `@In(...)`.")
                }
                var projection: Expr?
                if let (property, path) = input.projection {
                    guard let value = scope.member(property.text, at: expressions.span(path)) else {
                        throw expressions.refuse(path, "Use a key path to a property of the model for action fairness.")
                    }
                    projection = value
                }
                let name = input.name
                let (read, result) = try LocalFunctions.withDeclarations(in: body.statements, name: name,
                    reader: actionExpressions, scope: &scope) { (inner: inout Scope, skip: Int) throws(Refusal) in
                    inner.batchOperation = name.unescapedSwift
                    inner.batchReads = []
                    defer {
                        if !inner.batchReads.isEmpty { batchReads[id] = inner.batchReads }
                        inner.batchOperation = nil
                        inner.batchReads = []
                    }
                    return try actionReader.readBody(body.statements, &inner, step: true, skipping: skip, returning: resultType)
                }
                bodies[id] = .init(name: name, parameters: parameters, fairness: input.fairness,
                    body: reset + read, span: expressions.span(function), fairnessProjection: projection, result: result)
            } catch { refusals.append(error) }
        }

        checkHelpers()
        // Each linked member: a step in which it takes the next message from its inbox, and a
        // step in which this model's `@Outputs(of:)` method takes the next output it said. A member
        // that holds linked members of its own brings its steps that move their messages. Each of
        // these steps is also its queue's take, before the room check: `NoUnacceptedMessage`
        // asks that it be possible whenever the queue holds a message. A member's takes line up
        // with its steps after the authored ones.
        let carriedWaits = roles.reduce(into: Set<SourceSpan>()) { $0.formUnion($1.member.roomWaits) }
        // Unlike a fixed reservation, a copy's address can depend on a local.
        // Its generated wait lives inside the body. Remove just those waits
        // from the acceptance question, preserving the caller's own guards.
        func acceptance(_ body: [Stmt]) -> [Stmt] {
            guard !carriedWaits.isEmpty || !scope.roomWaits.isEmpty else { return body }
            return body.compactMap { statement in
                switch statement {
                case .when(_, let site) where carriedWaits.contains(site) || scope.roomWaits.contains(site):
                    return nil
                case .branch(let test, let yes, let no, let site):
                    return .branch(test, then: acceptance(yes), else: acceptance(no), site)
                default: return statement
                }
            }
        }
        var takes: [Model.Take] = []
        var ownTakes: [(Held, FieldID, Int, Int)] = []
        var invocations: [LinkedCalls.Invocation] = []
        var pendingCalls: [LinkedCalls.Invocation] = []
        for (held, slots) in inheritedTakes {
            do throws(Refusal) {
                let carried = held.member.model.actions.dropFirst(held.member.authored)
                for (id, (action, take)) in zip(slots, zip(carried, held.member.model.takes)) {
                    let name = held.queues == nil ? held.name : String(held.name.dropFirst())
                    let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                        try statements.carry(action, of: held, arguments: nil, &inner)
                    }
                    // In copies, the step runs for the copy whose queue it takes from, under that copy's id.
                    let step = try held.addressed(.init(name: Name("\(name).\(action.name.swift)",
                        tla: "\(name)_\(action.name.tla ?? action.name.swift)"),
                        parameters: action.parameters, fairness: action.fairness, body: body, span: action.span,
                        isServiceReply: action.isServiceReply))
                    bodies[id] = step
                    guard let position = held.member.positions[take.field.index] else {
                        throw Refusal(message: "A member's queue is not in its state.", span: take.span)
                    }
                    guard held.copies == nil || take.address == nil else {
                        throw Refusal(message: "A copy cannot hold copies of linked members yet.", span: take.span)
                    }
                    takes.append(.init(name: Name("\(name).\(take.name.swift)", tla: "\(name)_\(take.name.tla ?? take.name.swift)"),
                        field: held.field, path: [position] + take.path, address: held.copies == nil ? take.address : step.parameters.first,
                        body: acceptance(step.body), span: take.span))
                }
            } catch { refusals.append(error) }
        }
        // Fill local wire handlers after resolving the sites that issue calls.
        for (owner, fieldID, id) in wireSlots {
            let field = fields[fieldID.index]
            ownTakes.append((owner, fieldID, id, takes.count))
            bodies[id] = .init(name: field.name, parameters: [], fairness: .weak, body: [], span: field.span)
            takes.append(.init(name: Name(field.name.swift + ".takes", tla: (field.name.tla ?? field.name.swift) + "_takes"),
                field: fieldID, path: [], body: [], span: field.span))
        }

        // All process steps follow the queue takes, including those of nested members.
        var processList: [Model.Process] = []
        for (held, memberProcess, slots) in carriedTurns {
            do throws(Refusal) {
                let (carried, steps, calls) = try statements.carry(memberProcess, of: held, startingAt: slots.lowerBound, reset: reset, &scope)
                invocations += calls
                processList.append(carried)
                guard carried.steps.elementsEqual(slots), steps.count == slots.count else {
                    throw Refusal(message: "A carried turn lost its checked site.", span: memberProcess.span)
                }
                for (id, body) in zip(slots, steps) { bodies[id] = body }
            } catch { refusals.append(error) }
        }
        func readProcess(_ shape: ProcessReader.Shape, position: FieldID, sites: [Gate.OwnerSite]) {
            do throws(Refusal) {
                var (read, plan) = try processes.actions(shape, position: position, statements: actionReader, reset: reset, &scope)
                if shape.family != nil, !several, steps.isEmpty, holding.owned.isEmpty, reset.isEmpty, refinements.isEmpty,
                   case .success(let turns) = read {
                    (read, plan) = scope.reuseProcessFields(plan, actions: turns, position: position, in: &fields)
                }
                let finished = try processes.finished(shape, position: position, &scope)
                var own = Model.Process(name: shape.name, family: shape.family, position: position, positions: shape.positions,
                    steps: sites.map(\.action), finished: finished, span: expressions.span(shape.process))
                guard sites.count == plan.turns.count else {
                    throw expressions.refuse(shape.process, "Every process turn must retain its checked site.")
                }
                own.plan = plan
                for (site, turn) in plan.turns.enumerated() {
                    if let call = turn.call {
                        invocations.append(.init(call, turn: turn, process: own, site: site, action: own.steps[site]))
                    }
                }
                resolvedProcesses.append(own)
                let checked = try read.get()
                guard checked.count == sites.count else {
                    throw expressions.refuse(shape.process, "Every process site must have one checked action.")
                }
                resolvedSites += sites
                for (site, body) in zip(sites, checked) { bodies[site.action] = body }
                processList.append(own)
            } catch { refusals.append(error) }
        }

        for (entry, sites) in zip(ownProcesses, ownSites) {
            readProcess(entry.shape, position: entry.position, sites: sites)
        }
        // A missing sibling body can leave actions unresolved after the holder's
        // own positions, carried locals and reply slots have all been bound.
        if declarationOnly, header.isSystem, !refusals.isEmpty,
           !resolvedProcesses.isEmpty, resolvedProcesses.count == header.processes.count {
            resolvedStorage = Gate.DeclarationResult.canStoreFields(fields, processes: resolvedProcesses, system: true)
        }
        var actions = bodies.compactMap { $0 }
        guard actions.count == bodies.count else { return nil }
        if Model.actionOrder(actions, queries: Model.helperQueries(helpers.compactMap { $0 })) == nil {
            refusals.append(expressions.refuse(declaration.name, "Actions cannot ask whether each other is enabled in a cycle."))
            return nil
        }

        for invocation in invocations {
            do throws(Refusal) {
                guard let target = holding.owned["$" + invocation.service] else {
                    guard requirements[invocation.service] != nil else {
                        throw Refusal(message: "The linked call has no service bound to `\(invocation.service)`.", span: invocation.span)
                    }
                    pendingCalls.append(invocation)
                    continue
                }
                guard target.copies == nil else {
                    throw Refusal(message: "Name one linked service instance for this awaited call.", span: invocation.span)
                }
                let action = actions[invocation.action]
                let enqueue = try invocation.enqueue(to: target)
                actions[invocation.action] = .init(name: action.name, parameters: action.parameters, fairness: action.fairness,
                    body: enqueuing(enqueue, after: action.body), span: action.span,
                    fairnessProjection: action.fairnessProjection, result: action.result, isServiceReply: action.isServiceReply)
            } catch { refusals.append(error) }
        }
        // A carried handler named receive can already own e.g. relay_receive.
        // Keep authored names and wire identities, moving only generated labels.
        var deliveryNames = Set(actions.map { $0.name.tla ?? $0.name.unescapedSwift })
        var handlerNames: [String: String] = [:]
        for role in holding.linkedHandlers {
            guard let method = holding.handlers[role]?.declaration else { continue }
            do throws(Refusal) {
                let label = try ModelReader.rename(method.attributes, expressions) ?? method.name.text
                handlerNames[role] = label
                deliveryNames.insert(label)
            } catch { refusals.append(error) }
        }
        func deliveryLabel(_ proposed: String) -> String {
            var label = proposed
            while !deliveryNames.insert(label).inserted { label += "_" }
            return label
        }
        for (held, queue, index, takeIndex) in ownTakes {
            do throws(Refusal) {
                guard let queues = held.queues else { continue }
                let step = try queue == queues.inbox ? receive(held, queues, queue) : answer(held, queue)
                let action = try held.addressed(step)
                actions[index] = action
                let take = takes[takeIndex]
                takes[takeIndex] = .init(name: take.name, field: take.field, path: [], address: action.parameters.first,
                    body: acceptance(action.body), span: action.span)
            } catch { refusals.append(error) }
        }

        func receive(_ held: Held, _ queues: Held.Queues, _ inbox: FieldID) throws(Refusal) -> Model.Action {
            let at = fields[held.field.index].span
            let name = String(held.name.dropFirst())
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                let (message, taken) = try next(inbox, of: held, called: "message", at: at, &inner)
                var result: [Stmt] = []
                for (index, action) in held.member.model.actions.prefix(held.member.authored).enumerated().reversed() {
                    var arguments: [LocalID] = []
                    var bound: [Stmt] = []
                    for (position, parameter) in action.parameters.enumerated() {
                        let id = inner.bind(parameter.name.swift, parameter.type, at: at)
                        bound.append(.local(id, try built(at) { () throws(Expr.Malformed) in
                            try .caseField(message, index, position, at: at)
                        }, at))
                        arguments.append(id)
                    }
                    let part = try statements.carry(action, of: held, arguments: arguments,
                        returning: action.result.map { [$0] } ?? [], &inner)
                    var carried = bound + part.statements
                    if let result = part.values.first, let outbox = queues.outbox,
                       let caller = try queues.delivery.caller(in: message, action: index, at: at) {
                        let answer = try queues.delivery.reply(to: caller, action: index, value: result, at: at)
                        carried.append(try LinkedDelivery.enqueue(answer, to: held, queue: outbox, at: at))
                    }
                    if index + 1 == held.member.authored {
                        result = carried
                    } else {
                        var test = try built(at) { () throws(Expr.Malformed) in try Expr.isCase(message, index, at: at) }
                        test.reservation = .receive
                        result = [.branch(test, then: carried, else: result, at)]
                    }
                }
                return taken + result
            }
            return .init(name: Name("\(held.name).receive", tla: deliveryLabel("\(name)_receive")), parameters: [],
                fairness: .weak, body: body, span: at)
        }
        func answer(_ held: Held, _ outbox: FieldID) throws(Refusal) -> Model.Action {
            let at = fields[outbox.index].span
            let ordinary: ModelType.Enumeration? = held.member.outputs.flatMap { field in
                guard case .array(.enumeration(let events)) = held.member.model.fields[field.index].type else { return nil }
                return events
            }
            let method = holding.handlers[held.name]
            guard let delivery = held.queues?.delivery, let replies = delivery.outputs else {
                throw Refusal(message: "The linked service has no output cases.", span: at)
            }
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                func handler(_ output: Expr, _ inner: inout Scope) throws(Refusal) -> [Stmt] {
                    guard let method else { return [] }
                    let parameter = method.output
                    return try inner.block { (handlerScope: inout Scope) throws(Refusal) -> [Stmt] in
                        let id = handlerScope.bind((parameter.secondName ?? parameter.firstName).text, output.type, at: at)
                        var bound: [Stmt] = [.local(id, output, at)]
                        if let copies = held.copies, let speaker = method.speaker {
                            guard try types.read(speaker.type) == copies.type else {
                                throw expressions.refuse(speaker, "Name the sender with `from id: \(copies.type)`.")
                            }
                            let key = handlerScope.bind((speaker.secondName ?? speaker.firstName).text, copies.type, at: expressions.span(speaker))
                            bound.append(.local(key, .local(copies.key, copies.type, at: at), at))
                        }
                        var delivery = statements
                        delivery.holding.reservation = .delivery
                        let read = bound + (try delivery.read(method.body.statements, &handlerScope))
                        // A refusal leaves the output in the outbox, so it comes before the method's first write.
                        var progress = StmtReader.Progress(helpers: statements.helpers)
                        if let late = StmtReader.lateWhen(read, &progress, choices: false) { throw late }
                        return read
                    }
                }
                let (message, taken) = try next(outbox, of: held, called: "reply", at: at, &inner)
                if ordinary == replies { return taken + (try handler(message, &inner)) }
                var alternatives: [Stmt] = [.assertion(.bool(false, at: at), at)]
                if let ordinary {
                    for index in ordinary.cases.indices.reversed() {
                        let test = try built(at) { () throws(Expr.Malformed) in try Expr.isCase(message, index, at: at) }
                        let output = try delivery.authoredOutput(message, as: ordinary, tag: index, at: at)
                        alternatives = [.branch(test, then: try handler(output, &inner), else: alternatives, at)]
                    }
                }
                let recipients = try invocations.filter { "$" + $0.service == held.name }.map { invocation throws(Refusal) in
                    let site = try invocation.index(in: delivery)
                    let receivingScope = inner
                    return LinkedDelivery.Recipient(operation: invocation.operation, site: site, callSite: invocation.site,
                        resume: { value, identity throws(Refusal) in
                            try invocation.deliver(value, identity: identity, in: receivingScope)
                        })
                }
                alternatives = try delivery.dispatch(message, recipients: recipients, otherwise: alternatives, at: at)
                return taken + alternatives
            }
            let formal = handlerNames[held.name] ?? deliveryLabel(String(held.name.dropFirst()) + "_outputs")
            return .init(name: Name("\(held.name).outputs", tla: formal), parameters: [], fairness: .weak, body: body,
                span: method.map { expressions.span($0.declaration) } ?? at)
        }
        /// The front of a queue, bound to `called`, and the queue without it.
        func next(_ queue: FieldID, of held: Held, called: String, at: SourceSpan, _ inner: inout Scope) throws(Refusal) -> (Expr, [Stmt]) {
            let stored = fields[queue.index].type
            let type: ModelType
            if case .dictionary(_, let value) = stored { type = value } else { type = stored }
            let list = try built(at) { () throws(Expr.Malformed) in try held.queue(queue, type: type, at: at) }
            guard case .array(let element) = list.type else { throw Refusal(message: "A queue is a list.", span: at) }
            let id = inner.bind(called, element, at: at)
            let statements = try built(at) { () throws(Expr.Malformed) -> [Stmt] in
                [.when(try .apply(.intGreater, [try .apply(.arrayCount, [list], at: at), .int(0, at: at)], at: at), at),
                 .local(id, try .apply(.arraySubscript, [list, .int(0, at: at)], at: at), at),
                 try held.writing(.apply(.arrayRemovingFirst, [list], at: at), to: queue, at: at)]
            }
            return (.local(id, element, at: at), statements)
        }
        func built<T>(_ at: SourceSpan, _ make: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
            do { return try make() } catch { throw Refusal(message: "The reader built a malformed queue step: \(error.description).", span: at) }
        }
        // Every queue in this model's state, its own and its members', at any depth: the field it
        // is in, the path through records to it, and its room.
        // `link` names the model a queue is a mailbox of, as the holder's code names it; an outbox, which only its
        // member fills, has none.
        var rooms: [(field: FieldID, path: [Int], room: Int, link: String?)] = localWires.map { wire in
            (wire.field, [], wire.capacity, holding.owned[wire.role]?.queues?.inbox == wire.field ? wire.role : nil)
        }
        for held in holding.owned.values.sorted(by: { $0.field.index < $1.field.index }) {
            rooms += held.member.queues.map { (held.field, $0.path, $0.room, $0.link.map { "\(held.name).\($0)" }) }
        }
        let responseBodies: [String: [Stmt]]
        do { responseBodies = try actionReader.reservationHandlers(in: scope) } catch {
            refusals.append(error)
            return nil
        }
        var roomTargets = Set(rooms.map { MessageDestination.queue($0.field, path: $0.path) })
        let ownOutputs = fields.firstIndex(where: { $0.storage == .effects }).map(FieldID.init)
        if let ownOutputs { roomTargets.insert(.queue(ownOutputs, path: [])) }
        roomTargets.formUnion(holding.requiredLinks.keys.map(MessageDestination.requirement))
        let responses = Stmt.responseBounds(handlers: responseBodies, destinations: roomTargets, outputs: ownOutputs)
        // The carried actions already have physical field identities. Resolve copies
        // and synchronous sends once for admission, fairness and both projections.
        var admissions: [Int: LinkedDelivery.Admission] = [:]
        var messages: [[MessageDestination: Int]] = []
        do {
            for (index, action) in actions.enumerated() {
                let admission = try LinkedDelivery.Admission(action.body, responses: responses)
                admissions[index] = admission
                messages.append(admission?.most ?? Stmt.mostMessages(in: action.body, throughCopies: true, responses: responses))
            }
        } catch { refusals.append(error); return nil }
        // Bind the projected local before the authored guards, using the same physical
        // destinations and the same composed rows as admission and export.
        var publications: [PublicationCount] = []
        for id in batchReads.keys.sorted() {
            let action = actions[id]
            var bindings: [Stmt] = []
            for read in batchReads[id, default: []] {
                let count = messages[id][read.destination, default: 0]
                guard count < Int(Int32.max) else {
                    refusals.append(Refusal(message: "The publication bound is unresolved or unbounded.", span: read.span))
                    return nil
                }
                bindings.append(.local(read.id, .int(count, at: read.span), read.span))
                publications.append(PublicationCount(operation: action.name.unescapedSwift, path: read.path, count: count))
            }
            actions[id] = .init(name: action.name, parameters: action.parameters, fairness: action.fairness,
                body: bindings + action.body, span: action.span, fairnessProjection: action.fairnessProjection,
                result: action.result, isServiceReply: action.isServiceReply)
        }
        let linkSends = StrongFairness.linkSends(actions, messages: messages, rooms: rooms.map { ($0.field, $0.path, $0.link) },
            calls: invocations + pendingCalls)
        refusals += StrongFairness.refusals(actions, sends: linkSends, authored: steps, ownSteps: Set(resolvedProcesses.flatMap(\.steps)),
            next: header.nextFairness, at: expressions)
        var admitted = actions
        if !rooms.isEmpty {
            do throws(Refusal) {
                let at = expressions.span(declaration.name)
                // A queue inside copies is read as one queue for each copy: `[id: queue]`, as a linked copy's own is.
                func queue(_ field: FieldID, _ path: [Int]) throws(Refusal) -> Expr {
                    var value = Expr.field(field, fields[field.index].type, at: at)
                    for (index, position) in path.enumerated() {
                        let inner = value
                        if case .dictionary(let key, .record) = inner.type {
                            let id = scope.block { $0.bind("copy", key, at: at) }
                            let rest = Array(path[index...])
                            return try built(at) { () throws(Expr.Malformed) -> Expr in
                                var each = try Expr.apply(.dictValue, [inner, .local(id, key, at: at)], at: at)
                                for step in rest { each = try .recordField(each, step, at: at) }
                                return try .dictionaryFrom(id, over: .apply(.dictKeys, [inner], at: at), value: each, at: at)
                            }
                        }
                        value = try built(at) { () throws(Expr.Malformed) -> Expr in try .recordField(inner, position, at: at) }
                    }
                    return value
                }
                // Admission subtracts the complete bound from capacity. The invariant
                // uses the same predicate on the settled queue with no outstanding sends.
                func fits(_ list: Expr, capacity: Int) throws(Refusal) -> Expr {
                    func bound(_ queue: Expr) throws(Expr.Malformed) -> Expr {
                        let count = try Expr.apply(.arrayCount, [queue], at: at)
                        return try .apply(.intLessOrEqual, [count, .int(capacity, at: at)], at: at)
                    }
                    guard case .dictionary(let key, _) = list.type else {
                        return try built(at) { () throws(Expr.Malformed) in try bound(list) }
                    }
                    let id = scope.block { $0.bind("recipient", key, at: at) }
                    return try built(at) { () throws(Expr.Malformed) -> Expr in
                        let address = Expr.local(id, key, at: at)
                        let keys = try Expr.apply(.dictKeys, [list], at: at)
                        let queue = try Expr.apply(.dictValue, [list, address], at: at)
                        return try .quantified(.allSatisfy, id, over: keys, body: bound(queue), at: at)
                    }
                }
                admitted = try actions.indices.map { (index: Int) throws(Refusal) -> Model.Action in
                    let action = actions[index]
                    let changed = Stmt.assigned(in: action.body)
                    let most = messages[index]
                    var waits: [Stmt] = []
                    var selected: [Stmt] = []
                    var checks: [Stmt] = []
                    for (field, path, room, _) in rooms {
                        let destination = MessageDestination.queue(field, path: path)
                        guard changed.contains(field) || most[destination] != nil else { continue }
                        let list = try queue(field, path)
                        if case .array = list.type {
                            if let adding = most[destination], adding > 0 {
                                if adding > room, path.isEmpty {
                                    let link = fields[field.index].name.swift
                                    // A step that needs more room than its link can ever hold never runs, so a claim that
                                    // it would break is never tested. That is a build error, not a warning.
                                    func refusal(_ count: Int, for input: String? = nil) -> Refusal {
                                        let operation = input.map { " for `\($0)`" } ?? ""
                                        return Refusal(message: "`\(action.name.swift)`\(operation) can add \(count) messages to `\(link)`, "
                                            + "which holds \(room), so it could never run: give the link room for \(count) or send fewer in "
                                            + "one step.", span: action.span)
                                    }
                                    if let dispatch = admissions[index], case .enumeration(let inputs) = dispatch.head.type {
                                        for (input, row) in zip(inputs.cases, dispatch.operations) {
                                            if let count = row[destination], count > room {
                                                refusals.append(refusal(count, for: input.name))
                                            }
                                        }
                                    } else {
                                        refusals.append(refusal(adding))
                                    }
                                }
                                if let dispatch = admissions[index],
                                   dispatch.operations.contains(where: { $0[destination, default: 0] != adding }) {
                                    // The head is bound only on a nonempty queue. Consult it
                                    // before removing anything, including a send to this inbox.
                                    var permitted = Expr.bool(false, at: at)
                                    for (tag, row) in dispatch.operations.enumerated().reversed() {
                                        let count = row[destination, default: 0]
                                        let guardForInput = count == 0 ? Expr.bool(true, at: at) : try fits(list, capacity: room - count)
                                        permitted = try built(at) { () throws(Expr.Malformed) in
                                            try .conditional(.isCase(dispatch.head, tag, at: at), guardForInput, permitted, at: at)
                                        }
                                    }
                                    selected.append(.when(permitted, at))
                                    continue
                                }
                                waits.append(.when(try fits(list, capacity: room - adding), at))
                            }
                            continue
                        }
                        checks.append(.when(try fits(list, capacity: room), at))
                    }
                    var body = action.body
                    if let dispatch = admissions[index], !selected.isEmpty {
                        body.insert(contentsOf: selected, at: dispatch.afterHead)
                    }
                    return .init(name: action.name, parameters: action.parameters, fairness: action.fairness,
                        body: waits + body + checks, span: action.span,
                        fairnessProjection: action.fairnessProjection, result: action.result, isServiceReply: action.isServiceReply)
                }
                // The members' queues are held by their own carried claims.
                var within: [Expr] = []
                for (field, path, room, _) in rooms where path.isEmpty {
                    let list = try queue(field, path)
                    within.append(try fits(list, capacity: room))
                }
                if var all = within.first {
                    for next in within.dropFirst() {
                        let sum = all
                        all = try built(at) { () throws(Expr.Malformed) -> Expr in try .apply(.and, [sum, next], at: at) }
                    }
                    claims.append(.init(name: Name("NoQueueOverfill"), role: .invariant, condition: all, span: at,
                        origin: .scheduler))
                }
            } catch { refusals.append(error) }
        }

        var promises: [Model.FairnessGroup] = []
        do throws(Refusal) {
            for (body, check) in groups {
                scope.parameters = []
                promises.append(try expressions.fairnessRule(body, check: check, parameter: nil, actions: actions, &scope))
            }
            for (function, check) in fairnessFunctions {
                let parameters = try domains(header.parameters(of: function, in: declaration))
                guard parameters.count == 1, let parameter = parameters.first, let body = function.body else {
                    throw expressions.refuse(function, "A fairness method takes one participant.")
                }
                if case .members(let values) = parameter.domain, !readsOnlyValues(values) {
                    throw expressions.refuse(function, "The population of a fairness group stays fixed.")
                }
                promises.append(try expressions.fairnessRule(body.statements, check: check, parameter: parameter,
                    actions: actions, &scope))
            }
            let eligible = Set(promises.flatMap { group -> [Int] in
                if case .each = group.target { return group.actions }
                return []
            }).union(actions.indices.filter { [.weakEach, .strongEach].contains(actions[$0].fairness) })
            // A promise binds the entire call, including payloads after the participant. A fair action's promise is
            // made for a fixed set of calls too, so its values cannot read the state either.
            for index in actions.indices where eligible.contains(index) || actions[index].fairness != .none {
                for parameter in actions[index].parameters {
                    if case .members(let values) = parameter.domain, !readsOnlyValues(values) {
                        throw Refusal(message: Gate.fixedFairnessDomain(parameter.name.unescapedSwift), span: parameter.span)
                    }
                }
            }
            for group in promises where group.target == .excluding && !Set(group.actions).isSubset(of: eligible) {
                throw Refusal(message: "Exclude only actions covered by fairness for each participant.", span: group.span)
            }
            for group in promises where group.strong {
                if let refusal = StrongFairness.refusal(group, actions: actions, sends: linkSends) { throw refusal }
            }
        } catch { refusals.append(error) }
        if let refusal = SymmetryDomains(settings: settings, constants: constants).refusal(symmetries) { refusals.append(refusal) }
        checkHelpers()
        for name in scope.specializations.templates.keys.sorted() where scope.specializations.counts[name] == nil {
            if let unused = scope.specializations.templates[name] {
                refusals.append(expressions.refuse(unused.name, "Call `\(name)` with concrete arguments so its body can be checked."))
            }
        }
        guard refusals.isEmpty else { return nil }
        do {
            // One pool of ids for each model held in copies, sized by the bound given for its property; and the pools of
            // the members, whose ids the holder's state holds too.
            var pools: [Model.Pool] = []
            for declared in owned {
                var needed = declared.member.model.pools
                if declared.copies {
                    let role = declared.queues == nil ? declared.name : String(declared.name.dropFirst())
                    needed.append(.init(model: declared.member.model.name.swift, size: copies[role]))
                }
                for pool in needed {
                    if let other = pools.first(where: { $0.model == pool.model }) {
                        guard other.size == pool.size else {
                            throw Refusal(message: "Two properties hold copies of `\(pool.model)`; give them the same bound.",
                                span: expressions.span(declared.node))
                        }
                    } else { pools.append(pool) }
                }
            }
            // Read alone, a model does not see the copies whose ids it takes (an own part's are blanked out with its
            // members, or another model holds them): each id parameter gets a pool of no bound, as an app's ids have.
            if declarationOnly {
                for action in actions {
                    for parameter in action.parameters {
                        guard case .wholeType = parameter.domain, case .identifier(let model) = parameter.type,
                              !pools.contains(where: { $0.model == model }) else { continue }
                        pools.append(.init(model: model, size: nil))
                    }
                }
            }
            // The author's struct is the state, so Swift hashes every value it holds. An enum with payloads is
            // `Hashable` only when it says so. A generic model's own enums get their witnesses from its parameters.
            if declaration.genericParameterClause == nil,
               let (name, span) = fields.lazy.compactMap({ field in
                   field.type.payloadEnums.first { expressions.enums[$0]?.isHashable == false }.map { ($0, field.span) }
               }).first {
                throw Refusal(.unhashableState(name), span: span)
            }
            // A Swift `Set` or `Dictionary` keeps two cases that are one formal value apart, where the check keeps one.
            let typed = fields.map { ($0.type, $0.span) } + settings.map { ($0.type, $0.span) }
                + actions.flatMap { $0.parameters.map { ($0.type, $0.span) } }
            if let (_, span) = typed.first(where: { !$0.0.collectsFormally }) {
                throw Refusal(message: "A Set or Dictionary here holds an enum with two cases written the same outside "
                    + "Swift: Swift would keep both where the check keeps one. Give each case a distinct spelling.", span: span)
            }
            // Checked on its own, a model admits each step over every queue in its state. Held by
            // another model, its steps are the holder's, which admits them over the whole step.
            func made(_ actions: [Model.Action]) throws -> Model {
                try Model(name: name, span: expressions.span(declaration), constants: constants, fields: fields, locals: scope.locals,
                    helpers: helpers.compactMap { $0 }, actions: actions, claims: claims, temporals: temporals, settings: settings,
                    takes: takes, processes: processList, refinements: refinements, symmetries: symmetries,
                    nextFairness: header.nextFairness, fairnessGroups: promises, pools: pools, keyParameters: header.keyParameters,
                    memberOffers: memberOffers)
            }
            for (index, action) in actions.enumerated() {
                guard let request = StmtReader.firstRequest(in: action.body) else { continue }
                if let late = StmtReader.refusalAfterRequest(in: action.body) { throw late }
                // A fair synchronous call must not exclude an unhelpful response
                // merely because that response leaves the whole step unchanged.
                if action.fairness != .none, !StmtReader.Progress.mustMove(action.body) {
                    throw Refusal(message: "A fair action may not ask a service answered in place, for now: the check "
                        + "would assume the service eventually gives the reply the claim needs. Remove `@Fair`.",
                        span: request)
                }
                if action.result != nil {
                    throw Refusal(message: "An action that asks a service returns nothing, for now: keep the reply in "
                        + "the model's state, and read it there.", span: request)
                }
                let queue = ownTakes.first { $0.2 == index }?.1
                if let reason = StmtReader.inPlaceRefusal(action.body, receiving: queue) {
                    throw Refusal(message: "This action asks a service, so it runs once, in place, when the app takes it. "
                        + reason.message, span: reason.span == request ? request : reason.span)
                }
            }
            let model = try made(admitted)
            if let pendingFields {
                // A send or a take reads its own queue. Reject only an authored
                // helper reaching a queue, including through another helper.
                let queues = Set(pendingFields.map { $0.field.index })
                let reads = model.helperReads
                for action in model.actions where action.calledHelpers.contains(where: { !reads[$0].isDisjoint(with: queues) }) {
                    throw Refusal(.wireObservationThroughHelper(action.name.swift), span: action.span)
                }
            }
            // Every link the model's own steps can send on, by its property's name (`svc` for `@Linked var svc`), and
            // the most each action sends there, zero included: a missing bound is never treated as zero.
            let links = rooms.filter(\.path.isEmpty).compactMap { room in room.link.map { (room.field, String($0.drop { $0 == "$" })) } }
            var routes = Dictionary(links.map { (MessageDestination.queue($0.0, path: []), $0.1) },
                uniquingKeysWith: { first, _ in first })
            for link in holding.requiredLinks.keys { routes[.requirement(link)] = link }
            var member = Member(try made(actions), actions: steps, outputGraph: outputGraph)
            member.loadsOwnedState = settings.isEmpty && holding.owned.values.allSatisfy { $0.member.loadsOwnedState }
            unloadableRoles = Set(holding.owned.values.filter { !$0.member.loadsOwnedState }.map(\.name))
            member.bindObservations(of: model)
            member.pairedCopies = try CopyLifetime.checkedPairs(roles, in: member)
            member.roomWaits = carriedWaits.union(scope.roomWaits)
            member.queries = queries
            member.enabledSites = expressions.selectedTurns
            member.queriedSites = expressions.selectedTurns.filter { queriedTurns.contains($0.site.action) }
            // The held-turn descriptor numbers the holder's own box first, then its roles
            // in declaration order. The holding map itself has no iteration order.
            let hasOwnPart = !steps.isEmpty || !ownProcesses.isEmpty || !handlers.isEmpty
            let ownedRoles = ownedHeld.sorted { $0.field.index < $1.field.index }.map { ($0.name, $0.member.effects) }
            // The same layout drives generated wires and these local takes. Network
            // sites distinguish owner turns (box 0), wires (box -1), and member
            // positions in declaration order. Locate a carried operation by its
            // original action index, before the enclosing owner resolves aliases.
            var networkSites: [Int: OperationEffects.Turn]?
            if !requirements.isEmpty || roles.contains(where: { $0.queues != nil || $0.member.effects?.network != nil }) {
                var sites: [Int: OperationEffects.Turn] = [:]
                for (offset, item) in wireSlots.enumerated() {
                    sites[item.2] = .init(roles: [], boxes: [-1], number: offset + 1)
                }
                for (offset, site) in ownSites.joined().enumerated() {
                    sites[site.action] = .init(roles: [], boxes: [0], number: offset + 1)
                }
                let positions = Dictionary(uniqueKeysWithValues: roles.enumerated().map { ($0.element.name, $0.offset + 1) })
                func carry(_ held: Held, _ original: Int, _ action: Int) throws(Refusal) {
                    guard let box = positions[held.name], let child = held.member.effects?.sites[original] else {
                        throw Refusal(message: "A carried step has no checked delivery or turn site.", span: actions[action].span)
                    }
                    sites[action] = .init(roles: [held.name] + child.roles, boxes: [box] + child.boxes, number: child.number)
                }
                for (held, slots) in inheritedTakes {
                    for (offset, slot) in slots.enumerated() { try carry(held, held.member.authored + offset, slot) }
                }
                for (held, process, slots) in carriedTurns {
                    for (step, slot) in zip(process.steps, slots) { try carry(held, step, slot) }
                }
                networkSites = sites
            }
            member.responses = responses
            if holding.requiredLinks.count > 1 { member.responseBodies = responseBodies }
            let withoutInbox = roles.compactMap { role -> String? in
                guard let queues = role.queues, queues.inbox == nil else { return nil }
                return String(role.name.drop { $0 == "$" })
            }
            var outboxes: [FieldID: String] = [:]
            for wire in localWires {
                if case .output = wire.route { outboxes[wire.field] = wire.role }
            }
            // Carry each scalar inbox's physical address across owned boundaries.
            // Dictionary queues are addressed by the selected copy at the send.
            var inboxes: [MessageDestination: [Int]] = [:]
            for (box, role) in roles.enumerated() where role.copies == nil {
                if let inbox = role.queues?.inbox {
                    inboxes[.queue(inbox, path: [])] = [box]
                } else if role.queues == nil {
                    for queue in role.member.queues {
                        if let child = queue.inbox {
                            inboxes[.queue(role.field, path: queue.path)] = [box] + child
                        }
                    }
                }
            }
            let effects = OperationEffects(member.model, outputs: member.outputs, routes: routes, outboxes: outboxes,
                nested: inboxes.filter { $0.value.count > 1 },
                withoutInbox: Set(withoutInbox), messages: messages, networkSites: networkSites,
                deliveries: admissions.mapValues { dispatch in dispatch.inputOrder.map { dispatch.operations[$0] } }, roles: ownedRoles,
                own: hasOwnPart, pending: Dictionary(pendingCalls.map { ($0.action, $0.service) }, uniquingKeysWith: { first, _ in first }))
            member.effects = effects
            member.publicationCounts = publications
            member.memberSettings = memberSettings
            member.settingPaths = suppliedPaths
            member.directSettings = directSettings
            member.suppliedRoles = suppliedRoles
            member.payloadTypes = header.valueParameters.compactMap { boundValues[$0] }
            if !header.modelParameters.isEmpty {
                for parameter in header.modelParameters {
                    guard let target = members[parameter] else { continue }
                    member.boundSurface[target.requests.name] = .enumeration(target.requests)
                    member.boundSurface[target.replies.name] = .enumeration(target.replies)
                }
                for item in nested where !item.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }) {
                    if let type = expressions.enums[item.name.text] {
                        member.boundSurface[name.unescapedSwift + "." + Name.unescaped(item.name.text)] = .enumeration(type.type)
                    }
                }
                for item in ownStructs where !item.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }) {
                    if let type = expressions.records[item.name.text] {
                        member.boundSurface[name.unescapedSwift + "." + Name.unescaped(item.name.text)] = .record(type)
                    }
                }
            }
            member.ownedRoles = Set(ownedHeld.map(\.name))
            member.requirements = requirements
            member.pendingCalls = pendingCalls
            member.queues = rooms.compactMap { room in
                guard let position = member.positions[room.field.index] else { return nil }
                return ([position] + room.path, room.room, room.link, inboxes[.queue(room.field, path: room.path)])
            }
            // A model that holds members keeps no outputs in its state: what it says leaves it.
            guard !owned.isEmpty, let outputs = member.outputs else {
                return Read(model: model, member: member, claimIndices: claimIndices, effects: effects)
            }
            if let claim = claims.first(where: { $0.condition.readFields.contains(outputs.index) }) {
                throw Refusal(message: "A model with members keeps no outputs in its state, so a claim cannot read them.", span: claim.span)
            }
            return Read(model: try model.withoutField(outputs), member: member, claimIndices: claimIndices, effects: effects)
        } catch let error as Expr.Malformed {
            // The reader built something the model's own checks reject: a defect here, reported
            // at the struct so it is not lost.
            refusals.append(expressions.refuse(declaration.name, "The reader produced an inconsistent model: \(error.description)."))
        } catch let error as Refusal {
            refusals.append(error)
        } catch {}
        return nil
    }

    static func rename(_ attributes: AttributeListSyntax, _ expressions: ExprReader) throws(Refusal) -> String? {
        try spellings(attributes, expressions, acceptsLabel: false).formal
    }

    private static func propertyName(
        _ swift: String, _ attributes: AttributeListSyntax, _ expressions: ExprReader
    ) throws(Refusal) -> Name {
        let names = try spellings(attributes, expressions, acceptsLabel: true)
        return Name(swift, tla: names.formal, displayLabel: names.label)
    }

    private static func spellings(
        _ attributes: AttributeListSyntax, _ expressions: ExprReader, acceptsLabel: Bool
    ) throws(Refusal) -> (formal: String?, label: String?) {
        do { return try Gate.spellings(attributes, acceptsLabel: acceptsLabel) } catch {
            var refusal = expressions.refuse(error.source, error.reason)
            refusal.evidence = .local
            throw refusal
        }
    }
}

/// `enqueue` at the end of `body`. A carried turn ends in an `if` whose arms each hold the rest of the turn, with the
/// request arguments bound inside them, so the request goes at the end of each arm.
private func enqueuing(_ enqueue: Stmt, after body: [Stmt]) -> [Stmt] {
    guard case .branch(let test, let yes, let no, let at)? = body.last else { return body + [enqueue] }
    return body.dropLast() + [.branch(test, then: enqueuing(enqueue, after: yes), else: enqueuing(enqueue, after: no), at)]
}

extension ModelReader {
    /// Every `Type.name` this declaration writes, as `"Type.name"`.
    static func typeMemberReads(in declaration: StructDeclSyntax) -> Set<String> {
        var found: Set<String> = []
        var pending: [Syntax] = [Syntax(declaration)]
        while let node = pending.popLast() {
            if let access = node.as(MemberAccessExprSyntax.self), let base = access.base?.as(DeclReferenceExprSyntax.self) {
                found.insert("\(base.baseName.text).\(access.declName.baseName.text)")
            }
            pending.append(contentsOf: node.children(viewMode: .sourceAccurate))
        }
        return found
    }
}

private extension ModelType {
    /// The enums with payloads inside this type, by name, outermost first. A recursive enum is named, not entered.
    var payloadEnums: [String] {
        switch self {
        case .set(let inner), .array(let inner), .optional(let inner): inner.payloadEnums
        case .dictionary(let key, let value), .totalMap(let key, let value): key.payloadEnums + value.payloadEnums
        case .record(let declared): declared.fields.flatMap(\.type.payloadEnums)
        case .enumeration(let declared):
            declared.cases.contains { !$0.fields.isEmpty }
                ? [declared.name] + declared.cases.flatMap { $0.fields.flatMap(\.type.payloadEnums) } : []
        case .bool, .int, .string, .range, .recursiveEnum, .identifier, .key: []
        }
    }
}

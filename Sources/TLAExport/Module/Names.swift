import SwiftTLACheckedModel
import SwiftTLAFormalStrings

/// The TLA+ identifier of every declaration in one module. This is the only place a name for
/// the output is decided, and the only source of `TLAName` values in the export.
struct Names {
    let module: TLAName
    let constants: [TLAName]
    let modelValueSymbols: [String: TLAName]
    let modelValues: [TLAName]
    /// Nil must differ from every authored constant, including a model value named `None`.
    let none: TLAName
    let fields: [TLAName]
    let settings: [TLAName]
    let keys: [TLAName]
    /// The pool of ids of each model held in copies: `LightIDs`.
    let pools: [TLAName]
    let poolDefinitions: [Model.Pool]
    let locals: [TLAName]
    let helpers: [TLAName]
    let helperParameters: [[TLAName]]
    /// `<helper>_defined`: the condition under which the helper runs without a Swift trap.
    let helpersDefined: [TLAName]
    let actions: [TLAName]
    let symmetries: [TLAName]
    let groups: [TLAName]
    let parameters: [[TLAName]]
    let claims: [TLAName]
    let unreached: [Int: TLAName]
    let temporals: [TLAName]
    let temporalParameters: [[TLAName]]
    let temporalsDefined: [TLAName]
    /// `<action>_defined` and `<claim>_defined`: the invariant that the action or claim runs
    /// without a Swift trap. Used only where a trap is possible.
    let actionsDefined: [TLAName]
    let claimsDefined: [TLAName]
    /// Each queue's take (`chime_inbox_takes`), which `NoUnacceptedMessage` asks is possible.
    let takes: [TLAName]
    /// Each `@Refinement`: the property TLC checks, the target's module seen through the
    /// mapping, and when the mapping can trap, the invariant that it does not.
    let refinements: [TLAName]
    let refinementTargets: [TLAName]
    let refinementStates: [TLAName]
    let refinementsDefined: [TLAName]

    // Names the export defines itself. An authored name always survives unchanged; when one
    // of these is taken by the author (a port's own `TypeOK`, say), the export's moves aside.
    let initial: TLAName
    let next: TLAName
    let specification: TLAName
    let variables: TLAName
    let replyWitnesses: [TLAName: TLAName]
    let typeInvariant: TLAName
    /// The step that keeps everything as it is once every process has returned.
    let terminating: TLAName
    /// `NoUnacceptedMessage`: the receiver of each nonempty queue can take its front message.
    let unaccepted: TLAName
    /// `NoStuckMailbox`: while a queue holds a message, some step can run.
    let stuck: TLAName
    /// Every name the module declares at its top level.
    let declared: Set<String>

    /// `base`, or `base` with underscores added until no declaration has that name.
    func fresh(_ base: String) -> TLAName {
        var text = base
        while declared.contains(text) { text += "_" }
        return TLAName(known: text)
    }

    /// The position variable in `{xs[i] : i \in DOMAIN xs}`, and the id a copy's take receives.
    let position: TLAName
    /// Every name the module uses, so a name made later is new.
    let taken: Set<String>

    /// An INSTANCE shares the pool for each MemberID type with the enclosing check.
    private static func pools(in model: Model) throws(ExportDefect) -> [Model.Pool] {
        var result = model.pools
        for refinement in model.refinements {
            for pool in try pools(in: refinement.target) {
                guard let index = result.firstIndex(where: { $0.model == pool.model }) else {
                    result.append(pool)
                    continue
                }
                if let size = pool.size, let other = result[index].size, size != other {
                    throw ExportDefect("Conflicting pool sizes for MemberID<\(pool.model)>")
                }
                if result[index].size == nil { result[index] = pool }
            }
        }
        return result
    }

    init(_ model: Model) throws(ExportDefect) {
        func name(_ name: Name) throws(ExportDefect) -> TLAName {
            let text = name.tla ?? name.swift
            guard let checked = TLAName(text) else { throw ExportDefect("`\(text)` is not a TLA+ identifier") }
            return checked
        }
        func names(_ list: [Name]) throws(ExportDefect) -> [TLAName] {
            var result: [TLAName] = []
            for item in list { result.append(try name(item)) }
            return result
        }
        let definitions = try Self.pools(in: model)
        // A stored property of a struct is a record field. Checked here once, so the rest of
        // the export can take these names as given.
        func properties(_ type: ModelType) throws(ExportDefect) {
            switch type {
            case .bool, .int, .string, .range, .recursiveEnum: break
            case .key(let key):
                guard model.keyParameters.contains(key) else { throw ExportDefect("Unknown key parameter \(key)") }
            case .identifier(let member):
                guard definitions.contains(where: { $0.model == member }) else {
                    throw ExportDefect("Missing pool for MemberID<\(member)>")
                }
            case .enumeration(let declared):
                if let tag = declared.tagField, TLAName(tag) == nil { throw ExportDefect("Invalid tag field \(tag)") }
                for item in declared.cases where declared.tagged {
                    guard declared.tagField != nil || TLAName(item.text) != nil else { throw ExportDefect("Invalid case name \(item.text)") }
                    try properties(.record(.init(name: item.name, fields: item.fields)))
                }
            case .set(let inner), .array(let inner), .optional(let inner): try properties(inner)
            case .dictionary(let key, let value), .totalMap(let key, let value):
                try properties(key)
                try properties(value)
            case .record(let declared):
                var keys: Set<String> = []
                for field in declared.fields {
                    guard keys.insert(Name.unescaped(field.name)).inserted else { throw ExportDefect("Duplicate record field \(field.name)") }
                    guard DeclarationNames.isFormalIdentifier(Name.unescaped(field.name)) else {
                        throw ExportDefect("Invalid record field \(field.name)")
                    }
                    try properties(field.type)
                }
            }
        }
        for field in model.fields { try properties(field.type) }
        for setting in model.settings { try properties(setting.type) }
        let spelling = model.name.tla ?? model.name.swift
        guard let header = TLAName(module: spelling) else { throw ExportDefect("`\(spelling)` is not a TLA+ module name") }
        module = header
        constants = try names(model.constants.map(\.name))
        let wantedFields = try Self.declarations(model.fields.map(\.name), role: .field)
        settings = try Self.declarations(model.settings.map(\.name), role: .setting,
            reserving: Set(model.fields.compactMap(\.name.tla)))
        keys = try Self.declarations(model.keyParameters.map { Name($0) }, role: .setting)
        poolDefinitions = definitions
        pools = try names(definitions.map { Name($0.model + "IDs") })
        symmetries = try names(model.symmetries.map(\.name))
        groups = try names(model.fairnessGroups.map(\.name))
        actions = try Self.declarations(model.actions.map(\.name), role: .action)
        takes = try names(model.takes.map(\.name))
        var wantedHelpers = try Self.declarations(model.helpers.map(\.name), role: .helper)
        let propertyNames = model.claims.map(\.name) + model.temporals.map(\.name) + model.refinements.map(\.name)
        let declarations = [Prelude.names, constants, keys, settings, pools, actions, takes, symmetries, groups, wantedFields, wantedHelpers]
        let behaviorReservations = Set(declarations.flatMap { $0 }.map(\.text)).union(model.modelValueNames)
        let preservesRefinement = model.refinements.contains { ($0.name.tla ?? $0.name.unescapedSwift) == "Spec" }
        let behavior = DeclarationNames.behaviorOperatorName(
            preservingRefinementSpec: model.processes.isEmpty && preservesRefinement,
            reserving: behaviorReservations, avoiding: Set(propertyNames.map { $0.tla ?? $0.unescapedSwift }))
        let properties = try Self.declarations(propertyNames, role: .property, specification: behavior)
        claims = Array(properties.prefix(model.claims.count))
        temporals = Array(properties.dropFirst(model.claims.count).prefix(model.temporals.count))
        temporalsDefined = temporals.map { TLAName(known: $0.text + "_defined") }
        actionsDefined = actions.map { TLAName(known: $0.text + "_defined") }
        claimsDefined = claims.map { TLAName(known: $0.text + "_defined") }
        // The parser accepts TRUE and the other predefined names as identifiers.
        // An exact refinement name must not replace their standard definitions.
        for refinement in model.refinements {
            let text = refinement.name.tla ?? refinement.name.swift
            guard TLAName(text) != nil else { throw ExportDefect("`\(text)` is not a TLA+ identifier") }
            if DeclarationNames.tlaPredefinedIdentifierNames.contains(text) {
                throw ExportDefect("`\(text)` is a predefined TLA+ name")
            }
        }
        refinements = Array(properties.suffix(model.refinements.count))
        refinementsDefined = refinements.map { TLAName(known: $0.text + "_defined") }
        var authored: [TLAName] = []
        let declaredLists = [
            Prelude.names, constants, keys, settings, pools, actions, claims, actionsDefined, claimsDefined, temporals,
            temporalsDefined, takes, refinements, refinementsDefined, groups, symmetries,
            symmetries.isEmpty ? [] : [TLAName(known: "Permutations")]
        ]
        for list in declaredLists {
            authored += list
        }
        // Swift permits a helper and an action to overload one another. Keep the
        // externally visible action name and reserve both operators for the helper.
        func defined(_ name: TLAName) -> TLAName { TLAName(known: name.text + "_defined") }
        let actionNames = Set(actions)
        var reservedHelpers = Set(authored + wantedFields + wantedHelpers + wantedHelpers.map(defined))
        for index in wantedHelpers.indices where model.helpers[index].name.tla == nil && actionNames.contains(wantedHelpers[index]) {
            var candidate = wantedHelpers[index]
            repeat {
                candidate = TLAName(known: candidate.text + "_")
            } while reservedHelpers.contains(candidate) || reservedHelpers.contains(defined(candidate))
            wantedHelpers[index] = candidate
            reservedHelpers.insert(candidate)
            reservedHelpers.insert(defined(candidate))
        }
        helpers = wantedHelpers
        helpersDefined = helpers.map(defined)
        authored += helpers + helpersDefined
        // The configuration gives a model value its exact formal spelling. Its module
        // identifier can move aside when that spelling already names a declaration.
        let atoms = Set(model.keyDomains.values.flatMap { $0 }.compactMap { atom -> String? in
            if case .modelValue(let name) = atom { name } else { nil }
        })
        let tokens = model.modelValueNames.union(atoms).sorted()
        var symbols: [String: TLAName] = [:]
        var used = Set(authored + wantedFields)
        for token in tokens {
            if atoms.contains(token) && (!DeclarationNames.isFormalIdentifier(token) || ["TRUE", "FALSE"].contains(token)) {
                throw ExportDefect("Invalid model value \(token)")
            }
            let alias = atoms.contains(token) || DeclarationNames.tlcDirectives.contains(token)
            var symbol = try name(Name(alias ? "__SwiftTLAKey_" + token : token))
            while !used.insert(symbol).inserted { symbol = TLAName(known: symbol.text + "_") }
            symbols[token] = symbol
        }
        var nilValue = Prelude.none
        while used.contains(nilValue) || symbols[nilValue.text] != nil {
            nilValue = TLAName(known: nilValue.text + "_")
        }
        none = nilValue
        authored.append(nilValue)
        modelValueSymbols = symbols
        modelValues = tokens.compactMap { symbols[$0] }
        authored += modelValues
        let fieldNames = zip(wantedFields, model.fields).map { ($0.text, $1.name.tla != nil, $1.storage) }
        var spelled: [TLAName] = []
        for spelling in Name.fieldSpellings(fieldNames, reserving: Set(authored.map(\.text))) {
            guard let name = TLAName(spelling) else { throw ExportDefect("the state field spelling '\(spelling)' is not a TLA+ name") }
            spelled.append(name)
        }
        fields = spelled
        authored += fields
        guard Set(authored).count == authored.count else { throw ExportDefect("two declarations share a TLA+ name") }
        declared = Set(authored.map(\.text))

        // A parameter, a `let` and a bound variable are seen only inside their definition, and
        // SANY refuses one that is also a definition. So such a name moves aside.
        var wantedLocals = try Self.declarations(model.locals.map(\.name), role: .binder)
        var perHelper: [[TLAName]] = []
        for helper in model.helpers { perHelper.append(try Self.declarations(helper.parameters.map(\.name), role: .binder)) }
        var perAction: [[TLAName]] = []
        for action in model.actions { perAction.append(try Self.declarations(action.parameters.map(\.name), role: .binder)) }
        var perTemporal: [[TLAName]] = []
        for temporal in model.temporals { perTemporal.append(try Self.declarations(temporal.parameters.map(\.name), role: .binder)) }
        let inner = wantedLocals + perAction.flatMap { $0 } + perHelper.flatMap { $0 } + perTemporal.flatMap { $0 }
        var taken = Set((authored + inner).map(\.text))
        let declared = Set(authored)
        func aside(_ list: inout [TLAName]) {
            for index in list.indices where declared.contains(list[index]) {
                var suffix = 2
                while taken.contains("\(list[index].text)\(suffix)") { suffix += 1 }
                list[index] = TLAName(known: "\(list[index].text)\(suffix)")
                taken.insert(list[index].text)
            }
        }
        aside(&wantedLocals)
        for index in perHelper.indices { aside(&perHelper[index]) }
        for index in perAction.indices { aside(&perAction[index]) }
        for index in perTemporal.indices { aside(&perTemporal[index]) }
        temporalParameters = perTemporal
        locals = wantedLocals
        helperParameters = perHelper
        parameters = perAction
        func own(_ wanted: String) -> TLAName {
            var name = wanted
            var suffix = 2
            while taken.contains(name) {
                name = "\(wanted)\(suffix)"
                suffix += 1
            }
            taken.insert(name)
            return TLAName(known: name)
        }
        initial = own("Init")
        next = own("Next")
        specification = own(behavior)
        variables = own("vars")
        typeInvariant = own("TypeOK")
        terminating = own("Terminating")
        unaccepted = own("NoUnacceptedMessage")
        stuck = own("NoStuckMailbox")
        position = own("i")
        refinementTargets = refinements.map { own($0.text + "_target") }
        refinementStates = refinements.map { own($0.text + "_state") }
        var probes: [Int: TLAName] = [:]
        for (index, claim) in model.claims.enumerated() where claim.role == .reachable {
            probes[index] = own(claims[index].text + "_unreached")
        }
        unreached = probes
        var witnesses: [TLAName: TLAName] = [:]
        for (index, action) in model.actions.enumerated()
        where action.isServiceReply && action.fairness != .none && Self.mayStutter(action) {
            witnesses[actions[index]] = own(actions[index].text + "_reply")
        }
        replyWitnesses = witnesses
        self.taken = taken
    }
}

extension Names {
    /// Whether a fair service reply can leave every variable as it was. Only then does fairness need a hidden bit that
    /// the reply flips, so that the reply is a step TLC sees; a reply that always moves its process needs none, and the
    /// bit would only add states the Swift checker doesn't have. The reply is possible where its process waits at one
    /// position (its first test); it can stay only if some way through it doesn't move the process elsewhere.
    static func mayStutter(_ action: Model.Action) -> Bool {
        func position(_ value: Expr) -> (field: FieldID, case: Int)? {
            switch value.kind {
            case .apply(.equal, let operands) where operands.count == 2:
                guard case .enumCase(let index, _) = operands[1].kind else { return nil }
                switch operands[0].kind {
                case .field(let field): return (field, index)
                case .apply(.dictValue, let inner) where inner.count == 2:
                    if case .field(let field) = inner[0].kind { return (field, index) }
                    return nil
                default: return nil
                }
            default: return nil
            }
        }
        func target(_ value: Expr) -> Int? {
            switch value.kind {
            case .enumCase(let index, _): index
            case .apply(.dictSetting, let operands) where operands.count == 3: target(operands[2])
            default: nil
            }
        }
        let waits = action.body.lazy.compactMap { statement -> (field: FieldID, case: Int)? in
            guard case .when(let test, _) = statement else { return nil }
            return position(test)
        }.first
        guard let waits else { return true }
        /// Whether every way through `statements` sets the position.
        func surely(_ statements: [Stmt]) -> Bool {
            statements.contains { statement in
                switch statement {
                case .assign(let field, _, _): field == waits.field
                case .branch(_, let yes, let no, _): surely(yes) && surely(no)
                default: false
                }
            }
        }
        /// Whether some way through `statements` sets the position back to where it waits, or somewhere unknown.
        func returns(_ statements: [Stmt]) -> Bool {
            statements.contains { statement in
                switch statement {
                case .assign(let field, let value, _): field == waits.field && target(value).map { $0 == waits.case } != false
                case .branch(_, let yes, let no, _): returns(yes) || returns(no)
                default: false
                }
            }
        }
        return !surely(action.body) || returns(action.body)
    }
}

/// The export met a model it cannot write. The gate accepts only what the export writes, so this
/// is a defect in the gate or the export, never a message for an author.
public struct ExportDefect: Error, Equatable, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}

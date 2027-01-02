/// Which values of a model can be swapped for each other without changing what the model does.
///
/// A plain enum whose values the model only stores, passes on and compares for equality is symmetric: swapping two of
/// its cases everywhere in a state gives a state that behaves the same, so a check needs to visit only one state of
/// each swapped family. This is TLC's `SYMMETRY`, proved from the code rather than declared. A case the code names
/// stays fixed, and so does a case a claim names, for that claim.
///
/// Anything that can tell two cases apart other than by equality breaks it: an order (`#choose`, an array of all
/// cases), a conversion to text or a number, or a string that might spell one of the cases.
extension Model {
    package struct ValueSymmetry: Hashable, Sendable {
        /// The enum, with its cases in the order written.
        package let type: ModelType.Enumeration
        /// Cases the model's own code names, by position. No swap moves them.
        package let fixed: Set<Int>
        /// For each claim the swap leaves unchanged once its own named cases stay put: the cases it names. A claim
        /// missing here tells the cases apart some other way.
        package let claims: [ClaimKey: Set<Int>]
        /// Whether the model has a `#choose` over values that hold the enum. Its pick follows the order of the cases,
        /// so the check must confirm at run time that it never had two values to pick between.
        package let choosesAmong: Bool
        /// False when the model holds values of the enum but tells its cases apart. A check that holds this model as a
        /// member then swaps no case of the enum. The other properties are empty.
        package let isSymmetric: Bool
        /// The settings that are sets of the enum's cases, by position. A swap keeps each of them the same set.
        package let settings: [Int]
        /// The formal texts of the model's other enums. No swap may meet one of them.
        package let otherTexts: Set<String>
    }

    package enum ClaimKey: Hashable, Sendable {
        case claim(Int), temporal(Int)
    }

    /// Every plain enum the model holds values of, and whether it tells the cases apart except by equality.
    package var valueSymmetries: [ValueSymmetry] {
        heldEnums.map { family in
            var reader = SymmetryReader(model: self, family: family)
            guard reader.program() else {
                return ValueSymmetry(type: family, fixed: [], claims: [:], choosesAmong: false, isSymmetric: false, settings: [],
                                     otherTexts: [])
            }
            var claimCases: [ClaimKey: Set<Int>] = [:]
            for (index, claim) in claims.enumerated() where claim.role == .invariant || claim.role == .reachable {
                if let named = reader.claim([claim.condition]) { claimCases[.claim(index)] = named }
            }
            for (index, temporal) in temporals.enumerated() {
                guard temporal.parameters.allSatisfy({ !$0.type.mentions(family) }) else { continue }
                if let named = reader.claim(temporal.shape.conditions) { claimCases[.temporal(index)] = named }
            }
            let settings = self.settings.indices.filter { self.settings[$0].type.mentions(family) }
            return ValueSymmetry(type: family, fixed: reader.named, claims: claimCases, choosesAmong: reader.chooses,
                                 isSymmetric: true, settings: settings, otherTexts: reader.otherTexts)
        }
    }

    /// Every formal text a value of the model can have: each case of each enum it holds, and its actions' names. Nil
    /// when it holds free text, which could spell anything.
    package var valueTexts: Set<String>? {
        var result = Set(actions.map { $0.name.tla ?? $0.name.unescapedSwift })
        for type in heldTypes {
            guard let texts = type.texts(otherThan: nil) else { return nil }
            result.formUnion(texts)
        }
        return result
    }

    fileprivate var heldTypes: [ModelType] {
        var types = fields.map(\.type)
        types.append(contentsOf: settings.lazy.map(\.type))
        types.append(contentsOf: constants.lazy.map(\.type))
        for group in [actions, memberOffers] {
            for action in group { types.append(contentsOf: action.parameters.lazy.map(\.type)) }
        }
        types.append(contentsOf: locals.lazy.map(\.type))
        return types
    }

    /// The plain enums in the types of the model's state, settings, constants, inputs and locals, in the order met.
    private var heldEnums: [ModelType.Enumeration] {
        var seen: [ModelType.Enumeration] = []
        for type in heldTypes { type.collectPlainEnums(into: &seen) }
        return seen
    }
}

extension ModelType.Enumeration {
    /// Cases without values, all written as text or all as model values: a value is its case's formal text.
    var isPlain: Bool {
        guard !cases.isEmpty, !isUnion, !recursive, cases.allSatisfy(\.fields.isEmpty) else { return false }
        return cases.allSatisfy { $0.encoding == .string } || cases.allSatisfy { $0.encoding == .modelValue }
    }
}

extension ModelType {
    func collectPlainEnums(into seen: inout [Enumeration]) {
        switch self {
        case .bool, .int, .string, .range, .identifier, .key, .recursiveEnum: break
        case .enumeration(let declared):
            if declared.isPlain {
                if !seen.contains(declared) { seen.append(declared) }
                return
            }
            for index in declared.cases.indices {
                for field in declared.payload(index) where field.type != .enumeration(declared) {
                    field.type.collectPlainEnums(into: &seen)
                }
            }
        case .set(let inner), .array(let inner), .optional(let inner): inner.collectPlainEnums(into: &seen)
        case .dictionary(let key, let value), .totalMap(let key, let value):
            key.collectPlainEnums(into: &seen)
            value.collectPlainEnums(into: &seen)
        case .record(let declared): for field in declared.fields { field.type.collectPlainEnums(into: &seen) }
        }
    }

    func mentions(_ family: Enumeration) -> Bool {
        switch self {
        case .bool, .int, .range, .identifier, .key, .recursiveEnum: false
        case .string: false
        case .enumeration(let declared):
            declared == family || declared.cases.indices.contains { index in
                declared.payload(index).contains { $0.type != .enumeration(declared) && $0.type.mentions(family) }
            }
        case .set(let inner), .array(let inner), .optional(let inner): inner.mentions(family)
        case .dictionary(let key, let value), .totalMap(let key, let value): key.mentions(family) || value.mentions(family)
        case .record(let declared): declared.fields.contains { $0.type.mentions(family) }
        }
    }

    /// The formal texts other values of this type can have: the cases of every other enum in it. Nil when it holds
    /// free text, which could spell anything.
    func texts(otherThan family: Enumeration?) -> Set<String>? {
        var result: Set<String> = []
        func visit(_ type: ModelType) -> Bool {
            switch type {
            case .bool, .int, .range, .identifier, .key, .recursiveEnum: return true
            case .string: return false
            case .enumeration(let declared):
                if declared != family { result.formUnion(declared.cases.map(\.text)) }
                return declared.cases.indices.allSatisfy { index in
                    declared.payload(index).allSatisfy { $0.type == .enumeration(declared) || visit($0.type) }
                }
            case .set(let inner), .array(let inner), .optional(let inner): return visit(inner)
            case .dictionary(let key, let value), .totalMap(let key, let value): return visit(key) && visit(value)
            case .record(let declared): return declared.fields.allSatisfy { visit($0.type) }
            }
        }
        return visit(self) ? result : nil
    }
}

/// Reads one model for one enum. `named` collects the cases the code names.
private struct SymmetryReader {
    let model: Model
    let family: ModelType.Enumeration
    var named: Set<Int> = []
    var chooses = false
    /// The formal texts of every other enum the model holds. A model that holds this one as a member has to keep them
    /// apart from this enum's cases too.
    var otherTexts: Set<String> = []
    /// Helpers already read, so a recursive helper is read once.
    private var readHelpers: Set<Int> = []
    private var readOffers: Set<MemberOfferID> = []

    init(model: Model, family: ModelType.Enumeration) {
        self.model = model
        self.family = family
    }

    /// The model's own code: every action, step, delivery, helper it calls, start, constraint and fairness projection.
    mutating func program() -> Bool {
        // A swap rewrites the case's formal text wherever it appears, so no other value may have the same text.
        var others: Set<String> = []
        for type in model.heldTypes {
            guard let texts = type.texts(otherThan: family) else { return false }
            others.formUnion(texts)
        }
        others.formUnion(model.actions.map { $0.name.tla ?? $0.name.unescapedSwift })
        guard others.isDisjoint(with: family.cases.map(\.text)) else { return false }
        otherTexts = others
        guard model.refinements.isEmpty else { return false }
        for setting in model.settings where setting.type.mentions(family) {
            // A configured collection of cases is fine as a domain: the check swaps only cases it treats alike.
            guard case .set(.enumeration(family)) = setting.type else { return false }
        }
        var roots: [Expr] = []
        for action in model.actions {
            for parameter in action.parameters {
                if case .members(let domain) = parameter.domain { roots.append(domain) }
            }
            if let result = action.result, !allowed(result, inAttempt: true) { return false }
            if let projection = action.fairnessProjection { roots.append(projection) }
        }
        for field in model.fields {
            switch field.start {
            case .value(let value), .anyOf(let value): roots.append(value)
            }
        }
        for constant in model.constants { roots.append(constant.value) }
        for claim in model.claims where claim.role == .constraint || claim.role == .actionConstraint || claim.role == .assumption {
            roots.append(claim.condition)
        }
        for process in model.processes {
            roots.append(process.finished)
            if let family = process.family, case .members(let values) = family.domain { roots.append(values) }
        }
        for group in model.fairnessGroups {
            if case .projected(_, let on, let preserving) = group.target { roots += [on, preserving].compactMap { $0 } }
        }
        for action in model.actions {
            for statement in action.body where !statementAllowed(statement) { return false }
        }
        for take in model.takes {
            for statement in take.body where !statementAllowed(statement) { return false }
        }
        return roots.allSatisfy { allowed($0) }
    }

    /// Each claim can be selected alone, so it must visit even helpers already read for another claim or the program.
    func claim(_ conditions: [Expr]) -> Set<Int>? {
        var reader = SymmetryReader(model: model, family: family)
        guard conditions.allSatisfy({ reader.allowed($0) }) else { return nil }
        return reader.named
    }

    private mutating func statementAllowed(_ statement: Stmt) -> Bool {
        // Untranslated Swift may tell the cases apart in ways the gate cannot read.
        if case .untranslated = statement { return false }
        return statement.expressions.allSatisfy { allowed($0, inAttempt: true) }
    }

    private mutating func allowed(_ expr: Expr, inAttempt: Bool = false) -> Bool {
        let mentioned = expr.type.mentions(family)
        switch expr.kind {
        case .enumCase(let index, _) where expr.type == .enumeration(family):
            named.insert(index)
        case .isCase(let base, let index) where base.type == .enumeration(family):
            named.insert(index)
        case .allCases where mentioned:
            // The array lists the cases in the order written, so it tells them apart. Only `Set(T.allCases)` is
            // read as a whole below.
            return false
        case .apply(.arrayElements, let parts) where parts.count == 1 && parts[0].type == .array(.enumeration(family)):
            if case .allCases = parts[0].kind { return true }
        case .apply(let op, let parts):
            if parts.contains(where: { $0.type.mentions(family) }) || mentioned, !Self.keepsSymmetry(op) { return false }
        case .quantified(.choose, _, let over, _) where over.type.mentions(family):
            // Only a choice in the attempted method has an occurrence to
            // witness uniqueness. Starts, domains, claims and pure getters
            // can run independently, including before the search begins.
            guard inAttempt else { return false }
            chooses = true
        case .memberEnabled(let id, _):
            // A queried relation has no committed attempt of its own.
            if readOffers.insert(id).inserted, !model.memberOffers[id.index].inputs.allSatisfy({ allowed($0) }) { return false }
        case .call(let id, _):
            if readHelpers.insert(id.index).inserted, !allowed(model.helpers[id.index].value) { return false }
        case .string:
            // A literal could spell a case.
            return false
        case .keyValue:
            return false
        default:
            break
        }
        return expr.children.allSatisfy { allowed($0, inAttempt: inAttempt) }
    }

    /// Operations that treat every case alike: they move values around, or compare them only for equality.
    private static func keepsSymmetry(_ op: Op) -> Bool {
        switch op {
        case .equal, .notEqual, .and, .or, .not,
             .setContains, .setUnion, .setIntersection, .setSubtracting, .setSymmetricDifference, .setCount, .setIsEmpty,
             .setIsSubset, .setFlatten, .powerSet, .arrayElements,
             .arrayCount, .arraySubscript, .arrayAppending, .arraySetting, .arrayRepeating, .arrayDroppingLast,
             .arrayRemovingLast, .arrayPrefix, .arraySuffix, .arrayReversed, .arrayFormalPrefix, .arrayRemovingAt,
             .arrayInserting, .arrayConcat, .arrayDroppingFirst, .arrayRemovingFirst, .arrayFlatten,
             .dictValue, .dictLookup, .dictValueOrDefault, .dictSetting, .dictKeys, .dictCount, .dictIsEmpty, .dictRemoving,
             .dictValues, .dictAll, .totalMapAll, .fixedDomain, .replacingValue,
             .optionalSome, .optionalIsNil, .optionalUnwrap:
            true
        default:
            false
        }
    }
}

import SwiftTLACheckedModel
import SwiftSyntax

/// Names to ids. Every name in a body is resolved here, once.
struct Scope {
    private(set) var constants: [(name: String, type: ModelType)] = []
    private(set) var fields: [(name: String, type: ModelType, storage: Model.Field.Storage)] = []
    private(set) var settings: [(name: String, type: ModelType)] = []
    var positionDomain: Expr?
    /// A named physical publication bound in the action currently being bound.
    var batchOperation: String?
    var batchReads: [BatchRead] = []

    /// A claim's actual local physical wires, supplied by the resolved owner layout.
    var pendingDeliveryQueues: [Holding.Wire]?
    /// Nil when some internal work is outside the checked wires and fixed local turns.
    var idleTurns: [MemberOfferID]?
    var readsIdle = false
    var library: String?
    /// The `@TLALibrary` enums the target declares or imports, used or not: a call `Library.name(...)` names one of
    /// them even when the model uses none of its functions.
    var libraryTypes: Set<String> = []
    var parameters: [(name: String, type: ModelType)] = []
    /// A helper as its callers see it. `labels` is `nil` for a computed property.
    struct Helper {
        let name: String, labels: [String?]?, types: [ModelType], result: ModelType
    }
    private(set) var helpers: [Helper] = []
    var ownedProperties: Set<HelperID> = []
    /// Every `let` and closure parameter of the model, in the order met.
    private(set) var locals: [Model.Local] = []
    /// The locals that can be named at this point, innermost last.
    private var visible: [(name: String, id: LocalID)] = []

    mutating func declare(constant name: String, _ type: ModelType) { constants.append((name, type)) }
    mutating func declare(field name: String, _ type: ModelType, storage: Model.Field.Storage = .state) {
        fields.append((name, type, storage))
    }

    mutating func discardProcessFields(_ count: Int) { fields.removeLast(count) }

    mutating func declare(setting name: String, _ type: ModelType) { settings.append((name, type)) }
    mutating func declare(helper: Helper) { helpers.append(helper) }

    var specializations = Specializations()
    var nextHelper: Int { helpers.count + specializations.generated.count }
    var localFunctions: [LocalFunctions.Declaration] = []
    var forwarded: [String: (HelperID, Helper)] = [:]
    /// A `#oneOf` written inside a statement, picked before the statement runs: `count = try #oneOf(values)`.
    var picked: [SyntaxIdentifier: Expr] = [:]
    /// Where a send to a linked copy waits for room: a refusal, so the step's rule puts it before the first write.
    var roomWaits: Set<SourceSpan> = []
    /// Assertions introduced by inlining a member and its handlers while resolving a turn.
    var carriedAssertions: Set<SourceSpan>?

    func functions(_ name: String, membersOnly: Bool = false) -> [(HelperID, Helper)] {
        if !membersOnly, let local = localFunctions.first(where: { $0.function.name == name }) {
            return [(local.id, local.function)]
        }
        if !membersOnly, let argument = forwarded[name] { return [argument] }
        let qualified = library.flatMap { name.contains(".") ? nil : "\($0).\(name)" } ?? name
        return helpers.indices.compactMap { index in
            let helper = helpers[index]
            return helper.name == qualified && helper.labels != nil ? (HelperID(index), helper) : nil
        }
    }

    func field(_ name: String) -> (FieldID, ModelType)? {
        fields.firstIndex { $0.name == name }.map { (FieldID($0), fields[$0].type) }
    }

    /// The field that keeps the outputs of the step being taken, when the model has outputs.
    var outputs: (FieldID, ModelType)? {
        fields.firstIndex { $0.storage == .effects }.map { (FieldID($0), fields[$0].type) }
    }

    /// Whether `name` (written `$member`) is the door of an `@Linked` member.
    func isDoor(_ name: String) -> Bool {
        fields.contains { $0.name == name && $0.storage == .linked }
    }

    /// `chime`, `_chime` or `$chime` when the model links `chime`: the names an author might use to reach into it.
    func linkedMember(spelled name: String) -> String? {
        let bare = String(name.drop { $0 == "$" || $0 == "_" })
        return fields.contains { $0.storage == .linked && $0.name.drop { $0 == "$" || $0 == "_" } == bare } ? bare : nil
    }

    /// A generated operator can have parameters that are not in the caller's lexical scope.
    private var reserved: Set<String> = []

    mutating func reserving<T>(_ names: [String], _ body: (inout Scope) throws(Refusal) -> T) throws(Refusal) -> T {
        let saved = reserved
        reserved.formUnion(names)
        defer { reserved = saved }
        return try body(&self)
    }

    /// A new local. Its TLA+ name is made unique in the model, so one binder can never capture
    /// another's variable.
    mutating func bind(_ name: String, _ type: ModelType, at span: SourceSpan) -> LocalID {
        var taken = Set(constants.map(\.name) + fields.map(\.name) + parameters.map(\.name) + helpers.map(\.name) + settings.map(\.name))
        taken.formUnion(reserved)
        taken.formUnion(locals.map { $0.name.tla ?? $0.name.swift })
        let base = name == "$0" || name == "$1" || name == "_" ? "each" : name
        var unique = base
        var suffix = 2
        while taken.contains(unique) {
            unique = "\(base)\(suffix)"
            suffix += 1
        }
        let id = LocalID(locals.count)
        locals.append(.init(name: Name(name, tla: unique == name ? nil : unique), type: type, span: span))
        visible.append((name, id))
        return id
    }

    /// Runs `body` with its own block of locals, which end with it.
    mutating func block<T, E: Error>(_ body: (inout Scope) throws(E) -> T) throws(E) -> T {
        let depth = visible.count
        defer { visible.removeLast(visible.count - depth) }
        return try body(&self)
    }

    /// The process itself sees its family parameter. A procedure sees only the
    /// arguments the caller passed. A step introduces its own parameters as locals.
    private var passed: [String: Expr]?

    mutating func called<T, E: Error>(
        with arguments: [String: Expr]?, _ body: (inout Scope) throws(E) -> T
    ) throws(E) -> T {
        let saved = passed
        passed = arguments
        defer { passed = saved }
        return try block(body)
    }

    /// Only the helper's own bindings and model members are in scope. Keep the caller's
    /// allocated local ids so repeated calls have distinct binders in the exported action.
    mutating func inHelper<T, E: Error>(_ body: (inout Scope) throws(E) -> T) throws(E) -> T {
        let saved = visible
        visible = []
        defer { visible = saved }
        return try called(with: [:], body)
    }

    /// A lifted closure may read model members but cannot silently resolve a
    /// captured local to a member with the same spelling.
    private var hiddenCaptures: Set<String> = []

    /// Read a static specialization with only the parameters declared by that function.
    mutating func specialized<T>(
        parameters: [(name: String, type: ModelType)], forwarded: [String: (HelperID, Helper)], closure: Bool = false,
        _ body: (inout Scope) throws(Refusal) -> T
    ) throws(Refusal) -> T {
        let saved = (visible, self.parameters, self.forwarded, localFunctions, hiddenCaptures)
        if closure {
            hiddenCaptures.formUnion(visible.map(\.name))
            hiddenCaptures.formUnion(self.parameters.map(\.name))
            if let passed { hiddenCaptures.formUnion(passed.keys) }
        } else {
            hiddenCaptures = []
        }
        visible = []
        self.parameters = parameters
        self.forwarded = forwarded
        localFunctions = []
        defer { (visible, self.parameters, self.forwarded, localFunctions, hiddenCaptures) = saved }
        return try called(with: nil, body)
    }

    func reference(_ name: String, at span: SourceSpan) -> Expr? {
        if let local = visible.last(where: { $0.name == name }) { return .local(local.id, locals[local.id.index].type, at: span) }
        if let passed { return passed[name] ?? member(name, at: span) }
        if let index = parameters.firstIndex(where: { $0.name == name }) {
            return .parameter(ParameterID(index), parameters[index].type, at: span)
        }
        return hiddenCaptures.contains(name) ? nil : member(name, at: span)
    }

    /// `self.name` or `Self.name`: a field or a constant, never a local.
    func member(_ name: String, at span: SourceSpan) -> Expr? {
        guard library == nil else { return nil }
        if name == "positionDomain", let positionDomain { return positionDomain }
        if let (id, type) = field(name) { return .field(id, type, at: span) }
        if let index = constants.firstIndex(where: { $0.name == name }) { return .constant(ConstantID(index), constants[index].type, at: span) }
        if let index = settings.firstIndex(where: { $0.name == name }) { return .setting(SettingID(index), settings[index].type, at: span) }
        if let index = helpers.firstIndex(where: { $0.name == name && $0.labels == nil }) {
            return .call(HelperID(index), [], result: helpers[index].result, at: span)
        }
        return nil
    }
}

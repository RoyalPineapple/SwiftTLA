import SwiftTLACheckedModel

/// Names to ids. Every name in a body is resolved here, once.
struct Scope {
    private(set) var constants: [(name: String, type: ModelType)] = []
    private(set) var fields: [(name: String, type: ModelType)] = []
    private(set) var settings: [(name: String, type: ModelType)] = []
    var positionDomain: Expr?
    var library: String?
    var parameters: [(name: String, type: ModelType)] = []
    /// A helper as its callers see it. `labels` is `nil` for a computed property.
    struct Helper {
        let name: String, labels: [String?]?, types: [ModelType], result: ModelType
    }
    private(set) var helpers: [Helper] = []
    /// Every `let` and closure parameter of the model, in the order met.
    private(set) var locals: [Model.Local] = []
    /// The locals that can be named at this point, innermost last.
    private var visible: [(name: String, id: LocalID)] = []

    mutating func declare(constant name: String, _ type: ModelType) { constants.append((name, type)) }
    mutating func declare(field name: String, _ type: ModelType) { fields.append((name, type)) }

    mutating func declare(setting name: String, _ type: ModelType) { settings.append((name, type)) }
    mutating func declare(helper: Helper) { helpers.append(helper) }

    var localFunctions: [LocalFunctions.Declaration] = []
    var capturedParameters = 0

    func functions(_ name: String, membersOnly: Bool = false) -> [(HelperID, Helper)] {
        if !membersOnly, let local = localFunctions.first(where: { $0.function.name == name }) {
            return [(local.id, local.function)]
        }
        let qualified = library.flatMap { name.contains(".") ? nil : "\($0).\(name)" } ?? name
        return helpers.indices.compactMap { index in
            let helper = helpers[index]
            return helper.name == qualified && helper.labels != nil ? (HelperID(index), helper) : nil
        }
    }

    func field(_ name: String) -> (FieldID, ModelType)? {
        fields.firstIndex { $0.name == name }.map { (FieldID($0), fields[$0].type) }
    }

    /// A new local. Its TLA+ name is made unique in the model, so one binder can never capture
    /// another's variable.
    mutating func bind(_ name: String, _ type: ModelType, at span: SourceSpan) -> LocalID {
        var taken = Set(constants.map(\.name) + fields.map(\.name) + parameters.map(\.name) + helpers.map(\.name) + settings.map(\.name))
        taken.formUnion(locals.map { $0.name.tla ?? $0.name.swift })
        let base = name == "$0" || name == "_" ? "each" : name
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

    func reference(_ name: String, at span: SourceSpan) -> Expr? {
        if let local = visible.last(where: { $0.name == name }) { return .local(local.id, locals[local.id.index].type, at: span) }
        if let passed { return passed[name] ?? member(name, at: span) }
        if let index = parameters.firstIndex(where: { $0.name == name }) {
            return .parameter(ParameterID(index), parameters[index].type, at: span)
        }
        return member(name, at: span)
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

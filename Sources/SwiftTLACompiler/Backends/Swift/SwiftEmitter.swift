import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftBasicFormat
import SwiftTLA
import SwiftTLACompilerSupport

// Resolve scalar types through the library, outside user model declarations.
let nativeStringTypeTokens = ["SwiftTLA", ".", "TLAValue", ".", "StringLiteralType"]
let nativeIntType = nativeIntTypeTokens.joined()
let nativeBoolType = nativeBoolTypeTokens.joined()
let nativeStringType = nativeStringTypeTokens.joined()
let nativeStringValueType = "Swift.String"
/// Generated lazy locals that hold a snapshot's projected state variables begin with this prefix.
let nativeStateProjectionPrefix = "_projected"

/// Translates the resolved compiler program into typed Swift expressions.
/// This object exists only while expanding the macro.
struct SwiftEmitter {
    var branchLocations: [Int: String] { model.branchLocations }
    let model: MacroCompilation
    var program: IRProgram { model.program }
    let typeDeclarations: NativeTypeDeclarations
    var functionPlans: [ResolvedFunctionID: SwiftLowering] { shared.plans }
    let stateMemberNames: [VariableID: String]
    let zeroBasedStateFields: Set<VariableID>

    var convertsAuthoredStorage: Bool {
        !zeroBasedStateFields.isEmpty || stateMemberNames.keys.contains(where: needsStateProjection)
    }
    let enabledActionIDs: Set<ActionID>
    let propertyCases: [PropertyID: String]
    private let variableNames: [VariableID: String]
    private var expressionValues: [IRExpr: String] = [:]
    private var invariantReadBindings: [IRExpr: String]?
    private var stateProjectionScopes: [StateProjectionScope] = []
    private var successorBindings: [BinderID: (value: IRExpr, substitutions: [BinderID: String])] = [:]
    var nativeBinderTypes: [BinderID: CompiledValueType] = [:]
    var expressionFragments: NativeExpressionFragments?
    private var outlineParameters: [CompiledOperation: String]?
    private var expressionOrdinals: [IRExpr: Int] = [:]
    private struct ComparedTypes: Hashable {
        let left: CompiledValueType
        let right: CompiledValueType
    }

    // Emitter copies that contribute to one model share its private functions.
    private final class SharedFunctions {
        var names: [String: String] = [:]
        var declarations: [String] = []
        var plans: [ResolvedFunctionID: SwiftLowering] = [:]
        var requestedOperators: Set<ResolvedFunctionID> = []
        var pendingOperators: [ResolvedFunctionID] = []
        var inputs: [ResolvedFunctionID: OperatorInputs] = [:]
        var projections: [CompiledValueType: String] = [:]
        var formalVisits: [CompiledValueType: String] = [:]
        var outlines: [Int: String] = [:]
        var usesDepth = false
        var comparators: [ComparedTypes: String] = [:]
    }
    private let shared = SharedFunctions()

    func rankFunction(type: String, cases: String) -> String {
        let signature = "(_ value: \(type)) -> \(nativeIntType) { switch value { \(cases) } }"
        return sharedFunction("_nativeValueRank", signature: signature)
    }

    /// Union conversions depend only on their typed operand and case mapping.
    func projectionSwitch(_ value: String, from source: CompiledValueType, to target: CompiledValueType,
                          cases: String, checked: Bool) throws -> String {
        let input = try swiftType(source)
        let output = try swiftType(target)
        let throwing = checked ? " throws" : ""
        let prefix = checked ? "try " : ""
        let signature = "(_ value: \(input))\(throwing) -> \(output) { switch value { \(cases) } }"
        let convert = sharedFunction("_nativeConvert", signature: signature)
        return "(\(prefix)\(convert)(\(value)))"
    }

    func enumRankName(_ name: String) throws -> String {
        let cases = try enumRankCases(name)
        return sharedFunctionName("_nativeValueRank", signature: "(_ value: \(name)) -> \(nativeIntType) { switch value { \(cases) } }")
    }

    private func sharedFunction(_ prefix: String, signature: String) -> String {
        "\(model.machineTypeName).\(sharedFunctionName(prefix, signature: signature))"
    }

    private func sharedFunctionName(_ prefix: String, signature: String) -> String {
        if let name = shared.names[signature] { return name }
        let name = "\(prefix)\(shared.declarations.count)"
        shared.names[signature] = name
        shared.declarations.append("private static func \(name)\(signature)")
        return name
    }

    func formalValue(_ value: String, type: CompiledValueType, receiver: String? = nil) throws -> String {
        switch type {
        // The initialization verifier reads the control-location switch at the failure site.
        case .int, .bool, .string, .modelValue, .controlLocation, .unknown:
            return try formalValueExpression(value, type: type)
        default: break
        }
        let project: String
        if let prior = shared.projections[type] {
            project = prior
        } else {
            let body = try formalValueExpression("value", type: type)
            project = try sharedFunctionName("_nativeFormalValue", signature:
                "(_ value: \(swiftType(type))) throws -> SwiftTLA.TLAValue { return \(body) }")
            shared.projections[type] = project
        }
        return "try \(receiver ?? model.machineTypeName).\(project)(\(value))"
    }

    /// The generated formal visit of one type, shared by the state walk and VIEW values.
    /// `body` reads `value` and writes to `out`; it may request visits of component types first.
    func sharedFormalVisit(_ type: CompiledValueType, body: () throws -> String) throws -> String {
        if let prior = shared.formalVisits[type] { return "\(model.machineTypeName).\(prior)" }
        let content = try body()
        let input = try swiftType(type)
        var sink = "__SwiftTLAProjectionSink"
        while input.contains(sink) { sink += "_" }
        let name = "_nativeFormalVisit\(shared.declarations.count)"
        shared.formalVisits[type] = name
        shared.declarations.append("""
        private static func \(name)<\(sink): SwiftTLA._NativeProjectionSink>(_ value: \(input), _ out: inout \(sink)) throws {
        \(content)
        }
        """)
        return "\(model.machineTypeName).\(name)"
    }

    /// A private static constant of the machine, shared by every use of the same initializer.
    func sharedConstant(_ prefix: String, type: String, value: String) -> String {
        let signature = "let: \(type) = \(value)"
        if let name = shared.names[signature] { return "\(model.machineTypeName).\(name)" }
        let name = "\(prefix)\(shared.declarations.count)"
        shared.names[signature] = name
        // A generic type has no static stored properties; a generic machine computes its constants.
        shared.declarations.append(program.typeParameters.isEmpty
            ? "private static let \(name): \(type) = \(value)"
            : "private static var \(name): \(type) { \(value) }")
        return "\(model.machineTypeName).\(name)"
    }

    func sharedComparator(_ left: CompiledValueType, _ right: CompiledValueType) -> String? {
        shared.comparators[ComparedTypes(left: left, right: right)].map { "\(model.machineTypeName).\($0)" }
    }

    func crossOrdering(_ left: CompiledValueType, _ right: CompiledValueType) throws -> String {
        if left.recordFields == nil, right.recordFields == nil,
           left.unionAlternatives == nil, right.unionAlternatives == nil,
           left.components.isEmpty, right.components.isEmpty {
            return try crossOrderingBody(left, right)
        }
        let pair = ComparedTypes(left: left, right: right)
        if let reference = sharedComparator(left, right) { return reference }
        let order = try crossOrderingBody(left, right)
        let name = "_nativePrecedes\(shared.comparators.count)"
        shared.comparators[pair] = name
        shared.declarations.append("""
        private static func \(name)(_ lhs: \(try swiftType(left)), _ rhs: \(try swiftType(right))) -> \(nativeBoolType) {
            (\(order))(lhs, rhs)
        }
        """)
        return "\(model.machineTypeName).\(name)"
    }

    private var closedChoices: [IRExpr: Int] = [:]
    private var closedChoiceDeclarations: [String] = []
    private var hasDepthScope = false
    private var enclosingSharedOperator: ResolvedFunctionID?
    private var nextMembershipPredicate = 0
    var checkingContextName: String?
    var checkingLevelName: String?
    var checkingDiameterName: String?
    var printTOutputName: String?
    var sourceNominalPrefix: String?

    init(model: MacroCompilation, sharedTypes: NativeTypeDeclarations? = nil) {
        self.model = model
        let program = model.program
        let properties = program.layout.properties
        let identifiers = GeneratedMachineAPI.generatedIdentifiers(
            properties.map { $0.declaration.name }, fallback: "property")
        propertyCases = Dictionary(uniqueKeysWithValues: zip(properties.map(\.id), identifiers))
        enabledActionIDs = model.nativeEnabledActionIDs
        let types = sharedTypes ?? NativeTypeDeclarations(model: model)
        typeDeclarations = types
        variableNames = nativeVariableSlots(program.layout)
        // A stored zero-based sequence is checked for offsets 0..<count when written.
        zeroBasedStateFields = Set(model.api.variables.compactMap { field -> VariableID? in
            guard model.authoredHeader?.state != nil, let type = program.variableTypes[field.id],
                  types.zeroBasedCollections.contains(type) else { return nil }
            return field.id
        })
        stateMemberNames = Dictionary(uniqueKeysWithValues: model.api.variables.map { ($0.id, $0.swiftIdentifier) })
    }

    /// Plan only functions reached by native emission, once per function identity.
    private mutating func functionPlan(for id: ResolvedFunctionID) -> SwiftLowering {
        if let plan = functionPlans[id] { return plan }
        let plan = SwiftLowering(function: id, functions: program.functions)
        shared.plans[id] = plan
        return plan
    }

    mutating func ordinal(for expression: IRExpr) -> Int {
        if let ordinal = expressionOrdinals[expression] { return ordinal }
        let ordinal = expressionOrdinals.count
        expressionOrdinals[expression] = ordinal
        return ordinal
    }

    func unsupported(_ operation: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.\(operation)", expected: "a statically typed native Swift operation",
            actual: operation,
            nextSafeAction: "Express this operation using the supported typed model API."
        )
    }

    func enumMember(_ member: String, of name: String) -> String {
        guard name.hasSuffix("?") else { return "`\(member)`" }
        return member == "$nil" ? "none" : "some(.`\(member)`)"
    }

    func swiftCollectionName(_ name: String) -> String {
        model.surface.shadowedSwiftCollections.contains(name) ? "Swift.\(name)" : name
    }

    func swiftType(_ type: CompiledValueType) throws -> String {
        switch type {
        case .int: return nativeIntType
        case .bool: return nativeBoolType
        case .string: return nativeStringValueType
        case .modelValue: return "_ModelValue"
        case .controlLocation: return "_ControlLocation"
        // A nested type of a generic model sees the model's type parameter by name.
        case .parameter(let name): return name
        case .named(let name):
            if name.hasSuffix("?") { return "Swift.Optional<\(try swiftType(.named(String(name.dropLast()))))>" }
            // A shared declaration of a linked module is a top-level type, not a member of the model.
            if model.sharedTypeNames.contains(name) { return name }
            return sourceNominalPrefix.map { name.contains(".") ? name : "\($0).`\(name)`" } ?? name
        case .oneOf(let first, let second):
            if let name = typeDeclarations.names[type] { return name }
            return "OneOf<\(try swiftType(first)), \(try swiftType(second))>"
        case .nominalRecord(let name, _): return typeDeclarations.names[type] ?? name
        case .tuple(let elements) where NativeTypeDeclarations.usesPublicTuple(type, authoredRecords: model.authoredStorageRecords):
            let name = ["Pair", "Triple", "Quadruple", "Quintuple"][elements.count - 2]
            return "\(name)<\(try elements.map(swiftType).joined(separator: ", "))>"
        case .finite, .union, .record, .tuple:
            guard let name = typeDeclarations.names[type] else {
                throw unsupported("missing resolved type declaration")
            }
            return name
        case .set(let element):
            if let index = nativeSetIdentity(for: type) {
                return "SwiftTLA._NativeSet<_SetIdentity\(index)>"
            }
            return "\(swiftCollectionName("Set"))<\(try swiftType(element))>"
        case .array(let element): return "[\(try swiftType(element))]"
        case .dictionary(let key, let value):
            if typeDeclarations.zeroBasedCollections.contains(type) {
                return "SwiftTLA.ZeroBasedSequence<\(try swiftType(value))>"
            }
            if let ids = nativeDictionaryIdentities(for: type) {
                return "SwiftTLA._NativeDictionary<_SetIdentity\(ids.key), _SetIdentity\(ids.value)>"
            }
            return "[\(try swiftType(key)): \(try swiftType(value))]"
        case .unknown: throw unsupported("unresolved value type")
        }
    }

    func nativeSetIdentity(for type: CompiledValueType) -> Int? {
        guard case .set(let element) = type, typeDeclarations.usesFormalIdentity(type) else { return nil }
        return typeDeclarations.identityElements.firstIndex(of: element)
    }

    func nativeDictionaryIdentities(for type: CompiledValueType) -> (key: Int, value: Int)? {
        guard case .dictionary(let key, let value) = type, typeDeclarations.usesFormalIdentity(type),
              let keyIndex = typeDeclarations.identityElements.firstIndex(of: key),
              let valueIndex = typeDeclarations.identityElements.firstIndex(of: value) else { return nil }
        return (keyIndex, valueIndex)
    }

    func dictionaryConstructor(_ type: CompiledValueType, inferred: Bool = false) throws -> String {
        guard case .dictionary(let key, let value) = type else { throw unsupported("dictionary constructor") }
        if typeDeclarations.usesFormalIdentity(type) || typeDeclarations.zeroBasedCollections.contains(type) {
            return try swiftType(type)
        }
        let name = swiftCollectionName("Dictionary")
        return inferred ? name : "\(name)<\(try swiftType(key)), \(try swiftType(value))>"
    }

    func variable(_ id: VariableID) -> String { variableNames[id]! }

    private enum AuthoredStateProjection {
        case string
        case stringKeyedDictionary
        case checked
    }

    /// The authored state variable `id` is stored as a Swift type other than the one generated code computes with.
    func needsStateProjection(_ id: VariableID) -> Bool {
        stateProjection(id) != nil
    }

    private func stateProjection(_ id: VariableID) -> AuthoredStateProjection? {
        stateMemberNames[id] == nil ? nil : storageProjection(id)
    }

    /// How the author's stored property `id` differs from the type generated code computes with, whether or not State shows it.
    private func storageProjection(_ id: VariableID) -> AuthoredStateProjection? {
        guard model.authoredHeader?.state != nil, let type = program.variableTypes[id],
              let authored = program.layout.variables[id.ordinal].authoredSwiftType else { return nil }
        if case .builder = authored { return nil }
        let computed = computedSwiftType(type)
        if authored == computed { return nil }
        switch (authored, computed) {
        case (.swiftString, .formalString?): return .string
        case (.swiftDictionary(.swiftString, let value), .swiftDictionary(.formalString, let computedValue)?)
            where value == computedValue && value.usesNativeScalarStorage:
            return .stringKeyedDictionary
        default: return .checked
        }
    }

    /// The Swift type `swiftType(type)` names, in the terms of an authored spelling. A type the
    /// emitter declares itself, which no author can spell, is `nil`.
    func computedSwiftType(_ type: CompiledValueType) -> AuthoredSwiftType? {
        switch type {
        case .int: return .int
        case .bool: return .bool
        case .string: return .swiftString
        case .named(let name):
            return name.hasSuffix("?") ? .optional(.nominal(String(name.dropLast()))) : .nominal(name)
        case .oneOf(let first, let second):
            guard typeDeclarations.names[type] == nil, let first = computedSwiftType(first),
                  let second = computedSwiftType(second) else { return nil }
            return .oneOf(first, second)
        case .nominalRecord(let name, _):
            return typeDeclarations.names[type] == nil ? .nominal(name) : nil
        case .tuple(let elements) where NativeTypeDeclarations.usesPublicTuple(type, authoredRecords: model.authoredStorageRecords):
            let members = elements.compactMap(computedSwiftType)
            return members.count == elements.count ? .tuple(members) : nil
        case .set(let element):
            guard let member = computedSwiftType(element) else { return nil }
            guard nativeSetIdentity(for: type) != nil else { return .swiftSet(member) }
            return identityIsSourceType(element) ? .formalSet(member) : nil
        case .array(let element): return computedSwiftType(element).map(AuthoredSwiftType.array)
        case .dictionary(let key, let value):
            guard let keyType = computedSwiftType(key), let valueType = computedSwiftType(value) else { return nil }
            if typeDeclarations.zeroBasedCollections.contains(type) { return .zeroBasedSequence(valueType) }
            guard nativeDictionaryIdentities(for: type) != nil else { return .swiftDictionary(keyType, valueType) }
            return identityIsSourceType(key) && identityIsSourceType(value) ? .formalDictionary(keyType, valueType) : nil
        default: return nil
        }
    }

    func storesAuthoredString(_ id: VariableID) -> Bool {
        needsStateProjection(id) && program.variableTypes[id] == .string
            && program.layout.variables[id.ordinal].authoredSwiftType == .swiftString
    }

    func authoredStateValue(_ id: VariableID, from value: String) -> String {
        switch stateProjection(id) {
        case .string: return "try SwiftTLA._nativeAuthoredString(\(value))"
        case .stringKeyedDictionary: return "try SwiftTLA._nativeAuthoredStringKeyedDictionary(\(value))"
        case .checked: return "try SwiftTLA._nativeCheckedProjection(\(value))"
        case nil: return zeroBasedStateFields.contains(id) ? "try (\(value))._checkingOffsets()" : value
        }
    }

    /// The type holds a `OneOf` that generated code stores as its own union type.
    private func storesUnion(_ type: CompiledValueType) -> Bool {
        if case .oneOf = type, typeDeclarations.names[type] != nil { return true }
        return type.components.contains(where: storesUnion)
    }

    /// `value` of the generated storage type `type`, as the author's own type.
    private func authoredUnionValue(_ value: String, type: CompiledValueType) throws -> String {
        guard storesUnion(type) else { return value }
        switch type {
        case .oneOf(let first, let second):
            let parts = "{ (union: \(try swiftType(type))) -> (\(try swiftType(first))?, \(try swiftType(second))?) in "
                + "switch union { case .first(let part): return (part, nil); case .second(let part): return (nil, part) } }(\(value))"
            return "(try SwiftTLA._authoredOneOf(\(parts), { \(try authoredUnionValue("$0", type: first)) }, "
                + "{ \(try authoredUnionValue("$0", type: second)) }))"
        case .dictionary(let key, let element) where !storesUnion(key):
            return "(try \(value).mapValues { \(try authoredUnionValue("$0", type: element)) })"
        default:
            throw unsupported("a control field that holds a OneOf inside this collection")
        }
    }

    /// `value` of the author's own type, as the generated storage type `type`.
    private func storedUnionValue(_ value: String, type: CompiledValueType) throws -> String {
        guard storesUnion(type) else { return value }
        switch type {
        case .oneOf(let first, let second):
            let name = try swiftType(type)
            return "(try SwiftTLA._storedOneOf(\(value), { \(name).first(\(try storedUnionValue("$0", type: first))) }, "
                + "{ \(name).second(\(try storedUnionValue("$0", type: second))) }))"
        case .dictionary(let key, let element) where !storesUnion(key):
            return "(try \(value).mapValues { \(try storedUnionValue("$0", type: element)) })"
        default:
            throw unsupported("a control field that holds a OneOf inside this collection")
        }
    }

    /// A control field's snapshot storage `value`, as the author's stored property holds it.
    func authoredControlValue(_ id: VariableID, from value: String) throws -> String {
        if let type = program.variableTypes[id], storesUnion(type) { return try authoredUnionValue(value, type: type) }
        switch storageProjection(id) {
        case .string: return "try SwiftTLA._nativeAuthoredString(\(value))"
        case .stringKeyedDictionary: return "try SwiftTLA._nativeAuthoredStringKeyedDictionary(\(value))"
        case .checked: return "try SwiftTLA._nativeCheckedProjection(\(value))"
        case nil: return value
        }
    }

    /// The author's stored control property `value`, as the snapshot stores it.
    func nativeControlValue(_ id: VariableID, from value: String) throws -> String {
        if let type = program.variableTypes[id], storesUnion(type) { return try storedUnionValue(value, type: type) }
        switch storageProjection(id) {
        case .string: return "SwiftTLA._NativeString(sourceString: \(value))"
        case .stringKeyedDictionary: return "(try SwiftTLA._nativeFormalStringKeyedDictionary(\(value)))"
        case .checked: return "(try SwiftTLA._nativeCheckedProjection(\(value)) as \(try swiftType(program.variableTypes[id]!)))"
        case nil: return value
        }
    }

    func nativeStateValue(_ id: VariableID, from value: String) throws -> String {
        switch stateProjection(id) {
        case .string: return "SwiftTLA._NativeString(sourceString: \(value))"
        case .stringKeyedDictionary: return "(try SwiftTLA._nativeFormalStringKeyedDictionary(\(value)))"
        case .checked:
            let type = try swiftType(program.variableTypes[id]!)
            return "(try SwiftTLA._nativeCheckedProjection(\(value)) as \(type))"
        case nil: return value
        }
    }

    func materializedSnapshotValue(_ id: VariableID, type: CompiledValueType) throws -> String {
        guard case .stringKeyedDictionary = stateProjection(id), let field = stateMemberNames[id],
              case .dictionary(_, let element) = type else {
            return try formalValue(stateValue(id, prefix: "snapshot."), type: type, receiver: "Self")
        }
        // The typed state read is useful for computation. A materialized projection can apply the
        // same NFC conversion as it builds the formal function, skipping the intermediate dictionary.
        let key = "SwiftTLA._nativeFormalString(SwiftTLA._NativeString(sourceString: entry.key).formalString)"
        let body = try formalDictionaryValueExpression("value", key: key, element: element)
        let valueType = try swiftType(element)
        let project = sharedFunctionName("_nativeFormalValue", signature:
            "(_ value: [\(nativeStringType): \(valueType)]) throws -> SwiftTLA.TLAValue { return \(body) }")
        return "try Self.\(project)(snapshot.state.\(field))"
    }

    func stateValue(_ id: VariableID, prefix: String = "state.") throws -> String {
        guard !prefix.isEmpty, let field = stateMemberNames[id] else { return prefix + variable(id) }
        if let scope = stateProjectionScopes.last(where: { $0.snapshot == prefix }), needsStateProjection(id) {
            scope.reads.insert(id)
            return "(try \(scope.name)\(id.ordinal)())"
        }
        return try nativeStateValue(id, from: prefix + "state." + field)
    }

    /// The projected state variables one evaluation of one immutable snapshot reads.
    final class StateProjectionScope {
        let snapshot: String
        let name: String
        var reads: Set<VariableID> = []
        init(snapshot: String, name: String) {
            self.snapshot = snapshot
            self.name = name
        }
    }

    /// Opens an evaluation scope of the immutable snapshot `snapshot`: until the matching
    /// `leaveStateProjection()`, a read of an authored state variable that needs projection
    /// names a lazy local instead of projecting. Pair it with `defer { leaveStateProjection() }`.
    mutating func enterStateProjection(of snapshot: String = "state.", named name: String = nativeStateProjectionPrefix + "State")
        -> StateProjectionScope {
        let scope = StateProjectionScope(snapshot: snapshot, name: name)
        stateProjectionScopes.append(scope)
        return scope
    }

    mutating func leaveStateProjection() { stateProjectionScopes.removeLast() }

    /// The lazy locals of `scope`, for the top of the function or closure that owns its snapshot.
    /// A variable that is never read is never projected, and a failed projection throws at the
    /// read that first needs it, as a direct read would.
    func stateProjectionDeclarations(_ scope: StateProjectionScope) throws -> [String] {
        try scope.reads.sorted { $0.ordinal < $1.ordinal }.map { id in
            try cachedBinding(named: scope.name + String(id.ordinal), type: program.variableTypes[id]!,
                value: nativeStateValue(id, from: scope.snapshot + "state." + stateMemberNames[id]!))
        }
    }

    /// Emits `body` so that it projects each authored state variable of `snapshot` at most once.
    mutating func projectingStateOnce<Result>(
        of snapshot: String = "state.", named name: String = nativeStateProjectionPrefix + "State",
        _ body: (inout SwiftEmitter) throws -> Result
    ) throws -> (declarations: [String], result: Result) {
        let scope = enterStateProjection(of: snapshot, named: name)
        defer { leaveStateProjection() }
        let result = try body(&self)
        return (try stateProjectionDeclarations(scope), result)
    }

    /// A single-expression body that projects each state variable of `snapshot` at most once.
    mutating func projectingStateOnce(
        of snapshot: String = "state.", named name: String = nativeStateProjectionPrefix + "State",
        expression body: (inout SwiftEmitter) throws -> String
    ) throws -> String {
        let (declarations, value) = try projectingStateOnce(of: snapshot, named: name, body)
        return declarations.isEmpty ? value : (declarations + ["return \(value)"]).joined(separator: "\n")
    }

    /// Emits `body` over the snapshots `state` and `nextState`, projecting each variable of each at most once.
    mutating func projectingTransitionOnce<Result>(
        _ body: (inout SwiftEmitter) throws -> Result
    ) throws -> (declarations: [String], result: Result) {
        let (next, (current, result)) = try projectingStateOnce(of: "nextState.", named: nativeStateProjectionPrefix + "NextState") { emitter in
            try emitter.projectingStateOnce(body)
        }
        return (current + next, result)
    }

    /// A single-expression body over `state` and `nextState` that projects each variable of each at most once.
    mutating func projectingTransitionOnce(expression body: (inout SwiftEmitter) throws -> String) throws -> String {
        let (declarations, value) = try projectingTransitionOnce(body)
        return declarations.isEmpty ? value : (declarations + ["return \(value)"]).joined(separator: "\n")
    }

    func binder(_ id: BinderID) -> String { "_\(program.binderNames[id]!)_\(id.ordinal)" }

    private func localValueBinding(named name: String, type: CompiledValueType, value: String,
                                   eager: Bool) throws -> (declaration: String, read: String) {
        if eager {
            return ("let \(name): \(try swiftType(type)) = \(value)\n_ = \(name)", name)
        }
        return try (cachedBinding(named: name, type: type, value: value), "(try \(name)())")
    }

    func cachedBinding(named name: String, type: CompiledValueType, value: String) throws -> String {
        let valueType = try swiftType(type)
        return """
        var \(name)Value: \(valueType)?
        func \(name)() throws -> \(valueType) {
            if let value = \(name)Value { return value }
            let value = \(value)
            \(name)Value = value
            return value
        }
        """
    }

    func fieldName(_ type: CompiledValueType, index: Int, escaped: Bool = true) -> String {
        switch type {
        case .record(let fields), .nominalRecord(_, let fields): return escaped ? "`\(fields[index].name)`" : fields[index].name
        case .tuple(let elements):
            if NativeTypeDeclarations.usesPublicTuple(type, authoredRecords: model.authoredStorageRecords) {
                return ["first", "second", "third", "fourth", "fifth"][index]
            }
            return elements.count == 2 ? (index == 0 ? "first" : "second") : "element\(index + 1)"
        default: preconditionFailure("Field naming requires resolved record or tuple types")
        }
    }

    /// A field of an authored record that the author stores as a Swift type other than the one generated code
    /// computes with. A Swift dictionary with nominal keys stores only checked, representable values.
    enum AuthoredFieldStorage {
        case swiftString
        case swiftSet(identity: Int)
        case swiftDictionary(nativeType: String)
    }

    func authoredFieldStorage(_ type: CompiledValueType, index: Int) -> AuthoredFieldStorage? {
        guard case .nominalRecord(_, let fields) = type,
              let authored = model.authoredRecordFields[type]?[fields[index].name] else { return nil }
        let computed = computedSwiftType(fields[index].type)
        switch (authored, computed) {
        case (.swiftString, .formalString?): return .swiftString
        case (.swiftSet(let member), .formalSet(let computedMember)?) where member == computedMember:
            return nativeSetIdentity(for: fields[index].type).map { .swiftSet(identity: $0) }
        case (.swiftDictionary, _):
            return nativeDictionaryIdentities(for: fields[index].type).map {
                .swiftDictionary(nativeType: "SwiftTLA._NativeDictionary<_SetIdentity\($0.key), _SetIdentity\($0.value)>")
            }
        case (_, let computed?) where computed != authored:
            // Any other authored spelling: a checked conversion through its formal value.
            return (try? swiftType(fields[index].type)).map { .swiftDictionary(nativeType: $0) }
        default: return nil
        }
    }

    func checksDictionaryFieldProjection(_ type: CompiledValueType, index: Int) -> Bool {
        if case .swiftDictionary? = authoredFieldStorage(type, index: index) { return true }
        return false
    }

    func storedFormalFieldValue(_ base: String, type: CompiledValueType, index: Int) -> String {
        "\(base).\(fieldName(type, index: index)).tlaValue"
    }

    /// Every field of every authored record is the author's type, the computed type, or one of the
    /// storages `authoredFieldStorage` reads and writes. Any other spelling has no generated form.
    func verifyAuthoredRecordFields() throws {
        for type in typeDeclarations.nominalRecords {
            guard case .nominalRecord(let name, let fields) = type, let authored = model.authoredRecordFields[type] else { continue }
            for (index, field) in fields.enumerated() {
                guard let spelling = authored[field.name], authoredFieldStorage(type, index: index) == nil else { continue }
                if case .builder = spelling { continue }
                guard let computed = computedSwiftType(field.type), computed != spelling else { continue }
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                    path: "types.\(name).\(field.name)", expected: "the field's Swift type \(computed)",
                    actual: "\(spelling)", nextSafeAction: "Declare the field with the Swift type the model computes with.")
            }
        }
    }

    func fieldRead(_ base: String, type: CompiledValueType, index: Int) -> String {
        let read = base + "." + fieldName(type, index: index)
        switch authoredFieldStorage(type, index: index) {
        case .swiftString: return "SwiftTLA._NativeString(sourceString: \(read))"
        case .swiftSet(let identity): return "SwiftTLA._NativeSet<_SetIdentity\(identity)>(\(read))"
        case .swiftDictionary(let nativeType): return "(try SwiftTLA._nativeCheckedProjection(\(read)) as \(nativeType))"
        case nil: return read
        }
    }

    func fieldArgument(_ value: String, type: CompiledValueType, index: Int) -> String {
        let field = fieldName(type, index: index, escaped: false)
        switch authoredFieldStorage(type, index: index) {
        case .swiftString: return field + ": try SwiftTLA._nativeAuthoredString(" + value + ")"
        case .swiftSet: return field + ": try SwiftTLA._nativeAuthoredSet(" + value + ")"
        case .swiftDictionary(let nativeType):
            return "\(field): try SwiftTLA._nativeCheckedProjection((\(value)) as \(nativeType))"
        case nil: return field + ": " + value
        }
    }

    /// A record field argument from a literal. A string literal is written in Unicode NFC, the form the machine stores.
    func fieldLiteralArgument(_ value: CompiledValue, as fieldType: CompiledValueType, type: CompiledValueType, index: Int) throws -> String {
        guard case .string(let text) = value, case .swiftString? = authoredFieldStorage(type, index: index) else {
            return fieldArgument(try literal(value, as: fieldType), type: type, index: index)
        }
        return fieldName(type, index: index, escaped: false) + ": " + String(reflecting: text.precomposedStringWithCanonicalMapping)
    }

    func finiteCaseName(_ members: [CompiledValue], index: Int) -> String {
        let display: String
        switch members[index] {
        case .string(let value), .constant(let value): display = value
        case .integer(let value): display = value < 0 ? "minus_" + String(value.magnitude) : String(value)
        case .boolean(let value): display = value ? "true" : "false"
        default: display = "value"
        }
        let name = String(display.unicodeScalars.map { scalar -> Character in
            switch scalar.value {
            case 65...90, 97...122, 48...57, 95: Character(String(scalar))
            default: "_"
            }
        })
        return "member_\(name)_\(index)"
    }

    func literal(_ value: CompiledValue, as type: CompiledValueType) throws -> String {
        if let alternatives = type.unionAlternatives {
            for (index, alternative) in alternatives.enumerated() {
                if let payload = try? literal(value, as: alternative) {
                    return try unionValue(payload, type: type, index: index)
                }
            }
            throw unsupported("literal outside union")
        }
        if case .finite(let members) = type {
            guard let index = members.firstIndex(of: value) else { throw unsupported("literal outside finite union") }
            return "\(try swiftType(type)).\(finiteCaseName(members, index: index))"
        }
        if case .named(let name) = type {
            if let members = program.enums.cases[name],
               let item = members.first(where: { $0.value == value }) {
                let owner = name.hasSuffix("?") ? try swiftType(type) : name
                return "\(owner).\(enumMember(item.name, of: name))"
            }
            throw unsupported("literal of \(name)")
        }
        switch (value, type) {
        case (.integer(let value), .int): return value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(value)
        case (.boolean(let value), .bool): return String(value)
        case (.string(let value), .string): return String(reflecting: value.precomposedStringWithCanonicalMapping)
        case (.constant(let value), .modelValue):
            guard let caseName = typeDeclarations.modelValueCases[value] else {
                throw unsupported("unresolved model value")
            }
            return "_ModelValue.\(caseName)"
        case (.controlLocation(let id), .controlLocation): return "_ControlLocation.location\(id.ordinal)"
        default: return try aggregateLiteral(value, as: type)
        }
    }

    private func aggregateLiteral(_ value: CompiledValue, as type: CompiledValueType) throws -> String {
        switch (value, type) {
        case (.set(let values), .set(let element)):
            let members = try values.sorted().map { try literal($0, as: element) }.joined(separator: ", ")
            return "SwiftTLA._nativeSet([\(members)], as: \(try swiftType(type)).self)"
        case (.tuple(let values), .array(let element)):
            if values.isEmpty { return "\(try swiftType(type))()" }
            return "[\(try values.map { try literal($0, as: element) }.joined(separator: ", "))]"
        case (.tuple(let values), .dictionary) where values.isEmpty:
            return "\(try swiftType(type))()"
        case (.tuple(let values), .tuple(let elements)) where values.count == elements.count:
            let name = try swiftType(type)
            return "\(name)(\(try values.indices.map { index in fieldArgument(try literal(values[index], as: elements[index]), type: type, index: index) }.joined(separator: ", ")))"
        case (.function(let values), .dictionary(let key, let element)):
            if values.isEmpty { return "\(try swiftType(type))()" }
            return "[\(try values.keys.sorted().map { "\(try literal($0, as: key)): \(try literal(values[$0]!, as: element))" }.joined(separator: ", "))]"
        case (.record(let value), .record(let fields)), (.record(let value), .nominalRecord(_, let fields)):
            guard value.fields.map(\.key) == fields.map({ CompiledValue.string($0.name) }).sorted() else {
                throw unsupported("record literal must contain exactly the declared fields")
            }
            let name = try swiftType(type)
            let arguments = try fields.enumerated().map { index, field in
                guard let value = value.fields.first(where: { $0.key == .string(field.name) })?.value else {
                    throw unsupported("record field \(field.name)")
                }
                return try fieldLiteralArgument(value, as: field.type, type: type, index: index)
            }
            return "\(name)(\(arguments.joined(separator: ", ")))"
        default: throw unsupported("literal \(value) as \(type)")
        }
    }

    func projected(_ value: String, from source: CompiledValueType, to destination: CompiledValueType?) throws -> String {
        guard let destination, source != destination else { return value }
        if source.unionAlternatives != nil { return try unionProjection(value, from: source, to: destination, checked: false) }
        if let alternatives = destination.unionAlternatives,
           case .alternative(let index)? = try program.unionInjection(from: source, to: destination) {
            return try unionValue(projected(value, from: source, to: alternatives[index]), type: destination, index: index)
        }
        if case .dictionary(let sourceKey, let sourceValue) = source,
           case .dictionary(let targetKey, let targetValue) = destination {
            let key = try projected("entry.key", from: sourceKey, to: targetKey)
            let item = try projected("entry.value", from: sourceValue, to: targetValue)
            return "\(try dictionaryConstructor(destination))(uniqueKeysWithValues: (\(value)).map { entry in (\(key), \(item)) })"
        }
        if case .set(let input) = source, case .set(let output) = destination {
            return "\(try swiftType(destination))((\(value)).map { element in \(try projected("element", from: input, to: output)) })"
        }
        if case .array(let input) = source, case .array(let output) = destination {
            return "(\(value)).map { element in \(try projected("element", from: input, to: output)) }"
        }
        let sourceFields: [CompiledValueType]?
        let destinationFields: [CompiledValueType]?
        switch (source, destination) {
        case (.tuple(let input), .tuple(let output)):
            sourceFields = input
            destinationFields = output
        case (.record(let input), .record(let output)):
            sourceFields = input.map(\.type); destinationFields = output.map(\.type)
        default: sourceFields = nil; destinationFields = nil
        }
        if let sourceFields, let destinationFields {
            let arguments = try zip(sourceFields, destinationFields).enumerated().map { index, pair in
                fieldArgument(try projected(fieldRead("source", type: source, index: index), from: pair.0, to: pair.1), type: destination, index: index)
            }.joined(separator: ", ")
            let checked = sourceFields.indices.contains {
                checksDictionaryFieldProjection(source, index: $0) || checksDictionaryFieldProjection(destination, index: $0)
            }
            if checked {
                return "(try { (source: \(try swiftType(source))) throws -> \(try swiftType(destination)) in "
                    + "\(try swiftType(destination))(\(arguments)) }(\(value)))"
            }
            return "({ (source: \(try swiftType(source))) -> \(try swiftType(destination)) in \(try swiftType(destination))(\(arguments)) })(\(value))"
        }
        let cases: String
        switch source {
        case .named(let name):
            guard let members = program.enums.cases[name] else { throw unsupported("enum declaration for \(name)") }
            cases = try members.map { item in
                "case .\(enumMember(item.name, of: name)): return \(try injected(item.value, into: destination))"
            }.joined(separator: "\n")
        case .finite(let members):
            cases = try members.indices.map { index in
                "case .\(finiteCaseName(members, index: index)): return \(try injected(members[index], into: destination))"
            }.joined(separator: "\n")
        default: throw unsupported("native projection from \(source) to \(destination)")
        }
        if destination.unionAlternatives != nil {
            return try projectionSwitch(value, from: source, to: destination, cases: cases, checked: false)
        }
        return "({ (value: \(try swiftType(source))) -> \(try swiftType(destination)) in\nswitch value { \(cases) } })(\(value))"
    }

    func containsSourceNominal(_ type: CompiledValueType) -> Bool {
        model.containsSourceNominal(type)
    }

    mutating func nominalSetElements(
        _ node: IRExpr, state: String, substitutions: [BinderID: String] = [:],
        activeFunctions: Set<ResolvedFunctionID> = []
    ) throws -> String? {
        guard case .set(let element) = node.resultType, containsSourceNominal(element),
              !hasSymbolicMembership(node) else { return nil }
        func emit(_ value: IRExpr) throws -> String {
            try self.expression(value, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        func fragment(_ source: String) -> String {
            expressionFragments?.insert(source) ?? source
        }
        func retained(_ value: IRExpr) throws -> String {
            if let members = try nominalSetElements(value, state: state, substitutions: substitutions,
                activeFunctions: activeFunctions) { return members }
            guard case .set(let member) = value.resultType else { throw unsupported("record domain") }
            return "[\(try swiftType(member))](\(try emit(value)))"
        }
        let members: String
        var prelude = ""
        switch node.operation {
        case .ifThenElse:
            // Either selected branch already returns distinct members in modeled order.
            return try fragment("(\(emit(node.children[0])) ? \(retained(node.children[1])) : \(retained(node.children[2])))")
        case .setLiteral:
            members = "[\(try node.children.map { try emit($0) }.joined(separator: ", "))]"
        case .value(.set(let values)):
            members = "[\(try values.sorted().map { try literal($0, as: element) }.joined(separator: ", "))]"
        case .setFilter(let binding):
            let previousType = nativeBinderTypes.updateValue(element, forKey: binding)
            defer { nativeBinderTypes[binding] = previousType }
            let sorted = "SwiftTLA._nativeSorted(\(try retained(node.children[0])), by: \(try ordering(element)))"
            let predicate = "(\(binder(binding)): \(try swiftType(element))) throws -> \(nativeBoolType) in \(try emit(node.children[1]))"
            members = "(try SwiftTLA._nativeFilter(\(sorted)) { \(predicate) })"
        case .setMap(let binding):
            guard case .set(let input) = node.children[1].resultType else { throw unsupported("record map domain") }
            let previousType = nativeBinderTypes.updateValue(input, forKey: binding)
            defer { nativeBinderTypes[binding] = previousType }
            let sorted = "SwiftTLA._nativeSorted(\(try retained(node.children[1])), by: \(try ordering(input)))"
            let transform = "(\(binder(binding)): \(try swiftType(input))) throws -> \(try swiftType(element)) in \(try emit(node.children[0]))"
            members = "(try SwiftTLA._nativeMap(\(sorted)) { \(transform) })"
        case .union, .intersection, .setDifference:
            prelude = "let _recordLeft = \(try retained(node.children[0]))\nlet _recordRight = \(try retained(node.children[1]))"
            if case .union = node.operation {
                members = "SwiftTLA._nativeSequenceConcatenate(_recordLeft, _recordRight)"
            } else {
                let negate = if case .setDifference = node.operation { "!" } else { "" }
                let equivalent = "!(_recordOrder(_recordMember, _recordOther) || _recordOrder(_recordOther, _recordMember))"
                let contains = "SwiftTLA._nativeContains(_recordRight, where: { _recordOther in \(equivalent) })"
                members = "SwiftTLA._nativeFilter(_recordLeft) { _recordMember in \(negate)\(contains) }"
            }
        case .unionAll:
            let mapped = node.children[0]
            guard case .setMap(let binding) = mapped.operation,
                  case .set(let input) = mapped.children[1].resultType else { return nil }
            let previousType = nativeBinderTypes.updateValue(input, forKey: binding)
            defer { nativeBinderTypes[binding] = previousType }
            let sorted = "SwiftTLA._nativeSorted(\(try retained(mapped.children[1])), by: \(try ordering(input)))"
            let transform = "(\(binder(binding)): \(try swiftType(input))) throws -> [\(try swiftType(element))] in "
                + (try retained(mapped.children[0]))
            members = "(try SwiftTLA._nativeFlatMap(\(sorted)) { \(transform) })"
        default: return nil
        }
        let order: String?
        switch node.operation {
        case .intersection, .setDifference:
            prelude = "let _recordOrder = \(try crossOrdering(element, element))\n" + prelude
            order = "_recordOrder"
        default: order = nil
        }
        let elements = fragment(members)
        let result: String
        // These fields have the same equivalence under structural ordering and modeled hashing.
        if let fields = element.recordFields, fields.allSatisfy({ [.int, .bool, .string].contains($0.type) }),
           let identity = typeDeclarations.identityElements.firstIndex(of: element) {
            result = "[\(try swiftType(element))](SwiftTLA._NativeSet<_SetIdentity\(identity)>(\(elements)))"
        } else {
            let comparator = try order ?? crossOrdering(element, element)
            result = "SwiftTLA._nativeDistinctMembers(\(elements), orderedBy: \(comparator))"
        }
        guard !prelude.isEmpty else { return fragment(result) }
        return try fragment("""
        (try { () throws -> [\(swiftType(element))] in
            \(prelude)
            return \(fragment(result))
        }())
        """)
    }

    func enumRankCases(_ name: String) throws -> String {
        guard let members = program.enums.cases[name] else { throw unsupported("ordering opaque type \(name)") }
        let values = Set(members.map(\.value)).sorted()
        let ranks = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.element, $0.offset) })
        return members.map { "case .\(enumMember($0.name, of: name)): return \(ranks[$0.value]!)" }.joined(separator: "\n")
    }

    /// Emits a native comparator matching CompiledValue's structural order.
    func ordering(_ type: CompiledValueType) throws -> String {
        let name = try swiftType(type)
        let body: String
        switch type {
        case .int, .string: body = "return SwiftTLA._nativeLess(lhs, rhs)"
        case .bool: body = "return !lhs && rhs"
        case .controlLocation, .modelValue: body = "return SwiftTLA._nativeLess(lhs.rawValue, rhs.rawValue)"
        // Only iteration order: the compiler rejects every result that depends on the order of keys.
        case .parameter: body = "return SwiftTLA._nativeLess(lhs.tlaValue, rhs.tlaValue)"
        case .finite(let members):
            let cases = members.indices.map { "case .\(finiteCaseName(members, index: $0)): return \($0)" }.joined(separator: "\n")
            let rank = rankFunction(type: name, cases: cases)
            body = "return \(rank)(lhs) < \(rank)(rhs)"
        case .named(let name):
            let rank = "\(model.machineTypeName).\(try enumRankName(name))"
            body = "return \(rank)(lhs) < \(rank)(rhs)"
        case .array(let element):
            body = "return SwiftTLA._nativeLexicographicallyPrecedes(lhs, rhs, by: \(try ordering(element)))"
        case .set(let element):
            let order = try ordering(element)
            body = "let order = \(order); return SwiftTLA._nativeLexicographicallyPrecedes("
                + "SwiftTLA._nativeSorted(lhs, by: order), SwiftTLA._nativeSorted(rhs, by: order), by: order)"
        case .dictionary(let key, let value):
            let keyOrder = try ordering(key)
            let valueOrder = try ordering(value)
            let equalKeys = nativeDictionaryIdentities(for: type).map { "_SetIdentity\($0.key).equal(a.key, b.key)" } ?? "a.key == b.key"
            body = """
            let keyOrder = \(keyOrder)
            let valueOrder = \(valueOrder)
            let left = lhs.sorted { keyOrder($0.key, $1.key) }
            let right = rhs.sorted { keyOrder($0.key, $1.key) }
            return left.lexicographicallyPrecedes(right) { a, b in
                \(equalKeys) ? valueOrder(a.value, b.value) : keyOrder(a.key, b.key)
            }
            """
        case .record(let fields), .nominalRecord(_, let fields):
            body = try fields.indices.sorted { fields[$0].name < fields[$1].name }.map { index in
                if checksDictionaryFieldProjection(type, index: index) {
                    return """
                    let left\(index) = \(storedFormalFieldValue("lhs", type: type, index: index))
                    let right\(index) = \(storedFormalFieldValue("rhs", type: type, index: index))
                    if left\(index) != right\(index) { return left\(index) < right\(index) }
                    """
                }
                let left = fieldRead("lhs", type: type, index: index)
                let right = fieldRead("rhs", type: type, index: index)
                return "if \(left) != \(right) { return (\(try ordering(fields[index].type)))(\(left), \(right)) }"
            }.joined(separator: "\n") + "\nreturn false"
        case .tuple(let elements):
            body = try elements.enumerated().map { index, element in
                "if \(fieldRead("lhs", type: type, index: index)) != \(fieldRead("rhs", type: type, index: index)) { return (\(try ordering(element)))(\(fieldRead("lhs", type: type, index: index)), \(fieldRead("rhs", type: type, index: index))) }"
            }.joined(separator: "\n") + "\nreturn false"
        case .union, .oneOf: body = try unionOrdering(type)
        case .unknown: throw unsupported("unresolved structural order")
        }
        switch type {
        case .array, .set, .dictionary, .record, .nominalRecord, .tuple, .union, .oneOf:
            return sharedFunction("_nativeOrder",
                signature: "(_ lhs: \(name), _ rhs: \(name)) -> \(nativeBoolType) {\n\(body)\n}")
        default:
            return "{ (lhs: \(name), rhs: \(name)) -> \(nativeBoolType) in\n\(body)\n}"
        }
    }

    private struct OperatorInputs {
        var variables: Set<VariableID> = []
        var readParameters: Set<BinderID> = []
        var configuration = false
        var contextDependent = false
        var expressions: Set<IRExpr> = []
    }

    private mutating func operatorInputs(_ id: ResolvedFunctionID) -> OperatorInputs {
        if let prior = shared.inputs[id] { return prior }
        let parameters = Set(program.layout.parameters.map(\.binder))
        var inputs = OperatorInputs()
        var functions: Set<ResolvedFunctionID> = []
        var pending = [id]
        while let function = pending.popLast() {
            guard functions.insert(function).inserted else { continue }
            let resolved = program[function]
            let parameterBinders = Set(resolved.parameters.map(\.binder))
            var bound = parameterBinders
            var reads: Set<BinderID> = []
            var nodes = [resolved.body] + [resolved.domainGuard].compactMap { $0 }
            while let node = nodes.popLast() {
                inputs.expressions.insert(node)
                switch node.operation {
                case .call(let target): pending.append(target)
                case .stateVariable(let variable): inputs.variables.insert(variable)
                case .boundValue(let binding): reads.insert(binding)
                case .setFilter(let binding), .setMap(let binding), .forAll(let binding),
                     .exists(let binding), .choose(let binding), .sequenceSelect(let binding),
                     .functionLiteral(let binding), .letValue(let binding, _): bound.insert(binding)
                case .foldFunction(let fold):
                    bound.insert(fold.member)
                    bound.insert(fold.accumulator)
                case .variantSwitch(let selection): bound.formUnion(selection.boundBinders)
                case .checkingRegister, .setCheckingRegister, .checkingLevel, .checkingDiameter,
                     .enabledAction, .nextState, .stutteringStep, .printT, .printReturning:
                    inputs.contextDependent = true
                default: break
                }
                nodes.append(contentsOf: node.children)
            }
            if function == id { inputs.readParameters = reads.intersection(parameterBinders) }
            reads.subtract(bound)
            if !reads.isSubset(of: parameters) { inputs.contextDependent = true }
            if !reads.isDisjoint(with: parameters) { inputs.configuration = true }
        }
        shared.inputs[id] = inputs
        return inputs
    }

    private mutating func resolvedCall(
        _ id: ResolvedFunctionID, argumentRoots: [IRExpr], state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        shared.usesDepth = true
        let ownsDepth = !hasDepthScope
        hasDepthScope = true
        defer { if ownsDepth { hasDepthScope = false } }
        let arguments = try argumentRoots.map {
            "{ \(try expression($0, state: state, substitutions: substitutions, activeFunctions: activeFunctions)) }"
        }
        let code = try emitFunction(id, arguments: arguments,
            state: state, activeFunctions: activeFunctions)
        return ownsDepth ? "(try { () throws -> \(try swiftType(program[id].resultType)) in let _nativeDepth = _OperatorDepth(); return \(code) }())" : code
    }

    private mutating func emitFunction(
        _ id: ResolvedFunctionID, arguments: [String],
        state callerState: String, activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let inputs = operatorInputs(id)
        // Resumed operands, successor bindings and checking observations belong to their lexical site.
        let specialized = inputs.contextDependent
            || !inputs.expressions.isDisjoint(with: expressionValues.keys)
            || (invariantReadBindings.map { !inputs.expressions.isDisjoint(with: $0.keys) } ?? false)
            || (callerState == "nextState." && !successorBindings.isEmpty)
        let share = activeFunctions.contains(id) ? enclosingSharedOperator == id : !specialized
        if share {
            if shared.requestedOperators.insert(id).inserted { shared.pendingOperators.append(id) }
            var arguments = arguments + ["_nativeDepth"]
            arguments += try inputs.variables.sorted { $0.ordinal < $1.ordinal }.map { try stateValue($0, prefix: callerState) }
            if inputs.configuration { arguments.append("configuration") }
            return "(try \(model.machineTypeName)._nativeOperatorBody\(id.ordinal)(\(arguments.joined(separator: ", "))))"
        }
        let functionName = "_operator\(id.ordinal)"
        let call = "try \(functionName)(\(arguments.joined(separator: ", ")))"
        if activeFunctions.contains(id) { return "(\(call))" }
        let resolved = program[id]
        let declaration = try operatorDeclaration(id, name: functionName, state: callerState, activeFunctions: activeFunctions)
        let code = """
        (try { () throws -> \(try swiftType(resolved.resultType)) in
            \(declaration)
            return \(call)
        }())
        """
        // Value literals are escaped onto one source line. Discard template
        // indentation so SwiftSyntax can format the generated expression.
        let unindented = code.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.drop(while: { $0 == " " || $0 == "\t" }) }
            .joined(separator: "\n")
        return ExprSyntax(stringLiteral: unindented).formatted().description
    }

    private mutating func operatorDeclaration(_ id: ResolvedFunctionID, name functionName: String,
        state: String, activeFunctions: Set<ResolvedFunctionID>, sharedInputs: OperatorInputs? = nil) throws -> String {
        let resolved = program[id]
        let parameters = resolved.parameters
        let readParameters = sharedInputs?.readParameters ?? operatorInputs(id).readParameters
        var declarations: [String] = []
        var nested: [BinderID: String] = [:]
        for (parameter, type) in parameters {
            declarations.append("_ _input\(parameter.ordinal): @escaping () throws -> \(try swiftType(type))")
            nested[parameter] = "(try \(binder(parameter))())"
        }
        if let inputs = sharedInputs {
            declarations.append("_ _nativeDepth: _OperatorDepth")
            for variableID in inputs.variables.sorted(by: { $0.ordinal < $1.ordinal }) {
                declarations.append("_ \(variable(variableID)): \(try swiftType(program.variableTypes[variableID]!))")
            }
            if inputs.configuration { declarations.append("_ configuration: Configuration") }
        }
        let domainGuard = try resolved.domainGuard.map {
            "guard \(try expression($0, state: state, substitutions: nested, activeFunctions: activeFunctions.union([id]))) else { throw NativeMachineEvaluationError.functionArgumentOutsideDomain }"
        } ?? ""
        let depthGuard = """
        guard _nativeDepth.value < SwiftTLA._nativeMaximumRecursiveDepth() else {
            throw NativeMachineEvaluationError.recursionDepthExceeded(SwiftTLA._nativeMaximumRecursiveDepth())
        }
        _nativeDepth.value += 1
        """
        let body: String
        let functionPlan = functionPlan(for: id)
        if case .loop(let parameterOrder, let tailPlan) = functionPlan {
            let inputs = parameterOrder.map {
                "var _tailArgument\($0.ordinal) = _input\($0.ordinal)"
            }.joined(separator: "\n")
            let values = parameterOrder.map { parameter in
                let binding = readParameters.contains(parameter) ? "let _tailValue\(parameter.ordinal)" : "_"
                return "\(binding) = try _tailArgument\(parameter.ordinal)()"
            }.joined(separator: "\n")
            var tailBindings: [BinderID: String] = [:]
            let deferredParameters = parameters.map(\.binder).filter { !parameterOrder.contains($0) }
            for parameter in parameterOrder {
                tailBindings[parameter] = "_tailValue\(parameter.ordinal)"
            }
            for parameter in deferredParameters {
                tailBindings[parameter] = "(try _readDeferred\(parameter.ordinal)())"
            }
            let deferredInputs = try parameters.compactMap { parameter, type -> String? in
                guard deferredParameters.contains(parameter) else { return nil }
                let name = String(parameter.ordinal)
                let valueType = try swiftType(type)
                return """
                var _deferredValue\(name): \(valueType)?
                var _deferredUpdates\(name): [(\(valueType)) throws -> \(valueType)] = []
                func _readDeferred\(name)() throws -> \(valueType) {
                    var value = try _deferredValue\(name) ?? _input\(name)()
                    for update in _deferredUpdates\(name) {
                        value = try update(value)
                    }
                    _deferredValue\(name) = value
                    _deferredUpdates\(name).removeAll(keepingCapacity: true)
                    return value
                }
                """
            }.joined(separator: "\n")
            let hasPendingReturns = tailPlan.hasPendingReturns
            let statements = try recursiveBody(tailPlan, function: id, depthGuard: depthGuard,
                state: state, substitutions: tailBindings, activeFunctions: activeFunctions.union([id]), hasPendingReturns: hasPendingReturns)
            let resultType = try swiftType(resolved.resultType)
            let pendingReturns = hasPendingReturns
                ? """
                var _pendingReturns: [(depth: \(nativeIntType), apply: (\(resultType)) throws -> \(resultType)?)] = []
                // Continuations can schedule more returns; release them on failure too.
                defer { _pendingReturns.removeAll() }
                """ : ""
            let iteration = hasPendingReturns ? """
            guard var returnedValue = try ({ () throws -> \(resultType)? in
                \(statements)
            })() else { continue }
            while let frame = _pendingReturns.popLast() {
                _nativeDepth.value = frame.depth
                guard let value = try frame.apply(returnedValue) else { continue _recursiveEvaluation }
                returnedValue = value
            }
            return returnedValue
            """ : statements
            body = """
            let entryDepth = _nativeDepth.value
            defer { _nativeDepth.value = entryDepth }
            \(inputs)
            \(deferredInputs)
            \(pendingReturns)
            _recursiveEvaluation: while true {
                \(depthGuard)
                \(values)
                \(iteration)
            }
            """
        } else {
            let eagerParameters = Set(functionPlan.parameterOrder)
            var argumentBindings: [String] = []
            for parameter in functionPlan.parameterOrder {
                let name = binder(parameter)
                let binding = readParameters.contains(parameter) ? "let \(name)" : "_"
                argumentBindings.append("\(binding) = try _input\(parameter.ordinal)()")
                nested[parameter] = name
            }
            for (parameter, type) in parameters where !eagerParameters.contains(parameter) {
                argumentBindings.append(try cachedBinding(named: binder(parameter), type: type, value: "try _input\(parameter.ordinal)()"))
            }
            let bindingCode = argumentBindings
                .flatMap { $0.split(separator: "\n", omittingEmptySubsequences: false) }
                .joined(separator: "\n        ")
            let result = try expression(resolved.body, state: state, substitutions: nested, activeFunctions: activeFunctions.union([id]))
            body = """
            \(depthGuard)
            defer { _nativeDepth.value -= 1 }
            \(bindingCode)
            \(domainGuard)
            return \(result)
            """
        }
        return "func \(functionName)(\(declarations.joined(separator: ", "))) throws -> \(try swiftType(resolved.resultType)) {\n\(body)\n}"
    }

    private mutating func recursiveBody(
        _ body: SwiftLowering.Body, function: ResolvedFunctionID, depthGuard: String,
        state: String, substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>, hasPendingReturns: Bool
    ) throws -> String {
        switch body {
        case .result(let value):
            return "return \(try expression(value, state: state, substitutions: substitutions, activeFunctions: activeFunctions))"
        case .resume(let operand, let before, let body, let continuation):
            var captures: [String] = []
            let outerValues = expressionValues
            defer { expressionValues = outerValues }
            for id in before {
                let name = "_returnOperand\(ordinal(for: id))"
                captures.append("let \(name): \(try swiftType(id.resultType)) = \(try expression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions))")
                expressionValues[id] = name
            }
            let returnedOperand = "_returnedOperand\(ordinal(for: operand))"
            expressionValues[operand] = returnedOperand
            let resumed = try recursiveBody(continuation, function: function, depthGuard: depthGuard,
                state: state, substitutions: substitutions, activeFunctions: activeFunctions, hasPendingReturns: hasPendingReturns)
            expressionValues = outerValues
            let next = try recursiveBody(body, function: function, depthGuard: depthGuard,
                state: state, substitutions: substitutions, activeFunctions: activeFunctions, hasPendingReturns: hasPendingReturns)
            return """
            \(captures.joined(separator: "\n"))
            _pendingReturns.append((depth: _nativeDepth.value, apply: { \(returnedOperand) in \(resumed) }))
            \(next)
            """
        case .repeatCall(let arguments):
            let parameterOrder = functionPlan(for: function).parameterOrder
            let assignments = try zip(program[function].parameters.map(\.binder), arguments).map { parameter, argument in
                if !parameterOrder.contains(parameter) {
                    var deferredBindings = substitutions
                    deferredBindings[parameter] = "previousValue"
                    let value = try expression(argument, state: state, substitutions: deferredBindings, activeFunctions: activeFunctions)
                    return "_deferredUpdates\(parameter.ordinal).append({ previousValue in \(value) })"
                }
                let value = try expression(argument, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                return "_tailArgument\(parameter.ordinal) = { \(value) }"
            }
            return (assignments + [hasPendingReturns ? "return nil" : "continue"]).joined(separator: "\n")
        case .condition(let condition, let yes, let no):
            let predicate = try expression(condition, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            let yesBody = try recursiveBody(yes, function: function, depthGuard: depthGuard,
                state: state, substitutions: substitutions, activeFunctions: activeFunctions, hasPendingReturns: hasPendingReturns)
            let noBody = try recursiveBody(no, function: function, depthGuard: depthGuard,
                state: state, substitutions: substitutions, activeFunctions: activeFunctions, hasPendingReturns: hasPendingReturns)
            return "if \(predicate) {\n\(yesBody)\n} else {\n\(noBody)\n}"
        case .binding(let binderID, let value, let body, let eager):
            let valueCode = try expression(value, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            let binding = try localValueBinding(named: binder(binderID), type: value.resultType, value: valueCode, eager: eager)
            var nested = substitutions
            nested[binderID] = binding.read
            let bodyCode = try recursiveBody(body, function: function, depthGuard: depthGuard,
                state: state, substitutions: nested, activeFunctions: activeFunctions, hasPendingReturns: hasPendingReturns)
            return "\(binding.declaration)\n\(bodyCode)"
        case .call(let target, let arguments, let body):
            let callee = program[target]
            let readParameters = operatorInputs(target).readParameters
            var nested = substitutions
            var bindings: [String] = []
            for (index, pair) in zip(callee.parameters, arguments).enumerated() {
                let ((parameter, type), argument) = pair
                let getter = "_tailRead\(target.ordinal)_\(parameter.ordinal)"
                let value = try expression(argument, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                if index < callee.eagerArgumentCount {
                    if readParameters.contains(parameter) {
                        bindings.append("let \(getter): \(try swiftType(type)) = \(value)")
                        nested[parameter] = getter
                    } else {
                        bindings.append("_ = \(value)")
                    }
                } else {
                    bindings.append(try cachedBinding(named: getter, type: type, value: value))
                    nested[parameter] = "(try \(getter)())"
                }
            }
            let domainGuard = try callee.domainGuard.map {
                "guard \(try expression($0, state: state, substitutions: nested, activeFunctions: activeFunctions)) else { throw NativeMachineEvaluationError.functionArgumentOutsideDomain }"
            } ?? ""
            let bodyCode = try recursiveBody(body, function: function, depthGuard: depthGuard,
                state: state, substitutions: nested, activeFunctions: activeFunctions, hasPendingReturns: hasPendingReturns)
            return "\(depthGuard)\n\(bindings.joined(separator: "\n"))\n\(domainGuard)\n\(bodyCode)"
        }
    }

    mutating func expression(
        _ id: IRExpr, state: String = "state.", substitutions: [BinderID: String] = [:],
        activeFunctions: Set<ResolvedFunctionID> = []
    ) throws -> String {
        if let value = expressionValues[id] { return value }
        if let outlineParameters {
            if let name = outlineParameters[id.operation] { return name }
        } else if expressionValues.isEmpty, substitutions.isEmpty,
                  let index = program.expressionOutlining.uses[id] {
            return try outlinedExpression(index, state: state)
        }
        if case .choose = id.operation, isClosedChoice(id) {
            if let ordinal = closedChoices[id] { return "(try Self._closedChoice\(ordinal).get())" }
            let ordinal = closedChoices.count
            closedChoices[id] = ordinal
            // A static initializer is a separate declaration from the operand being assembled.
            let outerFragments = expressionFragments
            expressionFragments = nil
            defer { expressionFragments = outerFragments }
            let value = try expressionBody(id, state: "", substitutions: [:], activeFunctions: [])
            closedChoiceDeclarations.append("""
            private static let _closedChoice\(ordinal): Result<\(try swiftType(id.resultType)), any Error> = Result { \(value) }
            """)
            return "(try Self._closedChoice\(ordinal).get())"
        }
        let source = try expressionBody(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        if let fragments = expressionFragments {
            return fragments.insert(source)
        }
        return source
    }

    func sharedHelperDeclarations() throws -> [DeclSyntax] {
        // A shared call needs only its signature. Emit its body after the caller has unwound.
        var operators: [(ResolvedFunctionID, DeclSyntax)] = []
        var emitter = self
        emitter.hasDepthScope = true
        var index = 0
        while index < shared.pendingOperators.count {
            let id = shared.pendingOperators[index]
            emitter.enclosingSharedOperator = id
            let inputs = emitter.operatorInputs(id)
            let fragments = NativeExpressionFragments()
            emitter.expressionFragments = fragments
            let declaration = try emitter.operatorDeclaration(id, name: "_nativeOperatorBody\(id.ordinal)", state: "",
                activeFunctions: [], sharedInputs: inputs)
            guard let skeleton = try nativeDeclarations("private static " + declaration).first else {
                throw unsupported("missing shared operator declaration")
            }
            let function = fragments.assemble(skeleton)
            guard !function.hasError else { throw unsupported("invalid shared operator declaration") }
            operators.append((id, function))
            index += 1
        }
        let depth = shared.usesDepth ? ["private final class _OperatorDepth { var value = 0 }"] : []
        return try (depth + emitter.closedChoiceDeclarations + shared.declarations).flatMap(nativeDeclarations)
            + operators.sorted { $0.0.ordinal < $1.0.ordinal }.map(\.1)
    }

    private func isClosedChoice(_ root: IRExpr) -> Bool {
        var pending = [root]
        var bound: Set<BinderID> = []
        var referenced: Set<BinderID> = []
        while let expression = pending.popLast() {
            switch expression.operation {
            case .boundValue(let binder): referenced.insert(binder)
            case .setFilter(let binder), .setMap(let binder), .forAll(let binder),
                 .exists(let binder), .choose(let binder), .sequenceSelect(let binder),
                 .functionLiteral(let binder), .letValue(let binder, _):
                bound.insert(binder)
            case .foldFunction(let fold):
                bound.insert(fold.member)
                bound.insert(fold.accumulator)
            case .variantSwitch(let selection): bound.formUnion(selection.boundBinders)
            case .stateVariable, .checkingRegister, .setCheckingRegister, .checkingLevel, .checkingDiameter,
                 .enabledAction, .nextState, .stutteringStep, .printT, .printReturning, .call,
                 .checkedCall, .operatorReference, .operatorApplication, .letIn,
                 .integerSet, .stringSet, .typeParameterValues:
                return false
            default: break
            }
            pending.append(contentsOf: expression.children)
        }
        return referenced.isSubset(of: bound)
    }

    private mutating func expressionBody(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        switch id.operation {
        case .checkingRegister, .setCheckingRegister, .integerSet, .stringSet, .typeParameterValues, .checkingLevel,
             .checkingDiameter, .stutteringStep, .printT, .printReturning, .nextState:
            return try contextExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder, .negate:
            return try arithmeticExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .value(let value): return try literal(value, as: id.resultType)
        case .stateVariable(let variable): return try stateValue(variable, prefix: state)
        case .controlLocation(let location): return "_ControlLocation.location\(location.ordinal)"
        case .and, .or, .not:
            return try booleanExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .ifThenElse:
            return try conditionalExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .boundValue, .assertView, .convert:
            return try referenceExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .enabledAction, .equal, .notEqual,
             .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual:
            return try scalarExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .tupleAppend:
            return try appendExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .in:
            return try membershipExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .tupleLiteral:
            return try tupleLiteralExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .tupleAccess(let index):
            return try tupleAccessExpression(id.children[0], index: index, state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
        case .forAll(let binding), .exists(let binding):
            let all = if case .forAll = id.operation { true } else { false }
            return try quantifier(id, binding: binding, all: all, state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
        case .setLiteral, .subset, .union,
             .intersection, .setDifference, .cardinality, .integerRange, .setFilter,
             .setMap, .choose, .sequenceFromSet, .sequenceFromFunction,
             .powerSet, .sequenceSet, .unionAll, .functionSet, .randomSubset, .randomElement, .setSum:
            return try collectionExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .foldFunction, .sequenceSelect, .tupleDynamicAccess, .tupleRemoving, .tuplePrefix,
             .tupleReplacing, .tupleSwapping,
             .tupleLength, .tupleHead, .tupleTail, .tupleConcatenate:
            return try sequenceExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .domain:
            return try domainExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .functionLiteral(let binding):
            return try functionLiteralExpression(id, binding: binding, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .functionApply:
            return try functionApplicationExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .except, .recordLiteral, .variantLiteral, .recordAccess:
            return try aggregateExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .caseExpr, .letValue, .call, .variantSwitch:
            return try controlExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .operatorReference, .operatorApplication, .letIn, .checkedCall: throw unsupported("operator call must be resolved before native emission")
        }
    }

    private mutating func contextExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        switch id.operation {
        case .checkingRegister(let register), .setCheckingRegister(let register):
            guard let context = checkingContextName else {
                return "(try { () throws -> \(try swiftType(id.resultType)) in throw NativeMachineEvaluationError.checkingContextRequired }())"
            }
            let names = GeneratedMachineAPI.generatedIdentifiers(program.layout.checkingRegisters.map { $0.reference.name }, fallback: "register")
            let storage = "\(context)!.registers.\(names[register.ordinal])"
            let body: String
            if case .setCheckingRegister = id.operation {
                let value = try expression(id.children[0], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                let field = names[register.ordinal]
                body = "let value = \(value)\n\(context)!._assignCheckingRegister(value, at: \\.\(field))\nreturn true"
            } else {
                body = "return \(storage)"
            }
            return "(try { () throws -> \(try swiftType(id.resultType)) in\nguard \(context) != nil else { throw NativeMachineEvaluationError.checkingContextRequired }\n\(body)\n}())"
        case .integerSet: return "(try SwiftTLA._nativeIntegerSet())"
        case .stringSet: return "(try SwiftTLA._nativeStringSet())"
        case .typeParameterValues(let name): return "(try SwiftTLA._nativeTypeParameterValues(of: \(name).self))"
        case .checkingLevel:
            if let checkingLevelName { return checkingLevelName }
            guard let context = checkingContextName else {
                return "(try { () throws -> \(nativeIntType) in throw NativeMachineEvaluationError.checkingContextRequired }())"
            }
            return "(try { () throws -> \(nativeIntType) in guard let level = \(context)?.level else { throw NativeMachineEvaluationError.checkingContextRequired }; return level }())"
        case .checkingDiameter:
            guard let checkingDiameterName else { throw unsupported("checking diameter outside a postcondition") }
            return checkingDiameterName
        case .stutteringStep:
            guard state != "nextState." else { throw unsupported("nested successor-state read") }
            let before = try expression(id.children[0], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            let after = try expression(id.children[0], state: "nextState.", substitutions: substitutions, activeFunctions: activeFunctions)
            let predicate = try expression(id.children[1], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            return "((\(before) == \(after)) ? true : \(predicate))"
        case .printT, .printReturning:
            guard let printTOutputName else { throw unsupported("Print outside generated evaluation") }
            let value = try expression(id.children[0], state: state, substitutions: substitutions,
                activeFunctions: activeFunctions)
            let projected = containsSourceNominal(id.children[0].resultType)
                ? try formalValue("printed", type: id.children[0].resultType) : "printed.tlaValue"
            if id.operation == .printT {
                return "(try { () throws -> \(nativeBoolType) in let printed = \(value); \(printTOutputName).append(.value(\(projected))); return true }())"
            }
            let result = try expression(id.children[1], state: state, substitutions: substitutions,
                activeFunctions: activeFunctions)
            let returned = containsSourceNominal(id.children[1].resultType)
                ? try formalValue("returned", type: id.children[1].resultType) : "returned.tlaValue"
            let type = try swiftType(id.children[1].resultType)
            return "(try { () throws -> \(type) in let printed = \(value); let returned = \(result); \(printTOutputName).append(.returning(\(projected), \(returned))); return returned }())"
        case .nextState:
            guard state != "nextState." else { throw unsupported("nested successor-state read") }
            return try expression(id.children[0], state: "nextState.", substitutions: substitutions,
                activeFunctions: activeFunctions)
        default: throw unsupported("contextExpression operation")
        }
    }

    /// Keep checked arithmetic in evaluation order without nesting Swift calls
    /// according to the depth of the formal expression tree.
    private mutating func outlinedExpression(_ index: Int, state: String) throws -> String {
        let definition = program.expressionOutlining.definitions[index]
        let name: String
        if let existing = shared.outlines[index] {
            name = existing
        } else {
            var helper = self
            helper.expressionFragments = nil
            helper.outlineParameters = Dictionary(uniqueKeysWithValues: definition.inputs.enumerated().map {
                ($0.element.operation, "input\($0.offset)")
            })
            let parameters = try definition.inputs.enumerated().map {
                "_ input\($0.offset): \(try swiftType($0.element.resultType))"
            }
            var statements: [String] = []
            for (index, binding) in definition.bindings.enumerated() {
                let name = "value\(index)"
                let value = try helper.expression(binding.value)
                statements.append("let \(name) = \(value)")
                for use in binding.uses { helper.expressionValues[use] = name }
            }
            statements.append("return \(try helper.expression(definition.body))")
            name = try sharedFunction("_nativeExpression", signature:
                "(\(parameters.joined(separator: ", "))) throws -> \(swiftType(definition.body.resultType)) {\n\(statements.joined(separator: "\n"))\n}")
            shared.outlines[index] = name
        }
        let arguments = try definition.inputs.map { try expression($0, state: state) }
        return "(try \(name)(\(arguments.joined(separator: ", "))))"
    }

    private mutating func arithmeticExpression(
        _ root: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let literalOperation: String?
        switch root.operation {
        case .divide, .integerDivide: literalOperation = "Divide"
        case .modulo: literalOperation = "Modulo"
        case .swiftQuotient: literalOperation = "SwiftQuotient"
        case .swiftRemainder: literalOperation = "SwiftRemainder"
        default: literalOperation = nil
        }
        if let literalOperation, root.resultType == .int, root.children.count == 2,
           root.children.allSatisfy({ child in
               guard child.resultType == .int, child.children.isEmpty,
                     case .value(.integer) = child.operation else { return false }
               return expressionValues[child] == nil
           }) {
            // Literal operands are total; keep the checked helper without a nested arithmetic closure.
            let arguments = try root.children.map {
                try expression($0, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            }
            return "(try SwiftTLA._nativeInt\(literalOperation)(\(arguments.joined(separator: ", "))))"
        }
        var pending: [(id: IRExpr, expanded: Bool)] = [(root, false)]
        var values: [String] = []
        var statements: [String] = []
        while let (id, expanded) = pending.popLast() {
            let node = id
            let operation: String?
            switch node.operation {
            case .add: operation = "Add"
            case .subtract: operation = "Subtract"
            case .multiply: operation = "Multiply"
            case .divide, .integerDivide: operation = "Divide"
            case .modulo: operation = "Modulo"
            case .swiftQuotient: operation = "SwiftQuotient"
            case .swiftRemainder: operation = "SwiftRemainder"
            case .negate: operation = "Negate"
            default: operation = nil
            }
            let code: String
            if let value = expressionValues[id] {
                code = value
            } else if let operation, id == root || node.resultType == .int {
                let rightFirst = node.operation.evaluatesRightOperandFirst
                if !expanded {
                    pending.append((id, true))
                    let evaluationOrder = rightFirst ? Array(node.children.reversed()) : node.children
                    pending.append(contentsOf: evaluationOrder.reversed().map { ($0, false) })
                    continue
                }
                let operands = Array(values.suffix(node.children.count))
                values.removeLast(node.children.count)
                let arguments = rightFirst ? Array(operands.reversed()) : operands
                code = "try SwiftTLA._nativeInt\(operation)(\(arguments.joined(separator: ", ")))"
            } else {
                code = try expression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            }
            let name = "_arithmetic\(statements.count)"
            statements.append("let \(name): \(nativeIntType) = \(code)")
            values.append(name)
        }
        guard let result = values.last else { throw unsupported("arithmetic result") }
        return """
        (try { () throws -> \(nativeIntType) in
            \(statements.joined(separator: "\n"))
            return \(result)
        }())
        """
    }

    private mutating func referenceExpression(
        _ node: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        switch node.operation {
        case .boundValue(let id):
            if state == "nextState.", let binding = successorBindings[id] {
                return try self.expression(binding.value, state: state, substitutions: binding.substitutions,
                    activeFunctions: activeFunctions)
            }
            let sourceType = nativeBinderTypes[id] ?? program.bindingTypes[id]
            if let substitution = substitutions[id] {
                return try projected(substitution, from: sourceType ?? node.resultType, to: node.resultType)
            }
            if let parameter = program.layout.parameters.first(where: { $0.binder == id }) {
                let type = sourceType ?? node.resultType
                let field = parameter.reference.name
                let native = try nativeConfigurationValue("configuration.`\(field)`", field: field, type: type)
                return try projected(native, from: type, to: node.resultType)
            }
            return try projected(binder(id), from: sourceType ?? node.resultType, to: node.resultType)
        case .convert:
            return try projected(self.expression(node.children[0], state: state, substitutions: substitutions, activeFunctions: activeFunctions), from: node.children[0].resultType, to: node.resultType)
        case .assertView:
            return try checkedView(self.expression(node.children[0], state: state, substitutions: substitutions, activeFunctions: activeFunctions), from: node.children[0].resultType, to: node.resultType)
        default: throw unsupported("reference expression")
        }
    }

    /// An operand whose formal string is the NFC of this Swift expression. An exact
    /// formal string can use Swift equality here only if its spelling is already NFC.
    private func canonicalSwiftStringOperand(
        _ operand: IRExpr, state: String, substitutions: [BinderID: String]
    ) -> String? {
        guard operand.resultType == .string, expressionValues[operand] == nil,
              outlineParameters == nil, program.expressionOutlining.uses[operand] == nil else { return nil }
        switch operand.operation {
        case .stateVariable(let id):
            guard !state.isEmpty, storesAuthoredString(id), let member = stateMemberNames[id] else { return nil }
            // The snapshot is immutable. A String read has no failing projection to defer.
            return state + "state." + member
        case .boundValue(let id):
            guard substitutions[id] == nil, state != "nextState." || successorBindings[id] == nil,
                  (nativeBinderTypes[id] ?? program.bindingTypes[id]) == .string,
                  let parameter = program.layout.parameters.first(where: { $0.binder == id }),
                  model.authoredConfigurationTypes[parameter.reference.name] == .swiftString else { return nil }
            return "configuration.`\(parameter.reference.name)`"
        case .value(.string(let text)):
            return String(reflecting: text.precomposedStringWithCanonicalMapping)
        default:
            return nil
        }
    }

    private mutating func scalarExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let node = id
        let expression = node.operation
        func childType(_ index: Int) -> CompiledValueType { node.children[index].resultType }
        func emit(_ index: Int) throws -> String {
            try self.expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        func binary(negated: Bool) throws -> String {
            "(\(negated ? "!" : "")SwiftTLA._nativeEqual(\(try emit(0)), \(try emit(1))))"
        }
        /// Swift decides an ordering against the literal `Int.max` at compile time and reports the
        /// dead branch, so that operand is written through an opaque function.
        func ordering(_ operation: String) throws -> String {
            func operand(_ index: Int) throws -> String {
                if case .value(.integer(let value)) = node.children[index].operation, value == Int.max,
                   childType(index) == .int { return "SwiftTLA._nativeIntMaximum()" }
                return try emit(index)
            }
            return "SwiftTLA._native\(operation)(\(try operand(0)), \(try operand(1)))"
        }
        func nominalEquality(negated: Bool) throws -> String? {
            guard containsSourceNominal(childType(0)) || containsSourceNominal(childType(1)) else { return nil }
            let forward = try crossOrdering(childType(0), childType(1))
            let reverse = childType(0) == childType(1)
                ? "_recordOrder" : try crossOrdering(childType(1), childType(0))
            return """
            (try { () throws -> \(nativeBoolType) in
                let _recordLeft: \(try swiftType(childType(0))) = \(try emit(0))
                let _recordRight: \(try swiftType(childType(1))) = \(try emit(1))
                let _recordOrder = \(forward)
                return \(negated ? "" : "!")(_recordOrder(_recordLeft, _recordRight) || (\(reverse))(_recordRight, _recordLeft))
            }())
            """
        }
        func recordShapeEquality(domain: IRExpr, keys: IRExpr) throws -> String? {
            guard case .domain = domain.operation, let receiver = domain.children.first,
                  receiver.resultType.unionAlternatives != nil, keys.resultType == .set(.string),
                  expressionValues[domain] == nil, expressionValues[keys] == nil else { return nil }
            let names: Set<CompiledValue>
            switch keys.operation {
            case .value(.set(let values)):
                guard values.allSatisfy({ if case .string = $0 { true } else { false } }) else { return nil }
                names = values
            case .setLiteral:
                var literals = Set<CompiledValue>()
                for key in keys.children {
                    guard case .value(let value) = key.operation, case .string = value,
                          key.resultType == .string, expressionValues[key] == nil else { return nil }
                    literals.insert(value)
                }
                names = literals
            default: return nil
            }
            let cases = try recordDomainCases(receiver.resultType, pattern: { $0 }) { fields in
                String(Set(fields.map { CompiledValue.string($0.name) }) == names)
            }
            let value = try self.expression(receiver, state: state, substitutions: substitutions,
                activeFunctions: activeFunctions)
            return "(try { () throws -> \(nativeBoolType) in\nswitch \(value) { \(cases.joined(separator: "\n")) } }())"
        }
        func dictionaryDomainEquality(_ domainIndex: Int) throws -> String? {
            let domain = node.children[domainIndex]
            let keys = node.children[1 - domainIndex]
            guard case .domain = domain.operation, expressionValues[domain] == nil,
                  let receiver = domain.children.first, case .dictionary(let key, _) = receiver.resultType,
                  domain.resultType == .set(key), keys.resultType == domain.resultType,
                  keys.operation != .integerRange else { return nil }
            let function = try self.expression(receiver, state: state, substitutions: substitutions,
                activeFunctions: activeFunctions)
            let table = "let _domainTable: \(try swiftType(receiver.resultType)) = \(function)"
            let expected = "let _domainKeys: \(try swiftType(keys.resultType)) = \(try emit(1 - domainIndex))"
            let bindings = domainIndex == 0 ? [table, expected] : [expected, table]
            return """
            (try { () throws -> \(nativeBoolType) in
                \(bindings.joined(separator: "\n"))
                return SwiftTLA._nativeDomainMatches(_domainTable, expected: _domainKeys)
            }())
            """
        }
        func domainRangeEquality(
            domain: IRExpr, range: IRExpr, domainFirst: Bool
        ) throws -> String? {
            guard case .domain = domain.operation,
                  case .dictionary(.int, _) = domain.children[0].resultType,
                  case .integerRange = range.operation else { return nil }
            let function = try self.expression(domain.children[0], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            let lower = try self.expression(range.children[0], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            let upper = try self.expression(range.children[1], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            let functionBinding = "let _domainFunction = \(function)"
            let boundsBinding = "let _domainBounds = (\(lower), \(upper))"
            let bindings = domainFirst
                ? [functionBinding, boundsBinding] : [boundsBinding, functionBinding]
            return """
            (try { () throws -> \(nativeBoolType) in
                \(bindings.joined(separator: "\n"))
                return SwiftTLA._nativeIntegerDomainMatches(_domainFunction, lower: _domainBounds.0, upper: _domainBounds.1)
            }())
            """
        }
        if expression == .equal || expression == .notEqual,
           let lhs = canonicalSwiftStringOperand(node.children[0], state: state, substitutions: substitutions),
           let rhs = canonicalSwiftStringOperand(node.children[1], state: state, substitutions: substitutions) {
            let comparison = "SwiftTLA._nativeAuthoredStringsEqual(\(lhs), \(rhs))"
            return expression == .equal ? comparison : "(!\(comparison))"
        }
        switch expression {
        case .enabledAction(let id):
            guard !state.isEmpty else { throw unsupported("enabledness without a state") }
            let snapshot = state.hasSuffix(".") ? String(state.dropLast()) : state
            let arguments = machineArguments.isEmpty ? "" : ", " + machineArguments
            let checking = checkingContextName.map { ", checking: &\($0)" } ?? ""
            let selected = node.children.isEmpty ? "" : ", for: \(try emit(0))"
            return "(try Self._isEnabled\(id.ordinal)(in: \(snapshot)\(selected)\(arguments)\(checking)))"
        case .equal:
            if let match = try dictionaryDomainEquality(0) ?? dictionaryDomainEquality(1) { return match }
            if let structural = try nominalEquality(negated: false) { return structural }
            if let shape = try recordShapeEquality(domain: node.children[0], keys: node.children[1])
                ?? recordShapeEquality(domain: node.children[1], keys: node.children[0]) { return shape }
            if let optimized = try domainRangeEquality(
                domain: node.children[0], range: node.children[1], domainFirst: true
            ) { return optimized }
            if let optimized = try domainRangeEquality(
                domain: node.children[1], range: node.children[0], domainFirst: false
            ) { return optimized }
            return try binary(negated: false)
        case .notEqual:
            if let structural = try nominalEquality(negated: true) { return structural }
            return try binary(negated: true)
        case .lessThan: return try ordering("Less")
        case .lessOrEqual: return try ordering("LessOrEqual")
        case .greaterThan: return try ordering("Greater")
        case .greaterOrEqual: return try ordering("GreaterOrEqual")
        default: throw unsupported("scalarExpression operation")
        }
    }

    private mutating func conditionalExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        if id.resultType == .bool {
            return try booleanExpression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        func emit(_ index: Int) throws -> String {
            try expression(id.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        return "(\(try emit(0)) ? \(try emit(1)) : \(try emit(2)))"
    }

    func nominalMembership(domain: String, element: CompiledValueType,
                           candidate: String, candidateType: CompiledValueType) throws -> String {
        let order = try crossOrdering(element, candidateType)
        let reverse = element == candidateType ? "_recordOrder" : try crossOrdering(candidateType, element)
        return """
        (try { () throws -> \(nativeBoolType) in
            let _recordDomain = \(domain)
            let _recordCandidate = \(candidate)
            let _recordOrder = \(order)
            return SwiftTLA._nativeContains(_recordDomain) { _recordMember in
                !(_recordOrder(_recordMember, _recordCandidate) || (\(reverse))(_recordCandidate, _recordMember))
            }
        }())
        """
    }

    private mutating func membershipExpression(
        _ node: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        func emit(_ index: Int) throws -> String {
            try expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        if let members = try nominalSetElements(node.children[1], state: state,
            substitutions: substitutions, activeFunctions: activeFunctions) {
            guard case .set(let element) = node.children[1].resultType else { throw unsupported("record membership") }
            return try nominalMembership(domain: members, element: element,
                candidate: emit(0), candidateType: node.children[0].resultType)
        }
        if hasSymbolicMembership(node.children[1]) {
            let ownsDepth = !hasDepthScope
            hasDepthScope = true
            defer { if ownsDepth { hasDepthScope = false } }
            var pending = [node]
            var needsDepth = false
            while ownsDepth, let expression = pending.popLast() {
                if case .call = expression.operation { needsDepth = true; break }
                pending += expression.children
            }
            if needsDepth { shared.usesDepth = true }
            let predicate = try membershipPredicate(node.children[1], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions, membershipFunctions: [])
            return """
            (try { () throws -> \(nativeBoolType) in
                \(needsDepth ? "let _nativeDepth = _OperatorDepth()" : "")
                \(predicate.declaration)
                let contains = \(predicate.call)
                let candidate = \(try emit(0))
                return contains(candidate)
            }())
            """
        }
        // `key \in DOMAIN f` asks the dictionary; it does not build the set of keys.
        let domain = node.children[1]
        if domain.operation == .domain, let function = domain.children.first,
           case .dictionary(let key, _) = function.resultType, node.children[0].resultType == key {
            let source = try expression(function, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            return "SwiftTLA._nativeFunctionContains(\(source), \(try emit(0)))"
        }
        // `"name" \in DOMAIN r` for a record or a union of records: each alternative's field names
        // are fixed, so a switch on the alternative answers without building the set of names.
        if domain.operation == .domain, let receiver = domain.children.first,
           receiver.resultType.hasRecordDomain,
           case .value(.string(let name)) = node.children[0].operation, node.children[0].resultType == .string,
           expressionValues[domain] == nil, expressionValues[node.children[0]] == nil {
            let cases = try recordDomainCases(receiver.resultType, pattern: { $0 }) { fields in
                String(fields.contains { CompiledValue.string($0.name) == .string(name) })
            }
            let value = try expression(receiver, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            return "(try { () throws -> \(nativeBoolType) in\nswitch \(value) { \(cases.joined(separator: "\n")) } }())"
        }
        return "SwiftTLA._nativeSetContains(\(try emit(1)), \(try emit(0)))"
    }

    mutating func invariantStatements(_ predicate: IRExpr) throws -> [String] {
        invariantReadBindings = [:]
        defer { invariantReadBindings = nil }
        switch predicate.operation {
        case .and, .or, .not, .ifThenElse:
            let (declarations, statements) = try projectingStateOnce { emitter in
                try emitter.booleanStatements(predicate, state: "state.", substitutions: [:], activeFunctions: [])
            }
            return declarations + statements
        default:
            return [try projectingStateOnce { emitter in try emitter.expression(predicate) }]
        }
    }

    private struct DictionaryReadPath: Hashable {
        let variable: VariableID
        let keys: [BinderID]

        init?(_ expression: IRExpr, endingAt binding: BinderID, types: [BinderID: CompiledValueType]) {
            var receiver = expression
            var keys: [BinderID] = []
            while case .functionApply = receiver.operation,
                  case .dictionary(let key, let value) = receiver.children[0].resultType,
                  case .boundValue(let id) = receiver.children[1].operation,
                  types[id] == key, receiver.children[1].resultType == key, receiver.resultType == value {
                keys.append(id)
                receiver = receiver.children[0]
            }
            guard keys.first == binding, case .stateVariable(let variable) = receiver.operation else { return nil }
            self.variable = variable
            self.keys = keys
        }
    }

    private mutating func quantifiedPredicate(_ predicate: IRExpr, binding: BinderID,
        state: String, substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>) throws -> String {
        func emit(_ node: IRExpr) throws -> String {
            try expression(node, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        guard let outer = invariantReadBindings, state == "state.", substitutions.isEmpty, expressionValues.isEmpty else {
            return try emit(predicate)
        }
        defer { invariantReadBindings = outer }

        var reads: [DictionaryReadPath: [IRExpr]] = [:]
        var repeated: [DictionaryReadPath] = []
        var pending = [predicate]
        while let node = pending.popLast() {
            if let path = DictionaryReadPath(node, endingAt: binding, types: nativeBinderTypes) {
                reads[path, default: []].append(node)
                if reads[path]?.count == 2 { repeated.append(path) }
            }
            pending.append(contentsOf: node.children)
        }
        var declarations: [String] = []
        for path in repeated {
            let occurrences = reads[path]!
            let first = occurrences[0]
            let name = "_dictionaryRead\(ordinal(for: first))"
            // Each iteration caches its first successful read at the original use site.
            let value = try emit(first)
            declarations.append(try cachedBinding(named: name, type: first.resultType, value: value))
            for occurrence in occurrences { invariantReadBindings?[occurrence] = "(try \(name)())" }
        }
        let body = try emit(predicate)
        return declarations.isEmpty ? body : (declarations + ["return \(body)"]).joined(separator: "\n")
    }

    private mutating func setAlgebraExpression(
        _ root: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        func method(_ node: IRExpr) -> String? {
            switch node.operation {
            case .union: "_nativeSetUnion"
            case .intersection: "_nativeSetIntersection"
            case .setDifference: "_nativeSetDifference"
            default: nil
            }
        }
        var statements: [String] = []
        let nested = root.children.contains { method($0) != nil }
        func operand(_ node: IRExpr) throws -> String {
            let value: String
            if let operation = method(node), expressionValues[node] == nil {
                let left = try operand(node.children[0])
                let right = try operand(node.children[1])
                value = "SwiftTLA.\(operation)(\(left), \(right))"
            } else {
                value = try expression(node, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            }
            guard nested else { return value }
            let name = "_setOperand\(statements.count)"
            statements.append("let \(name): \(try swiftType(node.resultType)) = \(value)")
            return name
        }
        // Keep source grouping and left-to-right evaluation without nesting the generated Swift.
        let result = try operand(root)
        guard nested else { return result }
        return "(try { () throws -> \(try swiftType(root.resultType)) in\n\(statements.joined(separator: "\n"))\nreturn \(result)\n}())"
    }

    private mutating func quantifier(_ node: IRExpr, binding: BinderID, all: Bool,
        state: String, substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>) throws -> String {
        guard case .set(let element) = node.children[0].resultType else { throw unsupported("quantifier domain") }
        let method = all ? "_nativeAllSatisfy" : "_nativeContains"
        let previousType = nativeBinderTypes.updateValue(element, forKey: binding)
        defer { nativeBinderTypes[binding] = previousType }
        let domainNode = node.children[0]
        if !all, case .setLiteral = domainNode.operation, domainNode.children.count == 1,
           let argument = domainNode.children.first, argument.resultType == element, expressionValues.isEmpty {
            let value = try self.expression(argument, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            return "(try { (\(binder(binding)): \(try swiftType(element))) throws -> \(nativeBoolType) in \(try self.expression(node.children[1], state: state, substitutions: substitutions, activeFunctions: activeFunctions)) }(\(value)))"
        }
        let comparison = node.children[1]
        if !all, case .equal = comparison.operation,
           case .boundValue(let sought) = comparison.children[1].computation.operation, sought != binding,
           let array = indexedArray(domainNode, index: binding, lookup: comparison.children[0].computation) {
            let receiver = try self.expression(array, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            // Reuse the compiled equality, including nominal projections and formal string identity.
            let lookup = comparison.children[0].computation
            expressionValues[lookup] = "_arrayElement"
            defer { expressionValues.removeValue(forKey: lookup) }
            let predicate = try self.expression(node.children[1], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            let closure = "(_arrayElement: \(try swiftType(lookup.resultType))) throws -> \(nativeBoolType) in \(predicate)"
            return "(try SwiftTLA._nativeContains(\(receiver), where: { \(closure) }))"
        }
        if case .integerRange = domainNode.operation {
            let range = domainNode
            let lower = try self.expression(range.children[0], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            let upper = try self.expression(range.children[1], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            let predicate = try quantifiedPredicate(node.children[1], binding: binding, state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
            return """
            (try { () throws -> \(nativeBoolType) in
                guard let bounds = try SwiftTLA._nativeIntegerRangeBounds(\(lower), \(upper)) else { return \(all) }
                return try SwiftTLA.\(method)(bounds) { (\(binder(binding)): \(nativeIntType)) throws -> \(nativeBoolType) in \(predicate) }
            }())
            """
        }
        let domain = try nominalSetElements(domainNode, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            ?? expression(domainNode, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        let predicate = try quantifiedPredicate(node.children[1], binding: binding, state: state,
                substitutions: substitutions, activeFunctions: activeFunctions)
        return "(try SwiftTLA.\(method)(\(domain)) { (\(binder(binding)): \(try swiftType(element))) throws -> \(nativeBoolType) in \(predicate) })"
    }

    private mutating func collectionExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let node = id
        let expression = node.operation
        func childType(_ index: Int) -> CompiledValueType { node.children[index].resultType }
        func emit(_ index: Int) throws -> String {
            try self.expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        func members(_ index: Int) throws -> String {
            try nominalSetElements(node.children[index], state: state,
                substitutions: substitutions, activeFunctions: activeFunctions) ?? emit(index)
        }
        switch expression {
        case .setLiteral:
            guard case .set = node.resultType else { throw unsupported("set literal") }
            let members = try node.children.indices.map { try emit($0) }.joined(separator: ", ")
            return "SwiftTLA._nativeSet([\(members)], as: \(try swiftType(node.resultType)).self)"
        case .subset:
            if hasSymbolicMembership(node.children[1]) {
                let subsets = IRExpr(operation: .powerSet,
                    resultType: .set(node.children[1].resultType), children: [node.children[1]])
                let membership = IRExpr(operation: .in, resultType: .bool,
                    children: [node.children[0], subsets])
                return try self.expression(membership, state: state, substitutions: substitutions,
                    activeFunctions: activeFunctions)
            }
            return "SwiftTLA._nativeIsSubset(\(try emit(0)), of: \(try emit(1)))"
        case .union, .intersection, .setDifference:
            return try setAlgebraExpression(node, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        case .cardinality: return "SwiftTLA._nativeCount(\(try members(0)))"
        case .integerRange: return "(try SwiftTLA._nativeIntegerRange(\(try emit(0)), \(try emit(1))))"
        case .setFilter(let binding):
            guard case .set(let element) = node.resultType else { throw unsupported("set filter") }
            let closure = "(\(binder(binding)): \(try swiftType(element))) throws -> \(nativeBoolType) in \(try emit(1))"
            return "SwiftTLA._nativeSet(try SwiftTLA._nativeFilter(\(try emit(0))) { \(closure) }, as: \(try swiftType(node.resultType)).self)"
        case .setMap(let binding):
            guard case .set(let element) = node.resultType else { throw unsupported("set map") }
            guard case .set(let input) = childType(1) else { throw unsupported("set map domain") }
            let closure = "(\(binder(binding)): \(try swiftType(input))) throws -> \(try swiftType(element)) in \(try emit(0))"
            return "SwiftTLA._nativeSet(try SwiftTLA._nativeMap(\(try members(1))) { \(closure) }, as: \(try swiftType(node.resultType)).self)"
        case .choose(let binding):
            let element = node.resultType
            let order = try ordering(element)
            return "(try SwiftTLA._nativeChoose(SwiftTLA._nativeSorted(\(try members(0)), by: \(order))) { \(binder(binding)) in \(try emit(1)) })"
        case .sequenceFromSet:
            guard case .set(let element) = childType(0) else { throw unsupported("sequence from set") }
            return "SwiftTLA._nativeSorted(\(try emit(0)), by: \(try ordering(element)))"
        case .sequenceFromFunction:
            if let mapping = try oneBasedMapping(node.children[0], result: node.resultType, state: state,
                substitutions: substitutions, activeFunctions: activeFunctions) {
                return mapping
            }
            return "(try SwiftTLA._nativeSequenceElements(\(try emit(0))))"
        case .powerSet:
            let forming = ", forming: \(try swiftType(node.resultType)).self"
            return "(try SwiftTLA._nativePowerSet(\(try emit(0))\(forming)))"
        case .sequenceSet:
            let forming = ", forming: \(try swiftType(node.resultType)).self"
            return "(try SwiftTLA._nativeSequenceSet(\(try emit(0))\(forming)))"
        case .unionAll:
            guard case .set = node.resultType else { throw unsupported("UNION result") }
            return "SwiftTLA._nativeUnionAll(\(try emit(0)))"
        case .functionSet:
            let forming = ", forming: \(try swiftType(node.resultType)).self"
            return "(try SwiftTLA._nativeFunctionSet(\(try emit(0)), \(try emit(1))\(forming)))"
        case .randomSubset:
            if case .functionSet = node.children[1].operation,
               case .set(.dictionary) = node.resultType {
                let functionSet = node.children[1]
                let domain = try self.expression(functionSet.children[0], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                let range = try self.expression(functionSet.children[1], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                let forming = ", forming: \(try swiftType(node.resultType)).self"
                return "(try SwiftTLA._nativeRandomFunctionSubset(upTo: \(try emit(0)), from: \(domain), to: \(range)\(forming)))"
            }
            return "(try SwiftTLA._nativeRandomSubset(\(try emit(0)), from: \(try emit(1))))"
        case .randomElement:
            return "(try SwiftTLA._nativeRandomElement(from: \(try emit(0))))"
        case .setSum:
            let functionCode = try emit(0)
            let domainCode = try emit(1)
            let values = "try SwiftTLA._nativeMap(members) { try SwiftTLA._nativeFunctionValue(at: $0, in: mapping) }"
            return "(try { () throws -> \(nativeIntType) in let mapping = \(functionCode); let members = \(domainCode); "
                + "return try SwiftTLA._nativeIntSum(\(values)) }())"
        default: throw unsupported("collectionExpression operation")
        }
    }

    private func hasSymbolicMembership(_ source: IRExpr) -> Bool {
        var pending = [source]
        var functions: Set<ResolvedFunctionID> = []
        while let node = pending.popLast() {
            switch node.operation {
            case .functionSet, .integerRange, .sequenceSet, .integerSet, .stringSet, .typeParameterValues, .powerSet: return true
            case .call(let id) where functions.insert(id).inserted:
                pending.append(program[id].body)
            case .ifThenElse: pending += node.children.dropFirst()
            case .letValue: pending.append(node.children[1])
            case .union, .intersection, .setDifference: pending += node.children
            case .unionAll:
                if case .setMap = node.children[0].operation {
                    pending.append(node.children[0].children[0])
                }
            default: break
            }
        }
        return false
    }

    /// Build the complete right operand before evaluating the candidate. Function
    /// spaces retain typed domains and ranges instead of all possible mappings.
    private mutating func membershipPredicate(
        _ node: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>, membershipFunctions: Set<ResolvedFunctionID>
    ) throws -> (declaration: String, call: String) {
        guard case .set(let element) = node.resultType else { throw unsupported("membership set") }
        let predicateType = "(\(try swiftType(element))) -> \(nativeBoolType)"
        let name = "_membershipPredicate\(nextMembershipPredicate)"
        nextMembershipPredicate += 1
        func emit(_ expression: IRExpr) throws -> String {
            try self.expression(expression, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        func predicate(_ expression: IRExpr) throws -> (declaration: String, call: String) {
            try membershipPredicate(expression, state: state, substitutions: substitutions,
                activeFunctions: activeFunctions, membershipFunctions: membershipFunctions)
        }
        let body: String
        switch node.operation {
        case .integerSet, .stringSet, .typeParameterValues:
            body = "return { _ in true }"
        case .sequenceSet, .powerSet:
            let members = try predicate(node.children[0])
            body = """
            \(members.declaration)
            let contains = \(members.call)
            return { candidate in candidate.allSatisfy(contains) }
            """
        case .integerRange:
            body = """
            let bounds = (\(try emit(node.children[0])), \(try emit(node.children[1])))
            return { candidate in bounds.0 <= candidate && candidate <= bounds.1 }
            """
        case .functionSet:
            let range = try predicate(node.children[1])
            body = """
            let domain = \(try emit(node.children[0]))
            \(range.declaration)
            let contains = \(range.call)
            return { candidate in \(try swiftType(node.children[0].resultType))(candidate.keys) == domain && candidate.values.allSatisfy(contains) }
            """
        case .ifThenElse:
            let first = try predicate(node.children[1])
            let second = try predicate(node.children[2])
            body = """
            \(first.declaration)
            \(second.declaration)
            if \(try emit(node.children[0])) { return \(first.call) }
            return \(second.call)
            """
        case .union, .intersection, .setDifference:
            let operation = if case .union = node.operation { "left(candidate) || right(candidate)" }
                else if case .intersection = node.operation { "left(candidate) && right(candidate)" }
                else { "left(candidate) && !right(candidate)" }
            let first = try predicate(node.children[0])
            let second = try predicate(node.children[1])
            body = """
            \(first.declaration)
            \(second.declaration)
            let left = \(first.call)
            let right = \(second.call)
            return { candidate in \(operation) }
            """
        case .unionAll where { if case .setMap = node.children[0].operation { true } else { false } }():
            let mapped = node.children[0]
            guard case .setMap(let binding) = mapped.operation,
                  case .set(let input) = mapped.children[1].resultType else { throw unsupported("membership union domain") }
            var nested = substitutions
            nested[binding] = binder(binding)
            let member = try membershipPredicate(mapped.children[0], state: state, substitutions: nested,
                activeFunctions: activeFunctions, membershipFunctions: membershipFunctions)
            body = """
            let predicates = try \(try emit(mapped.children[1])).map {
                (\(binder(binding)): \(try swiftType(input))) throws -> (\(predicateType)) in
                \(member.declaration)
                return \(member.call)
            }
            return { candidate in predicates.contains { $0(candidate) } }
            """
        case .call(let id) where !membershipFunctions.contains(id) && !activeFunctions.contains(id):
            let function = program[id]
            var nested = substitutions
            var arguments: [String] = []
            let callOrdinal = ordinal(for: node)
            for (index, pair) in zip(function.parameters, node.children).enumerated() {
                let ((parameter, type), argument) = pair
                let name = "_membershipArgument\(callOrdinal)_\(parameter.ordinal)"
                let binding = try localValueBinding(named: name, type: type, value: emit(argument),
                    eager: index < function.eagerArgumentCount)
                arguments.append(binding.declaration)
                nested[parameter] = binding.read
            }
            let domainGuard = try function.domainGuard.map {
                "guard \(try expression($0, state: state, substitutions: nested, activeFunctions: activeFunctions)) else { throw NativeMachineEvaluationError.functionArgumentOutsideDomain }"
            } ?? ""
            let result = try membershipPredicate(function.body, state: state, substitutions: nested,
                activeFunctions: activeFunctions, membershipFunctions: membershipFunctions.union([id]))
            body = """
            guard _nativeDepth.value < SwiftTLA._nativeMaximumRecursiveDepth() else {
                throw NativeMachineEvaluationError.recursionDepthExceeded(SwiftTLA._nativeMaximumRecursiveDepth())
            }
            _nativeDepth.value += 1
            defer { _nativeDepth.value -= 1 }
            \(arguments.joined(separator: "\n"))
            \(domainGuard)
            \(result.declaration)
            return \(result.call)
            """
        case .letValue(let binding, let eager):
            let name = "_membershipBinding\(ordinal(for: node))_\(binding.ordinal)"
            var nested = substitutions
            let value = try localValueBinding(named: name, type: node.children[0].resultType, value: emit(node.children[0]), eager: eager)
            nested[binding] = value.read
            let previous = successorBindings[binding]
            if !eager { successorBindings[binding] = (node.children[0], substitutions) }
            defer { successorBindings[binding] = previous }
            let result = try membershipPredicate(node.children[1], state: state, substitutions: nested,
                activeFunctions: activeFunctions, membershipFunctions: membershipFunctions)
            body = "\(value.declaration)\n\(result.declaration)\nreturn \(result.call)"
        default:
            if let members = try nominalSetElements(node, state: state,
                substitutions: substitutions, activeFunctions: activeFunctions) {
                body = """
                let members = \(members)
                let order = \(try crossOrdering(element, element))
                return { candidate in
                    SwiftTLA._nativeContains(members) { member in !(order(member, candidate) || order(candidate, member)) }
                }
                """
            } else {
                body = "let members = \(try emit(node))\nreturn { SwiftTLA._nativeSetContains(members, $0) }"
            }
        }
        return ("func \(name)() throws -> (\(predicateType)) {\n\(body)\n}", "try \(name)()")
    }

    private mutating func appendExpression(
        _ root: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        // Render the left spine iteratively. Each appended operand still follows its receiver.
        var receiver = root
        var suffixes: [(operand: IRExpr, elements: String)] = []
        var parts: [String] = []
        while case .tupleAppend = receiver.operation, expressionValues[receiver] == nil {
            guard case .array = receiver.resultType else { throw unsupported("sequence append result") }
            let source = receiver.children[0]
            let elements = try nativeSequenceElements("_sequenceValue", source: source.resultType)
            parts.append("(try { () throws -> \(try swiftType(receiver.resultType)) in\n")
            parts.append("    let _sequenceValue: \(try swiftType(source.resultType)) = ")
            suffixes.append((receiver.children[1], elements))
            receiver = source
        }
        parts.append(try expression(receiver, state: state, substitutions: substitutions, activeFunctions: activeFunctions))
        for (operand, elements) in suffixes.reversed() {
            let type = try swiftType(operand.resultType)
            let value = try expression(operand, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            parts.append("\n    let _appendedValue: \(type) = \(value)\n")
            parts.append("    return SwiftTLA._nativeSequenceAppend(\(elements), _appendedValue)\n}())")
        }
        return parts.joined()
    }

    private mutating func tupleLiteralExpression(
        _ node: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let type = node.resultType
        switch type {
        case .array where node.children.isEmpty, .dictionary where node.children.isEmpty:
            return "\(try swiftType(type))()"
        case .array:
            let elements = try node.children.map { child in
                try expression(child, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            }
            return "[\(elements.joined(separator: ", "))]"
        case .tuple:
            let constructor = try swiftType(type)
            let fields = try node.children.enumerated().map { index, child in
                let value = try expression(child, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                return fieldArgument(value, type: type, index: index)
            }
            return "\(constructor)(\(fields.joined(separator: ", ")))"
        default:
            throw unsupported("tuple literal")
        }
    }

    private mutating func tupleAccessExpression(
        _ receiver: IRExpr, index: Int, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let source = receiver.resultType
        let value = try expression(receiver, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        if case .tuple = source {
            return fieldRead(value, type: source, index: index - 1)
        }
        let elements = try nativeSequenceElements(value, source: source)
        return "(try SwiftTLA._nativeSequenceElement(\(elements), at: \(index)))"
    }

    private mutating func sequenceExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let node = id
        let expression = node.operation
        func childType(_ index: Int) -> CompiledValueType { node.children[index].resultType }
        func emit(_ operand: IRExpr) throws -> String {
            try self.expression(operand, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        func emit(_ index: Int) throws -> String { try emit(node.children[index]) }
        switch expression {
        case .foldFunction(let fold):
            var nested = substitutions
            let member = binder(fold.member), accumulator = binder(fold.accumulator)
            nested[fold.member] = member
            nested[fold.accumulator] = accumulator
            let body = try self.expression(fold.body, state: state, substitutions: nested, activeFunctions: activeFunctions)
            let elements = try nativeSequenceElements(emit(fold.sequence), source: fold.sequence.resultType)
            let arguments = "\(elements), fromRight: \(fold.direction != .left), initial: \(try emit(fold.initial))"
            return "(try SwiftTLA._nativeFold(\(arguments)) { \(accumulator), \(member) in \(body) })"
        case .sequenceSelect(let binding):
            let source = childType(0)
            let elements = try nativeSequenceElements(emit(0), source: source)
            return "(try SwiftTLA._nativeFilter(\(elements)) { (\(binder(binding))) throws -> \(nativeBoolType) in \(try emit(1)) })"
        case .tupleDynamicAccess:
            let source = childType(0)
            let element = try nativeSequenceElementType(source)
            let elements = try nativeSequenceElements("_sequenceValue", source: source)
            return """
            (try { () throws -> \(try swiftType(element)) in
                let _sequenceValue = \(try emit(0))
                let _sequenceIndex = \(try emit(1))
                return try SwiftTLA._nativeSequenceElement(\(elements), at: _sequenceIndex)
            }())
            """
        case .tupleRemoving:
            let source = childType(0)
            let elements = try nativeSequenceElements("_sequenceValue", source: source)
            return """
            (try { () throws -> \(try swiftType(node.resultType)) in
                let _sequenceValue = \(try emit(0))
                let _sequenceIndex = \(try emit(1))
                return try SwiftTLA._nativeSequenceRemoving(\(elements), at: _sequenceIndex)
            }())
            """
        case .tupleReplacing, .tupleSwapping:
            let source = childType(0)
            let elements = try nativeSequenceElements("_sequenceValue", source: source)
            let update = expression == .tupleReplacing
                ? "SequenceReplacing(\(elements), at: _firstOperand, with: _secondOperand)"
                : "SequenceSwapping(\(elements), at: _firstOperand, and: _secondOperand)"
            return """
            (try { () throws -> \(try swiftType(node.resultType)) in
                let _sequenceValue = \(try emit(0))
                let _firstOperand = \(try emit(1))
                let _secondOperand = \(try emit(2))
                return try SwiftTLA._native\(update)
            }())
            """
        case .tuplePrefix:
            let source = childType(0)
            let elements = try nativeSequenceElements("_sequenceValue", source: source)
            return """
            (try { () throws -> \(try swiftType(node.resultType)) in
                let _sequenceValue = \(try emit(0))
                let _prefixLength = \(try emit(1))
                return try SwiftTLA._nativeSequencePrefix(\(elements), length: _prefixLength)
            }())
            """
        case .tupleLength:
            let selected = node.children[0]
            if case .sequenceSelect(let binding) = selected.operation,
               case .array(let element) = selected.children[0].resultType, expressionValues.isEmpty {
                let array = try self.expression(selected.children[0], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                let test = try self.expression(selected.children[1], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                let predicate = "(\(binder(binding)): \(try swiftType(element))) throws -> \(nativeBoolType) in \(test)"
                return "(try SwiftTLA._nativeCount(\(array), where: { \(predicate) }))"
            }
            if case .tuple(let elements) = childType(0) {
                return "(try { () throws -> \(nativeIntType) in _ = \(try emit(0)); return \(elements.count) }())"
            }
            let source = childType(0)
            return "SwiftTLA._nativeCount(\(try nativeSequenceElements(emit(0), source: source)))"
        case .tupleHead:
            let source = childType(0)
            return "(try SwiftTLA._nativeSequenceHead(\(try nativeSequenceElements(emit(0), source: source))))"
        case .tupleTail:
            let result = node.resultType
            guard case .array = result else { throw unsupported("sequence tail result") }
            let source = childType(0)
            return "(try SwiftTLA._nativeSequenceTail(\(try nativeSequenceElements(emit(0), source: source))))"
        case .tupleConcatenate:
            let result = node.resultType
            guard case .array = result else { throw unsupported("sequence concatenation result") }
            let left = childType(0)
            let right = childType(1)
            return """
            (try { () throws -> \(try swiftType(result)) in
                let _leftValue: \(try swiftType(left)) = \(try emit(0))
                let _rightValue: \(try swiftType(right)) = \(try emit(1))
                let _rightElements = \(try nativeSequenceElements("_rightValue", source: right))
                let _leftElements = \(try nativeSequenceElements("_leftValue", source: left))
                return SwiftTLA._nativeSequenceConcatenate(_leftElements, _rightElements)
            }())
            """
        default: throw unsupported("sequenceExpression operation")
        }
    }

    private mutating func domainExpression(_ node: IRExpr, state: String,
        substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>) throws -> String {
        func emit(_ index: Int) throws -> String {
            try expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        switch node.children[0].resultType {
        case .dictionary: return "SwiftTLA._nativeFunctionDomain(\(try emit(0)), as: \(try swiftType(node.resultType)).self)"
        case .array: return "SwiftTLA._nativeSequenceDomain(\(try emit(0)))"
        case .tuple(let values):
            let set = swiftCollectionName("Set")
            let domain = values.isEmpty ? "\(set)<\(nativeIntType)>()" : "\(set)(1...\(values.count))"
            return "(try { () throws -> \(set)<\(nativeIntType)> in _ = \(try emit(0)); return \(domain) }())"
        case .record(let fields), .nominalRecord(_, let fields):
            let resultType = try swiftType(node.resultType)
            let domain = "\(resultType)([\(try fields.map { try literal(.string($0.name), as: .string) }.joined(separator: ", "))])"
            return "(try { () throws -> \(resultType) in _ = \(try emit(0)); return \(domain) }())"
        case .oneOf, .union:
            let resultType = try swiftType(node.resultType)
            let cases = try recordDomainCases(node.children[0].resultType, pattern: { $0 }) { fields in
                let keys = try fields.map { try literal(.string($0.name), as: .string) }
                return "\(resultType)([\(keys.joined(separator: ", "))])"
            }
            let signature = "(_ value: \(try swiftType(node.children[0].resultType))) -> \(resultType) { switch value {\n\(cases.joined(separator: "\n"))\n} }"
            let domain = sharedFunction("_nativeRecordKeys", signature: signature)
            return "\(domain)(\(try emit(0)))"
        default: throw unsupported("DOMAIN")
        }
    }

    /// `[i \in 1..n |-> e]` as a sequence: the elements in index order, built straight into an array.
    /// The whole-function route builds the set `1..n`, sorts it and keys a dictionary by it first.
    /// Both evaluate `n`, then `e` for each index from one upwards, and give the empty sequence when `n < 1`.
    private mutating func oneBasedMapping(
        _ function: IRExpr, result: CompiledValueType, state: String,
        substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String? {
        guard case .functionLiteral(let binding) = function.operation, function.dictionaryKeyChange == nil,
              case .dictionary(.int, let element) = function.resultType, result == .array(element),
              expressionValues[function] == nil, function.children.count == 2,
              case .integerRange = function.children[0].operation, expressionValues[function.children[0]] == nil,
              function.children[0].children[0].operation == .value(.integer(1)),
              function.children[1].resultType == element
        else { return nil }
        let length = try expression(function.children[0].children[1], state: state,
            substitutions: substitutions, activeFunctions: activeFunctions)
        let body = try expression(function.children[1], state: state,
            substitutions: substitutions, activeFunctions: activeFunctions)
        let elementType = try swiftType(element)
        let offsets = "SwiftTLA._nativeSequenceOffsets(length: \(length))"
        var pending = [function.children[1]], readsIndex = false
        while !readsIndex, let node = pending.popLast() {
            readsIndex = node.operation == .boundValue(binding)
            pending.append(contentsOf: node.children)
        }
        guard readsIndex else {
            return "(try SwiftTLA._nativeMap(\(offsets)) { (_: \(nativeIntType)) throws -> \(elementType) in \(body) })"
        }
        // An offset below the length cannot overflow when it becomes a one-based index.
        return """
        (try SwiftTLA._nativeMap(\(offsets)) { (_offset: \(nativeIntType)) throws -> \(elementType) in
            let \(binder(binding)): \(nativeIntType) = _offset + 1
            return \(body)
        })
        """
    }

    private mutating func functionLiteralExpression(_ node: IRExpr, binding: BinderID, state: String,
        substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>) throws -> String {
        func emit(_ index: Int) throws -> String {
            try expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        guard case .dictionary(let input, let result) = node.resultType else { throw unsupported("function literal") }
        if let change = node.dictionaryKeyChange {
            func emit(_ operand: IRExpr) throws -> String {
                try expression(operand, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            }
            // The literal evaluates its domain first, the function and then the key, and the new value after them.
            let operands = "\(try emit(change.function)), key: \(try emit(change.key))"
            guard let value = change.value else {
                return "SwiftTLA._nativeFunctionRemoving(\(operands))"
            }
            return "SwiftTLA._nativeFunctionInserting(\(operands), value: \(try emit(value)))"
        }
        let domain = node.children[0]
        if domain.operation == .setLiteral, expressionValues[domain] == nil,
           domain.children.count == 1, let key = domain.children.first, key.resultType == input {
            let keyCode = try self.expression(key, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            let name = binder(binding)
            return """
            (try { () throws -> \(try swiftType(node.resultType)) in
                let \(name): \(try swiftType(input)) = \(keyCode)
                return [\(name): \(try emit(1))]
            }())
            """
        }
        let pairType = "(\(try swiftType(input)), \(try swiftType(result)))"
        let closure = "(\(binder(binding)): \(try swiftType(input))) throws -> \(pairType) in (\(binder(binding)), \(try emit(1)))"
        return "SwiftTLA._nativeDictionary(try SwiftTLA._nativeMap(\(try emit(0))) { \(closure) }, as: \(try swiftType(node.resultType)).self)"
    }

    private mutating func functionApplicationExpression(_ node: IRExpr, state: String,
        substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>) throws -> String {
        func emit(_ index: Int) throws -> String {
            try expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        if state == "state.", substitutions.isEmpty, expressionValues.isEmpty, let read = invariantReadBindings?[node] {
            return read
        }
        let argument = node.children[1].operation
        let result = node.resultType
        let source = node.children[0].resultType
        let access: String
        switch source {
        case .dictionary, .array:
            let lookup = if case .dictionary = source { "_nativeFunctionValue" } else { "_nativeSequenceFunctionValue" }
            let function = try emit(0)
            return "(try SwiftTLA.\(lookup)(at: \(try emit(1)), in: \(function)))"
        case .tuple(let elements):
            if case .value(.integer(let index)) = argument {
                if index >= 1, index <= elements.count {
                    access = "return \(fieldRead("_functionValue", type: source, index: index - 1))"
                } else { access = "throw NativeMachineEvaluationError.tupleIndexOutsideDomain(_functionArgument)" }
            } else {
                let cases = elements.indices.map { "case \($0 + 1): return \(fieldRead("_functionValue", type: source, index: $0))" }.joined(separator: "\n")
                access = "switch _functionArgument { \(cases)\ndefault: throw NativeMachineEvaluationError.tupleIndexOutsideDomain(_functionArgument) }"
            }
        case .record(let fields), .nominalRecord(_, let fields):
            if case .value(.string(let name)) = argument {
                if let index = fields.firstIndex(where: { $0.name.utf8.elementsEqual(name.utf8) }) { access = "return \(fieldRead("_functionValue", type: source, index: index))" }
                else { access = "throw NativeMachineEvaluationError.recordFieldUnavailable(_functionArgument)" }
            } else {
                let cases = try fields.indices.map { "case \(try literal(.string(fields[$0].name), as: .string)): return \(fieldRead("_functionValue", type: source, index: $0))" }.joined(separator: "\n")
                access = "switch _functionArgument { \(cases)\ndefault: throw NativeMachineEvaluationError.recordFieldUnavailable(_functionArgument) }"
            }
        default: throw unsupported("function application")
        }
        let operands = [
            "let _functionValue = \(try emit(0))",
            "let _functionArgument = \(try emit(1))"
        ]
        let evaluationOrder = node.operation.evaluatesRightOperandFirst ? Array(operands.reversed()) : operands
        return """
        (try { () throws -> \(try swiftType(result)) in
            \(evaluationOrder.joined(separator: "\n"))
            \(access)
        }())
        """
    }

    /// A case of an authored enum with payloads, built with the enum's own case: `Tree.node(left, key, right)`.
    private mutating func variantCaseValue(
        _ node: IRExpr, declared: CompiledVariantCase, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let caseName = declared.name
        let typeName = try swiftType(node.resultType)
        guard !declared.payload.isEmpty else { return "\(typeName).`\(caseName)`" }
        guard let operands = node.variantPayload(of: declared) else { throw unsupported("payload of \(typeName).\(caseName)") }
        var arguments: [String] = []
        for (index, operand) in operands.enumerated() {
            let value = try expression(operand, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
            arguments.append(declared.labels.map { "\($0[index]): \(value)" } ?? value)
        }
        return "\(typeName).`\(caseName)`(\(arguments.joined(separator: ", ")))"
    }

    private mutating func aggregateExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let node = id
        let expression = node.operation
        func childType(_ index: Int) -> CompiledValueType { node.children[index].resultType }
        func emit(_ index: Int) throws -> String {
            try self.expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        switch expression {
        case .except:
            let key = node.children[1].operation
            let originalType = childType(0)
            let update: String
            var retainsOriginal = true
            var evaluatesKey = true
            switch originalType {
            case .dictionary:
                let helper = originalType == .dictionary(.string, .controlLocation)
                    ? "_nativeFunctionUpdatedIfChanged" : "_nativeFunctionUpdated"
                update = "return SwiftTLA.\(helper)(_originalValue, at: _updatedKey, to: _replacementValue)"
            case .array:
                update = "return SwiftTLA._nativeSequenceUpdated(_originalValue, at: _updatedKey, to: _replacementValue)"
            case .tuple(let slots):
                guard case .value(.integer(let index)) = key, index > 0, index <= slots.count else {
                    throw unsupported("EXCEPT tuple slot")
                }
                let arguments = slots.indices.map { slot in
                    let value = slot == index - 1 ? "_replacementValue" : fieldRead("_originalValue", type: originalType, index: slot)
                    return fieldArgument(value, type: originalType, index: slot)
                }.joined(separator: ", ")
                update = "return \(try swiftType(originalType))(\(arguments))"
                retainsOriginal = slots.count > 1
                evaluatesKey = false
            case .record(let fields), .nominalRecord(_, let fields):
                let selected: Int?
                if case .value(.string(let name)) = key {
                    selected = fields.firstIndex { $0.name.utf8.elementsEqual(name.utf8) }
                } else {
                    selected = nil
                }
                let nativeName = try swiftType(originalType)
                func replacing(_ selected: Int) -> String {
                    let arguments = fields.indices.map { index in
                        if index == selected { return fieldArgument("_replacementValue", type: originalType, index: index) }
                        let name = fieldName(originalType, index: index)
                        return "\(fieldName(originalType, index: index, escaped: false)): _originalValue.\(name)"
                    }.joined(separator: ", ")
                    return "return \(nativeName)(\(arguments))"
                }
                if case .value(.string) = key {
                    update = selected.map(replacing) ?? "return _originalValue"
                    retainsOriginal = selected == nil || fields.count > 1
                    evaluatesKey = false
                } else {
                    let branches = try fields.indices.map { index in
                        "case \(try literal(.string(fields[index].name), as: .string)): \(replacing(index))"
                    }.joined(separator: "\n")
                    update = "switch _updatedKey {\n\(branches)\ndefault: return _originalValue\n}"
                }
            default: throw unsupported("EXCEPT")
            }
            // Match the formal evaluator: replacement, original, then key.
            return """
            (try { () throws -> \(try swiftType(originalType)) in
                let _replacementValue = \(try emit(2))
                \(retainsOriginal ? "let _originalValue" : "_") = \(try emit(0))
                \(evaluatesKey ? "let _updatedKey = \(try emit(1))" : "")
                \(update)
            }())
            """
        case .variantLiteral(let declared):
            return try variantCaseValue(node, declared: declared, state: state, substitutions: substitutions,
                activeFunctions: activeFunctions)
        case .recordLiteral(let declarations):
            let result = node.resultType
            guard let fields = result.recordFields else { throw unsupported("record literal") }
            if fields.map(\.name) == declarations {
                let arguments = try fields.indices.map { index in
                    fieldArgument(try emit(index), type: result, index: index)
                }
                return "\(try swiftType(result))(\(arguments.joined(separator: ", ")))"
            }
            let evaluated = try node.children.indices.map { index in
                "let _recordField\(index): \(try swiftType(childType(index))) = \(try emit(index))"
            }
            let arguments = try fields.enumerated().map { index, field in
                guard let sourceIndex = declarations.firstIndex(of: field.name) else { throw unsupported("record field") }
                return fieldArgument("_recordField\(sourceIndex)", type: result, index: index)
            }
            return """
            (try { () throws -> \(try swiftType(result)) in
                \(evaluated.joined(separator: "\n"))
                return \(try swiftType(result))(\(arguments.joined(separator: ", ")))
            }())
            """
        case .recordAccess(let name):
            let source = childType(0)
            guard let index = source.recordFields?.firstIndex(where: { $0.name.utf8.elementsEqual(name.utf8) }) else {
                throw unsupported("record field \(name)")
            }
            return fieldRead(try emit(0), type: source, index: index)
        default: throw unsupported("aggregateExpression operation")
        }
    }

    /// Match the same array at every position of its complete one-based range.
    private func indexedArray(_ range: IRExpr, index: BinderID, lookup: IRExpr) -> IRExpr? {
        guard expressionValues.isEmpty, case .integerRange = range.operation,
              range.children[0].operation == .value(.integer(1)),
              case .tupleLength = range.children[1].operation, case .tupleDynamicAccess = lookup.operation
        else { return nil }
        let array = range.children[1].children[0]
        guard case .array(let element) = array.resultType, case .boundValue = array.operation,
              lookup.resultType == element, lookup.children[0].operation == array.operation,
              lookup.children[0].resultType == array.resultType, lookup.children[1].operation == .boundValue(index)
        else { return nil }
        return array
    }

    /// Recognize the one-based range and element binding emitted by formalSequenceTraversal.
    private mutating func arrayTraversal(
        receiver: IRExpr, binding: BinderID, traversal: IRExpr,
        state: String, substitutions: [BinderID: String], activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String? {
        guard case .array(let elementType) = receiver.resultType else { return nil }
        let index: BinderID
        let method: String
        let iteration: IRExpr
        if case .sequenceFromFunction = traversal.operation {
            iteration = traversal.children[0]
            guard case .functionLiteral(let binding) = iteration.operation else { return nil }
            (index, method) = (binding, "map")
        } else {
            iteration = traversal
            switch iteration.operation {
            case .forAll(let binding): (index, method) = (binding, "allSatisfy")
            case .exists(let binding): (index, method) = (binding, "contains")
            default: return nil
            }
        }
        let range = iteration.children[0], body = iteration.children[1]
        guard case .letValue(let element, false) = body.operation,
              let arrayReference = indexedArray(range, index: index, lookup: body.children[0]),
              arrayReference.operation == .boundValue(binding), arrayReference.resultType == receiver.resultType
        else { return nil }

        // Keep the indexed form if the closure observes either hidden binder or changes evaluation context.
        let closureBody = body.children[1]
        var pending = [closureBody]
        while let node = pending.popLast() {
            switch node.operation {
            case .boundValue(let id) where id == binding || id == index: return nil
            case .nextState, .stutteringStep, .enabledAction, .call, .checkedCall,
                 .operatorReference, .operatorApplication, .letIn: return nil
            default: pending.append(contentsOf: node.children)
            }
        }
        let array = try expression(receiver, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        let previous = nativeBinderTypes.updateValue(elementType, forKey: element)
        defer { nativeBinderTypes[element] = previous }
        let result = try expression(closureBody, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        return "(try (\(array)).\(method) { (\(binder(element)): \(try swiftType(elementType))) throws -> \(try swiftType(closureBody.resultType)) in \(result) })"
    }

    private mutating func controlExpression(
        _ id: IRExpr, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let node = id
        let expression = node.operation
        func childType(_ index: Int) -> CompiledValueType { node.children[index].resultType }
        func emit(_ index: Int) throws -> String {
            try self.expression(node.children[index], state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        }
        switch expression {
        case .caseExpr(let selection):
            var body = ""
            try selection.forEachBranch { branch in
                let condition = try self.expression(branch.condition, state: state, substitutions: substitutions,
                    activeFunctions: activeFunctions)
                let value = try self.expression(branch.value, state: state, substitutions: substitutions,
                    activeFunctions: activeFunctions)
                body += "if \(condition) { return \(value) }\n"
            }
            if let otherwise = selection.otherwise {
                let value = try self.expression(otherwise, state: state, substitutions: substitutions,
                    activeFunctions: activeFunctions)
                body += "return \(value)"
            } else {
                body += "throw NativeMachineEvaluationError.noMatchingCase"
            }
            return "(try { () throws -> \(try swiftType(node.resultType)) in\n\(body)\n}())"
        case .letValue(let binding, let eager):
            if !eager, let direct = try arrayTraversal(receiver: node.children[0], binding: binding, traversal: node.children[1],
                state: state, substitutions: substitutions, activeFunctions: activeFunctions) {
                return direct
            }
            let result = node.resultType
            let value = try localValueBinding(named: binder(binding), type: childType(0), value: emit(0), eager: eager)
            var nested = substitutions
            nested[binding] = value.read
            let previous = successorBindings[binding]
            if !eager { successorBindings[binding] = (node.children[0], substitutions) }
            defer { successorBindings[binding] = previous }
            let bodyCode = try self.expression(node.children[1], state: state, substitutions: nested, activeFunctions: activeFunctions)
            return "(try { () throws -> \(try swiftType(result)) in\n\(value.declaration)\nreturn \(bodyCode)\n}())"
        case .variantSwitch(let selection):
            // Swift's own switch over the authored enum: one case for each arm, binding each named payload value.
            var cases: [String] = []
            for arm in selection.arms {
                var nested = substitutions
                var patterns: [String] = []
                for slot in arm.slots {
                    guard case .bound(let payload) = slot else { patterns.append("_"); continue }
                    // The authored payload holds a Swift String; generated code computes with formal strings.
                    nested[payload.binder] = self.binder(payload.binder)
                    nativeBinderTypes[payload.binder] = payload.type
                    patterns.append("let \(self.binder(payload.binder))")
                }
                let value = try self.expression(arm.body, state: state, substitutions: nested,
                    activeFunctions: activeFunctions)
                let pattern = "`\(arm.declaration.name)`" + (patterns.isEmpty ? "" : "(\(patterns.joined(separator: ", ")))")
                cases.append("case .\(pattern): return \(value)")
            }
            // A switch read only where a test has matched its cases names those cases alone.
            if !selection.coversAllCases { cases.append("default: throw NativeMachineEvaluationError.noMatchingCase") }
            let result = try swiftType(node.resultType)
            let subject = try self.expression(selection.subject, state: state, substitutions: substitutions,
                activeFunctions: activeFunctions)
            return "(try { () throws -> \(result) in\nswitch \(subject) {\n\(cases.joined(separator: "\n"))\n}\n}())"
        case .call(let call):
            return try resolvedCall(call, argumentRoots: node.children, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        default: throw unsupported("controlExpression operation")
        }
    }

}

private func nativeSequenceElementType(_ source: CompiledValueType) throws -> CompiledValueType {
    switch source {
    case .array(let element), .dictionary(.int, let element): return element
    default:
        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
            path: "native.sequence", expected: "an array or integer-keyed function",
            actual: source.swiftType, nextSafeAction: "Use a sequence-compatible value.")
    }
}

private func nativeSequenceElements(_ code: String, source: CompiledValueType) throws -> String {
    _ = try nativeSequenceElementType(source)
    if case .array = source { return code }
    return "(try SwiftTLA._nativeSequenceElements(\(code)))"
}

import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftBasicFormat
import SwiftTLA
import SwiftTLACompilerSupport
import typealias SwiftTLACheckedModel.FieldID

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
    /// The Swift name of each of the author's stored properties, by checked field.
    let stateMemberNames: [FieldID: String]
    /// The author's stored properties whose zero-based sequence is checked for offsets `0..<count` when written.
    let zeroBasedStateFields: Set<FieldID>

    let ownerQueries: Bool
    /// The steps whose enabledness the generated machine answers.
    let enabledSteps: Set<GeneratedMachineAPI.Action.Step>
    let propertyCases: [PropertyID: String]
    /// The name the machine gives each field it keeps, by checked field.
    private let variableNames: [FieldID: String]
    /// The slots the lowered program lays out that the gate keeps no field for: the outputs of a model that holds a
    /// member. They go with the lowered program.
    private let unkeptSlots: [VariableID: String]
    /// The lowered variable of each checked field that still has one, for the state reads not yet moved to the checked
    /// model (`storageProjection`, `nativeStateValue`, `stateValue`). It goes with the lowered program.
    private let loweredVariables: [FieldID: VariableID]

    /// The lowered variable of checked field `id`, for the maps still keyed by the lowered layout. It goes with the
    /// lowered program.
    func loweredVariable(of id: FieldID) -> VariableID? { loweredVariables[id] }
    /// The fields the machine keeps for each process, paired with the gate's process plan.
    let processFields: [FieldID: ProcessField]
    /// The process whose field's start is being written: a location in it is a case of that process's `Position`.
    private struct ComparedTypes: Hashable {
        let left: CompiledValueType
        let right: CompiledValueType
    }

    // Emitter copies that contribute to one model share its private functions.
    private final class SharedFunctions {
        var names: [String: String] = [:]
        var declarations: [String] = []
        var ownerWriters: [String] = []
        var declarationCount: Int { declarations.count + ownerWriters.count }
        var projections: [CompiledValueType: String] = [:]
        var formalVisits: [CompiledValueType: String] = [:]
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
        "\(model.typeName).\(sharedFunctionName(prefix, signature: signature))"
    }

    private func sharedFunctionName(_ prefix: String, signature: String, writer: Bool = false) -> String {
        if let name = shared.names[signature] { return name }
        let name = "\(prefix)\(shared.declarationCount)"
        shared.names[signature] = name
        let function = "private static func \(name)\(signature)"
        if writer { appendWriter(function) } else { shared.declarations.append(function) }
        return name
    }

    func formalValue(_ value: String, type: CompiledValueType) throws -> String {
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
            // A process family's positions are its own `Position`: one projection reads any of them.
            let signature = if case .dictionary(let key, .controlLocation) = type {
                "<_Position: Swift.RawRepresentable & Swift.Sendable>(_ value: [\(try swiftType(key)): _Position]) throws -> SwiftTLA.TLAValue "
                    + "where _Position.RawValue == \(nativeStringType) { return \(body) }"
            } else {
                "(_ value: \(try swiftType(type))) throws -> SwiftTLA.TLAValue { return \(body) }"
            }
            project = sharedFunctionName("_nativeFormalValue", signature: signature, writer: true)
            shared.projections[type] = project
        }
        return "try \(writerHome).\(project)(\(value))"
    }

    /// One set of typed sink functions for the model and its snapshot.
    private var writerHome: String { model.typeName }

    private func appendWriter(_ declaration: String) {
        if model.surface.isOwnPart { shared.ownerWriters.append(declaration) } else { shared.declarations.append(declaration) }
    }

    /// The generated formal visit of one type, shared by the state walk and VIEW values.
    /// `body` reads `value` and writes to `out`; it may request visits of component types first.
    func sharedFormalVisit(_ type: CompiledValueType, body: () throws -> String) throws -> String {
        if let prior = shared.formalVisits[type] { return "\(writerHome).\(prior)" }
        let content = try body()
        let name = "_nativeFormalVisit\(shared.declarationCount)"
        shared.formalVisits[type] = name
        // Each process has its own `Position`: one visit writes the label of any of them.
        guard type != .controlLocation else {
            appendWriter("""
            private static func \(name)<_Position: Swift.RawRepresentable & Swift.Sendable, __SwiftTLAProjectionSink: SwiftTLA._NativeProjectionSink>(
                _ value: _Position, _ out: inout __SwiftTLAProjectionSink) throws
                where _Position.RawValue == \(nativeStringType) {
            \(content)
            }
            """)
            return "\(writerHome).\(name)"
        }
        // A process family stores where each member stands: its own `Position` for each id.
        if case .dictionary(let key, .controlLocation) = type {
            appendWriter("""
            private static func \(name)<_Position: Swift.RawRepresentable & Swift.Sendable, __SwiftTLAProjectionSink: SwiftTLA._NativeProjectionSink>(
                _ value: [\(try swiftType(key)): _Position], _ out: inout __SwiftTLAProjectionSink) throws
                where _Position.RawValue == \(nativeStringType) {
            \(content)
            }
            """)
            return "\(writerHome).\(name)"
        }
        let input = try swiftType(type)
        var sink = "__SwiftTLAProjectionSink"
        while input.contains(sink) { sink += "_" }
        appendWriter("""
        private static func \(name)<\(sink): SwiftTLA._NativeProjectionSink>(_ value: \(input), _ out: inout \(sink)) throws {
        \(content)
        }
        """)
        return "\(writerHome).\(name)"
    }

    /// A private static constant of the projection, shared by every use of the same initializer.
    func sharedConstant(_ prefix: String, type: String, value: String) -> String {
        let signature = "let: \(type) = \(value)"
        if let name = shared.names[signature] { return "\(writerHome).\(name)" }
        let name = "\(prefix)\(shared.declarationCount)"
        shared.names[signature] = name
        // A generic type has no static stored properties; a generic declaration computes its constants.
        appendWriter(checked.keyParameters.isEmpty
            ? "private static let \(name): \(type) = \(value)"
            : "private static var \(name): \(type) { \(value) }")
        return "\(writerHome).\(name)"
    }

    func sharedComparator(_ left: CompiledValueType, _ right: CompiledValueType) -> String? {
        shared.comparators[ComparedTypes(left: left, right: right)].map { "\(model.typeName).\($0)" }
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
        return "\(model.typeName).\(name)"
    }

    var sourceNominalPrefix: String?

    init(model: MacroCompilation, sharedTypes: NativeTypeDeclarations? = nil, ownerQueries: Bool = false) {
        self.ownerQueries = ownerQueries
        self.model = model
        let program = model.program
        let properties = program.layout.properties
        let identifiers = GeneratedMachineAPI.generatedIdentifiers(
            properties.map { $0.declaration.name }, fallback: "property")
        propertyCases = Dictionary(uniqueKeysWithValues: zip(properties.map(\.id), identifiers))
        enabledSteps = model.enabledSteps
        let types = sharedTypes ?? NativeTypeDeclarations(model: model)
        typeDeclarations = types
        let processes = model.surface.authoredStruct?.processes ?? []
        processFields = Self.processFields(processes)
        var unkept: [VariableID: String] = [:], lowered: [FieldID: VariableID] = [:]
        for (id, name) in nativeVariableSlots(program.layout) {
            guard let field = model.field(of: id) else {
                unkept[id] = program.layout.variables[id.ordinal].declaration.name == TransitionEffectCall.root ? Self.outputs : name
                continue
            }
            lowered[field] = id
        }
        let kept = processFields
        variableNames = Dictionary(uniqueKeysWithValues: model.checked.fields.indices.map { index in
            let id = FieldID(index)
            if let field = kept[id] { return (id, Self.processFieldName(field, processes: processes)) }
            if model.checked.fields[index].storage == .effects { return (id, Self.outputs) }
            return (id, "_value_" + model.checked.fields[index].name.unescapedSwift)
        })
        unkeptSlots = unkept
        loweredVariables = lowered
        // A stored zero-based sequence is checked for offsets 0..<count when written.
        zeroBasedStateFields = Set(model.api.variables.compactMap { field -> FieldID? in
            guard model.authoredHeader?.state != nil, let variable = lowered[field.id], let type = program.variableTypes[variable],
                  types.zeroBasedCollections.contains(type) else { return nil }
            return field.id
        })
        stateMemberNames = Dictionary(uniqueKeysWithValues: model.api.variables.map { ($0.id, $0.swiftIdentifier) })
    }

    func ownerWriterDeclarations() throws -> [DeclSyntax] {
        try shared.ownerWriters.flatMap(nativeDeclarations)
    }

    func sharedHelperDeclarations() throws -> [DeclSyntax] {
        try shared.declarations.flatMap(nativeDeclarations)
    }

    /// The case of `Property` that names `id`.
    func propertyCase(_ id: PropertyID) throws -> String {
        guard let name = propertyCases[id] else { throw unsupported("a property the layout does not hold") }
        return name
    }

    /// The type the checker gave `binder`.
    func bindingType(_ binder: BinderID) throws -> CompiledValueType {
        guard let type = program.bindingTypes[binder] else { throw unsupported("a binding without a checked type") }
        return type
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
        if let element = type.optionalScalar { return "Swift.Optional<\(try swiftType(element))>" }
        switch type {
        case .int: return nativeIntType
        case .bool: return nativeBoolType
        case .string: return nativeStringValueType
        case .modelValue: return "_ModelValue"
        // The processes' locations are the author's `Position` cases: one enum when the model has one process.
        case .controlLocation:
            guard authoredProcesses.count == 1 else { throw unsupported("a location shared by several processes' positions") }
            return positionType(of: 0)
        // A nested type of a generic model sees the model's type parameter by name.
        case .parameter(let name): return CompiledValueType.memberIDModel(parameter: name).map { "SwiftTLA.MemberID<\($0)>" } ?? name
        case .named(let name):
            if name.hasSuffix("?") { return "Swift.Optional<\(try swiftType(.named(String(name.dropLast()))))>" }
            // A shared declaration of a linked module is a top-level type, not a member of the model.
            if model.sharedTypeNames.contains(name) { return name }
            return sourceNominalPrefix.map { name.contains(".") ? name : "\($0).`\(name)`" } ?? name
        case .oneOf(let first, let second):
            if let name = typeDeclarations.names[type] { return name }
            return "OneOf<\(try swiftType(first)), \(try swiftType(second))>"
        case .nominalRecord(let name, _): return model.surface.authoredRecords[type]?.swiftName ?? name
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

    /// The name of the field the machine keeps for checked field `id`.
    func variable(_ id: FieldID) -> String { variableNames[id]! }

    /// The name of the machine's slot for the lowered variable `id`, for the loops that still walk the lowered layout.
    func slotName(_ id: VariableID) -> String { model.field(of: id).map(variable) ?? unkeptSlots[id]! }

    /// Whether the lowered variable `id` is one of the author's stored properties. It goes with the lowered program.
    func isAuthoredState(_ id: VariableID) -> Bool { model.field(of: id).map { stateMemberNames[$0] != nil } ?? false }

    private enum AuthoredStateProjection {
        case string
        case stringKeyedDictionary
        case checked
    }

    /// The authored state variable `id` is stored as a Swift type other than the one generated code computes with.
    func needsStateProjection(_ id: FieldID) -> Bool {
        stateProjection(id) != nil
    }

    private func stateProjection(_ id: FieldID) -> AuthoredStateProjection? {
        stateMemberNames[id] == nil ? nil : storageProjection(id)
    }

    /// How the author's stored property `id` differs from the type generated code computes with, whether or not State shows it.
    private func storageProjection(_ id: FieldID) -> AuthoredStateProjection? {
        guard model.authoredHeader?.state != nil, let variable = loweredVariables[id], let type = program.variableTypes[variable],
              let authored = program.layout.variables[variable.ordinal].authoredSwiftType else { return nil }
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
        if let element = type.optionalScalar { return computedSwiftType(element).map(AuthoredSwiftType.optional) }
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

    func storesAuthoredString(_ id: FieldID) -> Bool {
        guard needsStateProjection(id), let variable = loweredVariables[id] else { return false }
        return program.variableTypes[variable] == .string && program.layout.variables[variable.ordinal].authoredSwiftType == .swiftString
    }

    func authoredStateValue(_ id: FieldID, from value: String) -> String {
        switch stateProjection(id) {
        case .string: return "try SwiftTLA._nativeAuthoredString(\(value))"
        case .stringKeyedDictionary: return "try SwiftTLA._nativeAuthoredStringKeyedDictionary(\(value))"
        case .checked: return "try SwiftTLA._nativeCheckedProjection(\(value))"
        case nil: return zeroBasedStateFields.contains(id) ? "try (\(value))._checkingOffsets()" : value
        }
    }

    func nativeStateValue(_ id: FieldID, from value: String) throws -> String {
        switch stateProjection(id) {
        case .string: return "SwiftTLA._NativeString(sourceString: \(value))"
        case .stringKeyedDictionary: return "(try SwiftTLA._nativeFormalStringKeyedDictionary(\(value)))"
        case .checked:
            let type = try swiftType(program.variableTypes[loweredVariables[id]!]!)
            return "(try SwiftTLA._nativeCheckedProjection(\(value)) as \(type))"
        case nil: return value
        }
    }

    /// Owned conditions read the holder's authored fields and continuation directly.
    var readsOwnedValue: Bool { model.directOwner }

    func stateValue(_ id: FieldID, prefix: String = "state.") throws -> String {
        guard !prefix.isEmpty else { return variable(id) }
        guard let field = stateMemberNames[id] else {
            if readsOwnedValue {
                let hidden: HiddenField = checked.fields[id.index].storage == .effects ? .outputs : .process(id)
                guard let value = heldControl(hidden, on: String(prefix.dropLast())) else {
                    throw unsupported("a projected holder variable without authored storage")
                }
                return value
            }
            return prefix + variable(id)
        }
        return try projectedField(id, field: field, prefix: prefix)
    }

    /// `stateValue(_:prefix:)` for the lowered variable `variable`, for the loops that still walk the lowered layout.
    /// It goes with the lowered program.
    func stateValue(of variable: VariableID, prefix: String = "state.") throws -> String {
        if let field = model.field(of: variable) { return try stateValue(field, prefix: prefix) }
        guard !prefix.isEmpty else { return slotName(variable) }
        guard readsOwnedValue else { return prefix + slotName(variable) }
        guard let value = heldControl(program.layout.variables[variable.ordinal], on: String(prefix.dropLast())) else {
            throw unsupported("a projected holder variable without authored storage")
        }
        return value
    }

    private func projectedField(_ id: FieldID, field: String, prefix: String) throws -> String {
        try nativeStateValue(id, from: prefix + field)
    }

    func binder(_ id: BinderID) -> String { "_\(program.binderNames[id]!)_\(id.ordinal)" }

    /// The generated local that holds the argument for `binding`.
    func argumentName(_ binding: GeneratedMachineAPI.Binding) -> String { "_\(binding.name)_\(binding.parameter)" }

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
              let authored = model.surface.authoredRecords[type]?.fields[fields[index].name] else { return nil }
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
            guard case .nominalRecord(let name, let fields) = type, let authored = model.surface.authoredRecords[type]?.fields else { continue }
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
        case (.controlLocation(let id), .controlLocation): return try positionLiteral(id)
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
        // An enum with payloads is ordered as the tagged records its own conformance writes.
        case .named(let name) where program.enums.variants[name] != nil:
            body = "return SwiftTLA._nativeLess(lhs.tlaValue, rhs.tlaValue)"
        case .named(let name):
            let rank = "\(model.typeName).\(try enumRankName(name))"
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
}

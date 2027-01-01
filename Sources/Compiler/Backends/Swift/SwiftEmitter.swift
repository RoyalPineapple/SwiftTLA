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
    /// The claims the machine reports, in the order of its `Property` enum.
    let properties: [ModelProperty]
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
    // Emitter copies that contribute to one model share its private functions.
    private final class SharedFunctions {
        var names: [String: String] = [:]
        var declarations: [String] = []
        var ownerWriters: [String] = []
        var declarationCount: Int { declarations.count + ownerWriters.count }
        var projections: [CompiledValueType: String] = [:]
        var formalVisits: [CompiledValueType: String] = [:]
    }
    private let shared = SharedFunctions()

    func enumRankName(_ name: String) throws -> String {
        let cases = try enumRankCases(name)
        return sharedFunctionName("_nativeValueRank", signature: "(_ value: \(name)) -> \(nativeIntType) { switch value { \(cases) } }")
    }

    func enumRankCases(_ name: String) throws -> String {
        guard let members = program.enums.cases[name] else { throw unsupported("ordering opaque type \(name)") }
        let values = Set(members.map(\.value)).sorted()
        let ranks = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.element, $0.offset) })
        return members.map { "case .\(enumMember($0.name, of: name)): return \(ranks[$0.value]!)" }.joined(separator: "\n")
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

    var sourceNominalPrefix: String?

    init(model: MacroCompilation, sharedTypes: NativeTypeDeclarations? = nil, ownerQueries: Bool = false) {
        self.ownerQueries = ownerQueries
        self.model = model
        let program = model.program
        properties = model.properties()
        enabledSteps = model.enabledSteps
        let types = sharedTypes ?? NativeTypeDeclarations(model: model)
        typeDeclarations = types
        let processes = model.surface.authoredStruct?.processes ?? []
        processFields = Self.processFields(processes)
        var names: [FieldID: String] = [:], unkept: [VariableID: String] = [:], lowered: [FieldID: VariableID] = [:]
        for (id, name) in nativeVariableSlots(program.layout) {
            guard let field = model.field(of: id) else { unkept[id] = name; continue }
            names[field] = name
            lowered[field] = id
        }
        variableNames = names.merging(processFields.mapValues { Self.processFieldName($0, processes: processes) }) { $1 }
        unkeptSlots = unkept
        loweredVariables = lowered
        // A stored zero-based sequence is checked for offsets 0..<count when written.
        zeroBasedStateFields = Set(model.api.variables.compactMap { field -> FieldID? in
            guard model.authoredHeader?.state != nil, let variable = lowered[field.id],
                  case .zeroBasedSequence = program.layout.variables[variable.ordinal].authoredSwiftType else { return nil }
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

    /// The case of `Property` for the claim the author declared as `name`.
    func propertyCase(named name: String) throws -> String {
        guard let property = properties.first(where: { $0.name == name }) else {
            throw unsupported("a property the gate did not check: \(name)")
        }
        return property.identifier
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

    /// The author's stored property `id`, as the machine writes it back: a zero-based sequence is checked for offsets
    /// `0..<count`.
    func authoredStateValue(_ id: FieldID, from value: String) -> String {
        zeroBasedStateFields.contains(id) ? "try (\(value))._checkingOffsets()" : value
    }

    /// Owned conditions read the holder's authored fields and continuation directly.
    var readsOwnedValue: Bool { model.directOwner }

    func stateValue(_ id: FieldID, prefix: String = "state.") throws -> String {
        guard !prefix.isEmpty else { return variable(id) }
        guard let field = stateMemberNames[id] else {
            if readsOwnedValue {
                guard let variable = loweredVariables[id],
                      let value = heldControl(program.layout.variables[variable.ordinal], on: String(prefix.dropLast())) else {
                    throw unsupported("a projected holder variable without authored storage")
                }
                return value
            }
            return prefix + variable(id)
        }
        return prefix + field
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

    func fieldRead(_ base: String, type: CompiledValueType, index: Int) -> String {
        base + "." + fieldName(type, index: index)
    }

    func fieldArgument(_ value: String, type: CompiledValueType, index: Int) -> String {
        fieldName(type, index: index, escaped: false) + ": " + value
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
                return fieldArgument(try literal(value, as: field.type), type: type, index: index)
            }
            return "\(name)(\(arguments.joined(separator: ", ")))"
        default: throw unsupported("literal \(value) as \(type)")
        }
    }
}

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
    }
    private let shared = SharedFunctions()

    /// One set of typed sink functions for the model and its snapshot.
    private var writerHome: String { model.typeName }

    private func appendWriter(_ declaration: String) {
        if model.surface.isOwnPart { shared.ownerWriters.append(declaration) } else { shared.declarations.append(declaration) }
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

    init(model: MacroCompilation, ownerQueries: Bool = false) {
        self.ownerQueries = ownerQueries
        self.model = model
        let program = model.program
        properties = model.properties()
        enabledSteps = model.enabledSteps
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

    func swiftCollectionName(_ name: String) -> String {
        model.surface.shadowedSwiftCollections.contains(name) ? "Swift.\(name)" : name
    }

    /// The name of the field the machine keeps for checked field `id`.
    func variable(_ id: FieldID) -> String { variableNames[id]! }

    /// The name of the machine's slot for the lowered variable `id`, for the loops that still walk the lowered layout.
    func slotName(_ id: VariableID) -> String { model.field(of: id).map(variable) ?? unkeptSlots[id]! }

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
                let hidden: HiddenField = checked.fields[id.index].storage == .effects ? .outputs : .process(id)
                guard let value = heldControl(hidden, on: String(prefix.dropLast())) else {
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
}

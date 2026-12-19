import TLAPlusSyntax
import SwiftTLA

/// Generated TLA+ written with interpolation: interpolated spellings and trees stay operands.
typealias TLASpelling = TLASourceTemplate

extension Array where Element == TLASpelling {
    /// The spellings one after another with `separator` between them, each kept as its own part.
    func spelling(separator: String) -> TLASpelling {
        var result = TLASpelling(stringLiteral: "")
        for (index, element) in enumerated() {
            if index > 0 { result.append(separator) }
            result.append(nested: element)
        }
        return result
    }
}

private enum StateRenderingTask {
    case expression(IRExpr)
    case operand(IRExpr)
    case construct(CompiledOperation, start: Int)
    case application(TLAExpressionSource, start: Int, explicitEmptyList: Bool)
    case finishSignedArithmetic(dividend: String, divisor: String, start: Int)
    case finishOperand(start: Int)
    case group(start: Int)
    case constructTemplate([TLAExpressionPart], start: Int)
    case finishSet(start: Int)
    case checkedView(FormalValueShape, sourceType: CompiledValueType, start: Int)
    case formalArgument(CompiledFormalCallArgument)
    case formalOperator(CompiledFormalOperator)
    case localOperator(CompiledOperatorDefinition)
    case source(TLAExpressionSource)
    case text(String)
}

private enum ActionRenderingTask {
    case expression(IRAction)
    case assemble(CompoundActionSyntax, start: Int)
    case group(start: Int)
    case text(String)
    /// The one tree rendered since `start`, written inside a spelling around it.
    case wrap(start: Int, (TLAExpressionSource) -> TLASpelling)
}

private enum CompoundActionSyntax {
    case junction
    case conditional
    case definition
    case existential

    /// A complete span alternates delimiter fragments and operand nodes. A
    /// child that needed multiple fragments leaves the span in its original layout.
    func construct(_ parts: ArraySlice<TLASourceTemplate.Piece>) throws -> ExprSyntax? {
        guard parts.count == (self == .conditional ? 7 : 5) else { return nil }
        var template = TLASourceTemplate(stringLiteral: "")
        for (offset, part) in parts.enumerated() {
            switch part {
            case .literal(let delimiter) where offset.isMultiple(of: 2): template.append(delimiter)
            case .operand(let operand) where !offset.isMultiple(of: 2): template.append(operand)
            default: return nil
            }
        }
        return ExprSyntax.assembled(template)
    }
}

/// A renderer's worklist output: fragments of spelling and finished expression trees.
private extension Array where Element == TLASourceTemplate.Piece {
    mutating func append(_ source: TLAExpressionSource) { append(.operand(source)) }

    func isOneTree(from start: Int) -> Bool {
        guard count == start + 1, case .operand = self[start] else { return false }
        return true
    }

    func tree(at index: Int) -> TLAExpressionSource? {
        guard case .operand(let source) = self[index] else { return nil }
        return source
    }

    /// The finished operands from `start` on; each worklist operand is collapsed to one tree.
    func trees(from start: Int) throws -> [TLAExpressionSource] {
        try self[start...].map { piece in
            switch piece {
            case .operand(let source): return source
            case .literal(let fragment): throw TLASyntaxAssemblyError(spelling: fragment)
            case .nested(let fragment): throw TLASyntaxAssemblyError(spelling: fragment.text)
            }
        }
    }
}

private struct CheckedCallDefinition {
    let name: String
    let declaration: String
    let sites: [CheckedCallSite]
    let stateCaptures: [VariableID]
}

private final class CheckedCallDefinitions {
    var definitions: [ResolvedFunctionID: CheckedCallDefinition] = [:]
    var emitted: Set<ResolvedFunctionID> = []
    var unavailable: Set<ResolvedFunctionID> = []
}

private struct CheckedCallOutcome {
    let call: TLASpelling
    let local: String
    let sites: [CheckedCallSite]
    let argumentSites: [OrderedEvaluationSite]

    /// The successful outcome's `body`, after every argument guard and the call's own site check.
    func onSuccess(_ body: TLASpelling) -> TLASpelling {
        let success: TLASpelling = "(LET \(local) == \(call) IN IF \(local).site = 0 THEN (\(body)) ELSE FALSE)"
        return argumentSites.reversed().reduce(success) { "(IF \($1.guard_) THEN \($0) ELSE FALSE)" }
    }

    var evaluationSites: [OrderedEvaluationSite] {
        argumentSites + sites.enumerated().map { $0.element.observation(call, site: $0.offset + 1) }
    }
}

private enum CheckedCallSite {
    case choice
    case divisionByZero
    case arithmetic(NativeMachineEvaluationError.IntegerOperation)

    func observation(_ outcome: TLASpelling, site: Int) -> OrderedEvaluationSite {
        let guard_: TLASpelling = "(\(outcome).site # \(site))"
        switch self {
        case .choice:
            return .choice(guard_: guard_)
        case .divisionByZero:
            return .divisionByZero(guard_: guard_, divisor: "\(outcome).operands")
        case .arithmetic(let operation):
            return .arithmetic(operation: operation, guard_: guard_, operands: "\(outcome).operands")
        }
    }
}

private enum OrderedEvaluationSite {
    case choice(guard_: TLASpelling)
    case noMatchingCase(guard_: TLASpelling)
    case arithmetic(operation: NativeMachineEvaluationError.IntegerOperation, guard_: TLASpelling, operands: TLASpelling)
    case divisionByZero(guard_: TLASpelling, divisor: TLASpelling)
    case negativeModuloDivisor(guard_: TLASpelling, divisor: TLASpelling)
    case functionArgumentOutsideDomain(guard_: TLASpelling)
    case sequenceIndexOutOfBounds(guard_: TLASpelling, operands: TLASpelling)
    case emptySequence(guard_: TLASpelling)

    var guard_: TLASpelling {
        switch self {
        case .choice(let guard_), .noMatchingCase(let guard_), .arithmetic(_, let guard_, _),
             .divisionByZero(let guard_, _), .negativeModuloDivisor(let guard_, _),
             .functionArgumentOutsideDomain(let guard_),
             .sequenceIndexOutOfBounds(let guard_, _),
             .emptySequence(let guard_): guard_
        }
    }

    var operands: TLASpelling? {
        switch self {
        case .arithmetic(_, _, let operands), .sequenceIndexOutOfBounds(_, let operands),
             .divisionByZero(_, let operands), .negativeModuloDivisor(_, let operands): operands
        default: nil
        }
    }

    func observingFoldCell(_ cell: TLASpelling, site: Int) -> Self {
        let guard_: TLASpelling = "(\(cell).site # \(site))"
        let operands: TLASpelling = "\(cell).operands"
        switch self {
        case .choice: return .choice(guard_: guard_)
        case .noMatchingCase: return .noMatchingCase(guard_: guard_)
        case .arithmetic(let operation, _, _):
            return .arithmetic(operation: operation, guard_: guard_, operands: operands)
        case .divisionByZero: return .divisionByZero(guard_: guard_, divisor: operands)
        case .negativeModuloDivisor: return .negativeModuloDivisor(guard_: guard_, divisor: operands)
        case .functionArgumentOutsideDomain: return .functionArgumentOutsideDomain(guard_: guard_)
        case .sequenceIndexOutOfBounds: return .sequenceIndexOutOfBounds(guard_: guard_, operands: operands)
        case .emptySequence: return .emptySequence(guard_: guard_)
        }
    }

    /// The same site inside `LET name == value IN ...`, for a site whose guard or operands read a let binder.
    func bound(_ name: String, to value: TLASpelling) -> Self {
        func bind(_ text: TLASpelling) -> TLASpelling { "(LET \(name) == \(value) IN \(text))" }
        switch self {
        case .choice(let guard_): return .choice(guard_: bind(guard_))
        case .noMatchingCase(let guard_): return .noMatchingCase(guard_: bind(guard_))
        case .arithmetic(let operation, let guard_, let operands):
            return .arithmetic(operation: operation, guard_: bind(guard_), operands: bind(operands))
        case .divisionByZero(let guard_, let divisor):
            return .divisionByZero(guard_: bind(guard_), divisor: bind(divisor))
        case .negativeModuloDivisor(let guard_, let divisor):
            return .negativeModuloDivisor(guard_: bind(guard_), divisor: bind(divisor))
        case .functionArgumentOutsideDomain(let guard_):
            return .functionArgumentOutsideDomain(guard_: bind(guard_))
        case .sequenceIndexOutOfBounds(let guard_, let operands):
            return .sequenceIndexOutOfBounds(guard_: bind(guard_), operands: bind(operands))
        case .emptySequence(let guard_):
            return .emptySequence(guard_: bind(guard_))
        }
    }

    func selected(by predicate: TLASpelling, whenTrue: Bool) -> Self {
        let guarded: TLASpelling = whenTrue
            ? "(IF \(predicate) THEN \(guard_) ELSE TRUE)"
            : "(IF \(predicate) THEN TRUE ELSE \(guard_))"
        switch self {
        case .choice: return .choice(guard_: guarded)
        case .noMatchingCase: return .noMatchingCase(guard_: guarded)
        case .arithmetic(let operation, _, let operands):
            return .arithmetic(operation: operation, guard_: guarded, operands: operands)
        case .divisionByZero(_, let divisor):
            return .divisionByZero(guard_: guarded, divisor: divisor)
        case .negativeModuloDivisor(_, let divisor):
            return .negativeModuloDivisor(guard_: guarded, divisor: divisor)
        case .functionArgumentOutsideDomain:
            return .functionArgumentOutsideDomain(guard_: guarded)
        case .sequenceIndexOutOfBounds(_, let operands):
            return .sequenceIndexOutOfBounds(guard_: guarded, operands: operands)
        case .emptySequence:
            return .emptySequence(guard_: guarded)
        }
    }
}

private struct DirectFoldOutcome {
    let name: String
    let cell: TLASpelling
    let inputs: [OrderedEvaluationSite]
    let combinations: [OrderedEvaluationSite]

    var value: TLASpelling { "\(name).value" }

    /// `body` where the fold's inputs were defined and its cell is bound to `name`.
    func reached(_ body: TLASpelling, otherwise: TLASpelling = "FALSE") -> TLASpelling {
        let bound: TLASpelling = "(LET \(name) == \(cell) IN \(body))"
        return inputs.reversed().reduce(bound) { "(IF \($1.guard_) THEN \($0) ELSE \(otherwise))" }
    }

    /// `body` where the fold also completed without a failure.
    func onSuccess(_ body: TLASpelling, otherwise: TLASpelling = "FALSE") -> TLASpelling {
        reached("(IF \(name).site = 0 THEN \(body) ELSE \(otherwise))", otherwise: otherwise)
    }
}

private struct FailureDefinition {
    let name: String
    let value: IRExpr
    let defined: TLASpelling?
    let fold: DirectFoldOutcome?
    let failures: [RenderedEvaluationFailure]
    let choiceFailure: TLASpelling?
}

struct RenderedEvaluationFailure {
    enum Payload {
        case noMatchingCase
        case overflow(operation: NativeMachineEvaluationError.IntegerOperation, operands: TLASpelling,
                      before: TLASpelling? = nil)
        case divisionByZero(divisor: TLASpelling)
        case negativeModuloDivisor(divisor: TLASpelling)
        case functionArgumentOutsideDomain
        case sequenceIndexOutOfBounds(operands: TLASpelling)
        case emptySequence

        var operands: TLASpelling? {
            switch self {
            case .overflow(_, let operands, _), .divisionByZero(let operands),
                 .negativeModuloDivisor(let operands), .sequenceIndexOutOfBounds(let operands): operands
            case .noMatchingCase, .functionArgumentOutsideDomain, .emptySequence: nil
            }
        }

        fileprivate var diagnosticUses: Int {
            let count = operands == nil ? 1 : 2
            if case .overflow(_, _, .some) = self { return count + 1 }
            return count
        }

        fileprivate func mapEvidence(
            operands transform: (TLASpelling) -> TLASpelling, prefix: (TLASpelling) -> TLASpelling = { $0 }
        ) -> Self {
            switch self {
            case .overflow(let operation, let operands, let before):
                return .overflow(operation: operation, operands: transform(operands), before: before.map(prefix))
            case .divisionByZero(let divisor): return .divisionByZero(divisor: transform(divisor))
            case .negativeModuloDivisor(let divisor): return .negativeModuloDivisor(divisor: transform(divisor))
            case .sequenceIndexOutOfBounds(let operands): return .sequenceIndexOutOfBounds(operands: transform(operands))
            case .noMatchingCase, .functionArgumentOutsideDomain, .emptySequence: return self
            }
        }
    }

    var predicate: TLASpelling
    var payload: Payload

    func withPredicate(_ transform: (TLASpelling) -> TLASpelling) -> Self {
        var result = self
        result.predicate = transform(predicate)
        return result
    }
}

struct RenderedActionFailures {
    typealias Sites = [RenderedEvaluationFailure]

    var sites: Sites
    var history: TLASpelling?
}

private enum FiniteCandidateMembers {
    case unavailable
    case values([CompiledValue])

    var values: [CompiledValue]? {
        if case .values(let members) = self { return members }
        return nil
    }
}

private final class FiniteCandidateCache {
    var members: [IRExpr: FiniteCandidateMembers] = [:]
    var usesStringOrder = false
    var usesFoldRight = false
}

/// Module-local operators over one operand. Keep the whole predicate, including field order,
/// in the key: equal field names alone do not describe the same checked view.
final class ShapeOperators {
    private var occupied: Set<String>
    private var names: [[UInt8]: String] = [:]
    private(set) var definitions: [String] = []
    let parameter: String

    init(reserving names: Set<String>) {
        occupied = names
        var local = "value"
        while names.contains(local) { local += "_" }
        parameter = local
    }

    func reference(named stem: String, predicate: String, operand: String) -> String {
        let key = Array(predicate.utf8)
        if let name = names[key] { return "\(name)(\(operand))" }
        var name = stem
        var suffix = 1
        while !occupied.insert(name).inserted {
            suffix += 1
            name = "\(stem)\(suffix)"
        }
        names[key] = name
        definitions.append("LOCAL \(name)(\(parameter)) == \(predicate)")
        return "\(name)(\(operand))"
    }
}

/// A diagnostic operator may refer to exactly the lexical bindings visible at its call.
struct CandidateFailureScope {
    private struct Projection: Hashable {
        let choice: BinderID
        let site: Int?
    }

    private let resolve: (Projection, TLASpelling, Int) throws -> TLASpelling

    init(action: CompiledAction, declare: @escaping ([BinderID], TLASpelling) throws -> TLASpelling) {
        let parameters = action.guardOutlining?.choiceParameters ?? [:]
        var calls: [Projection: TLASpelling] = [:]
        self.resolve = { projection, predicate, uses in
            if let call = calls[projection] { return call }
            guard let captures = parameters[projection.choice], uses > 1 else { return predicate }
            let bytes = predicate.text.utf8.count
            guard bytes >= 128, bytes > (1_024 - 1) / (uses - 1) else { return predicate }
            let call = try declare(captures, predicate)
            calls[projection] = call
            return call
        }
    }

    func reference(_ predicate: TLASpelling, choice: BinderID, site: Int? = nil, uses: Int = 0) throws -> TLASpelling {
        try resolve(Projection(choice: choice, site: site), predicate, uses)
    }
}

struct TLAEmitter {
    let moduleName: String
    let reservedNames: Set<String>
    let layout: DeclTable
    let bindings: CompiledBindingTable
    let operators: CompiledOperators
    let actions: CompiledActionCatalog
    private let declaredNames: Set<String>
    let functions: [ResolvedFunction]
    var enums: CompiledEnums = .init()
    var moduleNames: [String: String] = [:]
    var parameterDomains: [BinderID: IRExpr] = [:]
    var modelValueSymbols: [String: String] = [:]
    var groupTotalRecordFields = false
    var shapeOperators: ShapeOperators?
    /// The Swift `Int` range checks this module defines. The owner reserves every module name before rendering.
    var swiftArithmetic: SwiftArithmeticOperators
    var configuredInt64: ConfiguredInt64?
    /// Names the author gave to resolved functions. The owner reserves them against generated names.
    var functionNames: [ResolvedFunctionID: String] = [:]
    /// Functions whose definition is not written: an instance of the same definition with the same text
    /// carries the shared name.
    var functionsWithoutDefinition: Set<ResolvedFunctionID> = []
    /// Functions whose definition reads the state variables by name. Every other function takes the state
    /// it reads as extra parameters, so that a call can be written against substituted state names.
    var functionsReadingStateByName: Set<ResolvedFunctionID> = []
    /// Local functions written as a LET at the top of the definition that declares them.
    var localDefinitions = LocalDefinitionPlacement()
    /// Definitions with operator parameters written as the author did, when the program has a plan for them.
    var operatorParameters: OperatorParameterExport?
    /// The function whose definition is being written: a call through one of its operator parameters is `op(...)`.
    private var renderingFunction: ResolvedFunctionID?
    /// The local functions whose LET encloses the text being rendered.
    private var localsInScope: Set<ResolvedFunctionID> = []
    /// Captured parameters of a local function in place, read from its declaring function's binders.
    private var binderSubstitution: [BinderID: BinderID] = [:]

    var expressionOutlines = ExpressionOutlining()
    var outlineValues: [IRExpr: String] = [:]
    var outlinePrefix = ""
    var outlineParameters: [CompiledOperation: String] = [:]
    private(set) var outlineDefinitions: [String] = []

    // Keep private rendering state out of the initializer across Swift compiler versions.
    init(moduleName: String, reservedNames: Set<String>, layout: DeclTable, bindings: CompiledBindingTable,
         operators: CompiledOperators, actions: CompiledActionCatalog, functions: [ResolvedFunction],
         enums: CompiledEnums = .init(), moduleNames: [String: String] = [:],
         parameterDomains: [BinderID: IRExpr] = [:], modelValueSymbols: [String: String] = [:],
         groupTotalRecordFields: Bool = false) {
        self.moduleName = moduleName
        self.reservedNames = reservedNames
        self.layout = layout
        self.bindings = bindings
        self.operators = operators
        self.actions = actions
        declaredNames = Set(layout.declarations(including: actions.map(\.declaration)).map(\.name))
        swiftArithmetic = SwiftArithmeticOperators(reserving: reservedNames.union(declaredNames)
            .union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.variables.map(\.formalName)).union(layout.properties.map(\.formalName))
            .union(actions.map(\.renderedName)).union(moduleNames.values))
        self.functions = functions
        self.enums = enums
        self.moduleNames = moduleNames
        self.parameterDomains = parameterDomains
        self.modelValueSymbols = modelValueSymbols
        self.groupTotalRecordFields = groupTotalRecordFields
    }

    mutating func install(_ plan: ExpressionOutlining, reserving names: Set<String>) throws {
        guard !plan.definitions.isEmpty else { return }
        var prefix = "__expr"
        while names.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
        let parameters = (0..<(plan.definitions.map { $0.inputs.count }.max() ?? 0)).map { "\(prefix)Arg\($0)" }
        var bodyRenderer = self
        for (index, definition) in plan.definitions.enumerated() {
            let inputs = parameters.prefix(definition.inputs.count)
            bodyRenderer.outlineParameters = Dictionary(uniqueKeysWithValues: zip(definition.inputs.map(\.operation), inputs))
            bodyRenderer.outlineValues.removeAll()
            var locals: [String] = []
            for (offset, binding) in definition.bindings.enumerated() {
                let name = "\(prefix)V\(offset)"
                locals.append("\(name) == \(try bodyRenderer.state(binding.value))")
                for use in binding.uses { bodyRenderer.outlineValues[use] = name }
            }
            var body = try bodyRenderer.state(definition.body)
            if !locals.isEmpty { body = "(LET \(locals.joined(separator: "\n     ")) IN \(body))" }
            outlineDefinitions.append("LOCAL \(prefix)\(index)(\(inputs.joined(separator: ", "))) == \(body)")
        }
        outlinePrefix = prefix
        expressionOutlines = plan
    }

    private(set) var guardCalls: [IRExpr: String] = [:]

    mutating func outlineGuards(for action: CompiledAction) throws -> [TLASpelling] {
        guard let plan = action.guardOutlining else { return [] }
        var names = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(actions.map(\.renderedName))
        var operators: [Int: String] = [:]
        var declarations: [TLASpelling] = []
        func application(_ name: String, _ arguments: [BinderID]) throws -> String {
            try "\(name)(\(arguments.map(binderName).joined(separator: ", ")))"
        }
        for (index, definition) in plan.definitions.enumerated() where !definition.parameters.isEmpty {
            // A nullary TLC operator can be cached. A register guard must run at every reached use.
            var name = "__SwiftTLACheckingGuard\(action.id.ordinal)_\(index)"
            while !names.insert(name).inserted { name += "_" }
            operators[index] = name
            declarations.append("LOCAL \(try application(name, definition.parameters)) == \(try stateSource(definition.predicate))")
        }
        for (site, call) in plan.calls {
            if let name = operators[call.definition] {
                guardCalls[site] = try application(name, call.arguments)
            }
        }
        return declarations
    }

    func guardPredicate(_ expression: IRExpr) throws -> String {
        try guardSource(expression).description
    }

    private func guardSource(_ expression: IRExpr) throws -> TLAExpressionSource {
        try guardCalls[expression].map(TLAExpressionSource.parsed) ?? stateSource(expression)
    }

    func checkingView(_ fragment: String) throws -> String {
        try configuredInt64?.checkingView(fragment) ?? fragment
    }
    private let finiteCandidateCache = FiniteCandidateCache()
    private let checkedCalls = CheckedCallDefinitions()

    func checkedCallDeclarations() -> [String] {
        checkedCalls.emitted.sorted { $0.ordinal < $1.ordinal }
            .compactMap { checkedCalls.definitions[$0]?.declaration }
    }

    func literal(_ value: CompiledValue) throws -> String {
        try literalSource(value).description
    }

    private func literalSource(_ value: CompiledValue) throws -> TLAExpressionSource {
        // The frontend folds a collection of literals into a single value. Its
        // members still need the same encoding as separately evaluated operands.
        if configuredInt64 != nil {
            switch value {
            case .integer(let integer): return .syntax(ConfiguredInt64.literalSyntax(integer))
            case .tuple(let elements): return try .tuple(elements.map(literalSource))
            case .set(let members): return try .set(members.sorted().map(literalSource))
            default: break
            }
        }
        return try .literal(RenderedSpecification.renamingModelValues(value.rendered(using: layout), names: modelValueSymbols))
    }

    func assumptions(_ behavior: CompiledBehavior) throws -> [String] {
        // A parameter without a domain is a CONSTANT with its configured value and no ASSUME.
        var result = try layout.parameters.compactMap { parameter -> String? in
            guard let domain = behavior.parameterDomains[parameter.binder] else { return nil }
            let name = try binderName(parameter.binder)
            if let integers = configuredInt64, domain.operation == .integerRange {
                let lower = try state(domain.children[0])
                let upper = try state(domain.children[1])
                return "ASSUME \(integers.lessOrEqual(lower, name)) /\\ \(integers.lessOrEqual(name, upper))"
            }
            if configuredInt64 != nil, case .value(.set(let members)) = domain.operation {
                let values = try members.sorted().map { member in
                    guard case .integer(let value) = member else {
                        throw CompiledValueType.diagnostic("rendering.int64", "expected an integer parameter domain")
                    }
                    return ConfiguredInt64.literal(value)
                }
                return "ASSUME \(name) \\in {\(values.joined(separator: ", "))}"
            }
            return "ASSUME \(name) \\in \(try state(domain))"
        }
        for register in layout.checkingRegisters {
            guard let initial = behavior.checkingRegisterInitializations[register.id] else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                    path: "checkingRegisters.\(register.reference.name).initial",
                    expected: "a resolved initialization", actual: "missing initialization",
                    nextSafeAction: "Resolve the checking register initialization before export.")
            }
            result.append("ASSUME TLCSet(\(register.id.ordinal), \(try state(initial)))")
        }
        if let assume = behavior.assume {
            result.append("ASSUME \(try state(assume.expression))")
        }
        return result
    }

    func resolvedFunctionDefinitions(excluding excluded: Set<ResolvedFunctionID> = []) throws -> [String] {
        try resolvedFunctionSections(excluding: excluded).map(\.text)
    }

    func resolvedFunctionSections(excluding excluded: Set<ResolvedFunctionID> = []) throws -> [TLAModuleSource.Section] {
        // A LAMBDA is written where it is passed.
        let lambdas = operatorParameters?.lambdas ?? []
        let written = functions.indices.map(ResolvedFunctionID.init(ordinal:)).filter { id in
            !functionsWithoutDefinition.contains(id) && localDefinitions.captures[id] == nil && !excluded.contains(id)
                && !lambdas.contains(id)
        }
        guard !written.isEmpty else { return [] }
        // TLA+ has no RECURSIVE operator with an operator parameter. Those definitions come first, each after the
        // ones it calls; they may call the recursive definitions, which the RECURSIVE line declares before them.
        let higherOrder = orderedByCalls(written.filter { operatorParameters?.signatures[$0] != nil })
        let recursive = written.filter { operatorParameters?.signatures[$0] == nil }
        var sections: [TLAModuleSource.Section] = []
        if !recursive.isEmpty {
            let signatures = try recursive.enumerated().map { index, id in
                let name = try resolvedFunctionName(id)
                let captures = try functionStateParameters(id)
                let slotCount = emittedValueParameters(id).count + captures.count
                let placeholders = (0..<slotCount).map { slot in
                    PlaceholderSyntax(trailingComma: slot + 1 == slotCount ? nil : .commaToken(trailingTrivia: .space))
                }
                let arity = placeholders.isEmpty ? nil : ArityClauseSyntax(placeholders: PlaceholderListSyntax(placeholders))
                let declarator = IdentifierDeclaratorSyntax(name: .identifier(name), arity: arity)
                return ConstantItemSyntax(declarator: .identifier(declarator),
                    trailingComma: index + 1 == recursive.count ? nil : .commaToken(trailingTrivia: .space))
            }
            let declaration = RecursiveDeclSyntax(recursiveKeyword: .keyword(.RECURSIVE, trailingTrivia: .space),
                items: ConstantItemListSyntax(signatures))
            sections.append(.syntax([DeclSyntax(declaration)]))
        }
        return try sections + (higherOrder + recursive).map { try .parsed(try resolvedFunctionDefinition($0)) }
    }

    /// The functions, each after every function in the list that it reaches through calls or the callbacks it passes.
    ///
    /// The listed functions take operator parameters, so none is recursive (`operatorParameterExport`), but the walk
    /// goes through functions outside the list, and those may be: a higher-order definition can call a recursive
    /// one. So the walk skips a call back into a function it has entered, where `PostOrderClosure` would stop at
    /// the first cycle, and it stays hand-written.
    private func orderedByCalls(_ ids: [ResolvedFunctionID]) -> [ResolvedFunctionID] {
        let members = Set(ids)
        var ordered: [ResolvedFunctionID] = []
        var visited: Set<ResolvedFunctionID> = []
        for start in ids.sorted(by: { $0.ordinal < $1.ordinal }) where !visited.contains(start) {
            // Post-order over the call graph: (function, whether its callees are done).
            var pending = [(start, false)]
            while let (current, expanded) = pending.popLast() {
                if expanded {
                    if members.contains(current) { ordered.append(current) }
                    continue
                }
                guard visited.insert(current).inserted else { continue }
                pending.append((current, true))
                for callee in exportedCallees(current).sorted(by: { $0.ordinal > $1.ordinal }) where !visited.contains(callee) {
                    pending.append((callee, false))
                }
            }
        }
        return ordered
    }

    /// The functions whose text a function's definition calls or holds: its callees, and the callbacks it passes.
    private func exportedCallees(_ id: ResolvedFunctionID) -> Set<ResolvedFunctionID> {
        let callees = functions[id.ordinal].callees
        return callees.union(callees.flatMap { operatorParameters?.arguments[$0]?.values.map { $0 } ?? [] })
    }

    private func emittedValueParameters(_ id: ResolvedFunctionID) -> [ResolvedFunctionSignature.Parameter] {
        let signature = functions[id.ordinal].signature
        if localDefinitions.captures[id] != nil { return signature.formals }
        // A callback's captures are read where its LAMBDA is written.
        if operatorParameters != nil { return signature.formals + signature.lexicalCaptures.map(\.parameter) }
        return signature.parameters
    }

    func resolvedFunctionDefinition(_ id: ResolvedFunctionID) throws -> String {
        let name = try resolvedFunctionName(id)
        let function = functions[id.ordinal]
        var renderer = self
        renderer.renderingFunction = id
        if let captured = localDefinitions.captures[id] {
            // In place, the local reads its owner's binders where the lifted form took them as parameters.
            for (capture, binder) in zip(function.signature.lexicalCaptures, captured) {
                renderer.binderSubstitution[capture.parameter.binder] = binderSubstitution[binder] ?? binder
            }
        }
        let locals = localDefinitions.locals[id] ?? []
        renderer.localsInScope.formUnion(locals)
        let captures = try renderer.functionStateParameters(id)
        let names = try captures.map { try renderer.stateCaptureName($0) }
        let substitutions = Dictionary(uniqueKeysWithValues: zip(captures, names))
        var parameterNames = try emittedValueParameters(id).map { try renderer.binderName($0.binder) }
        if let slots = operatorParameters?.signatures[id] {
            parameterNames = try declaredParameters(slots, values: parameterNames) { parameter, arity in
                "\(try operatorParameters!.parameterName(parameter))(\(Array(repeating: "_", count: arity).joined(separator: ", ")))"
            }
        }
        let parameters = (parameterNames + names).joined(separator: ", ")
        let body = try renderer.state(function.body, stateNames: substitutions)
        var value = try function.domainGuard.map {
            "CASE \(try renderer.state($0, stateNames: substitutions)) -> (\(body))"
        } ?? body
        if !locals.isEmpty {
            let definitions = try locals.map { local in
                let definition = try renderer.resolvedFunctionDefinition(local)
                guard localDefinitions.recursive.contains(local) else { return definition }
                let slots = emittedValueParameters(local).count
                let declaration = "RECURSIVE \(try resolvedFunctionName(local))"
                    + (slots == 0 ? "" : "(" + Array(repeating: "_", count: slots).joined(separator: ", ") + ")")
                return declaration + "\n     " + definition
            }
            value = "(LET " + definitions.joined(separator: "\n     ") + " IN " + value + ")"
        }
        return name + (parameters.isEmpty ? "" : "(\(parameters))") + " == " + value
    }

    /// The declared parameters in order: each value parameter from `values`, each operator parameter from `operation`.
    private func declaredParameters<Value>(
        _ slots: [OperatorParameterExport.Slot], values: [Value], operation: (OperatorID, Int) throws -> Value
    ) throws -> [Value] {
        var remaining = values[...]
        var result: [Value] = []
        for slot in slots {
            switch slot {
            case .value:
                guard let value = remaining.popFirst() else {
                    throw CompiledValueType.diagnostic("rendering.operatorParameter", "missing value parameter")
                }
                result.append(value)
            case .operator(let parameter, let arity):
                result.append(try operation(parameter, arity))
            }
        }
        return result + remaining
    }

    /// The text of a callback passed at a call: the operator's name, or a LAMBDA with the body of its instance.
    private func callbackText(_ id: ResolvedFunctionID?, stateNames: [VariableID: String]) throws -> String {
        guard let id, let plan = operatorParameters else { throw missing("callback", 0) }
        let function = functions[id.ordinal]
        if !plan.lambdas.contains(id), function.signature.captures.isEmpty, function.domainGuard == nil,
           localDefinitions.captures[id] == nil, try functionStateParameters(id, stateNames: stateNames).isEmpty {
            return try resolvedFunctionName(id)
        }
        var renderer = self
        renderer.renderingFunction = id
        let parameters = try function.signature.formals.map { try renderer.binderName($0.binder) }
        let body = try renderer.state(function.body, stateNames: stateNames)
        let value = try function.domainGuard.map { "CASE \(try renderer.state($0, stateNames: stateNames)) -> (\(body))" } ?? body
        return "LAMBDA \(parameters.joined(separator: ", ")) : \(value)"
    }

    /// The state variables that a call passes to the function after its own arguments.
    private func functionStateParameters(
        _ id: ResolvedFunctionID, stateNames: [VariableID: String] = [:]
    ) throws -> [VariableID] {
        let captures = try functionStateCaptures(id)
        guard functionsReadingStateByName.contains(id) else { return captures }
        // The definition reads the real variables, so a substituted name cannot reach it.
        guard captures.allSatisfy({ stateNames[$0] == nil }) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "functions[\(id.ordinal)]", expected: "a call against the current state",
                actual: "a call against substituted state names to a function that reads state by name",
                nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
        }
        return []
    }

    private func functionStateCaptures(_ id: ResolvedFunctionID) throws -> [VariableID] {
        var pending = [id]
        var visited: Set<ResolvedFunctionID> = []
        var variables: Set<VariableID> = []
        while let current = pending.popLast() {
            guard visited.insert(current).inserted else { continue }
            guard functions.indices.contains(current.ordinal) else { throw missing("resolved function", current.ordinal) }
            let function = functions[current.ordinal]
            var expressions = [function.body] + (function.domainGuard.map { [$0] } ?? [])
            while let expression = expressions.popLast() {
                switch expression.operation {
                case .stateVariable(let variable): variables.insert(variable)
                case .call(let callee):
                    if let plan = operatorParameters {
                        // A call through an operator parameter reads what its LAMBDA reads, where the LAMBDA is written.
                        if plan.parameterCalls[current]?[callee] != nil { break }
                        for (parameter, callback) in plan.arguments[callee] ?? [:]
                        where plan.forwarded[current]?[callee]?[parameter] == nil {
                            pending.append(callback)
                        }
                    }
                    pending.append(callee)
                default: break
                }
                expressions.append(contentsOf: expression.children)
            }
        }
        return variables.sorted { $0.ordinal < $1.ordinal }
    }

    private func stateCaptureName(_ variable: VariableID) throws -> String {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(actions.map(\.renderedName))
        var name = "__\(moduleName)_state\(variable.ordinal)"
        while occupied.contains(name) { name += "_" }
        return name
    }

    private func resolvedFunctionName(_ id: ResolvedFunctionID) throws -> String {
        guard functions.indices.contains(id.ordinal) else { throw missing("resolved function", id.ordinal) }
        if let name = functionNames[id] { return name }
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(actions.map(\.renderedName))
        var name = "__\(moduleName)_resolvedFunction\(id.ordinal)"
        while occupied.contains(name) { name += "_" }
        return name
    }

    func action(_ expression: IRAction) throws -> String {
        try actionSource(expression).description
    }

    func actionSource(_ expression: IRAction) throws -> TLAExpressionSource {
        var tasks = [ActionRenderingTask.expression(expression)]
        var parts: [TLASourceTemplate.Piece] = []
        func schedule(_ values: [ActionRenderingTask]) {
            tasks.append(contentsOf: values.reversed())
        }
        while let task = tasks.popLast() {
            switch task {
            case .text(let value):
                parts.append(.literal(value))
            case .assemble(let compound, let start):
                if let node = try compound.construct(parts[start...]) {
                    parts.replaceSubrange(start..., with: [.operand(.syntax(node))])
                }
            case .group(let start):
                if !parts.isOneTree(from: start) {
                    parts.replaceSubrange(start..., with: [.operand(try TLAExpressionSource.collapsing(parts[start...]))])
                }
            case .wrap(let start, let spelling):
                guard let body = parts.tree(at: start), parts.count == start + 1 else {
                    throw TLASyntaxAssemblyError(spelling: "an action body")
                }
                parts.replaceSubrange(start..., with: [.operand(try .assembled(spelling(body)))])
            case .expression(let action):
                tasks.append(.group(start: parts.count))
                switch action {
                case .assign(let variable, let value):
                    let target = try variableName(variable)
                    if let outcome = try checkedCallOutcome(value) {
                        parts.append(.nested(outcome.onSuccess("\(target)' = \(outcome.local).value")))
                    } else if let fold = try directFoldOutcome(value, consumer: "assign\(variable.ordinal)") {
                        parts.append(.nested(fold.onSuccess("\(target)' = \(fold.value)")))
                    } else {
                        let reference = try TLAExpressionSource.reference(target)
                        let next = try TLAExpressionSource.assembled("\(reference)'")
                        let assignment = try next.infix(.equal, stateSource(value))
                        parts.append(try actionGuard(assignment, by: evaluationDefined(value)))
                    }
                case .unchanged(let variable):
                    parts.append(try TLAExpressionSource.reference(variableName(variable)).prefixed(.unchanged, separator: " "))
                case .guard_(let condition):
                    let predicate = try guardSource(condition)
                    let defined = try evaluationDefined(condition)
                    // A state predicate produces one Boolean, not a successor per existential witness.
                    let rendered: TLAExpressionSource
                    if case .value(.boolean) = condition.operation {
                        rendered = predicate
                    } else {
                        rendered = try predicate.parenthesized().infix(.equal, try .literal(.bool(true)))
                    }
                    parts.append(try actionGuard(rendered, by: defined))
                case .existsAction(let binder, let set, let body):
                    let defined = try evaluationDefined(set)
                    let name = try binderName(binder)
                    if let defined {
                        parts += [.literal("(IF "), .nested(defined), .literal(" THEN ")]
                    } else {
                        tasks.append(.assemble(.existential, start: parts.count))
                    }
                    parts.append(.literal("(\\E \(name) \\in "))
                    parts.append(try stateSource(set))
                    parts.append(.literal(": "))
                    schedule([.expression(body), .text(defined == nil ? ")" : ") ELSE FALSE)")])
                case .ifElse(let condition, let then, let otherwise):
                    let defined = try evaluationDefined(condition)
                    if let defined {
                        parts += [.literal("(IF "), .nested(defined), .literal(" THEN ")]
                    } else {
                        tasks.append(.assemble(.conditional, start: parts.count))
                    }
                    parts.append(.literal("(IF "))
                    parts.append(try stateSource(condition))
                    parts.append(.literal(" THEN ("))
                    schedule([
                        .expression(then), .text(") ELSE ("), .expression(otherwise),
                        .text(defined == nil ? "))" : ")) ELSE FALSE)")
                    ])
                case .define(let definition, let value, let body):
                    let binder = definition.binder
                    if let outcome = try checkedBinding(binder, value, body) {
                        // Bind the value of the call that supplied the failure site and operands.
                        let name = try binderName(binder)
                        tasks.append(.wrap(start: parts.count) { outcome.onSuccess("LET \(name) == \(outcome.local).value IN \($0)") })
                        tasks.append(.expression(body))
                        continue
                    }
                    if let fold = try directFoldOutcome(value, consumer: "define\(binder.ordinal)") {
                        let name = try binderName(binder)
                        tasks.append(.wrap(start: parts.count) { fold.onSuccess("(LET \(name) == \(fold.value) IN \($0))") })
                        tasks.append(.expression(body))
                        continue
                    }
                    let defined = try evaluationDefined(value)
                    let name = try binderName(binder)
                    if let defined {
                        parts += [.literal("(IF "), .nested(defined), .literal(" THEN ")]
                    } else {
                        tasks.append(.assemble(.definition, start: parts.count))
                    }
                    parts.append(.literal("(LET \(name) == "))
                    parts.append(try stateSource(value))
                    parts.append(.literal(" IN "))
                    schedule([.expression(body), .text(defined == nil ? ")" : ") ELSE FALSE)")])
                case .and(.guard_(let observation), let body)
                    where observation.booleanConstant == true && observation.authoredArmOffset != nil:
                    tasks.append(.expression(body))
                case .and(let lhs, let rhs):
                    tasks.append(.assemble(.junction, start: parts.count))
                    parts.append(.literal("("))
                    schedule([.expression(lhs), .text(" /\\ "), .expression(rhs), .text(")")])
                case .or(let lhs, let rhs):
                    tasks.append(.assemble(.junction, start: parts.count))
                    parts.append(.literal("("))
                    schedule([.expression(lhs), .text(" \\/ "), .expression(rhs), .text(")")])
                }
            }
        }
        return try TLAExpressionSource.collapsing(parts[...])
    }

    private func actionGuard(_ body: TLAExpressionSource, by defined: TLASpelling?) throws -> TLAExpressionSource {
        guard let defined else { return body }
        return try TLAExpressionSource.assembled(defined).ifThen(body, otherwise: .literal(.bool(false)))
    }

    func choiceFailure(_ action: IRAction) throws -> TLASpelling? {
        try failurePredicate(action, choicesOnly: true, sharing: nil)
    }

    func anyFailurePredicate(_ action: IRAction, sharing scope: CandidateFailureScope? = nil) throws -> TLASpelling? {
        try failurePredicate(action, choicesOnly: false, sharing: scope)
    }

    /// Keep pending action contexts off the call stack while an operand is rendered.
    /// Both queries follow the same reachability rules, but an earlier non-choice
    /// failure also suppresses a later choice failure in a disjunction.
    private func failurePredicate(
        _ root: IRAction, choicesOnly: Bool, sharing scope: CandidateFailureScope?
    ) throws -> TLASpelling? {
        typealias Selection = (predicate: TLASpelling, defined: TLASpelling?)
        enum Task {
            case visit(IRAction)
            case bind(BinderID, IRExpr)
            case exists(BinderID, IRExpr, IRAction, TLASpelling?)
            case guardBody(Selection, TLASpelling?)
            case branches(Selection, TLASpelling?)
            case conjunction(IRAction)
            case alternatives
            case choices(TLASpelling?)
        }
        func expression(_ value: IRExpr) throws -> TLASpelling? {
            try choicesOnly ? expressionChoiceFailure(value) : expressionAnyFailure(value)
        }
        func guarded(_ predicate: TLASpelling, by defined: TLASpelling?) -> TLASpelling {
            defined.map { "(IF \($0) THEN \(predicate) ELSE FALSE)" } ?? predicate
        }
        var pending: [Task] = [.visit(root)]
        var results: [TLASpelling?] = []
        while let task = pending.popLast() {
            switch task {
            case .visit(let node):
                switch node {
                case .assign(let variable, let value):
                    if !choicesOnly, let fold = try directFoldOutcome(value, consumer: "assign\(variable.ordinal)") {
                        results.append(fold.onSuccess("FALSE", otherwise: "TRUE"))
                    } else {
                        results.append(try expression(value))
                    }
                case .unchanged:
                    results.append(nil)
                case .guard_(let condition):
                    results.append(try expression(condition))
                case .existsAction(let binder, let domain, let body):
                    pending.append(.exists(binder, domain, body, try expression(domain)))
                    pending.append(.visit(body))
                case .define(let definition, let value, let body):
                    pending.append(.bind(definition.binder, value))
                    pending.append(.visit(body))
                case .and(.guard_(let observation), let body)
                    where observation.booleanConstant == true && observation.authoredArmOffset != nil:
                    pending.append(.visit(body))
                case .and(.guard_(let condition), let body):
                    let failure = try expression(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(failure)
                        continue
                    }
                    pending.append(.guardBody(selection, failure))
                    pending.append(.visit(body))
                case .and(let lhs, let rhs):
                    pending.append(.conjunction(lhs))
                    pending.append(.visit(rhs))
                    pending.append(.visit(lhs))
                case .or(let lhs, let rhs):
                    if choicesOnly {
                        pending.append(.choices(try anyFailurePredicate(lhs)))
                        pending.append(.visit(lhs))
                        pending.append(.visit(rhs))
                    } else {
                        pending.append(.alternatives)
                        pending.append(.visit(rhs))
                        pending.append(.visit(lhs))
                    }
                case .ifElse(let condition, let yes, let no):
                    let failure = try expression(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(failure)
                        continue
                    }
                    pending.append(.branches(selection, failure))
                    pending.append(.visit(no))
                    pending.append(.visit(yes))
                }
            case .bind(let binder, let value):
                let body = results.removeLast()
                if let fold = try directFoldOutcome(value, consumer: "define\(binder.ordinal)") {
                    let bound = try body.map { (body: TLASpelling) -> TLASpelling in "(LET \(try binderName(binder)) == \(fold.value) IN \(body))" }
                    if choicesOnly {
                        results.append(bound.map { fold.onSuccess($0) })
                    } else {
                        results.append(fold.onSuccess(bound ?? "FALSE", otherwise: "TRUE"))
                    }
                    continue
                }
                let failure = try expression(value)
                guard let body else {
                    results.append(failure)
                    continue
                }
                let defined = try evaluationDefined(value)
                guard repeatable(value) || defined != nil else {
                    results.append(failure)
                    continue
                }
                let bound: TLASpelling = "(LET \(try binderName(binder)) == \(try state(value)) IN \(body))"
                results.append(disjunction(failure, guarded(bound, by: defined)))
            case .exists(let binder, let domain, let body, let failure):
                guard let child = results.removeLast() else {
                    results.append(failure)
                    continue
                }
                let selected: TLASpelling
                if choicesOnly {
                    selected = try firstFailingCandidate(binder, domain: domain, anyFailure: anyFailurePredicate(body),
                        selected: child, otherwise: "FALSE")
                } else {
                    let predicate = try scope?.reference(child, choice: binder) ?? child
                    selected = "(\\E \(try binderName(binder)) \\in \(try state(domain)): \(predicate))"
                }
                results.append(try disjunction(failure, guarded(selected, by: evaluationDefined(domain))))
            case .guardBody(let selection, let failure):
                guard let body = results.removeLast() else {
                    results.append(failure)
                    continue
                }
                let selected: TLASpelling = choicesOnly
                    ? "((\(selection.predicate)) = TRUE /\\ \(body))"
                    : "(IF \(selection.predicate) THEN \(body) ELSE FALSE)"
                results.append(disjunction(failure, guarded(selected, by: selection.defined)))
            case .branches(let selection, let failure):
                let no = results.removeLast()
                let yes = results.removeLast()
                guard yes != nil || no != nil else {
                    results.append(failure)
                    continue
                }
                let branch: TLASpelling = "(IF \(selection.predicate) THEN \(yes ?? "FALSE") ELSE \(no ?? "FALSE"))"
                results.append(disjunction(failure, guarded(branch, by: selection.defined)))
            case .conjunction(let lhs):
                guard let right = results.removeLast() else { continue }
                let left = results.removeLast()
                results.append(try disjunction(left, "((ENABLED (\(self.action(lhs)))) /\\ \(right))"))
            case .alternatives:
                guard let right = results.removeLast() else { continue }
                let left = results.removeLast()
                results.append(left.map { "(IF \($0) THEN TRUE ELSE \(right))" } ?? right)
            case .choices(let earlier):
                let left = results.removeLast()
                let right = results.removeLast()
                if let right {
                    results.append(disjunction(left, earlier.map { "(IF \($0) THEN FALSE ELSE \(right))" } ?? right))
                } else {
                    results.append(left)
                }
            }
        }
        return results.removeLast()
    }

    /// The terminal frame can copy this binding but cannot introduce another checked call.
    private func checkedBinding(
        _ binder: BinderID, _ value: IRExpr, _ body: IRAction
    ) throws -> CheckedCallOutcome? {
        guard body.hasOnlyTotalFrameOperations(reading: binder) else { return nil }
        return try checkedCallOutcome(value)
    }

    /// One checked assignment and a total frame have exactly one reaching expression outcome.
    func choiceIsOrderedByCheckedCall(_ action: IRAction) throws -> Bool {
        switch action {
        case .assign(_, let value):
            return try checkedCallOutcome(value) != nil
        case .define(let definition, let value, let body):
            return try checkedBinding(definition.binder, value, body) != nil
        case .and(let lhs, let rhs):
            if lhs.hasOnlyTotalFrameOperations() { return try choiceIsOrderedByCheckedCall(rhs) }
            if rhs.hasOnlyTotalFrameOperations() { return try choiceIsOrderedByCheckedCall(lhs) }
            return false
        default:
            return false
        }
    }

    private func expressionChoiceFailure(_ value: IRExpr) throws -> TLASpelling? {
        if let sites = try orderedFallibleSites(value) { return choiceFailure(in: sites) }
        return try choiceDefined(value).map { "~(\($0))" }
    }

    private func choiceFailure(in sites: [OrderedEvaluationSite]) -> TLASpelling? {
        // On the first failed guard the choice verdict is known; later guards stay unevaluated.
        var result: TLASpelling?
        for site in sites.reversed() {
            if case .choice(let guard_) = site {
                result = result.map { "(IF \(guard_) THEN \($0) ELSE TRUE)" } ?? "~(\(guard_))"
            } else if let later = result {
                result = "(IF \(site.guard_) THEN \(later) ELSE FALSE)"
            }
        }
        return result
    }

    func evaluationFailures(
        _ action: IRAction, ordinal: Int, sharing scope: CandidateFailureScope? = nil
    ) throws -> RenderedActionFailures {
        typealias Failures = RenderedActionFailures
        typealias Sites = Failures.Sites
        typealias Selection = (predicate: TLASpelling, defined: TLASpelling?)

        struct ReachedWrite {
            let binder: BinderID
            let target: VariableID
            let name: String
            let arm: Int?

            var record: TLASpelling {
                "[binding |-> \(binder.ordinal), target |-> \(target.ordinal), value |-> \(name)]"
            }
        }

        enum Task {
            case visit(IRAction, CandidateFailureScope?)
            case exists(BinderID, IRExpr, IRAction, Sites, CandidateFailureScope?)
            case bind(FailureDefinition, endsWrite: Bool)
            case branches(Selection, Sites)
            case guardBody(Selection, Sites)
            case conjunction(IRAction)
            case nextAlternative(IRAction, IRAction, CandidateFailureScope?)
            case alternatives(TLASpelling?)
        }

        let source = "<<\(layout.variables.map(\.formalName).joined(separator: ", "))>>"

        func combinedHistory(_ first: TLASpelling?, _ second: TLASpelling?) -> TLASpelling? {
            guard let first else { return second }
            guard let second else { return first }
            return first + " \\o " + second
        }

        func writeFailures(_ definition: FailureDefinition, at write: ReachedWrite, after prefix: [ReachedWrite]) -> Failures {
            guard !definition.failures.isEmpty || definition.choiceFailure != nil else { return .init(sites: []) }
            let branch = write.arm.map(String.init) ?? "<<>>"
            let records: TLASpelling = "<<\(prefix.map(\.record).spelling(separator: ", "))>>"
            let values = TLASpelling(text: "<<\(prefix.map(\.name).joined(separator: ", "))>>")
            func row(_ payload: TLASpelling, when predicate: TLASpelling) -> TLASpelling {
                let occurrence: TLASpelling = "[source |-> \(source), action |-> \(ordinal), branch |-> \(branch), "
                    + "site |-> \(write.binder.ordinal), target |-> \(write.target.ordinal), payload |-> \(payload), "
                    + "before |-> \(records)]"
                return "(IF \(predicate) THEN <<\(occurrence)>> ELSE <<>>)"
            }
            var rows: [TLASpelling] = []
            let sites = definition.failures.map { failure in
                var observed = failure
                let payload: TLASpelling
                switch failure.payload {
                case .divisionByZero:
                    payload = "<<\"divisionByZero\">>"
                case .negativeModuloDivisor(let divisor):
                    payload = "<<\"negativeModuloDivisor\", \(divisor)>>"
                case .overflow(let operation, let operands, _):
                    observed.payload = .overflow(operation: operation, operands: operands, before: values)
                    payload = "<<\"integerOverflow\", \"\(operation.rawValue)\", \(operands)>>"
                case .noMatchingCase:
                    payload = "<<\"noMatchingCase\">>"
                case .functionArgumentOutsideDomain:
                    payload = "<<\"functionArgumentOutsideDomain\">>"
                case .sequenceIndexOutOfBounds(let operands):
                    payload = "<<\"sequenceIndexOutOfBounds\", \(operands)>>"
                case .emptySequence:
                    payload = "<<\"emptySequence\">>"
                }
                rows.append(row(payload, when: failure.predicate))
                return observed
            }
            if let choiceFailure = definition.choiceFailure {
                rows.append(row("<<\"noSatisfyingChoice\">>", when: choiceFailure))
            }
            return .init(sites: sites, history: rows.isEmpty ? nil : rows.spelling(separator: " \\o "))
        }

        func quantified(_ binder: BinderID, _ domain: IRExpr, _ body: IRAction,
                        _ domainFailures: Sites, _ bodyFailures: Failures, scope: CandidateFailureScope?) throws -> Failures {
            guard !bodyFailures.sites.isEmpty || bodyFailures.history != nil else { return .init(sites: domainFailures) }
            let defined = try evaluationDefined(domain)
            let uses = bodyFailures.sites.reduce(0) { $0 + $1.payload.diagnosticUses }
            let allFailures = try anyFailurePredicate(body, sharing: scope).map {
                try scope?.reference($0, choice: binder, uses: uses) ?? $0
            }
            let candidates = try failingCandidates(binder, domain: domain, anyFailure: allFailures)
            let sites = try bodyFailures.sites.enumerated().map { index, failure in
                let uses = failure.payload.diagnosticUses
                let site = try scope?.reference(failure.predicate, choice: binder, site: index, uses: uses) ?? failure.predicate
                let predicate = candidates.first(site, otherwise: "FALSE")
                let payload = failure.payload.mapEvidence(operands: {
                    candidates.first("(IF \(site) THEN {\($0)} ELSE {})", otherwise: "{}")
                }, prefix: {
                    candidates.first($0, otherwise: "<<>>")
                })
                return RenderedEvaluationFailure(
                    predicate: defined.map { "(IF \($0) THEN \(predicate) ELSE FALSE)" } ?? predicate, payload: payload)
            }
            let history = bodyFailures.history.map { child in
                let ordered = candidates.collecting(child)
                return defined.map { "(IF \($0) THEN \(ordered) ELSE <<>>)" } ?? ordered
            }
            return .init(sites: domainFailures + sites, history: history)
        }

        func definition(_ binding: IRDefinition, _ value: IRExpr) throws -> FailureDefinition {
            let binder = binding.binder
            let name = try binderName(binder)
            if let fold = try directFoldOutcome(value, consumer: "define\(binder.ordinal)") {
                // A direct checked fold has no choice sites.
                return .init(name: name, value: value, defined: nil, fold: fold,
                             failures: foldEvaluationFailures(fold), choiceFailure: nil)
            }
            let isWrite = binding.target != nil
            if let sites = try orderedFallibleSites(value) {
                return .init(name: name, value: value, defined: evaluationDefined(by: sites), fold: nil,
                             failures: renderEvaluationFailures(sites),
                             choiceFailure: isWrite ? choiceFailure(in: sites) : nil)
            }
            let choice = try choiceDefined(value)
            let arithmetic = try arithmeticSites(value)
            return .init(name: name, value: value, defined: choice ?? arithmeticDefined(by: arithmetic), fold: nil,
                         failures: renderEvaluationFailures(arithmetic),
                         choiceFailure: isWrite ? choice.map { "~(\($0))" } : nil)
        }

        func binding(_ definition: FailureDefinition, write: ReachedWrite?, before failures: Failures,
                     prefix: [ReachedWrite]) throws -> Failures {
            var observed = write.map { writeFailures(definition, at: $0, after: prefix) }
                ?? .init(sites: definition.failures)
            let fold = definition.fold
            let defined = definition.defined
            guard fold != nil || repeatable(definition.value) || defined != nil else { return observed }
            let renderedValue = try fold?.value ?? TLASpelling(stateSource(definition.value))
            func bind(_ body: TLASpelling) -> TLASpelling { "(LET \(definition.name) == \(renderedValue) IN \(body))" }
            func onSuccessfulBinding(_ body: TLASpelling, otherwise: TLASpelling) -> TLASpelling {
                let bound = bind(body)
                return fold?.onSuccess(bound, otherwise: otherwise) ?? defined.map {
                    "(IF \($0) THEN \(bound) ELSE \(otherwise))"
                } ?? bound
            }
            observed.sites += failures.sites.map { failure in
                let payload = failure.payload.mapEvidence(operands: {
                    fold?.onSuccess(bind($0), otherwise: "<<>>") ?? bind($0)
                }, prefix: {
                    onSuccessfulBinding($0, otherwise: "<<>>")
                })
                return .init(predicate: onSuccessfulBinding(failure.predicate, otherwise: "FALSE"), payload: payload)
            }
            let continuation = failures.history.map { onSuccessfulBinding($0, otherwise: "<<>>") }
            observed.history = combinedHistory(observed.history, continuation)
            return observed
        }

        func selected(_ result: Sites, by selection: Selection, whenTrue: Bool) -> Sites {
            result.map {
                $0.withPredicate { site in
                    let predicate: TLASpelling = whenTrue
                        ? "(IF \(selection.predicate) THEN \(site) ELSE FALSE)"
                        : "(IF \(selection.predicate) THEN FALSE ELSE \(site))"
                    return selection.defined.map { (defined: TLASpelling) -> TLASpelling in
                        "(IF \(defined) THEN \(predicate) ELSE FALSE)"
                    } ?? predicate
                }
            }
        }

        func selectedHistory(_ yes: TLASpelling?, _ no: TLASpelling?, by selection: Selection) -> TLASpelling? {
            guard yes != nil || no != nil else { return nil }
            let selected: TLASpelling = "(IF \(selection.predicate) THEN \(yes ?? "<<>>") ELSE \(no ?? "<<>>"))"
            return selection.defined.map { "(IF \($0) THEN \(selected) ELSE <<>>)" } ?? selected
        }

        // Both failure views consume child results in authored order. Only the diagnostic view
        // selects the first failure across alternatives.
        var pending: [Task] = [.visit(action, scope)]
        var results: [Failures] = []
        // A definition owns one entry while its continuation is visited. Each sibling starts
        // with the enclosing prefix, and a failing definition excludes its own entry.
        var writes: [ReachedWrite] = []
        while let task = pending.popLast() {
            switch task {
            case .visit(let node, let scope):
                switch node {
                case .assign(let variable, let value):
                    if let fold = try directFoldOutcome(value, consumer: "assign\(variable.ordinal)") {
                        results.append(.init(sites: foldEvaluationFailures(fold)))
                    } else {
                        results.append(try .init(sites: expressionEvaluationFailures(value)))
                    }
                case .unchanged:
                    results.append(.init(sites: []))
                case .guard_(let condition):
                    results.append(try .init(sites: expressionEvaluationFailures(condition)))
                case .existsAction(let binder, let domain, let body):
                    pending.append(try .exists(binder, domain, body, expressionEvaluationFailures(domain), scope))
                    pending.append(.visit(body, scope))
                case .define(let binding, let value, let body):
                    let row = try definition(binding, value)
                    if let target = binding.target {
                        writes.append(.init(binder: binding.binder, target: target, name: row.name, arm: binding.failureArm))
                    }
                    // Validate the entire suffix, but do not outline unreachable callers.
                    let suffix = row.fold == nil && row.defined == nil && !repeatable(value) ? nil : scope
                    pending.append(.bind(row, endsWrite: binding.target != nil))
                    pending.append(.visit(body, suffix))
                case .ifElse(let condition, let yes, let no):
                    let failures = try expressionEvaluationFailures(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(.init(sites: failures))
                        continue
                    }
                    pending.append(.branches(selection, failures))
                    pending.append(.visit(no, scope))
                    pending.append(.visit(yes, scope))
                case .and(.guard_(let observation), let body)
                    where observation.booleanConstant == true && observation.authoredArmOffset != nil:
                    pending.append(.visit(body, scope))
                case .and(.guard_(let condition), let body):
                    let failures = try expressionEvaluationFailures(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(.init(sites: failures))
                        continue
                    }
                    pending.append(.guardBody(selection, failures))
                    pending.append(.visit(body, scope))
                case .and(let lhs, let rhs):
                    pending.append(.conjunction(lhs))
                    pending.append(.visit(rhs, scope))
                    pending.append(.visit(lhs, scope))
                case .or(let lhs, let rhs):
                    pending.append(.nextAlternative(lhs, rhs, scope))
                    pending.append(.visit(lhs, scope))
                }
            case .exists(let binder, let domain, let body, let failures, let scope):
                let child = results.removeLast()
                results.append(try quantified(binder, domain, body, failures, child, scope: scope))
            case .bind(let row, let endsWrite):
                let body = results.removeLast()
                let write = endsWrite ? writes.removeLast() : nil
                results.append(try binding(row, write: write, before: body, prefix: writes))
            case .branches(let selection, let failures):
                let no = results.removeLast()
                let yes = results.removeLast()
                results.append(.init(
                    sites: failures + selected(yes.sites, by: selection, whenTrue: true)
                        + selected(no.sites, by: selection, whenTrue: false),
                    history: selectedHistory(yes.history, no.history, by: selection)))
            case .guardBody(let selection, let failures):
                let body = results.removeLast()
                let sites = body.sites.map {
                    $0.withPredicate { site in
                        let predicate: TLASpelling = "((\(selection.predicate)) = TRUE /\\ \(site))"
                        return selection.defined.map { (defined: TLASpelling) -> TLASpelling in
                            "(IF \(defined) THEN \(predicate) ELSE FALSE)"
                        } ?? predicate
                    }
                }
                results.append(.init(sites: failures + sites, history: selectedHistory(body.history, nil, by: selection)))
            case .conjunction(let lhs):
                let right = results.removeLast()
                guard !right.sites.isEmpty || right.history != nil else { continue }
                let left = results.removeLast()
                let reachedRight: TLASpelling = "(ENABLED (\(try self.action(lhs))))"
                let sites = right.sites.map {
                    $0.withPredicate { "(\(reachedRight) /\\ \($0))" }
                }
                let history = right.history.map { (child: TLASpelling) -> TLASpelling in "(IF \(reachedRight) THEN \(child) ELSE <<>>)" }
                results.append(.init(sites: left.sites + sites, history: combinedHistory(left.history, history)))
            case .nextAlternative(let lhs, let rhs, let scope):
                pending.append(.alternatives(try anyFailurePredicate(lhs, sharing: scope)))
                pending.append(.visit(rhs, scope))
            case .alternatives(let earlier):
                let right = results.removeLast()
                let left = results.removeLast()
                let sites = right.sites.map {
                    $0.withPredicate { site in earlier.map { "(IF \($0) THEN FALSE ELSE \(site))" } ?? site }
                }
                results.append(.init(sites: left.sites + sites, history: combinedHistory(left.history, right.history)))
            }
        }
        return results.removeLast()
    }

    private func expressionAnyFailure(_ value: IRExpr) throws -> TLASpelling? {
        if let defined = try evaluationDefined(value), defined != "TRUE" { return "~(\(defined))" }
        let predicates = try expressionEvaluationFailures(value).map(\.predicate)
            + (try expressionChoiceFailure(value).map { [$0] } ?? [])
        guard !predicates.isEmpty else { return nil }
        return predicates.count == 1 ? predicates[0] : "(\(predicates.spelling(separator: " \\/ ")))"
    }

    private func disjunction(_ first: TLASpelling?, _ second: TLASpelling) -> TLASpelling {
        first.map { "(\($0) \\/ \(second))" } ?? second
    }

    private var stringOrderName: String {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(actions.map(\.renderedName))
            .union(moduleNames.values)
        var name = "__SwiftTLAStringLE"
        while occupied.contains(where: { $0.hasPrefix(name) }) { name += "_" }
        return name
    }

    /// The names in the module's FoldRight definition, each one that the module does not declare.
    private var foldRightNames: [String: String] {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(actions.map(\.renderedName))
            .union(moduleNames.values)
        var names: [String: String] = [:]
        for name in ["FoldRight", "op", "seq", "base", "iter", "s", "x", "m", "n"] {
            var candidate = name
            while occupied.contains(candidate) { candidate += "_" }
            names[name] = candidate
        }
        return names
    }

    /// Makes the module define FoldRight for an expression that is rendered into it afterwards.
    func declareFoldRight() { finiteCandidateCache.usesFoldRight = true }

    /// CommunityModules' `FoldRight` (SequencesExt.tla), with its `MapThenFoldSet` and `Min` calls written out.
    /// The module carries the text itself: TLC replaces operators of a module named SequencesExt or Folds by
    /// Java code when the CommunityModules jar is on its class path (see `communityModuleNamesWithOverrides`).
    /// The definition is local, so a module that extends or instantiates this one does not see the name.
    func foldRightDefinition() -> String? {
        guard finiteCandidateCache.usesFoldRight else { return nil }
        let names = foldRightNames
        let fold = names["FoldRight"]!, op = names["op"]!, seq = names["seq"]!, base = names["base"]!
        let iter = names["iter"]!, s = names["s"]!, x = names["x"]!, m = names["m"]!, n = names["n"]!
        return """
        LOCAL \(fold)(\(op)(_, _), \(seq), \(base)) ==
            LET RECURSIVE \(iter)(_)
                \(iter)(\(s)) == IF \(s) = {} THEN \(base)
                           ELSE LET \(x) == CHOOSE \(m) \\in \(s) : \\A \(n) \\in \(s) : \(m) <= \(n)
                                IN \(op)(\(seq)[\(x)], \(iter)(\(s) \\ {\(x)}))
            IN \(iter)(DOMAIN \(seq))
        """
    }

    func stringOrderDefinitions() -> [String] {
        guard finiteCandidateCache.usesStringOrder else { return [] }
        let compare = stringOrderName
        let math = compare + "Nat"
        let a = compare + "A", b = compare + "B"
        let ascii = compare + "ASCII", hex = compare + "Hex"
        let rank = compare + "Rank", byte = compare + "Byte", key = compare + "Key"
        let text = compare + "Text", char = compare + "Char", alphabet = compare + "Alphabet"
        let start = compare + "Start", index = compare + "Index"
        let left = compare + "Left", right = compare + "Right", limit = compare + "Limit"
        let diff = compare + "Diff", first = compare + "First", other = compare + "Other"
        let printable = String(decoding: (32...126).map(UInt8.init), as: UTF8.self)
        let prefix = FormalStringEncoding.prefix
        let width = prefix.utf8.count
        // The pinned Sequences overrides give character indices for the ASCII encoding.
        return [TLAModuleSource.localInstance(math, of: "Naturals"), """
        LOCAL \(compare)(\(a), \(b)) ==
            LET \(ascii) == \(TLAValue.string(printable))
                \(hex) == "0123456789ABCDEF"
                \(rank)(\(char), \(alphabet)) ==
                    CHOOSE \(index) \\in \(math)!..(1, Len(\(alphabet))) :
                        SubSeq(\(alphabet), \(index), \(index)) = \(char)
                \(byte)(\(char)) ==
                    CASE \(char) = \(TLAValue.string("\t")) -> 9
                      [] \(char) = \(TLAValue.string("\n")) -> 10
                      [] \(char) = \(TLAValue.string("\u{c}")) -> 12
                      [] \(char) = \(TLAValue.string("\r")) -> 13
                      [] OTHER -> \(math)!+(31, \(rank)(\(char), \(ascii)))
                \(key)(\(text)) ==
                    IF IF \(math)!<=(\(width), Len(\(text))) THEN SubSeq(\(text), 1, \(width)) = "\(prefix)" ELSE FALSE
                    THEN [\(index) \\in \(math)!..(1, \(math)!\\div(\(math)!-(Len(\(text)), \(width)), 2)) |->
                          LET \(start) == \(math)!+(\(width - 1), \(math)!*(2, \(index)))
                          IN \(math)!-(\(math)!+(\(math)!*(16, \(rank)(SubSeq(\(text), \(start), \(start)), \(hex))),
                               \(rank)(SubSeq(\(text), \(math)!+(\(start), 1), \(math)!+(\(start), 1)), \(hex))), 17)]
                    ELSE [\(index) \\in \(math)!..(1, Len(\(text))) |-> \(byte)(SubSeq(\(text), \(index), \(index)))]
                \(left) == \(key)(\(a))
                \(right) == \(key)(\(b))
                \(limit) == IF \(math)!<=(Len(\(left)), Len(\(right))) THEN Len(\(left)) ELSE Len(\(right))
                \(diff) == {\(index) \\in \(math)!..(1, \(limit)) : \(left)[\(index)] # \(right)[\(index)]}
            IN IF \(diff) = {}
               THEN \(math)!<=(Len(\(left)), Len(\(right)))
               ELSE LET \(first) == CHOOSE \(index) \\in \(diff) :
                            \\A \(other) \\in \(diff) : \(math)!<=(\(index), \(other))
                    IN \(math)!<(\(left)[\(first)], \(right)[\(first)])
        """]
    }

    private func canonicalLeastPredicate(_ type: CompiledValueType, _ member: String, _ other: String,
                                         dynamicStrings: Bool = false) throws -> String? {
        switch type {
        case .int: return "\(member) <= \(other)"
        case .bool: return "(\(member) = FALSE \\/ \(other) = TRUE)"
        case .string where dynamicStrings:
            finiteCandidateCache.usesStringOrder = true
            return "\(stringOrderName)(\(member), \(other))"
        case .tuple(let fields):
            return try lexicographicLeast(fields.enumerated().map { ("[\($0.offset + 1)]", $0.element) }, member, other, dynamicStrings: dynamicStrings)
        case .record(let fields), .nominalRecord(_, let fields):
            let keys = fields.sorted { FormalStringIdentity.less($0.name, $1.name) }
            return try lexicographicLeast(keys.map { ("[\(TLAValue.string($0.name))]", $0.type) }, member, other, dynamicStrings: dynamicStrings)
        case .oneOf(let a, let b):
            // Distinct first keys order unlike records before any field value can break the tie.
            guard let aKey = a.recordFields?.map(\.name).min(by: FormalStringIdentity.less),
                  let bKey = b.recordFields?.map(\.name).min(by: FormalStringIdentity.less),
                  !FormalStringIdentity.equal(aKey, bKey) else { return nil }
            let (early, late, key) = FormalStringIdentity.less(aKey, bKey) ? (a, b, aKey) : (b, a, bKey)
            guard let earlyOrder = try canonicalLeastPredicate(early, member, other, dynamicStrings: dynamicStrings),
                  let lateOrder = try canonicalLeastPredicate(late, member, other, dynamicStrings: dynamicStrings) else { return nil }
            let leftIsEarly = "\(TLAValue.string(key)) \\in DOMAIN \(member)"
            let rightIsEarly = "\(TLAValue.string(key)) \\in DOMAIN \(other)"
            return "(IF \(leftIsEarly) THEN (IF \(rightIsEarly) THEN \(earlyOrder) ELSE TRUE) "
                + "ELSE (IF \(rightIsEarly) THEN FALSE ELSE \(lateOrder)))"
        default:
            guard let members = choiceMembers(type), !members.isEmpty,
                  members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
            return try rankedLeastPredicate(members.sorted(), member, other)
        }
    }

    private func sequenceLeast(_ member: String, _ other: String, integerElements: Bool,
                               index: String, prefix: String) -> String {
        let equalPrefix = "(\\A \(prefix) \\in 1..(\(index) - 1) : \(member)[\(prefix)] = \(other)[\(prefix)])"
        let less = integerElements
            ? "\(member)[\(index)] < \(other)[\(index)]"
            : "(\(member)[\(index)] = FALSE /\\ \(other)[\(index)] = TRUE)"
        let firstDifference = "(\\E \(index) \\in 1..Len(\(member)) : IF \(index) <= Len(\(other)) THEN (\(equalPrefix) /\\ \(less)) ELSE FALSE)"
        let properPrefix = "(IF Len(\(member)) < Len(\(other)) THEN (\\A \(prefix) \\in 1..Len(\(member)) : \(member)[\(prefix)] = \(other)[\(prefix)]) ELSE FALSE)"
        return "(\(member) = \(other) \\/ \(firstDifference) \\/ \(properPrefix))"
    }

    private func lexicographicLeast(_ fields: [(String, CompiledValueType)], _ member: String, _ other: String,
                                    dynamicStrings: Bool) throws -> String? {
        var suffix = "TRUE"
        for (access, type) in fields.reversed() {
            let left = member + access
            let right = other + access
            guard let order = try canonicalLeastPredicate(type, left, right, dynamicStrings: dynamicStrings) else { return nil }
            suffix = suffix == "TRUE" ? order : "(IF \(left) = \(right) THEN \(suffix) ELSE \(order))"
        }
        return suffix
    }

    private func rankedLeastPredicate(_ members: [CompiledValue], _ member: String, _ other: String) throws -> String {
        func rank(_ value: String) throws -> String {
            let cases = try members.enumerated().map { index, member in
                "\(value) = \(try literal(member)) -> \(index)"
            }.joined(separator: " [] ")
            return "(CASE \(cases))"
        }
        return try "\(rank(member)) <= \(rank(other))"
    }

    private struct FailingCandidates {
        let binding: String
        let set: String
        let members: TLASpelling
        let least: TLASpelling
        let history: String

        func first(_ selected: TLASpelling, otherwise: TLASpelling) -> TLASpelling {
            let scope: TLASpelling = "(LET \(set) == \(members) IN (IF \(set) = {} THEN \(otherwise) ELSE "
            return scope + "(LET \(binding) == \(least) IN \(selected))))"
        }

        func collecting(_ body: TLASpelling) -> TLASpelling {
            let definition: TLASpelling = "(LET RECURSIVE \(history)(_) \(history)(\(set)) == (IF \(set) = {} THEN <<>> ELSE "
            return definition + "(LET \(binding) == \(least) IN \(body) \\o \(history)(\(set) \\ {\(binding)}))) "
                + "IN \(history)(\(members)))"
        }
    }

    private func failingCandidates(
        _ binder: BinderID, domain: IRExpr, anyFailure: TLASpelling?
    ) throws -> FailingCandidates {
        guard let failure = anyFailure else {
            throw CompilationDiagnostic(code: .unsupportedCanonicalCandidateOrder, stage: .rendering,
                path: "actions.with[\(binder.ordinal)].domain",
                expected: "an aggregate branch-failure predicate",
                actual: "the branch has no aggregate failure predicate",
                nextSafeAction: "Report the missing compiled failure predicate for this choice branch.")
        }
        var occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(actions.map(\.renderedName))
        func fresh(_ stem: String) -> String {
            var name = "__SwiftTLA\(stem)\(binder.ordinal)"
            while !occupied.insert(name).inserted { name += "_" }
            return name
        }
        let bound = try binderName(binder)
        let failed = fresh("FailedCandidates")
        let first = fresh("FirstFailingCandidate")
        let earlier = fresh("EarlierCandidate")
        let ordered: TLASpelling
        if case .set(let memberType) = domain.resultType,
           let typedOrder = try canonicalLeastPredicate(memberType, first, earlier) {
            ordered = TLASpelling(text: typedOrder)
        } else if let members = closedChoiceMembers(domain) ?? parameterChoiceMembers(domain) ?? valueOnlyChoiceMembers(domain) {
            ordered = TLASpelling(text: try rankedLeastPredicate(members, first, earlier))
        } else if case .set(let memberType) = domain.resultType,
                  let dynamicOrder = try canonicalLeastPredicate(memberType, first, earlier, dynamicStrings: true) {
            ordered = TLASpelling(text: dynamicOrder)
        } else if case .set(let type) = domain.resultType, type == .array(.int) || type == .array(.bool) {
            ordered = TLASpelling(text: sequenceLeast(first, earlier, integerElements: type == .array(.int),
                                    index: fresh("ChoiceIndex"), prefix: fresh("ChoicePrefix")))
        } else {
            throw CompilationDiagnostic(code: .unsupportedCanonicalCandidateOrder, stage: .rendering,
                path: "actions.with[\(binder.ordinal)].domain",
                expected: "a canonical order for every candidate in the domain",
                actual: "the state-dependent domain for \(bound) has type \(domain.resultType.swiftType) and no renderable total order",
                nextSafeAction: "Use oneOf with an Int, Bool, finite enum, or finite configuration domain when the following statements can fail.")
        }
        let least: TLASpelling = "(CHOOSE \(first) \\in \(failed): \\A \(earlier) \\in \(failed): \(ordered))"
        return try FailingCandidates(binding: bound, set: failed,
            members: "{\(bound) \\in \(stateSource(domain)): \(failure)}", least: least,
            history: fresh("CandidateFailureHistory"))
    }

    private func firstFailingCandidate(
        _ binder: BinderID, domain: IRExpr, anyFailure: TLASpelling?, selected: TLASpelling, otherwise: TLASpelling
    ) throws -> TLASpelling {
        try failingCandidates(binder, domain: domain, anyFailure: anyFailure).first(selected, otherwise: otherwise)
    }

    private func selectedCondition(_ condition: IRExpr) throws -> (predicate: TLASpelling, defined: TLASpelling?)? {
        let defined = try evaluationDefined(condition)
        guard arithmeticTreeIsRepeatable(condition) || defined != nil else { return nil }
        return (TLASpelling(try stateSource(condition)), defined)
    }

    private func checkedShapePredicate(_ shape: FormalValueShape, value: String,
                                       sourceType: CompiledValueType, recordInput: CompiledValueType? = nil) throws -> String {
        func predicate(_ operand: String) throws -> String {
            try shape.predicate(for: operand, sourceType: sourceType, recordInput: recordInput,
                namedMembers: { enums.domains[$0]?.sorted() }, renderFinite: literal)
        }
        if let shapeOperators, case .record(let fields) = shape, fields.count > 1,
           fields.allSatisfy({ field in !field.name.isEmpty && field.name.utf8.allSatisfy {
               (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
           } }) {
            let body = try predicate(shapeOperators.parameter)
            // A single record-set membership is already the compact TLA spelling.
            if body.hasPrefix("(DOMAIN "), body.contains("\(shapeOperators.parameter)[") {
                let words = fields.map { field in
                    field.name.prefix(1).uppercased() + field.name.dropFirst()
                }
                return shapeOperators.reference(named: "Has" + words.joined(separator: "And"), predicate: body, operand: value)
            }
        }
        return try predicate(value)
    }

    /// Share the shape test on a direct state read. A substituted operand can carry earlier writes or effects.
    private func sequenceCheck(_ shape: FormalValueShape, input: IRExpr,
                               stateNames: [VariableID: String]) throws -> String? {
        guard shape.checksSequenceElements(of: input.resultType), case .stateVariable(let id) = input.operation,
              stateNames[id] == nil, let shapeOperators else { return nil }
        let parameter = shapeOperators.parameter
        let body = try checkedShapePredicate(shape, value: parameter, sourceType: input.resultType)
        return try shapeOperators.reference(named: "IsCheckedSequence", predicate: body, operand: variableName(id))
    }

    func expressionEvaluationFailures(
        _ value: IRExpr, stateNames: [VariableID: String] = [:],
        sharePrefix: ((TLASpelling) -> TLASpelling)? = nil
    ) throws -> [RenderedEvaluationFailure] {
        let sites = try orderedFallibleSites(value, stateNames: stateNames)
            ?? arithmeticSites(value, stateNames: stateNames)
        return renderEvaluationFailures(sites, sharePrefix: sharePrefix)
    }

    private func foldEvaluationFailures(_ fold: DirectFoldOutcome) -> [RenderedEvaluationFailure] {
        let combinations = fold.combinations.enumerated().map { index, site in
            site.observingFoldCell(TLASpelling(text: fold.name), site: index + 1)
        }
        return renderEvaluationFailures(fold.inputs) + renderEvaluationFailures(combinations).map { failure in
            .init(predicate: fold.reached(failure.predicate),
                  payload: failure.payload.mapEvidence(operands: { fold.reached($0, otherwise: "<<>>") }))
        }
    }

    private func renderEvaluationFailures(_ sites: [OrderedEvaluationSite], sharePrefix: ((TLASpelling) -> TLASpelling)? = nil)
        -> [RenderedEvaluationFailure] {
        guard let lastFailure = sites.lastIndex(where: { site in
            if case .choice = site { return false }
            return true
        }) else { return [] }
        var failures: [RenderedEvaluationFailure] = []
        var preceding: [TLASpelling] = []
        for (index, site) in sites[...lastFailure].enumerated() {
            let payload: RenderedEvaluationFailure.Payload? = switch site {
            case .choice: nil
            case .noMatchingCase: .noMatchingCase
            case .arithmetic(let operation, _, let operands): .overflow(operation: operation, operands: operands)
            case .divisionByZero(_, let divisor): .divisionByZero(divisor: divisor)
            case .negativeModuloDivisor(_, let divisor): .negativeModuloDivisor(divisor: divisor)
            case .functionArgumentOutsideDomain: .functionArgumentOutsideDomain
            case .sequenceIndexOutOfBounds(_, let operands): .sequenceIndexOutOfBounds(operands: operands)
            case .emptySequence: .emptySequence
            }
            if let payload {
                failures.append(.init(predicate: preceded("~(\(site.guard_))", by: preceding), payload: payload))
            }
            if index < lastFailure {
                if lastFailure >= 2, let sharePrefix {
                    preceding = [sharePrefix(preceded(site.guard_, by: preceding))]
                } else {
                    preceding.append(site.guard_)
                }
            }
        }
        return failures
    }

    func evaluationDefined(
        _ value: IRExpr, stateNames: [VariableID: String] = [:]
    ) throws -> TLASpelling? {
        if let sites = try orderedFallibleSites(value, stateNames: stateNames) {
            return evaluationDefined(by: sites)
        }
        return try choiceDefined(value, stateNames: stateNames)
            ?? arithmeticDefined(by: arithmeticSites(value, stateNames: stateNames))
    }

    private func evaluationDefined(by sites: [OrderedEvaluationSite]) -> TLASpelling {
        preceded("TRUE", by: sites.map(\.guard_))
    }

    private func preceded(_ predicate: TLASpelling, by guards: [TLASpelling]) -> TLASpelling {
        guards.reversed().reduce(predicate) { result, guard_ in
            "(IF \(guard_) THEN \(result) ELSE FALSE)"
        }
    }

    private func checkedCallOutcome(
        _ expression: IRExpr, stateNames: [VariableID: String] = [:], forArgument: Bool = false
    ) throws -> CheckedCallOutcome? {
        let value = expression.computation
        guard configuredInt64 == nil, case .call(let id) = value.operation,
              !checkedCalls.unavailable.contains(id) else { return nil }
        // Value arguments of a Swift helper have already run when its body starts.
        // Generated captures and TLA+ value arguments retain their by-name binding.
        let eagerCount = functions[id.ordinal].eagerArgumentCount
        guard value.children.dropFirst(eagerCount).allSatisfy({ repeatable($0.computation) }) else { return nil }
        var argumentSites: [OrderedEvaluationSite] = []
        for child in value.children.prefix(eagerCount) where !repeatable(child.computation) {
            guard let evaluation = try orderedFallibleEvaluation(child, stateNames: stateNames, forArgument: true) else { return nil }
            argumentSites += evaluation.sites
        }
        let definition: CheckedCallDefinition
        if let existing = checkedCalls.definitions[id] {
            definition = existing
        } else {
            guard let candidate = try checkedCallDefinition(id) else {
                checkedCalls.unavailable.insert(id)
                return nil
            }
            definition = candidate
            checkedCalls.definitions[id] = definition
        }
        let hasFailures = !definition.sites.isEmpty || !argumentSites.isEmpty
        guard forArgument || hasFailures else { return nil }
        if hasFailures { checkedCalls.emitted.insert(id) }
        let arguments = try value.children.map { child -> TLASpelling in
            "[site |-> 0, operands |-> <<>>, value |-> \(try stateSource(child, stateNames: stateNames))]"
        } + definition.stateCaptures.map { id in
            TLASpelling(try .parsed(stateNames[id] ?? variableName(id)))
        }
        let call: TLASpelling = arguments.isEmpty
            ? TLASpelling(text: definition.name) : "\(definition.name)(\(arguments.spelling(separator: ", ")))"
        return CheckedCallOutcome(call: call, local: definition.name + "Result",
            sites: definition.sites, argumentSites: argumentSites)
    }

    private func callSyntax(_ name: String, _ arguments: [String]) -> String {
        arguments.isEmpty ? name : "\(name)(\(arguments.joined(separator: ", ")))"
    }

    /// Build a value-or-failure projection of the same resolved functions the native emitter calls.
    /// A formal operator receives an expression for each argument. Passing a cell preserves those deferred
    /// reads: IF and strict primitive operations force cells only at their original evaluation points.
    private func checkedCallDefinition(_ entry: ResolvedFunctionID) throws -> CheckedCallDefinition? {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(actions.map(\.renderedName))
            .union(functionNames.values)
        var prefix = "__SwiftTLACheckedCall"
        while occupied.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
        let name = prefix + String(entry.ordinal)
        func function(_ id: ResolvedFunctionID) -> String { name + "Fn" + String(id.ordinal) }
        var pending = [entry]
        var reached: Set<ResolvedFunctionID> = []
        var signatures: [String] = []
        var bodies: [String] = []
        var sites: [CheckedCallSite] = []
        var stateCaptures: Set<VariableID> = []
        var number = 0
        func stateParameter(_ id: VariableID) -> String { name + "State" + String(id.ordinal) }
        func local() -> String {
            defer { number += 1 }
            return name + "Cell" + String(number)
        }
        func success(_ value: String) -> String {
            "[site |-> 0, operands |-> <<>>, value |-> \(value)]"
        }
        func failed(_ site: CheckedCallSite, operands: String = "<<>>") -> String {
            sites.append(site)
            return "[site |-> \(sites.count), operands |-> \(operands)]"
        }
        func bind(_ name: String, _ cell: String, then continuation: String) -> String {
            "(LET \(name) == \(cell) IN IF \(name).site = 0 THEN \(continuation) ELSE \(name))"
        }
        func body(_ value: IRExpr, bindings: [BinderID: String]) throws -> String? {
            switch value.operation {
            case .value:
                return success(try state(value))
            case .stateVariable(let id):
                stateCaptures.insert(id)
                return success(stateParameter(id))
            case .boundValue(let id):
                return bindings[id]
            case .convert:
                return try body(value.children[0], bindings: bindings)
            case .call(let id):
                var arguments: [String] = []
                for child in value.children {
                    guard let argument = try body(child, bindings: bindings) else { return nil }
                    arguments.append(argument)
                }
                pending.append(id)
                let count = functions[id.ordinal].eagerArgumentCount
                let names = arguments.prefix(count).map { _ in local() }
                let call = callSyntax(function(id), names + arguments.dropFirst(count))
                return zip(names, arguments).reversed().reduce(call) { next, pair in
                    bind(pair.0, pair.1, then: next)
                }
            case .letValue(let id, let eager):
                guard let valueCell = try body(value.children[0], bindings: bindings) else { return nil }
                let binder = local()
                var nested = bindings
                nested[id] = binder
                guard let result = try body(value.children[1], bindings: nested) else { return nil }
                if eager { return bind(binder, valueCell, then: result) }
                return "(LET \(binder) == \(valueCell) IN \(result))"
            case .ifThenElse, .and, .or:
                guard let condition = try body(value.children[0], bindings: bindings),
                      let next = try body(value.children[1], bindings: bindings) else { return nil }
                let conditionName = local()
                let result: String
                switch value.operation {
                case .ifThenElse:
                    guard let alternative = try body(value.children[2], bindings: bindings) else { return nil }
                    result = "(IF \(conditionName).value THEN \(next) ELSE \(alternative))"
                case .and:
                    result = "(IF \(conditionName).value THEN \(next) ELSE \(success("FALSE")))"
                default:
                    result = "(IF \(conditionName).value THEN \(success("TRUE")) ELSE \(next))"
                }
                return bind(conditionName, condition, then: result)
            case .choose(let binder):
                let domain = value.children[0]
                guard let cell = try body(domain, bindings: bindings) else { return nil }
                let domainName = local()
                let candidates = local()
                let other = local()
                let member = try binderName(binder)
                guard let least = try canonicalLeastPredicate(value.resultType, member, other),
                      let predicate = try totalSelectionPredicate(value.children[1], member: binder,
                        domain: domain, value: domainName + ".value") else { return nil }
                let failure = failed(.choice)
                let choice = success("(CHOOSE \(member) \\in \(candidates) : \\A \(other) \\in \(candidates) : \(least))")
                let selected = "(LET \(candidates) == {\(member) \\in \(domainName).value : \(predicate)} "
                    + "IN IF \(candidates) = {} THEN \(failure) ELSE \(choice))"
                return bind(domainName, cell, then: selected)
            case .add, .subtract, .multiply, .negate, .swiftQuotient, .swiftRemainder, .equal, .notEqual, .lessThan, .lessOrEqual,
                 .greaterThan, .greaterOrEqual, .not, .cardinality, .setDifference, .setLiteral, .tupleLiteral:
                var children: [String] = []
                for child in value.children {
                    guard let cell = try body(child, bindings: bindings) else { return nil }
                    children.append(cell)
                }
                let names = children.map { _ in local() }
                let operands = try names.map { try TLAExpressionSource.assembled("\(raw: $0).value") }
                let isSwiftDivision = value.operation == .swiftQuotient || value.operation == .swiftRemainder
                let expression: String
                if isSwiftDivision {
                    let dividend = local(), divisor = local()
                    let computation = try swiftDivisionBody(value.operation, dividend: dividend, divisor: divisor,
                        magnitude: local(), remainder: local())
                    let withDivisor = try TLAExpressionSource.syntax(computation).binding(divisor, to: operands[1])
                    expression = try withDivisor.binding(dividend, to: operands[0]).description
                } else {
                    let syntax = try value.operation.tlaSyntax(operandCount: operands.count, binderName: binderName, recordName: local)
                    expression = syntax.map { part in
                        switch part {
                        case .text(let text): return text
                        case .operand(let index): return operands[index].description
                        }
                    }.joined()
                }
                var result = success(expression)
                if isSwiftDivision {
                    let sites = try signedDivisionSites(value.operation, dividend: operands[0], divisor: operands[1])
                    let failedSites = try sites.map { site in
                        switch site {
                        case .divisionByZero(_, let divisor): return failed(.divisionByZero, operands: divisor.text)
                        case .arithmetic(let operation, _, let operands): return failed(.arithmetic(operation), operands: operands.text)
                        default: throw CompiledValueType.diagnostic("rendering.swiftArithmetic", "expected a signed division site")
                        }
                    }
                    result = zip(sites, failedSites).reversed().reduce(result) { remainder, site in
                        "(IF \(site.0.guard_.text) THEN \(remainder) ELSE \(site.1))"
                    }
                } else if [.add, .subtract, .multiply, .negate].contains(value.operation) {
                    guard value.resultType == .int else { return nil }
                    let operation = try arithmeticSite(value.operation, operands: operands)
                    let failure = failed(.arithmetic(operation.operation), operands: operation.operands.text)
                    result = "(IF \(operation.guard_.text) THEN \(result) ELSE \(failure))"
                }
                let order = value.operation.evaluatesRightOperandFirst ? Array(children.indices.reversed()) : Array(children.indices)
                return order.reversed().reduce(result) { bind(names[$1], children[$1], then: $0) }
            default:
                return nil
            }
        }
        while let id = pending.popLast() {
            guard reached.insert(id).inserted else { continue }
            let definition = functions[id.ordinal]
            guard definition.domainGuard == nil else { return nil }
            let parameters = definition.parameters.map { _ in local() }
            let bindings = Dictionary(uniqueKeysWithValues: zip(definition.parameters.map(\.binder), parameters))
            guard let expression = try body(definition.body, bindings: bindings) else { return nil }
            signatures.append(callSyntax(function(id), parameters.map { _ in "_" }))
            bodies.append("\(callSyntax(function(id), parameters)) == \(expression)")
        }
        let arguments = functions[entry.ordinal].parameters.map { _ in local() }
        // The local functions share the state values supplied by the caller, including substituted names.
        let captured = stateCaptures.sorted { $0.ordinal < $1.ordinal }
        let parameters = arguments + captured.map(stateParameter)
        let declaration = "LOCAL \(callSyntax(name, parameters)) == (LET RECURSIVE \(signatures.joined(separator: ", "))\n    "
            + bodies.joined(separator: "\n    ") + "\n    IN \(callSyntax(function(entry), arguments)))"
        return CheckedCallDefinition(name: name, declaration: declaration, sites: sites, stateCaptures: captured)
    }

    /// A selection predicate may read its candidate, quantifier binders and the already checked domain.
    /// Only total syntax is allowed here, so set comprehension cannot reorder distinct failures.
    private func totalSelectionPredicate(
        _ root: IRExpr, member: BinderID, domain: IRExpr, value: String
    ) throws -> String? {
        var pending = [root]
        var locals: Set<BinderID> = [member]
        var reads: [(IRExpr, BinderID)] = []
        while let node = pending.popLast() {
            switch node.operation {
            case .forAll(let id), .exists(let id): locals.insert(id)
            case .boundValue(let id): reads.append((node, id))
            case .value, .convert, .ifThenElse, .and, .or, .not, .equal, .notEqual, .lessThan, .lessOrEqual,
                 .greaterThan, .greaterOrEqual, .in, .setLiteral, .setDifference, .cardinality:
                break
            default: return nil
            }
            pending += node.children
        }
        var renderer = self
        renderer.expressionOutlines = .init()
        renderer.outlineValues.removeAll()
        renderer.outlineParameters.removeAll()
        for (read, id) in reads where !locals.contains(id) {
            guard case .boundValue(let input) = domain.computation.operation, input == id else { return nil }
            renderer.outlineValues[read] = value
        }
        return try renderer.state(root)
    }

    private func orderedFallibleSites(
        _ expression: IRExpr, stateNames: [VariableID: String] = [:]
    ) throws -> [OrderedEvaluationSite]? {
        try orderedFallibleEvaluation(expression, stateNames: stateNames)?.sites
    }

    private func directFoldOutcome(_ expression: IRExpr, consumer: String) throws -> DirectFoldOutcome? {
        // These are the same representational conversions that state rendering erases.
        var value = expression
        while case .convert = value.operation, value.children.count == 1 {
            value = value.children[0]
        }
        guard case .foldFunction = value.operation else { return nil }
        return try orderedFallibleEvaluation(value, stateNames: [:], directFoldConsumer: consumer)?.fold
    }

    private func orderedFallibleEvaluation(
        _ expression: IRExpr, stateNames: [VariableID: String], directFoldConsumer: String? = nil,
        forArgument: Bool = false
    ) throws -> (sites: [OrderedEvaluationSite], fold: DirectFoldOutcome?)? {
        var checkedFoldCount = 0
        var hasCheckedCall = false
        func foldOperands(_ fold: CompiledFold) throws
            -> (inputs: [OrderedEvaluationSite], combinations: [OrderedEvaluationSite])? {
            guard let sequence = try collect(fold.sequence), let base = try collect(fold.initial),
                  let body = try collect(fold.body),
                  !(sequence + base + body).contains(where: { if case .choice = $0 { return true }; return false })
            else { return nil }
            return (sequence + base, body)
        }
        // shortcut: effectful expressions still need path-sensitive outcome rules.
        func collect(_ value: IRExpr) throws -> [OrderedEvaluationSite]? {
            switch value.operation {
            case .call:
                guard let outcome = try checkedCallOutcome(value, stateNames: stateNames, forArgument: forArgument) else { return nil }
                hasCheckedCall = true
                return outcome.evaluationSites
            case .convert:
                guard value.children.count == 1 else { return nil }
                return try collect(value.children[0])
            case .domain:
                guard value.children.count == 1, value.children[0].resultType.hasRecordDomain else { return nil }
                return try collect(value.children[0])
            case .recordAccess, .tupleAccess:
                guard value.children.count == 1 else { return nil }
                return try collect(value.children[0])
            case .assertView(let shape):
                guard value.children.count == 1,
                      let preceding = try collect(value.children[0]) else { return nil }
                // The empty tuple belongs to every sequence shape, regardless of its element type.
                if case .sequence = shape {
                    let child = value.children[0].computation
                    switch child.operation {
                    case .tupleLiteral where child.children.isEmpty, .value(.tuple([])): return preceding
                    default: break
                    }
                }
                if let check = try sequenceCheck(shape, input: value.children[0], stateNames: stateNames) {
                    return preceding + [.noMatchingCase(guard_: TLASpelling(text: check))]
                }
                let operand = try stateSource(value.children[0], stateNames: stateNames)
                return preceding + [.noMatchingCase(guard_: TLASpelling(text: try checkedShapePredicate(shape,
                    value: operand.description, sourceType: value.children[0].resultType)))]
            case .ifThenElse:
                guard value.children.count == 3,
                      let condition = try collect(value.children[0]),
                      let selected = try collect(value.children[1]),
                      let unselected = try collect(value.children[2]) else { return nil }
                let predicate = TLASpelling(try stateSource(value.children[0], stateNames: stateNames))
                return condition + selected.map { $0.selected(by: predicate, whenTrue: true) }
                    + unselected.map { $0.selected(by: predicate, whenTrue: false) }
            case .letValue(let binder, _):
                // Swift evaluates the bound value first, so its sites come first. Sites of the body can read the
                // binder, so each is spelled inside the same LET.
                guard value.children.count == 2,
                      let bound = try collect(value.children[0]),
                      let body = try collect(value.children[1]) else { return nil }
                guard !body.isEmpty else { return bound }
                let name = try binderName(binder)
                let rendered = TLASpelling(try stateSource(value.children[0], stateNames: stateNames))
                return bound + body.map { $0.bound(name, to: rendered) }
            case .and, .or:
                guard value.children.count == 2,
                      let left = try collect(value.children[0]),
                      let right = try collect(value.children[1]) else { return nil }
                let predicate = TLASpelling(try stateSource(value.children[0], stateNames: stateNames))
                return left + right.map {
                    $0.selected(by: predicate, whenTrue: value.operation == .and)
                }
            case .choose:
                guard let defined = try choiceDefined(value, stateNames: stateNames) else { return nil }
                return [.choice(guard_: defined)]
            case .functionApply:
                guard value.children.count == 2,
                      case .dictionary = value.children[0].resultType else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                let children = value.operation.evaluatesRightOperandFirst
                    ? Array(value.children.reversed()) : value.children
                for child in children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let function = try stateSource(value.children[0], stateNames: stateNames)
                let argument = try stateSource(value.children[1], stateNames: stateNames)
                return preceding + [.functionArgumentOutsideDomain(
                    guard_: "(\(argument) \\in DOMAIN (\(function)))")]
            case .tupleDynamicAccess, .tupleRemoving, .tuplePrefix:
                guard value.children.count == 2 else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                for child in value.children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let sequence = try stateSource(value.children[0], stateNames: stateNames)
                let index = try stateSource(value.children[1], stateNames: stateNames)
                let defined: TLASpelling = value.operation == .tuplePrefix
                    ? "(\(index) <= Len(\(sequence)))"
                    : "(\(index) \\in DOMAIN (\(sequence)))"
                return preceding + [.sequenceIndexOutOfBounds(
                    guard_: defined,
                    operands: "<<\(index), Len(\(sequence))>>")]
            case .tupleReplacing, .tupleSwapping:
                guard value.children.count == 3 else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                for child in value.children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let sequence = try stateSource(value.children[0], stateNames: stateNames)
                // A replacement checks its one index. A swap checks the first index, then the second.
                let indices = value.operation == .tupleReplacing ? value.children[1...1] : value.children[1...2]
                return try preceding + indices.map { child in
                    let index = try stateSource(child, stateNames: stateNames)
                    return .sequenceIndexOutOfBounds(
                        guard_: "(\(index) \\in DOMAIN (\(sequence)))",
                        operands: "<<\(index), Len(\(sequence))>>")
                }
            case .tupleHead, .tupleTail:
                guard value.children.count == 1,
                      let preceding = try collect(value.children[0]) else { return nil }
                let sequence = try stateSource(value.children[0], stateNames: stateNames)
                return preceding + [.emptySequence(guard_: "Len(\(sequence)) > 0")]
            case .foldFunction(let fold):
                guard let operands = try foldOperands(fold) else { return nil }
                guard !operands.inputs.isEmpty || !operands.combinations.isEmpty else { return [] }
                let ordinal = checkedFoldCount
                checkedFoldCount += 1
                guard !operands.combinations.isEmpty else { return operands.inputs }
                let cell = try foldFailureCell(fold, sites: operands.combinations, ordinal: ordinal, stateNames: stateNames).value
                return operands.inputs + operands.combinations.enumerated().map {
                    $0.element.observingFoldCell(cell, site: $0.offset + 1)
                }
            case .setSum:
                guard value.resultType == .int, value.children.count == 2,
                      case .dictionary = value.children[0].resultType else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                for child in value.children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let function = try stateSource(value.children[0], stateNames: stateNames)
                let domain = try stateSource(value.children[1], stateNames: stateNames)
                preceding.append(.functionArgumentOutsideDomain(
                    guard_: "(\(domain) \\subseteq DOMAIN (\(function)))"))
                let sum = try stateSource(value, stateNames: stateNames)
                let minimum = try TLAExpressionSource.literal(.int(.min))
                let maximum = try TLAExpressionSource.literal(.int(.max))
                return preceding + [.arithmetic(operation: .summation,
                    guard_: "(\(sum) >= \(minimum) /\\ \(sum) <= \(maximum))",
                    operands: try sortedSummationOperands(value, stateNames: stateNames))]
            case .add, .subtract, .multiply, .negate, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder:
                guard value.resultType == .int || value.resultType == .unknown,
                      value.children.count == (value.operation == .negate ? 1 : 2) else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                let children = value.operation.evaluatesRightOperandFirst ? Array(value.children.reversed()) : value.children
                for child in children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                switch value.operation {
                case .divide, .integerDivide, .swiftQuotient, .swiftRemainder:
                    let dividend = try stateSource(value.children[0], stateNames: stateNames)
                    let divisor = try stateSource(value.children[1], stateNames: stateNames)
                    return try preceding + signedDivisionSites(value.operation, dividend: dividend, divisor: divisor)
                case .modulo:
                    let divisor = try stateSource(value.children[1], stateNames: stateNames)
                    let zero = try TLAExpressionSource.literal(.int(0))
                    let nonzero = try signedArithmeticNotEqual(divisor, zero)
                    let positive = try divisor.infix(.greaterThan, zero)
                    return preceding + [
                        .divisionByZero(guard_: TLASpelling(nonzero), divisor: TLASpelling(divisor)),
                        .negativeModuloDivisor(guard_: TLASpelling(positive), divisor: TLASpelling(divisor))
                    ]
                default:
                    let site = try arithmeticSite(value, stateNames: stateNames)
                    return preceding + [.arithmetic(operation: site.operation,
                        guard_: site.guard_, operands: site.operands)]
                }
            case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .not,
                 .in, .setLiteral, .integerRange, .union, .tupleLiteral, .tupleAppend, .tupleConcatenate, .tupleLength,
                 .cardinality:
                var preceding: [OrderedEvaluationSite] = []
                let children = value.operation.evaluatesRightOperandFirst
                    ? Array(value.children.reversed()) : value.children
                for child in children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                return preceding
            default:
                return repeatable(value) ? [] : nil
            }
        }
        if let consumer = directFoldConsumer {
            guard case .foldFunction(let fold) = expression.operation,
                  let operands = try foldOperands(fold), !operands.combinations.isEmpty else { return nil }
            let cell = try foldFailureCell(fold, sites: operands.combinations,
                ordinal: checkedFoldCount, stateNames: stateNames, bindingRole: consumer)
            return ([], .init(name: cell.binding, cell: cell.value, inputs: operands.inputs, combinations: operands.combinations))
        }
        guard let sites = try collect(expression) else { return nil }
        if forArgument { return (sites, nil) }
        let hasSpecialFailure = sites.contains {
            switch $0 {
            case .noMatchingCase, .divisionByZero, .negativeModuloDivisor, .functionArgumentOutsideDomain,
                 .sequenceIndexOutOfBounds, .emptySequence: true
            case .arithmetic(operation: .summation, guard_: _, operands: _): true
            default: false
            }
        }
        let hasChoice = sites.contains { if case .choice = $0 { return true }; return false }
        let hasNestedChoice: Bool
        if hasChoice {
            hasNestedChoice = try choiceDefined(expression, stateNames: stateNames) == nil
        } else {
            hasNestedChoice = false
        }
        func hasLazyBranch(_ value: IRExpr) -> Bool {
            switch value.operation {
            case .ifThenElse, .and, .or: return true
            default: return value.children.contains(where: hasLazyBranch)
            }
        }
        guard !sites.isEmpty,
              hasCheckedCall || checkedFoldCount > 0 || hasSpecialFailure || hasNestedChoice || hasLazyBranch(expression)
        else { return nil }
        return (sites, nil)
    }

    // FoldRight and its first-failure observation must visit the same physical positions.
    private func foldPosition(_ direction: SequenceFoldDirection, index: String, sequence: String) -> String {
        direction == .left ? "(Len(\(sequence)) - \(index) + 1)" : index
    }

    private func foldFailureCell(
        _ fold: CompiledFold, sites: [OrderedEvaluationSite], ordinal: Int,
        stateNames: [VariableID: String], bindingRole: String = "cell"
    ) throws -> (value: TLASpelling, binding: String) {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(actions.map(\.renderedName))
            .union(stateNames.values)
        func name(_ role: String) -> String {
            var candidate = "__\(moduleName)_foldObservation_\(role)\(ordinal)"
            while occupied.contains(candidate) { candidate += "_" }
            return candidate
        }
        let setup = name("setup"), suffix = name("suffix"), index = name("index")
        let previous = name("previous"), arguments = name("arguments"), returned = name("returned")
        let member = try binderName(fold.member), accumulator = try binderName(fold.accumulator)
        let sequence = try stateSource(fold.sequence, stateNames: stateNames)
        let base = try stateSource(fold.initial, stateNames: stateNames)
        let body = try stateSource(fold.body, stateNames: stateNames)
        let success: TLASpelling = "[site |-> 0, operands |-> <<>>, value |-> \(body)]"
        let selected = sites.enumerated().reversed().reduce(success) { rest, item -> TLASpelling in
            let (offset, site) = item
            let operands = site.operands ?? "<<>>"
            return "(IF \(site.guard_) THEN \(rest) ELSE [site |-> \(offset + 1), operands |-> \(operands), value |-> <<>>])"
        }
        let result = name("result")
        let position = foldPosition(fold.direction, index: index, sequence: "\(setup)[1]")
        // The cell is written on one line, with the indentation its layout once had.
        let cell: TLASpelling = "(CHOOSE \(result) \\in {(LET \(suffix)[\(index) \\in 1..(Len(\(setup)[1]) + 1)] == "
            + "    IF \(index) > Len(\(setup)[1]) THEN [site |-> 0, operands |-> <<>>, value |-> \(setup)[2]] "
            + "    ELSE (CHOOSE \(returned) \\in {(LET \(previous) == \(arguments)[2] "
            + "          IN IF \(previous).site # 0 THEN \(previous) "
            + "             ELSE (LET \(member) == \(arguments)[1] \(accumulator) == \(previous).value "
            + "                   IN \(selected))) : \(arguments) \\in {<<\(setup)[1][\(position)], \(suffix)[\(index) + 1]>>}} : TRUE) "
            + "    IN \(suffix)[1]) : \(setup) \\in {<<\(sequence), \(base)>>}} : TRUE)"
        return (cell, name(bindingRole + "_"))
    }

    private func sortedSummationOperands(
        _ expression: IRExpr, stateNames: [VariableID: String] = [:]
    ) throws -> TLASpelling {
        let function = try state(expression.children[0], stateNames: stateNames)
        let domain = try state(expression.children[1], stateNames: stateNames)
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(actions.map(\.renderedName))
            .union(stateNames.values)
        var names: [String] = []
        for role in ["index", "candidate", "member"] {
            var name = "__SwiftTLASum_\(role)"
            while occupied.contains(name) || names.contains(name) { name += "_" }
            names.append(name)
        }
        let position = names[0], candidate = names[1], member = names[2]
        let values = "{(\(function))[\(member)] : \(member) \\in (\(domain))}"
        let earlier = "{\(member) \\in (\(domain)) : (\(function))[\(member)] < \(candidate)}"
        let through = "{\(member) \\in (\(domain)) : (\(function))[\(member)] <= \(candidate)}"
        return TLASpelling(text: "[\(position) \\in 1..Cardinality(\(domain)) |-> "
            + "(CHOOSE \(candidate) \\in \(values): "
            + "Cardinality(\(earlier)) < \(position) /\\ \(position) <= Cardinality(\(through)))]")
    }

    private func arithmeticDefined(by sites: [OrderedEvaluationSite]) -> TLASpelling? {
        guard let first = sites.first else { return nil }
        return sites.count == 1 ? first.guard_ : evaluationDefined(by: sites)
    }

    private func arithmeticSites(
        _ value: IRExpr, stateNames: [VariableID: String] = [:]
    ) throws -> [OrderedEvaluationSite] {
        // shortcut: only pure checked arithmetic, including total comparisons, is guarded; extend to other fallible expressions.
        guard arithmeticTreeIsRepeatable(value) else { return [] }
        var operations: [IRExpr] = []
        func collect(_ expression: IRExpr) {
            for child in expression.children { collect(child) }
            switch expression.operation {
            case .add, .subtract, .multiply, .negate: operations.append(expression)
            default: break
            }
        }
        collect(value)
        return try operations.map { expression in
            let site = try arithmeticSite(expression, stateNames: stateNames)
            return .arithmetic(operation: site.operation, guard_: site.guard_, operands: site.operands)
        }
    }

    private func arithmeticSite(
        _ expression: IRExpr, stateNames: [VariableID: String] = [:]
    ) throws -> (
        guard_: TLASpelling, operands: TLASpelling, operation: NativeMachineEvaluationError.IntegerOperation
    ) {
        try arithmeticSite(expression.operation, operands: expression.children.map { try stateSource($0, stateNames: stateNames) })
    }

    private func arithmeticSite(
        _ computation: CompiledOperation, operands: [TLAExpressionSource]
    ) throws -> (guard_: TLASpelling, operands: TLASpelling, operation: NativeMachineEvaluationError.IntegerOperation) {
        let payload = try TLAExpressionSource.tuple(operands)
        if case .negate = computation {
            return (TLASpelling(try swiftArithmetic.check(.negate, operands)), TLASpelling(payload), .negation)
        }
        if let configuredInt64 {
            let check: (String, NativeMachineEvaluationError.IntegerOperation)? = switch computation {
            case .add: (configuredInt64.canAdd, .addition)
            case .subtract: (configuredInt64.canSubtract, .subtraction)
            case .multiply: (configuredInt64.canMultiply, .multiplication)
            default: nil
            }
            if let (name, operation) = check {
                let guard_ = try TLAExpressionSource.reference(name).applying(operands)
                return (TLASpelling(guard_), TLASpelling(payload), operation)
            }
        }
        let check: (SwiftArithmeticOperators.Check, NativeMachineEvaluationError.IntegerOperation)
        switch computation {
        case .add: check = (.add, .addition)
        case .subtract: check = (.subtract, .subtraction)
        case .multiply: check = (.multiply, .multiplication)
        default:
            throw CompiledValueType.diagnostic("rendering.arithmetic", "expected checked arithmetic")
        }
        return (TLASpelling(try swiftArithmetic.check(check.0, operands)), TLASpelling(payload), check.1)
    }

    private func arithmeticTreeIsRepeatable(_ expression: IRExpr) -> Bool {
        switch expression.operation {
        case .add, .subtract, .multiply, .negate:
            return (expression.resultType == .int || expression.resultType == .unknown)
                && expression.children.count == (expression.operation == .negate ? 1 : 2)
                && expression.children.allSatisfy(arithmeticTreeIsRepeatable)
        case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .not,
             .tupleLiteral, .setLiteral, .integerRange:
            return expression.children.allSatisfy(arithmeticTreeIsRepeatable)
        default:
            return repeatable(expression)
        }
    }

    private func signedArithmeticNotEqual(_ lhs: TLAExpressionSource, _ rhs: TLAExpressionSource) throws -> TLAExpressionSource {
        // Operands that rely on the surrounding guard's precedence stay text.
        try TLAExpressionSource.assembled("\(lhs) # \(rhs)")
    }

    private func signedDivisionSites(_ operation: CompiledOperation, dividend: TLAExpressionSource,
                                     divisor: TLAExpressionSource) throws -> [OrderedEvaluationSite] {
        let nonzero = try signedArithmeticNotEqual(divisor, .literal(.int(0)))
        let ordinaryDivisor = try signedArithmeticNotEqual(divisor, .literal(.int(-1)))
        let notMinimum = try signedArithmeticNotEqual(dividend, .literal(.int(.min)))
        let isSwift = operation == .swiftQuotient || operation == .swiftRemainder
        // TLC can decide this small-integer branch without constructing Int.min.
        let safeDividend = isSwift
            ? try dividend.infix(.greaterThanOrEqual, try .literal(.int(-2_147_483_647)))
                .ifThen(try .literal(.bool(true)), otherwise: notMinimum)
            : notMinimum
        let noOverflow = try ordinaryDivisor.ifThen(try .literal(.bool(true)), otherwise: safeDividend)
        return [
            .divisionByZero(guard_: TLASpelling(nonzero), divisor: TLASpelling(divisor)),
            .arithmetic(operation: operation == .swiftRemainder ? .remainder : .division,
                guard_: TLASpelling(noOverflow),
                operands: TLASpelling(try TLAExpressionSource.tuple([dividend, divisor])))
        ]
    }

    private func signedDivisionBody(dividend: String, divisor: String) throws -> ExprSyntax {
        let lhs = try reference(dividend), rhs = try reference(divisor)
        return try typed("(IF \(rhs) < 0 THEN (-\(lhs)) \\div (-\(rhs)) ELSE \(lhs) \\div \(rhs))")
    }

    private func reference(_ name: String) throws -> ExprSyntax {
        guard let expression = ExprSyntax.reference(name) else {
            throw CompiledValueType.diagnostic("rendering.swiftArithmetic", "invalid local name \(name)")
        }
        return expression
    }

    private func typed(_ template: TLASourceTemplate) throws -> ExprSyntax {
        try TLAExpressionSource.assembled(template).expression
    }

    private func swiftDivisionBody(_ operation: CompiledOperation, dividend: String, divisor: String,
                                   magnitude: String, remainder: String) throws -> ExprSyntax {
        let lhs = try reference(dividend)
        let rhs = try reference(divisor)
        let modulus = try reference(magnitude)
        let residue = try reference(remainder)
        let absoluteDivisor = try typed("IF \(rhs) < 0 THEN -\(rhs) ELSE \(rhs)")
        let signedRemainder = try typed(
            "IF \(lhs) < 0 /\\ \(residue) /= 0 THEN \(residue) - \(modulus) ELSE \(residue)")
        let result: ExprSyntax
        if operation == .swiftRemainder {
            result = signedRemainder
        } else {
            // Removing the signed residue moves toward zero. The resulting dividend
            // divides exactly, even in TLC's Naturals override for negative operands.
            let quotient = try typed("(\(lhs) - (\(signedRemainder))) \\div \(modulus)")
            result = try typed("IF \(rhs) < 0 THEN -(\(quotient)) ELSE \(quotient)")
        }
        let withResidue = try TLAExpressionSource.syntax(result).binding(remainder,
            to: .syntax(typed("\(lhs) % \(modulus)")))
        let withModulus = try withResidue.binding(magnitude, to: .syntax(typed("(\(absoluteDivisor))")))
        return withModulus.expression
    }

    func choiceDefined(_ value: IRExpr, stateNames: [VariableID: String] = [:]) throws -> TLASpelling? {
        if case .not = value.operation, value.children.count == 1 {
            return try choiceDefined(value.children[0], stateNames: stateNames)
        }
        guard case .choose(let binder) = value.operation else { return nil }
        guard value.children.count == 2 else {
            throw CompiledValueType.diagnostic("rendering.choose", "choice requires a domain and predicate")
        }
        // shortcut: only repeatable total operands may be guarded; extend with per-operation proofs.
        guard value.children.allSatisfy(repeatable) else { return nil }
        let name = try binderName(binder)
        let domain = try stateSource(value.children[0], stateNames: stateNames)
        let predicate = try stateSource(value.children[1], stateNames: stateNames)
        return TLASpelling(try predicate.quantified(.existential, name: name, in: domain, spacedColon: true))
    }

    private func repeatable(_ expression: IRExpr) -> Bool {
        switch expression.operation {
        case .convert:
            return enums.integerProjectionInput(expression) != nil
        case .value, .stateVariable, .boundValue, .controlLocation,
             .setLiteral, .union, .intersection, .setDifference, .tupleLiteral, .tupleAppend, .tupleConcatenate,
             .equal, .notEqual, .lessThan, .lessOrEqual,
             .greaterThan, .greaterOrEqual, .and, .or, .not, .in, .ifThenElse:
            return expression.children.allSatisfy(repeatable)
        default:
            return false
        }
    }

    func temporal(_ property: CompiledTemporal<CompiledStateQuery>) throws -> String {
        try temporalSource(property).description
    }

    func temporalSource(_ property: CompiledTemporal<CompiledStateQuery>) throws -> TLAExpressionSource {
        var result = try temporalSource(property.expression)
        for binding in property.bindings.reversed() {
            result = try result.quantified(.universal, name: binderName(binding.binder),
                in: stateSource(binding.domain), spacedColon: false)
        }
        return result
    }

    func temporal(_ expression: TemporalCondition<CompiledStateQuery>) throws -> String {
        try temporalSource(expression).description
    }

    func temporalSource(_ expression: TemporalCondition<CompiledStateQuery>) throws -> TLAExpressionSource {
        switch expression {
        case .always(let predicate):
            let claim = predicate.expression
            if case .stutteringStep = claim.operation {
                let action = try stateSource(claim)
                let frame = try stateSource(claim.children[0]).parenthesized()
                return try TLAExpressionSource.assembled("[][\(action)]_\(frame)")
            }
            return try stateSource(claim).prefixed(.always)
        case .eventually(let predicate):
            return try stateSource(predicate.expression).prefixed(.eventually)
        case .alwaysEventually(let predicate):
            return try stateSource(predicate.expression).prefixed(.eventually).prefixed(.always)
        case .eventuallyAlways(let predicate):
            return try stateSource(predicate.expression).prefixed(.always).prefixed(.eventually)
        case .leadsTo(let source, let target):
            return try stateSource(source.expression).infix(.leadsTo, stateSource(target.expression)).parenthesized()
        case .all(let conditions):
            let items = try conditions.map(temporalSource)
            guard !items.isEmpty else { return try .literal(.bool(true)) }
            return try TLAExpressionSource.joined(items, by: .and).parenthesized()
        case .conditional(let predicate, let yes, let no):
            return try stateSource(predicate.expression).ifThen(temporalSource(yes), otherwise: temporalSource(no))
        }
    }

    func formalDefinition(_ id: OperatorID) throws -> String {
        guard let definition = operators[id] else { throw missing("operator", id.ordinal) }
        let name = try operatorName(definition.id)
        let parameters = try definition.parameters.map(formalParameter).joined(separator: ", ")
        return "\(name)\(parameters.isEmpty ? "" : "(\(parameters))") == \(try state(definition.body))"
    }

    /// The forward declarations that make cycles in an imported module's own definitions valid TLA+.
    func formalRecursionDeclarations(_ ids: ArraySlice<OperatorID>) throws -> [String] {
        let signatures = try ids.compactMap { id -> String? in
            guard let operation = operators[id] else { throw missing("operator", id.ordinal) }
            guard operation.isRecursive else { return nil }
            guard !operation.parameters.contains(where: {
                if case .operator = $0 { return true }
                return false
            }) else {
                throw CompiledValueType.diagnostic("rendering.recursion",
                    "a recursive formal definition must take only value parameters")
            }
            return try recursiveSignature(operation)
        }
        return signatures.isEmpty ? [] : ["RECURSIVE \(signatures.joined(separator: ", "))"]
    }

    private func recursiveSignature(_ operation: CompiledOperatorDefinition) throws -> String {
        let name = try operatorName(operation.id)
        let slots = Array(repeating: "_", count: operation.parameters.count).joined(separator: ", ")
        return slots.isEmpty ? name : "\(name)(\(slots))"
    }

    func recursiveFunction(_ id: OperatorID) throws -> (declaration: String, body: String) {
        guard let function = operators[id] else { throw missing("recursive function", id.ordinal) }
        let name = try operatorName(function.id)
        let parameters = try function.parameters.map(formalParameter)
        return (
            declaration: "RECURSIVE \(name)(\(parameters.map { _ in "_" }.joined(separator: ", ")))",
            body: "\(name)(\(parameters.joined(separator: ", "))) == \(try state(function.body))"
        )
    }

    func fairness(
        _ condition: CompiledFairnessCondition,
        variables: [String],
        actionCalls: [CompiledActionCall: String]
    ) throws -> TLAExpressionSource {
        let fields = try variables.map(TLAExpressionSource.reference)
        let frame = try condition.projection.map { try stateSource($0).parenthesized() }
            ?? (fields.count == 1 ? fields[0] : .tuple(fields))
        let strength = condition.isStrong ? "SF_" : "WF_"
        func fair(_ action: TLAExpressionSource) throws -> TLAExpressionSource {
            try TLAExpressionSource.assembled("\(raw: strength)\(frame)(\(action))")
        }
        let action: TLAExpressionSource
        switch condition.scope {
        case .next:
            if let value = condition.preserved {
                let unchanged = try stateSource(value).parenthesized().prefixed(.unchanged, separator: " ")
                action = try TLAExpressionSource.reference("Next").infix(.and, unchanged)
            } else {
                action = try .reference("Next")
            }
        case .action(let id):
            action = try actionReferenceSource(id)
        case .actionGroup(let ids):
            action = try TLAExpressionSource.joined(ids.map { try actionReferenceSource($0) }, by: .or).parenthesized()
        case .actionCall(let call):
            guard let name = actionCalls[call] else { throw missing("action", call.action.ordinal) }
            action = try .reference(name)
        case .eachAction(let id):
            let bindings = actions[id.ordinal].bindings
            let parameters = try bindings.map { try binderName($0.binder) }
            let callee = try TLAExpressionSource.reference(actions[id.ordinal].renderedName)
            var result = try fair(callee.applying(parameters.map(TLAExpressionSource.reference)))
            for (parameter, binding) in zip(parameters, bindings).reversed() {
                result = try result.quantified(.universal, name: parameter, in: stateSource(binding.domain), spacedColon: false)
            }
            return result
        case .eachActionGroup(let group):
            let actor = actions[group.population]
            let actorName = try binderName(actor.binder)
            let members = group.members
            let suffixNames = try members.flatMap { member in
                try member.suffix.map { try binderName(actions[$0].binder) }
            }
            let outer: String
            if suffixNames.contains(actorName) {
                let occupied = reservedNames.union(declaredNames).union(bindings.binders.values).union(bindings.operatorNames.values)
                    .union(layout.variables.map(\.formalName)).union(layout.properties.map(\.formalName))
                    .union(actions.map(\.renderedName)).union(functionNames.values).union(moduleNames.values)
                outer = StateExpr.freshBoundName(actorName, avoiding: occupied)
            } else {
                outer = actorName
            }
            let calls = try members.map { member in
                let suffix = try member.suffix.map { slot in
                    let binding = actions[slot]
                    return (name: try binderName(binding.binder), domain: binding.domain)
                }
                let callee = try TLAExpressionSource.reference(actions[member.action.ordinal].renderedName)
                var call = try callee.applying(([outer] + suffix.map(\.name)).map(TLAExpressionSource.reference))
                for argument in suffix.reversed() {
                    call = try call.quantified(.existential, name: argument.name,
                        in: stateSource(argument.domain), spacedColon: false)
                }
                let localActor = try binderName(actions[member.actor].binder)
                if !suffix.isEmpty, localActor != outer {
                    call = try call.binding(localActor, to: .reference(outer))
                }
                return call
            }
            let actionGroup = calls.count == 1 ? calls[0] : try TLAExpressionSource.joined(calls, by: .or).parenthesized()
            return try fair(actionGroup).quantified(.universal, name: outer, in: stateSource(actor.domain), spacedColon: false)
        }
        return try fair(action)
    }

    func refinement(_ refinement: CompiledRefinement) throws -> String {
        guard let instance = layout.moduleInstances.first(where: { $0.id == refinement.instance }) else {
            throw missing("module instance", refinement.instance.ordinal)
        }
        let target: String
        switch refinement.operator {
        case .spec:
            let abstract = refinement.abstract
            if abstract.layout.variables.isEmpty, abstract.semantics.behavior.actions.isEmpty,
               let operation = bindings.sourceOperators["\(instance.namespace)!Spec"] {
                return "\(refinement.name) == \(try operatorName(operation))"
            }
            target = "Spec"
        case .liveSpec: target = "LiveSpec"
        case .liveSpecEquals: target = "LiveSpecEquals"
        }
        return "\(refinement.name) == \(instance.formalName)!\(target)"
    }

    func formalModuleReplacement(_ replacement: CompiledFormalModuleReplacement) throws -> String {
        "\(replacement.definitionName) == \(try state(replacement.expression))"
    }

    func moduleInstance(_ instance: CompiledModuleInstance) throws -> TLAModuleSource.Section {
        guard let layout = layout.moduleInstances.first(where: { $0.id == instance.id }) else {
            throw missing("module instance", instance.id.ordinal)
        }
        return try instanceDeclaration(layout, arguments: instance.arguments)
    }

    /// Only successful, mandatory reads on the left of a short circuit establish a view.
    /// Rebuild rendering nodes per occurrence: the same IR child may also occur on an unchecked path.
    func invariantPredicate(_ root: IRExpr) throws -> TLAExpressionSource {
        typealias View = [UInt8]
        typealias Scope = (binders: Set<BinderID>, views: Set<View>)
        struct Visit {
            var node: IRExpr
            let scope: Scope
            var children: Range<Int> = 0..<0
        }

        func view(_ node: IRExpr, binders: Set<BinderID>) throws -> View? {
            guard case .assertView(.record) = node.operation else { return nil }
            var reads = node.children
            while let read = reads.popLast() {
                switch read.operation {
                case .value, .stateVariable: break
                case .boundValue(let id) where binders.contains(id): break
                case .functionApply, .recordAccess, .tupleAccess, .convert:
                    reads.append(contentsOf: read.children)
                default: return nil
                }
            }
            // Match the actual operand AND the full emitted predicate, including formal UTF-8 names.
            return Array(try state(node).utf8)
        }

        func strict(_ op: CompiledOperation) -> Bool {
            switch op {
            case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                 .recordAccess, .tupleAccess, .convert, .not: true
            default: false
            }
        }

        var visits = [Visit(node: root, scope: ([], []))]
        var index = 0
        while index < visits.count {
            let node = visits[index].node
            let scope = visits[index].scope
            let start = visits.count
            switch node.operation {
            case .forAll(let binder), .exists(let binder):
                visits.append(Visit(node: node.children[0], scope: scope))
                visits.append(Visit(node: node.children[1], scope: (scope.binders.union([binder]), [])))
            case .and, .or:
                var right = scope
                var required = [node.children[0]]
                while let child = required.popLast() {
                    if let established = try view(child, binders: scope.binders) {
                        right.views.insert(established)
                    } else if strict(child.operation) {
                        required.append(contentsOf: child.children)
                    }
                }
                visits.append(Visit(node: node.children[0], scope: scope))
                visits.append(Visit(node: node.children[1], scope: right))
            case .ifThenElse:
                for child in node.children { visits.append(Visit(node: child, scope: scope)) }
            case .assertView:
                if !scope.views.isEmpty, let key = try view(node, binders: scope.binders),
                   scope.views.contains(key) {
                    // The renderer erases convert, retaining the checked result type for its parent.
                    visits[index].node = .init(operation: .convert, resultType: node.resultType, children: node.children)
                }
            default:
                if strict(node.operation) || node.operation == .functionApply {
                    for child in node.children { visits.append(Visit(node: child, scope: scope)) }
                }
            }
            visits[index].children = start..<visits.count
            index += 1
        }
        for index in visits.indices.reversed() {
            let range = visits[index].children
            guard !range.isEmpty else { continue }
            let node = visits[index].node
            let children = range.map { visits[$0].node }
            if children != node.children {
                visits[index].node = .init(operation: node.operation, resultType: node.resultType, children: children)
            }
        }
        return try stateSource(visits[0].node)
    }

    func state(_ expression: IRExpr, stateNames: [VariableID: String] = [:]) throws -> String {
        try stateSource(expression, stateNames: stateNames).description
    }

    func stateSource(_ expression: IRExpr, stateNames: [VariableID: String] = [:]) throws -> TLAExpressionSource {
        var operand = expression
        while operand.operation == .convert { operand = operand.children[0] }
        if let local = outlineValues[operand] { return try .parsed(local) }
        if let input = outlineParameters[operand.operation] { return try .reference(input) }
        switch operand.operation {
        case .integerRange where configuredInt64 != nil:
            guard case .value(.integer(let lower)) = operand.children[0].operation,
                  case .value(.integer(let upper)) = operand.children[1].operation else {
                throw CompiledValueType.diagnostic("rendering.int64", "expected literal bounds for an action domain")
            }
            return try ConfiguredInt64.actionDomain(lower, upper)
        case .value(let value): return try literalSource(value)
        case .stateVariable(let variable): return try .parsed(stateNames[variable] ?? variableName(variable))
        case .boundValue(let binder): return try .reference(binderName(binder))
        default: return try compositeState(operand, stateNames: stateNames)
        }
    }

    private func compositeState(_ expression: IRExpr, stateNames: [VariableID: String]) throws -> TLAExpressionSource {
        var tasks = [StateRenderingTask.expression(expression)]
        var parts: [TLASourceTemplate.Piece] = []
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(declaredNames).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(actions.map(\.renderedName))
            .union(stateNames.values)
        var nextDivisionName = 0
        var nextLocalName = 0

        func divisionName(_ role: String) -> String {
            var name = "__\(moduleName)_\(role)\(nextDivisionName)"
            nextDivisionName += 1
            while occupied.contains(name) { name += "_" }
            return name
        }

        func localName(_ role: String) -> String {
            var name = "__\(moduleName)_\(role)\(nextLocalName)"
            nextLocalName += 1
            while occupied.contains(name) { name += "_" }
            return name
        }

        func scheduleCall(
            _ name: String, _ arguments: [IRExpr], captures: [TLAExpressionSource] = [],
            explicitEmptyList: Bool = false
        ) throws {
            tasks.append(.application(try .reference(name), start: parts.count, explicitEmptyList: explicitEmptyList))
            tasks.append(contentsOf: captures.reversed().map(StateRenderingTask.source))
            tasks.append(contentsOf: arguments.reversed().map(StateRenderingTask.operand))
        }

        func schedule(_ operation: CompiledOperation, _ operands: [IRExpr]) throws {
            if let configuredInt64 {
                let name: String? = switch operation {
                case .add: configuredInt64.add
                case .subtract: configuredInt64.subtract
                case .multiply: configuredInt64.multiply
                case .lessThan: configuredInt64.less
                case .lessOrEqual: configuredInt64.lessEqual
                case .greaterThan: configuredInt64.greater
                case .greaterOrEqual: configuredInt64.greaterEqual
                default: nil
                }
                if let name {
                    guard operands.count == 2 else {
                        throw CompiledValueType.diagnostic("rendering.int64", "expected two operands")
                    }
                    try scheduleCall(name, operands)
                    return
                }
            }
            if operation.constructsExpression || operation.groupsPrefixSetOperands {
                tasks.append(.construct(operation, start: parts.count))
                tasks.append(contentsOf: operands.reversed().map(StateRenderingTask.operand))
                return
            }
            let syntax = try operation.tlaSyntax(operandCount: operands.count,
                binderName: binderName, recordName: { localName("record") })
            tasks.append(.constructTemplate(syntax, start: parts.count))
            tasks.append(contentsOf: operands.reversed().map(StateRenderingTask.operand))
        }

        /// The fragments and operands that together spell one expression.
        func schedule(_ scheduled: [StateRenderingTask]) {
            tasks.append(.group(start: parts.count))
            tasks.append(contentsOf: scheduled.reversed())
        }

        /// Fragments of an enclosing group, such as one definition of a LET.
        func scheduleFragments(_ scheduled: [StateRenderingTask]) {
            tasks.append(contentsOf: scheduled.reversed())
        }

        func finishTemplate(_ template: [TLAExpressionPart], operands: [TLAExpressionSource]) throws {
            var source = TLASourceTemplate(stringLiteral: "")
            for part in template {
                switch part {
                case .text(let text): source.append(text)
                case .operand(let index): source.append(operands[index])
                }
            }
            parts.append(try TLAExpressionSource.assembled(source))
        }

        while let task = tasks.popLast() {
            switch task {
            case .text(let text):
                parts.append(.literal(text))
            case .source(let source):
                parts.append(source)
            case .operand(let member):
                tasks.append(.finishOperand(start: parts.count))
                tasks.append(.expression(member))
            case .finishOperand(let start), .group(let start):
                if !parts.isOneTree(from: start) {
                    parts.replaceSubrange(start..., with: [.operand(try TLAExpressionSource.collapsing(parts[start...]))])
                }
            case .construct(let operation, let start):
                var operands = try parts.trees(from: start)
                if operation.groupsPrefixSetOperands {
                    operands = try operands.map { $0.isPrefixSetOperation ? try $0.parenthesized() : $0 }
                }
                parts.removeSubrange(start...)
                if operation == .multiply, operands.count == 2 {
                    parts.append(try operands[0].multiplying(operands[1]).parenthesized())
                    continue
                }
                let template = try operation.tlaSyntax(operandCount: operands.count,
                    binderName: binderName, recordName: { localName("record") })
                try finishTemplate(template, operands: operands)
            case .constructTemplate(let template, let start):
                let operands = try parts.trees(from: start)
                parts.removeSubrange(start...)
                try finishTemplate(template, operands: operands)
            case .application(let callee, let start, let explicitEmptyList):
                let application = try callee.applying(parts.trees(from: start), explicitEmptyList: explicitEmptyList)
                parts.replaceSubrange(start..., with: [.operand(application)])
            case .finishSignedArithmetic(let dividend, let divisor, let start):
                guard parts.count == start + 7, let dividendValue = parts.tree(at: start + 1),
                      let divisorValue = parts.tree(at: start + 3), let body = parts.tree(at: start + 5) else {
                    throw TLASyntaxAssemblyError(spelling: "division by \(divisor)")
                }
                let inner = try body.binding(divisor, to: divisorValue)
                let division = try inner.binding(dividend, to: dividendValue)
                parts.replaceSubrange(start..., with: [.operand(division)])
            case .finishSet(let start):
                let set: TLAExpressionSource
                if let configuredInt64 {
                    let keyed = try parts.trees(from: start).map { operand in
                        (try configuredInt64.checkingView(operand.expression), operand)
                    }
                    set = try .set(keyed.sorted { $0.0 < $1.0 }.map { $0.1 })
                } else {
                    set = try .orderedSet(parts.trees(from: start))
                }
                parts.replaceSubrange(start..., with: [.operand(set)])
            case .formalArgument(let argument):
                switch argument {
                case .value(let value): tasks.append(.expression(value))
                case .operator(let operation): tasks.append(.formalOperator(operation))
                }
            case .formalOperator(let operation):
                switch operation {
                case .lambda(let id, _):
                    guard let lambda = operators[id] else { throw missing("lambda", id.ordinal) }
                    // A LAMBDA is an operator argument, not an expression of its own.
                    scheduleFragments([.text("LAMBDA \(try lambda.parameters.map(formalParameter).joined(separator: ", ")) : "),
                                       .expression(lambda.body)])
                case .reference(let id, _):
                    parts.append(try .reference(operatorName(id)))
                }
            case .localOperator(let operation):
                let name = try operatorName(operation.id)
                let parameters = try operation.parameters.map(formalParameter).joined(separator: ", ")
                if let domain = operation.domain, case .value(let parameter, _) = operation.parameters.first {
                    scheduleFragments([.text("\(name)[\(try binderName(parameter)) \\in "), .expression(domain),
                                       .text("] == "), .expression(operation.body)])
                } else {
                    parts.append(.literal("\(name)\(parameters.isEmpty ? "" : "(\(parameters))") == "))
                    tasks.append(.expression(operation.body))
                }
            case .checkedView(let shape, let sourceType, let start):
                let operand = try TLAExpressionSource.collapsing(parts[start...])
                parts.removeSubrange(start...)
                var name = "_checkedValue"
                let shapeNames = String(describing: shape)
                while operand.containsBinderSpelling(name) || shapeNames.contains(name) { name += "_" }
                let predicate = try checkedShapePredicate(shape, value: name, sourceType: sourceType,
                    recordInput: groupTotalRecordFields ? sourceType : nil)
                parts.append(try .assembled("(LET \(raw: name) == \(operand) IN CASE \(raw: predicate) -> \(raw: name))"))
            case .expression(let expression):
                if let local = outlineValues[expression] { parts.append(try .parsed(local)); continue }
                if let index = expressionOutlines.uses[expression] {
                    let arguments = try expressionOutlines.definitions[index].inputs.map {
                        try stateSource($0, stateNames: stateNames)
                    }
                    let callee = try TLAExpressionSource.reference("\(outlinePrefix)\(index)")
                    parts.append(try callee.applying(arguments, explicitEmptyList: true))
                    continue
                }
                switch expression.operation {
                case .setMap, .unionAll:
                    if let fields = cartesianRecordFields(expression) {
                        var rendered: [StateRenderingTask] = [.text("[")]
                        for (index, field) in fields.enumerated() {
                            if index > 0 { rendered.append(.text(", ")) }
                            rendered.append(.text("\(field.name): "))
                            rendered.append(.expression(field.domain))
                        }
                        rendered.append(.text("]"))
                        schedule(rendered)
                    } else {
                        try schedule(expression.operation, expression.children)
                    }
                case .setLiteral:
                    tasks.append(.finishSet(start: parts.count))
                    tasks.append(contentsOf: expression.children.reversed().map(StateRenderingTask.operand))
                case .assertView(let shape):
                    let value = expression.children[0]
                    if let check = try sequenceCheck(shape, input: value, stateNames: stateNames) {
                        parts.append(.literal("(CASE \(check) -> \(try state(value, stateNames: stateNames)))"))
                        continue
                    }
                    tasks.append(.checkedView(shape, sourceType: value.resultType, start: parts.count))
                    tasks.append(.expression(value))
                case .caseExpr(let selection):
                    try expression.validateOperandArity()
                    // Two true guards returning 7 and 19 must select 7. A single TLA+ CASE permits either answer.
                    // [Compiler invariants](../../README.md#ordered-selection)
                    let prefixCount = selection.branchCount - 1
                    var template: [TLAExpressionPart] = []
                    var operands: [IRExpr] = []
                    func operand(_ expression: IRExpr) {
                        template.append(.operand(operands.count))
                        operands.append(expression)
                    }
                    for index in 0..<prefixCount {
                        let branch = selection.branch(at: index)
                        template.append(.text("(IF "))
                        operand(branch.condition)
                        template.append(.text(" THEN "))
                        operand(branch.value)
                        template.append(.text(" ELSE "))
                    }
                    let last = selection.lastBranch
                    template.append(.text("CASE "))
                    operand(last.condition)
                    template.append(.text(" -> "))
                    operand(last.value)
                    if let otherwise = selection.otherwise {
                        template.append(.text(" [] OTHER -> "))
                        operand(otherwise)
                    }
                    if prefixCount > 0 { template.append(.text(String(repeating: ")", count: prefixCount))) }
                    tasks.append(.constructTemplate(template, start: parts.count))
                    tasks.append(contentsOf: operands.reversed().map(StateRenderingTask.operand))
                case .variantSwitch(let selection):
                    // CASE on the tag; the arms are disjoint and cover every case, so the CASE needs no OTHER. A
                    // switch read only where a test has matched its cases names those cases alone, and is not
                    // evaluated elsewhere. A test, whose other cases are FALSE, is the disjunction of its true cases.
                    let subject = selection.subject
                    func field(_ name: String) -> String { isTLARecordFieldName(name) ? ".\(name)" : "[\(TLAValue.string(name))]" }
                    func isFalse(_ arm: CompiledVariantArm) -> Bool { arm.body.operation == .value(.boolean(false)) }
                    let isTest = selection.arms.contains(where: isFalse) && !selection.arms.allSatisfy(isFalse)
                    var rendered: [StateRenderingTask] = [.text(isTest ? "(" : "(CASE ")]
                    var shown = 0
                    for arm in selection.arms {
                        if isTest && isFalse(arm) { continue }
                        let body = arm.body
                        if shown > 0 { rendered.append(.text(isTest ? " \\/ " : " [] ")) }
                        shown += 1
                        // In a test each case is `(tag /\ (value))`, since TLA+ does not order `/\` and `\/`.
                        let tag = ")\(field(arm.declaration.tagField)) = \(TLAValue.string(arm.declaration.tag))"
                        let bound = arm.boundPayloads
                        if isTest, bound.isEmpty, body.operation == .value(.boolean(true)) {
                            rendered += [.text("("), .expression(subject), .text(tag)]
                            continue
                        }
                        rendered += [.text(isTest ? "((" : "("), .expression(subject), .text(tag + (isTest ? " /\\ " : " -> "))]
                        if bound.isEmpty {
                            rendered += isTest ? [.text("("), .expression(body), .text("))")] : [.expression(body)]
                            continue
                        }
                        rendered.append(.text("(LET "))
                        for (position, payload) in bound.enumerated() {
                            let read = switch payload.access {
                            case .field(let name): field(name)
                            case .tupleElement(let element): "\(field(CompiledVariantCase.valuesField))[\(element)]"
                            }
                            rendered += [.text("\(position > 0 ? " " : "")\(try binderName(payload.binder)) == ("),
                                         .expression(subject), .text(")\(read)")]
                        }
                        rendered += [.text(" IN "), .expression(body), .text(isTest ? "))" : ")")]
                    }
                    rendered.append(.text(")"))
                    schedule(rendered)
                case .nextState, .stutteringStep:
                    try schedule(expression.operation, expression.children)
                case .value, .stateVariable, .boundValue:
                    parts.append(try stateSource(expression, stateNames: stateNames))
                case .integerSet: parts.append(try .reference("Int"))
                case .stringSet: parts.append(try .reference("STRING"))
                case .typeParameterValues(let name): parts.append(try .reference(name))
                case .checkingRegister(let id):
                    parts.append(try TLAExpressionSource.reference("TLCGet").applying([.literal(.int(id.ordinal))]))
                case .checkingLevel:
                    parts.append(try TLAExpressionSource.reference("TLCGet").applying([.literal(.string("level"))]))
                case .checkingDiameter:
                    parts.append(try .assembled(#"TLCGet("stats").diameter"#))
                case .setCheckingRegister(let id):
                    tasks.append(.application(try .reference("TLCSet"), start: parts.count, explicitEmptyList: false))
                    tasks.append(.operand(expression.children[0]))
                    tasks.append(.source(try .literal(.int(id.ordinal))))
                case .controlLocation(let location):
                    guard let resolved = layout.controlLocation(location) else { throw missing("control location", location.ordinal) }
                    parts.append(try .literal(.string(resolved.formalName)))
                case .operatorReference(let operation): parts.append(try .reference(operatorName(operation)))
                case .enabledAction(let id):
                    if let argument = expression.children.first {
                        guard actions[id.ordinal].bindings.count == 1, let binding = actions[id.ordinal].bindings.first else { throw missing("unary action", id.ordinal) }
                        let name = actions[id.ordinal].renderedName
                        schedule([.text("(IF "), .expression(argument), .text(" \\in "), .expression(binding.domain),
                            .text(" THEN ENABLED \(name)("), .expression(argument), .text(") ELSE FALSE)")])
                    } else {
                        parts.append(try actionReferenceSource(id).prefixed(.enabled, separator: " ").parenthesized())
                    }
                case .convert:
                    tasks.append(.expression(expression.children[0]))
                case .call(let id):
                    let name = try resolvedFunctionName(id)
                    let operands = expression.children
                    let arguments = try functions[id.ordinal].signature.arguments(operands, for: id)
                    if let plan = operatorParameters {
                        if let context = renderingFunction, let parameter = plan.parameterCalls[context]?[id] {
                            try scheduleCall(plan.parameterName(parameter), Array(arguments.formals), explicitEmptyList: true)
                            continue
                        }
                        if let slots = plan.signatures[id] {
                            let values = arguments.formals.map(StateRenderingTask.expression)
                                + arguments.lexicalCaptures.map(StateRenderingTask.expression)
                            let arguments = try declaredParameters(slots, values: values) { parameter, _ in
                                if let context = renderingFunction, let forwarded = plan.forwarded[context]?[id]?[parameter] {
                                    return .text(try plan.parameterName(forwarded))
                                }
                                return .text(try callbackText(plan.arguments[id]?[parameter], stateNames: stateNames))
                            } + (try functionStateParameters(id, stateNames: stateNames)).map {
                                StateRenderingTask.text(try stateNames[$0] ?? variableName($0))
                            }
                            var separated: [StateRenderingTask] = [.text(name + "(")]
                            for (index, argument) in arguments.enumerated() {
                                if index > 0 { separated.append(.text(", ")) }
                                separated.append(argument)
                            }
                            schedule(separated + [.text(")")])
                            continue
                        }
                    }
                    let passed: [IRExpr]
                    if localDefinitions.captures[id] != nil {
                        guard localsInScope.contains(id) else {
                            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                                path: "functions[\(id.ordinal)]", expected: "a call inside the LET that declares the local",
                                actual: "a call outside the definition that holds the local in place",
                                nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
                        }
                        passed = Array(arguments.formals)
                    } else if operatorParameters != nil, !arguments.callbackCaptures.isEmpty {
                        passed = Array(arguments.formals) + arguments.lexicalCaptures
                    } else { passed = operands }
                    let captures: [TLAExpressionSource] = try functionStateParameters(id, stateNames: stateNames).map {
                        try .parsed(stateNames[$0] ?? variableName($0))
                    }
                    try scheduleCall(name, passed, captures: captures)
                case .checkedCall:
                    throw missing("resolved function", 0)
                case .operatorApplication(.lambda(let id, _), let arguments):
                    guard let lambda = operators[id] else { throw missing("lambda", id.ordinal) }
                    var rendered: [StateRenderingTask] = []
                    for (parameter, argument) in zip(lambda.parameters, arguments) {
                        rendered.append(.text("LET \(try formalParameter(parameter)) == "))
                        rendered.append(.formalArgument(argument))
                        rendered.append(.text(" IN "))
                    }
                    rendered.insert(.text("("), at: 0)
                    rendered.append(.expression(lambda.body))
                    rendered.append(.text(")"))
                    schedule(rendered)
                case .operatorApplication(.reference(let operation, _), let arguments):
                    let name = try operatorName(operation)
                    if arguments.isEmpty {
                        parts.append(try .reference(name))
                    } else {
                        var rendered: [StateRenderingTask] = [.text(name + "(")]
                        for (index, argument) in arguments.enumerated() {
                            if index > 0 { rendered.append(.text(", ")) }
                            rendered.append(.formalArgument(argument))
                        }
                        rendered.append(.text(")"))
                        schedule(rendered)
                    }
                case .letIn(let ids):
                    let body = expression.children[0]

                    let operations = try ids.map { id in
                        guard let operation = operators[id] else {
                            throw missing("local operator", id.ordinal)
                        }
                        return operation
                    }
                    if operations.isEmpty {
                        tasks.append(.expression(body))
                        continue
                    }
                    let recursiveDeclarations = try operations
                        .filter { $0.isRecursive && $0.domain == nil }
                        .map(recursiveSignature)
                        .joined(separator: ", ")
                    var rendered: [StateRenderingTask] = [.text("(LET ")]
                    if recursiveDeclarations.isEmpty == false {
                        rendered.append(.text("RECURSIVE \(recursiveDeclarations)\n    "))
                    }
                    for (index, operation) in operations.enumerated() {
                        if index > 0 { rendered.append(.text("\n    ")) }
                        rendered.append(.localOperator(operation))
                    }
                    rendered.append(.text("\nIN "))
                    rendered.append(.expression(body))
                    rendered.append(.text(")"))
                    schedule(rendered)
                case .divide, .integerDivide, .swiftQuotient, .swiftRemainder:
                    guard expression.children.count == 2 else {
                        throw CompiledValueType.diagnostic("rendering.divide", "integer division requires two operands")
                    }
                    let dividend = divisionName("dividend")
                    let divisor = divisionName("divisor")
                    let body: ExprSyntax
                    if expression.operation == .swiftQuotient || expression.operation == .swiftRemainder {
                        body = try swiftDivisionBody(expression.operation, dividend: dividend, divisor: divisor,
                            magnitude: divisionName("modulus"), remainder: divisionName("residue"))
                    } else {
                        body = try signedDivisionBody(dividend: dividend, divisor: divisor)
                    }
                    let start = parts.count
                    schedule([.text("(LET \(dividend) == "), .expression(expression.children[0]), .text(" IN (LET \(divisor) == "),
                        .expression(expression.children[1]), .text(" IN "), .source(.syntax(body)), .text("))"),
                        .finishSignedArithmetic(dividend: dividend, divisor: divisor, start: start)])
                case .foldFunction(let fold):
                    finiteCandidateCache.usesFoldRight = true
                    let member = try binderName(fold.member), accumulator = try binderName(fold.accumulator)
                    let head = StateRenderingTask.text("\(foldRightNames["FoldRight"]!)(LAMBDA \(member), \(accumulator) : ")
                    if fold.direction == .left {
                        let input = localName("reduceInput"), index = localName("reduceIndex")
                        let position = foldPosition(fold.direction, index: index, sequence: input)
                        let reverse = " IN [\(index) \\in 1..Len(\(input)) |-> \(input)[\(position)]])"
                        schedule([head, .expression(fold.body), .text(", (LET \(input) == "), .expression(fold.sequence),
                                  .text(reverse + ", "), .expression(fold.initial), .text(")")])
                    } else {
                        schedule([head, .expression(fold.body), .text(", "), .expression(fold.sequence), .text(", "),
                                  .expression(fold.initial), .text(")")])
                    }
                case .choose(let binder) where expression.resultType == .int || expression.resultType == .bool
                    || expression.resultType == .array(.int) || expression.resultType == .array(.bool)
                    || expression.resultType == .string || choiceMembers(expression) != nil:
                    guard expression.children.count == 2 else {
                        throw CompiledValueType.diagnostic("rendering.choose", "choice requires a domain and predicate")
                    }
                    let member = try binderName(binder)
                    let candidates = localName("choiceCandidates")
                    let other = localName("choiceOther")
                    let least: String
                    if let ordered = try canonicalLeastPredicate(expression.resultType, member, other) {
                        least = ordered
                    } else if let members = choiceMembers(expression) {
                        least = try rankedLeastPredicate(members, member, other)
                    } else if expression.resultType == .string,
                              let ordered = try canonicalLeastPredicate(.string, member, other, dynamicStrings: true) {
                        least = ordered
                    } else if expression.resultType == .array(.int) || expression.resultType == .array(.bool) {
                        let index = localName("choiceIndex")
                        let prefix = localName("choicePrefix")
                        least = sequenceLeast(member, other, integerElements: expression.resultType == .array(.int),
                                              index: index, prefix: prefix)
                    } else {
                        throw CompiledValueType.diagnostic("rendering.choose", "choice has no finite member order")
                    }
                    schedule([.text("(LET \(candidates) == {\(member) \\in "), .expression(expression.children[0]), .text(" : "),
                        .expression(expression.children[1]),
                        .text("} IN (CHOOSE \(member) \\in \(candidates) : (\\A \(other) \\in \(candidates) : \(least))))")])
                case .add, .subtract, .multiply, .modulo, .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                     .and, .or, .in, .subset, .union, .intersection, .setDifference, .tupleDynamicAccess, .tupleAppend,
                     .tupleConcatenate, .tupleRemoving, .tuplePrefix, .sequenceSelect, .functionApply, .functionSet, .randomSubset,
                     .randomElement, .setSum, .integerRange, .negate, .not, .printT, .printReturning, .cardinality, .powerSet,
                     .sequenceSet, .tupleLength, .tupleHead, .tupleTail, .domain, .sequenceFromSet, .sequenceFromFunction,
                     .ifThenElse, .setFilter, .tupleLiteral, .tupleAccess, .recordLiteral, .variantLiteral, .recordAccess, .functionLiteral,
                     .except, .forAll, .exists, .choose, .letValue:
                    try schedule(expression.operation, expression.children)
                case .tupleReplacing, .tupleSwapping:
                    try schedule(expression.operation, expression.children)

                }
            }
        }
        return try TLAExpressionSource.collapsing(parts[...])
    }

    private func choiceMembers(_ type: CompiledValueType) -> [CompiledValue]? {
        switch type {
        case .finite(let members): return members.isEmpty ? nil : members
        case .named(let name):
            guard let members = enums.cases[name]?.map(\.value), !members.isEmpty else { return nil }
            return members
        default: return nil
        }
    }

    private func choiceMembers(_ expression: IRExpr) -> [CompiledValue]? {
        if let members = choiceMembers(expression.resultType) { return members }
        // shortcut: only closed values with exact Swift/TLA identity have a renderable rank; dynamic domains need a general value order.
        let supportsClosedRank: Bool
        switch expression.resultType {
        case .string, .unknown, .array, .tuple: supportsClosedRank = true
        default: supportsClosedRank = false
        }
        guard supportsClosedRank, let domain = expression.children.first else { return nil }
        return closedChoiceMembers(domain)
    }

    private func closedChoiceMembers(_ domain: IRExpr) -> [CompiledValue]? {
        let domainValue = domain.computation
        let members: [CompiledValue]
        switch domainValue.operation {
        case .value(.set(let values)):
            members = Array(values)
        case .setLiteral:
            members = domainValue.children.compactMap(closedChoiceMember)
            guard members.count == domainValue.children.count else { return nil }
        default:
            return nil
        }
        guard !members.isEmpty, members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return Array(Set(members)).sorted()
    }

    private func parameterChoiceMembers(_ domain: IRExpr) -> [CompiledValue]? {
        if let cached = finiteCandidateCache.members[domain] { return cached.values }
        let members = computedParameterChoiceMembers(domain)
        finiteCandidateCache.members[domain] = members.map(FiniteCandidateMembers.values) ?? .unavailable
        return members
    }

    private func computedParameterChoiceMembers(_ domain: IRExpr) -> [CompiledValue]? {
        if case .boundValue(let binder) = domain.computation.operation {
            return directParameterChoiceMembers(binder)
        }
        guard case .domain = domain.computation.operation,
              domain.computation.children.count == 1,
              let selected = domain.computation.children.first?.computation,
              case .tupleDynamicAccess = selected.operation,
              selected.children.count == 2,
              case .boundValue(let parameter) = selected.children[0].computation.operation,
              case .value(.integer) = selected.children[1].computation.operation,
              let parameterDomain = parameterDomains[parameter] else { return nil }
        // shortcut: rank tuple-selected keys only for a singleton literal parameter; prove wider projections before accepting them.
        switch parameterDomain.computation.operation {
        case .setLiteral:
            guard parameterDomain.computation.children.count == 1 else { return nil }
        case .value(.set(let values)):
            guard values.count == 1 else { return nil }
        default: return nil
        }
        let parameterEvaluator = IREvaluator(variableValues: [:], operators: operators)
        guard case .set(let allowedValues) = try? parameterEvaluator.evaluate(parameterDomain),
              let allowedValue = allowedValues.first, allowedValues.count == 1 else { return nil }
        let evaluator = IREvaluator(variableValues: [:], operators: operators,
            bindings: CompiledBindings().binding(allowedValue, to: parameter))
        guard case .set(let members) = try? evaluator.evaluate(domain) else { return nil }
        guard !members.isEmpty, members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return members.sorted()
    }

    /// The members of a domain built from values alone, such as `Move.allCases` of a model-value enum (the set of an
    /// array's elements): the same in every state. Evaluating with no state and no bindings fails for any other domain.
    private func valueOnlyChoiceMembers(_ domain: IRExpr) -> [CompiledValue]? {
        let evaluator = IREvaluator(variableValues: [:], operators: operators)
        guard case .set(let members) = try? evaluator.evaluate(domain.computation), !members.isEmpty,
              members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return members.sorted()
    }

    private func directParameterChoiceMembers(_ binder: BinderID) -> [CompiledValue]? {
        guard let parameterDomain = parameterDomains[binder] else { return nil }
        let allowedValues: [CompiledValue]
        switch parameterDomain.computation.operation {
        case .value(.set(let values)):
            allowedValues = Array(values)
        case .setLiteral:
            allowedValues = parameterDomain.computation.children.compactMap(closedChoiceMember)
            guard allowedValues.count == parameterDomain.computation.children.count else { return nil }
        default: return nil
        }
        var members: Set<CompiledValue> = []
        for allowedValue in allowedValues {
            guard case .set(let values) = allowedValue else { return nil }
            members.formUnion(values)
        }
        guard !members.isEmpty, members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return members.sorted()
    }

    private func closedChoiceMember(_ expression: IRExpr) -> CompiledValue? {
        let value = expression.computation
        switch value.operation {
        case .value(let value): return value
        case .setLiteral:
            let members = value.children.compactMap(closedChoiceMember)
            return members.count == value.children.count ? .set(Set(members)) : nil
        case .tupleLiteral:
            let members = value.children.compactMap(closedChoiceMember)
            return members.count == value.children.count ? .tuple(members) : nil
        default: return nil
        }
    }

    private func choiceMemberHasExactIdentity(_ value: CompiledValue) -> Bool {
        switch value {
        case .integer, .boolean, .constant: true
        case .string(let text): TLAValue.canonicalSwiftString(text) == .string(text)
        case .tuple(let members): members.allSatisfy(choiceMemberHasExactIdentity)
        default: false
        }
    }

    /// Serialize a bijective, independent record comprehension without materializing a UNION of sets.
    private func cartesianRecordFields(_ expression: IRExpr) -> [(name: String, domain: IRExpr)]? {
        var body = expression.computation
        var domains: [BinderID: IRExpr] = [:]
        while true {
            let flattened: Bool
            if case .unionAll = body.operation {
                body = body.children[0].computation
                flattened = true
            } else {
                flattened = false
            }
            guard case .setMap(let binder) = body.operation,
                  domains[binder] == nil else { return nil }
            domains[binder] = body.children[1]
            body = body.children[0].computation
            if !flattened { break }
        }
        guard case .recordLiteral(let names) = body.operation,
              names.count == domains.count, names.count == body.children.count,
              Set(names).count == names.count,
              TLAExpressionSource.supportsRecord(.set, names: names) else { return nil }
        var fields: [(name: String, domain: IRExpr)] = []
        var used: Set<BinderID> = []
        for (name, value) in zip(names, body.children) {
            guard case .boundValue(let binder) = value.computation.operation,
                  let domain = domains[binder], used.insert(binder).inserted else { return nil }
            fields.append((name, domain))
        }
        var pending = Array(domains.values)
        while let domain = pending.popLast() {
            switch domain.operation {
            case .boundValue(let binder):
                if used.contains(binder) { return nil }
            case .value, .stateVariable, .integerRange, .convert:
                break
            // Moving a fallible domain outside an empty outer iteration can introduce an error.
            // Other operations can also hide lexical captures outside their expression children.
            default: return nil
            }
            pending.append(contentsOf: domain.children)
        }
        return fields
    }

    private func formalParameter(_ parameter: CompiledFormalParameter) throws -> String {
        switch parameter {
        case .value(let binder, _): return try binderName(binder)
        case .operator(let operation, let arity):
            return "\(try operatorName(operation))(\(Array(repeating: "_", count: arity).joined(separator: ", ")))"
        }
    }

    func variableName(_ id: VariableID) throws -> String {
        guard layout.variables.indices.contains(id.ordinal) else { throw missing("variable", id.ordinal) }
        return layout.variables[id.ordinal].formalName
    }

    func actionReference(_ id: ActionID, named operatorName: String? = nil) throws -> String {
        try actionReferenceSource(id, named: operatorName).description
    }

    func actionReferenceSource(_ id: ActionID, named operatorName: String? = nil) throws -> TLAExpressionSource {
        guard actions.indices.contains(id.ordinal) else { throw missing("action", id.ordinal) }
        let action = actions[id.ordinal]
        let callee = try TLAExpressionSource.reference(operatorName ?? action.renderedName)
        guard !action.bindings.isEmpty else { return callee }
        let parameters = try action.bindings.map { try binderName($0.binder) }
        let domains = try action.bindings.map { binding in
            try binding.literalMembers.map { try literalSource(.set(Set($0))) } ?? stateSource(binding.domain)
        }
        let bindings = Array(zip(parameters, domains))
        let application = try callee.applying(parameters.map(TLAExpressionSource.reference))
        if action.bindings.contains(where: { $0.literalMembers == nil }) {
            return try bindings.reversed().reduce(application) { result, binding in
                try result.quantified(.existential, name: binding.0, in: binding.1, spacedColon: false)
            }
        }
        return try application.quantified(.existential, bindings: bindings, spacedColon: false)
    }

    func binderName(_ id: BinderID) throws -> String {
        guard let name = bindings.binderName(binderSubstitution[id] ?? id) else { throw missing("binder", id.ordinal) }
        return name
    }

    func procedureName(_ id: ProcedureID) throws -> String {
        guard let procedure = layout.procedure(id) else { throw missing("procedure", id.ordinal) }
        return procedure.name
    }

    func controlLocationFormalName(_ id: ControlLocationID) throws -> String {
        guard let location = layout.controlLocation(id) else { throw missing("control location", id.ordinal) }
        return location.formalName
    }

    private func operatorName(_ id: OperatorID) throws -> String {
        guard let name = bindings.operatorName(id) else { throw missing("operator", id.ordinal) }
        return name
    }

    private func missing(_ kind: String, _ ordinal: Int) -> CompilationDiagnostic {
        .init(
            code: .unknownReference,
            stage: .rendering,
            path: "compiledRenderer.\(kind)[\(ordinal)]",
            expected: "a rendered declaration name",
            actual: "no declaration",
            nextSafeAction: "Compile the source model again before rendering."
        )
    }
}

/// Operand-delimited TLA+ syntax, independent of the expression representation.
extension CompiledOperation {
    /// Direct infix rendering after checked arithmetic and control have selected their lowering.
    var tlaInfixOperator: TLAInfixOperator? {
        switch self {
        case .add: .add
        case .subtract: .subtract
        case .multiply: .multiply
        case .modulo: .percent
        case .equal: .equal
        case .notEqual: .notEqual
        case .lessThan: .lessThan
        case .lessOrEqual: .lessThanOrEqual
        case .greaterThan: .greaterThan
        case .greaterOrEqual: .greaterThanOrEqual
        case .in: .member
        case .subset: .subsetOrEqual
        case .union: .union
        case .intersection: .intersection
        case .setDifference: .setDifference
        case .tupleConcatenate: .o
        case .integerRange: .range
        default: nil
        }
    }

    private var tlaOperandSyntax: (prefix: String, separator: String, suffix: String)? {
        if let op = tlaInfixOperator {
            return op == .range ? ("", op.rawValue, "") : ("(", " \(op.rawValue) ", ")")
        }
        if let name = tlaApplicationName { return (name + "(", ", ", ")") }
        return switch self {
        case .convert: ("(", "", ")")
        case .and: ("(IF ", " THEN ", " ELSE FALSE)")
        case .or: ("(IF ", " THEN TRUE ELSE ", ")")
        case .tupleDynamicAccess: ("", "[", "]")
        case .functionApply: ("", "[", "]")
        case .functionSet: ("[", " -> ", "]")
        case .negate: ("(-", "", ")")
        case .nextState: ("(", "", ")'")
        case .not: ("(~", "", ")")
        case .powerSet: ("SUBSET (", "", ")")
        case .unionAll: ("UNION ", "", "")
        case .domain: ("DOMAIN ", "", "")
        case .setLiteral: ("{", ", ", "}")
        case .tupleLiteral: ("<<", ", ", ">>")
        default: nil
        }
    }
}

/// A rendering instruction refers to an operand without owning another expression tree.
enum TLAExpressionPart: Equatable, Sendable {
    case text(String)
    case operand(Int)
}

extension CompiledOperation {
    func tlaSyntax(
        operandCount: Int,
        binderName: (BinderID) throws -> String,
        recordName: () -> String
    ) throws -> [TLAExpressionPart] {
        if let syntax = tlaOperandSyntax {
            var parts: [TLAExpressionPart] = [.text(syntax.prefix)]
            for index in 0..<operandCount {
                if index > 0 { parts.append(.text(syntax.separator)) }
                parts.append(.operand(index))
            }
            parts.append(.text(syntax.suffix))
            return parts
        }
        let parts: [TLAExpressionPart]
        switch self {
        case .stutteringStep:
            parts = [.text("(IF ("), .operand(0), .text(" = ("), .operand(0),
                .text(")') THEN TRUE ELSE "), .operand(1), .text(")")]
        case .ifThenElse:
            parts = [.text("(IF "), .operand(0), .text(" THEN "), .operand(1),
                .text(" ELSE "), .operand(2), .text(")")]
        case .tupleRemoving:
            parts = [.text("(SubSeq("), .operand(0), .text(", 1, ("), .operand(1),
                .text(" - 1)) \\o SubSeq("), .operand(0), .text(", ("), .operand(1),
                .text(" + 1), Len("), .operand(0), .text(")))")]
        case .tuplePrefix:
            parts = [.text("SubSeq("), .operand(0), .text(", 1, "), .operand(1), .text(")")]
        case .tupleReplacing:
            parts = [.text("["), .operand(0), .text(" EXCEPT !["), .operand(1), .text("] = "), .operand(2), .text("]")]
        case .tupleSwapping:
            // Both new values read the original sequence, so one EXCEPT exchanges the two elements.
            parts = [.text("["), .operand(0), .text(" EXCEPT !["), .operand(1), .text("] = "), .operand(0),
                .text("["), .operand(2), .text("], !["), .operand(2), .text("] = "), .operand(0),
                .text("["), .operand(1), .text("]]")]
        case .sequenceSelect(let binder):
            parts = [.text("SelectSeq("), .operand(0), .text(", LAMBDA \(try binderName(binder)): "),
                .operand(1), .text(")")]
        case .sequenceFromFunction:
            parts = [.operand(0)]
        case .setFilter(let binder):
            parts = [.text("{\(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text("}")]
        case .setMap(let binder):
            parts = [.text("{"), .operand(0), .text(" : \(try binderName(binder)) \\in "), .operand(1), .text("}")]
        case .tupleAccess(let index):
            parts = [.operand(0), .text("[\(index)]")]
        case .recordLiteral(let fields):
            guard fields.count == operandCount else {
                throw CompiledValueType.diagnostic("rendering.record", "each record field requires one operand")
            }
            if !TLAExpressionSource.supportsRecord(.literal, names: fields) {
                let key = recordName()
                if fields.isEmpty { return [.text("[\(key) \\in {} |-> TRUE]")] }
                let values = recordName()
                let result = recordName()
                let domain = fields.map { TLAValue.string($0).description }.joined(separator: ", ")
                // Evaluate each operand once before field selection can make the function lazy.
                var record: [TLAExpressionPart] = [.text("(CHOOSE \(result) \\in {[\(key) \\in {\(domain)} |-> CASE ")]
                for (index, field) in fields.enumerated() {
                    if index > 0 { record.append(.text(" [] ")) }
                    record.append(.text("(\(key) = \(TLAValue.string(field))) -> \(values)[\(index + 1)]"))
                }
                record.append(.text("] : \(values) \\in {<<"))
                for index in fields.indices {
                    if index > 0 { record.append(.text(", ")) }
                    record.append(.operand(index))
                }
                record.append(.text(">>}} : TRUE)"))
                return record
            }
            var record: [TLAExpressionPart] = [.text("[")]
            for (index, field) in fields.enumerated() {
                if index > 0 { record.append(.text(", ")) }
                record += [.text("\(field) |-> "), .operand(index)]
            }
            record.append(.text("]"))
            parts = record
        case .variantLiteral(let declared):
            return try Self.recordLiteral(declared.recordFieldNames).tlaSyntax(
                operandCount: operandCount, binderName: binderName, recordName: recordName)
        case .recordAccess(let field):
            parts = [.text("("), .operand(0), .text(isTLARecordFieldName(field)
                ? ").\(field)" : ")[\(TLAValue.string(field))]")]
        case .functionLiteral(let binder):
            parts = [.text("[\(try binderName(binder)) \\in "), .operand(0), .text(" |-> "), .operand(1), .text("]")]
        case .except:
            parts = [.text("["), .operand(0), .text(" EXCEPT !["), .operand(1), .text("] = "), .operand(2), .text("]")]
        case .forAll(let binder):
            parts = [.text("(\\A \(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text(")")]
        case .exists(let binder):
            parts = [.text("(\\E \(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text(")")]
        case .choose(let binder):
            parts = [.text("(CHOOSE \(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text(")")]
        case .letValue(let binder, _):
            parts = [.text("(LET \(try binderName(binder)) == "), .operand(0), .text(" IN "), .operand(1), .text(")")]
        default:
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                path: "compiledRenderer.operation", expected: "an operand syntax template",
                actual: String(describing: self), nextSafeAction: "Check operation lowering before rendering.")
        }
        return parts
    }
}

extension IRExpr {
    /// Whether the expression holds a sequence fold, outside the bodies of the functions it calls.
    var containsFold: Bool {
        var pending = [self]
        while let expression = pending.popLast() {
            if case .foldFunction = expression.operation { return true }
            pending += expression.children
        }
        return false
    }
}

import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

private let nativeBoolType = "SwiftTLA.TLAValue.BooleanLiteralType"

struct NativeTraversalSeedExpansion: Sendable {
    struct Push: Sendable {
        let source: String
        let position: Int
        let expanded: Bool
    }

    let countFloor: Int
    let lastIndex: String
    let prefixDrop: Int
    let localExpandedPosition: Int
    let pushes: [Push]
    let returnedSlots: [Int]
}

private func words(_ syntax: some SyntaxProtocol) -> [String] {
    syntax.tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .endOfFile }.map(\.text)
}
private func matches(_ actual: [String], _ expected: String) -> Bool {
    actual == words(Parser.parse(source: expected))
}

struct NativeTraversalSeedSequenceRuntime {
    let prefixFloor: Int
    let elementMinimum: Int
    let elementOffset: Int
}

func decodeTraversalSeedSequenceRuntime(_ operations: String) throws -> NativeTraversalSeedSequenceRuntime {
    let failure = CompilationDiagnostic(
        code: .unsupportedGeneratedValueShape, stage: .validation,
        path: "native.traversal.operations.sequenceAppend",
        expected: "the reviewed Array copy, append, and return",
        actual: "a different or missing stack append implementation",
        nextSafeAction: "Review the sequenceAppend proof interpretation against the runtime implementation."
    )
    let runtime = Parser.parse(source: operations)
    let operationOwners = runtime.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
        .filter { $0.name.text == "_NativeMachineOperations" }
    guard !runtime.hasError, !operations.utf8.contains(0), operationOwners.count == 1,
          let owner = operationOwners.first else { throw failure }
    let appendHelpers = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == "sequenceAppend" }
    // Reviewed Array.append interpretation: retain each old cell and write the new cell at the old count.
    guard appendHelpers.count == 1, let helper = appendHelpers.first,
          matches(words(helper), """
              public static func sequenceAppend<Element: Sendable>(_ sequence: [Element], _ element: Element) -> [Element] {
                  var result = sequence
                  result.append(element)
                  return result
              }
              """) else { throw failure }

    let prefixHelpers = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == "sequencePrefix" }
    guard prefixHelpers.count == 1, let prefix = prefixHelpers.first,
          let returned = prefix.body?.statements.last?.item.as(ReturnStmtSyntax.self),
          let array = returned.expression?.as(FunctionCallExprSyntax.self),
          let slice = array.arguments.first?.expression.as(FunctionCallExprSyntax.self),
          let maximum = slice.arguments.first?.expression.as(FunctionCallExprSyntax.self),
          let floor = maximum.arguments.first?.expression.as(IntegerLiteralExprSyntax.self),
          let lowerBound = Int(floor.literal.text), lowerBound == 0,
          matches(words(prefix), """
              public static func sequencePrefix<Element: Sendable>(_ sequence: [Element], length: Int) throws -> [Element] {
                  guard length <= sequence.count else {
                      throw NativeMachineEvaluationError.indexOutOfBounds(index: length, count: sequence.count)
                  }
                  return Array(sequence.prefix(Swift.max(\(lowerBound), length)))
              }
              """) else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.traversal.operations.sequencePrefix",
            expected: "the reviewed length guard and zero-clamped leading Array prefix",
            actual: "a different or missing stack prefix implementation",
            nextSafeAction: "Review the sequencePrefix proof interpretation against the runtime implementation."
        )
    }
    let elementHelpers = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == "sequenceElement" }
    guard elementHelpers.count == 1, let element = elementHelpers.first,
          let condition = element.body?.statements.first?.item.as(GuardStmtSyntax.self),
          let minimumExpr = condition.conditions.first?.condition.as(SequenceExprSyntax.self),
          let minimumToken = minimumExpr.elements.last?.as(IntegerLiteralExprSyntax.self),
          let minimum = Int(minimumToken.literal.text), minimum == 1,
          let result = element.body?.statements.last?.item.as(ReturnStmtSyntax.self),
          let access = result.expression?.as(SubscriptCallExprSyntax.self),
          let index = access.arguments.first?.expression.as(SequenceExprSyntax.self),
          let offsetToken = index.elements.last?.as(IntegerLiteralExprSyntax.self),
          let offset = Int(offsetToken.literal.text), offset == 1,
          matches(words(element), """
              public static func sequenceElement<Element: Sendable>(_ sequence: [Element], at index: Int) throws -> Element {
                  guard index >= \(minimum), index <= sequence.count else {
                      throw NativeMachineEvaluationError.indexOutOfBounds(index: index, count: sequence.count)
                  }
                  return sequence[index - \(offset)]
              }
              """) else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.traversal.operations.sequenceElement",
            expected: "the reviewed one-based bounds and zero-based Array subscript",
            actual: "a different or missing stack element implementation",
            nextSafeAction: "Review the sequenceElement proof interpretation against the runtime implementation."
        )
    }
    return .init(prefixFloor: lowerBound, elementMinimum: minimum, elementOffset: offset)
}

/// Bind the compiler seed's checked stack operations and ordered tuple operands to the actual native visitor.
func decodeGeneratedTraversalSeedOutput(_ declarations: [DeclSyntax]) throws -> NativeTraversalSeedExpansion {
    func fail(_ path: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.traversal." + path,
            expected: "the generated typed stack operation and its lexical operands",
            actual: "a different or incomplete compiler stack action",
            nextSafeAction: "Regenerate the compiler stack seed output."
        )
    }

    func function(named name: String, arity: Int? = nil, firstLabel: String? = nil) throws -> FunctionDeclSyntax {
        let functions = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }.filter {
            let parameters = $0.signature.parameterClause.parameters
            return $0.name.text == name
                && (arity == nil || parameters.count == arity)
                && (firstLabel == nil || parameters.first?.firstName.text == firstLabel)
        }
        guard functions.count == 1, let declaration = functions.first, !declaration.hasError else {
            throw fail(name)
        }
        return declaration
    }

    let visitor = try function(named: "_visitUpdates0")
    let actions = try OrderedIntTraversalPass.spec.compile().semantics.behavior.actions
    guard actions.count == 1, let action = actions.first, action.id.ordinal == 0 else { throw fail("expand") }
    try verifyGeneratedSuccessorOutput(DeclSyntax(try function(named: "_visitSuccessors0")), body: action.body,
        actionID: 0, parameters: "", arguments: "", configurationParameters: "", configurationArguments: "")
    let dispatch = try function(named: "_visitSuccessors", arity: 3, firstLabel: "for")
    let collected = try function(named: "_successors", arity: 2, firstLabel: "for")
    let context = try function(named: "_successors", arity: 1, firstLabel: "for")
    let successors = try function(named: "successors", arity: 1, firstLabel: "for")
    guard matches(words(dispatch), """
        private func _visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>?,
            _ visit: (Snapshot) throws -> Void) throws -> [NativeMachineEvaluationError] {
            switch action { case .expand: return try Self._visitSuccessors0(from: _execution, checking: &context, visit) }
        }
        """), matches(words(collected), """
        private func _successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>?) throws -> [Snapshot] {
            var result: [Snapshot] = []
            let failures = try _visitSuccessors(for: action, checking: &context) { SwiftTLA._appendNativeOutcome(&result, $0) }
            if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            return result
        }
        """), matches(words(context), """
        private func _successors(for action: Action) throws -> [Snapshot] {
            var context: CheckingContext<CheckingRegisters>?
            return try _successors(for: action, checking: &context)
        }
        """), matches(words(successors), """
        public func successors(for action: Action) throws -> [Self] {
            try _successors(for: action).map { execution in return Self(execution: execution) }
        }
        """) else { throw fail("dispatch") }
    let intType = nativeIntTypeTokens.joined()
    let frameType = "Pair<\(intType), \(nativeBoolType)>"
    let stackType = "[\(frameType)]"
    let fields = ["pending", "leftChild", "rightChild"]
    let returnedSlots = try nativeUpdateSnapshotSlots(declarations.compactMap { $0.as(StructDeclSyntax.self) },
        fields: fields.enumerated().map { ordinal, name in
            (name, "_value_\(name)_\(ordinal)", ordinal == 0 ? stackType : intType)
        })
    let prefix = "SwiftTLA._NativeMachineOperations."
    let stack = "state.state.pending"
    let size = "(\(stack).count)"
    let last = """
        (try { () throws -> \(frameType) in
            let _sequenceValue = \(stack)
            let _sequenceIndex = \(size)
            return try \(prefix)sequenceElement(_sequenceValue, at: _sequenceIndex)
        }())
        """
    func previous(dropping drop: Int) -> String {
        """
            (try { () throws -> \(stackType) in
                let _sequenceValue = \(stack)
                let _prefixLength = (try { () throws -> \(intType) in
                    let _arithmetic0: \(intType) = \(size)
                    let _arithmetic1: \(intType) = \(drop)
                    let _arithmetic2: \(intType) = try \(prefix)subtract(_arithmetic0, _arithmetic1)
                    return _arithmetic2
                }())
                return try \(prefix)sequencePrefix(_sequenceValue, length: _prefixLength)
            }())
            """
    }
    func append(_ sequence: String, first: String, second: Bool) -> String {
        """
        (try { () throws -> \(stackType) in
            let _sequenceValue: \(stackType) = \(sequence)
            let _appendedValue: \(frameType) = \(frameType)(first: \(first), second: \(second))
            return \(prefix)sequenceAppend(_sequenceValue, _appendedValue)
        }())
        """
    }
    func pushRows(in expression: ExprSyntax, frame: String) -> [NativeTraversalSeedExpansion.Push]? {
        var pending = [Syntax(expression)]
        var rows: [NativeTraversalSeedExpansion.Push] = []
        while let syntax = pending.popLast() {
            if let declaration = syntax.as(VariableDeclSyntax.self), declaration.bindings.count == 1,
               let binding = declaration.bindings.first,
               binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_appendedValue" {
                guard let pair = binding.initializer?.value.as(FunctionCallExprSyntax.self),
                      matches(words(pair.calledExpression), frameType), pair.arguments.count == 2,
                      let first = pair.arguments.first, first.label?.text == "first",
                      let flag = pair.arguments.last, flag.label?.text == "second",
                      let expanded = flag.expression.as(BooleanLiteralExprSyntax.self) else { return nil }
                let operand = words(first.expression)
                if matches(operand, "\(frame).first") {
                    rows.append(.init(source: "local", position: 1, expanded: expanded.literal.text == "true"))
                } else if operand.count == 5, operand.starts(with: ["state", ".", "state", "."]),
                          let field = operand.last, ["leftChild", "rightChild"].contains(field) {
                    rows.append(.init(source: field, position: 0, expanded: expanded.literal.text == "true"))
                } else {
                    return nil
                }
            } else {
                pending.append(contentsOf: syntax.children(viewMode: .sourceAccurate).reversed())
            }
        }
        return rows.count == 3 ? rows : nil
    }
    func integer(after anchor: [String], in tokens: [String]) -> Int? {
        let matches = tokens.indices.filter { index in
            let end = index + anchor.count
            return end < tokens.count && tokens[index..<end].elementsEqual(anchor)
        }
        guard matches.count == 1, let index = matches.first else { return nil }
        let token = tokens[index + anchor.count]
        guard let value = Int(token), value >= 0, String(value) == token else { return nil }
        return value
    }

    func unexpanded(_ frame: String, _ tokens: [String]) -> Bool {
        let names = tokens.indices.dropLast().compactMap { index -> String? in
            guard tokens[index] == "func" else { return nil }
            let name = tokens[index + 1]
            guard name.hasPrefix("_predicate"),
                  Int(name.dropFirst("_predicate".count)).map({ $0 >= 0 }) == true else { return nil }
            return name
        }
        guard names.count == 2, names[0] != names[1] else { return false }
        let predicate = names[0], operand = names[1]
        return matches(tokens, """
            guard (try { () throws -> \(nativeBoolType) in
                func \(predicate)() throws -> \(nativeBoolType) {
                    return try \(prefix)booleanNot { try \(operand)() }
                }
                func \(operand)() throws -> \(nativeBoolType) { return \(frame).second }
                return try \(predicate)()
            }()) else { return [] }
            """)
    }
    let body = Array(visitor.body?.statements ?? [])
    guard body.count == 4, let handler = body[1].item.as(DoStmtSyntax.self),
          matches(words(visitor), """
            private static func _visitUpdates0(from state: Snapshot, checking context: inout CheckingContext<CheckingRegisters>?,
                _ _emit: (_Updates) throws -> Void) throws -> [NativeMachineEvaluationError] {
                var updates = _Updates()
                do { \(handler.body.statements.description) }
                catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure { return [failure] }
                try _emit(updates)
                return []
            }
            """) else { throw fail("entry") }

    let steps = Array(handler.body.statements)
    func capture(_ statement: CodeBlockItemSyntax) throws -> (name: String, rhs: ExprSyntax) {
        guard let declaration = statement.item.as(VariableDeclSyntax.self),
              declaration.bindings.count == 1, let binding = declaration.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let rhs = binding.initializer?.value,
              matches(words(statement), "let \(name) = \(rhs)") else { throw fail("capture") }
        return (name, rhs)
    }
    guard steps.count == 5,
          let floor = integer(after: words(Parser.parse(source: "\(size) >")), in: words(steps[0])),
          matches(words(steps[0]), "guard (\(size) > \(floor)) else { return [] }")
    else { throw fail("nonempty") }
    let frame = try capture(steps[1])
    guard matches(words(frame.rhs), last), unexpanded(frame.name, words(steps[2])) else { throw fail("last") }
    let stackValue = try capture(steps[3])
    guard frame.name != stackValue.name,
          let drop = integer(after: words(Parser.parse(source: "let _arithmetic1: \(intType) =")), in: words(stackValue.rhs)),
          let pushes = pushRows(in: stackValue.rhs, frame: frame.name) else { throw fail("append") }
    let replacement = pushes.reduce(previous(dropping: drop)) { sequence, row in
        let source = row.position == 1 ? "\(frame.name).first" : "state.state.\(row.source)"
        return append(sequence, first: source, second: row.expanded)
    }
    guard matches(words(stackValue.rhs), replacement),
          matches(words(steps[4]), "updates._value_pending_0 = \(stackValue.name)") else { throw fail("write") }
    return .init(countFloor: floor, lastIndex: "count", prefixDrop: drop, localExpandedPosition: 2,
                 pushes: pushes, returnedSlots: returnedSlots)
}

struct NativeTraversalSeedInitialization: Sendable, Equatable {
    let leftChild: Int
    let rightChild: Int
}

/// Read the typed literal slots and check how the unselected initial branch returns them.
func decodeGeneratedTraversalSeedInitialization(_ declarations: [DeclSyntax]) throws -> NativeTraversalSeedInitialization {
    func invalid(_ field: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.traversal.initial." + field,
            expected: "the checked typed stack initializer and its exact returned slots",
            actual: "a different or incomplete compiler seed initializer",
            nextSafeAction: "Regenerate the compiler stack seed output."
        )
    }
    func words(_ syntax: some SyntaxProtocol) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .endOfFile }.map(\.text)
    }
    func matches(_ syntax: some SyntaxProtocol, _ expected: String) -> Bool {
        words(syntax) == words(Parser.parse(source: expected))
    }

    let indices = declarations.indices.filter {
        declarations[$0].as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
    }
    guard indices.count == 1, let initialIndex = indices.first,
          let initial = declarations[initialIndex].as(FunctionDeclSyntax.self), !initial.hasError,
          let branchItem = initial.body?.statements.dropFirst(4).first?.item,
          let attempt = branchItem.as(TryExprSyntax.self)
              ?? branchItem.as(ExpressionStmtSyntax.self)?.expression.as(TryExprSyntax.self),
          let branch = attempt.expression.as(FunctionCallExprSyntax.self),
          let original = branch.arguments.first?.expression.as(ClosureExprSyntax.self) else {
        throw invalid("entry")
    }
    try verifyGeneratedInitialConstruction(Array(declarations[initialIndex...]), configured: false)

    let intType = nativeIntTypeTokens.joined()
    let frameType = "Pair<\(intType), \(nativeBoolType)>"
    let stackType = "[\(frameType)]"
    let functions = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }
    func projection(_ type: String, returning value: String) throws -> String {
        let matchesBody = functions.filter { function in
            let name = function.name.text
            return name.hasPrefix("_nativeFormalValue") && matches(function, """
                private static func \(name)(_ value: \(type)) throws -> SwiftTLA.TLAValue { return \(value) }
                """)
        }
        guard matchesBody.count == 1, let name = matchesBody.first?.name.text,
              functions.filter({ $0.name.text == name }).count == 1 else { throw invalid("projection") }
        return "OrderedIntTraversalPass." + name
    }
    let projectFrame = try projection(frameType, returning:
        "SwiftTLA.TLAValue.tuple([SwiftTLA._nativeFormalInt(value.first), SwiftTLA.TLAValue.bool(value.second)])")
    let projectStack = try projection(stackType, returning:
        "SwiftTLA.TLAValue.tuple(try value.map { (element) throws -> SwiftTLA.TLAValue in try \(projectFrame)(element) })")
    let fields = ["pending", "leftChild", "rightChild"]
    let slots = fields.enumerated().map { "_value_\($0.element)_\($0.offset)" }
    let types = [stackType, intType, intType]
    var current = original.statements
    var literals = [String]()
    for (index, slot) in slots.enumerated() {
        guard current.count == 5,
              let local = current.dropFirst(2).first?.item.as(VariableDeclSyntax.self),
              local.bindings.count == 1, let binding = local.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == slot,
              let value = binding.initializer?.value, let selectionItem = current.last?.item,
              let selection = selectionItem.as(IfExprSyntax.self)
                  ?? selectionItem.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) else {
            throw invalid(fields[index])
        }
        let literal = words(value).joined()
        if index == 0 {
            guard matches(value, "[]") || matches(value, "\(stackType)()") else {
                throw invalid(fields[index])
            }
        } else {
            guard let integer = Int(literal), String(integer) == literal else {
                throw invalid(fields[index])
            }
        }
        literals.append(literal)
        current = selection.body.statements
    }

    let arguments = zip(fields, slots).map { field, slot in "\(field): \(slot)" }.joined(separator: ", ")
    var body = "SwiftTLA._appendNativeOutcome(&result, Snapshot(state: State(\(arguments))))"
    for index in fields.indices.reversed() {
        let captures = slots.prefix(index).joined(separator: ", ")
        let entries = slots.indices.prefix(index).map { ordinal in
            let slot = slots[ordinal]
            let value = ordinal == 0
                ? "try \(projectStack)(\(slot))"
                : "SwiftTLA._nativeFormalInt(\(slot))"
            return "SwiftTLA._nativeFormalProjectionEntry(Self.__swifttlaFormalProjectionTokens, at: \(ordinal), value: \(value))"
        }.joined(separator: ", ")
        let capture = captures.isEmpty ? "" : "[\(captures)] in "
        let field = fields[index]
        let slot = slots[index]
        let selection = index == 0 ? "_selectedInitial == nil || _selectedInitial!.\(field) == \(slot)"
            : "SwiftTLA._nativeIntInitialMatches(_selectedInitial?.\(field), \(slot))"
        body = """
            evaluatingInitialBindings = { \(capture)try SwiftTLA._nativeFormalProjection([\(entries)]) }
            evaluatingInitializerOrdinal = \(index)
            let \(slot): \(types[index]) = \(literals[index])
            evaluatingInitializerOrdinal = nil
            if \(selection) { \(body) }
            """
    }
    guard matches(initial, """
        private static func _initialStates(_selectedInitial: State? = nil) throws -> SwiftTLA.InitialEvaluationOutcomes<Snapshot> {
            var result: [Snapshot] = []
            var failures: [SwiftTLA.InitialEvaluationFailure] = []
            var evaluatingInitializerOrdinal: \(intType)?
            var evaluatingInitialBindings: @Sendable () throws -> SwiftTLA.TLAStateProjection = {
                try SwiftTLA._nativeFormalProjection([])
            }
            try SwiftTLA._visitNativeInitialBranch({ \(body) }, onEvaluationFailure: { failure in
                SwiftTLA._appendNativeOutcome(&failures, SwiftTLA._nativeInitialFailure(
                    evaluatingInitializerOrdinal, failure: failure, projectingBefore: evaluatingInitialBindings))
            })
            return SwiftTLA._nativeInitialOutcomes(states: result, failures: failures)
        }
        """) else { throw invalid("assembly") }

    let structs = declarations.compactMap { $0.as(StructDeclSyntax.self) }
    let snapshots = structs.filter { $0.name.text == "Snapshot" }
    let states = structs.filter { $0.name.text == "State" }
    guard snapshots.count == 1, let snapshot = snapshots.first, states.count == 1, let state = states.first,
          matches(snapshot, "public struct Snapshot: Hashable, Sendable { public let state: State }") else {
        throw invalid("snapshot")
    }
    let fieldsAndConstructors = state.memberBlock.members.map(\.decl).filter { declaration in
        declaration.as(VariableDeclSyntax.self)?.modifiers.contains { $0.name.text == "static" } != true
    }
    let storage = fields.indices.map { "public let \(fields[$0]): \(types[$0])" }.joined(separator: "\n")
    let inputs = fields.indices.map { "\(fields[$0]) _value\($0): \(types[$0])" }.joined(separator: ", ")
    let assigns = fields.indices.map { "self.\(fields[$0]) = _value\($0)" }.joined(separator: "\n")
    let syntax = Parser.parse(source: """
        struct Checked {
            \(storage)
            public init(\(inputs)) { \(assigns) }
        }
        """).statements.first?.item.as(StructDeclSyntax.self)?.memberBlock.members
    guard let syntax, fieldsAndConstructors.map({ words($0) }) == syntax.map({ words($0.decl) })
    else { throw invalid("state") }

    let constructors = declarations.compactMap { $0.as(InitializerDeclSyntax.self) }.filter {
        $0.signature.parameterClause.parameters.first?.firstName.text == "execution"
    }
    let properties = declarations.compactMap { $0.as(VariableDeclSyntax.self) }
    func property(named name: String, matching expected: String) -> Bool {
        let found = properties.filter {
            $0.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name }
        }
        return found.count == 1 && found.first.map { matches($0, expected) } == true
    }
    guard constructors.count == 1, let constructor = constructors.first,
          matches(constructor, "private init(execution: Snapshot) { _execution = execution }"),
          property(named: "_execution", matching: "private var _execution: Snapshot"),
          property(named: "state", matching: "public var state: State { _execution.state }"),
          let left = Int(literals[1]), let right = Int(literals[2]) else { throw invalid("returnedState") }
    return .init(leftChild: left, rightChild: right)
}

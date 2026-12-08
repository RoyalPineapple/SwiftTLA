import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport

extension NativeSwiftEmitter {
    var hasRandomSubsetInitializer: Bool {
        program.behavior.initializations.contains { initialization in
            guard case .memberOf(let expression) = initialization.initialization else { return false }
            if case .randomSubset = expression.computation.operation { return true }
            return false
        }
    }

    private mutating func machineStateDeclarations(
        configurationParameters: String, configurationArguments: String
    ) throws -> [DeclSyntax] {
        let api = model.api
        let appendedParameters = configurationParameters.isEmpty ? "" : ", \(configurationParameters)"
        let appendedArguments = configurationArguments.isEmpty ? "" : ", \(configurationArguments)"
        var declarations: [DeclSyntax] = []
        declarations += try configurationDeclarations()
        declarations += try propertyIdentityDeclarations()
        declarations += try validationDeclarations()
        let hiddenVariables = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
        let snapshotLayout = try snapshotEqualityLayout()
        let fields = snapshotLayout.hidden.map { "let \($0.name): \($0.type)" }.joined(separator: "\n")
        let registers = program.layout.checkingRegisters
        let registerNames = GeneratedMachineAPI.generatedIdentifiers(registers.map { $0.reference.name }, fallback: "register")
        let registerFields = try zip(registers, registerNames).map { register, name in
            "public var \(name): \(try swiftType(program.checkingRegisterTypes[register.id]!))"
        }.joined(separator: "\n")
        let registerInitializers = try zip(registers, registerNames).map { register, name in
            "\(name): \(try expression(program.behavior.checkingRegisterInitializations[register.id]!))"
        }.joined(separator: ", ")
        let configurationComparison: String
        if program.layout.parameters.isEmpty {
            configurationComparison = "true"
        } else if model.projectedConfigurationFields.isEmpty {
            configurationComparison = "configuration == other.configuration"
        } else {
            configurationComparison = """
            guard let left = try? configuration.formalParameters(),
                  let right = try? other.configuration.formalParameters() else { return false }
            return left == right
            """
        }
        var machineDeclarations = try nativeDeclarations("""
        public struct CheckingRegisters: Sendable {
            \(registerFields)
        }
        public func initialCheckingRegisters() throws -> CheckingRegisters {
            return CheckingRegisters(\(registerInitializers))
        }
        public func visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>,
                                    _ visit: (Action, Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var run: CheckingContext<CheckingRegisters>? = context
            defer { context = run! }
            return try _visitSuccessors(checking: &run, visit)
        }
        public func visitValidationOutcomes(checking context: inout CheckingContext<CheckingRegisters>,
                                            _ visit: (Action, Self) throws -> \(nativeBoolType),
                                            onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var run: CheckingContext<CheckingRegisters>? = context
            defer { context = run! }
            return try _visitSuccessors(checking: &run, visit, onEvaluationFailure: onEvaluationFailure)
        }
        public struct Snapshot: Hashable, Sendable {
            public let state: State
            \(fields)
        }
        private var _execution: Snapshot
        """)
        guard let snapshotIndex = machineDeclarations.firstIndex(where: {
            $0.as(StructDeclSyntax.self)?.name.text == "Snapshot"
        }) else { throw unsupported("missing snapshot declaration") }
        var snapshotDeclarations = [machineDeclarations[snapshotIndex]]
        try addStructuralIdentity(to: &snapshotDeclarations, fields: hiddenVariables.map {
            (name: variable($0.id), type: program.variableTypes[$0.id]!)
        }, includingPublicState: true)
        machineDeclarations[snapshotIndex] = snapshotDeclarations[0]
        try verifyGeneratedSnapshotOutput(machineDeclarations[snapshotIndex], layout: snapshotLayout)
        guard let validationIndex = machineDeclarations.firstIndex(where: {
            $0.as(FunctionDeclSyntax.self)?.name.text == "visitValidationOutcomes"
        }) else { throw unsupported("missing visitValidationOutcomes declaration") }
        if let source = model.directCopySource {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(source).base64EncodedString()
            var pieces: [TriviaPiece] = [
                .newlines(1), .lineComment("// SwiftTLA.DirectCopySource.v1 " + encoded), .newlines(1)
            ]
            if let lexical = model.directCopyLexicalSource {
                let encodedLexical = try encoder.encode(lexical).base64EncodedString()
                pieces += [.lineComment("// SwiftTLA.DirectCopyLexicalSource.v1 " + encodedLexical), .newlines(1)]
            }
            let receipt = Trivia(pieces: pieces)
            machineDeclarations[validationIndex].leadingTrivia =
                receipt + machineDeclarations[validationIndex].leadingTrivia
        }
        try verifyGeneratedValidationDelegationOutput(machineDeclarations[validationIndex])
        declarations += machineDeclarations
        declarations += try nativeDeclarations("""
        private init(execution: Snapshot\(appendedParameters)) {
            _execution = execution
            \(program.layout.parameters.isEmpty ? "" : "self.configuration = configuration")
        }
        """)
        if hiddenVariables.isEmpty {
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            public static func _machineForRefinement(_ state: State\(appendedParameters)) -> Self {
                Self(execution: Snapshot(state: state)\(appendedArguments))
            }
            """)
        }
        declarations += try nativeDeclarations("""
        public func describeForReport(_ snapshot: Snapshot) -> \(nativeStringType) { snapshot.state._nativeReportFields }
        public func hasSameConfiguration(as other: Self) -> \(nativeBoolType) {
            \(configurationComparison)
        }
        """)
        let stateFields = try api.variables.map { variable in
            "public let \(variable.swiftIdentifier): \(try swiftType(program.variableTypes[variable.id]!))"
        }.joined(separator: "\n")
        let stateParameters = try api.variables.map { variable in
            "\(variable.swiftIdentifier) _value\(variable.id.ordinal): \(try swiftType(program.variableTypes[variable.id]!))"
        }.joined(separator: ", ")
        let stateAssignments = api.variables.map { "self.\($0.swiftIdentifier) = _value\($0.id.ordinal)" }.joined(separator: "\n")
        let stateDisplayNames = api.variables.map { variable in
            let declaration = program.layout.variables[variable.id.ordinal]
            return "\\State.\(variable.swiftIdentifier): \(String(reflecting: declaration.displayLabel ?? declaration.declaration.name))"
        }.joined(separator: ",\n")
        let stateFormalNames = api.variables.map { variable in
            let declaration = program.layout.variables[variable.id.ordinal]
            return "\\State.\(variable.swiftIdentifier): .init(swiftName: \(String(reflecting: variable.swiftIdentifier)), formalName: \(String(reflecting: declaration.formalName)))"
        }.joined(separator: ",\n")
        var stateDeclarations = try nativeDeclarations("""
        public struct State: Hashable, GeneratedModelFields {
            \(stateFields)
            public static var displayNames: [PartialKeyPath<State>: \(nativeStringType)] {
                [\(stateDisplayNames.isEmpty ? ":" : stateDisplayNames)]
            }
            public static var fieldIdentities: [PartialKeyPath<State>: GeneratedModelFieldIdentity] {
                [\(stateFormalNames.isEmpty ? ":" : stateFormalNames)]
            }
            public init(\(stateParameters)) {
                \(stateAssignments)
            }
        }
        public var state: State { _execution.state }
        public var snapshot: Snapshot { _execution }
        """)
        try addStructuralIdentity(to: &stateDeclarations, fields: api.variables.map {
            (name: $0.swiftIdentifier, type: program.variableTypes[$0.id]!)
        })
        try verifyGeneratedStateConstructorOutput(stateDeclarations.first, fields: try api.variables.map {
            (name: $0.swiftIdentifier, type: try swiftType(program.variableTypes[$0.id]!),
             ordinal: $0.id.ordinal, formalName: program.layout.variables[$0.id.ordinal].formalName)
        })
        if let state = model.authoredHeader?.state {
            if state != "State" { declarations += try nativeDeclarations("public typealias State = \(state)") }
            declarations += stateDeclarations.dropFirst()
        } else {
            declarations += stateDeclarations
        }
        return declarations
    }

    mutating func machineMembers(nested: Bool = false) throws -> [DeclSyntax] {
        var declarations = try machineBody(nested: nested)
        if !nested {
            declarations += actorMembers()
            if !program.layout.controlLocations.isEmpty {
                declarations += try nativeDeclarations("""
                @_documentation(visibility: internal)
                public enum _ControlLocation: \(nativeIntType), Hashable, Sendable {
                    \(program.layout.controlLocations.map { "case location\($0.id.ordinal) = \($0.id.ordinal)" }.joined(separator: "\n"))
                }
                """)
            }
            declarations += try valueTypeDeclarations()
        }
        declarations += try sharedHelperDeclarations()
        return declarations
    }

    private mutating func machineBody(nested: Bool) throws -> [DeclSyntax] {
        let api = model.api
        let configurationParameters = machineParameters
        let configurationArguments = machineArguments
        let appendedParameters = configurationParameters.isEmpty ? "" : ", \(configurationParameters)"
        let appendedArguments = configurationArguments.isEmpty ? "" : ", \(configurationArguments)"
        var declarations = try machineStateDeclarations(configurationParameters: configurationParameters,
            configurationArguments: configurationArguments)
        declarations += try formalProjectionDeclarations()
        declarations += try actionDeclarations()
        declarations += try updateDeclarations()
        var initialization = try initialDeclarations(parameters: configurationParameters, arguments: configurationArguments)
        if let source = model.stackSeedSource {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let receipt = try encoder.encode(source).base64EncodedString()
            initialization[0].leadingTrivia = .lineComment("// SwiftTLA.OrderedIntStackSeedSource.v1 " + receipt)
                + .newline + initialization[0].leadingTrivia
        }
        declarations += initialization
        let emittedActionIDs = Set(api.actions.map(\.compiledAction)).union(enabledActionIDs)
        if !emittedActionIDs.isEmpty {
            declarations += try nativeDeclarations("""
            private struct _StopSuccessorTraversal: Error {
                let cause: (any Error)?
                init(cause: (any Error)? = nil) { self.cause = cause }
            }
            """)
        }
        var collections: [ActionID: (helper: DeclSyntax, mutation: NativeCollectionCommit)] = [:]
        for action in program.behavior.actions where emittedActionIDs.contains(action.id) {
            let implementation = try actionImplementation(action, configurationParameters: appendedParameters)
            declarations.append(implementation.declaration)
            if let mutation = implementation.mutation {
                collections[action.id] = (implementation.declaration, mutation)
            }
        }
        declarations += try enabledDeclarations(configurationParameters: appendedParameters, configurationArguments: appendedArguments,
            collectionActions: Set(collections.keys))
        try appendPublicActionMembers(to: &declarations, parameters: appendedParameters, arguments: appendedArguments, collections: collections)
        declarations += try propertyDeclarations(configurationParameters: appendedParameters)
        declarations += try refinementDeclarations(nested: nested)
        return declarations
    }

    private mutating func appendPublicActionMembers(
        to declarations: inout [DeclSyntax], parameters appendedParameters: String, arguments appendedArguments: String,
        collections: [ActionID: (helper: DeclSyntax, mutation: NativeCollectionCommit)]
    ) throws {
        let api = model.api
        var collectionActions: [NativeCollectionCommitRoute] = []
        for apiAction in api.actions {
            let action = program[apiAction.compiledAction]
            let commit = collections[action.id]
            if let commit {
                collectionActions.append((apiAction.swiftIdentifier, action, commit.mutation, commit.helper))
            }
            declarations.append(try successorFunction(action, api: apiAction, configurationParameters: appendedParameters,
                configurationArguments: appendedArguments, usesCollectionCommit: commit != nil))
        }
        declarations += try dispatchDeclarations(configurationArguments: appendedArguments)
        if !api.actions.isEmpty {
            let routes = collectionActions.map { route in
                """
                if case .\(route.name) = action {
                    guard try Self._commit\(route.action.id.ordinal)(&_execution\(appendedArguments)) else {
                        throw GeneratedMachineError.noMatchingSuccessor
                    }
                    return
                }
                """
            }
            let entry = DeclSyntax(stringLiteral: """
            public mutating func send(_ action: Action) throws {
                \(routes.joined(separator: "\n"))
                try _applySelected(action)
            }
            """)
            try verifyGeneratedCommitOutput(entry, routes: collectionActions,
                configurationArguments: appendedArguments,
                publicFields: model.api.variables.map { ($0.id, $0.argumentLabel, $0.swiftIdentifier) },
                hiddenSlots: program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map {
                    ($0.id, variable($0.id))
                })
            declarations.append(entry)
        }
        if let effects = model.effectsType {
            guard let slot = program.layout.variables.first(where: { $0.declaration.origin == .compiler &&
                $0.declaration.name == TransitionEffectOperand.root }),
                  case .array(let row) = program.variableTypes[slot.id] else {
                throw unsupported("missing transition effect observation")
            }
            guard case .tuple(let fields) = row, fields.count == 2, fields[0] == .string,
                  case .array(let operand) = fields[1], case .tuple(let lanes) = operand,
                  lanes == [.int, .int, .string, .bool] else {
                throw unsupported("invalid transition effect observation layout")
            }
            let signature = fieldRead("item", type: row, index: 0)
            let arguments = fieldRead("item", type: row, index: 1)
            let values = lanes.indices.map { fieldRead("argument", type: operand, index: $0) }
            declarations += try nativeDeclarations("""
            public func describeEffects(arrivingAt snapshot: Snapshot) throws -> [Swift.String] {
                try Self._effectObservations(in: snapshot).map(\(effects).describe)
            }

            private static func _effectObservations(in snapshot: Snapshot) throws -> [SwiftTLA.TransitionEffectObservation] {
                try snapshot.\(variable(slot.id)).map { item in
                    SwiftTLA.TransitionEffectObservation(signature: \(signature).formalString, arguments: try \(arguments).map { argument in
                        try .init(tag: \(values[0]), integer: \(values[1]), string: \(values[2]).formalString, boolean: \(values[3]))
                    })
                }
            }

            @MainActor public func connect(
                _ makeReceiver: (@escaping @Sendable (Action) async throws -> Void) -> \(effects).Receiver
            ) -> SwiftTLA.TransitionEffectSession<Self, Action, \(effects)> {
                .connect(machine: self, performing: { machine, action in
                    try machine.send(action)
                    return try Self._effectObservations(in: machine._execution).map(\(effects).prepare)
                }, receiving: makeReceiver)
            }
            """)
        }
        if model.supportsPublicActions {
            declarations.append("public typealias Expect = SwiftTLA.PublicActionExpectation<State, Action>")
        }
    }

    func addStructuralIdentity(
        to declarations: inout [DeclSyntax], fields: [(name: String, type: CompiledValueType)] = [],
        cases: [(name: String, types: [CompiledValueType])] = [], includingPublicState: Bool = false
    ) throws {
        let identity = try structuralIdentityMembers(fields: fields, cases: cases,
            includingPublicState: includingPublicState)
        guard !identity.isEmpty else { return }
        let first = declarations.first
        guard var block = first?.as(StructDeclSyntax.self)?.memberBlock
                ?? first?.as(EnumDeclSyntax.self)?.memberBlock,
              identity.count == 2,
              identity.allSatisfy({ $0.is(FunctionDeclSyntax.self) && !$0.hasError }) else {
            let missing = identity.flatMap { $0.tokens(viewMode: .all) }
                .filter { $0.presence == .missing }.prefix(8).map { String(describing: $0.tokenKind) }
            let name = first?.as(StructDeclSyntax.self)?.name.text
                ?? first?.as(EnumDeclSyntax.self)?.name.text ?? "value"
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.\(name).identity", expected: "two complete generated equality and hashing methods",
                actual: "members=\(identity.count), missing tokens=\(missing)",
                nextSafeAction: "Report this native code generation failure.")
        }
        for member in identity {
            block.members.append(MemberBlockItemSyntax(decl: member.with(\.leadingTrivia, .newlines(1))))
        }
        if var value = first?.as(StructDeclSyntax.self) {
            value.memberBlock = block
            declarations[0] = DeclSyntax(value)
        } else if var value = first?.as(EnumDeclSyntax.self) {
            value.memberBlock = block
            declarations[0] = DeclSyntax(value)
        }
    }

    private func authoredDictionaryIdentity(_ id: VariableID) -> Bool {
        guard model.authoredHeader?.state != nil,
              program.layout.variables[id.ordinal].authoredCollectionStorage == .swiftDictionary,
              let type = program.variableTypes[id] else { return false }
        return containsSourceNominal(type) || needsStateProjection(id)
    }

    private func snapshotPublicFields() -> [(name: String, formal: Bool)] {
        guard model.api.variables.contains(where: { authoredDictionaryIdentity($0.id) }) else { return [] }
        let nominalFields = Set(model.authoredStateIdentityFields)
        return model.api.variables.map {
            ($0.swiftIdentifier, authoredDictionaryIdentity($0.id) || nominalFields.contains($0.argumentLabel))
        }
    }

    private func structuralIdentityMembers(
        fields: [(name: String, type: CompiledValueType)],
        cases: [(name: String, types: [CompiledValueType])], includingPublicState: Bool
    ) throws -> [DeclSyntax] {
        guard fields.contains(where: { needsIdentityHelper($0.type) })
                || cases.contains(where: { $0.types.contains(where: needsIdentityHelper) })
                || (includingPublicState && !snapshotPublicFields().isEmpty) else { return [] }
        let bodies = try structuralIdentityBodies(fields: fields, cases: cases,
            includingPublicState: includingPublicState)
        return try nativeDeclarations("""
        public static func == (lhs: Self, rhs: Self) -> \(nativeBoolType) {
            \(bodies.equality)
        }
        public func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
            \(bodies.hashing)
        }
        """)
    }

    private func structuralEquivalence(_ type: CompiledValueType) throws -> String {
        let bodies = try structuralIdentityBodies(fields: [], cases: [], includingPublicState: false, value: type)
        return "{ (lhs: \(try swiftType(type)), rhs: \(try swiftType(type))) -> \(nativeBoolType) in\n\(bodies.equality)\n}"
    }

    private func needsIdentityHelper(_ type: CompiledValueType) -> Bool {
        // These native collections already compare and hash through the generated identity policy.
        containsSourceNominal(type) && nativeSetIdentity(for: type) == nil && nativeDictionaryIdentities(for: type) == nil
    }

    func snapshotEqualityLayout() throws -> SnapshotEqualityLayout {
        let hidden = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
            .map { (name: variable($0.id), type: program.variableTypes[$0.id]!) }
        func field(_ name: String, _ type: CompiledValueType) throws -> SnapshotEqualityLayout.Field {
            try .init(name: name, type: swiftType(type), usesHelper: needsIdentityHelper(type))
        }
        var records: [String: [SnapshotEqualityLayout.Field]] = [:]
        var pending = hidden.map(\.type)
        var seen: Set<CompiledValueType> = []
        while let type = pending.popLast() {
            guard seen.insert(type).inserted, needsIdentityHelper(type) else { continue }
            pending.append(contentsOf: type.components)
            if let fields = type.recordFields {
                records[try swiftType(type)] = try fields.map { try field($0.name, $0.type) }
            }
        }
        let publicFields = snapshotPublicFields()
        return try .init(hidden: hidden.map { try field($0.name, $0.type) }, records: records,
                         structuralIdentity: !publicFields.isEmpty || hidden.contains { needsIdentityHelper($0.type) },
                         publicFields: publicFields)
    }

    private func structuralIdentityBodies(
        fields: [(name: String, type: CompiledValueType)],
        cases: [(name: String, types: [CompiledValueType])], includingPublicState: Bool,
        value: CompiledValueType? = nil
    ) throws -> (equality: String, hashing: String) {
        let hasherType = "SwiftTLA._NativeMachineOperations.StateHasher"
        var types: [CompiledValueType] = []
        var indices: [CompiledValueType: Int] = [:]
        func index(_ type: CompiledValueType) -> Int {
            if let known = indices[type] { return known }
            let result = types.count
            indices[type] = result
            types.append(type)
            return result
        }
        func equal(_ type: CompiledValueType, _ lhs: String, _ rhs: String) -> String {
            needsIdentityHelper(type) ? "_identityEqual\(index(type))(\(lhs), \(rhs))" : "(\(lhs) == \(rhs))"
        }
        func hash(_ type: CompiledValueType, _ value: String, into hasher: String) -> String {
            needsIdentityHelper(type)
                ? "_identityHash\(index(type))(\(value), into: &\(hasher))" : "\(hasher).combine(\(value))"
        }
        func member(_ name: String) -> String {
            name.hasPrefix("`") ? name : "`" + name + "`"
        }
        let equality: String
        let hashing: String
        if let value {
            equality = "return " + equal(value, "lhs", "rhs")
            hashing = hash(value, "value", into: "hasher")
        } else if cases.isEmpty {
            let publicFields = includingPublicState ? snapshotPublicFields() : []
            let stateFields = publicFields.map { "state." + member($0.name) + ($0.formal ? ".tlaValue" : "") }
            let stateComparisons = stateFields.isEmpty
                ? (includingPublicState ? ["lhs.state == rhs.state"] : [])
                : stateFields.map { "lhs.\($0) == rhs.\($0)" }
            let comparisons = stateComparisons + fields.map {
                equal($0.type, "lhs." + member($0.name), "rhs." + member($0.name))
            }
            equality = (comparisons.map { "guard \($0) else { return false }" } + ["return true"]).joined(separator: "\n")
            let stateHashes = stateFields.isEmpty ? (includingPublicState ? ["hasher.combine(state)"] : [])
                : stateFields.map { "hasher.combine(\($0))" }
            hashing = (stateHashes + fields.map { hash($0.type, "self." + member($0.name), into: "hasher") })
                .joined(separator: "\n")
        } else {
            func pattern(_ name: String, _ types: [CompiledValueType], _ prefix: String) -> String {
                "." + name + (types.isEmpty ? "" : "(" + types.indices.map { "let \(prefix)\($0)" }.joined(separator: ", ") + ")")
            }
            equality = "switch (lhs, rhs) {\n" + cases.map { value in
                let comparisons = value.types.enumerated().map {
                    equal($0.element, "_lhs\($0.offset)", "_rhs\($0.offset)")
                }.joined(separator: " && ")
                return "case (\(pattern(value.name, value.types, "_lhs")), \(pattern(value.name, value.types, "_rhs"))): return \(comparisons.isEmpty ? "true" : comparisons)"
            }.joined(separator: "\n") + (cases.count > 1 ? "\ndefault: return false" : "") + "\n}"
            hashing = "switch self {\n" + cases.enumerated().map { offset, value in
                let payload = value.types.enumerated().map {
                    hash($0.element, "_value\($0.offset)", into: "hasher")
                }.joined(separator: "\n")
                return "case \(pattern(value.name, value.types, "_value")): hasher.combine(\(offset))\n\(payload)"
            }.joined(separator: "\n") + "\n}"
        }
        var equalityHelpers: [String] = []
        var hashHelpers: [String] = []
        var cursor = 0
        while cursor < types.count {
            let type = types[cursor]
            let equalityBody: String
            let hashBody: String
            if let members = type.recordFields {
                equalityBody = members.enumerated().map { index, member in
                    "guard \(equal(member.type, fieldRead("lhs", type: type, index: index), fieldRead("rhs", type: type, index: index))) else { return false }"
                }.joined(separator: "\n") + "\nreturn true"
                hashBody = members.enumerated().map { index, member in
                    hash(member.type, fieldRead("value", type: type, index: index), into: "hasher")
                }.joined(separator: "\n")
            } else {
                switch type {
                case .named(let name):
                    let rank = try enumRankName(name)
                    equalityBody = "return \(rank)(lhs) == \(rank)(rhs)"
                    hashBody = "hasher.combine(\(rank)(value))"
                case .tuple(let elements):
                    equalityBody = elements.enumerated().map {
                        "guard \(equal($0.element, fieldRead("lhs", type: type, index: $0.offset), fieldRead("rhs", type: type, index: $0.offset))) else { return false }"
                    }.joined(separator: "\n") + "\nreturn true"
                    hashBody = elements.enumerated().map {
                        hash($0.element, fieldRead("value", type: type, index: $0.offset), into: "hasher")
                    }.joined(separator: "\n")
                case .array(let element):
                    equalityBody = "return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { pair in \(equal(element, "pair.0", "pair.1")) }"
                    hashBody = "hasher.combine(value.count); for element in value { \(hash(element, "element", into: "hasher")) }"
                case .set(let element):
                    equalityBody = """
                    guard lhs.count == rhs.count else { return false }
                    var remaining = rhs.map { $0 }
                    for a in lhs {
                        guard let index = remaining.firstIndex(where: { b in \(equal(element, "a", "b")) }) else { return false }
                        remaining.remove(at: index)
                    }
                    return true
                    """
                    hashBody = """
                    var unorderedHash = 0
                    for element in value {
                        var memberHasher = \(hasherType)()
                        \(hash(element, "element", into: "memberHasher"))
                        unorderedHash ^= memberHasher.finalize()
                    }
                    hasher.combine(value.count)
                    hasher.combine(unorderedHash)
                    """
                case .dictionary(let key, let value):
                    equalityBody = """
                    guard lhs.count == rhs.count else { return false }
                    var remaining = rhs.map { $0 }
                    for a in lhs {
                        guard let index = remaining.firstIndex(where: { b in \(equal(key, "a.key", "b.key")) && \(equal(value, "a.value", "b.value")) }) else { return false }
                        remaining.remove(at: index)
                    }
                    return true
                    """
                    hashBody = """
                    var unorderedHash = 0
                    for entry in value {
                        var memberHasher = \(hasherType)()
                        \(hash(key, "entry.key", into: "memberHasher"))
                        \(hash(value, "entry.value", into: "memberHasher"))
                        unorderedHash ^= memberHasher.finalize()
                    }
                    hasher.combine(value.count)
                    hasher.combine(unorderedHash)
                    """
                case .oneOf, .union:
                    equalityBody = "switch (lhs, rhs) {\n" + type.unionAlternatives!.enumerated().map {
                        "case (.\(unionCase(type, index: $0.offset))(let a), .\(unionCase(type, index: $0.offset))(let b)): return \(equal($0.element, "a", "b"))"
                    }.joined(separator: "\n") + "\ndefault: return false\n}"
                    hashBody = "switch value {\n" + type.unionAlternatives!.enumerated().map {
                        "case .\(unionCase(type, index: $0.offset))(let payload): hasher.combine(\($0.offset)); \(hash($0.element, "payload", into: "hasher"))"
                    }.joined(separator: "\n") + "\n}"
                default: throw unsupported("record identity")
                }
            }
            let name = try swiftType(type)
            equalityHelpers.append("""
            func _identityEqual\(cursor)(_ lhs: \(name), _ rhs: \(name)) -> \(nativeBoolType) {
                \(equalityBody)
            }
            """)
            hashHelpers.append("""
            func _identityHash\(cursor)(_ value: \(name), into hasher: inout \(hasherType)) {
                \(hashBody)
            }
            """)
            cursor += 1
        }
        // shortcut: structural set/map equality scans members; use compiler-owned collection keys if profiling shows this dominates.
        return (equality: equalityHelpers.joined(separator: "\n") + "\n" + equality,
            hashing: hashHelpers.joined(separator: "\n") + "\n" + hashing)
    }

    func valueTypeDeclarations() throws -> [DeclSyntax] {
        var declarations: [DeclSyntax] = []
        var publicTypes: Set<CompiledValueType> = []
        var storedTypes: Set<CompiledValueType> = []
        var stored: [CompiledValueType] = []
        var pending: [CompiledValueType] = []
        var programs = [program]
        var visitedPrograms: Set<CompilationIdentity> = []
        while let source = programs.popLast() {
            guard visitedPrograms.insert(source.identity).inserted else { continue }
            let api = try GeneratedMachineAPI(layout: source.layout, actions: source.behavior.actions)
            pending += api.variables.compactMap { source.variableTypes[$0.id] }
            pending += source.layout.parameters.compactMap { source.bindingTypes[$0.binder] }
            pending += source.checkingRegisterTypes.values
            stored += source.variableTypes.values
            for action in api.actions {
                pending += zip(source[action.compiledAction].bindings, action.bindings).compactMap {
                    $0.1.isPublic ? source.bindingTypes[$0.0.binder] : nil
                }
            }
            programs += source.refinements.map(\.abstract)
        }
        while let type = pending.popLast() {
            guard publicTypes.insert(type).inserted else { continue }
            pending += type.components
        }
        while let type = stored.popLast() {
            guard storedTypes.insert(type).inserted else { continue }
            stored += type.components
        }
        func access(_ type: CompiledValueType) -> String {
            publicTypes.contains(type) ? "public " : storedTypes.contains(type) ? "" : "private "
        }
        func hasDistinctRecordShapes(_ union: CompiledValueType) -> Bool {
            var pending = [union]
            var shapes = Set<Set<String>>()
            while let branch = pending.popLast() {
                switch branch {
                case .oneOf(let first, let second):
                    pending.append(first)
                    pending.append(second)
                case .nominalRecord(_, let fields):
                    guard shapes.insert(Set(fields.map(\.name))).inserted else { return false }
                default: return false
                }
            }
            return true
        }
        func hasSharedIdentity(_ type: CompiledValueType) -> Bool {
            var pending = [type]
            while let member = pending.popLast() {
                switch member {
                case .bool, .int, .string: continue
                case .tuple(let fields) where fields.count == 2 && NativeTypeDeclarations.usesPublicTuple(member, authoredRecords: model.authoredStorageRecords):
                    pending.append(contentsOf: fields)
                case .named(let name) where model.sourceSetIdentities.contains(name): continue
                case .nominalRecord(let name, _) where model.sourceSetIdentities.contains(name) &&
                    (NativeTypeDeclarations.supportsPublicValueType(member) || model.authoredStorageRecords.contains(member)): continue
                case .oneOf where NativeTypeDeclarations.supportsPublicValueType(member) && hasDistinctRecordShapes(member): continue
                case .oneOf(let left, let right):
                    guard NativeTypeDeclarations.supportsPublicValueType(member, authoredRecords: model.authoredStorageRecords),
                          (try? CompiledValueType.preservingUnion(left, right, namedDomains: program.enums.domains)) != nil else { return false }
                    pending.append(left)
                    pending.append(right)
                case .array(let element):
                    pending.append(element)
                case .set(let element) where nativeSetIdentity(for: member) != nil:
                    pending.append(element)
                case .dictionary(let key, let value) where nativeDictionaryIdentities(for: member) != nil:
                    pending.append(key)
                    pending.append(value)
                default: return false
                }
            }
            return true
        }
        for (index, element) in typeDeclarations.identityElements.enumerated() {
            var identityEmitter = self
            // The policy's Element alias must not capture a source enum named Element.
            identityEmitter.sourceNominalPrefix = model.typeName
            if hasSharedIdentity(element) {
                declarations += try nativeDeclarations("\(access(element))typealias _SetIdentity\(index) = \(try identityEmitter.swiftType(element))")
                continue
            }
            let bodies = try identityEmitter.structuralIdentityBodies(fields: [], cases: [], includingPublicState: false, value: element)
            let exposed = publicTypes.contains(element)
            let typeAccess = access(element)
            let memberAccess = exposed ? "public " : ""
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            \(typeAccess)enum _SetIdentity\(index): SwiftTLA._NativeSetIdentity {
                \(memberAccess)typealias Element = \(try identityEmitter.swiftType(element))
                \(memberAccess)static func equal(_ lhs: Element, _ rhs: Element) -> \(nativeBoolType) {
                    \(bodies.equality)
                }
                \(memberAccess)static func hash(_ value: Element, into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
                    \(bodies.hashing)
                }
            }
            """)
        }
        let modelValues = typeDeclarations.modelValueCases.sorted { $0.key < $1.key }
        if !modelValues.isEmpty {
            declarations += try nativeDeclarations("""
            @_documentation(visibility: internal)
            public enum _ModelValue: \(nativeStringType), Hashable, Sendable {
                \(modelValues.map { "case \($0.value) = \(String(reflecting: $0.key))" }.joined(separator: "\n"))
            }
            """)
        }
        for (index, type) in typeDeclarations.unions.enumerated() {
            guard let alternatives = type.unionAlternatives else { throw unsupported("native union alternatives") }
            let typeAccess = access(type)
            let cases = try alternatives.enumerated().map {
                "case \(unionCase(type, index: $0.offset))(\(try swiftType($0.element)))"
            }.joined(separator: "\n")
            var value = try nativeDeclarations("""
            \(typeAccess)enum NativeUnion\(index): Hashable, Sendable {
                \(cases)
            }
            """)
            try addStructuralIdentity(to: &value, cases: alternatives.enumerated().map {
                (name: unionCase(type, index: $0.offset), types: [$0.element])
            })
            declarations += value
        }
        for (index, type) in typeDeclarations.records.enumerated() {
            let elements: [CompiledValueType]
            switch type {
            case .tuple(let items): elements = items
            case .record(let fields), .nominalRecord(_, let fields): elements = fields.map(\.type)
            default: throw unsupported("record declaration")
            }
            let memberAccess = publicTypes.contains(type) ? "public " : ""
            let fields = try elements.enumerated().map { "\(memberAccess)let \(fieldName(type, index: $0.offset)): \(try swiftType($0.element))" }.joined(separator: "\n")
            let parameters = try elements.enumerated().map { "\(fieldName(type, index: $0.offset)) _field\($0.offset): \(try swiftType($0.element))" }.joined(separator: ", ")
            let assignments = elements.indices.map { "self.\(fieldName(type, index: $0)) = _field\($0)" }.joined(separator: "\n")
            let typeAccess = access(type)
            let formalFields: [String]
            switch type {
            case .record(let fields), .nominalRecord(_, let fields):
                formalFields = elements.allSatisfy { [.int, .bool, .string].contains($0) } ? fields.map(\.name) : []
            default:
                formalFields = []
            }
            let formalConformance = formalFields.isEmpty ? "" : ", SwiftTLA._GeneratedRecordValue"
            let formalMembers = formalFields.isEmpty ? "" : "\n" + nativeRecordValueMembers(fields: formalFields, access: memberAccess)
            var value = try nativeDeclarations("""
            \(typeAccess)struct NativeRecord\(index): Hashable, Sendable\(formalConformance) {
                \(fields)
                \(memberAccess)init(\(parameters)) { \(assignments) }\(formalMembers)
            }
            """)
            try addStructuralIdentity(to: &value, fields: elements.enumerated().map {
                (name: fieldName(type, index: $0.offset, escaped: false), type: $0.element)
            })
            declarations += value
        }
        for (index, members) in typeDeclarations.finiteValues.enumerated() {
            declarations += try nativeDeclarations("""
            public enum NativeValue\(index): Hashable, Sendable {
                \(members.indices.map { "case \(finiteCaseName(members, index: $0))" }.joined(separator: "\n"))
            }
            """)
        }
        return declarations
    }

    func actionDeclarations() throws -> [DeclSyntax] {
        var identityCases: [(name: String, types: [CompiledValueType])] = []
        let cases = try model.api.actions.map { api in
            let action = program[api.compiledAction]
            guard action.bindings.count == api.bindings.count else {
                throw unsupported("action binding layout")
            }
            let bindings = zip(action.bindings, api.bindings).filter { $0.1.isPublic }
            identityCases.append((name: api.swiftIdentifier,
                types: bindings.map { program.bindingTypes[$0.0.binder]! }))
            let parameters = try bindings.map { binding, apiBinding in
                "\(apiBinding.argumentPrefix)\(try swiftType(program.bindingTypes[binding.binder]!))"
            }.joined(separator: ", ")
            return "case \(api.swiftIdentifier)" + (parameters.isEmpty ? "" : "(\(parameters))")
        }.joined(separator: "\n")
        if let action = model.authoredHeader?.actions {
            return action == "Action" ? [] : try nativeDeclarations("public typealias Action = \(action)")
        }
        var declarations = try nativeDeclarations("""
        public enum Action: Hashable, Sendable {
            \(cases)
        }
        """)
        try addStructuralIdentity(to: &declarations, cases: identityCases)
        return declarations
    }

    func executionState(values: (VariableID) throws -> String) rethrows -> String {
        let publicFields = try model.api.variables.map {
            "\($0.argumentLabel): \(authoredStateValue($0.id, from: try values($0.id)))"
        }.joined(separator: ", ")
        let privateFields = try program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map {
            ", \(variable($0.id)): \(try values($0.id))"
        }.joined()
        return "Snapshot(state: State(\(publicFields))\(privateFields))"
    }

    func updateDeclarations() throws -> [DeclSyntax] {
        let fields = try program.layout.variables.map { "var \(variable($0.id)): \(try swiftType(program.variableTypes[$0.id]!))? = nil" }.joined(separator: "\n")
        let carrySlots = zeroBasedStateFields.sorted { $0.ordinal < $1.ordinal }.map(variable)
        let carryFields = carrySlots.map { "var _carry_\($0) = false" }.joined(separator: "\n")
        let carryMerges = carrySlots.map { slot in
            "result._carry_\(slot) = (\(slot) == nil || _carry_\(slot)) && (other.\(slot) == nil || other._carry_\(slot))"
        }.joined(separator: "\n")
        let merges = try program.layout.variables.map { slot in
            let name = variable(slot.id)
            let type = program.variableTypes[slot.id]!
            if needsIdentityHelper(type) {
                return """
                guard SwiftTLA._NativeMachineOperations.mergeUpdate(&result.\(name), other.\(name), equivalent: { lhs, rhs in
                    let _mergeEqual_\(name) = \(try structuralEquivalence(type))
                    return _mergeEqual_\(name)(lhs, rhs)
                }) else { return nil }
                """
            }
            return "guard SwiftTLA._NativeMachineOperations.mergeUpdate(&result.\(name), other.\(name)) else { return nil }"
        }.joined(separator: "\n")
        let armMembers = branchLocations.isEmpty ? "" : """
            var arm: \(nativeIntType)?
            func entering(_ arm: \(nativeIntType)) -> Self {
                var result = self
                result.arm = self.arm == nil ? arm : -1
                return result
            }
        """
        let locations = branchLocations.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ",\n")
        let publicFields = model.api.variables.map { field in
            let previous = "state.state.\(field.swiftIdentifier)"
            let slot = variable(field.id)
            let value: String
            if zeroBasedStateFields.contains(field.id) || needsStateProjection(field.id) {
                let replacement = "(try \(slot).map { \(authoredStateValue(field.id, from: "$0")) }) ?? \(previous)"
                value = zeroBasedStateFields.contains(field.id)
                    ? "_carry_\(slot) ? \(previous) : \(replacement)"
                    : replacement
            } else {
                value = "\(slot) ?? \(previous)"
            }
            return "\(field.argumentLabel): \(value)"
        }.joined(separator: ", ")
        let hiddenSlots = program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map { variable($0.id) }
        let hiddenFields = hiddenSlots.map { ", \($0): \($0) ?? state.\($0)" }.joined()
        let updated = "Snapshot(state: State(\(publicFields))\(hiddenFields))"
        let declarations = try nativeDeclarations("""
        \(locations.isEmpty ? "" : "public static var authoredBranchLocations: [\(nativeIntType): SwiftTLA.AuthoredBranchLocation] { [\(locations)] }")
        private struct _Updates: Sendable {
            \(armMembers)
            \(fields)
            \(carryFields)
            func merging(_ other: Self) -> Self? {
                var result = self
                \(merges)
                \(carryMerges)
                return result
            }
            func applying(to state: Snapshot)\(convertsAuthoredStorage ? " throws" : "") -> Snapshot {
                \(updated)
            }
        }
        """)
        let updates = declarations.first { $0.as(StructDeclSyntax.self)?.name.text == "_Updates" }
        try verifyGeneratedUpdateMergeOutput(
            updates, slots: program.layout.variables.map { variable($0.id) },
            carriedSlots: carrySlots,
            recordTypes: Dictionary(uniqueKeysWithValues: try program.layout.variables.compactMap { slot -> (String, String)? in
                let type = program.variableTypes[slot.id]!
                return needsIdentityHelper(type) ? (variable(slot.id), try swiftType(type)) : nil
            }))
        try verifyGeneratedUpdateApplyOutput(
            updates,
            publicFields: model.api.variables.map {
                (label: $0.argumentLabel, field: $0.swiftIdentifier, slot: variable($0.id))
            },
            hiddenSlots: hiddenSlots,
            storage: model.authoredHeader?.state == nil ? [] : model.api.variables.map {
                let variable = program.layout.variables[$0.id.ordinal]
                return (field: $0.swiftIdentifier, form: variable.authoredCollectionStorage,
                        type: program.variableTypes[$0.id]!)
            })
        return declarations
    }

    private func initialFailureBindingsSource(
        _ prefix: ArraySlice<(variable: VariableID, initialization: CompiledVariableInitialization)>,
        fragments: NativeExpressionFragments
    ) throws -> String {
        let captures = prefix.map { variable($0.variable) }
        let entries = try prefix.map { entry in
            let value = try formalValue(variable(entry.variable), type: program.variableTypes[entry.variable]!)
            let projected = fragments.insert(value)
            return "SwiftTLA._nativeFormalProjectionEntry(Self.__swifttlaFormalProjectionTokens, at: \(entry.variable.ordinal), value: \(projected))"
        }
        let capture = captures.isEmpty ? "" : "[" + captures.joined(separator: ", ") + "] in "
        return "{ \(capture)try SwiftTLA._nativeFormalProjection([\(entries.joined(separator: ", "))]) }"
    }

    private enum InitialScope {
        case selection(prefix: String, condition: String)
        case branch(prefix: String, variable: String, candidates: String)
    }

    private func selectedInitialRead(_ id: VariableID, field: String) throws -> String {
        if needsStateProjection(id) {
            let value = try nativeStateValue(id, from: "$0.\(field)")
            return "try _selectedInitial.map { \(value) }"
        }
        return "_selectedInitial.map(\\.\(field))"
    }

    private mutating func initialStateSource(arguments: String, fragments: NativeExpressionFragments) throws -> (
        code: String, scopes: [InitialScope], loops: [String: String],
        candidates: [String: String], membership: [String: String]
    ) {
        var code = ""
        var scopes: [InitialScope] = []
        var expectedLoops: [String: String] = [:]
        var expectedCandidateSources: [String: String] = [:]
        var expectedMembershipSources: [String: String] = [:]
        for (index, initialization) in program.behavior.initializations.enumerated() {
            let type = program.variableTypes[initialization.variable]!
            let name = variable(initialization.variable)
            code += "evaluatingInitialBindings = \(try initialFailureBindingsSource(program.behavior.initializations.prefix(index), fragments: fragments))\n"
            switch initialization.initialization {
            case .value(let expression):
                code += "evaluatingInitializerOrdinal = \(initialization.variable.ordinal)\n"
                code += "let \(name): \(try swiftType(type)) = \(try self.expression(expression, state: ""))\n"
                code += "evaluatingInitializerOrdinal = nil\n"
                if let field = stateMemberNames[initialization.variable] {
                    let id = initialization.variable
                    let selectedValue = needsStateProjection(id) ? "_selectedValue\(id.ordinal)!" : "_selectedInitial!.\(field)"
                    if needsStateProjection(id) {
                        code += "let _selectedValue\(id.ordinal) = \(try selectedInitialRead(id, field: field))\n"
                    }
                    let condition: String
                    if type == .int {
                        condition = "SwiftTLA._nativeIntInitialMatches(_selectedInitial?.\(field), \(name))"
                    } else if containsSourceNominal(type) {
                        let order = "_initialValueOrder\(initialization.variable.ordinal)"
                        code += "let \(order) = \(try crossOrdering(type, type))\n"
                        condition = "_selectedInitial == nil || !(\(order)(\(selectedValue), \(name)) || \(order)(\(name), \(selectedValue)))"
                    } else {
                        condition = "_selectedInitial == nil || \(selectedValue) == \(name)"
                    }
                    scopes.append(.selection(prefix: code, condition: condition))
                    code = ""
                }
            case .memberOf(let expression):
                code += "evaluatingInitializerOrdinal = \(initialization.variable.ordinal)\n"
                let randomSubsetOperands: (count: CompiledExpression, domain: CompiledExpression)?
                if case .randomSubset = expression.computation.operation {
                    randomSubsetOperands = (expression.computation.children[0], expression.computation.children[1])
                } else {
                    randomSubsetOperands = nil
                }
                if let operands = randomSubsetOperands {
                    code += "let \(name)_sampleLimit = \(try self.expression(operands.count, state: ""))\n"
                    code += "try SwiftTLA._NativeMachineOperations.validateRandomSubsetCount(\(name)_sampleLimit)\n"
                }
                let candidateSource: String
                if let operands = randomSubsetOperands {
                    let domain = try self.expression(operands.domain, state: "")
                    let sample: String
                    let exhaustive: String
                    if case .functionSet = operands.domain.operation,
                       case .set(.dictionary) = expression.computation.resultType {
                        let from = try self.expression(operands.domain.children[0], state: "")
                        let to = try self.expression(operands.domain.children[1], state: "")
                        let forming = containsSourceNominal(expression.computation.resultType)
                            ? ", forming: \(try swiftType(expression.computation.resultType)).self" : ""
                        sample = "try SwiftTLA._NativeMachineOperations.randomFunctionSubset(upTo: \(name)_sampleLimit, from: \(from), to: \(to)\(forming))"
                        exhaustive = "try SwiftTLA._NativeMachineOperations.randomFunctionInitialSupport(upTo: \(name)_sampleLimit, from: \(from), to: \(to)\(forming))"
                    } else {
                        sample = "try SwiftTLA._NativeMachineOperations.randomSubset(upTo: \(name)_sampleLimit, from: \(domain))"
                        exhaustive = "try SwiftTLA._NativeMachineOperations.randomSubsetInitialSupport(upTo: \(name)_sampleLimit, from: \(domain))"
                    }
                    candidateSource = "(_sampleRandomSubset ? (\(sample)) : (\(exhaustive))).sorted(by: \(try ordering(type)))"
                } else if let members = try nominalSetElements(expression, state: "") {
                    candidateSource = "\(members).sorted(by: \(try crossOrdering(type, type)))"
                } else {
                    candidateSource = "\(try self.expression(expression, state: "")).sorted(by: \(try ordering(type)))"
                }
                let candidates: String
                if let field = stateMemberNames[initialization.variable] {
                    let selecting = try selectedInitialRead(initialization.variable, field: field)
                    let membershipDomain = randomSubsetOperands?.domain ?? expression
                    let membership = CompiledExpression(operation: .in, resultType: .bool, children: [
                        CompiledExpression(operation: .stateVariable(initialization.variable), resultType: type, children: []),
                        membershipDomain
                    ])
                    let eligible = randomSubsetOperands == nil
                        ? "\(name)_isMember"
                        : "\(name)_sampleLimit > 0 && \(name)_isMember"
                    let membershipSource = try self.expression(membership, state: "")
                    expectedLoops[name] = "\(name)Candidates"
                    expectedCandidateSources["\(name)Candidates"] = NativeExpressionFragments.parse(candidateSource, fragments: fragments).description
                    expectedMembershipSources[name] = NativeExpressionFragments.parse(membershipSource, fragments: fragments).description
                    code += """
                    let \(name)Candidates: [\(try swiftType(type))] = try SwiftTLA._NativeMachineOperations.initialCandidates(
                        selecting: \(selecting),
                        enumerate: { \(candidateSource) },
                        contains: { \(name) in
                        let \(name)_isMember = \(membershipSource)
                        return \(eligible)
                        }
                    )
                    """
                    candidates = "\(name)Candidates"
                } else {
                    expectedLoops[name] = NativeExpressionFragments.parse(candidateSource, fragments: fragments).description
                    candidates = candidateSource
                }
                scopes.append(.branch(prefix: code, variable: name, candidates: candidates))
                code = ""
            }
        }
        if let selected = program.behavior.initialInvariant {
            let arguments = arguments.isEmpty ? "" : ", " + arguments
            code += "evaluatingInitialBindings = \(try initialFailureBindingsSource(program.behavior.initializations[...], fragments: fragments))\n"
            code += "let candidate = \(executionState(values: variable))\n"
            code += "if try Self._invariant\(selected.ordinal)(in: candidate, atLevel: 0\(arguments)) { SwiftTLA._appendNativeOutcome(&result, candidate) }\n"
        } else {
            code += "SwiftTLA._appendNativeOutcome(&result, \(executionState(values: variable)))\n"
        }
        return (code, scopes, expectedLoops, expectedCandidateSources, expectedMembershipSources)
    }

    private func initialBranch(_ body: CodeBlockItemListSyntax) throws -> CodeBlockItemSyntax {
        let parsed = Parser.parse(source: """
        try SwiftTLA._visitNativeInitialBranch({}, onEvaluationFailure: { failure in
            SwiftTLA._appendNativeOutcome(&failures, SwiftTLA._nativeInitialFailure(
                evaluatingInitializerOrdinal,
                failure: failure, projectingBefore: evaluatingInitialBindings))
        })
        """)
        guard var item = parsed.statements.first,
              var attempt = item.item.as(TryExprSyntax.self),
              var call = attempt.expression.as(FunctionCallExprSyntax.self),
              var argument = call.arguments.first,
              var closure = argument.expression.as(ClosureExprSyntax.self) else {
            throw unsupported("initial branch declaration")
        }
        closure.statements = body
        argument.expression = ExprSyntax(closure)
        call.arguments[call.arguments.startIndex] = argument
        attempt.expression = ExprSyntax(call)
        item.item = .expr(ExprSyntax(attempt))
        return item
    }

    private func initialBody(_ source: String, scopes: [InitialScope], fragments: NativeExpressionFragments) throws -> CodeBlockItemListSyntax {
        var body = fragments.statements(source)
        for scope in scopes.reversed() {
            let prefix: String
            let statement: CodeBlockItemSyntax
            switch scope {
            case .selection(let source, let condition):
                prefix = source
                let selection = try IfExprSyntax("if \(raw: condition)") { body }
                statement = CodeBlockItemSyntax(item: .expr(ExprSyntax(selection)))
            case .branch(let source, let variable, let candidates):
                prefix = source
                let branch = try initialBranch(body).with(\.leadingTrivia, .newlines(1))
                let loop = try ForStmtSyntax("for \(raw: variable) in \(raw: fragments.insert(candidates))") {
                    ExprSyntax("evaluatingInitializerOrdinal = nil")
                    branch
                }
                statement = CodeBlockItemSyntax(item: .stmt(StmtSyntax(loop.with(\.sequence, fragments.assemble(loop.sequence)))))
            }
            body = CodeBlockItemListSyntax(Array(fragments.statements(prefix))
                + [statement.with(\.leadingTrivia, .newlines(1))])
        }
        return body
    }

    mutating func initialDeclarations(parameters: String, arguments: String) throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let source = try initialStateSource(arguments: arguments, fragments: fragments)
        let hasRandomSubset = hasRandomSubsetInitializer
        let appendedParameters = parameters.isEmpty ? "" : ", " + parameters
        let appendedArguments = arguments.isEmpty ? "" : ", " + arguments
        let samplingParameter = hasRandomSubset ? ", _sampleRandomSubset: \(nativeBoolType) = false" : ""
        let unselectedArguments = "_selectedInitial: nil as State?\(hasRandomSubset ? ", _sampleRandomSubset: false" : "")\(appendedArguments)"
        let body = try initialBody(source.code, scopes: source.scopes, fragments: fragments)
        let prefix = Parser.parse(source: """
        var result: [Snapshot] = []
        var failures: [SwiftTLA.InitialEvaluationFailure] = []
        var evaluatingInitializerOrdinal: \(nativeIntType)?
        var evaluatingInitialBindings: @Sendable () throws -> SwiftTLA.TLAStateProjection = { try SwiftTLA._nativeFormalProjection([]) }
        """).statements
        let branch = try initialBranch(body).with(\.leadingTrivia, .newlines(1))
        let returning = Parser.parse(source: "return SwiftTLA._nativeInitialOutcomes(states: result, failures: failures)")
            .statements.map { $0.with(\.leadingTrivia, .newlines(1)) }
        let statements = CodeBlockItemListSyntax(Array(prefix) + [branch] + returning)
        let initial = try FunctionDeclSyntax("private static func _initialStates(_selectedInitial: State? = nil\(raw: samplingParameter)\(raw: appendedParameters)) throws -> SwiftTLA.InitialEvaluationOutcomes<Snapshot>") {
            statements
        }
        let makeDefault: String
        let preferredFields = try model.preferredStart?.map { name, value, type in
            guard let field = model.api.variables.first(where: { $0.swiftIdentifier == name || $0.argumentLabel == name }) else {
                throw unsupported("preferred initial state field " + name)
            }
            let value = try literal(value, as: type)
            let native = needsStateProjection(field.id) ? "(\(value) as \(try swiftType(type)))" : value
            return field.argumentLabel + ": " + authoredStateValue(field.id, from: native)
        }
        if let values = preferredFields {
            makeDefault = "return try Self.makeMachine(State(" + values.joined(separator: ", ") + ")" + appendedArguments + ")"
        } else {
            makeDefault = """
            let execution = try SwiftTLA._singleNativeOutcome(
                Self._completedInitialStates(\(unselectedArguments)) as [Snapshot], missing: .noInitialState, ambiguous: .ambiguousInitialState)
            return Self(execution: execution\(appendedArguments))
            """
        }
        var declarations = [DeclSyntax(initial)]
        declarations += try nativeDeclarations("""
        private static func _completedInitialStates(_selectedInitial: State? = nil\(samplingParameter)\(appendedParameters)) throws -> [Snapshot] {
            let outcome: SwiftTLA.InitialEvaluationOutcomes<Snapshot> = try Self._initialStates(_selectedInitial: _selectedInitial\(hasRandomSubset ? ", _sampleRandomSubset: _sampleRandomSubset" : "")\(appendedArguments))
            return try SwiftTLA._completeNativeInitialOutcomes(outcome)
        }
        public static func initialOutcomes(\(parameters)) throws -> SwiftTLA.InitialEvaluationOutcomes<Self> {
            let outcome: SwiftTLA.InitialEvaluationOutcomes<Snapshot> = try Self._initialStates(\(unselectedArguments))
            return SwiftTLA._mapNativeInitialOutcomes(outcome) { Self(execution: $0\(appendedArguments)) }
        }
        public static func initialMachines(\(parameters)) throws -> [Self] {
            SwiftTLA._mapNativeOutcomes(try Self._completedInitialStates(\(unselectedArguments)) as [Snapshot]) { Self(execution: $0\(appendedArguments)) }
        }
        public static func makeMachine(\(parameters)) throws -> Self {
            \(makeDefault)
        }
        public static func makeMachine(_ initial: State\(appendedParameters)) throws -> Self {
            let execution = try SwiftTLA._singleNativeOutcome(
                Self._completedInitialStates(_selectedInitial: initial as State?\(hasRandomSubset ? ", _sampleRandomSubset: false" : "")\(appendedArguments)) as [Snapshot], missing: .invalidInitialState, ambiguous: .ambiguousInitialState)
            return Self(execution: execution\(appendedArguments))
        }
        """)
        if hasRandomSubset {
            declarations += try nativeDeclarations("""
            public static func sampledInitialMachines(\(parameters)) throws -> [Self] {
                SwiftTLA._mapNativeOutcomes(try Self._completedInitialStates(_selectedInitial: nil as State?, _sampleRandomSubset: true\(appendedArguments)) as [Snapshot]) { Self(execution: $0\(appendedArguments)) }
            }
            """)
        }
        try verifyInitialDeclarations(declarations, expectedLoops: source.loops,
            expectedCandidateSources: source.candidates, expectedMembershipSources: source.membership,
            hasRandomSubset: hasRandomSubset, preferredFields: preferredFields)
        if hasRandomSubset {
            declarations += try selectedInitialDeclarations(arguments: arguments)
        }
        return declarations
    }

    private func verifyInitialDeclarations(
        _ declarations: [DeclSyntax], expectedLoops: [String: String],
        expectedCandidateSources: [String: String], expectedMembershipSources: [String: String],
        hasRandomSubset: Bool, preferredFields: [String]?
    ) throws {
        let initialSlots = Dictionary(uniqueKeysWithValues: program.layout.variables.map {
            ($0.id, variable($0.id))
        })
        try verifyGeneratedInitialBindings(
            declarations.first { $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates" },
            expected: program.behavior.initializations.map { initialization in
                let name = variable(initialization.variable)
                switch initialization.initialization {
                case .value: return "let \(name)"
                case .memberOf: return "for \(name)"
                }
            }, expectedLoops: expectedLoops, expectedCandidateSources: expectedCandidateSources,
            expectedIntLiterals: Dictionary(uniqueKeysWithValues:
                program.behavior.initializations.compactMap { initialization -> (String, Int)? in
                    guard case .value(let expression) = initialization.initialization,
                          case .value(.integer(let value)) = expression.operation,
                          expression.resultType == .int else { return nil }
                    return (variable(initialization.variable), value)
                }),
            expectedControlLocations: Dictionary(uniqueKeysWithValues:
                program.behavior.initializations.compactMap { initialization -> (String, Int)? in
                    guard case .value(let expression) = initialization.initialization,
                          case .controlLocation(let id) = expression.operation,
                          expression.resultType == .controlLocation else { return nil }
                    return (variable(initialization.variable), id.ordinal)
                }),
            expectedIntExpressions: Dictionary(uniqueKeysWithValues:
                program.behavior.initializations.compactMap { initialization -> (String, CompiledExpression)? in
                    guard case .value(let expression) = initialization.initialization,
                          expression.resultType == .int,
                          checkedIntInitialValue(expression, slots: initialSlots) != nil else { return nil }
                    if case .value(.integer) = expression.operation { return nil }
                    return (variable(initialization.variable), expression)
                }),
            stateSlots: initialSlots)
        try verifyRandomSubsetInitialSupport(declarations.first,
            expected: program.behavior.initializations.compactMap { initialization -> (String, Bool)? in
                guard case .memberOf(let expression) = initialization.initialization,
                      case .randomSubset = expression.computation.operation else { return nil }
                let domain = expression.computation.children[1]
                if case .functionSet = domain.operation { return (variable(initialization.variable), true) }
                return (variable(initialization.variable), false)
            })
        try verifyInitialSelection(declarations.first, expectedMembershipSources: expectedMembershipSources)
        try verifyInitialStateAssembly(declarations.first)
        try verifyIntInitialOutput(declarations.first)
        try verifyGeneratedInitialConstruction(declarations, configured: !program.layout.parameters.isEmpty,
            sampled: hasRandomSubset, preferredFields: preferredFields)
    }

    func verifyInitialSelection(
        _ declaration: DeclSyntax?, expectedMembershipSources: [String: String]
    ) throws {
        let tokens = declaration.map { Array($0.tokens(viewMode: .sourceAccurate)).map(\.text) } ?? []
        func occursOnce(_ source: String) -> Bool {
            let pattern = Array(Parser.parse(source: source).tokens(viewMode: .sourceAccurate))
                .map(\.text).filter { !$0.isEmpty }
            guard !pattern.isEmpty, tokens.count >= pattern.count else { return false }
            return (0...(tokens.count - pattern.count)).filter {
                tokens[$0..<($0 + pattern.count)].elementsEqual(pattern)
            }.count == 1
        }
        for initialization in program.behavior.initializations {
            guard let field = stateMemberNames[initialization.variable] else { continue }
            let name = variable(initialization.variable)
            let id = initialization.variable
            let selectedValue = needsStateProjection(id) ? "_selectedValue\(id.ordinal)!" : "_selectedInitial!.\(field)"
            let selecting = try selectedInitialRead(id, field: field)
            var required: [String]
            switch initialization.initialization {
            case .value:
                let type = program.variableTypes[initialization.variable]!
                if type == .int {
                    required = ["if SwiftTLA._nativeIntInitialMatches(_selectedInitial?.\(field), \(name)) {"]
                } else if containsSourceNominal(type) {
                    let order = "_initialValueOrder\(initialization.variable.ordinal)"
                    let selection = "if _selectedInitial == nil || !(\(order)(\(selectedValue), \(name)) || \(order)(\(name), \(selectedValue))) {"
                    if let reference = sharedComparator(type, type) {
                        required = ["let \(order) = \(reference)\n\(selection)"]
                    } else {
                        required = [
                            "let \(order) = { (lhs: \(try swiftType(type)), rhs: \(try swiftType(type))) -> \(nativeBoolType) in",
                            selection,
                        ]
                    }
                } else {
                    required = ["if _selectedInitial == nil || \(selectedValue) == \(name) {"]
                }
            case .memberOf(let expression):
                let eligible: String
                if case .randomSubset = expression.computation.operation {
                    eligible = "\(name)_sampleLimit > 0 && \(name)_isMember"
                } else {
                    eligible = "\(name)_isMember"
                }
                let type = program.variableTypes[initialization.variable]!
                required = [
                    "let \(name)Candidates: [\(try swiftType(type))] = try SwiftTLA._NativeMachineOperations.initialCandidates(",
                    "selecting: \(selecting)",
                    "contains: { \(name) in",
                    "return \(eligible)",
                ]
            }
            if case .value = initialization.initialization, needsStateProjection(id) {
                required.append("let _selectedValue\(id.ordinal) = \(selecting)")
            }
            if let missing = required.first(where: { !occursOnce($0) }) {
                throw CompilationDiagnostic(
                    code: .unsupportedGeneratedValueShape, stage: .validation,
                    path: "native._initialStates.selection.\(name)",
                    expected: "one selected-initial guard and candidate filter for \(field)",
                    actual: "missing or repeated generated fragment: \(missing.prefix(160))",
                    nextSafeAction: "Report this native code generation failure."
                )
            }
            if case .memberOf = initialization.initialization {
                guard let membershipSource = expectedMembershipSources[name] else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                        path: "native._initialStates.selection.\(name)",
                        expected: "a compiled membership expression for \(field)", actual: "missing membership source",
                        nextSafeAction: "Report this native code generation failure.")
                }
                let fragment = "let \(name)_isMember = \(membershipSource)"
                let matches = declaration?.description.contains(fragment) == true
                guard matches else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                        path: "native._initialStates.selection.\(name)",
                        expected: "one exact compiled membership expression for \(field)",
                        actual: "generated membership expression differs from the compiled source",
                        nextSafeAction: "Report this native code generation failure.")
                }
            }
        }
    }

    func verifyInitialStateAssembly(_ declaration: DeclSyntax?) throws {
        let fragments = NativeExpressionFragments()
        let publicFields = model.api.variables.map {
            "\($0.argumentLabel): \(authoredStateValue($0.id, from: variable($0.id)))"
        }.joined(separator: ", ")
        let hiddenFields = program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map {
            ", \(variable($0.id)): \(variable($0.id))"
        }.joined()
        let state = "Snapshot(state: State(\(publicFields))\(hiddenFields))"
        let append: String
        if let invariant = program.behavior.initialInvariant {
            let configuration = program.layout.parameters.isEmpty ? "" : ", configuration: configuration"
            append = """
            evaluatingInitialBindings = \(try initialFailureBindingsSource(program.behavior.initializations[...], fragments: fragments))
            let candidate = \(state)
            if try Self._invariant\(invariant.ordinal)(in: candidate, atLevel: 0\(configuration)) { SwiftTLA._appendNativeOutcome(&result, candidate) }
            """
        } else {
            append = "SwiftTLA._appendNativeOutcome(&result, \(state))"
        }
        let closing = program.behavior.initializations.reversed().map { initialization -> String in
            switch initialization.initialization {
            case .memberOf:
                return """
                }, onEvaluationFailure: { failure in
                    SwiftTLA._appendNativeOutcome(&failures, SwiftTLA._nativeInitialFailure(
                        evaluatingInitializerOrdinal,
                        failure: failure, projectingBefore: evaluatingInitialBindings))
                })
                }

                """
            case .value:
                return stateMemberNames[initialization.variable] == nil ? "" : "}\n"
            }
        }.joined()
        let suffix = append + "\n" + closing + """
        }, onEvaluationFailure: { failure in
            SwiftTLA._appendNativeOutcome(&failures, SwiftTLA._nativeInitialFailure(
                evaluatingInitializerOrdinal,
                failure: failure, projectingBefore: evaluatingInitialBindings))
        })
        return SwiftTLA._nativeInitialOutcomes(states: result, failures: failures)
        }
        """
        let expected = Array(fragments.assemble(Parser.parse(source: suffix)).tokens(viewMode: .sourceAccurate))
            .map(\.text).filter { !$0.isEmpty }
        let actual = declaration.map { Array($0.tokens(viewMode: .sourceAccurate)).map(\.text) } ?? []
        guard expected.count <= actual.count, actual.suffix(expected.count).elementsEqual(expected) else {
            throw CompilationDiagnostic(
                code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native._initialStates.assembly",
                expected: "one complete compiled-state append, optional selected invariant, and return",
                actual: "the generated initial-state suffix differs from the checked assembly rule",
                nextSafeAction: "Report this native code generation failure."
            )
        }
    }

    func verifyIntInitialOutput(_ declaration: DeclSyntax?) throws {
        _ = try verifyNativeIntInitialOutput(declaration, program: program,
            variables: model.api.variables.map { ($0.id, $0.swiftIdentifier) })
    }

    private func selectedInitialDeclarations(arguments: String) throws -> [DeclSyntax] {
        let decoded = try program.layout.variables.enumerated().compactMap { index, variable -> String? in
            guard stateMemberNames[variable.id] != nil else { return nil }
            let type = program.variableTypes[variable.id]!
            return """
            guard let _json\(index) = formalJSON.value(for: SwiftTLA._nativeFormalProjectionToken(Self.__swifttlaFormalProjectionTokens, at: \(index))) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: \(String(reflecting: variable.formalName)))
            }
            let _decoded\(variable.id.ordinal): \(try swiftType(type)) = \(try formalJSONValue("_json\(index)", type: type))
            """
        }.joined(separator: "\n")
        let fields = model.api.variables.map { "\($0.swiftIdentifier): \(authoredStateValue($0.id, from: "_decoded\($0.id.ordinal)"))" }.joined(separator: ", ")
        let appendedArguments = arguments.isEmpty ? "" : ", \(arguments)"
        return try nativeDeclarations("""
        @_documentation(visibility: internal)
        public func selectedInitialMachine(from formalJSON: TLAJSONStateProjection) throws -> Self? {
            guard formalJSON.count == \(program.layout.variables.count) else { return nil }
            do {
                \(decoded)
                return try Self.makeMachine(State(\(fields))\(appendedArguments))
            } catch is TLAStateProjectionDiagnostic {
                return nil
            } catch GeneratedMachineError.invalidInitialState {
                return nil
            }
        }
        """)
    }

    mutating func actionFunctions(_ action: CompiledAction, guards: NativeCheckingGuards? = nil,
        fragments: NativeExpressionFragments? = nil) throws -> (
        source: String, writes: [(id: Int, slot: String, value: String)],
        conditions: [(id: Int, value: String)], branchEntries: Set<String>
    ) {
        func operand(_ value: CompiledExpression) throws -> (reference: String, source: String) {
            if let fragments {
                let parsed = try compactOperand(value)
                return (fragments.insert(parsed.syntax), parsed.source)
            }
            let source = try expression(value)
            return (source, source)
        }
        let counter = program.layout.variables.first { $0.declaration.origin == .programCounter }?.id
        let alternativeRegions = action.bindings.isEmpty
            ? action.body.orderedAlternativeFailureRegions(afterControlGuardOf: counter) : []
        let projectedSpine = action.bindings.isEmpty ? program.enums.projectedAssignmentBinders(in: action.body) : nil
        var pending: [(node: CompiledActionExpr, id: Int, bindings: [BinderID])] = [(action.body, 0, [])]
        var branchEntries: Set<String> = ["_actionPart0"]
        var nextID = 1
        var declarations: [String] = []
        var writes: [(id: Int, slot: String, value: String)] = []
        var conditions: [(id: Int, value: String)] = []
        while let (node, id, bindings) = pending.popLast() {
            func childCall(_ child: CompiledActionExpr, binding: BinderID? = nil,
                           updates: String = "updates", emit: String = "emit") -> String {
                let childBindings: [BinderID]
                switch (node, child) {
                case (.and, .assign(_, let value)) where value.children.isEmpty:
                    if case .boundValue(let read) = value.operation {
                        childBindings = bindings.filter { $0 == read }
                    } else {
                        childBindings = bindings
                    }
                case (.and, .unchanged):
                    childBindings = []
                case (.and, .guard_(let predicate)) where predicate.booleanConstant != nil:
                    childBindings = []
                default:
                    childBindings = bindings + (binding.map { [$0] } ?? [])
                }
                let childID = nextID
                if case .ifElse = node { branchEntries.insert("_actionPart\(childID)") }
                nextID += 1
                pending.append((child, childID, childBindings))
                let arguments = childBindings.map(binder) + [updates, emit]
                return "try _actionPart\(childID)(\(arguments.joined(separator: ", ")))"
            }
            let body: String
            var forwardsChildren = false
            switch node {
            case .assign(let variableID, let value):
                let slot = variable(variableID)
                let evaluated = try operand(value)
                body = "if let merged = updates.merging(_Updates(\(slot): \(evaluated.reference))) { try emit(merged) }"
                writes.append((id: id, slot: slot, value: evaluated.source))
            case .unchanged(let variableID):
                let slot = variable(variableID)
                let value = try stateValue(variableID)
                let carry = zeroBasedStateFields.contains(variableID) ? ", _carry_\(slot): true" : ""
                body = "if let merged = updates.merging(_Updates(\(slot): \(value)\(carry))) { try emit(merged) }"
                writes.append((id: id, slot: slot, value: value))
            case .guard_(let predicate):
                let passed = predicate.authoredArmOffset.map { "updates.entering(\($0))" } ?? "updates"
                if let constant = predicate.booleanConstant {
                    body = constant ? "try emit(\(passed))" : "return"
                } else {
                    let source = try operand(predicate)
                    try guards?.record(predicate, source: source.source, emitter: self)
                    body = "guard \(source.reference) else { return }\ntry emit(\(passed))"
                }
            case .existsAction(let binding, let domainExpression, let child):
                let element = program.bindingTypes[binding]!
                let domain = try operand(domainExpression).reference
                body = """
                try SwiftTLA._NativeMachineOperations.visitAlternatives(\(domain).sorted(by: \(try ordering(element))), emit: emit) { \(binder(binding)), branchEmit in
                    \(childCall(child, binding: binding, emit: "branchEmit"))
                }
                """
            case .define(let binding, let value, let child):
                body = "let \(binder(binding)) = \(try operand(value).reference)\n\(childCall(child, binding: binding))"
            case .ifElse(let condition, let yes, let no):
                let value = try operand(condition)
                body = """
                try SwiftTLA._NativeMachineOperations.visitConditional({ \(value.reference) },
                    ifTrue: { \(childCall(yes)) },
                    ifFalse: { \(childCall(no)) })
                """
                conditions.append((id: id, value: value.source))
            case .and(let lhs, let rhs):
                if let group = capturedWriteGroup(node, in: program) {
                    let fields = group.map { "group.\(variable($0.target)) = \(binder($0.binding))" }
                    body = (["var group = _Updates()"] + fields + [
                        "if let merged = updates.merging(group) { try emit(merged) }"
                    ]).joined(separator: "\n")
                } else {
                    forwardsChildren = true
                    let right = childCall(rhs, updates: "candidate")
                    body = childCall(lhs, emit: "{ candidate in \(right) }")
                }
            case .or(let lhs, let rhs):
                body = """
                try SwiftTLA._NativeMachineOperations.visitAlternatives([false, true], emit: emit) { second, branchEmit in
                    if second { \(childCall(rhs, emit: "branchEmit")) }
                    else { \(childCall(lhs, emit: "branchEmit")) }
                }
                """
            }
            let parameters = (try bindings.map {
                "_ \(binder($0)): \(try swiftType(program.bindingTypes[$0]!))"
            } + ["_ updates: _Updates", "_ emit: (_Updates) throws -> Void"]).joined(separator: ", ")
            let checkedBody: String
            if forwardsChildren {
                // Children collect their own model failures; the outer emit shields consumer errors.
                checkedBody = body
            } else if case .guard_(let predicate) = node, predicate.booleanConstant == false {
                checkedBody = body
            } else {
                let recording: String
                if case .define(let site, let value, _) = node {
                    var projectedPreceding: [String]?
                    if value.operation == .add, let projectedSpine {
                        guard projectedSpine.indices.contains(bindings.count), projectedSpine[bindings.count] == site,
                              projectedSpine.starts(with: bindings) else { throw unsupported("assignment capture order") }
                        projectedPreceding = try bindings.map { id in
                            guard let type = program.bindingTypes[id] else { throw unsupported("missing assignment binding") }
                            return try projected(binder(id), from: type, to: .int)
                        }
                    }
                    let source = nativeActionFailureRecordingSource(value: value, site: site, action: action.id,
                        lexical: bindings.map(binder), regions: alternativeRegions, program: program,
                        projectedPreceding: projectedPreceding)
                    recording = source.map { $0 + "\n" } ?? ""
                } else {
                    recording = ""
                }
                checkedBody = """
                do {
                    \(body)
                } catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure {
                    \(recording)failures.append(failure)
                }
                """
            }
            declarations.append("""
            func _actionPart\(id)(\(parameters)) throws {
                \(checkedBody)
            }
            """)
        }
        let failureBinding: String
        if case .guard_(let predicate) = action.body, predicate.booleanConstant == false {
            failureBinding = "let"
        } else {
            failureBinding = "var"
        }
        return ("""
            \(failureBinding) failures: [NativeMachineEvaluationError] = []
            func emit(_ update: _Updates) throws {
                do { try _emit(update) }
                catch { throw _StopSuccessorTraversal(cause: error) }
            }
            \(declarations.joined(separator: "\n"))
            do { try _actionPart0(_Updates(), emit) }
            catch let stop as _StopSuccessorTraversal {
                if let cause = stop.cause { throw cause }
                throw stop
            }
            return failures
            """,
            writes, conditions, branchEntries)
    }

    fileprivate func updateSignature(_ action: CompiledAction, configurationParameters: String) throws -> String {
        let parameters = try action.bindings.map {
            "\(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))"
        }.joined(separator: ", ")
        return """
        private static func _visitUpdates\(action.id.ordinal)(from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters), checking context: inout CheckingContext<CheckingRegisters>?,
                                                   _ _emit: (_Updates) throws -> Void) throws -> [NativeMachineEvaluationError]
        """
    }

    mutating func actionImplementation(_ action: CompiledAction, configurationParameters: String) throws
        -> (declaration: DeclSyntax, mutation: NativeCollectionCommit?) {
        let previous = checkingContextName
        checkingContextName = "context"
        defer { checkingContextName = previous }
        let signature = try updateSignature(action, configurationParameters: configurationParameters)
        let guards = action.guardOutlining.flatMap { $0.calls.isEmpty ? nil : NativeCheckingGuards($0) }
        // The ordered-output verifier also reads assignment sites and their preceding bindings.
        if !program.requiresOrderedIntOutput(action.id), let steps = compactSteps(for: action, body: action.body) {
            let api = model.api.actions.first { $0.compiledAction == action.id }
            if api != nil, action.bindings.isEmpty, !convertsAuthoredStorage, let site = CollectionWrite(steps) {
                let (helper, preparation) = try collectionCommit(site, steps: steps, action: action,
                    configurationParameters: configurationParameters)
                return (helper, (site.target, site.value.operation, preparation))
            }
            let name = api?.swiftIdentifier
                ?? program.layout.actions[action.id.ordinal].declaration.name
            let declaration = try compactTransition(steps, action: action, signature: signature, name: name, guards: guards)
            return (guards?.outlining(declaration) ?? declaration, nil)
        }
        let fragments = NativeExpressionFragments()
        let parts = try actionFunctions(action, guards: guards, fragments: fragments)
        let source = "\(signature) {\n    \(parts.source)\n}"
        // SwiftParser defaults to 20 levels in Debug and 256 in Release. Generated visitors use the Release limit in both.
        var parser = Parser(source, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        guard !file.hasError, file.statements.count == 1,
              let skeleton = file.statements.first?.item.as(FunctionDeclSyntax.self) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.action.visitor.\(action.id.ordinal)", expected: "one valid Swift declaration",
                actual: file.hasMaximumNestingLevelOverflow ? "parser nesting limit exceeded" : "invalid generated Swift",
                nextSafeAction: "Report this native code generation failure.")
        }
        let parsed = fragments.assemble(skeleton)
        guard !parsed.hasError else { throw unsupported("invalid generated action operand") }
        let declaration = DeclSyntax(sharingActionLeaves(parsed, branchEntries: parts.branchEntries))
        try verifyGeneratedActionWriteOutput(declaration, action: action.body, emitter: self, parts: parts.writes, conditions: parts.conditions,
            requireScalarLeaves: isTotalScalarAssignment(action.body)
                || program.requiresOrderedIntOutput(action.id), externalBindings: action.bindings,
            integerRepresentation: nativeIntegerRepresentation)
        return (guards?.outlining(declaration) ?? declaration, nil)
    }

    mutating func actionDomain(_ binding: CompiledActionBinding, state: String) throws -> String {
        if let members = try nominalSetElements(binding.domain, state: state) { return members }
        if let members = binding.literalMembers {
            return "[\(try members.map { try literal($0, as: program.bindingTypes[binding.binder]!) }.joined(separator: ", "))]"
        }
        return try expression(binding.domain, state: state)
    }

    mutating func enabledDeclarations(configurationParameters: String, configurationArguments: String, collectionActions: Set<ActionID>) throws -> [DeclSyntax] {
        guard !enabledActionIDs.isEmpty else { return [] }
        var declarations: [DeclSyntax] = []
        for index in program.behavior.enabledActionIndices {
            let action = program.behavior.actions[index]
            guard enabledActionIDs.contains(action.id) else { continue }
            let unary = action.bindings.count == 1
            let selectionParameter = try unary ? ", for selected: \(swiftType(program.bindingTypes[action.bindings[0].binder]!))? = nil" : ""
            let selectionArgument = unary ? ", for: selected" : ""
            var loops = ""
            var closing = ""
            var arguments: [String] = []
            for binding in action.bindings {
                let name = binder(binding.binder)
                let domain = try actionDomain(binding, state: "state.")
                loops += "for \(name) in \(domain) {\n"
                if unary {
                    let type = program.bindingTypes[binding.binder]!
                    let mismatch = typeDeclarations.identityElements.firstIndex(of: type).map {
                        "!_SetIdentity\($0).equal(selected, \(name))"
                    } ?? "selected != \(name)"
                    loops += "if let selected, \(mismatch) { continue }\n"
                }
                closing += "}\n"
                arguments.append("\(name): \(name)")
            }
            let evaluation = collectionActions.contains(action.id) ? """
                var candidate = state
                return try _commit\(action.id.ordinal)(&candidate\(configurationArguments))
                """ : """
                \(loops)
                var enabled = false
                let failures = try _visitUpdates\(action.id.ordinal)(from: state\(arguments.isEmpty ? "" : ", " + arguments.joined(separator: ", "))\(configurationArguments), checking: &context) { _ in enabled = true }
                if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
                if enabled { return true }
                \(closing)
                return false
                """
            declarations += try nativeDeclarations("""
            private static func _isEnabled\(action.id.ordinal)(in state: Snapshot\(selectionParameter)\(configurationParameters)) throws -> \(nativeBoolType) {
                var context: CheckingContext<CheckingRegisters>?
                return try _isEnabled\(action.id.ordinal)(in: state\(selectionArgument)\(configurationArguments), checking: &context)
            }
            private static func _isEnabled\(action.id.ordinal)(in state: Snapshot\(selectionParameter)\(configurationParameters), checking context: inout CheckingContext<CheckingRegisters>?) throws -> \(nativeBoolType) {
                \(evaluation)
            }
            """)
        }
        return declarations
    }

    func successorFunction(_ action: CompiledAction, api: GeneratedMachineAPI.Action, configurationParameters: String, configurationArguments: String, usesCollectionCommit: Bool) throws -> DeclSyntax {
        let parameters = try action.bindings.map { binding in
            "\(binder(binding.binder)): \(try swiftType(program.bindingTypes[binding.binder]!))"
        }.joined(separator: ", ")
        let arguments = action.bindings.map { "\(binder($0.binder)): \(binder($0.binder))" }.joined(separator: ", ")
        let single = action.body.emitsAtMostOneCandidate
        let origin = branchLocations.isEmpty ? "nil" : "updates.arm"
        let recordSingle = "yields?.append(.init(arm: \(origin), retained: true))"
        let emit = single ? recordSingle + "\ntry visit(updates.applying(to: state))" : """
        let candidate = \(convertsAuthoredStorage ? "try " : "")updates.applying(to: state)
        let retained = !emitted.contains(candidate)
        yields?.append(.init(arm: \(origin), retained: retained))
        if retained {
            emitted.append(candidate)
            try visit(candidate)
        }
        """
        let body = usesCollectionCommit ? """
        var candidate = state
        do {
            guard try Self._commit\(action.id.ordinal)(&candidate\(configurationArguments)) else { return [] }
        } catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure {
            return [failure]
        }
        defer {
            if context?._recordsBranchYields == true { context?._appendBranchYields([.init(arm: nil, retained: true)]) }
        }
        try visit(candidate)
        return []
        """ : """
        \(single ? "" : "var emitted: [Snapshot] = []")
        var yields: [SwiftTLA.NativeBranchYield]? = context?._recordsBranchYields == true ? [] : nil
        defer { if let yields { context?._appendBranchYields(yields) } }
        return try _visitUpdates\(action.id.ordinal)(from: state\(arguments.isEmpty ? "" : ", " + arguments)\(configurationArguments), checking: &context) { updates in
            \(emit)
        }
        """
        let declaration = DeclSyntax(stringLiteral: """
        private static func _visitSuccessors\(action.id.ordinal)(from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters), checking context: inout CheckingContext<CheckingRegisters>?,
                                                      _ visit: (Snapshot) throws -> Void) throws -> [NativeMachineEvaluationError] {
            \(body)
        }
        """)
        try verifyGeneratedSuccessorOutput(declaration, body: action.body, actionID: action.id.ordinal,
            parameters: parameters, arguments: arguments,
            configurationParameters: configurationParameters,
            configurationArguments: configurationArguments, usesCollectionCommit: usesCollectionCommit, recordsBranchOrigins: !branchLocations.isEmpty,
            validatesStateStorage: convertsAuthoredStorage)
        return declaration
    }

    mutating func dispatchDeclarations(configurationArguments: String) throws -> [DeclSyntax] {
        guard !model.api.actions.isEmpty else {
            return try nativeDeclarations("""
            public func actionCandidates() throws -> [Action] { [] }
            public func enabledActions() throws -> [Action] { [] }
            public func successors() throws -> [(action: Action, machine: Self)] { [] }
            private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                          _ visit: (Action, Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) { false }
            private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                          _ visit: (Action, Self) throws -> \(nativeBoolType),
                                          onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) { false }
            public func formalCall(for action: Action) throws -> FormalActionCall {}
            """)
        }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        var domainDeclarations: [DeclSyntax] = []
        var visitorCases: [String] = []
        var formalCases: [String] = []
        var candidateEnumeration: [String] = []
        for api in model.api.actions {
            let action = program[api.compiledAction]
            var domainParameters: [String] = []
            var pattern: [String] = []
            var invocation: [String] = []
            var visitorValidations: [String] = []
            var actionArguments: [String] = []
            var formalArguments: [String] = []
            var loops = ""
            var closing = ""
            for (binding, apiBinding) in zip(action.bindings, api.bindings) {
                let name = binder(binding.binder)
                let type = program.bindingTypes[binding.binder]!
                if apiBinding.isPublic {
                    pattern.append("\(apiBinding.argumentPrefix)let \(name)")
                    actionArguments.append("\(apiBinding.argumentPrefix)\(name)")
                    formalArguments.append(try formalValue(name, type: type))
                    let membership: String
                    let domain: String
                    if case .set(let element) = binding.domain.resultType,
                       let recordMembers = try nominalSetElements(binding.domain, state: "_execution.") {
                        // Parse the domain once outside the nested visitor switch and candidate loops.
                        let helper = "_actionDomain\(binding.binder.ordinal)"
                        let generated = try fragments.declarations("""
                        private func \(helper)(\(domainParameters.joined(separator: ", "))) throws -> [\(try swiftType(element))] {
                            return \(recordMembers)
                        }
                        """)
                        guard generated.count == 1, !generated[0].hasError else {
                            throw unsupported("unparsable action domain for \(action.id.ordinal).\(binding.sourceName)")
                        }
                        domainDeclarations += generated
                        domain = "(try \(helper)(\(invocation.joined(separator: ", "))))"
                        membership = try nominalMembership(domain: domain, element: element, candidate: name, candidateType: type)
                    } else {
                        domain = try actionDomain(binding, state: "_execution.")
                        if binding.literalMembers == nil, case .integerRange = binding.domain.operation {
                            let lower = try expression(binding.domain.children[0], state: "_execution.")
                            let upper = try expression(binding.domain.children[1], state: "_execution.")
                            membership = "(try SwiftTLA._NativeMachineOperations.integerRangeBounds(\(lower), \(upper))?.contains(\(name)) == true)"
                        } else {
                            membership = "\(domain).contains(\(name))"
                        }
                    }
                    visitorValidations.append("guard \(membership) else { return [] }")
                    invocation.append("\(name): \(name)")
                    loops += "for \(name) in \(domain) {\n"
                    closing += "}\n"
                } else {
                    guard let members = binding.literalMembers, members.count == 1, let value = members.first else {
                        throw unsupported("a hidden action argument requires a literal singleton domain")
                    }
                    invocation.append("\(name): \(try literal(value, as: type))")
                    formalArguments.append(try formalLiteral(value))
                }
                domainParameters.append("\(name): \(try swiftType(type))")
            }
            let label = ".\(api.swiftIdentifier)" + (pattern.isEmpty ? "" : "(\(pattern.joined(separator: ", ")))")
            let formalName = program.layout.actions[action.id.ordinal].renderedName
            formalCases.append("case \(label): return FormalActionCall(name: \(String(reflecting: formalName)), arguments: [\(formalArguments.joined(separator: ", "))])")
            visitorCases.append("""
            case \(label):
                \(visitorValidations.joined(separator: "\n"))
                return try Self._visitSuccessors\(action.id.ordinal)(from: _execution\(invocation.isEmpty ? "" : ", " + invocation.joined(separator: ", "))\(configurationArguments), checking: &context, visit)
            """)
            let actionValue = ".\(api.swiftIdentifier)" + (actionArguments.isEmpty ? "" : "(\(actionArguments.joined(separator: ", ")))")
            candidateEnumeration.append("do {\n" + loops + "try visit(\(actionValue))\n" + closing + "}\n")
        }
        let formalForwarder = model.supportsPublicActions ? """
            try Self._formalCall(for: action)
        }
        fileprivate static func _formalCall(for action: Action) throws -> FormalActionCall {
        """ : ""
        let declarations = try fragments.declarations("""
        public func visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>,
                                    _ visit: (Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var run: CheckingContext<CheckingRegisters>? = context
            defer { context = run! }
            var found = false
            do {
                let failures = try _visitSuccessors(for: action, checking: &run) { execution in
                    found = true
                    if try !visit(Self(execution: execution\(configurationArguments))) {
                        throw _StopSuccessorTraversal()
                    }
                }
                if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            } catch is _StopSuccessorTraversal {
            }
            return found
        }
        public func formalCall(for action: Action) throws -> FormalActionCall {
            \(formalForwarder)
            switch action {
                \(formalCases.joined(separator: "\n"))
            }
        }
        private func _successors(for action: Action) throws -> [Snapshot] {
            var context: CheckingContext<CheckingRegisters>?
            return try _successors(for: action, checking: &context)
        }
        private func _successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>?) throws -> [Snapshot] {
            var result: [Snapshot] = []
            let failures = try _visitSuccessors(for: action, checking: &context) { SwiftTLA._appendNativeOutcome(&result, $0) }
            if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            return result
        }
        private func _visitSuccessors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>?,
                                      _ visit: (Snapshot) throws -> Void) throws -> [NativeMachineEvaluationError] {
            switch action {
                \(visitorCases.joined(separator: "\n"))
            }
        }
        public func isEnabled(_ action: Action) throws -> \(nativeBoolType) {
            try _sendOutcome(for: action).isEnabled
        }
        public func successors(for action: Action) throws -> [Self] {
            try _successors(for: action).map { execution in
                return Self(execution: execution\(configurationArguments))
            }
        }
        public func successor(for action: Action, matching target: Snapshot) throws -> Self? {
            var context: CheckingContext<CheckingRegisters>?
            var match: Self?
            do {
                let failures = try _visitSuccessors(for: action, checking: &context) { execution in
                    if execution == target {
                        match = Self(execution: execution\(configurationArguments))
                        throw _StopSuccessorTraversal()
                    }
                }
                if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            } catch is _StopSuccessorTraversal {
                return match
            }
            return nil
        }
        private func _visitActionCandidates(_ visit: (Action) throws -> Void) throws {
            \(candidateEnumeration.joined(separator: "\n"))
        }
        public func actionCandidates() throws -> [Action] {
            var result: [Action] = []
            try _visitActionCandidates { result.append($0) }
            return result
        }
        public func successors() throws -> [(action: Action, machine: Self)] {
            var context: CheckingContext<CheckingRegisters>?
            var result: [(action: Action, machine: Self)] = []
            _ = try _visitSuccessors(checking: &context) { action, machine in
                result.append((action, machine))
                return true
            }
            return result
        }
        private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                      _ visit: (Action, Self) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            try _visitSuccessors(checking: &context, visit, onEvaluationFailure: { action, reason in
                throw MachineActionEvaluationFailure(action: action, reason: reason)
            })
        }
        private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                      _ visit: (Action, Self) throws -> \(nativeBoolType),
                                      onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
            var found = false
            do {
                func _visitAction(_ action: Action) throws {
                    var callbackFailed = false
                    var failures: [NativeMachineEvaluationError] = []
                    do {
                        failures = try _visitSuccessors(for: action, checking: &context) { execution in
                            found = true
                            do {
                                if try !visit(action, Self(execution: execution\(configurationArguments))) {
                                    throw _StopSuccessorTraversal()
                                }
                            } catch {
                                callbackFailed = true
                                throw error
                            }
                        }
                    } catch let reason as NativeMachineEvaluationError where !callbackFailed && reason.isModelEvaluationFailure {
                        failures.append(reason)
                    } catch {
                        throw error
                    }
                    for reason in failures {
                        if try !onEvaluationFailure(action, reason) {
                            throw _StopSuccessorTraversal()
                        }
                    }
                }
                try _visitActionCandidates(_visitAction)
            } catch is _StopSuccessorTraversal {
            }
            return found
        }
        public func enabledActions() throws -> [Action] {
            try actionCandidates().filter { try isEnabled($0) }
        }
        private func _sendOutcome(for action: Action) throws -> SwiftTLA._NativeSendOutcome<Snapshot> {
            var context: CheckingContext<CheckingRegisters>?
            return try SwiftTLA._NativeSendOutcome<Snapshot>.collect { visit in
                try _visitSuccessors(for: action, checking: &context, visit)
            }
        }
        private mutating func _applySelected(_ action: Action) throws {
            let next = try _sendOutcome(for: action).selected(missing: .noMatchingSuccessor, ambiguous: .ambiguousAction)
            _execution = next
        }
        """)
        let directRoutes = model.api.actions.compactMap { api -> (name: String, id: Int, formalName: String)? in
            let action = program[api.compiledAction]
            guard api.bindings.isEmpty, action.bindings.isEmpty else { return nil }
            return (api.swiftIdentifier, action.id.ordinal,
                program.layout.actions[action.id.ordinal].renderedName)
        }
        try verifyGeneratedActionRoutingOutput(declarations, routes: directRoutes,
            allActions: model.api.actions.map { api in
                (name: api.swiftIdentifier, id: api.compiledAction.ordinal,
                    formalName: program.layout.actions[api.compiledAction.ordinal].renderedName,
                    publicBindings: api.bindings.filter(\.isPublic).count)
            },
            candidates: model.api.actions.map { api in
                (name: api.swiftIdentifier,
                    labels: api.bindings.filter(\.isPublic).map(\.swiftIdentifier))
            },
            configurationArguments: configurationArguments,
            boundRoutes: scalarBoundRoutes(program: program, actions: model.api.actions),
            sharedFormalCall: model.supportsPublicActions)
        return declarations + domainDeclarations
    }

    mutating func propertyDeclarations(configurationParameters: String) throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let arguments = machineArguments.isEmpty ? "" : ", " + machineArguments
        var declarations: [DeclSyntax] = []
        var checks: [String] = []
        let deadlock = try fragments.declarations("public static var checksDeadlock: \(nativeBoolType) { \(program.behavior.checkDeadlock) }")
        try verifyGeneratedSourceDefaultDeadlock(deadlock.first,
            required: program.requiresSourceDefaultDeadlockOutput)
        declarations += deadlock
        declarations += try fragments.declarations("public static var hasActionConstraint: \(nativeBoolType) { \(program.behavior.actionConstraint != nil) }")
        if let constraint = program.behavior.constraint {
            declarations += try fragments.declarations("""
            private static func _constraintHolds(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(try expression(constraint.expression))
            }
            public func satisfiesStateConstraint() throws -> \(nativeBoolType) {
                try Self._constraintHolds(in: _execution\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("public func satisfiesStateConstraint() throws -> \(nativeBoolType) { true }")
        }
        if let actionConstraint = program.behavior.actionConstraint {
            let previousCheckingContextName = checkingContextName
            checkingContextName = "context"
            let body = try expression(actionConstraint.expression)
            checkingContextName = previousCheckingContextName
            declarations += try fragments.declarations("""
            private static func _actionConstraintHolds(in state: Snapshot, nextState: Snapshot,
                checking context: inout CheckingContext<CheckingRegisters>?\(configurationParameters)) throws -> \(nativeBoolType) {
                \(body)
            }
            public func satisfiesActionConstraint(to successor: Self,
                checking context: inout CheckingContext<CheckingRegisters>) throws -> \(nativeBoolType) {
                var run: CheckingContext<CheckingRegisters>? = context
                defer { context = run! }
                return try Self._actionConstraintHolds(in: _execution, nextState: successor._execution,
                    checking: &run\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("""
            public func satisfiesActionConstraint(to successor: Self,
                checking context: inout CheckingContext<CheckingRegisters>) throws -> \(nativeBoolType) { true }
            """)
        }
        for invariant in program.behavior.invariants {
            let previousCheckingLevelName = checkingLevelName
            checkingLevelName = "level"
            defer { checkingLevelName = previousCheckingLevelName }
            let statements = try invariantStatements(invariant.predicate.expression).flatMap {
                fragments.statements($0).map { $0.with(\.leadingTrivia, .newline) }
            }
            let declaration = try FunctionDeclSyntax("private static func _invariant\(raw: invariant.id.ordinal)(in state: Snapshot, atLevel level: \(raw: nativeIntType)\(raw: configurationParameters)) throws -> \(raw: nativeBoolType)") {
                CodeBlockItemListSyntax(statements)
            }
            declarations.append(DeclSyntax(declaration))
            checks.append("if checking.contains(.\(propertyCases[invariant.id]!)), try !Self._invariant\(invariant.id.ordinal)(in: _execution, atLevel: level\(arguments)) { result.append(.\(propertyCases[invariant.id]!)) }")
        }
        declarations += try fragments.declarations("""
        public static var invariantProperties: [Property] { [\(program.behavior.invariants.map { ".\(propertyCases[$0.id]!)" }.joined(separator: ", "))] }
        public func violatedInvariants(checking: Set<Property> = Set(Property.allCases), atLevel level: \(nativeIntType)) throws -> [Property] {
            \(checks.isEmpty ? "return []" : "var result: [Property] = []\n" + checks.joined(separator: "\n") + "\nreturn result")
        }
        """)
        var reachabilityChecks: [String] = []
        for property in program.behavior.reachabilityProperties {
            declarations += try fragments.declarations("""
            private static func _reachable\(property.id.ordinal)(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(try expression(property.predicate.expression))
            }
            """)
            reachabilityChecks.append("if checking.contains(.\(propertyCases[property.id]!)), try Self._reachable\(property.id.ordinal)(in: _execution\(arguments)) { result.append(.\(propertyCases[property.id]!)) }")
        }
        declarations += try fragments.declarations("""
        public static var reachabilityProperties: [Property] { [\(program.behavior.reachabilityProperties.map { ".\(propertyCases[$0.id]!)" }.joined(separator: ", "))] }
        public func matchedReachabilityProperties(checking: Set<Property> = Set(Property.allCases)) throws -> [Property] {
            \(reachabilityChecks.isEmpty ? "return []" : "var result: [Property] = []\n" + reachabilityChecks.joined(separator: "\n") + "\nreturn result")
        }
        """)
        var temporalProperties: [String] = []
        let captures = machineCaptures.joined(separator: ", ")
        let captureList = captures.isEmpty ? "" : "[\(captures)] "
        for property in program.behavior.temporalProperties {
            let boundNames = property.bindings.map { binder($0.binder) }
            let boundParameters = try property.bindings.map {
                ", \(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))"
            }.joined()
            let boundArguments = boundNames.map { ", \($0): \($0)" }.joined()
            let propertyCaptures = machineCaptures + boundNames
            let propertyCaptureList = propertyCaptures.isEmpty ? "" : "[\(propertyCaptures.joined(separator: ", "))] "
            var index = 0
            let predicates = try property.expression.map { query in
                let function = "_temporal\(property.id.ordinal)_\(index)"
                index += 1
                declarations += try fragments.declarations("""
                private static func \(function)(in state: Snapshot, nextState: Snapshot\(configurationParameters)\(boundParameters)) throws -> \(nativeBoolType) {
                    \(try expression(query.expression))
                }
                """)
                return fragments.insert("{ \(propertyCaptureList)state, nextState in try Self.\(function)(in: state, nextState: nextState\(arguments)\(boundArguments)) }")
            }
            func condition(_ value: TemporalCondition<String>) -> String {
                let source: String = switch value {
                case .always(let predicate): ".always(\(predicate))"
                case .eventually(let predicate): ".eventually(\(predicate))"
                case .alwaysEventually(let predicate): ".alwaysEventually(\(predicate))"
                case .eventuallyAlways(let predicate): ".eventuallyAlways(\(predicate))"
                case .leadsTo(let source, let target): ".leadsTo(\(source), \(target))"
                case .all(let conditions): ".all([\(conditions.map { condition($0) }.joined(separator: ", "))])"
                case .conditional(let predicate, let yes, let no):
                    ".conditional(\(predicate), then: \(condition(yes)), else: \(condition(no)))"
                }
                return fragments.insert(source)
            }
            if property.bindings.isEmpty {
                temporalProperties.append("if checking.contains(.\(propertyCases[property.id]!)) { result[.\(propertyCases[property.id]!)] = \(condition(predicates)) }")
            } else {
                let name = "_temporalMembers\(property.id.ordinal)"
                let loops = try property.bindings.map { binding in
                    "for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {"
                }.joined(separator: "\n")
                temporalProperties.append("""
                if checking.contains(.\(propertyCases[property.id]!)) {
                var \(name): [TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType)>] = []
                \(loops)
                \(name).append(\(condition(predicates)))
                \(String(repeating: "}\n", count: property.bindings.count))
                result[.\(propertyCases[property.id]!)] = .all(\(name))
                }
                """)
            }
        }
        let unsupportedRefinements = program.refinements.filter { !supportsNativeRefinement($0) }.map {
            "if checking.contains(.\(propertyCases[$0.id]!)) { throw ExplorationError.unsupportedRefinement(\(String(reflecting: $0.name))) }"
        }.joined(separator: "\n")
        let propertyBody = unsupportedRefinements + "\n" + (temporalProperties.isEmpty ? "return [:]" :
            "var result: [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType)>] = [:]\n" + temporalProperties.joined(separator: "\n") + "\nreturn result")
        declarations += try fragments.declarations("""
        public func temporalProperties(checking: Set<Property> = Set(Property.allCases)) throws -> [Property: TemporalCondition<@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType)>] {
            \(propertyBody)
        }
        """)
        declarations += try fairnessDeclarations(program.behavior.fairness,
            methodName: "fairnessConditions", suffix: "Default",
            configurationParameters: configurationParameters, arguments: arguments,
            captureList: captureList)
        for (index, profile) in program.behavior.fairnessProfiles.enumerated() {
            declarations += try fairnessDeclarations(profile.fairness,
                methodName: "_fairnessProfile\(index)Conditions", suffix: "Profile\(index)",
                configurationParameters: configurationParameters, arguments: arguments,
                captureList: captureList)
        }
        if let assume = program.behavior.assume {
            declarations += try fragments.declarations("""
            private static func _assumptionsHold(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(try expression(assume.expression))
            }
            public func assumptionsHold() throws -> \(nativeBoolType) {
                try Self._assumptionsHold(in: _execution\(arguments))
            }
            """)
        } else {
            declarations += try fragments.declarations("public func assumptionsHold() throws -> \(nativeBoolType) { true }")
        }
        return declarations
    }

    private mutating func fairnessDeclarations(
        _ conditions: [CompiledFairnessCondition], methodName: String, suffix: String,
        configurationParameters: String, arguments: String, captureList: String
    ) throws -> [DeclSyntax] {
        let fragments = expressionFragments ?? NativeExpressionFragments()
        var declarations: [DeclSyntax] = []
        var fairness: [String] = []
        var configuredFairness: [String] = []
        for (index, condition) in conditions.enumerated() {
            let name: String
            let matcher: String
            let changes: String
            if condition.projection != nil || condition.preserved != nil {
                let changed = try condition.projection.map {
                    "\(try expression($0)) != \(try expression($0, state: "nextState."))"
                } ?? "state != nextState"
                let preserved = try condition.preserved.map {
                    "\(try expression($0)) == \(try expression($0, state: "nextState."))"
                }
                let function = "_fairnessChanges\(suffix)_\(index)"
                declarations += try fragments.declarations("""
                private static func \(function)(in state: Snapshot, nextState: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                    \(preserved.map { "guard \(changed) else { return false }\nreturn \($0)" } ?? changed)
                }
                """)
                changes = "{ \(captureList)state, nextState in try Self.\(function)(in: state, nextState: nextState\(arguments)) }"
            } else {
                changes = "nil"
            }
            switch condition.scope {
            case .next:
                name = "Next"
                matcher = "{ _ in true }"
            case .action(let id):
                let action = model.api.actions.first { $0.compiledAction == id }!
                name = program.layout.actions[id.ordinal].renderedName
                matcher = "{ action in if case .\(action.swiftIdentifier) = action { return true }; return false }"
            case .actionGroup(let ids):
                name = ids.map { program.layout.actions[$0.ordinal].renderedName }.joined(separator: " or ")
                let cases = ids.map { id -> String in
                    let action = model.api.actions.first { $0.compiledAction == id }!
                    return "if case .\(action.swiftIdentifier) = action { return true }"
                }.joined(separator: "; ")
                matcher = "{ action in \(cases); return false }"
            case .actionCall(let call):
                let action = model.api.actions.first { $0.compiledAction == call.action }!
                let bindings = program[call.action].bindings
                let arguments = try zip(bindings.indices, call.arguments).compactMap { index, value -> String? in
                    guard action.bindings[index].isPublic else { return nil }
                    return "\(action.bindings[index].swiftIdentifier): \(try literal(value, as: program.bindingTypes[bindings[index].binder]!))"
                }
                let value = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                name = FormalActionCall(
                    name: program.layout.actions[call.action.ordinal].renderedName,
                    arguments: try call.arguments.map { try $0.rendered(using: program.layout) }
                ).description
                matcher = "{ \(captureList)action in action == \(value) }"
            case .actionCallGroup:
                throw unsupported("unexpanded process fairness group")
            case .eachAction(let id):
                let action = model.api.actions.first { $0.compiledAction == id }!
                let bindings = program[id].bindings
                var loops: [String] = []
                var arguments: [String] = []
                for (index, binding) in bindings.enumerated() {
                    try program.requireImmutableDomain(binding.domain, path: "fairness.\(id.ordinal).domain")
                    loops.append("for \(binder(binding.binder)) in \(try actionDomain(binding, state: "")) {")
                    if action.bindings[index].isPublic {
                        arguments.append("\(action.bindings[index].swiftIdentifier): \(binder(binding.binder))")
                    }
                }
                let value = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                configuredFairness.append(loops.joined(separator: "\n") + "\n" + """
                let _action: Action = \(value)
                _fairness.append((name: try formalCall(for: _action).description,
                    isStrong: \(condition.isStrong), matches: { [ _action ] in $0 == _action }, changes: \(changes)))
                """ + String(repeating: "\n}", count: loops.count))
                continue
            case .eachActionGroup(let ids):
                guard let first = ids.first else { throw unsupported("empty process fairness group") }
                let actor = program[first].bindings[0]
                let outer = binder(actor.binder)
                var members: [String] = []
                for id in ids {
                    let action = model.api.actions.first { $0.compiledAction == id }!
                    let bindings = program[id].bindings
                    for binding in bindings {
                        try program.requireImmutableDomain(binding.domain, path: "fairness.\(id.ordinal).domain")
                    }
                    let values = [outer] + bindings.dropFirst().map { binder($0.binder) }
                    let arguments = zip(action.bindings, values).compactMap { binding, value in
                        binding.isPublic ? "\(binding.argumentPrefix)\(value)" : nil
                    }
                    let call = ".\(action.swiftIdentifier)" + (arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))")
                    var add = "_actions.append(\(call))"
                    for binding in bindings.dropFirst().reversed() {
                        let domain = try actionDomain(binding, state: "")
                        let order = try ordering(program.bindingTypes[binding.binder]!)
                        add = "for \(binder(binding.binder)) in (\(domain)).sorted(by: \(order)) {\n\(add)\n}"
                    }
                    if bindings.count > 1, bindings[0].binder != actor.binder {
                        let local = binder(bindings[0].binder)
                        add = "do {\nlet \(local) = \(outer)\n_ = \(local)\n\(add)\n}"
                    }
                    members.append(add)
                }
                configuredFairness.append("""
                for \(outer) in \(try actionDomain(actor, state: "")) {
                    _ = \(outer)
                    var _actions: [Action] = []
                    \(members.joined(separator: "\n"))
                    _fairness.append((name: try _actions.map { try formalCall(for: $0).description }.joined(separator: " or "),
                        isStrong: \(condition.isStrong), matches: { [ _actions ] in _actions.contains($0) }, changes: \(changes)))
                }
                """)
                continue
            }
            fairness.append("(name: \(String(reflecting: name + (condition.projection == nil ? "" : " [projection \(index)]"))), isStrong: \(condition.isStrong), matches: \(matcher), changes: \(changes))")
        }
        declarations += try fragments.declarations("""
        \(methodName == "fairnessConditions" ? "public" : "fileprivate") func \(methodName)() throws -> [MachineFairnessCondition<Snapshot, Action>] {
            \(configuredFairness.isEmpty ? "let" : "var") _fairness: [(name: \(nativeStringType), isStrong: \(nativeBoolType), matches: @Sendable (Action) -> \(nativeBoolType), changes: (@Sendable (Snapshot, Snapshot) throws -> \(nativeBoolType))?)] = [\(fairness.joined(separator: ",\n"))]
            \(configuredFairness.joined(separator: "\n"))
            return _fairness.sorted { $0.name < $1.name }
        }
        """)
        return declarations
    }

}

func verifyRandomSubsetInitialSupport(_ declaration: DeclSyntax?, expected: [(String, Bool)]) throws {
    let tokens = declaration.map { Array($0.tokens(viewMode: .sourceAccurate)).map(\.text) } ?? []
    func occurrences(_ source: String) -> Int {
        let pattern = Array(Parser.parse(source: source).tokens(viewMode: .sourceAccurate))
            .map(\.text).filter { !$0.isEmpty }
        guard !pattern.isEmpty, tokens.count >= pattern.count else { return 0 }
        return (0...(tokens.count - pattern.count)).filter {
            tokens[$0..<($0 + pattern.count)].elementsEqual(pattern)
        }.count
    }
    for (name, functionDomain) in expected {
        let sample = functionDomain ? "randomFunctionSubset" : "randomSubset"
        let exhaustive = functionDomain ? "randomFunctionInitialSupport" : "randomSubsetInitialSupport"
        let required = [
            "try SwiftTLA._NativeMachineOperations.validateRandomSubsetCount(\(name)_sampleLimit)",
            "try SwiftTLA._NativeMachineOperations.\(sample)(upTo: \(name)_sampleLimit",
            "try SwiftTLA._NativeMachineOperations.\(exhaustive)(upTo: \(name)_sampleLimit",
        ]
        guard required.allSatisfy({ occurrences($0) == 1 }) else {
            throw CompilationDiagnostic(
                code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native._initialStates.randomSubset.\(name)",
                expected: "one count validation, sampled draw, and exhaustive support call",
                actual: "the emitted initialization does not contain the required operations exactly once",
                nextSafeAction: "Report this native code generation failure.")
        }
    }
}

func verifyGeneratedInitialBindings(
    _ declaration: DeclSyntax?, expected: [String], expectedLoops: [String: String],
    expectedCandidateSources: [String: String], expectedIntLiterals: [String: Int] = [:],
    expectedControlLocations: [String: Int] = [:],
    expectedIntExpressions: [String: CompiledExpression] = [:],
    stateSlots: [VariableID: String] = [:]
) throws {
    guard let initialStates = declaration?.as(FunctionDeclSyntax.self) else {
        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native._initialStates.bindings", expected: expected.joined(separator: ", "),
            actual: "missing _initialStates function",
            nextSafeAction: "Report this native code generation failure.")
    }
    let expectedBindings = Set(expected)
    let tokens = Array(initialStates.tokens(viewMode: .sourceAccurate)).map(\.text)
    var actual: [String] = []
    for index in 0..<max(0, tokens.count - 1) where tokens[index] == "let" || tokens[index] == "for" {
        let binding = "\(tokens[index]) \(tokens[index + 1])"
        if expectedBindings.contains(binding) {
            actual.append(binding)
        }
    }
    guard actual == expected else {
        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native._initialStates.bindings", expected: expected.joined(separator: ", "),
            actual: "\(actual.joined(separator: ", ")) (source tokens: \(tokens.prefix(80).joined(separator: " ")))",
            nextSafeAction: "Report this native code generation failure.")
    }
    func expectedTokens(_ source: String) -> [String] {
        Array(Parser.parse(source: source).tokens(viewMode: .sourceAccurate)).map(\.text).filter { !$0.isEmpty }
    }
    func verifyInitializer(_ name: String, type: String, value: String) throws {
        let required = ["let", name, ":"] + expectedTokens(type) + ["="] + expectedTokens(value)
        let positions = tokens.indices.filter { index in
            index + 1 < tokens.count && tokens[index] == "let" && tokens[index + 1] == name
        }
        guard positions.count == 1, let start = positions.first,
              start + required.count < tokens.count,
              Array(tokens[start..<(start + required.count)]) == required,
              ["if", "let", "for", "result", "}", "evaluatingInitializerOrdinal"].contains(tokens[start + required.count]) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native._initialStates.value.\(name)",
                expected: "the compiled \(type) initializer \(value)",
                actual: "the emitted initializer differs from its compiled value",
                nextSafeAction: "Report this native initialization generation failure.")
        }
    }
    for (name, value) in expectedIntLiterals {
        try verifyInitializer(name, type: nativeIntType, value: value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(value))
    }
    for (name, expression) in expectedIntExpressions {
        guard let expected = checkedIntInitialValue(expression, slots: stateSlots) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native._initialStates.expression.\(name)",
                expected: "a checked Int literal, prior-state read, or addition",
                actual: "the compiled initializer has another expression form",
                nextSafeAction: "Report this native initialization checking failure.")
        }
        try verifyInitializer(name, type: nativeIntType, value: expected)
    }
    for (name, id) in expectedControlLocations {
        try verifyInitializer(name, type: "_ControlLocation", value: "_ControlLocation.location\(id)")
    }
    for (name, sequence) in expectedLoops {
        var positions: [Int] = []
        if tokens.count >= 3 {
            for index in 0..<(tokens.count - 2) {
                if tokens[index] == "for", tokens[index + 1] == name, tokens[index + 2] == "in" {
                    positions.append(index)
                }
            }
        }
        let domain = expectedTokens(sequence)
        let start = (positions.first ?? 0) + 3
        let end = start + domain.count
        guard positions.count == 1, end < tokens.count,
              Array(tokens[start..<end]) == domain, tokens[end] == "{" else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native._initialStates.domains.\(name)", expected: sequence,
                actual: "\(tokens.dropFirst(start).prefix(domain.count + 1))",
                nextSafeAction: "Report this native code generation failure.")
        }
    }
    for (name, source) in expectedCandidateSources {
        let expectedCall = "\(name): ["
        let expectedEnumeration = "enumerate: { \(source) }"
        let hasCandidateBinding = initialStates.description.contains(expectedCall)
        let hasExpectedEnumeration = initialStates.description.contains(expectedEnumeration)
        guard hasCandidateBinding, hasExpectedEnumeration else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native._initialStates.candidates.\(name)", expected: source,
                actual: "candidate binding=\(hasCandidateBinding), exact enumeration=\(hasExpectedEnumeration)",
                nextSafeAction: "Report this native code generation failure.")
        }
    }
}

struct SnapshotEqualityLayout {
    struct Field {
        let name: String
        let type: String
        let usesHelper: Bool
    }

    let hidden: [Field]
    let records: [String: [Field]]
    let structuralIdentity: Bool
    var publicFields: [(name: String, formal: Bool)] = []
}

private func snapshotIdentityParameterTypes(_ helper: FunctionDeclSyntax) -> [String] {
    helper.signature.parameterClause.parameters.map { $0.type.trimmedDescription }
}

private func snapshotEqualityChecksEveryField(
    _ method: FunctionDeclSyntax, layout: SnapshotEqualityLayout
) -> Bool {
    guard let body = method.body else { return false }
    let helpers = body.statements.prefix { $0.item.is(FunctionDeclSyntax.self) }
        .compactMap { $0.item.as(FunctionDeclSyntax.self) }
    let reject = ["else", "{", "return", "false", "}"]

    func checksFields(_ checks: [[String]], fields: [SnapshotEqualityLayout.Field]) -> Bool {
        guard checks.count == fields.count + 1, checks.last == ["return", "true"] else { return false }
        return zip(fields, checks).allSatisfy { field, check in
            let name = field.name.hasPrefix("`") ? field.name : "`\(field.name)`"
            if !field.usesHelper {
                let expected = ["guard", "(", "lhs", ".", name, "==", "rhs", ".", name, ")"]
                return check == expected + reject
            }
            guard let callee = check.dropFirst().first, callee.hasPrefix("_identityEqual") else { return false }
            let expected = ["guard", callee, "(", "lhs", ".", name, ",", "rhs", ".", name, ")"]
            guard check == expected + reject else { return false }
            return helpers.contains {
                $0.name.text == callee && snapshotIdentityParameterTypes($0) == [field.type, field.type]
            }
        }
    }

    let checks = body.statements.dropFirst(helpers.count).map { $0.tokens(viewMode: .sourceAccurate).map(\.text) }
    let expectedPublic = layout.publicFields.isEmpty
        ? [["guard", "lhs", ".", "state", "==", "rhs", ".", "state"] + reject]
        : layout.publicFields.map { field in
            let name = field.name.hasPrefix("`") ? field.name : "`\(field.name)`"
            let path = [".", "state", ".", name] + (field.formal ? [".", "tlaValue"] : [])
            return ["guard", "lhs"] + path + ["==", "rhs"] + path + reject
        }
    guard checks.prefix(expectedPublic.count).elementsEqual(expectedPublic),
          checksFields(Array(checks.dropFirst(expectedPublic.count)), fields: layout.hidden) else { return false }
    for helper in helpers {
        let types = snapshotIdentityParameterTypes(helper)
        guard let type = types.first, let fields = layout.records[type] else { continue }
        guard types == [type, type], let body = helper.body,
              checksFields(body.statements.map { $0.tokens(viewMode: .sourceAccurate).map(\.text) },
                           fields: fields) else { return false }
    }
    return true
}

private func snapshotHashChecksAuthoredFields(_ method: FunctionDeclSyntax,
    fields: [(name: String, formal: Bool)]) -> Bool {
    guard !fields.isEmpty else { return true }
    guard let body = method.body else { return false }
    let statements = body.statements.drop(while: { $0.item.is(FunctionDeclSyntax.self) })
    let actual = statements.prefix(fields.count).map { $0.tokens(viewMode: .sourceAccurate).map(\.text) }
    let expected = fields.map { field in
        let name = field.name.hasPrefix("`") ? field.name : "`\(field.name)`"
        let path = ["state", ".", name] + (field.formal ? [".", "tlaValue"] : [])
        return ["hasher", ".", "combine", "("] + path + [")"]
    }
    return actual == expected
}

func verifyGeneratedSnapshotOutput(_ declaration: DeclSyntax?, layout: SnapshotEqualityLayout) throws {
    var checked = declaration
    if layout.structuralIdentity, var snapshot = declaration?.as(StructDeclSyntax.self) {
        let methods = snapshot.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let expectedMethods = Parser.parse(source: """
        public static func == (lhs: Self, rhs: Self) -> \(nativeBoolType) {}
        public func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {}
        """).statements.compactMap { $0.item.as(FunctionDeclSyntax.self) }
        let headers = (methods + expectedMethods).map { method -> [String] in
            var signature = method
            signature.body = nil
            return signature.tokens(viewMode: .sourceAccurate).map(\.text)
        }
        if methods.count == 2, expectedMethods.count == 2, methods.allSatisfy({ !$0.hasError }),
           Array(headers.prefix(2)) == Array(headers.suffix(2)),
           snapshotEqualityChecksEveryField(methods[0], layout: layout),
           snapshotHashChecksAuthoredFields(methods[1], fields: layout.publicFields) {
            snapshot.memberBlock.members = snapshot.memberBlock.members.filter {
                !$0.decl.is(FunctionDeclSyntax.self)
            }
            checked = DeclSyntax(snapshot)
        } else {
            checked = nil
        }
    }
    let fields = layout.hidden.map { "let \($0.name): \($0.type)" }.joined(separator: "\n")
    let expected = Parser.parse(source: """
    public struct Snapshot: Hashable, Sendable {
        public let state: State
        \(fields)
    }
    """).statements.first?.item.as(StructDeclSyntax.self)
    let actualTokens = checked.map { Array($0.tokens(viewMode: .sourceAccurate)).map(\.text) }
    let expectedTokens = expected.map { Array($0.tokens(viewMode: .sourceAccurate)).map(\.text) }
    guard actualTokens == expectedTokens else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.Snapshot",
            expected: "the public state and every hidden field, plus typed structural identity when required",
            actual: "the generated snapshot declaration differs from the checked rule",
            nextSafeAction: "Report this native code generation failure."
        )
    }
}

func verifyGeneratedStateConstructorOutput(
    _ declaration: DeclSyntax?, fields: [(name: String, type: String, ordinal: Int, formalName: String)]
) throws {
    let state = declaration?.as(StructDeclSyntax.self)
    let variables = state?.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) } ?? []
    let initializers = state?.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) } ?? []
    let expectedFields = fields.compactMap { field in
        Parser.parse(source: "public let \(field.name): \(field.type)")
            .statements.first?.item.as(VariableDeclSyntax.self)
    }
    let parameters = fields.map { "\($0.name) _value\($0.ordinal): \($0.type)" }.joined(separator: ", ")
    let assignments = fields.map { "self.\($0.name) = _value\($0.ordinal)" }.joined(separator: "\n")
    let expectedInitializer = Parser.parse(source: """
    public init(\(parameters)) {
        \(assignments)
    }
    """).statements.first?.item.as(InitializerDeclSyntax.self)
    let identityEntries = fields.map {
        "\\State.\($0.name): .init(swiftName: \(String(reflecting: $0.name)), formalName: \(String(reflecting: $0.formalName)))"
    }.joined(separator: ",\n")
    let expectedIdentities = Parser.parse(source: """
    public static var fieldIdentities: [PartialKeyPath<State>: GeneratedModelFieldIdentity] {
        [\(identityEntries.isEmpty ? ":" : identityEntries)]
    }
    """).statements.first?.item.as(VariableDeclSyntax.self)
    let identities = variables.filter {
        $0.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "fieldIdentities"
    }
    let fieldsMatch = expectedFields.count == fields.count && variables.count == fields.count + 2
        && zip(variables, expectedFields).allSatisfy { pair in
            Array(pair.0.tokens(viewMode: .sourceAccurate)).map(\.text)
                == Array(pair.1.tokens(viewMode: .sourceAccurate)).map(\.text)
        }
    guard state?.name.text == "State", fieldsMatch, initializers.count == 1,
          identities.count == 1, let expectedIdentities,
          Array(identities[0].tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(expectedIdentities.tokens(viewMode: .sourceAccurate)).map(\.text),
          let expectedInitializer,
          Array(initializers[0].tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(expectedInitializer.tokens(viewMode: .sourceAccurate)).map(\.text) else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.State.init",
            expected: "one field, matching constructor assignment, and formal identity per public state variable",
            actual: "the generated state declaration differs from the checked rule",
            nextSafeAction: "Report this native code generation failure."
        )
    }
}

func verifyGeneratedUpdateMergeOutput(
    _ declaration: DeclSyntax?, slots: [String], carriedSlots: [String] = [], recordTypes: [String: String] = [:]
) throws {
    let merge = declaration?.as(StructDeclSyntax.self)?.memberBlock.members.compactMap {
        $0.decl.as(FunctionDeclSyntax.self)
    }.first { $0.name.text == "merging" }
    var actual = merge.map { Array($0.tokens(viewMode: .sourceAccurate)) } ?? []
    var ordersMatch = Set(recordTypes.keys).isSubset(of: Set(slots))
    var orderFailure = ""
    for slot in slots where recordTypes[slot] != nil {
        let type = recordTypes[slot]!
        let prefix = Parser.parse(source:
            "let _mergeEqual_\(slot) = { (lhs: \(type), rhs: \(type)) -> \(nativeBoolType) in")
            .tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
        let positions = actual.indices.filter { index in
            index + prefix.count <= actual.count
                && actual[index..<(index + prefix.count)].map(\.text).elementsEqual(prefix)
        }
        guard positions.count == 1, let start = positions.first else {
            ordersMatch = false
            orderFailure = "slot=\(slot), prefixes=\(positions.count), expected=\(prefix.prefix(30))"
            break
        }
        let body = start + prefix.count
        var cursor = body
        var depth = 1
        while cursor < actual.count, depth > 0 {
            if actual[cursor].tokenKind == .leftBrace { depth += 1 }
            if actual[cursor].tokenKind == .rightBrace { depth -= 1 }
            cursor += 1
        }
        guard depth == 0 else { ordersMatch = false; break }
        // Comparator interpretation remains separate from the exact surrounding merge rule.
        actual.removeSubrange(body..<(cursor - 1))
    }
    var expected = ["func", "merging", "(", "_", "other", ":", "Self", ")", "->", "Self", "?", "{",
                    "var", "result", "=", "self"]
    for slot in slots {
        if let type = recordTypes[slot] {
            let source = """
            guard SwiftTLA._NativeMachineOperations.mergeUpdate(&result.\(slot), other.\(slot), equivalent: { lhs, rhs in
                let _mergeEqual_\(slot) = { (lhs: \(type), rhs: \(type)) -> \(nativeBoolType) in }
                return _mergeEqual_\(slot)(lhs, rhs)
            }) else { return nil }
            """
            expected += Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                .map(\.text).filter { !$0.isEmpty }
        } else {
            expected += ["guard", "SwiftTLA", ".", "_NativeMachineOperations", ".", "mergeUpdate", "(", "&", "result", ".",
                         slot, ",", "other", ".", slot, ")", "else", "{", "return", "nil", "}"]
        }
    }
    for slot in carriedSlots {
        expected += ["result", ".", "_carry_\(slot)", "=", "(", slot, "==", "nil", "||", "_carry_\(slot)", ")",
                     "&&", "(", "other", ".", slot, "==", "nil", "||", "other", ".", "_carry_\(slot)", ")"]
    }
    expected += ["return", "result", "}"]
    let actualText = actual.map(\.text)
    guard let merge, !merge.hasError, ordersMatch, actualText == expected else {
        let mismatch = zip(actualText, expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(actualText.count, expected.count)
        let scope = merge?.detached
        let missing = scope?.tokens(viewMode: .all).filter { $0.presence == .missing } ?? []
        let source = Array((scope?.description ?? "missing").utf8)
        let offset = min(missing.first?.position.utf8Offset ?? 0, source.count)
        let excerpt = String(decoding: source[max(0, offset - 280)..<min(source.count, offset + 280)], as: UTF8.self)
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native._Updates.merging",
            expected: "one mergeUpdate call per compiled slot with its resolved record relation when required",
            actual: "orders=\(ordersMatch) \(orderFailure); parserError=\(merge?.hasError ?? true), missing=\(missing.prefix(8).map { String(describing: $0.tokenKind) }), excerpt=\(excerpt), scopeTail=\(merge?.description.suffix(240) ?? "missing"), mismatch=\(mismatch), actual=\(Array(actualText.dropFirst(max(0, mismatch - 8)).prefix(40))), expected=\(Array(expected.dropFirst(max(0, mismatch - 8)).prefix(40)))",
            nextSafeAction: "Report this native code generation failure."
        )
    }
}

func verifyGeneratedUpdateApplyOutput(
    _ declaration: DeclSyntax?, publicFields: [(label: String, field: String, slot: String)], hiddenSlots: [String],
    storage: [(field: String, form: AuthoredCollectionStorage?, type: CompiledValueType)] = []
) throws {
    var zeroBasedFields: Set<String> = [], projectedFields: Set<String> = [], carriedFields: Set<String> = []
    // Derive the permitted output from the authored and resolved representations.
    for field in storage {
        if field.form == .zeroBasedSequence { carriedFields.insert(field.field) }
        guard let form = field.form, form != .swiftNativeDictionary,
              case .dictionary(let key, let value) = field.type else { continue }
        func dictionaryKeyUsesFormalStorage(_ type: CompiledValueType) -> Bool {
            switch type {
            case .named, .nominalRecord: return true
            default: return type.components.contains(where: dictionaryKeyUsesFormalStorage)
            }
        }
        func usesDirectMembers(_ type: CompiledValueType) -> Bool {
            switch type {
            case .int, .bool, .named, .nominalRecord: return true
            case .array(let element): return usesDirectMembers(element)
            default: return false
            }
        }
        if form == .formalDictionary || dictionaryKeyUsesFormalStorage(key)
            || !usesDirectMembers(key) || !usesDirectMembers(value) {
            projectedFields.insert(field.field)
        } else if form == .zeroBasedSequence {
            zeroBasedFields.insert(field.field)
        }
    }
    let actual = declaration?.as(StructDeclSyntax.self)?.memberBlock.members.compactMap {
        $0.decl.as(FunctionDeclSyntax.self)
    }.first { $0.name.text == "applying" }
    let publicArguments = publicFields.map {
        let previous = "state.state.\($0.field)"
        let update: String
        if zeroBasedFields.contains($0.field) {
            update = "(try \($0.slot).map { try .init(_validatingOffsets: $0) })"
        } else if projectedFields.contains($0.field) {
            update = "(try \($0.slot).map { try SwiftTLA._NativeMachineOperations.checkedProjection($0) })"
        } else {
            update = $0.slot
        }
        let carry = carriedFields.contains($0.field) ? "_carry_\($0.slot) ? \(previous) : " : ""
        return "\($0.label): \(carry)\(update) ?? \(previous)"
    }.joined(separator: ", ")
    let hiddenArguments = hiddenSlots.map {
        ", \($0): \($0) ?? state.\($0)"
    }.joined()
    let expected = Parser.parse(source: """
    func applying(to state: Snapshot)\(zeroBasedFields.isEmpty && projectedFields.isEmpty ? "" : " throws") -> Snapshot {
        Snapshot(state: State(\(publicArguments))\(hiddenArguments))
    }
    """).statements.first?.item.as(FunctionDeclSyntax.self)
    guard let actual, let expected,
          Array(actual.tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(expected.tokens(viewMode: .sourceAccurate)).map(\.text) else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native._Updates.applying",
            expected: "one complete state replacement using each compiled update slot",
            actual: "the generated apply method differs from the checked rule",
            nextSafeAction: "Report this native code generation failure."
        )
    }
}

func verifyGeneratedSourceDefaultDeadlock(_ declaration: DeclSyntax?, required: Bool) throws {
    guard required else { return }
    let expected = Parser.parse(source: "public static var checksDeadlock: \(nativeBoolType) { true }")
        .statements.first?.item.as(VariableDeclSyntax.self)
    guard let actual = declaration?.as(VariableDeclSyntax.self), let expected,
          Array(actual.tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(expected.tokens(viewMode: .sourceAccurate)).map(\.text) else {
        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.checking.defaultDeadlock",
            expected: "the authored #spec default checksDeadlock true",
            actual: "the generated Swift checking default differs from the checked rule",
            nextSafeAction: "Report this native checking generation failure.")
    }
}

struct ScalarBoundRoute {
    struct Binding {
        let label: String
        let name: String
        let type: CompiledValueType
        let members: [CompiledValue]
    }
    let name: String
    let id: Int
    let formalName: String
    let bindings: [Binding]
}

func scalarBoundRoutes(program: CompiledProgram, actions: [GeneratedMachineAPI.Action]) -> [ScalarBoundRoute] {
    actions.compactMap { api in
        let action = program[api.compiledAction]
        guard !action.bindings.isEmpty, isTotalScalarAssignment(action.body),
              action.bindings.count == api.bindings.count,
              api.bindings.allSatisfy(\.isPublic) else { return nil }
        var bindings: [ScalarBoundRoute.Binding] = []
        for (binding, exposed) in zip(action.bindings, api.bindings) {
            guard let type = program.bindingTypes[binding.binder], type == .int || type == .bool,
                  let members = binding.literalMembers, members.count > 1,
                  members.allSatisfy({ member in
                      switch (member, type) {
                      case (.integer, .int), (.boolean, .bool): true
                      default: false
                      }
                  }), let sourceName = program.binderNames[binding.binder] else { return nil }
            bindings.append(.init(label: exposed.swiftIdentifier,
                name: "_\(sourceName)_\(binding.binder.ordinal)", type: type, members: members))
        }
        return ScalarBoundRoute(name: api.swiftIdentifier, id: action.id.ordinal,
            formalName: program.layout.actions[action.id.ordinal].renderedName, bindings: bindings)
    }
}

func verifyGeneratedActionRoutingOutput(
    _ declarations: [DeclSyntax], routes: [(name: String, id: Int, formalName: String)],
    allActions: [(name: String, id: Int, formalName: String, publicBindings: Int)],
    candidates candidatePlans: [(name: String, labels: [String])], configurationArguments: String,
    boundRoutes: [ScalarBoundRoute] = [], sharedFormalCall: Bool = false
) throws {
    func invalid(_ path: String, _ expected: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation, path: path,
            expected: expected, actual: "the emitted action route or label differs",
            nextSafeAction: "Report this native action routing failure."
        )
    }
    func cases(of name: String) throws -> [String: (pattern: [String], body: CodeBlockItemListSyntax)] {
        let methods = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }.filter {
            $0.name.text == name && $0.signature.parameterClause.parameters.first?.firstName.text == "for"
        }
        guard methods.count == 1, let method = methods.first else {
            throw invalid("native.action.routing.method", "one generated \(name)(for action:) method")
        }
        guard method.body?.statements.count == 1,
              let statement = method.body?.statements.first else {
            throw invalid("native.action.routing.switch", "one direct switch over the selected action")
        }
        let expression: ExprSyntax?
        if case .expr(let value) = statement.item {
            expression = value
        } else {
            expression = statement.item.as(ExpressionStmtSyntax.self)?.expression
        }
        guard let choice = expression?.as(SwitchExprSyntax.self),
              choice.subject.as(DeclReferenceExprSyntax.self)?.baseName.text == "action" else {
            throw invalid("native.action.routing.switch", "one direct switch over the selected action")
        }
        var result: [String: (pattern: [String], body: CodeBlockItemListSyntax)] = [:]
        for element in choice.cases {
            guard let branch = element.as(SwitchCaseSyntax.self),
                  let label = branch.label.as(SwitchCaseLabelSyntax.self),
                  label.caseItems.count == 1, let item = label.caseItems.first,
                  item.whereClause == nil else {
                throw invalid("native.action.routing.switch", "one unconditional case per action")
            }
            let pattern = Array(item.pattern.tokens(viewMode: .sourceAccurate))
            guard pattern.count >= 2, pattern[0].text == "." else {
                throw invalid("native.action.routing.switch", "one named case per action")
            }
            let identifier = pattern[1].sourceIdentifierName
            guard result[identifier] == nil else {
                throw invalid("native.action.routing", "one case per action identity")
            }
            result[identifier] = (pattern.map(\.text), branch.statements)
        }
        return result
    }
    func tokens(_ source: String) -> [String] {
        Array(Parser.parse(source: source).tokens(viewMode: .sourceAccurate))
            .filter { $0.tokenKind != .endOfFile }.map(\.text)
    }
    func scalarDomain(_ binding: ScalarBoundRoute.Binding) -> String {
        let values = binding.members.map { member in
            switch member {
            case .integer(let value): value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(value)
            case .boolean(let value): String(value)
            default: ""
            }
        }.joined(separator: ", ")
        return "[\(values)]"
    }
    let dispatched = try cases(of: "_visitSuccessors")
    if sharedFormalCall {
        let forwarders = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == "formalCall" }
        guard forwarders.count == 1, let body = forwarders[0].body,
              Array(body.statements.tokens(viewMode: .sourceAccurate)).map(\.text) == tokens("try Self._formalCall(for: action)") else {
            throw invalid("native.action.label", "public labels use the checked formal action projection")
        }
    }
    let labeled = try cases(of: sharedFormalCall ? "_formalCall" : "formalCall")
    let expectedNames = Set(allActions.map { $0.name.filter { $0 != "`" } })
    guard Set(dispatched.keys) == expectedNames, Set(labeled.keys) == expectedNames else {
        throw invalid("native.action.routing", "exactly the compiled action cases")
    }
    for route in routes {
        let name = route.name.filter { $0 != "`" }
        let expectedDispatch = tokens("return try Self._visitSuccessors\(route.id)(from: _execution\(configurationArguments), checking: &context, visit)")
        guard dispatched[name].map({ Array($0.body.tokens(viewMode: .sourceAccurate)).map(\.text) }) == expectedDispatch else {
            throw invalid("native.action.route.\(name)", "the complete successor route for compiled action \(route.id)")
        }
        let expectedLabel = tokens("return FormalActionCall(name: \(String(reflecting: route.formalName)), arguments: [])")
        guard labeled[name].map({ Array($0.body.tokens(viewMode: .sourceAccurate)).map(\.text) }) == expectedLabel else {
            throw invalid("native.action.label.\(name)", "the compiled formal action label \(route.formalName)")
        }
    }
    let directNames = Set(routes.map { $0.name })
    for route in allActions where !directNames.contains(route.name) {
        let name = route.name.filter { $0 != "`" }
        guard let branch = dispatched[name]?.body, branch.count == route.publicBindings + 1,
              Array(branch.dropLast()).allSatisfy({ $0.item.as(GuardStmtSyntax.self) != nil }),
              let call = branch.last,
              Array(call.tokens(viewMode: .sourceAccurate)).map(\.text).starts(with:
                tokens("return try Self._visitSuccessors\(route.id)(from: _execution")) else {
            throw invalid("native.action.route.\(name)", "the selected action reaches compiled successor \(route.id)")
        }
        guard let label = labeled[name]?.body, label.count == 1, let statement = label.first,
              Array(statement.tokens(viewMode: .sourceAccurate)).map(\.text).starts(with:
                tokens("return FormalActionCall(name: \(String(reflecting: route.formalName)), arguments:")) else {
            throw invalid("native.action.label.\(name)", "the compiled formal action label \(route.formalName)")
        }
    }
    for route in boundRoutes {
        let name = route.name.filter { $0 != "`" }
        let bindings = route.bindings.map { binding -> String in
            let name = "let \(binding.name)"
            return binding.label == "_" ? name : "\(binding.label): \(name)"
        }
        let pattern = ".\(route.name)(\(bindings.joined(separator: ", ")))"
        let guards = route.bindings.map { binding in
            "guard \(scalarDomain(binding)).contains(\(binding.name)) else { return [] }"
        }.joined(separator: "\n")
        let arguments = route.bindings.map { "\($0.name): \($0.name)" }.joined(separator: ", ")
        let dispatch = "\(guards)\nreturn try Self._visitSuccessors\(route.id)(from: _execution, \(arguments)\(configurationArguments), checking: &context, visit)"
        guard dispatched[name]?.pattern == tokens(pattern),
              dispatched[name].map({ Array($0.body.tokens(viewMode: .sourceAccurate)).map(\.text) }) == tokens(dispatch) else {
            throw invalid("native.action.route.\(name)", "the complete bound successor route for compiled action \(route.id)")
        }
        let values = route.bindings.map { binding in
            binding.type == .int
                ? "SwiftTLA._nativeFormalInt(\(binding.name))"
                : "SwiftTLA.TLAValue.bool(\(binding.name))"
        }.joined(separator: ", ")
        let formal = "return FormalActionCall(name: \(String(reflecting: route.formalName)), arguments: [\(values)])"
        guard labeled[name]?.pattern == tokens(pattern),
              labeled[name].map({ Array($0.body.tokens(viewMode: .sourceAccurate)).map(\.text) }) == tokens(formal) else {
            throw invalid("native.action.label.\(name)", "the complete bound formal call for \(route.formalName)")
        }
    }
    let methods = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }
    try verifyGeneratedPublicSendOutput(declarations)
    let candidates = methods.filter { $0.name.text == "actionCandidates" }
    let expectedCandidates = """
        var result: [Action] = []
        try _visitActionCandidates { result.append($0) }
        return result
        """
    guard candidates.count == 1, let candidateBody = candidates.first?.body?.statements,
          Array(candidateBody.tokens(viewMode: .sourceAccurate)).map(\.text)
            == tokens(expectedCandidates) else {
        throw invalid("native.action.candidates", "the public action list delegates to the candidate visitor")
    }
    let visitors = methods.filter {
        $0.name.text == "_visitSuccessors"
            && $0.signature.parameterClause.parameters.last?.firstName.text == "onEvaluationFailure"
    }
    // Each template line ends at a token boundary. Verify the complete token stream without parsing nested closures again.
    let failureVisitor = """
    private func _visitSuccessors(checking context: inout CheckingContext<CheckingRegisters>?,
                                  _ visit: (Action, Self) throws -> \(nativeBoolType),
                                  onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
        var found = false
        do {
            func _visitAction(_ action: Action) throws {
                var callbackFailed = false
                var failures: [NativeMachineEvaluationError] = []
                do {
                    failures = try _visitSuccessors(for: action, checking: &context) { execution in
                        found = true
                        do {
                            if try !visit(action, Self(execution: execution\(configurationArguments))) {
                                throw _StopSuccessorTraversal()
                            }
                        } catch {
                            callbackFailed = true
                            throw error
                        }
                    }
                } catch let reason as NativeMachineEvaluationError where !callbackFailed && reason.isModelEvaluationFailure {
                    failures.append(reason)
                } catch {
                    throw error
                }
                for reason in failures {
                    if try !onEvaluationFailure(action, reason) {
                        throw _StopSuccessorTraversal()
                    }
                }
            }
            try _visitActionCandidates(_visitAction)
        } catch is _StopSuccessorTraversal {
        }
        return found
    }
    """
    guard visitors.count == 1, let visitor = visitors.first,
          Array(visitor.tokens(viewMode: .sourceAccurate)).map(\.text)
            == failureVisitor.split(separator: "\n").flatMap({ tokens(String($0)) }) else {
        throw invalid("native.action.failureRouting",
            "preserve every successor and forward its exact action and evaluation failure")
    }
    let sources = methods.filter { $0.name.text == "_visitActionCandidates" }
    guard sources.count == 1, let body = sources.first?.body?.statements,
          body.count == candidatePlans.count else {
        throw invalid("native.action.candidateSource", "one candidate block per compiled action")
    }
    for (statement, plan) in zip(body, candidatePlans) {
        let bound = boundRoutes.first { $0.name == plan.name }
        guard bound == nil || bound?.bindings.count == plan.labels.count else {
            throw invalid("native.action.candidateSource", "every checked domain binds one candidate argument")
        }
        guard let action = statement.item.as(DoStmtSyntax.self), action.catchClauses.isEmpty else {
            throw invalid("native.action.candidateSource", "one unguarded candidate block for \(plan.name)")
        }
        var statements = action.body.statements
        var boundNames: [String] = []
        for index in plan.labels.indices {
            guard statements.count == 1,
                  let loop = statements.first?.item.as(ForStmtSyntax.self),
                  let name = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  loop.whereClause == nil, loop.tryKeyword == nil, loop.awaitKeyword == nil else {
                throw invalid("native.action.candidateSource", "one ordered binding loop for \(plan.name)")
            }
            if let binding = bound?.bindings[index],
               name != binding.name ||
               Array(loop.sequence.tokens(viewMode: .sourceAccurate)).map(\.text) != tokens(scalarDomain(binding)) {
                throw invalid("native.action.candidateSource", "the compiled literal domain binds \(binding.name)")
            }
            boundNames.append(name)
            statements = loop.body.statements
        }
        let arguments = zip(plan.labels, boundNames).map { ($0.0 == "_" ? "" : $0.0 + ": ") + $0.1 }.joined(separator: ", ")
        let candidate = ".\(plan.name)" + (arguments.isEmpty ? "" : "(\(arguments))")
        guard statements.count == 1, let call = statements.first,
              Array(call.tokens(viewMode: .sourceAccurate)).map(\.text)
                == tokens("try visit(\(candidate))") else {
            throw invalid("native.action.candidateSource", "the bound values reach \(plan.name) exactly once")
        }
    }
}

private func isTotalScalarAssignment(_ root: CompiledActionExpr) -> Bool {
    func scalar(_ expression: CompiledExpression) -> Bool {
        guard expression.children.isEmpty else { return false }
        switch expression.operation {
        case .stateVariable, .boundValue:
            return expression.resultType == .int || expression.resultType == .bool
        case .value(.integer): return expression.resultType == .int
        case .value(.boolean): return expression.resultType == .bool
        default: return false
        }
    }
    var pending = [root]
    while let node = pending.popLast() {
        switch node {
        case .define(_, let value, let body):
            guard scalar(value) else { return false }
            pending.append(body)
        case .and(let left, let right):
            pending.append(right)
            pending.append(left)
        case .assign(_, let value):
            guard scalar(value) else { return false }
        case .unchanged: break
        case .guard_(let value):
            guard value.operation == .value(.boolean(true)), value.resultType == .bool,
                  value.children.isEmpty else { return false }
        default: return false
        }
    }
    return true
}

struct NativeIntegerRepresentation {
    let type: String
    let literalOwner: String
    let cases: [(name: String, value: Int)]

    func projectedValue(_ operand: String) -> String {
        let arms = cases.map { member in
            let value = member.value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(member.value)
            return "case .\(member.name): return \(value)"
        }.joined(separator: "\n")
        return "({ (value: \(type)) -> \(nativeIntType) in\nswitch value { \(arms) } })(\(operand))"
    }
}

extension NativeSwiftEmitter {
    func nativeIntegerRepresentation(_ type: CompiledValueType) -> NativeIntegerRepresentation? {
        let cases: [(String, CompiledValue)]
        let literalOwner: String
        let swiftName: String
        switch type {
        case .named(let name) where !name.hasSuffix("?"):
            guard let members = program.enums.cases[name],
                  let spelledType = try? swiftType(type) else { return nil }
            swiftName = spelledType
            cases = members.map { (enumMember($0.name, of: name), $0.value) }
            literalOwner = name
        case .finite(let members):
            guard let spelledType = try? swiftType(type) else { return nil }
            swiftName = spelledType
            cases = members.enumerated().map { (finiteCaseName(members, index: $0.offset), $0.element) }
            literalOwner = swiftName
        default: return nil
        }
        let integers = cases.compactMap { name, value -> (name: String, value: Int)? in
            guard case .integer(let integer) = value else { return nil }
            return (name, integer)
        }
        guard !integers.isEmpty, integers.count == cases.count else { return nil }
        return .init(type: swiftName, literalOwner: literalOwner, cases: integers)
    }
}

// These reads have already evaluated. Distinct slots can share one compatibility check.
private func capturedWriteGroup(_ root: CompiledActionExpr, in program: CompiledProgram)
    -> [(target: VariableID, binding: BinderID)]? {
    guard case .and = root else { return nil }
    var pending = [root]
    var writes: [(target: VariableID, binding: BinderID)] = []
    var targets: Set<VariableID> = []
    while let node = pending.popLast() {
        switch node {
        case .and(let left, let right):
            pending.append(right)
            pending.append(left)
        case .guard_(let guardValue) where guardValue.booleanConstant == true && guardValue.authoredArmOffset == nil:
            continue
        case .assign(let target, let value):
            guard case .boundValue(let binding) = value.operation, value.children.isEmpty,
                  program.bindingTypes[binding] == value.resultType, program.variableTypes[target] == value.resultType,
                  !program.layout.parameters.contains(where: { $0.binder == binding }),
                  targets.insert(target).inserted else { return nil }
            writes.append((target, binding))
        default: return nil
        }
    }
    return writes.count > 1 ? writes : nil
}

struct CompactOperand {
    let syntax: ExprSyntax
    let tokens: [String]
    var source: String { syntax.description }

    init(_ source: String, fragments: NativeExpressionFragments? = nil) {
        syntax = NativeExpressionFragments.parse(source, fragments: fragments)
        tokens = syntax.tokens(viewMode: .sourceAccurate).map(\.text)
    }
}

// Parse the control structure separately so each already parsed operand is installed exactly once.
final class NativeExpressionFragments: SyntaxRewriter {
    private var operands: [String: ExprSyntax] = [:]
    private var pending: [(name: String, source: String)] = []

    func insert(_ operand: ExprSyntax) -> String {
        let name = "_swiftTLA_operand_\(operands.count + pending.count)"
        operands[name] = operand
        return "#\(name)()"
    }

    // Children are registered before their parents. Parse after expression emission unwinds.
    func insert(_ source: String) -> String {
        let name = "_swiftTLA_operand_\(operands.count + pending.count)"
        pending.append((name, source))
        return "#\(name)()"
    }

    private func fill<Node: SyntaxProtocol>(_ node: Node) -> Node {
        operands.isEmpty ? node : rewrite(node).cast(Node.self)
    }

    func assemble<Node: SyntaxProtocol>(_ node: Node) -> Node {
        for entry in pending {
            operands[entry.name] = fill(Self.parse(entry.source))
        }
        pending.removeAll(keepingCapacity: true)
        return fill(node)
    }

    static func parse(_ source: String, fragments: NativeExpressionFragments? = nil) -> ExprSyntax {
        var parser = Parser(source, maximumNestingLevel: 256)
        let parsed = ExprSyntax.parse(from: &parser)
        return fragments?.assemble(parsed) ?? parsed
    }

    func declarations(_ source: String) throws -> [DeclSyntax] {
        try nativeDeclarations(source).map(assemble)
    }

    func statements(_ source: String) -> CodeBlockItemListSyntax {
        assemble(Parser.parse(source: source).statements)
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> ExprSyntax {
        guard let operand = operands[node.macroName.text] else { return super.visit(node) }
        return operand.with(\.leadingTrivia, node.leadingTrivia + operand.leadingTrivia)
            .with(\.trailingTrivia, operand.trailingTrivia + node.trailingTrivia)
    }
}

enum CompactStep {
    case binding(BinderID, CompiledExpression, [BinderID])
    case write(VariableID, CompiledExpression, [BinderID])
    case predicate(CompiledExpression, [BinderID])
    case condition(CompiledExpression, [BinderID])
    case otherwise, end
    case choice(BinderID, CompiledExpression)

    var writeTarget: VariableID? {
        if case .write(let id, _, _) = self { return id }
        return nil
    }

    var operandPath: String {
        switch self {
        case .binding(let id, _, _): return "native.action.binding.\(id.ordinal)"
        case .write(let id, _, _): return "native.action.write.\(id.ordinal)"
        case .predicate: return "native.action.guard"
        case .condition, .otherwise, .end: return "native.action.conditional"
        case .choice: return "native.action.choice"
        }
    }
}

extension NativeSwiftEmitter {
    fileprivate func compactSteps(for action: CompiledAction, body: CompiledActionExpr) -> [CompactStep]? {
        enum Segment {
            case visit(CompiledActionExpr, [BinderID])
            case otherwise(Set<VariableID>)
            case end
        }
        let counter = program.layout.variables.first { $0.declaration.origin == .programCounter }?.id
        let regions = action.bindings.isEmpty ? body.orderedAlternativeFailureRegions(afterControlGuardOf: counter) : []
        let projected = action.bindings.isEmpty && program.enums.projectedAssignmentBinders(in: body) != nil
        var pending: [Segment] = [.visit(body, [])]
        var steps: [CompactStep] = []
        var targets: Set<VariableID> = []
        var thenTargets: [Set<VariableID>] = []
        var declared: Set<BinderID> = []
        // Keep a control boundary for a condition Swift could fold from a local literal.
        // Otherwise a valid disabled action can generate an unreachable-statement error.
        var literalBindings: Set<BinderID> = []
        func readsLiteralBinding(_ root: CompiledExpression) -> Bool {
            guard !literalBindings.isEmpty else { return false }
            var pending = [root]
            var seen: Set<CompiledExpression> = []
            while let node = pending.popLast() {
                guard seen.insert(node).inserted else { continue }
                if case .boundValue(let id) = node.operation, literalBindings.contains(id) { return true }
                pending.append(contentsOf: node.children)
            }
            return false
        }
        var canStartChoice = true
        while let segment = pending.popLast() {
            switch segment {
            case .otherwise(let incoming):
                thenTargets.append(targets)
                targets = incoming
                steps.append(.otherwise)
            case .end:
                targets.formUnion(thenTargets.removeLast())
                steps.append(.end)
            case .visit(let node, let scope):
                switch node {
                case .assign(let target, let value):
                    guard targets.insert(target).inserted else { return nil }
                    if value.operation != .stateVariable(target) {
                        steps.append(.write(target, value, scope))
                        canStartChoice = false
                    }
                case .unchanged(let target):
                    guard targets.insert(target).inserted else { return nil }
                case .guard_(let predicate):
                    guard predicate.booleanConstant != false, !readsLiteralBinding(predicate) else { return nil }
                    steps.append(.predicate(predicate, scope))
                    if predicate.authoredArmOffset != nil { canStartChoice = false }
                case .define(let id, let rhs, let child):
                    guard declared.insert(id).inserted,
                          nativeActionFailureRecordingSource(value: rhs, site: id, action: action.id,
                            lexical: scope.map(binder), regions: regions, program: program,
                            projectedPreceding: projected ? [] : nil) == nil else { return nil }
                    canStartChoice = false
                    if case .value = rhs.operation { literalBindings.insert(id) }
                    else if readsLiteralBinding(rhs) { literalBindings.insert(id) }
                    steps.append(.binding(id, rhs, scope))
                    pending.append(.visit(child, scope + [id]))
                case .and(let left, let right):
                    pending.append(.visit(right, scope))
                    pending.append(.visit(left, scope))
                case .ifElse(let predicate, let yes, let no):
                    guard !readsLiteralBinding(predicate) else { return nil }
                    steps.append(.condition(predicate, scope))
                    pending += [.end, .visit(no, scope), .otherwise(targets), .visit(yes, scope)]
                case .existsAction(let id, let domain, let child):
                    guard pending.isEmpty, canStartChoice else { return nil }
                    canStartChoice = false
                    steps.append(.choice(id, domain))
                    pending.append(.visit(child, scope + [id]))
                case .or: return nil
                }
            }
        }
        return steps
    }

    private mutating func compactOperand(_ value: CompiledExpression) throws -> CompactOperand {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        return try CompactOperand(expression(value), fragments: fragments)
    }

    mutating func checkedCompactValue(_ value: CompiledExpression, target: VariableID? = nil, scope: [BinderID],
        check: ActionOperandCheck, requireScalar: Bool = false) throws -> CompactOperand {
        let operand = try compactOperand(value)
        let source = operand.source
        let actual = operand.tokens
        let parameters = scope.map(binder)
        let path = "native.action.straightLine"
        if try target != nil || !check.verifyProjectedInitializer(value, parameters: parameters, actual: actual, at: path) {
            if let checked = check.checkedValueTokens(value, parameters: parameters, actual: actual) {
                guard check.canonicalPredicateNames(checked.expected) == check.canonicalPredicateNames(checked.actual) else {
                    throw check.invalid(path, "the compiled operand", source)
                }
            } else if requireScalar || check.booleanPredicateNodes(value) != nil
                        || (target != nil && check.requiresLiteralCheck(value)) {
                throw check.invalid(path, "a checked scalar expression", source)
            }
        }
        if let id = target {
            guard check.slotName(id) == variable(id) else { throw check.invalid(path, "the compiled target", variable(id)) }
            if value.operation == .except, value.resultType == .dictionary(.string, .controlLocation) {
                try check.verifyControlUpdate(source, path: path)
            }
        }
        return operand
    }

    mutating func checkedCompactPredicate(_ predicate: CompiledExpression, scope: [BinderID], check: ActionOperandCheck) throws -> CompactOperand {
        let operand = try compactOperand(predicate)
        let source = operand.source
        let actual = operand.tokens
        let parameters = scope.map(binder)
        let checked: (expected: [String], actual: [String])?
        if let scalar = check.scalarPredicateTokens(predicate, parameters: parameters) {
            checked = (scalar, actual)
        } else if let tree = check.checkedBooleanTree(predicate, parameters: parameters, actual: actual) {
            checked = (CompactOperand(tree.source).tokens, tree.actual)
        } else if check.booleanPredicateNodes(predicate) != nil {
            throw check.invalid("native.action.straightLine", "a complete Boolean predicate", source)
        } else {
            checked = nil
        }
        if let checked, check.canonicalPredicateNames(checked.expected) != check.canonicalPredicateNames(checked.actual) {
            throw check.invalid("native.action.straightLine", "the compiled predicate", source)
        }
        return operand
    }

    fileprivate mutating func compactTransition(_ steps: [CompactStep], action: CompiledAction,
        signature: String, name actionName: String, guards: NativeCheckingGuards?,
        observed: FunctionDeclSyntax? = nil, requireScalarLeaves: Bool = false) throws -> DeclSyntax {
        guard var method = try nativeDeclarations(signature + " {}").first?.as(FunctionDeclSyntax.self) else {
            throw unsupported("transition signature")
        }
        let check = try ActionOperandCheck(visitor: method, program: program, stateFields: stateMemberNames,
            externalBindings: action.bindings, integerRepresentation: nativeIntegerRepresentation)
        let requireScalar = requireScalarLeaves || isTotalScalarAssignment(action.body) || program.requiresOrderedIntOutput(action.id)
        func words(_ syntax: some SyntaxProtocol) -> [String] {
            syntax.tokens(viewMode: .sourceAccurate).map(\.text)
        }
        struct Choice {
            let domain: CompactOperand
            let element: String
            let binder: String
            let preparation: String
            let guards: [String]
            let paths: [String]
            let canThrow: Bool
        }
        let operands = NativeExpressionFragments()
        var choice: Choice?
        var lines: [String] = []
        var instructions: [String] = []
        var paths: [String] = []
        var mutable = false
        var canThrow = false
        var bindings: [String: (line: Int, token: Int, end: Int)] = [:]
        for (index, step) in steps.enumerated() {
            switch step {
            case .binding(_, let value, let scope), .write(_, let value, let scope):
                let operand = try checkedCompactValue(value, target: step.writeTarget, scope: scope, check: check, requireScalar: requireScalar)
                let source = operands.insert(operand.syntax)
                let actual = operand.tokens
                canThrow = canThrow || actual.contains("try")
                if case .binding(let id, _, _) = step {
                    let name = binder(id)
                    bindings[name] = (lines.count, instructions.count + 1, instructions.count + 3 + actual.count)
                    instructions += ["let", name, "="] + actual
                    lines.append("let \(name) = \(source)")
                } else if case .write(let id, _, _) = step {
                    let slot = variable(id)
                    mutable = true
                    instructions += ["updates", ".", slot, "="] + actual
                    lines.append("updates.\(slot) = \(source)")
                }
            case .predicate(let predicate, let scope), .condition(let predicate, let scope):
                let guardStep: Bool
                if case .predicate = step { guardStep = true } else { guardStep = false }
                if !guardStep || predicate.booleanConstant != true {
                    let operand = try checkedCompactPredicate(predicate, scope: scope, check: check)
                    let source = operands.insert(operand.syntax)
                    let actual = operand.tokens
                    if guardStep { try guards?.record(predicate, source: operand.source, emitter: self) }
                    canThrow = canThrow || actual.contains("try")
                    if guardStep {
                        instructions += ["guard"] + actual + ["else", "{", "return"] + (choice == nil ? ["[", "]"] : ["nil"]) + ["}"]
                        lines.append("guard \(source) else { return \(choice == nil ? "[]" : "nil") }")
                    } else {
                        instructions += ["if"] + actual + ["{"]
                        lines.append("if \(source) {")
                    }
                }
                if guardStep, let offset = predicate.authoredArmOffset {
                    mutable = true
                    instructions += ["updates", "=", "updates", ".", "entering", "(", String(offset), ")"]
                    lines.append("updates = updates.entering(\(offset))")
                }
            case .otherwise:
                lines.append("} else {")
                instructions += ["}", "else", "{"]
            case .end:
                lines.append("}")
                instructions.append("}")
            case .choice(let id, let domainExpression):
                guard let type = program.bindingTypes[id] else { throw unsupported("missing choice element type") }
                let fragments = NativeExpressionFragments()
                let members = fragments.insert(try compactOperand(domainExpression).syntax)
                let domain = try CompactOperand("\(members).sorted(by: \(ordering(type)))", fragments: fragments)
                choice = Choice(domain: domain, element: try swiftType(type), binder: binder(id),
                    preparation: lines.joined(separator: "\n"), guards: instructions, paths: paths, canThrow: canThrow || domain.tokens.contains("try"))
                lines = []
                instructions = []
                paths = []
                canThrow = false
            }
            let path: String
            switch step {
            case .predicate, .condition, .otherwise, .end, .choice: path = "\(step.operandPath).\(index)"
            default: path = step.operandPath
            }
            if observed != nil {
                paths.append(contentsOf: repeatElement(path, count: instructions.count - paths.count))
            }
        }
        // Superseded assignments still evaluate at their original sites and can fail.
        let reads = Set(instructions.enumerated().compactMap { offset, token in
            bindings[token].flatMap { $0.token == offset ? nil : token }
        })
        // Preserve the identity of a reached binding even when a later assignment supersedes it.
        var discards: [Int: String] = [:]
        for (name, binding) in bindings where !reads.contains(name) {
            discards[binding.end - 1] = name
            lines[binding.line] += "\n_ = \(name)"
        }
        if !discards.isEmpty {
            if observed != nil {
                paths = paths.enumerated().flatMap { index, path in
                    repeatElement(path, count: discards[index] == nil ? 1 : 4)
                }
            }
            instructions = instructions.enumerated().flatMap { index, token in
                discards[index].map { [token, "_", "=", $0] } ?? [token]
            }
        }
        let evaluation = lines.joined(separator: "\n")
        func catching(_ evaluation: String, _ canThrow: Bool) -> String {
            canThrow ? """
            do {
                \(evaluation)
            } catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure {
                return [failure]
            }
            """ : evaluation
        }
        func checkedWords(_ operands: [String], _ canThrow: Bool) -> [String] {
            guard canThrow else { return operands }
            return ["do", "{"] + operands + ["}", "catch", "let", "failure", "as", "NativeMachineEvaluationError",
                "where", "failure", ".", "isModelEvaluationFailure", "{", "return", "[", "failure", "]", "}"]
        }
        let initialise = "\(mutable ? "var" : "let") updates = _Updates()"
        let initialWords = [mutable ? "var" : "let", "updates", "=", "_Updates", "(", ")"]
        let code: String
        var expected = ["{"]
        var operandRegions: [(start: Int, paths: [String])] = []
        if let choice {
            let prepare = choice.preparation + "\nchoices = " + operands.insert(choice.domain.syntax)
            code = """
            let choices: [\(choice.element)]
            \(catching(prepare, choice.canThrow))
            return try SwiftTLA._NativeMachineOperations.visitCandidates(choices, emit: _emit) { \(choice.binder) in
                \(initialise)
                \(evaluation)
                return updates
            }
            """
            var typeParser = Parser(choice.element)
            expected += ["let", "choices", ":", "["] + words(TypeSyntax.parse(from: &typeParser)) + ["]"]
            operandRegions.append((expected.count + (choice.canThrow ? 2 : 0), choice.paths))
            expected += checkedWords(choice.guards + ["choices", "="] + choice.domain.tokens, choice.canThrow)
            expected += ["return", "try", "SwiftTLA", ".", "_NativeMachineOperations", ".", "visitCandidates",
                         "(", "choices", ",", "emit", ":", "_emit", ")", "{", choice.binder, "in"]
            operandRegions.append((expected.count + initialWords.count, paths))
            expected += initialWords + instructions + ["return", "updates", "}"]
        } else {
            code = """
            \(initialise)
            \(catching(evaluation, canThrow))
            try _emit(updates)
            return []
            """
            operandRegions.append((expected.count + initialWords.count + (canThrow ? 2 : 0), paths))
            expected += initialWords + checkedWords(instructions, canThrow)
            expected += ["try", "_emit", "(", "updates", ")", "return", "[", "]"]
        }
        let source = """
        func transition() {
            // \(actionName)
            \(code)
        }
        """
        expected.append("}")
        var parser = Parser(source, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        guard !file.hasError, let skeleton = file.statements.first?.item.as(FunctionDeclSyntax.self)?.body else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.action.straightLine", expected: "a valid straight-line transition",
                actual: "invalid generated Swift", nextSafeAction: "Report this native code generation failure.")
        }
        let body = operands.assemble(skeleton)
        // Match the final Swift operands against the compiled operands in execution order.
        // In particular, delivery must remain outside the model-failure handler.
        let actualBody = observed?.body ?? body
        let emitted = words(actualBody)
        if let observed {
            guard words(observed.signature) == words(method.signature), words(observed.modifiers) == words(method.modifiers) else {
                throw check.invalid("native.action.entry", "the action visitor signature", actionName)
            }
        }
        let expectedTokens = body.tokens(viewMode: .sourceAccurate)
        let actualTokens = actualBody.tokens(viewMode: .sourceAccurate)
        let kinds = observed == nil ? expected.count : zip(expectedTokens, actualTokens).prefix { lhs, rhs in
            if case .identifier = lhs.tokenKind, case .identifier = rhs.tokenKind { return true }
            return lhs.tokenKind == rhs.tokenKind
        }.count
        let compared = observed == nil ? emitted : check.canonicalPredicateNames(emitted)
        let wanted = observed == nil ? expected : check.canonicalPredicateNames(expected)
        guard actualBody.hasError == false, wanted == compared, kinds == expected.count else {
            let index = min(kinds, zip(compared, wanted).prefix { $0 == $1 }.count)
            let path = operandRegions.first { $0.paths.indices.contains(index - $0.start) }
                .map { $0.paths[index - $0.start] } ?? "native.action.straightLine"
            let expectedOperand = expected.dropFirst(index).prefix(4).joined(separator: " ")
            let emittedOperand = emitted.dropFirst(index).prefix(4).joined(separator: " ")
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: path, expected: "the checked guards, bindings and writes followed by one yield",
                actual: "\(actionName) at token \(index) expected \(expectedOperand), found \(emittedOperand)",
                nextSafeAction: "Report this native code generation failure.")
        }
        method.body = body
        return DeclSyntax(method)
    }
}

struct ActionOperandCheck {
    let program: CompiledProgram
    let stateFields: [VariableID: String]
    let integerRepresentation: ((CompiledValueType) -> NativeIntegerRepresentation?)?
    private var externalScalarNames: Set<String> = []

    init(program: CompiledProgram, stateFields: [VariableID: String],
         integerRepresentation: ((CompiledValueType) -> NativeIntegerRepresentation?)?) {
        self.program = program
        self.stateFields = stateFields
        self.integerRepresentation = integerRepresentation
    }

    init(visitor: FunctionDeclSyntax, program: CompiledProgram, stateFields: [VariableID: String],
         externalBindings: [CompiledActionBinding],
         integerRepresentation: ((CompiledValueType) -> NativeIntegerRepresentation?)?) throws {
        self.init(program: program, stateFields: stateFields, integerRepresentation: integerRepresentation)
        for binding in externalBindings {
            let type = program.bindingTypes[binding.binder]
            // shortcut: only scalar outer binders have an independent leaf rule; extend this when other value encodings are checked.
            guard type == .int || type == .bool else { continue }
            guard let sourceName = program.binderNames[binding.binder] else {
                throw invalid("native.action.parameter", "a compiled scalar binder name", "missing binder")
            }
            let name = "_\(sourceName)_\(binding.binder.ordinal)"
            let matches: [FunctionParameterSyntax] = visitor.signature.parameterClause.parameters.filter {
                $0.firstName.text == name &&
                    Array($0.type.tokens(viewMode: .sourceAccurate)).map(\.text) == (type == .int ? nativeIntTypeTokens : nativeBoolTypeTokens)
            }
            guard matches.count == 1 else {
                throw invalid("native.action.parameter", "one typed outer parameter for \(name)", "missing or wrong type")
            }
            externalScalarNames.insert(name)
        }
    }

    func invalid(_ path: String, _ expected: String, _ actual: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation, path: path,
            expected: expected, actual: actual,
            nextSafeAction: "Report this native code generation failure."
        )
    }
    func requiresLiteralCheck(_ value: CompiledExpression) -> Bool {
        if case .controlLocation = value.operation { return true }
        if case .value(.set) = value.operation, case .set(let element) = value.resultType {
            return element == .int || element == .bool
        }
        return false
    }

    func verifyControlUpdate(_ source: String, path: String) throws {
        let expression = Parser.parse(source: source).statements.first?.item.as(TupleExprSyntax.self)
        let call = expression?.elements.first?.expression.as(TryExprSyntax.self)?.expression.as(FunctionCallExprSyntax.self)
        let statements = call?.calledExpression.as(ClosureExprSyntax.self)?.statements.map {
            $0.tokens(viewMode: .sourceAccurate).map(\.text)
        } ?? []
        let operands = ["_replacementValue", "_originalValue", "_updatedKey"]
        guard statements.count == 4,
              zip(statements, operands).allSatisfy({ $0.starts(with: ["let", $1, "="]) }),
              statements.last == ["return", "SwiftTLA", ".", "_NativeMachineOperations", ".", "functionUpdatedIfChanged", "(", "_originalValue", ",", "at", ":", "_updatedKey", ",", "to", ":", "_replacementValue", ")"] else {
            throw invalid(path, "ordered operands and a control-location update", source)
        }
    }

    func stringComparisonSource(_ expression: CompiledExpression, parameters: [String]) -> String? {
        guard expression.resultType == .bool, expression.children.count == 2,
              expression.children.allSatisfy({ $0.resultType == .string }) else { return nil }
        let symbol: String
        switch expression.operation {
        case .equal: symbol = "=="
        case .notEqual: symbol = "!="
        default: return nil
        }
        func operand(_ node: CompiledExpression) -> String? {
            switch node.operation {
            case .stateVariable(let variable):
                return stateFields[variable].map { "state.state.\($0)" }
            case .boundValue(let binding) where program.bindingTypes[binding] == .string:
                guard let name = program.binderNames[binding].map({ "_\($0)_\(binding.ordinal)" }),
                      parameters.contains(name) else { return nil }
                return name
            case .value(.string(let value)):
                return "SwiftTLA._NativeString(formalString: \(String(reflecting: value)))"
            default: return nil
            }
        }
        guard let left = operand(expression.children[0]),
              let right = operand(expression.children[1]) else { return nil }
        return "(\(left) \(symbol) \(right))"
    }
    func slotName(_ id: VariableID) -> String? {
        guard let declaration = program.layout.variables.first(where: { $0.id == id })?.declaration else {
            return nil
        }
        let name = String(declaration.name.unicodeScalars.map { scalar -> Character in
            switch scalar.value {
            case 65...90, 97...122, 48...57, 95: Character(String(scalar))
            default: "_"
            }
        })
        return "_value_\(name)_\(id.ordinal)"
    }
    func controlComparisonSource(_ expression: CompiledExpression) -> String? {
        guard expression.resultType == .bool, expression.children.count == 2,
              expression.children.allSatisfy({ $0.resultType == .controlLocation }) else { return nil }
        let symbol: String
        switch expression.operation {
        case .equal: symbol = "=="
        case .notEqual: symbol = "!="
        default: return nil
        }
        func operand(_ node: CompiledExpression) -> String? {
            switch node.operation {
            case .stateVariable(let id) where program.layout.variables.contains(where: {
                $0.id == id && $0.declaration.origin == .programCounter
            }):
                return slotName(id).map { "state.\($0)" }
            case .controlLocation(let id) where program.layout.controlLocations.contains(where: { $0.id == id }):
                return "_ControlLocation.location\(id.ordinal)"
            default: return nil
            }
        }
        guard let left = operand(expression.children[0]),
              let right = operand(expression.children[1]) else { return nil }
        return "(\(left) \(symbol) \(right))"
    }
    let stackFrame = CompiledValueType.tuple([.int, .bool])
    let stackFrameType = "Pair<\(nativeIntType), \(nativeBoolType)>"
    func representedRead(_ expression: CompiledExpression, parameters: [String]) -> String? {
        guard expression.children.isEmpty else { return nil }
        switch expression.operation {
        case .stateVariable(let id) where program.variableTypes[id] == expression.resultType:
            return stateFields[id].map { "state.state.\($0)" }
        case .boundValue(let id) where program.bindingTypes[id] == expression.resultType:
            if let parameter = program.layout.parameters.first(where: { $0.binder == id }) {
                return "configuration.`\(parameter.reference.name)`"
            }
            guard let name = program.binderNames[id].map({ "_\($0)_\(id.ordinal)" }),
                  parameters.contains(name) else { return nil }
            return name
        default: return nil
        }
    }
    typealias IntegerProjection = (representation: NativeIntegerRepresentation, operand: String)
    func directScalarTokens(
        _ expression: CompiledExpression, parameters: [String],
        projectionTokens: ((IntegerProjection) -> [String])? = nil
    ) -> [String]? {
        guard expression.resultType == .int || expression.resultType == .bool else { return nil }
        switch expression.operation {
        case .stateVariable(let variable):
            return stateFields[variable].map { ["state", ".", "state"] + $0.split(separator: ".").flatMap { [".", String($0)] } }
        case .tupleLength where expression.resultType == .int && expression.children.count == 1:
            let sequence = expression.children[0]
            guard case .array = sequence.resultType,
                  case .stateVariable(let variable) = sequence.operation,
                  let field = stateFields[variable] else { return nil }
            return ["(", "state", ".", "state", ".", field, ".", "count", ")"]
        case .tupleAccess(let position) where expression.children.count == 1 && (1...2).contains(position):
            let frame = expression.children[0]
            guard frame.resultType == stackFrame, frame.children.isEmpty,
                  case .boundValue(let binding) = frame.operation, program.bindingTypes[binding] == stackFrame,
                  expression.resultType == (position == 1 ? .int : .bool),
                  let name = program.binderNames[binding].map({ "_\($0)_\(binding.ordinal)" }),
                  parameters.contains(name) else { return nil }
            return [name, ".", position == 1 ? "first" : "second"]
        case .boundValue(let binding) where program.bindingTypes[binding] == expression.resultType:
            if let parameter = program.layout.parameters.first(where: { $0.binder == binding }) {
                return Parser.parse(source: "configuration.`\(parameter.reference.name)`")
                    .tokens(viewMode: .sourceAccurate).map(\.text).filter { !$0.isEmpty }
            }
            guard let name = program.binderNames[binding].map({ "_\($0)_\(binding.ordinal)" }),
                  parameters.contains(name) || externalScalarNames.contains(name) else { return nil }
            return [name]
        case .convert where expression.resultType == .int:
            guard let read = program.integerReadComputation(expression),
                  let representation = integerRepresentation?(read.resultType),
                  let operand = representedRead(read, parameters: parameters) else { return nil }
            if let projectionTokens { return projectionTokens((representation, operand)) }
            let projection = representation.projectedValue(operand)
            return Parser.parse(source: projection).tokens(viewMode: .sourceAccurate)
                .filter { $0.tokenKind != .endOfFile }.map(\.text)
        case .value(.integer(let integer)) where expression.resultType == .int:
            if integer == Int.min { return ["SwiftTLA", ".", "_nativeIntMinimum", "(", ")"] }
            return integer < 0 ? ["-", String(integer.magnitude)] : [String(integer)]
        case .value(.boolean(let value)) where expression.resultType == .bool:
            return [value ? "true" : "false"]
        default:
            return nil
        }
    }
    func arithmeticIntTokens(
        _ expression: CompiledExpression, parameters: [String],
        onProjection: ((Int, IntegerProjection) -> Void)? = nil
    ) -> [String]? {
        func checkedOperation(_ operation: CompiledOperation) -> (name: String, rightFirst: Bool, arity: Int)? {
            switch operation {
            case .add: return ("add", false, 2)
            case .subtract: return ("subtract", false, 2)
            case .multiply: return ("multiply", false, 2)
            case .divide, .integerDivide: return ("divide", true, 2)
            case .modulo: return ("modulo", true, 2)
            case .negate: return ("negate", false, 1)
            default: return nil
            }
        }
        guard expression.resultType == .int,
              let rootOperation = checkedOperation(expression.operation) else { return nil }
        if rootOperation.rightFirst, expression.children.count == 2,
           expression.children.allSatisfy({ child in
               guard child.resultType == .int, child.children.isEmpty,
                     case .value(.integer) = child.operation else { return false }
               return true
           }),
           let left = directScalarTokens(expression.children[0], parameters: parameters),
           let right = directScalarTokens(expression.children[1], parameters: parameters) {
            return ["(", "try", "SwiftTLA", ".", "_NativeMachineOperations", ".", rootOperation.name, "("]
                + left + [","] + right + [")", ")"]
        }
        let prologue = ["(", "try", "{", "(", ")", "throws", "->"] + nativeIntTypeTokens + ["in"]
        var pending: [(expression: CompiledExpression, expanded: Bool)] = [(expression, false)]
        var values: [String] = []
        var statements: [String] = []
        var ordinal = 0
        while let (node, expanded) = pending.popLast() {
            guard node.resultType == .int else { return nil }
            let name = "_arithmetic\(ordinal)"
            let binding = ["let", name, ":"] + nativeIntTypeTokens + ["="]
            let value: [String]
            if let operation = checkedOperation(node.operation) {
                guard node.children.count == operation.arity else { return nil }
                if !expanded {
                    pending.append((node, true))
                    let order = operation.rightFirst ? Array(node.children.reversed()) : node.children
                    pending.append(contentsOf: order.reversed().map { ($0, false) })
                    continue
                }
                guard values.count >= operation.arity else { return nil }
                let operands = Array(values.suffix(operation.arity))
                values.removeLast(operation.arity)
                let arguments = operation.rightFirst ? Array(operands.reversed()) : operands
                let helper = operation.name == "add" ? ["_nativeIntAdd"] : ["_NativeMachineOperations", ".", operation.name]
                value = ["try", "SwiftTLA", "."] + helper + ["("] +
                    arguments.enumerated().flatMap { index, argument in
                        index == 0 ? [argument] : [",", argument]
                    } + [")"]
            } else {
                let offset = prologue.count + statements.count + binding.count
                let projectionTokens: ((IntegerProjection) -> [String])? = onProjection.map { observe in
                    { projection in observe(offset, projection); return [] }
                }
                guard let direct = directScalarTokens(node, parameters: parameters,
                    projectionTokens: projectionTokens) else { return nil }
                value = direct
            }
            ordinal += 1
            statements += binding + value
            values.append(name)
        }
        guard values.count == 1, let result = values.first else { return nil }
        return prologue + statements + ["return", result, "}", "(", ")", ")"]
    }
    func rangeMembershipSource(_ expression: CompiledExpression, parameters: [String]) -> String? {
        guard expression.operation == .in, expression.resultType == .bool,
              expression.children.count == 2, expression.children[0].resultType == .int,
              expression.children[1].resultType == .set(.int) else { return nil }
        var pending = [expression.children[1]]
        var hasRange = false
        while let node = pending.popLast() {
            if node.operation == .integerRange { hasRange = true; break }
            switch node.operation {
            case .union, .intersection, .setDifference: pending += node.children
            case .ifThenElse: pending += node.children.dropFirst()
            default: break
            }
        }
        guard hasRange else { return nil }
        func scalar(_ node: CompiledExpression) -> String? {
            (directScalarTokens(node, parameters: parameters)
                ?? arithmeticIntTokens(node, parameters: parameters)).map { $0.joined(separator: " ") }
        }
        var ordinal = 0
        func domain(_ node: CompiledExpression) -> (declaration: String, call: String)? {
            guard node.resultType == .set(.int) else { return nil }
            let name = "_membershipPredicate\(ordinal)"
            ordinal += 1
            let body: String
            switch node.operation {
            case .integerRange:
                guard node.children.count == 2,
                      let lower = scalar(node.children[0]), let upper = scalar(node.children[1]) else { return nil }
                body = "let bounds = (\(lower), \(upper))\nreturn { candidate in bounds.0 <= candidate && candidate <= bounds.1 }"
            case .integerSet:
                body = "return { _ in true }"
            case .setLiteral:
                let members = node.children.compactMap(scalar)
                guard members.count == node.children.count else { return nil }
                body = "let members = Set<\(nativeIntType)>([\(members.joined(separator: ", "))])\nreturn { members.contains($0) }"
            case .union, .intersection, .setDifference:
                guard node.children.count == 2,
                      let left = domain(node.children[0]), let right = domain(node.children[1]) else { return nil }
                let operation = node.operation == .union ? "left(candidate) || right(candidate)"
                    : node.operation == .intersection ? "left(candidate) && right(candidate)" : "left(candidate) && !right(candidate)"
                body = "\(left.declaration)\n\(right.declaration)\nlet left = \(left.call)\nlet right = \(right.call)\nreturn { candidate in \(operation) }"
            case .ifThenElse:
                guard node.children.count == 3,
                      let first = domain(node.children[1]), let second = domain(node.children[2]),
                      let condition = scalarPredicateTokens(node.children[0], parameters: parameters) else { return nil }
                body = "\(first.declaration)\n\(second.declaration)\nif \(condition.joined(separator: " ")) { return \(first.call) }\nreturn \(second.call)"
            default:
                // shortcut: callable domain leaves need their own output rule before universal query claims.
                return nil
            }
            return ("func \(name)() throws -> ((\(nativeIntType)) -> \(nativeBoolType)) {\n\(body)\n}", "try \(name)()")
        }
        guard let predicate = domain(expression.children[1]), let candidate = scalar(expression.children[0]) else { return nil }
        return "(try { () throws -> \(nativeBoolType) in\n\(predicate.declaration)\nlet contains = \(predicate.call)\nlet candidate = \(candidate)\nreturn contains(candidate)\n}())"
    }
    func scalarPredicateTokens(_ expression: CompiledExpression, parameters: [String]) -> [String]? {
        if let source = controlComparisonSource(expression) {
            return Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                .map(\.text).filter { !$0.isEmpty }
        }
        if let source = stringComparisonSource(expression, parameters: parameters) {
            return Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                .map(\.text).filter { !$0.isEmpty }
        }
        guard expression.resultType == .bool else { return nil }
        var pending: [(expression: CompiledExpression, expanded: Bool)] = [(expression, false)]
        var values: [[String]] = []
        while let (node, expanded) = pending.popLast() {
            if case .not = node.operation {
                guard let source = shortCircuitPredicateSource(node, parameters: parameters) else { return nil }
                values.append(Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                    .map(\.text).filter { !$0.isEmpty })
                continue
            }
            if let direct = directScalarTokens(node, parameters: parameters)
                ?? arithmeticIntTokens(node, parameters: parameters) {
                values.append(direct)
                continue
            }
            if case .in = node.operation {
                if let source = rangeMembershipSource(node, parameters: parameters) {
                    values.append(Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                        .map(\.text).filter { !$0.isEmpty })
                    continue
                }
                guard node.children.count == 2,
                      case .set(let elementType) = node.children[1].resultType,
                      elementType == node.children[0].resultType,
                      elementType == .int || elementType == .bool,
                      let candidate = directScalarTokens(node.children[0], parameters: parameters)
                        ?? arithmeticIntTokens(node.children[0], parameters: parameters) else { return nil }
                let membersSource: String
                switch node.children[1].operation {
                case .setLiteral:
                    var members: [String] = []
                    for member in node.children[1].children {
                        guard member.resultType == elementType,
                              let tokens = directScalarTokens(member, parameters: parameters)
                                ?? arithmeticIntTokens(member, parameters: parameters) else { return nil }
                        members.append(tokens.joined(separator: " "))
                    }
                    let typeName = elementType == .int ? nativeIntType : nativeBoolType
                    membersSource = "Set<\(typeName)>([\(members.joined(separator: ", "))])"
                case .boundValue(let binding):
                    guard program.bindingTypes[binding] == node.children[1].resultType,
                          let parameter = program.layout.parameters.first(where: { $0.binder == binding })
                    else { return nil }
                    membersSource = "configuration.`\(parameter.reference.name)`"
                case .stateVariable(let variable):
                    guard let field = stateFields[variable] else { return nil }
                    membersSource = "state.state.\(field)"
                default: return nil
                }
                let source = "(\(membersSource).contains(\(candidate.joined(separator: " "))))"
                values.append(Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                    .map(\.text).filter { !$0.isEmpty })
                continue
            }
            let symbol: String
            switch node.operation {
            case .equal: symbol = "=="
            case .notEqual: symbol = "!="
            case .lessThan: symbol = "<"
            case .lessOrEqual: symbol = "<="
            case .greaterThan: symbol = ">"
            case .greaterOrEqual: symbol = ">="
            default: return nil
            }
            guard node.resultType == .bool, node.children.count == 2 else { return nil }
            let operandType = node.children[0].resultType
            guard operandType == node.children[1].resultType,
                  operandType == .int || ((symbol == "==" || symbol == "!=") && operandType == .bool)
            else { return nil }
            if !expanded {
                pending.append((node, true))
                pending.append(contentsOf: node.children.reversed().map { ($0, false) })
                continue
            }
            guard values.count >= 2 else { return nil }
            let operands = Array(values.suffix(2))
            values.removeLast(2)
            // The emitter writes an ordering against the literal `Int.max` through an opaque function.
            func operand(_ index: Int) -> [String] {
                if symbol != "==", symbol != "!=",
                   case .value(.integer(let value)) = node.children[index].operation, value == Int.max {
                    return ["SwiftTLA", ".", "_nativeIntMaximum", "(", ")"]
                }
                return operands[index]
            }
            values.append(["("] + operand(0) + [symbol] + operand(1) + [")"])
        }
        return values.count == 1 ? values[0] : nil
    }
    func booleanPredicateNodes(_ root: CompiledExpression) -> [CompiledExpression]? {
        guard root.resultType == .bool else { return nil }
        switch root.operation {
        case .and, .or, .ifThenElse, .not: break
        default: return nil
        }
        var ordered: [CompiledExpression] = []
        var seen: Set<CompiledExpression> = []
        var pending = [root]
        while let node = pending.popLast() {
            guard seen.insert(node).inserted else { continue }
            ordered.append(node)
            switch node.operation {
            case .and, .or:
                guard node.resultType == .bool, node.children.count == 2,
                      node.children.allSatisfy({ $0.resultType == .bool }) else { return nil }
                pending.append(contentsOf: node.children.reversed())
            case .ifThenElse:
                guard node.resultType == .bool, node.children.count == 3,
                      node.children.allSatisfy({ $0.resultType == .bool }) else { return nil }
                pending.append(contentsOf: node.children.reversed())
            case .not:
                guard node.resultType == .bool, node.children.count == 1,
                      node.children[0].resultType == .bool else { return nil }
                pending.append(node.children[0])
            default: break
            }
        }
        return ordered
    }
    func shortCircuitPredicateSource(
        _ root: CompiledExpression, parameters: [String], opaqueLeaves: Set<Int> = []
    ) -> String? {
        guard let ordered = booleanPredicateNodes(root) else { return nil }
        let identifiers = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })
        let declarations = ordered.compactMap { node -> String? in
            let id = identifiers[node]!
            let body: String
            switch node.operation {
            case .and, .or:
                let left = identifiers[node.children[0]]!
                let right = identifiers[node.children[1]]!
                let operation: String = if case .and = node.operation { "booleanAnd" } else { "booleanOr" }
                body = "return try SwiftTLA._NativeMachineOperations.\(operation)({ try _predicate\(left)() }, { try _predicate\(right)() })"
            case .ifThenElse:
                let condition = identifiers[node.children[0]]!
                let yes = identifiers[node.children[1]]!
                let no = identifiers[node.children[2]]!
                body = "return try SwiftTLA._NativeMachineOperations.booleanIf({ try _predicate\(condition)() }, ifTrue: { try _predicate\(yes)() }, ifFalse: { try _predicate\(no)() })"
            case .not:
                let child = identifiers[node.children[0]]!
                body = "return try SwiftTLA._NativeMachineOperations.booleanNot { try _predicate\(child)() }"
            default:
                // Preserve literal spelling; joining token text would split a String literal.
                if let source = stringComparisonSource(node, parameters: parameters) {
                    body = "return \(source)"
                } else if let tokens = scalarPredicateTokens(node, parameters: parameters) {
                    body = "return \(tokens.joined(separator: " "))"
                } else if opaqueLeaves.contains(id) {
                    body = "return __uncheckedPredicateLeaf\(id)__"
                } else {
                    return nil
                }
            }
            return "func _predicate\(id)() throws -> \(nativeBoolType) { \(body) }"
        }
        guard declarations.count == ordered.count else { return nil }
        return "(try { () throws -> \(nativeBoolType) in \(declarations.joined(separator: "\n")) return try _predicate0() }())"
    }
    func checkedBooleanTree(
        _ root: CompiledExpression, parameters: [String], actual: [String]
    ) -> (source: String, actual: [String])? {
        guard let ordered = booleanPredicateNodes(root) else { return nil }
        let opaque = Set(ordered.indices.filter { index in
            let node = ordered[index]
            switch node.operation {
            case .and, .or, .ifThenElse, .not: return false
            default: return scalarPredicateTokens(node, parameters: parameters) == nil
            }
        })
        guard !opaque.isEmpty else {
            return shortCircuitPredicateSource(root, parameters: parameters).map { ($0, actual) }
        }

        // shortcut: check the Boolean skeleton while treating unsupported leaves as opaque.
        // Their values still need independent output links before a full fidelity claim.
        var braceStack: [Int] = []
        var closeByOpen: [Int: Int] = [:]
        var declarations: [(depth: Int, open: Int)] = []
        let signature = ["(", ")", "throws", "->"] + nativeBoolTypeTokens + ["{"]
        for index in actual.indices {
            if actual[index] == "func", index + 2 + signature.count <= actual.count,
               actual[index + 1].hasPrefix("_predicate"),
               Int(actual[index + 1].dropFirst("_predicate".count)) != nil,
               Array(actual[(index + 2)..<(index + 2 + signature.count)]) == signature {
                declarations.append((braceStack.count, index + 1 + signature.count))
            }
            if actual[index] == "{" { braceStack.append(index) }
            if actual[index] == "}" {
                guard let open = braceStack.popLast() else { return nil }
                closeByOpen[open] = index
            }
        }
        guard braceStack.isEmpty,
              let outerDepth = declarations.map(\.depth).min() else { return nil }
        let outer = declarations.filter { $0.depth == outerDepth }
        guard outer.count == ordered.count,
              let source = shortCircuitPredicateSource(root, parameters: parameters, opaqueLeaves: opaque)
        else { return nil }
        var redacted = actual
        for index in opaque.sorted(by: >) {
            let function = outer[index]
            guard let close = closeByOpen[function.open],
                  function.open + 2 < close,
                  actual[function.open + 1] == "return" else { return nil }
            redacted.replaceSubrange((function.open + 2)..<close,
                with: ["__uncheckedPredicateLeaf\(index)__"])
        }
        return (source, redacted)
    }
    func canonicalPredicateNames(_ tokens: [String]) -> [String] {
        let declared = Set(tokens.indices.compactMap { index -> String? in
            guard index > 0, tokens[index - 1] == "func",
                  ["_predicate", "_membershipPredicate"].contains(where: {
                      tokens[index].hasPrefix($0) && Int(tokens[index].dropFirst($0.count)) != nil
                  }) else { return nil }
            return tokens[index]
        })
        var names: [String: String] = [:]
        var normalized: [String] = []
        normalized.reserveCapacity(tokens.count)
        for (index, token) in tokens.enumerated() {
            let declaration = index > 0 && tokens[index - 1] == "func"
            let call = index + 1 < tokens.count && tokens[index + 1] == "(" &&
                (index == 0 || tokens[index - 1] != ".")
            guard declared.contains(token), declaration || call else {
                normalized.append(token)
                continue
            }
            if let name = names[token] {
                normalized.append(name)
            } else {
                let name = "_predicate\(names.count)"
                names[token] = name
                normalized.append(name)
            }
        }
        return normalized
    }
    func domainRangeEqualitySource(_ root: CompiledExpression, parameters: [String]) -> String? {
        guard root.operation == .equal, root.resultType == .bool, root.children.count == 2 else { return nil }
        let domainFirst = root.children[0].operation == .domain && root.children[1].operation == .integerRange
        let rangeFirst = root.children[0].operation == .integerRange && root.children[1].operation == .domain
        guard domainFirst || rangeFirst else { return nil }
        let domain = root.children[domainFirst ? 0 : 1], range = root.children[domainFirst ? 1 : 0]
        // shortcut: dictionary state reads only; extend with independent function-child output rules.
        guard domain.children.count == 1, range.children.count == 2,
              domain.resultType == .set(.int), range.resultType == .set(.int),
              case .dictionary(.int, _) = domain.children[0].resultType,
              case .stateVariable(let id) = domain.children[0].operation,
              domain.children[0].children.isEmpty,
              program.variableTypes[id] == domain.children[0].resultType,
              let field = stateFields[id],
              let lower = directScalarTokens(range.children[0], parameters: parameters)
                ?? arithmeticIntTokens(range.children[0], parameters: parameters),
              let upper = directScalarTokens(range.children[1], parameters: parameters)
                ?? arithmeticIntTokens(range.children[1], parameters: parameters) else { return nil }
        let function = "let _domainFunction = state.state.\(field)"
        let bounds = "let _domainBounds = (\(lower.joined(separator: " ")), \(upper.joined(separator: " ")))"
        let bindings = domainFirst ? [function, bounds] : [bounds, function]
        return """
        (try { () throws -> \(nativeBoolType) in
            \(bindings.joined(separator: "\n"))
            guard !_domainFunction.isEmpty else { return _domainBounds.0 > _domainBounds.1 }
            let _domainLast = _domainBounds.0.addingReportingOverflow(_domainFunction.count - 1)
            return !_domainLast.overflow && _domainLast.partialValue == _domainBounds.1
                && _domainFunction.keys.allSatisfy { _domainBounds.0 <= $0 && $0 <= _domainBounds.1 }
        }())
        """
    }
    func verifyProjectedInitializer(
        _ value: CompiledExpression, parameters: [String], actual: [String], at path: String
    ) throws -> Bool {
        guard value.operation == .add || value.operation == .convert else { return false }
        var projections: [(offset: Int, projection: IntegerProjection)] = []
        let expected: [String]?
        if value.operation == .add {
            expected = arithmeticIntTokens(value, parameters: parameters) { offset, projection in
                projections.append((offset, projection))
            }
        } else {
            expected = directScalarTokens(value, parameters: parameters) { projection in
                projections.append((0, projection))
                return []
            }
        }
        guard let expected, !projections.isEmpty else { return false }

        func words(_ source: String) -> [String] {
            Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                .filter { $0.tokenKind != .endOfFile }.map(\.text)
        }
        var expectedOffset = 0
        var actualOffset = 0
        func requireFixedTokens(upTo end: Int) throws {
            let span = expected[expectedOffset..<end]
            guard actual[actualOffset...].starts(with: span, by: { $0.utf8.elementsEqual($1.utf8) }) else {
                throw invalid(path, "the captured value reads its compiled source",
                    "unexpected emitted token at \(actualOffset)")
            }
            actualOffset += span.count
            expectedOffset = end
        }
        for (offset, projection) in projections {
            try requireFixedTokens(upTo: offset)
            let type = words(projection.representation.type)
            let read = words(projection.operand)
            guard let decoded = decodeNativeIntReadProjection(actual[actualOffset...],
                       sourceType: type, reads: [read: projection.operand]),
                  decoded.read == projection.operand else {
                throw invalid(path, "the emitted integer projection reads its compiled source",
                    "expected the conversion of \(projection.operand)")
            }
            let observed = Dictionary(uniqueKeysWithValues: decoded.cases.map { ($0.key, $0.value) })
            for member in projection.representation.cases where observed[member.name] != member.value {
                let actual = observed[member.name].map(String.init) ?? "missing"
                throw invalid(path, "each emitted conversion case returns its declared integer",
                    "case \(member.name): expected \(member.value), actual \(actual)")
            }
            guard observed.count == projection.representation.cases.count else {
                throw invalid(path, "the complete declared integer conversion cases", "unexpected emitted conversion case")
            }
            actualOffset += decoded.consumed
        }
        try requireFixedTokens(upTo: expected.count)
        guard actualOffset == actual.endIndex else {
            throw invalid(path, "the complete emitted arithmetic expression", "trailing emitted tokens")
        }
        return true
    }
    func checkedValueTokens(
        _ expression: CompiledExpression, parameters: [String], actual: [String]
    ) -> (expected: [String], actual: [String])? {
        func tokens(_ source: String) -> [String] {
            Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
                .map(\.text).filter { !$0.isEmpty }
        }
        if let representation = integerRepresentation?(expression.resultType) {
            if case .value(.integer(let value)) = expression.operation,
               expression.children.isEmpty,
               let member = representation.cases.first(where: { $0.value == value }) {
                return (tokens("\(representation.literalOwner).\(member.name)"), actual)
            }
            if let read = representedRead(expression, parameters: parameters) {
                return (tokens(read), actual)
            }
        }
        if let source = domainRangeEqualitySource(expression, parameters: parameters) {
            return (tokens(source), actual)
        }
        if case .controlLocation(let id) = expression.operation,
           expression.resultType == .controlLocation, expression.children.isEmpty,
           program.layout.controlLocations.contains(where: { $0.id == id }) {
            return (tokens("_ControlLocation.location\(id.ordinal)"), actual)
        }
        if case .value(.set(let members)) = expression.operation,
           case .set(let element) = expression.resultType,
           expression.children.isEmpty, element == .int || element == .bool {
            let values = members.sorted().compactMap { member -> String? in
                switch (member, element) {
                case (.integer(let value), .int):
                    return value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(value)
                case (.boolean(let value), .bool):
                    return value ? "true" : "false"
                default:
                    return nil
                }
            }
            guard values.count == members.count else { return nil }
            let type = element == .int ? nativeIntType : nativeBoolType
            return (tokens("Set<\(type)>([\(values.joined(separator: ", "))])"), actual)
        }
        func elementTypeName(_ type: CompiledValueType) -> String? {
            switch type {
            case .int: nativeIntType
            case .bool: nativeBoolType
            default: type == stackFrame ? stackFrameType : nil
            }
        }
        func appendedSource(_ node: CompiledExpression) -> String? {
            if node.resultType == stackFrame {
                let pair: CompiledExpression
                if case .assertView(let shape) = node.operation, shape == .tuple([.integer, .boolean]),
                   node.children.count == 1, node.children[0].resultType == stackFrame {
                    pair = node.children[0]
                } else {
                    pair = node
                }
                guard pair.operation == .tupleLiteral, pair.children.count == 2,
                      pair.children[0].resultType == .int, pair.children[1].resultType == .bool,
                      let first = directScalarTokens(pair.children[0], parameters: parameters),
                      let second = directScalarTokens(pair.children[1], parameters: parameters) else { return nil }
                return "\(stackFrameType)(first: \(first.joined(separator: " ")), second: \(second.joined(separator: " ")))"
            }
            return (directScalarTokens(node, parameters: parameters)
                ?? arithmeticIntTokens(node, parameters: parameters)
                ?? scalarPredicateTokens(node, parameters: parameters))?.joined(separator: " ")
        }
        func checkedSequenceSource(_ node: CompiledExpression) -> String? {
            guard case .array(let element) = node.resultType,
                  let typeName = elementTypeName(element) else { return nil }
            switch node.operation {
            case .stateVariable(let variable):
                return stateFields[variable].map { "state.state.\($0)" }
            case .boundValue(let binding) where program.bindingTypes[binding] == node.resultType:
                guard let name = program.binderNames[binding].map({ "_\($0)_\(binding.ordinal)" }),
                      parameters.contains(name) else { return nil }
                return name
            case .tuplePrefix:
                guard node.children.count == 2,
                      node.children[0].resultType == node.resultType,
                      node.children[1].resultType == .int,
                      let sequence = checkedSequenceSource(node.children[0]),
                      let length = directScalarTokens(node.children[1], parameters: parameters)
                        ?? arithmeticIntTokens(node.children[1], parameters: parameters) else { return nil }
                return """
                (try { () throws -> [\(typeName)] in
                    let _sequenceValue = \(sequence)
                    let _prefixLength = \(length.joined(separator: " "))
                    return try SwiftTLA._NativeMachineOperations.sequencePrefix(_sequenceValue, length: _prefixLength)
                }())
                """
            case .tupleRemoving:
                guard node.children.count == 2,
                      node.children[0].resultType == node.resultType,
                      node.children[1].resultType == .int,
                      let sequence = checkedSequenceSource(node.children[0]),
                      let index = directScalarTokens(node.children[1], parameters: parameters)
                        ?? arithmeticIntTokens(node.children[1], parameters: parameters) else { return nil }
                return """
                (try { () throws -> [\(typeName)] in
                    let _sequenceValue = \(sequence)
                    let _sequenceIndex = \(index.joined(separator: " "))
                    return try SwiftTLA._NativeMachineOperations.sequenceRemoving(_sequenceValue, at: _sequenceIndex)
                }())
                """
            case .tupleConcatenate:
                guard node.children.count == 2,
                      node.children.allSatisfy({ $0.resultType == node.resultType }),
                      let left = checkedSequenceSource(node.children[0]),
                      let right = checkedSequenceSource(node.children[1]) else { return nil }
                return """
                (try { () throws -> [\(typeName)] in
                    let _leftValue: [\(typeName)] = \(left)
                    let _rightValue: [\(typeName)] = \(right)
                    let _rightElements = _rightValue
                    let _leftElements = _leftValue
                    return SwiftTLA._NativeMachineOperations.sequenceConcatenate(_leftElements, _rightElements)
                }())
                """
            case .tupleAppend:
                guard node.children.count == 2,
                      node.children[0].resultType == node.resultType,
                      node.children[1].resultType == element,
                      let sequence = checkedSequenceSource(node.children[0]),
                      let appended = appendedSource(node.children[1]) else { return nil }
                return """
                (try { () throws -> [\(typeName)] in
                    let _sequenceValue: [\(typeName)] = \(sequence)
                    let _appendedValue: \(typeName) = \(appended)
                    return SwiftTLA._NativeMachineOperations.sequenceAppend(_sequenceValue, _appendedValue)
                }())
                """
            default:
                return nil
            }
        }
        if (expression.resultType == .array(stackFrame) || expression.operation == .tuplePrefix ||
            expression.operation == .tupleRemoving || expression.operation == .tupleConcatenate ||
            expression.operation == .tupleAppend),
           let source = checkedSequenceSource(expression) {
            return (tokens(source), actual)
        }
        if expression.operation == .tupleLength,
           expression.children.count == 1,
           let sequence = checkedSequenceSource(expression.children[0]) {
            return (tokens("(\(sequence).count)"), actual)
        }
        if expression.operation == .tupleHead,
           expression.children.count == 1,
           let sequence = checkedSequenceSource(expression.children[0]) {
            return (tokens("(try SwiftTLA._NativeMachineOperations.sequenceHead(\(sequence)))"), actual)
        }
        if expression.operation == .tupleTail,
           expression.children.count == 1,
           let sequence = checkedSequenceSource(expression.children[0]) {
            return (tokens("(try SwiftTLA._NativeMachineOperations.sequenceTail(\(sequence)))"), actual)
        }
        if expression.operation == .tupleDynamicAccess,
           expression.children.count == 2,
           expression.children[1].resultType == .int,
           let typeName = elementTypeName(expression.resultType),
           let sequence = checkedSequenceSource(expression.children[0]),
           let index = directScalarTokens(expression.children[1], parameters: parameters)
                ?? arithmeticIntTokens(expression.children[1], parameters: parameters) {
            let source = """
            (try { () throws -> \(typeName) in
                let _sequenceValue = \(sequence)
                let _sequenceIndex = \(index.joined(separator: " "))
                return try SwiftTLA._NativeMachineOperations.sequenceElement(_sequenceValue, at: _sequenceIndex)
            }())
            """
            return (tokens(source), actual)
        }
        if let tokens = scalarPredicateTokens(expression, parameters: parameters)
            ?? arithmeticIntTokens(expression, parameters: parameters)
            ?? directScalarTokens(expression, parameters: parameters) {
            return (tokens, actual)
        }
        guard let tree = checkedBooleanTree(expression, parameters: parameters, actual: actual) else {
            return nil
        }
        return (tokens(tree.source), tree.actual)
    }
    func firstTokenDifference(_ actual: [String], _ expected: [String]) -> String {
        let index = zip(actual, expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            ?? min(actual.count, expected.count)
        let actualToken = index < actual.count ? actual[index] : "<end>"
        let expectedToken = index < expected.count ? expected[index] : "<end>"
        return "token \(index): expected \(expectedToken), actual \(actualToken) " +
            "(expected \(expected.count) tokens, actual \(actual.count))"
    }
}

func verifyGeneratedActionWriteOutput(
    _ declaration: DeclSyntax?, action: CompiledActionExpr, emitter: NativeSwiftEmitter,
    parts: [(id: Int, slot: String, value: String)],
    conditions: [(id: Int, value: String)] = [], requireScalarLeaves: Bool = false,
    externalBindings: [CompiledActionBinding] = [],
    integerRepresentation: ((CompiledValueType) -> NativeIntegerRepresentation?)? = nil
) throws {
    let program = emitter.program
    let stateFields = emitter.stateMemberNames
    guard let visitor = declaration?.as(FunctionDeclSyntax.self),
          visitor.body != nil else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.action.write", expected: "a generated update visitor",
            actual: "missing update visitor", nextSafeAction: "Report this native code generation failure."
        )
    }
    let operands = try ActionOperandCheck(visitor: visitor, program: program, stateFields: stateFields,
        externalBindings: externalBindings, integerRepresentation: integerRepresentation)
    if let first = visitor.body?.statements.first,
       first.item.as(VariableDeclSyntax.self)?.bindings.first?.pattern.trimmedDescription != "failures",
       let selected = program.behavior.actions.first(where: { visitor.name.text == "_visitUpdates\($0.id.ordinal)" }) {
        var emitter = emitter
        emitter.checkingContextName = "context"
        guard let steps = emitter.compactSteps(for: selected, body: action) else {
            throw operands.invalid("native.action.straightLine", "an eligible ordered action", visitor.name.text)
        }
        let configuration = emitter.machineParameters.isEmpty ? "" : ", " + emitter.machineParameters
        _ = try emitter.compactTransition(steps, action: selected,
            signature: emitter.updateSignature(selected, configurationParameters: configuration),
            name: visitor.name.text, guards: nil, observed: visitor, requireScalarLeaves: requireScalarLeaves)
        return
    }
    let syntaxTokens = Array(visitor.tokens(viewMode: .sourceAccurate))
    let visitorTokens = syntaxTokens.map(\.text)
    var tokenDepths: [Int] = []
    tokenDepths.reserveCapacity(visitorTokens.count)
    var depth = 0
    for token in visitorTokens {
        tokenDepths.append(depth)
        if token == "{" { depth += 1 }
        if token == "}" { depth -= 1 }
    }
    let observedAction = program.layout.actions.first {
        visitor.name.text == "_visitUpdates\($0.id.ordinal)"
    }
    let observesAlternatives = observedAction.map { program[$0.id].bindings.isEmpty } == true
    let projectedSpine = observesAlternatives ? program.enums.projectedAssignmentBinders(in: action) : nil
    let counter = program.layout.variables.first { $0.declaration.origin == .programCounter }?.id
    let alternativeRegions = observesAlternatives
        ? action.orderedAlternativeFailureRegions(afterControlGuardOf: counter) : []
    var bodies: [Int: [String]] = [:]
    var failureRecordings: [Int: [String]] = [:]
    var firstStatements: [Int: Syntax] = [:]
    var infallibleParts: Set<Int> = []
    var parameters: [Int: [String]] = [:]
    var coveredPartTokens = 0
    for index in visitorTokens.indices where visitorTokens[index] == "func" && tokenDepths[index] == 1 {
        let nameIndex = index + 1
        guard nameIndex < visitorTokens.count else { continue }
        let name = visitorTokens[nameIndex]
        guard name.hasPrefix("_actionPart") else { continue }
        guard nameIndex + 1 < visitorTokens.count,
              let id = Int(name.dropFirst("_actionPart".count)), bodies[id] == nil,
              let open = visitorTokens[(nameIndex + 1)...].firstIndex(of: "{") else {
            throw operands.invalid("native.action.parts", "one unique local function per action node", name)
        }
        var depth = 1
        var close = open + 1
        while close < visitorTokens.count && depth > 0 {
            if visitorTokens[close] == "{" { depth += 1 }
            if visitorTokens[close] == "}" { depth -= 1 }
            close += 1
        }
        guard depth == 0 else {
            throw operands.invalid("native.action.parts", "a closed body for \(name)", "missing closing brace")
        }
        guard visitorTokens[nameIndex + 1] == "(" else {
            throw operands.invalid("native.action.parts", "parameters for \(name)", "missing parameter list")
        }
        var parameterDepth = 0
        var names: [String] = []
        for position in (nameIndex + 1)..<open {
            let token = visitorTokens[position]
            if token == "(" { parameterDepth += 1 }
            if token == ")" { parameterDepth -= 1 }
            if parameterDepth == 1 && token == "_" && position + 2 < open &&
                visitorTokens[position + 2] == ":" {
                names.append(visitorTokens[position + 1])
            }
        }
        guard parameterDepth == 0 else {
            throw operands.invalid("native.action.parts", "closed parameters for \(name)", "malformed parameter list")
        }
        parameters[id] = names
        let wrapped = Array(visitorTokens[(open + 1)..<(close - 1)])
        let catchHeader = ["}", "catch", "let", "failure", "as", "NativeMachineEvaluationError",
                           "where", "failure", ".", "isModelEvaluationFailure", "{"]
        let catchEnd = ["failures", ".", "append", "(", "failure", ")", "}"]
        if wrapped == ["return"] || (wrapped.first == "try" && wrapped.dropFirst().first?.hasPrefix("_actionPart") == true) {
            infallibleParts.insert(id)
            bodies[id] = wrapped
            firstStatements[id] = syntaxTokens[open + 1].parent
        } else {
            guard wrapped.starts(with: ["do", "{"]), wrapped.suffix(catchEnd.count) == catchEnd,
                  let catchIndex = wrapped.indices.last(where: { wrapped[$0...].starts(with: catchHeader) }),
                  catchIndex > 2, catchIndex + catchHeader.count <= wrapped.count - catchEnd.count else {
                throw operands.invalid("native.action.failures.\(id)",
                    "retain every reached model failure after its action part", "missing or changed failure collection")
            }
            bodies[id] = Array(wrapped[2..<catchIndex])
            let recording = wrapped[(catchIndex + catchHeader.count)..<(wrapped.count - catchEnd.count)]
            if !recording.isEmpty { failureRecordings[id] = Array(recording) }
            firstStatements[id] = syntaxTokens[open + 3].parent
        }
        coveredPartTokens += close - index
    }
    func envelopeTokens(_ source: String) -> [String] {
        let proof = Parser.parse(source: "func proof() {\n\(source)\n}")
            .statements.first?.item.as(FunctionDeclSyntax.self)
        return proof?.body?.statements.tokens(viewMode: .sourceAccurate).map(\.text) ?? []
    }
    let failureBinding: String
    if case .guard_(let predicate) = action, predicate.booleanConstant == false {
        failureBinding = "let"
    } else {
        failureBinding = "var"
    }
    let expectedPrefix = envelopeTokens("""
    \(failureBinding) failures: [NativeMachineEvaluationError] = []
    func emit(_ update: _Updates) throws {
        do { try _emit(update) }
        catch { throw _StopSuccessorTraversal(cause: error) }
    }
    """)
    let expectedEntry = envelopeTokens("""
    do { try _actionPart0(_Updates(), emit) }
    catch let stop as _StopSuccessorTraversal {
        if let cause = stop.cause { throw cause }
        throw stop
    }
    return failures
    """)
    guard let bodyOpen = visitorTokens.firstIndex(of: "{"),
          visitorTokens.last == "}",
          let callback = visitor.signature.parameterClause.parameters.last,
          callback.firstName.text == "_", callback.secondName?.text == "_emit",
          callback.type.tokens(viewMode: .sourceAccurate).map(\.text)
            == ["(", "_Updates", ")", "throws", "->", "Void"],
          visitor.signature.returnClause?.type.tokens(viewMode: .sourceAccurate).map(\.text)
            == ["[", "NativeMachineEvaluationError", "]"],
          !expectedPrefix.isEmpty, !expectedEntry.isEmpty,
          visitorTokens.dropFirst(bodyOpen + 1).starts(with: expectedPrefix),
          visitorTokens.dropLast().suffix(expectedEntry.count) == expectedEntry,
          coveredPartTokens + expectedPrefix.count + expectedEntry.count == visitorTokens.count - bodyOpen - 2 else {
        throw operands.invalid("native.action.entry", "checked failure collection, action parts and one root call",
            "unrecognized tokens in the generated visitor")
    }

    let declaredParts = Set(bodies.keys)
    func childCalls(_ tokens: [String]) -> [(index: Int, id: Int)] {
        tokens.indices.compactMap { index in
            guard index + 1 < tokens.count, tokens[index + 1] == "(",
                  tokens[index].hasPrefix("_actionPart"),
                  let id = Int(tokens[index].dropFirst("_actionPart".count)) else { return nil }
            return (index, id)
        }
    }
    var pending: [(id: Int, node: CompiledActionExpr)] = [(0, action)]
    var fullScope: [Int: [String]] = [0: []]
    var expectedChildren: [Int: [Int]] = [:]
    var alternatives: [Int] = []
    var conjunctions: [Int] = []
    var conditionals: [Int] = []
    var conditionalPredicates: [Int: CompiledExpression] = [:]
    var guards: [(id: Int, predicate: CompiledExpression)] = []
    var definitions: [(id: Int, child: Int, binder: BinderID, value: CompiledExpression)] = []
    var assignments: [Int: (variable: VariableID, value: CompiledExpression)] = [:]
    var frames: [Int: VariableID] = [:]
    var nextID = 1
    var expectedWriteCount = 0
    while let (id, node) = pending.popLast() {
        switch node {
        case .assign(let variable, let value):
            expectedWriteCount += 1
            expectedChildren[id] = []
            assignments[id] = (variable, value)
        case .unchanged(let variable):
            expectedWriteCount += 1
            expectedChildren[id] = []
            frames[id] = variable
        case .guard_(let predicate):
            expectedChildren[id] = []
            guards.append((id, predicate))
        case .existsAction(_, _, let body):
            expectedChildren[id] = [nextID]
            pending.append((nextID, body))
            nextID += 1
        case .define(let binder, let value, let body):
            guard let local = program.binderNames[binder], let actual = bodies[id],
                  actual.starts(with: ["let", "_\(local)_\(binder.ordinal)", "="]) else {
                throw operands.invalid("native.action.binding.\(id)", "the declaration for compiled binder \(binder.ordinal)",
                    bodies[id]?.dropFirst().first ?? "missing declaration")
            }
            expectedChildren[id] = [nextID]
            definitions.append((id, nextID, binder, value))
            pending.append((nextID, body))
            nextID += 1
        case .ifElse(let predicate, let yes, let no):
            expectedChildren[id] = [nextID, nextID + 1]
            conditionals.append(id)
            conditionalPredicates[id] = predicate
            pending.append((nextID, yes))
            pending.append((nextID + 1, no))
            nextID += 2
        case .and(let lhs, let rhs):
            if let group = capturedWriteGroup(node, in: program) {
                var expected = ["var", "group", "=", "_Updates", "(", ")"]
                for (target, binding) in group {
                    guard let slot = operands.slotName(target), let name = program.binderNames[binding] else {
                        throw operands.invalid("native.action.writeGroup.\(id)", "a known target and binding", "missing identity")
                    }
                    let local = "_\(name)_\(binding.ordinal)"
                    guard parameters[id]?.contains(local) == true || externalBindings.contains(where: { $0.binder == binding }) else {
                        throw operands.invalid("native.action.writeGroup.\(id)", "an in-scope captured value", local)
                    }
                    expected += ["group", ".", slot, "=", local]
                }
                expected += envelopeTokens("if let merged = updates.merging(group) { try emit(merged) }")
                guard bodies[id] == expected else {
                    throw operands.invalid("native.action.writeGroup.\(id)",
                        "merge the distinct captured writes once, then emit on compatibility", "changed write sequence")
                }
                expectedChildren[id] = []
                continue
            }
            expectedChildren[id] = [nextID + 1, nextID]
            conjunctions.append(id)
            pending.append((nextID, rhs))
            pending.append((nextID + 1, lhs))
            nextID += 2
        case .or(let lhs, let rhs):
            expectedChildren[id] = [nextID, nextID + 1]
            alternatives.append(id)
            pending.append((nextID, rhs))
            pending.append((nextID + 1, lhs))
            nextID += 2
        }
        let introduced: [String]
        switch node {
        case .existsAction(let binding, _, _), .define(let binding, _, _):
            guard let name = program.binderNames[binding] else {
                throw operands.invalid("native.action.binding", "a named compiled binder", "missing binder")
            }
            introduced = ["_\(name)_\(binding.ordinal)"]
        default: introduced = []
        }
        let children = expectedChildren[id] ?? []
        guard var body = bodies[id] else {
            throw operands.invalid("native.action.part.\(id)", "the emitted action implementation", "missing body")
        }
        let calls = childCalls(body)
        guard calls.count == children.count else {
            throw operands.invalid("native.action.part.\(id)", "one call for each ordered child", "unexpected call count")
        }
        for (child, call) in zip(children, calls) {
            fullScope[child] = (fullScope[id] ?? []) + introduced
            if call.id == child { continue }
            // Read the actual callee and check it below against this occurrence's IR and scope.
            guard !declaredParts.contains(child), declaredParts.contains(call.id),
                  !conditionals.contains(id), let leaf = bodies[call.id], childCalls(leaf).isEmpty,
                  failureRecordings[call.id] == nil else {
                throw operands.invalid("native.action.part.\(id)", "the original child or a shared leaf", "redirected child")
            }
            bodies[child] = leaf
            parameters[child] = parameters[call.id]
            firstStatements[child] = firstStatements[call.id]
            if infallibleParts.contains(call.id) { infallibleParts.insert(child) }
            body[call.index] = "_actionPart\(child)"
        }
        bodies[id] = body
    }
    guard bodies.count == expectedChildren.count else {
        throw operands.invalid("native.action.parts", "one generated function per compiled action node",
            "found \(bodies.count) functions for \(expectedChildren.count) nodes")
    }
    guard infallibleParts == Set(conjunctions).union(guards.filter { $0.predicate.booleanConstant == false }.map(\.id)) else {
        throw operands.invalid("native.action.failures", "only forwarding conjunctions and constant-false guards omit failure collection",
            "unwrapped parts differ from the compiled action")
    }
    for id in expectedChildren.keys {
        guard let names = parameters[id], let scope = fullScope[id],
              names.suffix(2) == ["updates", "emit"],
              scope.filter(Set(names.dropLast(2)).contains).elementsEqual(names.dropLast(2)) else {
            throw operands.invalid("native.action.part.\(id)", "ordered in-scope parameters", "unknown or reordered capture")
        }
        guard bodies[id] != nil else {
            throw operands.invalid("native.action.part.\(id)", "a generated function for the compiled node", "missing")
        }
    }
    func requireParsedIntegerScalar(
        _ value: CompiledExpression, id: Int, parameters: [String], at path: String
    ) throws {
        guard value.resultType == .int,
              operands.directScalarTokens(value, parameters: parameters) != nil ||
                operands.arithmeticIntTokens(value, parameters: parameters) != nil else { return }
        guard let statement = firstStatements[id],
              statement.is(VariableDeclSyntax.self) || statement.is(IfExprSyntax.self),
              !statement.hasError else {
            throw operands.invalid(path, "a parsed scalar statement without syntax recovery",
                firstStatements[id].map { "statement \($0.kind), parser errors \($0.hasError)" }
                    ?? "missing scalar statement")
        }
    }
    for guardNode in guards {
        guard var tokens = bodies[guardNode.id], let bindings = parameters[guardNode.id] else {
            throw operands.invalid("native.action.guard.\(guardNode.id)",
                "a generated guard with its compiled bindings", "missing guard body or bindings")
        }
        let expected: [String]?
        // Check the arm identity before comparing the existing guard and its success continuation.
        if let offset = guardNode.predicate.authoredArmOffset, guardNode.predicate.booleanConstant != false {
            let suffix = ["try", "emit", "(", "updates", ".", "entering", "(", String(offset), ")", ")"]
            guard tokens.suffix(suffix.count).elementsEqual(suffix) else {
                throw operands.invalid("native.action.guard.origin", "the producing guard's authored arm", "missing or changed arm")
            }
            tokens.replaceSubrange((tokens.count - suffix.count)..., with: ["try", "emit", "(", "updates", ")"])
        }
        var actualGuard = tokens
        if let constant = guardNode.predicate.booleanConstant {
            expected = constant ? ["try", "emit", "(", "updates", ")"] : ["return"]
        } else if let predicate = operands.scalarPredicateTokens(guardNode.predicate, parameters: bindings) {
            expected = ["guard"] + predicate + ["else", "{", "return", "}",
                "try", "emit", "(", "updates", ")"]
        } else if let tree = operands.checkedBooleanTree(guardNode.predicate,
            parameters: bindings, actual: tokens) {
            let declaration = Parser.parse(source: """
            func proof() {
                guard \(tree.source) else { return }
                try emit(updates)
            }
            """).statements.first?.item.as(FunctionDeclSyntax.self)
            expected = declaration?.body?.statements.tokens(viewMode: .sourceAccurate).map(\.text)
            actualGuard = tree.actual
        } else if operands.booleanPredicateNodes(guardNode.predicate) != nil {
            throw operands.invalid("native.action.guard.\(guardNode.id)",
                "a complete generated Boolean branch tree", "unreadable predicate functions")
        } else {
            // shortcut: opaque predicate values need an independent output link; retain the guard gate meanwhile.
            let suffix = ["else", "{", "return", "}", "try", "emit", "(", "updates", ")"]
            guard tokens.first == "guard", tokens.count > suffix.count + 1,
                  Array(tokens.suffix(suffix.count)) == suffix else {
                throw operands.invalid("native.action.guard.\(guardNode.id)",
                    "one predicate gating exactly one unchanged update emission", "guard body \(tokens)")
            }
            expected = nil
        }
        if let expected, operands.canonicalPredicateNames(actualGuard) != operands.canonicalPredicateNames(expected) {
            throw operands.invalid("native.action.guard.\(guardNode.id)",
                "the compiled predicate gates exactly one unchanged update emission", "guard body \(tokens)")
        }
    }
    for (id, child, binding, value) in definitions {
        guard let tokens = bodies[id], tokens.count >= 3,
              tokens[0] == "let", tokens[2] == "=", tokens[1].hasPrefix("_") else {
            throw operands.invalid("native.action.binding.\(id)",
                "a captured value before its child call", "missing or malformed binding")
        }
        let name = tokens[1]
        guard let parent = parameters[id], let childParameters = parameters[child],
              parent.suffix(2) == ["updates", "emit"] else {
            throw operands.invalid("native.action.binding.\(id)",
                "current bindings, updates, and emitter parameters", "unexpected parameter list")
        }
        let preceding = fullScope[id] ?? []
        var projectedPreceding: [String]?
        if value.operation == .add, let projectedSpine {
            guard projectedSpine.indices.contains(preceding.count), projectedSpine[preceding.count] == binding else {
                throw operands.invalid("native.action.failures.\(id)", "the complete prior assignment prefix", "unexpected site")
            }
            projectedPreceding = try zip(projectedSpine, preceding).map { prior, local in
                guard let name = program.binderNames[prior], local == "_\(name)_\(prior.ordinal)",
                      let type = program.bindingTypes[prior] else {
                    throw operands.invalid("native.action.failures.\(id)", "the preceding declaration in order", local)
                }
                if type == .int { return local }
                guard let representation = integerRepresentation?(type) else {
                    throw operands.invalid("native.action.failures.\(id)", "a declared integer representation", local)
                }
                return representation.projectedValue(local)
            }
        }
        let recording = observedAction.flatMap {
            nativeActionFailureRecordingSource(value: value, site: binding, action: $0.id,
                lexical: preceding, regions: alternativeRegions, program: program, projectedPreceding: projectedPreceding)
        }
        if let recording {
            let expected = Parser.parse(source: recording).tokens(viewMode: .sourceAccurate)
                .filter { $0.tokenKind != .endOfFile }.map(\.text)
            guard failureRecordings.removeValue(forKey: id) == expected else {
                throw operands.invalid("native.action.failures.\(id)",
                    "record this checked operation and its preceding lexical captures",
                    "missing or changed assignment failure observation")
            }
        }
        let arguments = childParameters
        let available = Array(parent.dropLast(2)) + [name]
        guard available.filter(Set(arguments.dropLast(2)).contains).elementsEqual(arguments.dropLast(2)) else {
            throw operands.invalid("native.action.binding.\(id)",
                "the child receives its captures from this scope in order", "incorrect child parameters")
        }
        var expectedCall = ["try", "_actionPart\(child)", "("]
        for (index, argument) in arguments.enumerated() {
            if index > 0 { expectedCall.append(",") }
            expectedCall.append(argument)
        }
        expectedCall.append(")")
        guard tokens.suffix(expectedCall.count) == expectedCall else {
            throw operands.invalid("native.action.binding.\(id)",
                "the child receives inherited and captured values unchanged", "generated child arguments differ")
        }
        var initializer = Array(tokens[3..<(tokens.count - expectedCall.count)])
        if !childParameters.contains(name), initializer.suffix(3) == ["_", "=", name] {
            initializer.removeLast(3)
        }
        try requireParsedIntegerScalar(value, id: id, parameters: parent,
            at: "native.action.binding.\(id)")
        if try !operands.verifyProjectedInitializer(value, parameters: parent,
            actual: initializer, at: "native.action.binding.\(id)") {
            let checkedInitializer = operands.checkedValueTokens(value, parameters: parent, actual: initializer)
            if checkedInitializer == nil, requireScalarLeaves || operands.booleanPredicateNodes(value) != nil {
                throw operands.invalid("native.action.binding.\(id)",
                    "a complete generated scalar value or Boolean branch tree", "unreadable value expression")
            }
            if let checkedInitializer,
               operands.canonicalPredicateNames(checkedInitializer.actual) !=
                    operands.canonicalPredicateNames(checkedInitializer.expected) {
                throw operands.invalid("native.action.binding.\(id)",
                    "the captured value reads its compiled source",
                    operands.firstTokenDifference(operands.canonicalPredicateNames(checkedInitializer.actual),
                        operands.canonicalPredicateNames(checkedInitializer.expected)))
            }
        }
    }
    guard failureRecordings.isEmpty else {
        throw operands.invalid("native.action.failures", "assignment observations only at checked additions",
            "unexpected assignment observation")
    }
    func prefix(for child: Int, available: [String], path: String) throws -> [String] {
        guard let signature = parameters[child] else {
            throw operands.invalid(path, "a child signature", "missing action part")
        }
        let captures = Array(signature.dropLast(2))
        guard available.filter(Set(captures).contains) == captures else {
            throw operands.invalid(path, "the child's captures from its caller", "unavailable or reordered binding")
        }
        return captures
    }
    func childCall(_ child: Int, parent: Int, emit: String, kind: String) throws -> [String] {
        let captures = try prefix(for: child, available: Array((parameters[parent] ?? []).dropLast(2)),
            path: "native.action.\(kind).\(parent)")
        return ["try", "_actionPart\(child)", "("] + captures.flatMap { [$0, ","] } + ["updates", ",", emit, ")"]
    }
    for id in conjunctions {
        guard let children = expectedChildren[id], children.count == 2, let parent = parameters[id] else {
            throw operands.invalid("native.action.conjunction.\(id)", "two update continuations", "invalid parent")
        }
        let prefixes = try children.map {
            try prefix(for: $0, available: Array(parent.dropLast(2)), path: "native.action.conjunction.\(id)")
                .map { $0 + ", " }.joined()
        }
        let expected = Parser.parse(source: """
        func proof() {
            try _actionPart\(children[0])(\(prefixes[0])updates, { candidate in
                try _actionPart\(children[1])(\(prefixes[1])candidate, emit)
            })
        }
        """).statements.first?.item.as(FunctionDeclSyntax.self)
        let expectedBody = expected?.body?.statements.tokens(viewMode: .sourceAccurate).map(\.text) ?? []
        guard expected != nil, bodies[id] == expectedBody else {
            throw operands.invalid("native.action.conjunction.\(id)",
                "pass every first-child update to the second child before emitting it",
                "generated conjunction differs from the checked rule")
        }
    }
    let bindingParts = Set(definitions.map(\.id))
    for (id, children) in expectedChildren where children.count == 1 && !bindingParts.contains(id) {
        let child = children[0]
        let available = Array((parameters[id] ?? []).dropLast(2)) + (fullScope[child] ?? []).suffix(1)
        let suffix = try prefix(for: child, available: Array(available), path: "native.action.choice.\(id)")
        let expected = ["try", "_actionPart\(child)", "("] + suffix.flatMap { [$0, ","] } + ["updates", ",", "branchEmit", ")", "}"]
        guard bodies[id]?.suffix(expected.count).elementsEqual(expected) == true else {
            throw operands.invalid("native.action.choice.\(id)", "the choice bindings passed to its child", "changed arguments")
        }
    }
    for id in alternatives {
        let tokens = bodies[id]!
        let children = expectedChildren[id]!
        let right = try childCall(children[0], parent: id, emit: "branchEmit", kind: "alternative")
        let left = try childCall(children[1], parent: id, emit: "branchEmit", kind: "alternative")
        let expected = ["try", "SwiftTLA", ".", "_NativeMachineOperations", ".", "visitAlternatives", "(",
                        "[", "false", ",", "true", "]", ",", "emit", ":", "emit", ")", "{",
                        "second", ",", "branchEmit", "in", "if", "second", "{"] + right +
            ["}", "else", "{"] + left + ["}", "}"]
        guard tokens == expected else {
            throw operands.invalid("native.action.alternative.\(id)",
                "the shared ordered alternative visitor with both compiled branches",
                "generated alternative body differs from the checked rule")
        }
    }
    guard conditions.count == conditionals.count,
          Set(conditions.map(\.id)).count == conditions.count,
          Set(conditions.map(\.id)) == Set(conditionals) else {
        throw operands.invalid("native.action.condition", "one condition per compiled conditional",
            "found \(conditions.count) conditions for \(conditionals.count) conditional nodes")
    }
    for condition in conditions {
        let id = condition.id
        let tokens = bodies[id]!
        let children = expectedChildren[id]!
        let yes = try childCall(children[0], parent: id, emit: "emit", kind: "conditional")
        let no = try childCall(children[1], parent: id, emit: "emit", kind: "conditional")
        let predicate = conditionalPredicates[id]!
        let bindings = parameters[id]!
        let checkedPredicate: String
        var actualConditional = tokens
        if let scalar = operands.scalarPredicateTokens(predicate, parameters: bindings) {
            checkedPredicate = scalar.joined(separator: " ")
        } else if let tree = operands.checkedBooleanTree(predicate, parameters: bindings, actual: tokens) {
            checkedPredicate = tree.source
            actualConditional = tree.actual
        } else if operands.booleanPredicateNodes(predicate) != nil {
            throw operands.invalid("native.action.conditional.\(id)",
                "a complete generated Boolean branch tree", "unreadable predicate functions")
        } else {
            checkedPredicate = condition.value
        }
        let expected = Parser.parse(source: """
        func proof() {
            try SwiftTLA._NativeMachineOperations.visitConditional({ \(checkedPredicate) },
                ifTrue: { \(yes.joined(separator: " ")) },
                ifFalse: { \(no.joined(separator: " ")) })
        }
        """).statements.first?.item.as(FunctionDeclSyntax.self)
        let expectedBody = expected?.body?.statements.tokens(viewMode: .sourceAccurate).map(\.text) ?? []
        guard operands.canonicalPredicateNames(actualConditional) == operands.canonicalPredicateNames(expectedBody) else {
            throw operands.invalid("native.action.conditional.\(id)",
                "the compiled condition selects exactly its corresponding child",
                "generated conditional body differs from the checked rule")
        }
    }
    guard parts.count == expectedWriteCount,
          Set(parts.map(\.id)) == Set(assignments.keys).union(frames.keys) else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.action.write", expected: "one unique generated write per compiled assignment or frame",
            actual: "found \(parts.count) write parts for \(expectedWriteCount) compiled writes",
            nextSafeAction: "Report this native code generation failure."
        )
    }
    for part in parts {
        if let variable = frames[part.id] {
            guard let slot = operands.slotName(variable), part.slot == slot,
                  part.value == (try emitter.stateValue(variable)) else {
                throw operands.invalid("native.action.write.\(part.id)",
                    "the compiled frame variable and its prior-state value",
                    "a different generated frame write")
            }
        }
        let name = "_actionPart\(part.id)"
        let carry = emitter.model.authoredHeader?.state != nil
            && frames[part.id].map { program.layout.variables[$0.ordinal].authoredCollectionStorage == .zeroBasedSequence } == true
            ? ", _carry_\(part.slot): true" : ""
        let expected = Parser.parse(source: """
        func proof() {
            if let merged = updates.merging(_Updates(\(part.slot): \(part.value)\(carry))) { try emit(merged) }
        }
        """).statements.first?.item.as(FunctionDeclSyntax.self)
        let actualBody = bodies[part.id] ?? []
        let expectedBody: [String] = if let statements = expected?.body?.statements {
            Array(statements.tokens(viewMode: .sourceAccurate)).map(\.text)
        } else { [] }
        guard expected != nil, actualBody == expectedBody else {
            throw CompilationDiagnostic(
                code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.action.write.\(part.id)",
                expected: "merge the compiled write to \(part.slot) and emit only a compatible update",
                actual: "\(name): \(actualBody.prefix(40))",
                nextSafeAction: "Report this native code generation failure."
            )
        }
        if let assignment = assignments[part.id], let bindings = parameters[part.id] {
            guard part.slot == operands.slotName(assignment.variable) else {
                throw operands.invalid("native.action.write.\(part.id)",
                    "the compiled assignment target", "a different generated state slot")
            }
            if assignment.value.operation == .except,
               assignment.value.resultType == .dictionary(.string, .controlLocation) {
                try operands.verifyControlUpdate(part.value, path: "native.action.write.\(part.id)")
            }
            try requireParsedIntegerScalar(assignment.value, id: part.id, parameters: bindings,
                at: "native.action.write.\(part.id)")
            let checkedValue = operands.checkedValueTokens(assignment.value, parameters: bindings, actual: actualBody)
            if checkedValue == nil, requireScalarLeaves || operands.requiresLiteralCheck(assignment.value)
                || operands.booleanPredicateNodes(assignment.value) != nil {
                throw operands.invalid("native.action.write.\(part.id)",
                    "a complete generated scalar value or Boolean branch tree", "unreadable value expression")
            }
            guard let checkedValue else { continue }
            let compiled = Parser.parse(source: """
            func proof() {
                if let merged = updates.merging(_Updates(\(part.slot): \(checkedValue.expected.joined(separator: " ")))) { try emit(merged) }
            }
            """).statements.first?.item.as(FunctionDeclSyntax.self)
            let compiledBody = compiled?.body?.statements.tokens(viewMode: .sourceAccurate).map(\.text) ?? []
            guard compiled != nil,
                  operands.canonicalPredicateNames(checkedValue.actual) == operands.canonicalPredicateNames(compiledBody) else {
                throw operands.invalid("native.action.write.\(part.id)",
                    "the assigned value evaluates its compiled scalar expression",
                    "\(name): \(actualBody.prefix(40))")
            }
        }
    }
}

func nativeDeclarations(_ source: String) throws -> [DeclSyntax] {
    let parsed = Parser.parse(source: source)
    return try parsed.statements.map { statement in
        guard let declaration = statement.item.as(DeclSyntax.self) else {
            throw CompilationDiagnostic(
                code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.declaration", expected: "a generated Swift declaration",
                actual: statement.description,
                nextSafeAction: "Report this native code generation failure."
            )
        }
        return declaration
    }
}

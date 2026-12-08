import Foundation
import SwiftTLANativeCompiler
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

package enum ConditionalActionEvidence {
    package static func prepare(sourceSHA: String, authoredSource: Data, nativeSource: Data,
        proofSource: Data, helpers: (operations: Data, checking: Data)? = nil, to directory: URL) throws {
        let invalid = InitialFailureEvidenceError.unsupportedGeneratedOutput
        guard TLCReferencePin.isRevision(sourceSHA) else { throw InitialFailureEvidenceError.invalidSourceSHA }
        guard !nativeSource.contains(0), let native = String(data: nativeSource, encoding: .utf8),
              let proof = String(data: proofSource, encoding: .utf8),
              let authored = String(data: authoredSource, encoding: .utf8),
              let physical = try AuthoredCopySyntax.conditionalProofInput(
                  source: authored, modelName: String(describing: GeneratedScalarConditionalProofModel.self))?.scalarProof
        else { throw invalid }
        let parsed = GeneratedScalarConditionalProofModel.spec
        let returned = try parsed.compileRetainingAtomicBranchContinuations(checkingBodyBinderOrdinals: helpers != nil)
        let inputs = try CompiledTypeInputs(compilation: returned.specification,
            types: CompiledTypeContext(enums: .init(), formalNames: [:])) {
            switch $0 {
            case "Int", "Swift.Int": .int
            case "Bool", "Swift.Bool": .bool
            default: throw invalid
            }
        }
        let program = try CompiledProgram(inputs: inputs)
        let compiledRender = try program.renderModule()
        let rendered = try CompiledModel(source: authored, declarationNamed: String(describing: GeneratedScalarConditionalProofModel.self)).render().tlaBundle
        guard case .compiled(let identity, _, _) = rendered.provenance,
              identity == program.identity, rendered.imports.isEmpty,
              rendered.root.tla.utf8.elementsEqual(compiledRender.renderedModuleSource.utf8),
              program.behavior.actions.count == 1, let action = program.behavior.actions.first,
              case .ifElse(let predicate, _, _) = action.body,
              predicate.resultType == .bool, predicate.operation == .lessThan,
              predicate.children.count == 2,
              let label = program.layout.actions.first(where: { $0.id == action.id })?.declaration.name,
              let continuation = returned.continuations[label], continuation.prefix.isEmpty,
              let condition = continuation.condition,
              let actualTLA = OrderedRHSPhysicalAction.decodeConditional(in: rendered.root.tla,
                  action: action, program: program),
              let tlaTrue = actualTLA.ifTrue.scalarPlan(), let tlaFalse = actualTLA.ifFalse.scalarPlan()
        else { throw invalid }
        let renderedConditional = TLAValue.record([
            "fields": .set(Set(program.layout.variables.map { .string($0.declaration.name) })),
            "condition": actualTLA.condition,
            "plans": .tuple([tlaTrue, tlaFalse])
        ])

        func plan(_ branch: StraightLineAssignmentCheck.AtomicBranchContinuationReceipt.Branch) throws -> TLAValue {
            let captures = branch.captures.compactMap { $0.count == 1 ? $0.first : nil }
            guard captures.count == branch.captures.count else { throw invalid }
            let writes = branch.writes.map { TLAValue.tuple([.string($0.root), $0.reference]) }
            return .record(["captures": .tuple(captures), "guards": .tuple([]), "writes": .tuple(writes)])
        }
        let scheduled = TLAValue.record([
            "fields": .set(Set(continuation.fields.map(TLAValue.string))),
            "condition": .tuple(condition),
            "plans": .tuple(try [plan(continuation.first), plan(continuation.second)])
        ])

        func read(_ expression: CompiledExpression) throws -> String {
            guard expression.resultType == .int, expression.children.isEmpty,
                  case .stateVariable(let id) = expression.operation,
                  let field = program.layout.variables.first(where: { $0.id == id && $0.declaration.origin == .source }) else {
                throw invalid
            }
            return try nativeSourceIdentifier(field.declaration.name)
        }
        let left = try read(predicate.children[0]), right = try read(predicate.children[1])
        let conditionWords = Parser.parse(source: "(state.state.\(left) < state.state.\(right))")
            .tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .endOfFile }.map(\.text)

        let authoredModel = NativeScalarAuthoredModel(source: authored, name: String(describing: GeneratedScalarConditionalProofModel.self))
        let actual = try nativeConditionalActionPlans(native, program: program, predicate: conditionWords, authored: authoredModel)
        let nativeOperands = TLAValue.tuple(try [actual.ifTrue.operands(), actual.ifFalse.operands()])
        let renderedOperands = TLAValue.tuple(try [actualTLA.ifTrue, actualTLA.ifFalse].map { arm in
            let captures = arm.action.captures
            let sites = captures.enumerated().compactMap { $0.element.additionNodes.isEmpty ? nil : $0.offset + 1 }
            return try conditionalArmOperands(captures.map(\.plan), writeOrder: arm.writeOrder,
                writes: arm.action.writes, failureAppendSites: sites)
        })
        let header = "MODULE GeneratedScalarConditionalProof"
        let input = "CONSTANT NativeChooseChildren, NativeChoosePlans, NativeChooseFields"
        guard proof.components(separatedBy: header).count == 2,
              proof.components(separatedBy: input).count == 2,
              let footer = proof.split(separator: "\n").last, footer.allSatisfy({ $0 == "=" }),
              let terminal = proof.range(of: String(footer), options: .backwards) else { throw invalid }
        let concrete = String(proof[..<terminal.lowerBound])
            .replacingOccurrences(of: header, with: "MODULE GeneratedScalarConditionalNative")
            .replacingOccurrences(of: input, with: """
                NativeChooseChildren == \(actual.children)
                NativeChoosePlans == \(actual.plans)
                NativeChooseFields == \(actual.fields)
                """)
            + """

        PhysicalConditional == \(physical)
        ScheduledConditional == \(scheduled)
        RenderedConditional == \(renderedConditional)
        NativeScopedConditionalOperands == \(nativeOperands)
        RenderedScopedConditionalOperands == \(renderedOperands)
        PhysicalOperand(term) == CopyReferenceValue(NativeChooseBefore, <<>>, term)
        PhysicalGuard ==
            LET term == PhysicalConditional.predicate IN
            CASE term[1] = "lessThan" -> PhysicalOperand(term[2]) < PhysicalOperand(term[3])
              [] term[1] = "equal" -> PhysicalOperand(term[2]) = PhysicalOperand(term[3])
              [] OTHER -> FALSE
        PhysicalArm(update) ==
            /\\ NativeChooseAfter[update[1]] = PhysicalOperand(update[2])
            /\\ \\A field \\in PhysicalConditional.fields \\ {update[1]} :
                   NativeChooseAfter[field] = NativeChooseBefore[field]
        PhysicalSourceLabeledStep(label) ==
            /\\ label = PhysicalConditional.label
            /\\ SourceConditionalStep(TRUE, PhysicalGuard,
                    PhysicalArm(PhysicalConditional.ifTrue), PhysicalArm(PhysicalConditional.ifFalse))

        THEOREM PhysicalSourceMatchesTheSourceRule ==
            ASSUME ModelStateType, NEW label
            PROVE PhysicalSourceLabeledStep(label) <=> SourceLabeledStep(label)
        PROOF
        <1>predicate. PhysicalGuard = (left < right)
            BY ONLY SMT DEF PhysicalGuard, PhysicalConditional, PhysicalOperand, CopyReferenceValue, NativeChooseBefore
        <1>yes. PhysicalArm(PhysicalConditional.ifTrue) <=> (UNCHANGED <<left, right>> /\\ selected' = TRUE)
            BY ONLY SMT DEF PhysicalArm, PhysicalConditional, PhysicalOperand,
                            CopyReferenceValue, NativeChooseBefore, NativeChooseAfter
        <1>no. PhysicalArm(PhysicalConditional.ifFalse) <=> (UNCHANGED <<left, right>> /\\ selected' = FALSE)
            BY ONLY SMT DEF PhysicalArm, PhysicalConditional, PhysicalOperand,
                            CopyReferenceValue, NativeChooseBefore, NativeChooseAfter
        <1>label. PhysicalConditional.label = "choose"
            BY ONLY SMT DEF PhysicalConditional
        <1>. QED BY <1>predicate, <1>yes, <1>no, <1>label, SMT
                    DEF PhysicalSourceLabeledStep, SourceLabeledStep, SourceChoose, SourceConditionalStep, ModelStateType

        THEOREM ActualConditionalPreservesCompleteLabeledStep ==
            ASSUME ModelStateType, NEW label
            PROVE /\\ (RenderedLabeledStep(label) <=> PhysicalSourceLabeledStep(label))
                  /\\ (NativeChooseLabeledStep(label) <=> PhysicalSourceLabeledStep(label))
                  /\\ RenderedConditional = ScheduledConditional
                  /\\ NativeScopedConditionalOperands = RenderedScopedConditionalOperands
            PROOF
            <1>operands. NativeScopedConditionalOperands = RenderedScopedConditionalOperands
                BY ONLY SMT DEF NativeScopedConditionalOperands, RenderedScopedConditionalOperands
            <1>rendered. RenderedConditional = ScheduledConditional
                BY ONLY SMT DEF RenderedConditional, ScheduledConditional
            <1>scheduler.
                /\\ ScheduledConditional.fields = PhysicalConditional.fields
                /\\ ScheduledConditional.condition =
                    <<<<PhysicalConditional.predicate[1]>>,
                      PhysicalConditional.predicate[2], PhysicalConditional.predicate[3]>>
                /\\ ExpectedNativeChoosePlan(ScheduledConditional.plans[1], TRUE)
                /\\ ExpectedNativeChoosePlan(ScheduledConditional.plans[2], FALSE)
                BY ONLY SMT DEF ScheduledConditional, PhysicalConditional, ExpectedNativeChoosePlan
            <1>physical.
                /\\ NativeChooseFields = ScheduledConditional.fields
                /\\ NativeChoosePlans[NativeChooseChildren[1]] = ScheduledConditional.plans[1]
                /\\ NativeChoosePlans[NativeChooseChildren[2]] = ScheduledConditional.plans[2]
                BY ONLY SMT DEF NativeChooseFields, NativeChoosePlans, NativeChooseChildren, ScheduledConditional
            <1>fields. NativeChooseFields = {"left", "right", "selected"}
                BY ONLY <1>scheduler, <1>physical, SMT DEF PhysicalConditional
            <1>arms. /\\ ExpectedNativeChoosePlan(NativeChoosePlans[NativeChooseChildren[1]], TRUE)
                      /\\ ExpectedNativeChoosePlan(NativeChoosePlans[NativeChooseChildren[2]], FALSE)
                BY ONLY <1>scheduler, <1>physical, SMT
            <1>backends. /\\ (RenderedLabeledStep(label) <=> SourceLabeledStep(label))
                         /\\ (NativeChooseLabeledStep(label) <=> SourceLabeledStep(label))
                BY <1>fields, <1>arms, ConditionalPreservesCompleteLabeledStep, SMT
            <1>. QED BY <1>operands, <1>rendered, <1>backends, PhysicalSourceMatchesTheSourceRule, SMT

        ====

        """
        let model = Data(rendered.root.tla.utf8)
        let generatedProof = Data(concrete.utf8)
        var receipt = [
            "sourceSHA": sourceSHA,
            "sourceCompilationIdentity": identity.description,
            "authoredSourceSHA256": SHA256.hex(authoredSource),
            "nativeSourceSHA256": SHA256.hex(nativeSource),
            "proofTemplateSHA256": SHA256.hex(proofSource),
            "modelSHA256": SHA256.hex(model),
            "proofSHA256": SHA256.hex(generatedProof)
        ]
        var files = [
            ("authored-conditional-source.swift", authoredSource), ("native-conditional-source.swift", nativeSource),
            ("GeneratedScalarConditionalProofModel.tla", model), ("GeneratedScalarConditionalNative.tla", generatedProof)
        ]
        if let helpers {
            guard let operations = String(data: helpers.operations, encoding: .utf8),
                  let checking = String(data: helpers.checking, encoding: .utf8),
                  let cfg = rendered.root.cfg else { throw invalid }
            let sendBindingModule = "SwiftTLA\(compiledRender.moduleName)PublicSendBinding"
            let shared = try arithmeticHistoryProof(authoredSource: authored, modelName: compiledRender.moduleName,
                parsed: parsed, returned: returned, program: program, rendered: compiledRender, nativeSource: native,
                operations: operations, checking: checking, sendBindingModule: sendBindingModule)
            guard shared.configuration.utf8.elementsEqual(cfg.utf8),
                  shared.configured.name == shared.name + "ConfiguredProof" else { throw invalid }
            let sendBinding = try nativePublicSendBinding(native, operations: operations, checking: checking,
                module: sendBindingModule, binding: "CatalogSendBinding",
                checkedActionHandles: program.layout.actions.map { $0.declaration.name }, insideMachine: true)
            let sharedFiles = [
                ("\(compiledRender.moduleName).cfg", Data(cfg.utf8)),
                ("\(sendBindingModule).tla", sendBinding),
                ("\(shared.name).tla", shared.bytes),
                ("\(shared.configured.name).tla", shared.configured.bytes)
            ] + ([shared.domain] + shared.arms).map { ("\($0.name).tla", $0.bytes) }
            receipt["operationsSHA256"] = SHA256.hex(helpers.operations)
            receipt["checkingSHA256"] = SHA256.hex(helpers.checking)
            for (name, data) in sharedFiles { receipt[name] = SHA256.hex(data) }
            files += sharedFiles
        }
        files.append(("conditional-preparation.json", try JSONEncoder().encode(receipt)))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in files {
            try data.write(to: directory.appendingPathComponent(name), options: .withoutOverwriting)
        }
    }

    struct ConditionalAssignmentOrigin {
        let binder: BinderID
        let target: VariableID
    }

    struct ConditionalFailureOutput {
        let history: String
        let probes: [OrderedRHSPhysicalAction.OverflowProbe]
        let historyEvents: [OrderedRHSPhysicalAction.HistoryCell]
        let aggregate: String
        let evaluationCheck: String
    }

    struct ConditionalHistoryInput {
        struct Shared {
            let integerInput: (name: String, bytes: Data)
            let captures: [OrderedRHSPhysicalAction.Capture]
            let integerPositions: [Int]
            let evaluation: TLAValue
            let origins: [ConditionalAssignmentOrigin]
        }

        let shared: Shared?
        let configuredIntegers: ConfiguredInt64?
        let arms: [ConditionalOverflowArm]
        let source: AuthoredCopySyntax.ConditionalInput
        let routedSelector: TLAValue
        let physical: OrderedRHSPhysicalAction.Conditional
        let native: NativeConditionalActionOutput
        let nativeComparison: TLAValue
        let nativeRows: TLAValue
        let failureOutput: ConditionalFailureOutput?
        let fields: [CompiledVariableLayout]
        let integers: [CompiledVariableLayout]
        let booleans: [CompiledVariableLayout]
        let integerKeys: Set<TLAValue>
        let integerFields: Set<String>
        let integerDomain: String
        let actionLayout: CompiledActionLayout
        let firstBodyBinder: Int
        let entryComparison: String
        let initialPredicate: String?
        let configuredInitialProof: String?
        let configuration: String
        let cfgProof: String
    }

    private static func conditionalHistoryInput(authoredSource: String, modelName: String, parsed: TLASpec,
                                        returned: TLASpec.AtomicBranchCompilation,
                                        program: CompiledProgram, rendered: RenderedModule,
                                        nativeSource: String, operations: String, checking: String) throws -> ConditionalHistoryInput {
        let invalid = InitialFailureEvidenceError.unsupportedGeneratedOutput
        guard returned.specification.identity == program.identity,
              modelName.utf8.elementsEqual(program.moduleName.utf8),
              modelName.utf8.elementsEqual(rendered.moduleName.utf8), rendered.imports.isEmpty,
              program.behavior.actions.count == 1, let action = program.behavior.actions.first,
              program.layout.actions.count == 1, let actionLayout = program.layout.actions.first,
              actionLayout.id == action.id,
              let continuation = returned.continuations[actionLayout.declaration.name],
              continuation.suffixLength == 0,
              let comparison = returned.specification.orderedActionComparisons[action.id],
              let source = try AuthoredCopySyntax.conditionalProofInput(source: authoredSource, modelName: modelName),
              source.sharedWrites.count == continuation.prefix.count,
              source.label == .string(actionLayout.declaration.name),
              let physical = OrderedRHSPhysicalAction.decodeConditional(in: rendered.renderedModuleSource,
                  action: action, program: program, retainingDefinitions: true), source.arms.count == 2,
              case .tuple(let predicate) = source.predicate, predicate.count == 3,
              predicate[0] == .string("lessThan"), let shared = physical.sharedDefinitions,
              shared.count == source.sharedWrites.count
        else { throw invalid }

        let fields = program.layout.variables
        guard source.fieldOrder.elementsEqual(parsed.variables.map(\.name), by: { $0.utf8.elementsEqual($1.utf8) }),
              parsed.variables.map(\.name).elementsEqual(fields.map(\.declaration.name), by: { $0.utf8.elementsEqual($1.utf8) }),
              Set(fields.map { $0.declaration.name }).count == fields.count,
              zip(parsed.variables, source.declarations).allSatisfy({ parsedField, sourceField in
                  sourceField.initializer?.matches(parsedField.initialization) ?? true
              }),
              zip(fields, source.declarations).allSatisfy({ field, sourceField in
                  sourceField.initializer.map { program.variableTypes[field.id] == $0.type } ?? true
              })
        else { throw invalid }
        let initialFields = zip(fields, source.declarations)
        let roles = initialFields.map { field, sourceField in sourceField.initializer?.type ?? program.variableTypes[field.id] }
        let integers = zip(fields, roles).compactMap { field, role in role == .int ? field : nil }
        let booleans = zip(fields, roles).compactMap { field, role in role == .bool ? field : nil }
        let names = Dictionary(uniqueKeysWithValues: fields.map { ($0.declaration.name, $0) })
        let keys = Set(fields.filter { program.variableTypes[$0.id] == .int }
            .map { TLAValue.string($0.declaration.name) })
        guard fields.enumerated().allSatisfy({ index, field in
                  field.id.ordinal == index && field.declaration.origin == .source
              }),
              integers.count + booleans.count == fields.count,
              let lhs = try sourceRead(predicate[1], fields: names),
              let rhs = try sourceRead(predicate[2], fields: names),
              keys.contains(.string(lhs.declaration.name)), keys.contains(.string(rhs.declaration.name))
        else { throw invalid }
        let sharedNames = try shared.map { definition in
            guard let name = program.binderNames[definition.binder] else { throw invalid }
            return "_\(name)_\(definition.binder.ordinal)"
        }
        func selectorOperand(_ field: CompiledVariableLayout) throws -> (route: TLAValue, tokens: [String]) {
            let name = field.declaration.name
            if let i = source.sharedWrites.lastIndex(where: { $0.target.utf8.elementsEqual(name.utf8) }) {
                return (.tuple([.string("capture"), .int(i + 1)]), [sharedNames[i]])
            }
            return (.tuple([.string("state"), .string(name)]), ["state", ".", "state", ".", try nativeSourceIdentifier(name)])
        }
        let left = try selectorOperand(lhs), right = try selectorOperand(rhs)
        let routed = [TLAValue.tuple([predicate[0]]), left.route, right.route]
        guard continuation.condition == routed, physical.condition == .tuple(routed) else { throw invalid }
        let conditionWords = ["("] + left.tokens + ["<"] + right.tokens + [")"]
        try verifyConditionalHistoryHelpers(operations: operations, checking: checking,
                                            requiresSharedPrefix: !shared.isEmpty)
        let native = try nativeConditionalActionPlans(nativeSource, program: program, predicate: conditionWords,
            authored: .init(source: authoredSource, name: modelName))
        guard native.selectorCaptures.elementsEqual(sharedNames, by: { $0.utf8.elementsEqual($1.utf8) }) else { throw invalid }
        let nativeComparison = try conditionalNativeComparison(native.predicate, integers: integers, captures: native.selectorCaptures)
        guard nativeComparison == .tuple([predicate[0], left.route, right.route]) else { throw invalid }
        let integerFields = Set(zip(source.declarations, roles).compactMap { declaration, role in
            role == .int ? declaration.name : nil
        })
        let integerModule = "SwiftTLAArithmeticAssignmentSource" + modelName
        let integerDomain = integerModule + "Domain"
        let sharedCount = source.sharedWrites.count
        let observesFailures = [physical.sharedCaptures, physical.ifTrue.action.captures, physical.ifFalse.action.captures]
            .contains { captures in captures.contains { !$0.additionNodes.isEmpty } }
        let regions = action.body.orderedAlternativeFailureRegions
        if observesFailures {
            guard regions.count == source.arms.count,
                  regions.enumerated().allSatisfy({ arm, region in
                      region.armOrdinal == arm && region.sharedBindingCount == sharedCount
                          && region.bindings.count == sharedCount + source.arms[arm].count
                  }),
                  regions[0].bindings.prefix(sharedCount).elementsEqual(regions[1].bindings.prefix(sharedCount), by: {
                      $0.binder == $1.binder && $0.target == $1.target
                  }) else { throw invalid }
        } else {
            guard regions.isEmpty else { throw invalid }
        }
        guard physical.sharedCaptures.count == sharedCount, native.sharedPrefix.capturePlans.count == sharedCount,
              let firstDefinitions = continuation.first.definitions, firstDefinitions.count >= sharedCount else { throw invalid }
        let sourceFieldOrdinals = Dictionary(uniqueKeysWithValues: zip(source.fieldOrder, source.fieldOrder.indices))
        var expectedBinders = comparison.bodyBinderOrdinals.makeIterator()

        func bind(_ writes: [AuthoredCopySyntax.ConditionalInput.Write],
                  _ scheduled: ArraySlice<StraightLineAssignmentCheck.AtomicBranchContinuationReceipt.Definition>,
                  _ compiled: [OrderedRHSPhysicalAction.Conditional.Definition],
                  _ failureBindings: ArraySlice<(binder: BinderID, target: VariableID)>?)
            throws -> [ConditionalAssignmentOrigin] {
            guard writes.count == compiled.count, writes.count == scheduled.count,
                  failureBindings.map({ $0.count == writes.count }) ?? true else { throw invalid }
            return try zip(zip(writes, scheduled), compiled).enumerated().map { offset, entry in
                let ((write, scheduled), definition) = entry
                guard let expected = expectedBinders.next(), expected == definition.binder.ordinal,
                      scheduled.target.utf8.elementsEqual(write.target.utf8),
                      let name = program.binderNames[definition.binder], scheduled.name.utf8.elementsEqual(name.utf8),
                      let field = sourceFieldOrdinals[write.target], definition.rhs.resultType == roles[field] else { throw invalid }
                let target = fields[field].id
                if let failureBindings {
                    let binding = failureBindings[failureBindings.startIndex + offset]
                    guard binding.binder == definition.binder, binding.target == target else { throw invalid }
                }
                return .init(binder: definition.binder, target: target)
            }
        }

        let sharedOrigins = try bind(source.sharedWrites, firstDefinitions.prefix(sharedCount), shared,
                                     regions.first?.bindings.prefix(sharedCount))
        let sharedIntegerPositions = sharedOrigins.indices.filter { roles[sharedOrigins[$0].target.ordinal] == .int }
        let sharedSlots = Dictionary(uniqueKeysWithValues: sharedIntegerPositions.enumerated().map {
            ($0.element + 1, $0.offset + 1)
        })
        let compactSelector = try [left.route, right.route].map {
            try OrderedRHSPhysicalAction.Plan.compactingCaptureRead($0, slots: sharedSlots, before: sharedCount + 1)
        }
        guard case .tuple(let nativeSelector) = nativeComparison, nativeSelector.count == 3 else { throw invalid }
        let compactNativeSelector = try nativeSelector.dropFirst().map {
            try OrderedRHSPhysicalAction.Plan.compactingCaptureRead($0, slots: sharedSlots, before: sharedCount + 1)
        }
        let descriptors = try source.arms.enumerated().map { arm, localWrites -> ConditionalOverflowArm in
            let writes = source.sharedWrites + localWrites
            let decoded = arm == 0 ? physical.ifTrue : physical.ifFalse
            let physicalCaptures = physical.captures(in: decoded)
            let scheduled = arm == 0 ? continuation.first : continuation.second
            guard let definitions = scheduled.definitions, let localDefinitions = decoded.definitions,
                  writes.map(\.target).elementsEqual(scheduled.targets, by: { $0.utf8.elementsEqual($1.utf8) }),
                  writes.map(\.terms) == scheduled.sourceCaptures,
                  writes.count == physicalCaptures.count, writes.count == definitions.count,
                  writes.count == scheduled.captures.count,
                  scheduled.captures.prefix(sharedCount).elementsEqual(continuation.prefix),
                  definitions.prefix(sharedCount).elementsEqual(firstDefinitions.prefix(sharedCount), by: {
                      $0.name.utf8.elementsEqual($1.name.utf8) && $0.rhs == $1.rhs
                          && $0.target.utf8.elementsEqual($1.target.utf8)
                  }) else { throw invalid }
            let failureBindings = observesFailures ? regions[arm].bindings.dropFirst(sharedCount) : nil
            let localOrigins = try bind(localWrites, definitions.dropFirst(sharedCount), localDefinitions, failureBindings)
            let origins = sharedOrigins + localOrigins
            let compiled = shared + localDefinitions
            let integerPositions = origins.indices.filter { roles[origins[$0].target.ordinal] == .int }
            let compactSlots = Dictionary(uniqueKeysWithValues: integerPositions.enumerated().map { ($0.element + 1, $0.offset + 1) })
            let scheduledIntegers = try integerPositions.map { index in
                let terms = try scheduled.captures[index].map {
                    try OrderedRHSPhysicalAction.Plan.compactingCaptureRead($0, slots: compactSlots, before: index + 1)
                }
                return AuthoredCopySyntax.ScheduledRHS(program: program, definition: definitions[index], compiled: compiled[index],
                    target: origins[index].target, terms: terms, checkedReads: comparison.reads[compiled[index].binder] ?? [])
            }
            let sourceName = integerModule + "Arm" + String(arm + 1)
            let sourceModule = try source.integerAssignmentProof(arm: arm, positions: integerPositions, parsed: parsed,
                integerFields: integerFields, scheduled: scheduledIntegers, name: sourceName, domain: integerDomain,
                prefix: integerSourcePrefixes[arm])
            let integerCaptures = try integerPositions.map { index -> OrderedRHSPhysicalAction.Capture in
                let capture = physicalCaptures[index]
                let plan = try capture.plan.compactingCaptureReads(compactSlots, before: index + 1)
                return .init(binding: capture.binding, rhs: capture.rhs, plan: plan, terms: capture.terms,
                             starts: capture.starts, guards: capture.guards, additionNodes: capture.additionNodes)
            }
            let evaluation = try writes.indices.map { index -> TLAValue in
                if let slot = compactSlots[index + 1] {
                    return .record(["kind": .string("integer"), "slot": .int(slot), "value": .bool(false)])
                }
                let plan = physicalCaptures[index].plan
                guard roles[origins[index].target.ordinal] == .bool, let value = conditionalLiteral(writes[index].terms),
                      case .bool = value, plan.kinds == [.string("literal")], plan.literals == [value]
                else { throw invalid }
                return .record(["kind": .string("boolean"), "slot": .int(0), "value": value])
            }
            var authoredWriters = Dictionary(uniqueKeysWithValues: source.fields.map { ($0, 0) })
            for (index, write) in writes.enumerated() {
                authoredWriters[.string(write.target)] = index + 1
            }
            let authoredRoutes = Dictionary(uniqueKeysWithValues: authoredWriters.map { key, position in
                (key, position == 0 ? TLAValue.tuple([.string("state"), key])
                                    : TLAValue.tuple([.string("capture"), .int(position)]))
            })
            let physicalRoutes = TLAValue.function(Dictionary(uniqueKeysWithValues: decoded.action.writes.map {
                (.string($0.key), $0.value)
            }))
            let targets = zip(writes, origins).map { write, origin in
                TLAValue.record(["target": .string(write.target), "field": .int(origin.target.ordinal)])
            }
            let finalRoutes = TLAValue.function(authoredRoutes)
            // The compiled source names use the existing ASCII declaration gate.
            // The write trace uses those names and the actual returned LET identities.
            guard definitions.enumerated().allSatisfy({ index, definition in
                definition.update.binding.utf8.elementsEqual(definition.name.utf8)
                    && (index == 0 ? definition.update.predecessor == nil
                        : definition.update.predecessor?.utf8.elementsEqual(definitions[index - 1].name.utf8) == true)
            }) else { throw invalid }
            var priorSlots: [String: Int] = [:]
            var incomingRoutes: [TLAValue] = []
            let bindingWrites = try integerPositions.enumerated().map { slot, index -> TLAValue in
                let definition = definitions[index]
                let write = definition.update
                guard write.binding.utf8.elementsEqual(definition.name.utf8),
                      integerFields.contains(where: { $0.utf8.elementsEqual(write.target.utf8) }),
                      priorSlots[write.binding] == nil else { throw invalid }
                let entries = try integerFields.map { root -> (TLAValue, TLAValue) in
                    let key = TLAValue.string(root)
                    guard let replacement = definition.incomingBindings[root] else {
                        return (key, .tuple([.string("state"), key]))
                    }
                    guard case .variable(let binding) = replacement, let slot = priorSlots[binding],
                          definitions[integerPositions[slot - 1]].name.utf8.elementsEqual(binding.utf8) else { throw invalid }
                    return (key, .tuple([.string("capture"), .int(slot)]))
                }
                incomingRoutes.append(.function(Dictionary(uniqueKeysWithValues: entries)))
                priorSlots[write.binding] = slot + 1
                return .record([
                    "target": .string(write.target),
                    "predecessor": .int(slot),
                    "binding": .string(write.binding),
                ])
            }
            return .init(integerInput: (sourceName, Data(sourceModule.module.utf8)), integerCaptures: integerCaptures,
                         integerPositions: integerPositions, evaluation: .tuple(evaluation),
                         scheduledReads: sourceModule.scheduledReads, incomingRoutes: incomingRoutes,
                         bindingWrites: bindingWrites,
                         physicalRoutes: physicalRoutes,
                         targets: .tuple(targets), finalRoutes: finalRoutes,
                         finalWriters: .function(authoredWriters.mapValues(TLAValue.int)), origins: origins)
        }
        guard expectedBinders.next() == nil,
              zip([native.ifTrue, native.ifFalse], [physical.ifTrue, physical.ifFalse]).allSatisfy({ nativeArm, physicalArm in
                  nativeArm.capturePlans.count == physical.captures(in: physicalArm).count
              }) else { throw invalid }

        let sharedInput: ConditionalHistoryInput.Shared?
        if sharedCount == 0 {
            sharedInput = nil
        } else {
            guard let first = descriptors.first, case .tuple(let evaluation) = first.evaluation else { throw invalid }
            let scheduled = try sharedIntegerPositions.map { index in
                let terms = try continuation.prefix[index].map {
                    try OrderedRHSPhysicalAction.Plan.compactingCaptureRead($0, slots: sharedSlots, before: index + 1)
                }
                return AuthoredCopySyntax.ScheduledRHS(program: program, definition: firstDefinitions[index],
                    compiled: shared[index], target: sharedOrigins[index].target, terms: terms,
                    checkedReads: comparison.reads[shared[index].binder] ?? [])
            }
            let name = integerModule + "Shared"
            let rows = try source.integerAssignmentProof(arm: 0, positions: sharedIntegerPositions, parsed: parsed,
                integerFields: integerFields, scheduled: scheduled, name: name, domain: integerDomain,
                prefix: "ConditionalSharedIntegerSource")
            sharedInput = .init(integerInput: (name, Data(rows.module.utf8)),
                                captures: Array(first.integerCaptures.prefix(sharedIntegerPositions.count)),
                                integerPositions: sharedIntegerPositions,
                                evaluation: .tuple(Array(evaluation.prefix(sharedCount))), origins: sharedOrigins)
        }

        let nativeRows = try zip([native.ifTrue, native.ifFalse], descriptors).map { arm, descriptor in
            try arm.integerTrace(positions: descriptor.integerPositions)
        }

        // Names come from the actual output. Reserved names may have collision suffixes.
        let ordinal = action.id.ordinal
        func name(_ base: String) throws -> String {
            let matches = rendered.renderedModuleSource.split(separator: "\n").compactMap { line -> String? in
                guard let separator = line.range(of: " == ") else { return nil }
                let declaration = line[..<separator.lowerBound]
                guard declaration.hasPrefix(base), declaration.dropFirst(base.count).allSatisfy({ $0 == "_" })
                else { return nil }
                return String(declaration)
            }
            guard matches.count == 1, let match = matches.first else { throw invalid }
            return match
        }
        guard try name("vars") == "vars", try name("Next") == "Next" else { throw invalid }
        let configuration = try rendered.configuration.render(usesSymmetryReduction: false)
        let intrinsicInvariants = Set(rendered.configuration.intrinsicInvariants)
        let failureOutput: ConditionalFailureOutput?
        let cfgProof: String
        if observesFailures {
            let history = try name("__SwiftTLAActionFailureHistory\(ordinal)")
            guard let evidence = physical.overflowProbes(in: rendered, actionOrdinal: ordinal, namedHistory: history,
                      regions: regions, program: program),
                  !evidence.sites.isEmpty, evidence.events.count == evidence.sites.count,
                  evidence.sites.allSatisfy({ probe in
                      switch probe.owner {
                      case .sharedPrefix: return sharedIntegerPositions.contains(probe.row - 1)
                      case .arm(let arm):
                          return descriptors.indices.contains(arm) && probe.row > sharedCount
                              && descriptors[arm].integerPositions.contains(probe.row - 1)
                      }
                  }),
                  let selection = OrderedRHSCFGProof.normalSelection(cfg: configuration, intrinsicInvariants: intrinsicInvariants),
                  try name("__SwiftTLAEvaluationOK") == selection.checking else { throw invalid }
            failureOutput = .init(history: history, probes: evidence.sites, historyEvents: evidence.events,
                                  aggregate: evidence.aggregate, evaluationCheck: selection.checking)
            cfgProof = selection.proof
        } else {
            guard rendered.evaluationFailureDeclarations.isEmpty,
                  let selection = OrderedRHSCFGProof.normalTotalSelection(cfg: configuration,
                      intrinsicInvariants: intrinsicInvariants) else { throw invalid }
            failureOutput = nil
            cfgProof = selection
        }

        let configuredIntegers = try ConfiguredInt64.checkingModuleComponents(rendered.renderedModuleSource).wire
        let authoredInitials = initialFields.compactMap { field, sourceField in
            sourceField.initializer.map { (field.formalName, $0) }
        }
        let configuredInitial = configuredIntegers != nil && authoredInitials.count == fields.count
            ? try configuredConditionalInitialProof(authoredInitials) : nil
        let initialPredicate = authoredInitials.count == fields.count
            ? configuredInitial?.predicate ?? authoredInitials.map { $1.predicate(for: $0) }.joined(separator: " /\\ ")
            : nil
        return .init(shared: sharedInput, configuredIntegers: configuredIntegers, arms: descriptors, source: source,
                     routedSelector: .tuple([predicate[0]] + compactSelector), physical: physical,
                     native: native, nativeComparison: .tuple([nativeSelector[0]] + compactNativeSelector), nativeRows: .tuple(nativeRows),
                     failureOutput: failureOutput, fields: fields, integers: integers, booleans: booleans,
                     integerKeys: keys, integerFields: integerFields, integerDomain: integerDomain,
                     actionLayout: actionLayout, firstBodyBinder: comparison.bodyBinderOrdinals.lowerBound,
                     entryComparison: configuredIntegers == nil
                        ? "\(lhs.formalName) < \(rhs.formalName)"
                        : "ConfiguredDecode(\(lhs.formalName)) < ConfiguredDecode(\(rhs.formalName))",
                     initialPredicate: initialPredicate, configuredInitialProof: configuredInitial?.proof,
                     configuration: configuration, cfgProof: cfgProof)
    }

    /// Bind the checked shared captures and each arm's integer assignments and Boolean literals.
    static func arithmeticHistoryProof(authoredSource: String, modelName: String, parsed: TLASpec,
                                       returned: TLASpec.AtomicBranchCompilation,
                                       program: CompiledProgram, rendered: RenderedModule,
                                       nativeSource: String, operations: String, checking: String,
                                       sendBindingModule: String = "SwiftTLAConditionalPublicSendBinding")
        throws -> (name: String, bytes: Data, configuration: String, configured: (name: String, bytes: Data),
                   arms: [(name: String, bytes: Data)], domain: (name: String, bytes: Data)) {
        let input = try conditionalHistoryInput(authoredSource: authoredSource, modelName: modelName, parsed: parsed,
            returned: returned, program: program, rendered: rendered, nativeSource: nativeSource, operations: operations, checking: checking)
        let proofName = "SwiftTLA" + rendered.moduleName + "ConditionalOverflowHistory"
        let proof = try conditionalAssignmentProof(name: proofName, model: rendered.moduleName, input: input)
        let configuredName = proofName + (input.initialPredicate == nil ? "ActionOnlyConfiguredProof" : "ConfiguredProof")
        let configured = conditionalConfiguredProof(name: configuredName, actionProof: proofName, cfgProof: input.cfgProof,
            initialPredicate: input.initialPredicate, configuredInitialProof: input.configuredInitialProof,
            actionLayout: input.actionLayout, authoredLabel: input.source.label,
            nativeAction: input.native, sendBindingModule: sendBindingModule, observesFailures: input.failureOutput != nil,
            sharedPrefix: input.shared != nil, descriptors: input.arms,
            configuredIntegers: input.configuredIntegers != nil)
        let companions = [input.shared?.integerInput].compactMap { $0 } + input.arms.map(\.integerInput)
        return (proofName, Data(proof.utf8), input.configuration, (configuredName, Data(configured.utf8)), companions,
                (input.integerDomain, Data(AuthoredCopySyntax.conditionalIntegerDomain(
                    name: input.integerDomain, fields: input.integerFields).utf8)))
    }

    private static func conditionalNativeComparison(_ tokens: [String], integers: [CompiledVariableLayout], captures: [String]) throws
        -> TLAValue {
        let invalid = InitialFailureEvidenceError.unsupportedGeneratedOutput
        let members = try integers.map { field in
            (try nativeSourceIdentifier(field.declaration.name), field.declaration.name)
        }
        func operand(_ words: ArraySlice<String>) throws -> TLAValue {
            if words.count == 1, let name = words.first,
               let slot = captures.firstIndex(where: { $0.utf8.elementsEqual(name.utf8) }) {
                return .tuple([.string("capture"), .int(slot + 1)])
            }
            guard words.count == 5, words.dropLast().elementsEqual(["state", ".", "state", "."]),
                  let token = words.last, let field = members.first(where: { $0.0.utf8.elementsEqual(token.utf8) })
            else { throw invalid }
            return .tuple([.string("state"), .string(field.1)])
        }
        guard tokens.first == "(", tokens.last == ")", let split = tokens.firstIndex(of: "<") else { throw invalid }
        return try .tuple([.string("lessThan"), operand(tokens[1..<split]), operand(tokens[(split + 1)..<(tokens.count - 1)])])
    }

    private static func conditionalLiteral(_ terms: [TLAValue]) -> TLAValue? {
        guard terms.count == 1, case .tuple(let term) = terms[0], term.count == 2,
              term[0] == .string("literal") else { return nil }
        return term[1]
    }

    private static func sourceRead(_ value: TLAValue, fields: [String: CompiledVariableLayout]) throws
        -> CompiledVariableLayout? {
        guard case .tuple(let ref) = value, ref.count == 2,
              ref[0] == .string("state"), case .string(let root) = ref[1] else { return nil }
        guard let declared = fields[root], declared.declaration.name.utf8.elementsEqual(root.utf8) else {
            throw InitialFailureEvidenceError.unsupportedGeneratedOutput
        }
        return declared
    }

    private static let integerSourcePrefixes = ["ConditionalFirstIntegerSource", "ConditionalSecondIntegerSource"]

    struct ConditionalOverflowArm {
        let integerInput: (name: String, bytes: Data)
        let integerCaptures: [OrderedRHSPhysicalAction.Capture]
        let integerPositions: [Int]
        let evaluation: TLAValue
        let scheduledReads: [AuthoredCopySyntax.ScheduledIntReads]
        let incomingRoutes: [TLAValue]
        let bindingWrites: [TLAValue]
        let physicalRoutes: TLAValue
        let targets: TLAValue
        let finalRoutes: TLAValue
        let finalWriters: TLAValue
        let origins: [ConditionalAssignmentOrigin]
        var row: TLAValue {
            .record(["evaluation": evaluation, "targets": targets,
                     "finalRoutes": finalRoutes, "finalWriters": finalWriters])
        }
    }


    private static func conditionalAssignmentProof(name: String, model: String, input: ConditionalHistoryInput) throws -> String {
        let descriptors = input.arms
        let failureOutput = input.failureOutput
        let physical = input.physical
        let actionName = input.actionLayout.renderedName
        let wide = input.configuredIntegers != nil
        let proofModel = wide ? model + "ConfiguredPhysical" : model
        let integerIDs = Set(input.integers.map(\.id))
        func stateValue(_ field: CompiledVariableLayout, primed: Bool = false, decoded: Bool = true) -> String {
            let name = field.formalName + (primed ? "'" : "")
            return wide && decoded && integerIDs.contains(field.id) ? "ConfiguredDecode(\(name))" : name
        }
        let entryIntegerTypes = input.integers.map { "\(stateValue($0)) \\in Int" }.joined(separator: " /\\ ")
        let state = input.fields.map(\.formalName).joined(separator: ", ")
        let integerFieldNames = TLAValue.function(Dictionary(uniqueKeysWithValues: input.integers.map {
            (TLAValue.int($0.id.ordinal), TLAValue.string($0.declaration.name))
        }))
        let types = input.integers.map { "\($0.formalName) \\in \(wide ? "ConfiguredValues" : "ConditionalIntValues")" }
            + input.booleans.map { "\($0.formalName) \\in BOOLEAN" }
        func stateCases(_ fields: [CompiledVariableLayout], primed: Bool = false, decoded: Bool = true) -> String {
            fields.map { field in
                "key = \(TLAValue.string(field.declaration.name)) -> \(stateValue(field, primed: primed, decoded: decoded))"
            }.joined(separator: " [] ")
        }
        let physicalStateProjection = wide ? #"""
        LOCAL ConditionalPhysicalStateBefore == [key \in ConditionalStateKeys |-> CASE \#(stateCases(input.fields, decoded: false)) [] OTHER -> 0]
        LOCAL ConditionalPhysicalStateAfter == [key \in ConditionalStateKeys |-> CASE \#(stateCases(input.fields, primed: true, decoded: false)) [] OTHER -> 0]
        LOCAL ConditionalDecodeState(state) ==
            [key \in ConditionalStateKeys |-> IF key \in ConditionalLayoutIntKeys
                THEN ConfiguredDecode(state[key]) ELSE state[key]]
        LOCAL ConditionalCanonicalState(state) ==
            /\ \A key \in ConditionalLayoutIntKeys : state[key] \in ConfiguredValues
            /\ \A key \in ConditionalStateKeys \ ConditionalLayoutIntKeys : state[key] \in BOOLEAN
        LOCAL ConditionalConfiguredMaterializes(state) ==
            ConditionalTypedState' /\ ConditionalStateAfter = state
        LOCAL THEOREM ConditionalCanonicalDecodesIntoAuthoredRange ==
            ASSUME NEW word \in ConfiguredValues
            PROVE ConfiguredDecode(word) \in ConditionalIntValues
        <1> DEFINE low == (word[3] * 65536 + word[4]) * 65536 + word[5]
        <1>limbs. /\ word[2] \in ConfiguredHigh
                  /\ word[3] \in ConfiguredLimb /\ word[4] \in ConfiguredLimb /\ word[5] \in ConfiguredLimb
            BY (word \in ConfiguredValues) DEF ConfiguredValues
        <1>remainder. /\ low \in Int /\ 0 <= low /\ low < 281474976710656
            BY ONLY <1>limbs, SMT DEF low, ConfiguredLimb
        <1>high. word[2] \in Int
            BY ONLY <1>limbs, SMT DEF ConfiguredHigh
        <1>bounds. word[2] * 281474976710656 + low \in ConfiguredSigned
            BY ONLY <1>limbs, <1>remainder, <1>high, ConfiguredBoundsFromHighLimb
        <1>decode. ConfiguredDecode(word) = word[2] * 281474976710656 + low
            BY ONLY <1>limbs, SMT DEF ConfiguredDecode, low, ConfiguredLimb, ConfiguredHigh
        <1>range. ConfiguredSigned = ConditionalIntValues
            BY ONLY SMT DEF ConfiguredSigned, ConditionalIntValues
        <1>. QED BY ONLY <1>bounds, <1>decode, <1>range
        LOCAL THEOREM ConditionalCanonicalWordEquality ==
            ASSUME NEW expected \in ConfiguredValues, NEW actual
            PROVE actual = expected <=> actual \in ConfiguredValues /\ ConfiguredDecode(actual) = ConfiguredDecode(expected)
        BY (expected \in ConfiguredValues), ConfiguredDecodeIsInjective, SMT

        """# + "\n" : ""
        let tables = ["ConditionalFirstIntegerTable", "ConditionalSecondIntegerTable"]
        let planNames = zip(tables, descriptors).map { table, arm in
            arm.integerCaptures.indices.map { "\(table)Plan\($0 + 1)" }
        }
        let hasPrefix = input.shared != nil
        let certified = try conditionalIntegerHistoryProof(input, tables: tables, planNames: planNames,
                                                          entryIntegerTypes: entryIntegerTypes)
        let sourceModules = ([input.integerDomain] + [input.shared?.integerInput.name].compactMap { $0 }
            + descriptors.map { $0.integerInput.name }).joined(separator: ", ")
        let probes = failureOutput?.probes ?? []
        let guards = probes.map(\.failed.name).joined(separator: ", ")
        let tableStep = conditionalTableStepProof(physical, descriptors: descriptors,
                                                 sharedPlanCount: input.shared?.captures.count ?? 0,
                                                 tables: tables, plans: planNames, actionName: actionName, wide: wide)
        let emittedGuardRule = failureOutput.map { observation in
            let blocked = probes.enumerated().map { index, probe in
                #"""
                <1>probe\#(index + 1). Next => ~\#(probe.failed.name)
                    BY ONLY SMT DEF Next, \#(actionName), \#(probe.failed.name)
                """#
            }.joined(separator: "\n")
            let blockedFacts = probes.indices.map { "<1>probe\($0 + 1)" }
            let inactive = probes.map { "~" + $0.failed.name }.joined(separator: " /\\ ")
            return #"""
            LOCAL THEOREM ConditionalFailedCheckDisablesEmittedNext ==
                ~ConditionalSelectedEvaluationCheck => ~ENABLED Next
            PROOF
            \#(blocked)
            <1>checking. ConditionalSelectedEvaluationCheck <=> (\#(inactive))
                BY ONLY SMT DEF ConditionalSelectedEvaluationCheck, \#(observation.evaluationCheck),
                    \#(observation.aggregate), \#(guards)
            <1>requires. Next => ConditionalSelectedEvaluationCheck
                BY ONLY \#((blockedFacts + ["<1>checking", "PTL"]).joined(separator: ", "))
            <1>nextBoolean. Next \in BOOLEAN
                BY ONLY SMT DEF Next, \#(actionName)
            <1>checkBoolean. ConditionalSelectedEvaluationCheck \in BOOLEAN
                BY ONLY SMT DEF ConditionalSelectedEvaluationCheck, \#(observation.evaluationCheck)
            <1>enabled. (ENABLED Next) => ENABLED ConditionalSelectedEvaluationCheck
                BY ONLY <1>requires, <1>nextBoolean, <1>checkBoolean, ENABLEDaxioms
            <1>state. (ENABLED ConditionalSelectedEvaluationCheck) => ConditionalSelectedEvaluationCheck
                <2>trueBoolean. TRUE \in BOOLEAN BY ONLY SMT
                <2>conjunctionBoolean. (ConditionalSelectedEvaluationCheck /\ TRUE) \in BOOLEAN
                    BY ONLY <1>checkBoolean, SMT
                <2>identity. ConditionalSelectedEvaluationCheck => (ConditionalSelectedEvaluationCheck /\ TRUE)
                    BY ONLY PTL
                <2>lift. (ENABLED ConditionalSelectedEvaluationCheck) =>
                         ENABLED (ConditionalSelectedEvaluationCheck /\ TRUE)
                    BY ONLY <1>checkBoolean, <2>conjunctionBoolean, <2>identity, ENABLEDaxioms
                <2>factor. ASSUME ENABLED (ConditionalSelectedEvaluationCheck /\ TRUE)
                           PROVE ConditionalSelectedEvaluationCheck
                    <3>split. ConditionalSelectedEvaluationCheck /\ ENABLED TRUE
                        BY ONLY <1>checkBoolean, <2>trueBoolean,
                            (ENABLED (ConditionalSelectedEvaluationCheck /\ TRUE)), ENABLEDaxioms
                    <3>. QED BY ONLY <3>split, PTL
                <2>. QED BY ONLY <2>lift, <2>factor, PTL
            <1>. QED BY ONLY <1>enabled, <1>state, PTL
            """# + "\n\n"
        } ?? ""
        let observationDefinitions = failureOutput.map { observation in wide ? #"""
        LOCAL ConditionalPhysicalHistory == \#(observation.history)
        LOCAL ConditionalDecodePayload(payload) ==
            [payload EXCEPT ![3] = [i \in DOMAIN @ |-> ConfiguredDecode(@[i])]]
        LOCAL ConditionalDecodePrefix(prefix) ==
            [i \in DOMAIN prefix |->
                LET element == prefix[i]
                IN IF element.target \in DOMAIN ConditionalIntegerFieldNames
                   THEN [element EXCEPT !.value = ConfiguredDecode(@)] ELSE element]
        LOCAL ConditionalDecodeHistory(history) ==
            [i \in DOMAIN history |-> [history[i] EXCEPT
                !.payload = ConditionalDecodePayload(@), !.before = ConditionalDecodePrefix(@)]]

        LOCAL THEOREM ConditionalDecodeSingletonHistory ==
            ASSUME NEW event
            PROVE ConditionalDecodeHistory(<<event>>) = <<[event EXCEPT
                !.payload = ConditionalDecodePayload(@), !.before = ConditionalDecodePrefix(@)]>>
            BY ONLY IsaM("simp"), SMT DEF ConditionalDecodeHistory
        ActualConditionalHistory == ConditionalDecodeHistory(ConditionalPhysicalHistory)
        ConditionalSelectedEvaluationCheck == \#(observation.evaluationCheck)
        """# + "\n" : #"""
        ActualConditionalHistory == \#(observation.history)
        ConditionalSelectedEvaluationCheck == \#(observation.evaluationCheck)
        """# + "\n" } ?? ""
        let observationSteps = failureOutput.map { observation in #"""
        <1>checking. ConditionalSelectedEvaluationCheck <=>
                (\A p \in DOMAIN ConditionalProbePositions : ~ConditionalProbeGuards[p])
            BY ONLY <1>probeSlots, SMT DEF ConditionalSelectedEvaluationCheck,
                \#(observation.evaluationCheck), \#(observation.aggregate), ConditionalProbeGuards, \#(guards)
        <1>empty. ActualConditionalHistory = <<>> <=>
                (\A p \in DOMAIN ConditionalProbePositions : ~ConditionalProbeGuards[p])
            BY ONLY <1>probeOne, <1>probeNone, SMT DEF ConditionalExportedProbe\#(wide ? ", ActualConditionalHistory, ConditionalDecodeHistory" : "")
        <1>sourceCheck. ConditionalSelectedEvaluationCheck <=> ConditionalSourceHistory = <<>>
            BY ONLY <1>checking, <1>empty, <1>physicalHistory, SMT
        <1>noSuccessor. ConditionalSourceHistory # <<>> => ~ENABLED Next
            BY ONLY <1>sourceCheck, ConditionalFailedCheckDisablesEmittedNext, SMT
        """# + "\n" } ?? ""
        let observations = failureOutput != nil ? #"""
        ActualConditionalHistory = ConditionalSourceHistory
                  /\ ConditionalNativeHistory(TRUE) = ConditionalSourceHistory
                  /\ (ConditionalSelectedEvaluationCheck <=> ConditionalSourceHistory = <<>>)
                  /\
        """# + " " : #"""
        ConditionalSourceHistory = <<>>
                  /\ ConditionalNativeHistory(TRUE) = <<>>
                  /\
        """# + " "
        let terminal = failureOutput != nil
            ? #"          /\ (ConditionalSourceHistory # <<>> => ~ENABLED Next)"#
            : #"          /\ ConditionalIntegerTerminal(ConditionalSelectedArm).failure = <<>>"#
        let conclusion = failureOutput != nil && hasPrefix ? #"""
        <1>sourceNativeHistory. ConditionalNativeHistory(TRUE) = ConditionalSourceHistory
            BY ONLY <1>prefixPass, <1>nativeHistory, SMT DEF ConditionalSourceHistory
        <1>sourceNativeStep. ConditionalNativeStep <=> ConditionalSourceStep
            BY ONLY <1>prefixPass, <1>nativeSuccess, SMT DEF ConditionalSourceStep
        <1>sourceNext. Next <=> ConditionalSourceStep
            BY ONLY <1>step, PTL DEF Next, ConditionalPhysicalStep
        <1>. QED BY ONLY <1>physicalHistory, <1>sourceNativeHistory, <1>sourceCheck, <1>layout,
            <1>step, <1>sourceNativeStep, <1>nativeQueue, <1>sourceNext, <1>noSuccessor, <1>certified, PTL
        """# : failureOutput != nil ? #"""
        <1>. QED BY ONLY <1>physicalHistory, <1>nativeHistory, <1>sourceCheck, <1>layout,
            <1>step, <1>nativeSuccess, <1>nativeQueue, <1>noSuccessor, <1>certified, PTL
            DEF ConditionalSourceHistory, ConditionalSourceStep
        """# : #"""
        <1>. QED BY ONLY <1>layout, <1>step, <1>nativeSuccess, <1>nativeQueue,
            <1>total, <1>totalHistories, <1>certified, PTL DEF ConditionalSourceStep
        """#
        let claim = #"""
        /\ \#(observations)(ConditionalPhysicalStep <=> ConditionalSourceStep)
                  /\ (ConditionalNativeStep <=> ConditionalSourceStep)
                  /\ ConditionalNativeVisitorOutput[ConditionalSendVisitor] = ConditionalCertifiedVisitorOutput
                  /\ (Next <=> ConditionalSourceStep)
                  /\ vars = ConditionalEntry
        \#(terminal)
                  /\ ConditionalObservationUsesOrderedRows
        """#
        let entrySelector = hasPrefix ? "" : #"""
        ConditionalArmFor(comparison) ==
            LET operand(pair) == Arithmetic!CopyReferenceValue(ConditionalBefore, <<>>, pair)
            IN IF operand(comparison[2]) < operand(comparison[3]) THEN 1 ELSE 2
        ConditionalSelectedArm == ConditionalArmFor(ConditionalSourceComparison)
        """# + "\n"
        let failedPrefixResult = failureOutput == nil ? #"""
            <2>. QED BY ONLY <2>failed DEF ConditionalSharedFailureObservations
        """# : #"""
            <2>observations. ConditionalObservationUsesOrderedRows
                BY ONLY <2>failed, <1>sharedRun, (ConditionalSharedTerminal.failure # <<>>), SMT
                    DEF ConditionalObservationUsesOrderedRows
            <2>event. ConditionalSourceHistory = ConditionalSharedEvent(ConditionalSharedTerminal)
                      /\ ConditionalSourceHistory # <<>>
                BY ONLY (ConditionalSharedTerminal.failure # <<>>), SMT DEF ConditionalSourceHistory, ConditionalSharedEvent
            <2>queue. ConditionalNativeVisitorOutput[ConditionalSendVisitor] = ConditionalCertifiedVisitorOutput
                BY ONLY <2>failed, (ConditionalSharedTerminal.failure # <<>>), SMT
                    DEF ConditionalSharedFailureObservations, ConditionalCertifiedVisitorOutput
            <2>. QED BY ONLY <2>failed, <2>event, <2>queue, <2>observations, <1>layout,
                (ConditionalSharedTerminal.failure # <<>>), SMT DEF ConditionalSharedFailureObservations, ConditionalSourceStep
        """#
        let selecting = hasPrefix ? #"""
        <1>prefixFailed. ASSUME ConditionalSharedTerminal.failure # <<>>
                         PROVE \#(claim)
            <2>failed. ConditionalSharedFailureObservations
                BY ONLY <1>sharedFailure, (ConditionalSharedTerminal.failure # <<>>)
        \#(failedPrefixResult)
        <1>. SUFFICES ASSUME ConditionalSharedTerminal.failure = <<>> PROVE \#(claim)
            BY <1>prefixFailed, SMT
        <1>prefixPass. ConditionalSharedTerminal.failure = <<>> OBVIOUS
        <1>selectedPhysical. /\ ConditionalPhysicalDecision = <<ConditionalSelectedArm>>
                             /\ ConditionalNativeDecision = <<ConditionalSelectedArm>>
            BY ONLY <1>sharedDecision, <1>prefixPass, SMT DEF ConditionalSourceDecision, ConditionalSelectedArm
        <1>selector. ConditionalSelectedArm \in ConditionalArms
            BY ONLY <1>shape, <1>prefixPass, SMT DEF ConditionalSelectedArm, ConditionalSourceDecision, ConditionalArmAt
        <1>selected. ConditionalNativeSelectedArm = ConditionalSelectedArm
            BY ONLY <1>selectedPhysical, <1>prefixPass, <1>nativePrefixReach, SMT DEF ConditionalNativeSelectedArm
        """# : #"""
        <1>selector. ConditionalSelectedArm \in ConditionalArms
            BY ONLY <1>shape, SMT DEF ConditionalSelectedArm, ConditionalArmFor
        <1>comparison. ConditionalNativeComparison = ConditionalSourceComparison
            BY ONLY SMT DEF ConditionalNativeComparison, ConditionalSourceComparison
        <1>selected. ConditionalNativeSelectedArm = ConditionalSelectedArm
            BY ONLY <1>comparison, SMT DEF ConditionalNativeSelectedArm, ConditionalSelectedArm
        """#
        let comparison = hasPrefix ? physical.sharedScope(physical.predicate) : input.entryComparison
        let physicalComparison = wide && !hasPrefix ? physical.predicate : comparison
        let physicalSelector = wide && !hasPrefix ? #"""
                <3>operands. /\ \#(input.integers.map { "\($0.formalName) \\in ConfiguredValues" }.joined(separator: " /\\ "))
                    BY ONLY ConditionalTypedState DEF ConditionalTypedState
                <3>meaning. (ConditionalSelectedArm = 1) <=> \#(input.entryComparison)
                    BY ONLY SMT DEF ConditionalSelectedArm, ConditionalArmFor, ConditionalSourceComparison,
                        ConditionalBefore, ConditionalLayoutIntKeys, Arithmetic!CopyReferenceValue
                <3>physical. (\#(physicalComparison)) <=> (\#(input.entryComparison))
                    BY ONLY <3>operands, ConfiguredPhysicalLessReadsDecodedValues, SMT
                <3>. QED BY ONLY <3>meaning, <3>physical, PTL
        """# : hasPrefix ? #"""
                BY ONLY <1>selectedPhysical, <1>prefixPass, <1>sharedPasses, \#(wide ? "<1>sharedWirePasses, " : "")SMT
                    DEF ConditionalPhysicalDecision
        """# : #"""
                BY ONLY SMT DEF ConditionalSelectedArm, ConditionalArmFor, ConditionalSourceComparison,
                    ConditionalBefore, ConditionalLayoutIntKeys, Arithmetic!CopyReferenceValue
        """#
        let generated = #"""
        ---- MODULE \#(name) ----
        EXTENDS \#(proofModel), TLAPS, Sequences, \#(sourceModules)
        LOCAL INSTANCE SequenceTheorems

        ConditionalLayoutIntKeys == \#(TLAValue.set(input.integerKeys))
        LOCAL ConditionalIntegerFieldNames == \#(integerFieldNames)
        ConditionalIntValues == \#(TLAValue.int(Int.min))..\#(TLAValue.int(Int.max))
        ConditionalTypedState == \#(types.joined(separator: " /\\ "))
        ConditionalBefore == [key \in ConditionalLayoutIntKeys |-> CASE \#(stateCases(input.integers)) [] OTHER -> 0]
        ConditionalEntry == <<\#(state)>>
        ConditionalStateKeys == \#(TLAValue.set(input.source.fields))
        ConditionalStateBefore == [key \in ConditionalStateKeys |-> CASE \#(stateCases(input.fields)) [] OTHER -> 0]
        ConditionalStateAfter == [key \in ConditionalStateKeys |-> CASE \#(stateCases(input.fields, primed: true)) [] OTHER -> 0]
        \#(physicalStateProjection)ConditionalSourceRows == \#(TLAValue.tuple(descriptors.map(\.row)))
        ConditionalSourceComparison == \#(input.source.predicate)
        ConditionalNativeComparison == \#(input.nativeComparison)
        \#(certified.rowDefinitions)
        ConditionalSendVisitor == \#(input.native.visitor)
        ConditionalActionOrdinal == \#(input.actionLayout.id.ordinal)
        ConditionalArms == 1..Len(ConditionalSourceRows)

        \#(entrySelector)
        \#(observationDefinitions)ConditionalPhysicalStep == \#(actionName)
        \#(certified.definitions)
        \#(tableStep.definitions)

        \#(emittedGuardRule)\#(wide ? configuredFrameRules : "")THEOREM ActualConditionalHistoryMatchesTheAuthoredArms ==
            ASSUME ConditionalTypedState
            PROVE \#(claim)
        PROOF
        <1>shape. ConditionalArms = 1..2
            <2>width. \A first, second : 1..Len(<<first, second>>) = 1..2
                BY ONLY IsaM("simp"), SMT
            <2>. QED BY ONLY <2>width, Zenon DEF ConditionalArms, ConditionalSourceRows
        <1>layout. /\ vars = ConditionalEntry
                   /\ (Next <=> ConditionalPhysicalStep)
            BY ONLY SMT DEF vars, ConditionalEntry, Next, ConditionalPhysicalStep
        \#(tableStep.observations)\#(certified.beforeSelection)\#(selecting)
        <1>tableStep. ConditionalPhysicalStep <=> ConditionalTableStep(ConditionalSelectedArm)
            <2>select. (ConditionalSelectedArm = 1) <=> \#(physicalComparison)
        \#(physicalSelector)
            \#(tableStep.steps)
            <2>. QED BY ONLY <1>shape, <1>selector, <2>arm1, <2>arm2, SMT
        \#(certified.steps)
        \#(observationSteps)\#(conclusion)

        ====
        """#
        guard let wire = input.configuredIntegers else { return generated }
        var linked = generated
        for (emitted, exported) in [(wire.add, "ConfiguredPhysicalAdd"),
                                   (wire.canAdd, "ConfiguredPhysicalCanAdd"),
                                   (wire.less, "ConfiguredPhysicalLess")] {
            linked = linked.replacingOccurrences(of: "\\b" + NSRegularExpression.escapedPattern(for: emitted) + "\\b",
                                                with: exported, options: .regularExpression)
        }
        return linked
    }

    private static let configuredFrameRules = #"""
    LOCAL FrameMaterialized(keys, before, captures, routes) ==
        Arithmetic!CopyMaterializedState(keys, before, captures, routes)
    LOCAL FrameDecode(isInteger, value) == IF isInteger THEN ConfiguredDecode(value) ELSE value
    LOCAL FrameValueType(isInteger) == IF isInteger THEN ConfiguredValues ELSE BOOLEAN
    LOCAL FrameSourceTyped(keys, integers, wire, view) ==
        \A i \in keys :
            /\ wire[i] \in FrameValueType(i \in integers)
            /\ view[i] = FrameDecode(i \in integers, wire[i])
    LOCAL FrameRoutesTyped(keys, integers, positions, integerPositions, routes) ==
        \A key \in keys :
            LET ref == routes[key] IN
            \/ /\ ref[1] = "state" /\ ref[2] \in keys
               /\ (ref[2] \in integers <=> key \in integers)
            \/ /\ ref[1] = "capture" /\ ref[2] \in positions
               /\ (ref[2] \in integerPositions <=> key \in integers)

    LOCAL THEOREM CopyMaterializationPreservesAndProjectsTypedRoutes ==
        ASSUME NEW keys, NEW integers, NEW positions, NEW integerPositions, NEW routes,
               NEW wireBefore, NEW viewBefore, NEW wireCaptures, NEW viewCaptures,
               FrameSourceTyped(keys, integers, wireBefore, viewBefore),
               FrameSourceTyped(positions, integerPositions, wireCaptures, viewCaptures),
               FrameRoutesTyped(keys, integers, positions, integerPositions, routes)
        PROVE FrameSourceTyped(keys, integers,
                  FrameMaterialized(keys, wireBefore, wireCaptures, routes),
                  FrameMaterialized(keys, viewBefore, viewCaptures, routes))
    <1>point. ASSUME NEW key \in keys
        PROVE /\ FrameMaterialized(keys, wireBefore, wireCaptures, routes)[key] \in FrameValueType(key \in integers)
              /\ FrameMaterialized(keys, viewBefore, viewCaptures, routes)[key] =
                     FrameDecode(key \in integers, FrameMaterialized(keys, wireBefore, wireCaptures, routes)[key])
        <2>. DEFINE ref == routes[key]
        <2>routes. \/ /\ ref[1] = "state" /\ ref[2] \in keys
                       /\ (ref[2] \in integers <=> key \in integers)
                    \/ /\ ref[1] = "capture" /\ ref[2] \in positions
                       /\ (ref[2] \in integerPositions <=> key \in integers)
            BY ONLY FrameRoutesTyped(keys, integers, positions, integerPositions, routes), SMT
                DEF FrameRoutesTyped, ref
        <2>state. CASE ref[1] = "state"
            <3>valid. /\ ref[2] \in keys /\ (ref[2] \in integers <=> key \in integers)
                BY ONLY <2>routes, <2>state, SMT
            <3>source. /\ wireBefore[ref[2]] \in FrameValueType(key \in integers)
                       /\ viewBefore[ref[2]] = FrameDecode(key \in integers, wireBefore[ref[2]])
                BY ONLY <3>valid, FrameSourceTyped(keys, integers, wireBefore, viewBefore), SMT DEF FrameSourceTyped
            <3>. QED BY ONLY <2>state, <3>source, SMT
                DEF FrameMaterialized, Arithmetic!CopyMaterializedState, Arithmetic!CopyReferenceValue, ref
        <2>capture. CASE ref[1] = "capture"
            <3>valid. /\ ref[2] \in positions /\ (ref[2] \in integerPositions <=> key \in integers)
                BY ONLY <2>routes, <2>capture, SMT
            <3>source. /\ wireCaptures[ref[2]] \in FrameValueType(key \in integers)
                       /\ viewCaptures[ref[2]] = FrameDecode(key \in integers, wireCaptures[ref[2]])
                BY ONLY <3>valid, FrameSourceTyped(positions, integerPositions, wireCaptures, viewCaptures), SMT DEF FrameSourceTyped
            <3>. QED BY ONLY <2>capture, <3>source, SMT
                DEF FrameMaterialized, Arithmetic!CopyMaterializedState, Arithmetic!CopyReferenceValue, ref
        <2>. QED BY ONLY <2>routes, <2>state, <2>capture, SMT
    <1>. QED BY ONLY <1>point DEF FrameSourceTyped

    LOCAL THEOREM CanonicalFrameMatchesTheDecodedSuccessor ==
        ASSUME NEW target, target = [key \in ConditionalStateKeys |-> target[key]],
               ConditionalCanonicalState(target)
        PROVE (ConditionalPhysicalStateAfter = target) <=>
                  ConditionalConfiguredMaterializes(ConditionalDecodeState(target))
    <1>types. ConditionalCanonicalState(ConditionalPhysicalStateAfter) <=> ConditionalTypedState'
        BY ONLY SMT DEF ConditionalCanonicalState, ConditionalLayoutIntKeys, ConditionalStateKeys,
            ConditionalPhysicalStateAfter, ConditionalTypedState
    <1>decode. ConditionalStateAfter = ConditionalDecodeState(ConditionalPhysicalStateAfter)
        BY ONLY SMT DEF ConditionalStateAfter, ConditionalDecodeState, ConditionalPhysicalStateAfter,
            ConditionalStateKeys, ConditionalLayoutIntKeys
    <1>forward. ASSUME ConditionalPhysicalStateAfter = target
        PROVE ConditionalConfiguredMaterializes(ConditionalDecodeState(target))
        BY ONLY <1>types, <1>decode, ConditionalCanonicalState(target),
            ConditionalPhysicalStateAfter = target, SMT DEF ConditionalConfiguredMaterializes
    <1>reverse. ASSUME ConditionalConfiguredMaterializes(ConditionalDecodeState(target))
        PROVE ConditionalPhysicalStateAfter = target
        <2>canonical. ConditionalCanonicalState(ConditionalPhysicalStateAfter)
            BY ONLY <1>types, ConditionalConfiguredMaterializes(ConditionalDecodeState(target)), SMT DEF ConditionalConfiguredMaterializes
        <2>views. ConditionalDecodeState(ConditionalPhysicalStateAfter) = ConditionalDecodeState(target)
            BY ONLY <1>decode, ConditionalConfiguredMaterializes(ConditionalDecodeState(target)), SMT DEF ConditionalConfiguredMaterializes
        <2>point. ASSUME NEW key \in ConditionalStateKeys
            PROVE ConditionalPhysicalStateAfter[key] = target[key]
            <3>integers. CASE key \in ConditionalLayoutIntKeys
                <4>valid. target[key] \in ConfiguredValues /\ ConditionalPhysicalStateAfter[key] \in ConfiguredValues
                    BY ONLY <3>integers, <2>canonical, ConditionalCanonicalState(target), SMT DEF ConditionalCanonicalState
                <4>same. ConfiguredDecode(ConditionalPhysicalStateAfter[key]) = ConfiguredDecode(target[key])
                    BY ONLY <3>integers, <2>views, (key \in ConditionalStateKeys), SMT DEF ConditionalDecodeState
                <4>. QED BY ONLY <4>valid, <4>same, ConditionalCanonicalWordEquality, SMT
            <3>other. CASE key \notin ConditionalLayoutIntKeys
                BY ONLY <3>other, <2>views, (key \in ConditionalStateKeys), SMT DEF ConditionalDecodeState
            <3>. QED BY ONLY <3>integers, <3>other, SMT
        <2>fields. ConditionalPhysicalStateAfter =
                       [key \in ConditionalStateKeys |-> ConditionalPhysicalStateAfter[key]]
            BY ONLY SMT DEF ConditionalPhysicalStateAfter
        <2>. QED BY ONLY <2>point, <2>fields, (target = [key \in ConditionalStateKeys |-> target[key]]), SMT
    <1>. QED BY ONLY <1>forward, <1>reverse, PTL
    """# + "\n\n"

    private static func conditionalTableStepProof(
        _ physical: OrderedRHSPhysicalAction.Conditional, descriptors: [ConditionalOverflowArm],
        sharedPlanCount: Int, tables: [String], plans: [[String]], actionName: String, wide: Bool
    ) -> (definitions: String, steps: String, observations: String) {
        let arms = [physical.ifTrue, physical.ifFalse].enumerated().map { index, local -> (definitions: String, steps: String, observations: String) in
            let arm = index + 1
            let mathematicalTable = tables[index]
            let table = wide ? mathematicalTable + "Wire" : mathematicalTable
            let name = mathematicalTable + "Physical"
            let captures = physical.captures(in: local)
            let integers = descriptors[index].integerCaptures
            let count = integers.count
            func scoped(_ captures: [OrderedRHSPhysicalAction.Capture], _ expression: String) -> String {
                captures.reversed().reduce(expression) { body, capture in
                    "(LET \(capture.binding) == \(capture.rhs) IN \(body))"
                }
            }
            func tuple(_ values: [String]) -> String { "<<\(values.joined(separator: ", "))>>" }
            let checked = integers.flatMap { capture in
                capture.additionNodes.map { "(\(capture.guards[$0 - 1]))" }
            }
            let passed = checked.isEmpty ? "TRUE" : "(" + checked.joined(separator: " /\\ ") + ")"
            let guards = tuple(integers.map { tuple($0.guards) })
            let widths = TLAValue.tuple(integers.map { .int($0.plan.kinds.count) })
            let physicalPlans = tuple(plans[index])
            let physicalCounts = tuple(plans[index].map { "\($0).count" })
            let countDefinitions = (["physicalCounts", name + "Widths"] + plans[index]).joined(separator: ", ")
            let prefixFacts = physical.sharedCaptures.isEmpty ? "" : "<1>prefixPass, <1>sharedPasses, "
                + (wide ? "<1>sharedWirePasses, " : "")
            let prefixTable = physical.sharedCaptures.isEmpty ? "" :
                ", ConditionalSharedTable, ConditionalSharedTableValues, Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses"
                + (0..<sharedPlanCount).map { ", ConditionalSharedTablePlan\($0 + 1)" }.joined()
                + (wide && !physical.sharedCaptures.isEmpty ? ", ConditionalSharedTableWire, ConditionalSharedTableWireValues" : "")
            let integerPositions = descriptors[index].integerPositions
            let integerTuple = scoped(captures, tuple(integerPositions.map { captures[$0].binding }))
            func capturesPass(_ preceding: ArraySlice<OrderedRHSPhysicalAction.Capture>) -> String {
                preceding.reversed().reduce("TRUE") { continuation, capture in
                    let bound = "(LET \(capture.binding) == \(capture.rhs) IN \(continuation))"
                    return capture.additionNodes.reversed().reduce(bound) { rest, node in
                        "(IF \(capture.guards[node - 1]) THEN \(rest) ELSE FALSE)"
                    }
                }
            }
            let checkedPass = wide ? capturesPass(captures[...]) : scoped(integers, passed)
            let before = wide ? "ConditionalPhysicalStateBefore" : "ConditionalStateBefore"
            let after = wide ? "ConditionalPhysicalStateAfter" : "ConditionalStateAfter"
            let reachedTerms = wide ? #"""
            LOCAL \#(name)ReachedTerms == \#(tuple(integerPositions.map { position in
                let capture = captures[position]
                return tuple(capture.terms.enumerated().map { node, term in
                    let ownGuards = capture.additionNodes.prefix { $0 <= node + 1 }
                    let reached = ownGuards.reversed().reduce("<<ConfiguredDecode(\(term))>>") { body, index in
                        "(IF \(capture.guards[index - 1]) THEN \(body) ELSE <<>>)"
                    }
                    return captures.prefix(position).reversed().reduce(reached) { continuation, prior in
                        let bound = "(LET \(prior.binding) == \(prior.rhs) IN \(continuation))"
                        return prior.additionNodes.reversed().reduce(bound) { body, index in
                            "(IF \(prior.guards[index - 1]) THEN \(body) ELSE <<>>)"
                        }
                    }
                })
            }))
            """# + "\n" : ""
            let definitions = #"""
            LOCAL \#(name)Body == \#(physical.sharedScope(local.body))
            LOCAL \#(name)Pass == \#(checkedPass)
            LOCAL \#(name)Guards == \#(scoped(integers, guards))
            LOCAL \#(name)Widths == \#(widths)
            LOCAL \#(name)Captures == \#(scoped(captures, tuple(captures.map(\.binding))))
            LOCAL \#(name)Frame == \#(scoped(captures, local.frame))
            """#
            var previousFacts: [String] = []
            let canonicalNodes = integers.enumerated().flatMap { row, capture in
                capture.plan.kinds.indices.map { node -> String in
                    let term = "\(table).terms[\(row + 1)][\(node + 1)]"
                    let label = "<4>canonicalRow\(row + 1)Node\(node + 1)"
                    let facts = (["ConditionalTypedState", "\(name)Pass"] + previousFacts
                        + ["ConfiguredPhysicalAddRefinesSignedAddition", "SMT"]).joined(separator: ", ")
                    previousFacts.append(label)
                    return #"""
                            \#(label). \#(term) \in ConfiguredValues
                                BY ONLY \#(facts)
                                    DEF ConditionalTypedState, \#(name)Pass, \#(table), \#(table)Values,
                                        ConfiguredValues, ConfiguredHigh, ConfiguredLimb
                    """#
                }
            }.joined(separator: "\n")
            let rootFacts = integers.enumerated().map { row, capture in
                let index = row + 1
                return """
                            <5>root\(index). \(table).roots[\(index)] = \(table).terms[\(index)][\(capture.plan.kinds.count)]
                                BY ONLY SMT DEF \(table), \(table)Values
                    """
            }.joined(separator: "\n")
            let rootPremises = ["<5>domain"] + integers.indices.map { "<5>root\($0 + 1)" }
                + integers.enumerated().map { "<4>canonicalRow\($0 + 1)Node\($1.plan.kinds.count)" }
            let armPlans = plans[index]
            let reachedRoots = integerPositions.enumerated().map { row, position in
                let index = row + 1
                let capture = captures[position]
                let width = capture.plan.kinds.count
                let plan = armPlans[row]
                let covered = captures[...position]
                let guarded = covered.contains { !$0.additionNodes.isEmpty }
                let physical = scoped(Array(captures.prefix(position)), capture.rhs)
                let allowDefinition = guarded ? "\n                                   allowed == " + capturesPass(covered) : ""
                let takes = guarded ? """
                                <6>takes. allowed
                                    BY ONLY \(name)Pass, SMT DEF \(name)Pass, allowed

                    """ : ""
                let result = guarded ? "(IF allowed THEN <<ConfiguredDecode(physical)>> ELSE <<>>)" : "<<ConfiguredDecode(physical)>>"
                return """
                            <5>row\(index). \(name)ReachedTerms[\(index)][\(table).plans[\(index)].count] = <<ConfiguredDecode(\(table).roots[\(index)])>>
                                <6> DEFINE physical == \(physical)\(allowDefinition)
                                <6>plan. \(table).plans[\(index)] = \(plan)
                                    BY ONLY SMT DEF \(table)
                                <6>count. \(plan).count = \(width)
                                    BY ONLY SMT DEF \(plan)
                                <6>root. \(table).roots[\(index)] = physical
                                    BY ONLY SMT DEF \(table), \(table)Values, physical
                    \(takes)            <6>value. \(name)ReachedTerms[\(index)][\(width)] = \(result)
                                    BY ONLY SMT DEF \(name)ReachedTerms, physical\(guarded ? ", allowed" : "")
                                <6>. QED BY ONLY <6>plan, <6>count, <6>root, <6>value, \(guarded ? "<6>takes, " : "")SMT
                    """
            }.joined(separator: "\n")
            let reachedPremises = ["<5>domain"] + integers.indices.map { "<5>row\($0 + 1)" }
            let canonicalFrame = wide ? #"""
                <3>decodedFrame. ASSUME \#(name)Pass
                    PROVE /\ (\#(name)Frame <=> ConditionalConfiguredMaterializes(ConditionalReachedProjectedPostState(\#(arm))))
                          /\ ConditionalReachedProjectedPostState(\#(arm)) = ConditionalDecodeState(ConditionalRawPostState(\#(arm)))
                \#(canonicalNodes)
                    <4>roots. \A row \in DOMAIN \#(table).roots : \#(table).roots[row] \in ConfiguredValues
                        <5>domain. DOMAIN \#(table).roots = 1..\#(count)
                            BY ONLY SMT DEF \#(table), \#(table)Values
                \#(rootFacts)
                        <5>. QED BY ONLY \#(rootPremises.joined(separator: ", ")), SMT
                    <4>reachedRoots. \A row \in DOMAIN \#(table).roots :
                        \#(name)ReachedTerms[row][\#(table).plans[row].count] = <<ConfiguredDecode(\#(table).roots[row])>>
                        <5>domain. DOMAIN \#(table).roots = 1..\#(count)
                            BY ONLY SMT DEF \#(table), \#(table)Values
                \#(reachedRoots)
                        <5>. QED BY ONLY \#(reachedPremises.joined(separator: ", ")), SMT
                    <4>materialization.
                        /\ ConditionalCanonicalState(ConditionalRawPostState(\#(arm)))
                        /\ ConditionalReachedProjectedPostState(\#(arm)) = ConditionalDecodeState(ConditionalRawPostState(\#(arm)))
                        <5>. DEFINE keys == ConditionalStateKeys
                                    integers == ConditionalLayoutIntKeys
                                    evaluation == ConditionalSourceRows[\#(arm)].evaluation
                                    positions == DOMAIN evaluation
                                    intPositions == {j \in positions : evaluation[j].kind = "integer"}
                                    raw == \#(table)
                                    reached == \#(name)ReachedTerms
                                    roots == [i \in DOMAIN raw.roots |-> reached[i][raw.plans[i].count][1]]
                                    wire == ConditionalEvaluationValues(evaluation, raw.roots)
                                    view == ConditionalEvaluationValues(evaluation, roots)
                                    routes == ConditionalPhysicalRoutes(\#(arm))
                        <5>entry. FrameSourceTyped(keys, integers, ConditionalPhysicalStateBefore, ConditionalStateBefore)
                            BY ONLY ConditionalTypedState, SMT
                                DEF FrameSourceTyped, FrameValueType, FrameDecode, keys, integers, ConditionalStateKeys,
                                    ConditionalLayoutIntKeys, ConditionalTypedState, ConditionalPhysicalStateBefore, ConditionalStateBefore
                        <5>column. evaluation = \#(descriptors[index].evaluation)
                            BY ONLY IsaM("simp") DEF evaluation, ConditionalSourceRows
                        <5>rootDomain. DOMAIN raw.roots = 1..\#(count)
                            BY ONLY SMT DEF raw, \#(table), \#(table)Values
                        <5>slots. \A i \in intPositions : evaluation[i].slot \in DOMAIN raw.roots
                            BY ONLY <5>column, <5>rootDomain, SMT DEF intPositions, positions
                        <5>bools. \A i \in positions \ intPositions : evaluation[i].value \in BOOLEAN
                            BY ONLY <5>column, SMT DEF intPositions, positions
                        <5>rootProjection. \A i \in DOMAIN raw.roots : roots[i] = ConfiguredDecode(raw.roots[i])
                            BY ONLY <4>reachedRoots, SMT DEF roots, raw, reached
                        <5>captures. FrameSourceTyped(positions, intPositions, wire, view)
                            <6>point. ASSUME NEW i \in positions
                                PROVE /\ wire[i] \in FrameValueType(i \in intPositions)
                                      /\ view[i] = FrameDecode(i \in intPositions, wire[i])
                                <7>integer. CASE i \in intPositions
                                    BY ONLY <7>integer, <5>slots, <4>roots, <5>rootProjection, SMT
                                        DEF wire, view, ConditionalEvaluationValues, FrameValueType, FrameDecode, intPositions, raw
                                <7>bool. CASE i \notin intPositions
                                    BY ONLY <7>bool, <5>bools, SMT
                                        DEF wire, view, ConditionalEvaluationValues, FrameValueType, FrameDecode, intPositions
                                <7>. QED BY ONLY <7>integer, <7>bool, SMT
                            <6>. QED BY ONLY <6>point DEF FrameSourceTyped
                        <5>terminalRouteColumn. routes = \#(descriptors[index].physicalRoutes)
                            BY ONLY IsaM("simp") DEF routes, ConditionalPhysicalRoutes, ConditionalPhysicalRouteTable
                        <5>routes. FrameRoutesTyped(keys, integers, positions, intPositions, routes)
                            <6>point. ASSUME NEW key \in keys
                                PROVE LET ref == routes[key] IN
                                      \/ /\ ref[1] = "state" /\ ref[2] \in keys
                                         /\ (ref[2] \in integers <=> key \in integers)
                                      \/ /\ ref[1] = "capture" /\ ref[2] \in positions
                                         /\ (ref[2] \in intPositions <=> key \in integers)
                                <7>fields. \A i \in keys :
                                    LET ref == routes[i] IN (ref[1] = "state" /\ ref[2] \in keys) \/ ref[1] = "capture"
                                    BY ONLY <5>terminalRouteColumn, SMT DEF keys, ConditionalStateKeys
                                <7>state. CASE routes[key][1] = "state"
                                    BY ONLY <7>state, <7>fields, <5>terminalRouteColumn, (key \in keys), SMT
                                        DEF keys, integers, ConditionalStateKeys, ConditionalLayoutIntKeys
                                <7>capture. CASE routes[key][1] # "state"
                                    BY ONLY <7>capture, <5>terminalRouteColumn, <5>column, (key \in keys), SMT
                                        DEF keys, integers, positions, intPositions, ConditionalStateKeys, ConditionalLayoutIntKeys
                                <7>. QED BY ONLY <7>state, <7>capture, SMT
                            <6>. QED BY ONLY <6>point DEF FrameRoutesTyped
                        <5>core. FrameSourceTyped(keys, integers,
                                FrameMaterialized(keys, ConditionalPhysicalStateBefore, wire, routes),
                                FrameMaterialized(keys, ConditionalStateBefore, view, routes))
                            BY ONLY <5>entry, <5>captures, <5>routes, CopyMaterializationPreservesAndProjectsTypedRoutes
                        <5>raw. ConditionalRawPostState(\#(arm)) = FrameMaterialized(keys, ConditionalPhysicalStateBefore, wire, routes)
                            BY ONLY SMT DEF ConditionalRawPostState, FrameMaterialized, keys, wire, evaluation, raw, routes,
                                ConditionalPhysicalIntegerTable
                        <5>view. ConditionalReachedProjectedPostState(\#(arm)) = FrameMaterialized(keys, ConditionalStateBefore, view, routes)
                            BY ONLY SMT DEF ConditionalReachedProjectedPostState, FrameMaterialized, keys, view, evaluation, roots, raw,
                                reached, routes, ConditionalReachedIntegerTerms, ConditionalPhysicalIntegerTable
                        <5>state. ConditionalCanonicalState(ConditionalRawPostState(\#(arm)))
                            <6>typed. \A key \in keys :
                                ConditionalRawPostState(\#(arm))[key] \in FrameValueType(key \in integers)
                                BY ONLY <5>core, <5>raw, SMT DEF FrameSourceTyped
                            <6>integer. \A key \in ConditionalLayoutIntKeys : ConditionalRawPostState(\#(arm))[key] \in ConfiguredValues
                                BY ONLY <6>typed, SMT DEF FrameValueType, keys, integers, ConditionalLayoutIntKeys, ConditionalStateKeys
                            <6>boolean. \A key \in ConditionalStateKeys \ ConditionalLayoutIntKeys :
                                ConditionalRawPostState(\#(arm))[key] \in BOOLEAN
                                BY ONLY <6>typed, SMT DEF FrameValueType, keys, integers
                            <6>. QED BY ONLY <6>integer, <6>boolean DEF ConditionalCanonicalState
                        <5>projection. ConditionalReachedProjectedPostState(\#(arm)) = ConditionalDecodeState(ConditionalRawPostState(\#(arm)))
                            BY ONLY <5>core, <5>raw, <5>view, SMT DEF ConditionalDecodeState, FrameSourceTyped,
                                FrameDecode, keys, integers, FrameMaterialized, Arithmetic!CopyMaterializedState
                        <5>. QED BY ONLY <5>state, <5>projection, PTL
                    <4>physical. \#(name)Frame <=> ConditionalPhysicalStateAfter = ConditionalRawPostState(\#(arm))
                        BY ONLY <3>frame, SMT DEF ConditionalRawPostState, ConditionalPhysicalIntegerTable
                    <4>rawFunction. ConditionalRawPostState(\#(arm)) =
                            [key \in ConditionalStateKeys |-> ConditionalRawPostState(\#(arm))[key]]
                        BY ONLY SMT DEF ConditionalRawPostState, Arithmetic!CopyMaterializedState
                    <4>observed. (ConditionalPhysicalStateAfter = ConditionalRawPostState(\#(arm))) <=>
                            ConditionalConfiguredMaterializes(ConditionalDecodeState(ConditionalRawPostState(\#(arm))))
                        BY ONLY <4>rawFunction, <4>materialization, CanonicalFrameMatchesTheDecodedSuccessor
                    <4>. QED BY ONLY <4>physical, <4>materialization, <4>observed, SMT
            """# + "\n" : ""
            var precedingGuards: [String] = []
            var priorObservations: [String] = []
            var clauses: [String] = []
            let reachedFacts = integers.enumerated().flatMap { row, capture in
                capture.plan.kinds.indices.flatMap { node -> [String] in
                    let coordinate = "[\(row + 1)][\(node + 1)]"
                    let guardName = "\(table).guards\(coordinate)"
                    let prefix = precedingGuards.isEmpty ? "TRUE" : precedingGuards.joined(separator: " /\\ ")
                    let suffix = "R\(row + 1)N\(node + 1)"
                    func rule(
                        on label: String, shows conclusion: String, literal: Int? = nil,
                        predecessor: (row: Int, root: Int)? = nil, entryRead: String? = nil,
                        addition: (left: Int, right: Int)? = nil
                    ) -> String {
                        let facts = (["ConditionalTypedState"] + priorObservations
                            + ["ConfiguredPhysicalAddRefinesSignedAddition", "SMT"]).joined(separator: ", ")
                        priorObservations.append(label)
                        clauses.append("(\(prefix)) => \(conclusion)")
                        if let literal {
                            let mathematicalLiteral = TLAValue.int(literal).description
                            let term = capture.terms[node]
                            let guardDefinitions = precedingGuards.isEmpty ? "" : ", \(table), \(table)Values"
                            return #"""
                    \#(label). (\#(prefix)) => \#(conclusion)
                        <3>wire. \#(table).terms\#(coordinate) = \#(term)
                            BY ONLY SMT DEF \#(table), \#(table)Values
                        <3>ghost. \#(mathematicalTable).terms\#(coordinate) = \#(mathematicalLiteral)
                            BY ONLY SMT DEF \#(mathematicalTable), \#(mathematicalTable)Values
                        <3>canonical. \#(term) \in ConfiguredValues
                            BY ONLY SMT DEF ConfiguredValues, ConfiguredHigh, ConfiguredLimb
                        <3>value. ConfiguredDecode(\#(term)) = \#(mathematicalLiteral)
                            BY ONLY SMT DEF ConfiguredDecode
                        <3>. QED BY ONLY <3>wire, <3>ghost, <3>canonical, <3>value, SMT DEF \#(name)ReachedTerms\#(guardDefinitions)
                    """#
                        }
                        if let field = entryRead {
                            let guardCondition = precedingGuards.isEmpty ? "" : "(\(prefix)) => "
                            let guardDefinitions = precedingGuards.isEmpty ? "" : ", \(table), \(table)Values"
                            return #"""
                    \#(label). (\#(prefix)) => \#(conclusion)
                        <3>wire. \#(table).terms\#(coordinate) = \#(field)
                            BY ONLY SMT DEF \#(table), \#(table)Values
                        <3>ghost. \#(mathematicalTable).terms\#(coordinate) = ConfiguredDecode(\#(field))
                            BY ONLY SMT DEF \#(mathematicalTable), \#(mathematicalTable)Values
                        <3>canonical. \#(field) \in ConfiguredValues
                            BY ONLY ConditionalTypedState, SMT DEF ConditionalTypedState
                        <3>view. \#(guardCondition)
                                      \#(name)ReachedTerms\#(coordinate) = <<ConfiguredDecode(\#(field))>>
                            BY ONLY SMT DEF \#(name)ReachedTerms\#(guardDefinitions)
                        <3>. QED BY ONLY <3>wire, <3>ghost, <3>canonical, <3>view, SMT
                    """#
                        }
                        if let (left, right) = addition {
                            let leftCoordinate = "[\(row + 1)][\(left)]"
                            let rightCoordinate = "[\(row + 1)][\(right)]"
                            let passes = "(\(prefix)) /\\ \(guardName)"
                            return #"""
                    \#(label). (\#(prefix)) => \#(conclusion)
                        <3>. DEFINE a == \#(table).terms\#(leftCoordinate)
                                    b == \#(table).terms\#(rightCoordinate)
                                    sum == \#(table).terms\#(coordinate)
                                    guard == \#(table).guards\#(coordinate)
                        <3>wire. sum = ConfiguredPhysicalAdd(a, b)
                            BY ONLY SMT DEF sum, a, b, \#(table), \#(table)Values
                        <3>guard. guard = ConfiguredPhysicalCanAdd(a, b)
                            BY ONLY SMT DEF guard, a, b, \#(table), \#(table)Values
                        <3>ghost. \#(mathematicalTable).terms\#(coordinate) = \#(mathematicalTable).terms\#(leftCoordinate) + \#(mathematicalTable).terms\#(rightCoordinate)
                            BY ONLY SMT DEF \#(mathematicalTable), \#(mathematicalTable)Values
                        <3>left. (\#(passes)) =>
                                     /\ a \in ConfiguredValues
                                     /\ ConfiguredDecode(a) = \#(mathematicalTable).terms\#(leftCoordinate)
                            <4>projection. (\#(passes)) => \#(name)ReachedTerms\#(leftCoordinate) = <<ConfiguredDecode(a)>>
                                BY ONLY SMT DEF a, \#(name)ReachedTerms, \#(table), \#(table)Values
                            <4>. QED BY ONLY <2>valueR\#(row + 1)N\#(left), <4>projection, SMT DEF a
                        <3>right. (\#(passes)) =>
                                      /\ b \in ConfiguredValues
                                      /\ ConfiguredDecode(b) = \#(mathematicalTable).terms\#(rightCoordinate)
                            <4>projection. (\#(passes)) => \#(name)ReachedTerms\#(rightCoordinate) = <<ConfiguredDecode(b)>>
                                BY ONLY SMT DEF b, \#(name)ReachedTerms, \#(table), \#(table)Values
                            <4>. QED BY ONLY <2>valueR\#(row + 1)N\#(right), <4>projection, SMT DEF b
                        <3>checked. (\#(passes)) =>
                                        /\ sum \in ConfiguredValues
                                        /\ ConfiguredDecode(sum) = \#(mathematicalTable).terms\#(coordinate)
                            BY ONLY <3>left, <3>right, <3>wire, <3>guard, <3>ghost,
                                ConfiguredPhysicalAddRefinesSignedAddition, SMT DEF guard
                        <3>reached. (\#(passes)) => \#(name)ReachedTerms\#(coordinate) = <<ConfiguredDecode(sum)>>
                            BY ONLY SMT DEF sum, \#(name)ReachedTerms, \#(table), \#(table)Values
                        <3>. QED BY ONLY <3>checked, <3>reached, SMT DEF sum
                    """#
                        }
                        if let predecessor {
                            let prior = "[\(predecessor.row)][\(predecessor.root)]"
                            let fact = "<2>valueR\(predecessor.row)N\(predecessor.root)"
                            let guardCondition = precedingGuards.isEmpty ? "" : "(\(prefix)) => "
                            let guardDefinitions = precedingGuards.isEmpty ? "" : ", \(table), \(table)Values"
                            return #"""
                    \#(label). (\#(prefix)) => \#(conclusion)
                        <3>wireRoute. \#(table).terms\#(coordinate) = \#(table).terms\#(prior)
                            BY ONLY SMT DEF \#(table), \#(table)Values
                        <3>ghostRoute. \#(mathematicalTable).terms\#(coordinate) = \#(mathematicalTable).terms\#(prior)
                            BY ONLY SMT DEF \#(mathematicalTable), \#(mathematicalTable)Values
                        <3>valueRoute. \#(guardCondition)\#(name)ReachedTerms\#(coordinate) =
                                        \#(name)ReachedTerms\#(prior)
                            BY ONLY SMT DEF \#(name)ReachedTerms\#(guardDefinitions)
                        <3>. QED BY ONLY \#(fact), <3>wireRoute, <3>ghostRoute, <3>valueRoute, SMT
                    """#
                        }
                        return #"""
                    \#(label). (\#(prefix)) => \#(conclusion)
                        BY ONLY \#(facts)
                            DEF ConditionalTypedState, \#(table), \#(table)Values, \#(mathematicalTable),
                                \#(mathematicalTable)Values, \#(name)ReachedTerms, ConfiguredValues,
                                ConfiguredHigh, ConfiguredLimb, ConfiguredDecode, ConfiguredSigned
                    """#
                    }
                    var result: [String] = []
                    if capture.additionNodes.contains(node + 1) {
                        let guardLabel = "<2>guard" + suffix
                        let conclusion = "(\(guardName) <=> \(mathematicalTable).guards\(coordinate))"
                        if wide, case .int(let left) = capture.plan.left[node],
                           case .int(let right) = capture.plan.right[node] {
                            let leftCoordinate = "[\(row + 1)][\(left)]"
                            let rightCoordinate = "[\(row + 1)][\(right)]"
                            let leftFact = "<2>valueR\(row + 1)N\(left)"
                            let rightFact = "<2>valueR\(row + 1)N\(right)"
                            let reachedFact = precedingGuards.isEmpty ? "" : "(\(prefix)), "
                            priorObservations.append(guardLabel)
                            clauses.append("(\(prefix)) => \(conclusion)")
                            result.append(#"""
                    \#(guardLabel). (\#(prefix)) => \#(conclusion)
                        <3>. SUFFICES ASSUME \#(prefix)
                                      PROVE \#(guardName) <=> \#(mathematicalTable).guards\#(coordinate)
                            OBVIOUS
                        <3>. DEFINE a == \#(table).terms\#(leftCoordinate)
                                    b == \#(table).terms\#(rightCoordinate)
                                    x == \#(mathematicalTable).terms\#(leftCoordinate)
                                    y == \#(mathematicalTable).terms\#(rightCoordinate)
                        <3>wire. \#(guardName) <=> ConfiguredPhysicalCanAdd(a, b)
                            BY ONLY SMT DEF a, b, \#(table), \#(table)Values
                        <3>ghost. \#(mathematicalTable).guards\#(coordinate) <=> Arithmetic!GeneratedAddDefined(x, y)
                            BY ONLY SMT DEF x, y, \#(mathematicalTable), \#(mathematicalTable)Values,
                                Arithmetic!GeneratedAddDefined, Arithmetic!SmallAddOperands
                        <3>left. \#(name)ReachedTerms\#(leftCoordinate) = <<ConfiguredDecode(a)>>
                            BY ONLY \#(reachedFact)SMT DEF a, \#(name)ReachedTerms, \#(table), \#(table)Values
                        <3>right. \#(name)ReachedTerms\#(rightCoordinate) = <<ConfiguredDecode(b)>>
                            BY ONLY \#(reachedFact)SMT DEF b, \#(name)ReachedTerms, \#(table), \#(table)Values
                        <3>operands. /\ a \in ConfiguredValues /\ b \in ConfiguredValues
                                     /\ ConfiguredDecode(a) = x /\ ConfiguredDecode(b) = y
                            BY ONLY \#(reachedFact)\#(leftFact), \#(rightFact), <3>left, <3>right, SMT DEF a, b, x, y
                        <3>wordGuard. ConfiguredPhysicalCanAdd(a, b) <=> x + y \in ConfiguredSigned
                            BY ONLY <3>operands, ConfiguredPhysicalAddRefinesSignedAddition, SMT
                        <3>decodedDomain. /\ x \in ConditionalIntValues /\ y \in ConditionalIntValues
                            BY ONLY <3>operands, ConditionalCanonicalDecodesIntoAuthoredRange, SMT
                        <3>domain. \A i \in Int : (i \in ConfiguredSigned <=> Arithmetic!InRange(i))
                            BY ONLY SMT DEF ConfiguredSigned, Arithmetic!InRange
                        <3>ints. /\ x \in Int /\ y \in Int /\ x + y \in Int
                                  /\ Arithmetic!InRange(x) /\ Arithmetic!InRange(y)
                            BY ONLY <3>decodedDomain, <3>domain, SMT DEF ConditionalIntValues, ConfiguredSigned
                        <3>integerDomain. Arithmetic!IntegerDomain
                            BY ONLY SMT DEF Arithmetic!IntegerDomain
                        <3>intGuard. Arithmetic!GeneratedAddDefined(x, y) <=> x + y \in ConfiguredSigned
                            BY ONLY <3>ints, <3>domain, <3>integerDomain, Arithmetic!GeneratedAddGuardMatchesSource, SMT
                        <3>. QED BY ONLY <3>wire, <3>ghost, <3>wordGuard, <3>intGuard, PTL
                    """#)
                        } else {
                            result.append(rule(on: guardLabel, shows: conclusion))
                        }
                        precedingGuards.append(guardName)
                    }
                    let pass = capture.additionNodes.contains(node + 1) ? "\(guardName) => " : ""
                    let literal: Int?
                    if capture.plan.kinds[node] == .string("literal"), case .int(let value) = capture.plan.literals[node] {
                        literal = value
                    } else {
                        literal = nil
                    }
                    let predecessor: (row: Int, root: Int)?
                    if case .tuple(let reference) = capture.plan.reads[node], reference.count == 2,
                       reference[0] == .string("capture"), case .int(let earlier) = reference[1],
                       earlier > 0, earlier <= row {
                        predecessor = (earlier, integers[earlier - 1].plan.kinds.count)
                    } else {
                        predecessor = nil
                    }
                    let entryRead: String?
                    if case .tuple(let reference) = capture.plan.reads[node], reference.count == 2,
                       reference[0] == .string("state"), case .string(let field) = reference[1] {
                        entryRead = field
                    } else {
                        entryRead = nil
                    }
                    let addition: (left: Int, right: Int)?
                    if capture.additionNodes.contains(node + 1),
                       case .int(let left) = capture.plan.left[node], case .int(let right) = capture.plan.right[node] {
                        addition = (left, right)
                    } else {
                        addition = nil
                    }
                    result.append(rule(on: "<2>value" + suffix,
                        shows: "(\(pass)\(table).terms\(coordinate) \\in ConfiguredValues /\\ \(name)ReachedTerms\(coordinate) = <<\(mathematicalTable).terms\(coordinate)>>)",
                        literal: literal, predecessor: predecessor, entryRead: entryRead, addition: addition))
                    return result
                }
            }.joined(separator: "\n")
            func guardRows(_ label: String, _ operandTable: String) -> String {
                let checks = integers.enumerated().flatMap { row, capture in
                    capture.additionNodes.map { "\(operandTable).guards[\(row + 1)][\($0)]" }
                }
                let each = checks.isEmpty ? "TRUE" : checks.joined(separator: " /\\ ")
                var lines = ["        <4>\(label)All. Arithmetic!RenderedAssignmentsPass(\(operandTable), \(count)) <=> (\(each))"]
                var premises: [String] = []
                for (offset, capture) in integers.enumerated() {
                    let i = offset + 1
                    let plan = armPlans[offset]
                    let width = capture.plan.kinds.count
                    let column = "\(operandTable).guards[\(i)]"
                    let actual = capture.plan.kinds.indices.map {
                        capture.additionNodes.contains($0 + 1) ? "\(column)[\($0 + 1)]" : "TRUE"
                    }
                    let additions = capture.additionNodes.map { "\(column)[\($0)]" }
                    let rowPass = additions.isEmpty ? "TRUE" : additions.joined(separator: " /\\ ")
                    lines += ["            <5>plan\(i). \(operandTable).plans[\(i)] = \(plan)",
                              "                BY ONLY SMT DEF \(operandTable)",
                              "            <5>count\(i). \(plan).count = \(width)",
                              "                BY ONLY SMT DEF \(plan)",
                              "            <5>row\(i). \(column) = \(tuple(actual))",
                              "                BY ONLY SMT DEF \(operandTable), \(operandTable)Values",
                              "            <5>pass\(i). Arithmetic!EveryRenderedGuardPasses(\(column), \(width)) <=> (\(rowPass))",
                              "                BY ONLY <5>row\(i), SMT DEF Arithmetic!EveryRenderedGuardPasses"]
                    premises += ["<5>plan\(i)", "<5>count\(i)", "<5>pass\(i)"]
                }
                lines.append("            <5>. QED BY ONLY \((premises + ["SMT"]).joined(separator: ", ")) DEF Arithmetic!RenderedAssignmentsPass")
                return lines.joined(separator: "\n")
            }
            let guardProjection = wide ? #"""
                <3>ghostPass. \#(name)Pass <=> Arithmetic!RenderedAssignmentsPass(\#(mathematicalTable), \#(count))
            \#(guardRows("wire", table))
            \#(guardRows("math", mathematicalTable))
                    <4>. QED BY ONLY <3>guards, <1>wireArm\#(arm), <4>wireAll, <4>mathAll, PTL
            """# + "\n" : ""
            let frameFacts = wide ? "<3>decodedFrame, <3>ghostPass, " : ""
            let steps = #"""
            <2>arm\#(arm). CASE ConditionalSelectedArm = \#(arm)
                <3>selected. ConditionalPhysicalStep <=> \#(name)Body
                    BY ONLY <2>arm\#(arm), <2>select, \#(prefixFacts)SMT DEF ConditionalPhysicalStep, \#(actionName), \#(name)Body\#(prefixTable)
                <3>body. \#(name)Body <=> \#(name)Pass /\ \#(name)Frame
                    BY ONLY \#(prefixFacts)SMT DEF \#(name)Body, \#(name)Pass, \#(name)Frame\#(prefixTable)
                <3>guards. \#(name)Pass <=> Arithmetic!RenderedAssignmentsPass(\#(table), \#(count))
                    <4>column. \#(table).guards = \#(name)Guards
                        BY ONLY SMT DEF \#(table), \#(table)Values, \#(name)Guards
                    <4>widths. \A row \in 1..\#(count) : \#(table).plans[row].count = \#(name)Widths[row]
                        <5>. DEFINE physicalPlans == \#(physicalPlans)
                                    physicalCounts == \#(physicalCounts)
                        <5>plans. \#(table).plans = physicalPlans
                            BY ONLY SMT DEF \#(table), physicalPlans
                        <5>counts. physicalCounts = \#(name)Widths
                            BY ONLY SMT DEF \#(countDefinitions)
                        <5>index. \A row \in 1..\#(count) : physicalPlans[row].count = physicalCounts[row]
                            BY ONLY SMT DEF physicalPlans, physicalCounts
                        <5>. QED BY ONLY <5>plans, <5>counts, <5>index, SMT
                    <4>checked. \#(name)Pass <=>
                        \A row \in 1..\#(count) : \A node \in 1..\#(name)Widths[row] : \#(name)Guards[row][node]
                        BY ONLY SMT DEF \#(name)Pass, \#(name)Widths, \#(name)Guards
                    <4>. QED BY ONLY <4>column, <4>widths, <4>checked, SMT
                        DEF Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses
                <3>frame. \#(name)Frame <=>
                    \#(after) = Arithmetic!CopyMaterializedState(ConditionalStateKeys, \#(before),
                        ConditionalEvaluationValues(ConditionalSourceRows[\#(arm)].evaluation, \#(table).roots),
                        ConditionalPhysicalRoutes(\#(arm)))
                    <4>captures. \#(name)Captures =
                        ConditionalEvaluationValues(ConditionalSourceRows[\#(arm)].evaluation, \#(table).roots)
                        <5>. DEFINE integerRoots == \#(integerTuple)
                                    evaluation == ConditionalSourceRows[\#(arm)].evaluation
                        <5>roots. integerRoots = \#(table).roots
                            BY ONLY SMT DEF integerRoots, \#(table), \#(table)Values
                        <5>domain. DOMAIN \#(name)Captures = DOMAIN evaluation
                            BY ONLY SMT DEF \#(name)Captures, evaluation, ConditionalSourceRows
                        <5>values. \A i \in DOMAIN evaluation :
                            \#(name)Captures[i] =
                                IF evaluation[i].kind = "integer" THEN integerRoots[evaluation[i].slot]
                                ELSE evaluation[i].value
                            BY ONLY SMT DEF \#(name)Captures, evaluation, ConditionalSourceRows, integerRoots
                        <5>. QED BY ONLY <5>roots, <5>domain, <5>values, SMT DEF ConditionalEvaluationValues
                    <4>physical. \#(name)Frame <=>
                        \#(after) = Arithmetic!CopyMaterializedState(ConditionalStateKeys, \#(before),
                            \#(name)Captures, ConditionalPhysicalRoutes(\#(arm)))
                        BY ONLY SMT DEF \#(name)Frame, \#(name)Captures, ConditionalStateKeys, \#(before),
                            \#(after), ConditionalPhysicalRoutes, ConditionalPhysicalRouteTable,
                            Arithmetic!CopyMaterializedState, Arithmetic!CopyReferenceValue
                    <4>. QED BY ONLY <4>captures, <4>physical, SMT
            \#(canonicalFrame)\#(guardProjection)    <3>. QED BY ONLY <2>arm\#(arm), <3>selected, <3>body, <3>guards, <3>frame, \#(frameFacts)SMT
                    DEF ConditionalTableStep, ConditionalIntegerTable
            """#
            let observations = wide && !clauses.isEmpty ? #"""
            <1>wireArm\#(arm). \#(clauses.map { "/\\ (" + $0 + ")" }.joined(separator: "\n             "))
            \#(reachedFacts)
            <2>. QED BY ONLY \#(priorObservations.joined(separator: ", "))
            """# + "\n" : ""
            return (definitions + (wide ? "\n" + reachedTerms : ""), steps, observations)
        }
        let reachedPostState = wide ? #"""
        LOCAL ConditionalReachedIntegerTerms(arm) ==
            IF arm = 1 THEN \#(tables[0])PhysicalReachedTerms ELSE \#(tables[1])PhysicalReachedTerms
        LOCAL ConditionalReachedProjectedPostState(arm) ==
            LET raw == ConditionalPhysicalIntegerTable(arm)
                reached == ConditionalReachedIntegerTerms(arm)
                roots == [i \in DOMAIN raw.roots |-> reached[i][raw.plans[i].count][1]]
            IN Arithmetic!CopyMaterializedState(ConditionalStateKeys, ConditionalStateBefore,
                 ConditionalEvaluationValues(ConditionalSourceRows[arm].evaluation, roots), ConditionalPhysicalRoutes(arm))
        """# + "\n" : ""
        return (arms.map(\.definitions).joined(separator: "\n") + "\n" + reachedPostState,
                arms.map(\.steps).joined(separator: "\n    "),
                arms.map(\.observations).joined(separator: "\n"))
    }

    /// Rebuild the total mathematical proof table from checked emitted syntax.
    /// This table is a ghost extension. It does not record physical evaluation.
    private static func mathematicalCaptures(
        _ captures: [OrderedRHSPhysicalAction.Capture], wire: ConfiguredInt64,
        integerFields: [CompiledVariableLayout]
    ) throws -> [OrderedRHSPhysicalAction.Capture] {
        let entryValues = Dictionary(uniqueKeysWithValues: integerFields.map {
            ($0.formalName, "ConfiguredDecode(\($0.formalName))")
        })
        func interpret(_ physical: String) throws -> String {
            let term = try wire.checkingView(physical)
            guard let spans = StraightLineRenderedActionCheck.tokenSpans(term) else {
                throw InitialFailureEvidenceError.unsupportedGeneratedOutput
            }
            let source = term as NSString
            let projected = NSMutableString(string: term)
            for span in spans.reversed() {
                if let value = entryValues[source.substring(with: span)] {
                    projected.replaceCharacters(in: span, with: value)
                }
            }
            return projected as String
        }
        return try captures.map { capture in
            .init(binding: capture.binding, rhs: try interpret(capture.rhs), plan: capture.plan,
                  terms: try capture.terms.map(interpret), starts: capture.starts,
                  guards: try capture.guards.map(interpret), additionNodes: capture.additionNodes)
        }
    }

    private static func conditionalRawTable(_ name: String, _ captures: [OrderedRHSPhysicalAction.Capture], _ plans: [String],
                                            declaringPlans: Bool = true) -> String {
        func tuple(_ values: [String]) -> String { "<<\(values.joined(separator: ", "))>>" }
        let definitions = declaringPlans ? zip(plans, captures).map { "LOCAL \($0) == \($1.plan.integerRecord)" } : []
        let starts = TLAValue.tuple(captures.map { .tuple($0.starts.map(TLAValue.int)) })
        let scoped = captures.map { "(LET \($0.binding) == \($0.rhs) IN " }.joined()
        let terms = tuple(captures.map { tuple($0.terms) })
        let guards = tuple(captures.map { tuple($0.guards) })
        let roots = tuple(captures.map(\.binding))
        let closing = String(repeating: ")", count: captures.count)
        let values = name + "Values"
        return definitions.joined(separator: "\n") + "\n"
            + "LOCAL \(values) == \(scoped)[terms |-> \(terms), guards |-> \(guards), roots |-> \(roots)]\(closing)\n"
            + "\(name) == [plans |-> \(tuple(plans)), starts |-> \(starts), terms |-> \(values).terms, "
            + "guards |-> \(values).guards, roots |-> \(values).roots]"
    }

    static func conditionalSharedSelectorProof(_ input: ConditionalHistoryInput)
        throws -> (definitions: String, runSteps: String, decisionSteps: String) {
        let configured = input.configuredIntegers != nil
        let physicalTable = configured ? "ConditionalSharedTableWire" : "ConditionalSharedTable"
        let wireFact = configured ? "<1>sharedWirePasses, " : ""
        let definitions = #"""
        ConditionalSharedRun ==
            CHOOSE h : /\ Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, ConditionalSharedRows, h)
                       /\ Arithmetic!AssignmentListHistory(TRUE, ConditionalBefore, ConditionalSharedRows, h)
                       /\ \A i \in 0..ConditionalSharedCount :
                             Arithmetic!AssignmentPrefixMeaning(ConditionalBefore, ConditionalSharedRows, h, i)
        ConditionalSharedTerminal == ConditionalSharedRun[ConditionalSharedCount]
        ConditionalRoutedComparison == \#(input.routedSelector)
        ConditionalArmAt(comparison, before, completed) ==
            LET operand(i) == Arithmetic!CopyReferenceValue(before, completed, comparison[i])
            IN IF operand(2) < operand(3) THEN 1 ELSE 2
        ConditionalSourceDecision ==
            IF ConditionalSharedTerminal.failure # <<>> THEN <<>>
            ELSE <<ConditionalArmAt(ConditionalSourceComparison, ConditionalSharedTerminal.bindings, <<>>)>>
        ConditionalPhysicalDecision ==
            IF Arithmetic!RenderedAssignmentsPass(\#(physicalTable), ConditionalSharedCount)
            THEN <<IF \#(input.physical.sharedScope(input.physical.predicate)) THEN 1 ELSE 2>>
            ELSE <<>>
        ConditionalNativeDecision ==
            IF ConditionalNativeSharedResult.failure # <<>> THEN <<>>
            ELSE <<ConditionalArmAt(ConditionalNativeComparison, ConditionalBefore, ConditionalNativeSharedResult.completed)>>
        """#
        let runSteps = #"""
        <1>sharedRun. /\ Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, ConditionalSharedRows, ConditionalSharedRun)
                      /\ Arithmetic!AssignmentListHistory(TRUE, ConditionalBefore, ConditionalSharedRows, ConditionalSharedRun)
                      /\ \A i \in 0..ConditionalSharedCount :
                            Arithmetic!AssignmentPrefixMeaning(ConditionalBefore, ConditionalSharedRows, ConditionalSharedRun, i)
            BY ONLY <1>integerEntry, <1>sharedRows, Arithmetic!CertifiedOrderedAssignmentListConstructsCompleteActionOutcome,
                SMT DEF ConditionalSharedRun
        <1>sharedReached. Arithmetic!RenderedAssignmentHistoryAt(ConditionalSharedRows, ConditionalBefore,
                              ConditionalSharedTable, ConditionalSharedRun, ConditionalSharedCount)
            BY ONLY <1>sharedRows, <1>sharedRun, <1>integerEntry, <1>sharedInventory,
                Arithmetic!PhysicalGuardedAssignmentTablesDetermineTheCompleteOutcome, SMT
        <1>sharedPasses. Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount) <=>
                             ConditionalSharedTerminal.failure = <<>>
            <2>bad. ~Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount) =>
                         \E i \in 1..ConditionalSharedCount : \E j \in 1..ConditionalSharedTable.plans[i].count :
                             Arithmetic!RenderedAssignmentFailsAt(ConditionalSharedTable, ConditionalSharedCount, i, j)
                BY ONLY <1>sharedRows, <1>sharedInventory, Arithmetic!WholeGuardTableHasAnExactFirstFailureSite, SMT
            <2>. QED BY ONLY <2>bad, <1>sharedReached, SMT
                DEF ConditionalSharedTerminal, Arithmetic!RenderedAssignmentHistoryAt, Arithmetic!RenderedAssignmentFailure
        """#
        let actualPredicate = input.physical.sharedScope(input.physical.predicate)
        let authoredPredicate = "ConditionalArmAt(ConditionalRoutedComparison, ConditionalBefore, raw.roots) = 1"
        let physicalSelection: String
        if let shared = input.shared, configured {
            guard case .tuple(let references) = input.routedSelector, references.count == 3 else {
                throw InitialFailureEvidenceError.unsupportedGeneratedOutput
            }
            let operandFacts = try references.dropFirst().enumerated().map { index, reference in
                guard case .tuple(let route) = reference, route.count == 2 else {
                    throw InitialFailureEvidenceError.unsupportedGeneratedOutput
                }
                let label = "operand\(index + 1)"
                let value = "Arithmetic!CopyReferenceValue(ConditionalBefore, raw.roots, \(reference))"
                let claim: String
                let proof: String
                if route[0] == .string("capture"), case .int(let slot) = route[1],
                   shared.captures.indices.contains(slot - 1) {
                    let capture = shared.captures[slot - 1]
                    let node = capture.terms.count
                    let word = input.physical.sharedScope(capture.binding)
                    claim = #"""
                    /\ \#(word) \in ConfiguredValues
                    /\ ConfiguredDecode(\#(word)) = \#(value)
                    """#
                    proof = #"""
                        <4>guards. \A j \in 1..\#(node) : ConditionalFirstIntegerTableWire.guards[\#(slot)][j]
                            BY ONLY <3>passes, <1>sharedRows, <1>sharedWirePrefix, SMT
                                DEF Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses,
                                    Arithmetic!RenderedAssignmentTablesAgreeOnPrefix, ConditionalSharedCount,
                                    ConditionalSharedTableWire, ConditionalSharedTableWireValues, ConditionalSharedTablePlan\#(slot)
                        <4>word. \#(word) = ConditionalFirstIntegerTableWire.terms[\#(slot)][\#(node)]
                            BY ONLY SMT DEF ConditionalFirstIntegerTableWire, ConditionalFirstIntegerTableWireValues
                        <4>root. \#(value) = ConditionalFirstIntegerTable.terms[\#(slot)][\#(node)]
                            BY ONLY <1>sharedRows, <1>sharedTablePrefix, SMT
                                DEF raw, Arithmetic!CopyReferenceValue, Arithmetic!RenderedAssignmentTablesAgreeOnPrefix,
                                    ConditionalFirstIntegerTable, ConditionalFirstIntegerTableValues
                        <4>. QED BY ONLY <4>guards, <4>word, <4>root, <1>wireArm1, <3>passes, <1>sharedRows, <1>sharedWirePrefix, SMT
                            DEF Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses,
                                Arithmetic!RenderedAssignmentTablesAgreeOnPrefix, ConditionalSharedCount, ConditionalSharedTableWire,
                                ConditionalFirstIntegerTableWire, ConditionalFirstIntegerTableWireValues,
                                ConditionalFirstIntegerTablePhysicalReachedTerms
                    """#
                } else if route[0] == .string("state"), case .string(let key) = route[1],
                          let field = input.integers.first(where: { $0.declaration.name.utf8.elementsEqual(key.utf8) }) {
                    claim = #"""
                    /\ \#(field.formalName) \in ConfiguredValues
                    /\ ConfiguredDecode(\#(field.formalName)) = \#(value)
                    """#
                    proof = #"""
                        BY ONLY ConditionalTypedState, SMT DEF ConditionalTypedState, ConditionalBefore,
                            ConditionalLayoutIntKeys, Arithmetic!CopyReferenceValue
                    """#
                } else { throw InitialFailureEvidenceError.unsupportedGeneratedOutput }
                return "<3>\(label). \(claim)\n\(proof)"
            }
            physicalSelection = #"""
            <2>physical. ASSUME t.failure = <<>>
                         PROVE (\#(actualPredicate)) <=> \#(authoredPredicate)
                <3>passes. Arithmetic!RenderedAssignmentsPass(ConditionalSharedTableWire, k)
                    BY ONLY <1>sharedPasses, <1>sharedWirePasses, (t.failure = <<>>), SMT DEF k, t
                \#(operandFacts.joined(separator: "\n"))
                <3>. QED BY ONLY <3>operand1, <3>operand2, ConfiguredPhysicalLessReadsDecodedValues, SMT
                    DEF ConditionalArmAt, ConditionalRoutedComparison
            """#
        } else {
            physicalSelection = #"""
            <2>physical. (\#(actualPredicate)) <=> \#(authoredPredicate)
                BY ONLY SMT DEF raw, ConditionalSharedTable, ConditionalSharedTableValues, ConditionalArmAt,
                    ConditionalRoutedComparison, ConditionalBefore, ConditionalLayoutIntKeys, Arithmetic!CopyReferenceValue
            """#
        }
        let decisionSteps = #"""
        <1>sharedDecision. /\ ConditionalNativeDecision = ConditionalSourceDecision
                           /\ ConditionalPhysicalDecision = ConditionalSourceDecision
            <2>. DEFINE k == ConditionalSharedCount
                        rows == ConditionalSharedRows
                        raw == ConditionalSharedTable
                        t == ConditionalSharedTerminal
                        key(i) == ConditionalSourceComparison[i][2]
                        ref(i) == ConditionalRoutedComparison[i]
                        writer(i) == IF ref(i)[1] = "capture" THEN ref(i)[2] ELSE 0
            <2>cases. t.failure = <<>> =>
                /\ Len(t.completed) = k
                /\ t.bindings = Arithmetic!CompletedAssignmentBindings(ConditionalBefore, rows, t.completed)
                /\ t.completed = Arithmetic!HistoryPrefix(raw.roots, k)
                BY ONLY <1>sharedRows, <1>sharedRun, <1>sharedReached, <1>sharedPasses, SMT
                    DEF k, rows, raw, t, ConditionalSharedTerminal, Arithmetic!AssignmentPrefixMeaning,
                        Arithmetic!RenderedAssignmentHistoryAt
            <2>routes. \A i \in 2..3 :
                /\ key(i) \in ConditionalIntKeys
                /\ Arithmetic!DirectCopyRoutes(ConditionalIntKeys, rows)[k][key(i)] = ref(i)
                /\ (ref(i)[1] = "capture" => ref(i)[2] \in 1..k)
                <3>. TAKE i \in 2..3
                <3>keys. key(i) \in ConditionalIntKeys
                    BY ONLY (i \in 2..3), <1>integerKeys, SMT
                        DEF key, ConditionalSourceComparison, ConditionalLayoutIntKeys
                <3>last. Arithmetic!LastDirectCopy(rows, k, key(i), writer(i))
                    BY ONLY (i \in 2..3), <1>sharedTargets, <1>sharedRows, SMT DEF rows, k, key, ref, writer,
                        Arithmetic!LastDirectCopy, ConditionalSharedCount, ConditionalSourceComparison,
                        ConditionalRoutedComparison, ConditionalSharedIntegerSourceTargets
                <3>choice. Arithmetic!LastDirectCopy(rows, k, key(i), Arithmetic!DirectCopyWriter(rows, k, key(i)))
                    BY ONLY <3>last, SMT DEF Arithmetic!DirectCopyWriter, Arithmetic!LastDirectCopy
                <3>equal. Arithmetic!DirectCopyWriter(rows, k, key(i)) = writer(i)
                    BY ONLY <3>choice, <3>last, <1>sharedRows, Arithmetic!TwoLastDirectCopiesHaveTheSamePosition,
                        SMT DEF k
                <3>. QED BY ONLY <1>sharedRows, (i \in 2..3), <3>keys, <3>equal, <3>last, SMT
                    DEF k, rows, writer, key, ref, ConditionalSourceComparison, ConditionalRoutedComparison,
                        Arithmetic!DirectCopyRoutes, Arithmetic!DirectCopyReference, Arithmetic!LastDirectCopy
            <2>operands. t.failure = <<>> => \A i \in 2..3 :
                /\ t.bindings[key(i)] = Arithmetic!CopyReferenceValue(ConditionalBefore, t.completed, ref(i))
                /\ t.bindings[key(i)] = Arithmetic!CopyReferenceValue(ConditionalBefore, raw.roots, ref(i))
                BY ONLY <2>routes, <2>cases, <1>integerKeys, SMT DEF t, k, rows, raw,
                    Arithmetic!CompletedAssignmentBindings, Arithmetic!CopyMaterializedState,
                    Arithmetic!CopyReferenceValue, Arithmetic!HistoryPrefix
            \#(physicalSelection)
            <2>. QED BY ONLY <2>cases, <1>sharedPasses, \#(wireFact)<2>operands, <2>physical, <1>sharedNativeReplay, SMT
                DEF k, rows, raw, t, key, ref, ConditionalSourceDecision, ConditionalNativeDecision,
                    ConditionalPhysicalDecision, ConditionalArmAt, ConditionalRoutedComparison,
                    ConditionalNativeComparison, ConditionalSourceComparison, Arithmetic!NativeAssignmentPrefix,
                    Arithmetic!CopyReferenceValue
        """#
        return (definitions, runSteps, decisionSteps)
    }

    static func conditionalSharedInventory(_ input: ConditionalHistoryInput, nativePlanNames: [String]) throws
        -> (definitions: String, renderedSteps: String, nativeSteps: String) {
        guard let shared = input.shared, let first = input.arms.first else {
            throw InitialFailureEvidenceError.unsupportedGeneratedOutput
        }

        let sharedTable = "ConditionalSharedTable"
        let joinedTable = "ConditionalFirstIntegerTable"
        let sharedPlans = shared.captures.indices.map { "\(sharedTable)Plan\($0 + 1)" }
        let joinedPlans = first.integerCaptures.indices.map { "\(joinedTable)Plan\($0 + 1)" }
        let planDefinitions = (sharedPlans + joinedPlans).joined(separator: ", ")
        let source = "ConditionalSharedIntegerSource"
        let joinedSource = integerSourcePrefixes[0]
        let sharedSlots = shared.captures.indices.map { String($0 + 1) }.joined(separator: ", ")
        let planColumns = ["NodeCounts", "NodeKinds", "InventoryLiterals", "NodeReadKeys", "NodeLeft", "NodeRight"]
        let columnProofs = planColumns.map { column in
            let columns = [source + column, joinedSource + column]
            let definitions = column == "InventoryLiterals" ? columns + [source + "NodeLiterals", joinedSource + "NodeLiterals"] : columns
            return #"""
            <3>same\#(column). \A i \in {\#(sharedSlots)} : \#(source)\#(column)[i] = \#(joinedSource)\#(column)[i]
                BY ONLY SMT DEF \#(definitions.joined(separator: ", "))
            """#
        }.joined(separator: "\n")
        let columnFacts = planColumns.map { "<3>same" + $0 }.joined(separator: ", ")
        let sourceCount = shared.captures.count
        let mathematical = try input.configuredIntegers.map {
            try mathematicalCaptures(shared.captures, wire: $0, integerFields: input.integers)
        }
        let wires = mathematical == nil ? "" : "\n" + conditionalRawTable(
            sharedTable + "Wire", shared.captures, sharedPlans, declaringPlans: false)
        let definitions = #"""
        ConditionalSharedRows == ConditionalSharedIntegerSourceRows
        ConditionalSharedCount == \#(sourceCount)
        ConditionalSharedPhysicalCount == \#(shared.origins.count)
        ConditionalSharedEvaluation == \#(shared.evaluation)
        ConditionalSharedIntegerPositions == \#(TLAValue.tuple(shared.integerPositions.map { .int($0 + 1) }))
        \#(conditionalRawTable(sharedTable, mathematical ?? shared.captures, sharedPlans))\#(wires)
        """#
        let projectedColumns = ["plans", "starts", "terms", "guards", "roots"].map { column in
            let definitions: String = switch column {
            case "plans": planDefinitions
            case "starts": ""
            default: "\(sharedTable)Values, \(joinedTable)Values"
            }
            let additional = definitions.isEmpty ? "" : ", " + definitions
            return #"""
            <2>\#(column). \A i \in DOMAIN ConditionalSharedRows :
                ConditionalSharedTable.\#(column)[i] = ConditionalIntegerTable(1).\#(column)[i]
                BY ONLY <1>sharedRows, IsaM("simp"), SMT
                    DEF ConditionalIntegerTable, ConditionalSharedTable, ConditionalFirstIntegerTable\#(additional)
            """#
        }.joined(separator: "\n")

        let wirePrefix = mathematical == nil ? "" : #"""
        <1>sharedWirePrefix. Arithmetic!RenderedAssignmentTablesAgreeOnPrefix(
                ConditionalSharedRows, ConditionalFirstIntegerTableWire, ConditionalSharedTableWire)
            <2>routes. \A i \in DOMAIN ConditionalSharedRows :
                /\ ConditionalSharedTableWire.plans[i] = ConditionalFirstIntegerTableWire.plans[i]
                /\ ConditionalSharedTableWire.starts[i] = ConditionalFirstIntegerTableWire.starts[i]
                BY ONLY <1>sharedRows, SMT DEF ConditionalSharedTableWire, ConditionalFirstIntegerTableWire,
                    \#(planDefinitions)
            <2>values. \A i \in DOMAIN ConditionalSharedRows :
                /\ ConditionalSharedTableWire.terms[i] = ConditionalFirstIntegerTableWire.terms[i]
                /\ ConditionalSharedTableWire.guards[i] = ConditionalFirstIntegerTableWire.guards[i]
                /\ ConditionalSharedTableWire.roots[i] = ConditionalFirstIntegerTableWire.roots[i]
                BY ONLY <1>sharedRows, SMT DEF ConditionalSharedTableWire, ConditionalFirstIntegerTableWire,
                    ConditionalSharedTableWireValues, ConditionalFirstIntegerTableWireValues
            <2>. QED BY ONLY <2>routes, <2>values DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix
        """# + "\n"
        let guardColumns = input.arms.enumerated().map { offset, path in
            let arm = offset + 1
            let table = offset == 0 ? "ConditionalFirstIntegerTable" : "ConditionalSecondIntegerTable"
            let plans = sharedPlans + path.integerCaptures.indices.prefix(sourceCount).map { "\(table)Plan\($0 + 1)" }
            return #"""
            <2>arm\#(arm). CASE arm = \#(arm)
                BY ONLY <2>arm\#(arm), <1>sharedRows, (slot \in 1..ConditionalSharedCount), SMT
                    DEF ConditionalIntegerTable, ConditionalSharedCount, ConditionalSharedTable,
                        ConditionalSharedTableValues, \#(table), \#(table)Values\#(plans.map { ", " + $0 }.joined())
            """#
        }.joined(separator: "\n")
        let wirePass = mathematical == nil ? "" : #"""
        <1>sharedWirePasses. Arithmetic!RenderedAssignmentsPass(ConditionalSharedTableWire, ConditionalSharedCount) <=>
                             Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
            BY ONLY <1>sharedRows, <1>sharedWirePrefix, <1>sharedTablePrefix, <1>wireArm1, SMT
                DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix, Arithmetic!RenderedAssignmentsPass,
                    Arithmetic!EveryRenderedGuardPasses, ConditionalSharedCount, ConditionalIntegerTable,
                    ConditionalSharedTableWire, ConditionalSharedTable, ConditionalFirstIntegerTableWire,
                    ConditionalFirstIntegerTable, \#(planDefinitions)
        """# + "\n"
        let renderedSteps = #"""
        <1>sharedRows. /\ Arithmetic!SupportedAssignmentList(ConditionalSharedRows)
                       /\ ConditionalSharedCount \in Nat
                       /\ Len(ConditionalSharedRows) = ConditionalSharedCount
                       /\ DOMAIN ConditionalSharedRows = 1..ConditionalSharedCount
                       /\ DOMAIN ConditionalSharedTable.plans = DOMAIN ConditionalSharedRows
            <2>source. /\ Arithmetic!SupportedAssignmentList(ConditionalSharedRows)
                       /\ DOMAIN ConditionalSharedRows = 1..ConditionalSharedCount
                BY ONLY \#(source)AssignmentsAreSupported, \#(source)RowsProjectEmittedColumns,
                    SMT DEF ConditionalSharedRows, ConditionalSharedCount, \#(source)NodeCounts
            <2>length. /\ Len(ConditionalSharedRows) = ConditionalSharedCount /\ ConditionalSharedCount \in Nat
                BY ONLY \#(source)AssignmentsAreSupported, SMT DEF ConditionalSharedRows, ConditionalSharedCount
            <2>plans. DOMAIN ConditionalSharedTable.plans = 1..ConditionalSharedCount
                BY ONLY SMT DEF ConditionalSharedTable, ConditionalSharedCount
            <2>. QED BY ONLY <2>source, <2>length, <2>plans
        <1>sharedMixedOrder.
            /\ Arithmetic!MixedAssignmentOrder(ConditionalSharedEvaluation, ConditionalSharedIntegerPositions)
            /\ DOMAIN ConditionalSharedIntegerPositions = DOMAIN ConditionalSharedRows
            /\ DOMAIN ConditionalSharedOrigins = DOMAIN ConditionalSharedEvaluation
            BY ONLY <1>sharedRows, IsaM("auto"), SMT DEF Arithmetic!MixedAssignmentOrder,
                ConditionalSharedEvaluation, ConditionalSharedIntegerPositions, ConditionalSharedOrigins, ConditionalSharedCount
        <1>sharedTargets. \A i \in DOMAIN ConditionalSharedRows :
            ConditionalSharedRows[i].target = ConditionalSharedIntegerSourceTargets[i]
            BY ONLY \#(source)RowsProjectInventoryPlans, SMT DEF ConditionalSharedRows
        <1>sharedPrefix. Arithmetic!AssignmentRhsRowsArePrefix(ConditionalIntegerRows(1), ConditionalSharedRows)
            <2>lengths. /\ Len(ConditionalIntegerRows(1)) \in Nat
                        /\ DOMAIN ConditionalIntegerRows(1) = 1..Len(ConditionalIntegerRows(1))
                        /\ ConditionalSharedCount \in 0..Len(ConditionalIntegerRows(1))
                BY ONLY <1>shape, <1>integerRows, SMT DEF ConditionalArms, ConditionalSharedCount,
                    Arithmetic!SupportedAssignmentList
            <2>projections. \A i \in DOMAIN ConditionalSharedRows :
                /\ Arithmetic!AssignmentRhsPlan(ConditionalSharedRows[i]) = \#(source)InventoryPlan(i)
                /\ Arithmetic!AssignmentRhsPlan(ConditionalIntegerRows(1)[i]) = \#(joinedSource)InventoryPlan(i)
                /\ ConditionalIntegerRows(1)[i].target = \#(joinedSource)Targets[i]
                BY ONLY <1>sharedRows, <2>lengths, \#(source)RowsProjectInventoryPlans,
                    \#(joinedSource)RowsProjectInventoryPlans, SMT DEF ConditionalSharedRows, ConditionalIntegerRows
            <2>targets. \A i \in DOMAIN ConditionalSharedRows :
                ConditionalSharedIntegerSourceTargets[i] = \#(joinedSource)Targets[i]
                <3>slots. DOMAIN ConditionalSharedRows = {\#(sharedSlots)}
                    BY ONLY <1>sharedRows, SMT DEF ConditionalSharedCount
                <3>same. \A i \in {\#(sharedSlots)} : ConditionalSharedIntegerSourceTargets[i] = \#(joinedSource)Targets[i]
                    BY ONLY IsaM("auto"), SMT DEF ConditionalSharedIntegerSourceTargets, \#(joinedSource)Targets
                <3>. QED BY ONLY <3>slots, <3>same, SMT
            <2>plans. \A i \in DOMAIN ConditionalSharedRows :
                \#(source)InventoryPlan(i) = \#(joinedSource)InventoryPlan(i)
                \#(columnProofs)
                <3>. QED BY ONLY <1>sharedRows, \#(columnFacts), SMT
                    DEF ConditionalSharedCount, \#(source)InventoryPlan, \#(joinedSource)InventoryPlan
            <2>. QED BY ONLY <1>sharedRows, <1>sharedTargets, <2>lengths, <2>projections, <2>targets, <2>plans,
                SMT DEF Arithmetic!AssignmentRhsRowsArePrefix
        <1>sharedTablePrefix. Arithmetic!RenderedAssignmentTablesAgreeOnPrefix(
                ConditionalSharedRows, ConditionalIntegerTable(1), ConditionalSharedTable)
        \#(projectedColumns)
            <2>. QED BY ONLY <2>plans, <2>starts, <2>terms, <2>guards, <2>roots
                DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix
        \#(wirePrefix)\#(wirePass)<1>sharedInventory. Arithmetic!RenderedAssignmentInventory(ConditionalSharedRows, ConditionalBefore, ConditionalSharedTable)
            <2>joined. Arithmetic!RenderedAssignmentInventory(ConditionalIntegerRows(1), ConditionalBefore, ConditionalIntegerTable(1))
                BY ONLY <1>shape, <1>integerInventory, SMT DEF ConditionalArms
            <2>. QED BY ONLY <1>sharedPrefix, <1>sharedTablePrefix, <2>joined,
                Arithmetic!RenderedAssignmentInventoryRestrictsToPrefix
        <1>sharedGuardColumns. \A arm \in ConditionalArms : \A slot \in 1..ConditionalSharedCount :
            /\ ConditionalIntegerTable(arm).plans[slot].count = ConditionalSharedTable.plans[slot].count
            /\ ConditionalIntegerTable(arm).guards[slot] = ConditionalSharedTable.guards[slot]
            <2>. TAKE arm \in ConditionalArms, slot \in 1..ConditionalSharedCount
            \#(guardColumns)
            <2>. QED BY ONLY <1>shape, (arm \in ConditionalArms), <2>arm1, <2>arm2, SMT
        """#
        let nativeSteps = #"""
        <1>sharedNativeInventory. \A i \in 1..Len(ConditionalSharedRows) :
            Arithmetic!PhysicalAssignmentReadsMatchRoutes(ConditionalSharedRows, i, ConditionalNativeSharedPlan.captures[i])
            <2>joined. \A i \in DOMAIN ConditionalIntegerRows(1) : Arithmetic!PhysicalAssignmentReadsMatchRoutes(
                ConditionalIntegerRows(1), i, ConditionalNativeRows[1].captures[i])
                BY ONLY <1>shape, <1>nativePlans, <1>integerInventory, SMT
                    DEF ConditionalArms, Arithmetic!RenderedAssignmentInventory
            <2>captures. \A i \in DOMAIN ConditionalSharedRows :
                ConditionalNativeSharedPlan.captures[i] = ConditionalNativeRows[1].captures[i]
                BY ONLY <1>sharedRows, IsaM("simp"), SMT DEF ConditionalNativeSharedPlan,
                    ConditionalNativeRows\#(nativePlanNames.map { ", " + $0 }.joined())
            <2>. QED BY ONLY <2>joined, <2>captures, <1>sharedPrefix, <1>sharedRows, Arithmetic!PhysicalAssignmentReadsRestrictToPrefix
        """#
        return (definitions, renderedSteps, nativeSteps)
    }


    private static func conditionalIntegerHistoryProof(
        _ input: ConditionalHistoryInput, tables: [String], planNames: [[String]], entryIntegerTypes: String
    ) throws -> (rowDefinitions: String, definitions: String, beforeSelection: String, steps: String) {
        let keys = input.source.fields.sorted()
        let keyCases = keys.map { "key = \($0)" }.joined(separator: #" \/ "#)
        let keyFacts = keys.indices.map { "<6>key\($0 + 1)" }.joined(separator: ", ")
        let commitLayoutProof = try input.arms.enumerated().map { index, descriptor in
            guard case .tuple(let targets) = descriptor.targets,
                  case .function(let writers) = descriptor.finalWriters,
                  case .function(let routes) = descriptor.finalRoutes else {
                throw InitialFailureEvidenceError.unsupportedGeneratedOutput
            }
            let arm = index + 1
            let count = targets.count
            let writes = try keys.enumerated().map { offset, key in
                guard let writer = writers[key], let route = routes[key] else {
                    throw InitialFailureEvidenceError.unsupportedGeneratedOutput
                }
                let slot = offset + 1
                return #"""
                    <6>key\#(slot). CASE key = \#(key)
                        <7>writer. row.finalWriters[key] = \#(writer)
                            BY ONLY <3>arm\#(arm), <6>key\#(slot), IsaM("auto"), SMT DEF row, ConditionalSourceRows
                        <7>route. row.finalRoutes[key] = \#(route)
                            BY ONLY <3>arm\#(arm), <6>key\#(slot), IsaM("auto"), SMT DEF row, ConditionalSourceRows
                        <7>latest. Arithmetic!LastDirectCopy(projectedTargets, \#(count), \#(key), \#(writer))
                            BY ONLY IsaM("auto"), SMT DEF projectedTargets, Arithmetic!LastDirectCopy
                        <7>length. Len(row.targets) = \#(count)
                            BY ONLY <4>targets, <4>shape, Zenon
                        <7>authored. Arithmetic!LastDirectCopy(row.targets, Len(row.targets), key, row.finalWriters[key])
                            BY ONLY <4>targets, <7>length, <6>key\#(slot), <7>writer, <7>latest, Zenon
                        <7>reference. Arithmetic!DirectCopyReference(key, row.finalWriters[key]) = \#(route)
                            BY ONLY <6>key\#(slot), <7>writer, SMT DEF Arithmetic!DirectCopyReference
                        <7>. QED BY ONLY <7>authored, <7>reference, <7>route, Zenon
                """#
            }.joined(separator: "\n")
            return #"""
                <3>arm\#(arm). CASE arm = \#(arm)
                    <4>. DEFINE projectedTargets == \#(descriptor.targets)
                                projectedEvaluation == \#(descriptor.evaluation)
                    <4>targets. row.targets = projectedTargets
                        BY ONLY <3>arm\#(arm), IsaM("auto"), SMT DEF row, ConditionalSourceRows, projectedTargets
                    <4>evaluation. row.evaluation = projectedEvaluation
                        BY ONLY <3>arm\#(arm), IsaM("auto"), SMT DEF row, ConditionalSourceRows, projectedEvaluation
                    <4>shape. /\ Len(projectedTargets) = \#(count) /\ DOMAIN projectedTargets = 1..\#(count)
                               /\ Len(projectedEvaluation) = \#(count) /\ DOMAIN projectedEvaluation = 1..\#(count)
                        BY ONLY IsaM("auto"), SMT DEF projectedTargets, projectedEvaluation
                    <4>lengths. /\ Len(row.targets) \in Nat /\ DOMAIN row.targets = DOMAIN row.evaluation
                                /\ Len(row.targets) = Len(row.evaluation)
                        BY ONLY <4>targets, <4>evaluation, <4>shape, SMT
                    <4>routes. Arithmetic!MixedAssignmentCommitRoutes(ConditionalStateKeys, row.targets, row.finalRoutes, row.finalWriters)
                        <5>point. ASSUME NEW key \in ConditionalStateKeys
                            PROVE /\ Arithmetic!LastDirectCopy(row.targets, Len(row.targets), key, row.finalWriters[key])
                                  /\ row.finalRoutes[key] = Arithmetic!DirectCopyReference(key, row.finalWriters[key])
                            <6>keys. \#(keyCases)
                            BY ONLY (key \in ConditionalStateKeys), SMT DEF ConditionalStateKeys
                \#(writes)
                            <6>. QED BY ONLY <6>keys, \#(keyFacts), PTL
                        <5>. QED BY ONLY <5>point DEF Arithmetic!MixedAssignmentCommitRoutes
                    <4>. QED BY ONLY <4>lengths, <4>routes
                """#
        }.joined(separator: "\n")

        let entryProjection = input.configuredIntegers == nil ? "" : input.integers.enumerated().map { offset, field in
            #"""
            <2>field\#(offset + 1). ConfiguredDecode(\#(field.formalName)) \in ConditionalIntValues
                BY ONLY ConditionalTypedState, ConditionalCanonicalDecodesIntoAuthoredRange, SMT DEF ConditionalTypedState
            """#
        }.joined(separator: "\n    ")
        let entryFacts = input.configuredIntegers == nil ? "" : input.integers.indices.map { "<2>field\($0 + 1), " }.joined()
        let entryProof = input.configuredIntegers == nil ? "" : entryProjection + "\n    <2>. QED\n    "
        let configuredHistory = input.configuredIntegers != nil
        let projectedPayload = configuredHistory ? "ConditionalDecodePayload(ConditionalProbePayloads[p])" : "ConditionalProbePayloads[p]"
        let projectedPrefix = configuredHistory ? "ConditionalDecodePrefix(ConditionalProbeBefore[p])" : "ConditionalProbeBefore[p]"
        let probeDecodeDefinitions = configuredHistory ? ", ConditionalDecodePayload, ConditionalDecodePrefix" : ""
        let prefixObservationFacts = configuredHistory ? "<1>wireArm1, <1>wireArm2, " : ""
        let projectionLabel = configuredHistory ? #"""
        <4>label. ActualConditionalHistory = ConditionalDecodeHistory(ConditionalExportedProbe(p))
                        BY ONLY <4>probe, <4>fires, <1>probeOne DEF ActualConditionalHistory
        """# : #"""
        <4>label. ActualConditionalHistory = ConditionalExportedProbe(p)
                        BY ONLY <4>probe, <4>fires, <1>probeOne
        """#
        let exactHistory = input.configuredIntegers == nil ? "ActualConditionalHistory" : "ConditionalPhysicalHistory"
        let arms = input.arms
        let firstBodyBinder = input.firstBodyBinder
        let failureOutput = input.failureOutput
        let probes = failureOutput?.probes ?? []
        let native = try conditionalNativeOutputProof(writeOrders: [input.native.ifTrue.writeOrder, input.native.ifFalse.writeOrder],
            nativeRows: input.nativeRows, tables: tables, planNames: planNames, sharedPrefix: input.shared != nil)
        func tuple(_ values: [String]) -> String { "<<\(values.joined(separator: ", "))>>" }

        // The probe decoder returns LET positions. The arithmetic history indexes only integer rows.
        let compactRows = try probes.map { probe in
            switch probe.owner {
            case .sharedPrefix:
                guard let slot = input.shared?.integerPositions.firstIndex(of: probe.row - 1) else {
                    throw InitialFailureEvidenceError.unsupportedGeneratedOutput
                }
                return slot + 1
            case .arm(let arm):
                guard let slot = arms[arm].integerPositions.firstIndex(of: probe.row - 1) else {
                    throw InitialFailureEvidenceError.unsupportedGeneratedOutput
                }
                return slot + 1
            }
        }
        let coordinates = tuple(zip(probes, compactRows).map { probe, row in
            let owner: String = switch probe.owner {
            case .sharedPrefix: "0"
            case .arm(let arm): String(arm + 1)
            }
            return "<<\(owner), \(row), \(probe.node)>>"
        })
        let beforeFrames = tuple(probes.map { probe in
            let captures: [OrderedRHSPhysicalAction.Capture]
            let origins: String
            switch probe.owner {
            case .sharedPrefix:
                captures = input.physical.sharedCaptures
                origins = "ConditionalSharedOrigins"
            case .arm(let arm):
                captures = input.physical.captures(in: arm == 0 ? input.physical.ifTrue : input.physical.ifFalse)
                origins = "ConditionalAssignmentOrigins(\(arm + 1))"
            }
            let prefix = captures.prefix(probe.row - 1)
            let frame = tuple(prefix.enumerated().map { index, capture in
                let origin = "\(origins)[\(index + 1)]"
                return "[binding |-> \(origin).binding, target |-> \(origin).field, value |-> \(capture.binding)]"
            })
            return prefix.reversed().reduce(frame) { body, capture in
                "(LET \(capture.binding) == \(capture.rhs) IN \(body))"
            }
        })
        let guardNames = probes.map(\.failed.name)
        let payloads = tuple(probes.map {
            #"<<"integerOverflow", \#($0.operation.name), \#($0.operands.name)>>"#
        })
        let indices = probes.indices.map { String($0 + 1) }
        let events = indices.map { "ConditionalExportedProbe(\($0))" }.joined(separator: " \\o ")
        let inactive = indices.map { "~ConditionalProbeGuards[\($0)]" }.joined(separator: " /\\ ")
        let cases = indices.map { probe in
            #"""
            <2>probe\#(probe). CASE p = \#(probe)
                BY ONLY <2>probe\#(probe), ConditionalProbeGuards[p], <1>probeUnique, <1>probeSlots, <1>probeWire,
                    <1>probeEmpty, SMT DEF ConditionalExportedHistory
            """#
        }.joined(separator: "\n    ")
        let sources = integerSourcePrefixes
        let ghostCaptures = try arms.map { arm in
            guard let wire = input.configuredIntegers else { return arm.integerCaptures }
            return try mathematicalCaptures(arm.integerCaptures, wire: wire, integerFields: input.integers)
        }
        let wireTables = input.configuredIntegers == nil ? "" : tables.indices.map {
            conditionalRawTable(tables[$0] + "Wire", arms[$0].integerCaptures, planNames[$0], declaringPlans: false)
        }.joined(separator: "\n") + "\n"
        let actual = tables.indices.map { conditionalRawTable(tables[$0], ghostCaptures[$0], planNames[$0]) }
        let tableDefinitions = tables + planNames.flatMap { $0 }
        let evaluatedTables = (tableDefinitions + tables.map { $0 + "Values" }).joined(separator: ", ")
        let supported = sources.map { "\($0)AssignmentsAreSupported" }.joined(separator: ", ")
        func emptyArm(_ index: Int) -> String {
            #"""
            <3>arm\#(index + 1). CASE arm = \#(index + 1)
                BY ONLY <3>arm\#(index + 1), (index \in DOMAIN rows), SMT
                    DEF rows, ConditionalIntegerRows, \#(sources[index])Rows
            """#
        }
        let operandCases = sources.indices.map { index in
            guard !planNames[index].isEmpty else { return emptyArm(index) }
            let arm = index + 1
            let source = sources[index]
            let table = tables[index]
            let count = arms[index].integerCaptures.count
            let physicalPlans = tuple(planNames[index])
            let physicalPlanDefinitions = planNames[index].joined(separator: ", ")
            let columnProofs = [("count", "Counts"), ("kinds", "Kinds"), ("literals", "Literals"),
                                ("left", "Left"), ("right", "Right")].map { field, column in
                #"""
                    <4>\#(field). plan.\#(field) = \#(source)Node\#(column)[index]
                        BY ONLY <4>range, <4>physical, SMT DEF \#(physicalPlanDefinitions), \#(source)Node\#(column)
                """#
            }.joined(separator: "\n")
            return #"""
            <3>arm\#(arm). CASE arm = \#(arm)
                <4>range. index \in 1..\#(count)
                    BY ONLY <3>arm\#(arm), (index \in DOMAIN rows), \#(source)RowsProjectEmittedColumns, SMT
                        DEF rows, ConditionalIntegerRows, \#(source)NodeCounts
                <4>row. /\ rows[index].emitted.count = \#(source)NodeCounts[index]
                         /\ rows[index].emitted.nodes = \#(source)Nodes(index)
                    BY ONLY <3>arm\#(arm), (index \in DOMAIN rows), \#(source)RowsProjectEmittedColumns, SMT
                        DEF rows, ConditionalIntegerRows
                <4>physical. plan = \#(physicalPlans)[index]
                    BY ONLY <3>arm\#(arm), SMT DEF plan, raw, ConditionalIntegerTable, \#(table)
            \#(columnProofs)
                <4>width. expected.count = plan.count
                    BY ONLY <4>row, <4>count, SMT DEF expected, Arithmetic!AssignmentRhsPlan, Arithmetic!ExtractedNodePlan
                <4>nodes. \A node \in 1..expected.count :
                    /\ plan.kinds[node] = expected.kinds[node]
                    /\ (expected.kinds[node] = "literal" => plan.literals[node] = expected.literals[node])
                    /\ (expected.kinds[node] = "add" => /\ plan.left[node] = expected.left[node]
                                                       /\ plan.right[node] = expected.right[node])
                    <5>. TAKE node \in 1..expected.count
                    <5>. DEFINE cell == rows[index].emitted.nodes[node]
                    <5>inColumn. node \in 1..\#(source)NodeCounts[index]
                        BY ONLY <4>width, <4>count, (node \in 1..expected.count), SMT
                    <5>source. /\ cell.kind = \#(source)NodeKinds[index][node]
                               /\ (cell.kind = "literal" => cell.payload = \#(source)NodeLiterals[index][node])
                               /\ cell.left = \#(source)NodeLeft[index][node]
                               /\ cell.right = \#(source)NodeRight[index][node]
                        BY ONLY <4>row, <5>inColumn, SMT DEF cell, \#(source)Nodes
                    <5>extract. /\ expected.kinds[node] = cell.kind
                                /\ (cell.kind = "literal" => expected.literals[node] = cell.payload)
                                /\ expected.left[node] = cell.left
                                /\ expected.right[node] = cell.right
                        BY ONLY (node \in 1..expected.count), SMT
                            DEF cell, expected, Arithmetic!AssignmentRhsPlan, Arithmetic!ExtractedNodePlan
                    <5>. QED BY ONLY <5>source, <5>extract, <4>kinds, <4>literals, <4>left, <4>right, SMT
                <4>. QED BY ONLY <4>width, <4>nodes, Zenon DEF Arithmetic!PhysicalAssignmentOperandsMatch, expected
            """#
        }.joined(separator: "\n        ")
        let routedReads = sources.indices.map { arm -> (receipt: String, proof: String) in
            let source = sources[arm]
            let table = tables[arm]
            let scheduled = arms[arm].scheduledReads
            guard !scheduled.isEmpty else { return ("", emptyArm(arm)) }
            let definitionNames = TLAValue.tuple(scheduled.map { .string($0.definitionName) })
            let definitionBinders = TLAValue.tuple(scheduled.map { .int($0.definitionBinder.ordinal) })
            let definitionTargets = TLAValue.tuple(scheduled.map { .int($0.definitionTarget.ordinal) })
            let loweredNames = TLAValue.tuple(scheduled.map { .tuple($0.loweredNames) })
            let loweredReadIDs = TLAValue.tuple(scheduled.map { .tuple($0.loweredReadIDs) })
            let targetColumn = table + "DefinitionTargets"
            let physicalPlans = tuple(planNames[arm])
            let physicalPlanDefinitions = planNames[arm].joined(separator: ", ")
            let scheduledByOrigin = TLAValue.tuple(scheduled.map { .tuple($0.byOrigin) })
            let origins = TLAValue.tuple(scheduled.map { .tuple($0.origins.map(TLAValue.int)) })
            let readColumn = TLAValue.tuple(scheduled.map { row in
                .tuple(row.origins.map { row.byOrigin[$0 - 1] })
            })
            let returnedMapsColumn = "ConditionalReturnedMaps\(arm + 1)"
            let mapsColumn = "ConditionalInterpretedBindingMaps\(arm + 1)"
            let writesColumn = "ConditionalRecordedBindingWrites\(arm + 1)"
            let namesColumn = "ConditionalReturnedDefinitionNames\(arm + 1)"
            let bindersColumn = "ConditionalReturnedDefinitionBinders\(arm + 1)"
            let loweredNamesColumn = "ConditionalReturnedLoweredNames\(arm + 1)"
            let loweredIDsColumn = "ConditionalReturnedLoweredIDs\(arm + 1)"
            let scheduledColumn = "ConditionalReturnedScheduled\(arm + 1)"
            let receipt = #"""
            LOCAL \#(targetColumn) == \#(definitionTargets)
            LOCAL \#(returnedMapsColumn) == \#(TLAValue.tuple(arms[arm].incomingRoutes))
            LOCAL \#(writesColumn) == \#(TLAValue.tuple(arms[arm].bindingWrites))
            LOCAL \#(mapsColumn) == [position \in 1..Len(\#(writesColumn)) |->
                Arithmetic!DirectCopyRoutes(ConditionalIntKeys, \#(writesColumn))[position - 1]]
            LOCAL \#(namesColumn) == \#(definitionNames)
            LOCAL \#(bindersColumn) == \#(definitionBinders)
            LOCAL \#(loweredNamesColumn) == \#(loweredNames)
            LOCAL \#(loweredIDsColumn) == \#(loweredReadIDs)
            LOCAL \#(scheduledColumn) == \#(scheduledByOrigin)
            """#
            return (receipt, #"""
            <3>arm\#(arm + 1). CASE arm = \#(arm + 1)
                <4>routes. Arithmetic!PhysicalAssignmentReadsMatchRoutes(rows, index, plan)
                    <5>range. Len(rows) = \#(scheduled.count) /\ index \in 1..\#(scheduled.count)
                        BY ONLY <3>arm\#(arm + 1), <1>integerRows, <2>shape, (arm \in ConditionalArms),
                            (index \in DOMAIN rows), SMT DEF rows
                    <5>targets. \A position \in 1..Len(rows) :
                        rows[position].target = ConditionalIntegerFieldNames[\#(targetColumn)[position]]
                        <6>source. \A position \in 1..Len(rows) : rows[position].target = \#(source)Targets[position]
                            BY ONLY <3>arm\#(arm + 1), <2>shape, \#(source)RowsProjectEmittedColumns, SMT
                                DEF rows, ConditionalIntegerRows
                        <6>compiled. \A position \in 1..Len(rows) :
                            /\ \#(targetColumn)[position] = ConditionalSourceRows[arm].targets[ConditionalIntegerPosition(arm, position)].field
                            /\ ConditionalIntegerFieldNames[\#(targetColumn)[position]] = \#(source)Targets[position]
                            <7>. DEFINE projectedTargets == \#(arms[arm].targets)
                            <7>projection. ConditionalSourceRows[arm].targets = projectedTargets
                                BY ONLY <3>arm\#(arm + 1), IsaM("simp"), SMT DEF ConditionalSourceRows, projectedTargets
                            <7>fields. \A position \in 1..\#(scheduled.count) :
                                \#(targetColumn)[position] = projectedTargets[ConditionalIntegerPosition(arm, position)].field
                                BY ONLY <3>arm\#(arm + 1), IsaM("simp"), SMT
                                    DEF \#(targetColumn), projectedTargets, ConditionalIntegerPosition, ConditionalIntegerPositions
                            <7>names. \A position \in 1..\#(scheduled.count) :
                                ConditionalIntegerFieldNames[\#(targetColumn)[position]] = \#(source)Targets[position]
                                BY ONLY IsaM("simp"), SMT DEF ConditionalIntegerFieldNames, \#(targetColumn), \#(source)Targets
                            <7>. QED BY ONLY <5>range, <7>projection, <7>fields, <7>names, SMT
                        <6>. QED BY ONLY <6>source, <6>compiled, SMT
                    <5>. DEFINE maps == \#(mapsColumn)
                                writes == \#(writesColumn)
                    <5>writeCount. Len(writes) = Len(rows) /\ Len(writes) \in Nat
                        BY ONLY <5>range, IsaM("simp"), SMT DEF writes, \#(writesColumn)
                    <5>writeIdentity. \A position \in 1..Len(rows) :
                        /\ writes[position].predecessor = position - 1
                        /\ writes[position].binding = \#(namesColumn)[position]
                        /\ writes[position].target = ConditionalIntegerFieldNames[\#(targetColumn)[position]]
                        BY ONLY <5>range, <5>writeCount, SMT
                            DEF writes, \#(writesColumn), \#(namesColumn), \#(targetColumn), ConditionalIntegerFieldNames
                    <5>transitions. /\ maps[1] = Arithmetic!CopyEntryRoutes(ConditionalIntKeys)
                                    /\ \A position \in 1..prefixCount :
                                        maps[position + 1] = Arithmetic!CopyReplace(ConditionalIntKeys, maps[position],
                                            ConditionalIntegerFieldNames[\#(targetColumn)[position]], <<"capture", position>>)
                        <6>recording. /\ Arithmetic!DirectCopyRoutes(ConditionalIntKeys, writes)[0] =
                                                Arithmetic!CopyEntryRoutes(ConditionalIntKeys)
                                      /\ \A position \in 1..Len(writes) :
                                          Arithmetic!DirectCopyRoutes(ConditionalIntKeys, writes)[position] =
                                              Arithmetic!CopyReplace(ConditionalIntKeys,
                                                  Arithmetic!DirectCopyRoutes(ConditionalIntKeys, writes)[writes[position].predecessor],
                                                  writes[position].target, <<"capture", position>>)
                            BY ONLY <5>writeCount, <5>writeIdentity, Arithmetic!DirectCopyRoutesFollowEveryCapture, SMT
                        <6>. QED BY ONLY <5>range, <5>writeCount, <5>writeIdentity, <6>recording, SMT
                            DEF maps, \#(mapsColumn), writes, prefixCount
                    <5>. DEFINE scheduled == \#(scheduledColumn)
                                origins == \#(origins)
                                readColumn == \#(readColumn)
                                definitionNames == \#(namesColumn)
                                definitionBinders == \#(bindersColumn)
                                loweredNames == \#(loweredNamesColumn)
                                loweredReadIDs == \#(loweredIDsColumn)
                                kinds == \#(source)SourceOccurrenceKinds[index]
                                readKeys == \#(source)SourceOccurrenceReadKeys[index]
                                resolved == [origin \in DOMAIN kinds |->
                                    LET id == loweredReadIDs[index][origin]
                                    IN IF kinds[origin] # "read" THEN <<>>
                                       ELSE IF id[1] = "state" THEN <<"state", ConditionalIntegerFieldNames[id[2]]>>
                                       ELSE <<"capture", Arithmetic!AssignmentBinderSlot(definitionBinders, id[2])>>]
                    <5>certificate. Arithmetic!AssignmentRhsCertificate(rows[index])
                        BY ONLY <1>integerRows, (arm \in ConditionalArms), (index \in DOMAIN rows), SMT
                            DEF rows, Arithmetic!SupportedAssignmentList
                    <5>source. /\ rows[index].view.kinds = \#(source)SourceOccurrenceKinds[index]
                               /\ rows[index].view.reads = \#(source)SourceOccurrenceReadKeys[index]
                               /\ rows[index].emitted.origins = \#(source)SourceOccurrenceOrigins[index]
                               /\ Arithmetic!CompilerOccurrenceTree(rows[index].view, rows[index].emitted.count)
                        BY ONLY <3>arm\#(arm + 1), (index \in DOMAIN rows),
                            \#(source)RowsProjectSourceOccurrences, SMT DEF rows, ConditionalIntegerRows
                    <5>returnedReads. \A origin \in DOMAIN kinds :
                        LET id == loweredReadIDs[index][origin]
                            name == loweredNames[index][origin]
                            slot == scheduled[index][origin][2]
                        IN IF kinds[origin] # "read" THEN scheduled[index][origin] = <<>>
                           ELSE \/ /\ id[1] = "state" /\ id[2] \in DOMAIN ConditionalIntegerFieldNames
                                   /\ name = ConditionalIntegerFieldNames[id[2]] /\ name = readKeys[origin]
                                   /\ scheduled[index][origin] = <<"state", name>>
                                \/ /\ id[1] = "binding" /\ slot \in 1..(index - 1)
                                   /\ slot \in DOMAIN definitionBinders /\ id[2] = definitionBinders[slot] /\ name = definitionNames[slot]
                                   /\ scheduled[index][origin] = <<"capture", slot>>
                        BY ONLY <5>range, SMT DEF kinds, scheduled, \#(scheduledColumn), definitionNames, \#(namesColumn), definitionBinders, \#(bindersColumn),
                            loweredNames, \#(loweredNamesColumn), loweredReadIDs, \#(loweredIDsColumn), readKeys, \#(source)SourceOccurrenceKinds, \#(source)SourceOccurrenceReadKeys,
                            ConditionalIntegerFieldNames
                    <5>distinctBinders. \A p, q \in DOMAIN definitionBinders :
                        definitionBinders[p] = definitionBinders[q] => p = q
                        BY ONLY SMT DEF definitionBinders, \#(bindersColumn)
                    <5>bindingSlots. \A origin \in DOMAIN kinds :
                        kinds[origin] = "read" /\ loweredReadIDs[index][origin][1] = "binding" =>
                            Arithmetic!AssignmentBinderSlot(definitionBinders, loweredReadIDs[index][origin][2]) =
                                scheduled[index][origin][2]
                        BY ONLY <5>returnedReads, <5>distinctBinders, Arithmetic!UniqueAssignmentBinderResolvesToItsSlot, SMT
                    <5>readProjection. \A origin \in DOMAIN kinds : resolved[origin] = scheduled[index][origin]
                        BY ONLY <5>returnedReads, <5>bindingSlots, SMT DEF resolved
                    <5>. DEFINE incoming(origin) == \#(returnedMapsColumn)[index][readKeys[origin]]
                                writer(origin) == IF incoming(origin)[1] = "state" THEN 0 ELSE incoming(origin)[2]
                    <5>acceptedReads. \A origin \in DOMAIN kinds : kinds[origin] = "read" =>
                        scheduled[index][origin] = maps[index][readKeys[origin]]
                        <6>physical. \A origin \in DOMAIN kinds : kinds[origin] = "read" =>
                            scheduled[index][origin] = incoming(origin)
                            BY ONLY <5>range, SMT DEF incoming, \#(returnedMapsColumn), scheduled, \#(scheduledColumn),
                                kinds, readKeys, \#(source)SourceOccurrenceKinds, \#(source)SourceOccurrenceReadKeys
                        <6>writers. \A origin \in DOMAIN kinds : kinds[origin] = "read" =>
                            /\ readKeys[origin] \in ConditionalIntKeys
                            /\ Arithmetic!LastDirectCopy(writes, index - 1, readKeys[origin], writer(origin))
                            /\ incoming(origin) = Arithmetic!DirectCopyReference(readKeys[origin], writer(origin))
                            BY ONLY <5>range, SMT DEF writes, \#(writesColumn), writer, incoming, \#(returnedMapsColumn),
                                kinds, readKeys, ConditionalIntKeys, \#(source)SourceOccurrenceKinds,
                                \#(source)SourceOccurrenceReadKeys, Arithmetic!LastDirectCopy, Arithmetic!DirectCopyReference
                        <6>interpreted. \A origin \in DOMAIN kinds : kinds[origin] = "read" =>
                            incoming(origin) = maps[index][readKeys[origin]]
                            BY ONLY <5>range, <5>writeCount, <6>writers,
                                Arithmetic!RecordedWriterSuppliesTheProjectedRead, SMT DEF maps, \#(mapsColumn), writes
                        <6>. QED BY ONLY <6>physical, <6>interpreted, SMT
                    <5>lexicalScope. /\ \A a, b \in 1..(index - 1) : definitionNames[a] = definitionNames[b] => a = b
                                     /\ \A origin \in DOMAIN kinds : kinds[origin] = "read" =>
                                            \A p \in 1..(index - 1) : definitionNames[p] # readKeys[origin]
                        <6>fresh. \A origin \in DOMAIN kinds : kinds[origin] = "read" =>
                            \A p \in 1..(index - 1) : definitionNames[p] # readKeys[origin]
                            BY ONLY <5>range, SMT DEF definitionNames, \#(namesColumn), kinds, readKeys, \#(source)SourceOccurrenceKinds,
                                \#(source)SourceOccurrenceReadKeys
                        <6>distinct. \A a, b \in 1..(index - 1) : definitionNames[a] = definitionNames[b] => a = b
                            BY ONLY <5>range, SMT DEF definitionNames, \#(namesColumn)
                        <6>. QED BY ONLY <6>fresh, <6>distinct
                    <5>physicalReads. plan.reads = \#(physicalPlans)[index].reads
                        BY ONLY <3>arm\#(arm + 1), <5>range, IsaM("simp"), SMT
                            DEF plan, raw, ConditionalIntegerTable, \#(table)
                    <5>readColumn. \#(physicalPlans)[index].reads = readColumn[index]
                        BY ONLY <5>range, SMT DEF readColumn, \#(physicalPlanDefinitions)
                    <5>originOrder. origins[index] = \#(source)SourceOccurrenceOrigins[index]
                        BY ONLY <5>range, SMT DEF origins, \#(source)SourceOccurrenceOrigins
                    <5>count. rows[index].emitted.count = \#(source)NodeCounts[index]
                        BY ONLY <3>arm\#(arm + 1), (index \in DOMAIN rows),
                            \#(source)RowsProjectEmittedColumns, SMT DEF rows, ConditionalIntegerRows
                    <5>projected. \A node \in 1..\#(source)NodeCounts[index] :
                        /\ origins[index][node] \in DOMAIN kinds
                        /\ readColumn[index][node] = scheduled[index][origins[index][node]]
                        BY ONLY <5>range, SMT DEF readColumn, scheduled, \#(scheduledColumn), origins, kinds,
                            \#(source)SourceOccurrenceKinds, \#(source)NodeCounts
                    <5>physicalOrder. \A node \in 1..rows[index].emitted.count :
                        plan.reads[node] = resolved[rows[index].emitted.origins[node]]
                        BY ONLY <5>physicalReads, <5>readColumn, <5>originOrder, <5>source, <5>count, <5>projected,
                            <5>readProjection, SMT
                    <5>. DEFINE selectedNames == loweredNames[index]
                                selectedIDs == loweredReadIDs[index]
                                selectedRoutes == scheduled[index]
                    <5>routeInput.
                        /\ Len(rows) \in Nat /\ index \in 1..Len(rows)
                        /\ maps[1] = Arithmetic!CopyEntryRoutes(ConditionalIntKeys)
                        /\ \A position \in 1..(Len(rows) - 1) :
                            maps[position + 1] = Arithmetic!CopyReplace(ConditionalIntKeys, maps[position],
                                rows[position].target, <<"capture", position>>)
                        BY ONLY <2>shape, <5>range, <5>targets, <5>transitions, SMT DEF prefixCount
                    <5>lookupInput. \A origin \in DOMAIN rows[index].view.kinds : rows[index].view.kinds[origin] = "read" =>
                        selectedRoutes[origin] = maps[index][rows[index].view.reads[origin]]
                        BY ONLY <5>acceptedReads, <5>source, SMT DEF kinds, readKeys, selectedRoutes
                    <5>scopeInput. \A origin \in DOMAIN rows[index].view.kinds : rows[index].view.kinds[origin] = "read" =>
                        LET key == rows[index].view.reads[origin]
                            name == selectedNames[origin]
                            id == selectedIDs[origin]
                            slot == Arithmetic!AssignmentBinderSlot(definitionBinders, id[2])
                        IN /\ \A p \in 1..(index - 1) : definitionNames[p] # key
                           /\ (\/ /\ id[1] = "state" /\ name = key /\ selectedRoutes[origin] = <<"state", key>>
                               \/ /\ id[1] = "binding" /\ slot \in 1..(index - 1)
                                  /\ id[2] = definitionBinders[slot] /\ name = definitionNames[slot]
                                  /\ selectedRoutes[origin] = <<"capture", slot>>)
                        BY ONLY <5>returnedReads, <5>bindingSlots, <5>lexicalScope, <5>source, SMT DEF kinds, readKeys, selectedNames, selectedIDs, selectedRoutes
                    <5>physicalInput. \A node \in 1..rows[index].emitted.count : rows[index].emitted.nodes[node].kind = "read" =>
                        plan.reads[node] = selectedRoutes[rows[index].emitted.origins[node]]
                        BY ONLY <5>physicalOrder, <5>readProjection, <5>projected, <5>originOrder, <5>source, <5>count,
                            SMT DEF selectedRoutes
                    <5>fields. Arithmetic!ReturnedRootAssignmentReceiptFieldsInput(rows, index, maps, definitionNames,
                                   definitionBinders, selectedNames, selectedIDs, selectedRoutes, plan)
                        BY ONLY (index \in DOMAIN rows), <2>operands, <5>certificate, <5>source, <5>routeInput,
                            <5>lexicalScope, <5>lookupInput, <5>scopeInput, <5>physicalInput,
                            PTL DEF Arithmetic!ReturnedRootAssignmentReceiptFieldsInput
                    <5>. QED BY ONLY <5>fields, Arithmetic!ReturnedRootAssignmentReceiptFieldsSupplyPhysicalRoutes, SMT
                <4>. QED BY ONLY <4>routes, PTL
            """#)
        }
        let ranges = arms.map { "1..\($0.integerCaptures.count)" }
        let rootCases = tables.indices.map { index in
            guard !planNames[index].isEmpty else { return emptyArm(index) }
            let arm = index + 1
            let table = tables[index]
            let range = ranges[index]
            let source = sources[index]
            let counts = tuple(arms[index].integerCaptures.map { String($0.plan.kinds.count) })
            let terminalTerms = tuple(ghostCaptures[index].enumerated().map { offset, capture in
                "\(table)Values.terms[\(offset + 1)][\(capture.plan.kinds.count)]"
            })
            return #"""
            <3>arm\#(arm). CASE arm = \#(arm)
                <4>range. index \in \#(range)
                    BY ONLY <3>arm\#(arm), <1>integerRows, <2>shape, (arm \in ConditionalArms), (index \in DOMAIN rows), SMT DEF rows
                <4>width. plan.count = \#(counts)[index]
                    <5>certified. plan.count = rows[index].emitted.count
                        BY ONLY <2>operands DEF Arithmetic!PhysicalAssignmentOperandsMatch, Arithmetic!AssignmentRhsPlan, Arithmetic!ExtractedNodePlan
                    <5>project. rows[index].emitted.count = \#(source)NodeCounts[index]
                        BY ONLY <3>arm\#(arm), (index \in DOMAIN rows), \#(source)RowsProjectEmittedColumns, SMT DEF rows, ConditionalIntegerRows
                    <5>. QED BY ONLY <5>certified, <5>project, SMT DEF \#(source)NodeCounts
                <4>value. \#(table)Values.roots[index] = \#(table)Values.terms[index][\#(counts)[index]]
                    <5>. DEFINE terminalTerms == \#(terminalTerms)
                    <5>tuple. \#(table)Values.roots = terminalTerms
                        BY ONLY SMT DEF terminalTerms, \#(table)Values
                    <5>index. terminalTerms[index] = \#(table)Values.terms[index][\#(counts)[index]]
                        BY ONLY <4>range, SMT DEF terminalTerms
                    <5>. QED BY ONLY <5>tuple, <5>index, SMT
                <4>. QED BY ONLY <3>arm\#(arm), <4>width, <4>value, SMT DEF raw, ConditionalIntegerTable, \#(table)
            """#
        }.joined(separator: "\n        ")
        let domainProofs = sources.indices.map { index in
            let arm = index + 1
            let source = sources[index]
            let table = tables[index]
            let range = ranges[index]
            return #"""
            <3>source\#(arm). DOMAIN \#(source)Rows = \#(range)
                BY ONLY \#(source)RowsProjectEmittedColumns, IsaM("simp"), SMT
                    DEF \#(source)NodeCounts
            <3>plans\#(arm). DOMAIN \#(table).plans = \#(range)
                BY ONLY SMT DEF \#(table)
            """#
        }.joined(separator: "\n        ")
        let renderedTermProofs = tables.indices.map { index in
            guard !planNames[index].isEmpty else { return emptyArm(index) }
            let arm = index + 1
            let table = tables[index]
            let values = table + "Values"
            let range = ranges[index]
            let captures = ghostCaptures[index]
            let captureScope = captures.map { "(LET \($0.binding) == \($0.rhs) IN " }.joined()
            let capturedTerms = captureScope + tuple(captures.map { tuple($0.terms) })
                + String(repeating: ")", count: captures.count)
            let physicalPlans = planNames[index].joined(separator: ", ")
            func projection(_ field: String) -> String { tuple(planNames[index].map { "\($0).\(field)" }) }
            func column(_ field: KeyPath<OrderedRHSPhysicalAction.Plan, [TLAValue]>) -> TLAValue {
                .tuple(captures.map { .tuple($0.plan[keyPath: field]) })
            }
            let widths = TLAValue.tuple(captures.map { .int($0.plan.kinds.count) })
            let offsets = TLAValue.tuple(captures.map { .tuple($0.starts.map(TLAValue.int)) })
            let kinds = column(\.kinds)
            let lhs = column(\.left)
            let rhs = column(\.right)
            let literals = column(\.literals)
            let reads = column(\.reads)
            return #"""
            <3>arm\#(arm). CASE arm = \#(arm)
                <4>. DEFINE plans == \#(tuple(planNames[index]))
                            counts == \#(projection("count"))
                            tags == \#(projection("kinds"))
                            lefts == \#(projection("left"))
                            rights == \#(projection("right"))
                            literalValues == \#(projection("literals"))
                            references == \#(projection("reads"))
                            widths == \#(widths)
                            offsets == \#(offsets)
                            kinds == \#(kinds)
                            lhs == \#(lhs)
                            rhs == \#(rhs)
                            literals == \#(literals)
                            reads == \#(reads)
                <4>index. index \in \#(range)
                    BY ONLY <3>arm\#(arm), <2>shape, (index \in DOMAIN rows), IsaM("simp"), SMT
                        DEF raw, ConditionalIntegerTable, \#(table)
                <4>selected. /\ plan = plans[index]
                             /\ starts = \#(table).starts[index]
                    BY ONLY <3>arm\#(arm), SMT DEF plan, starts, raw, ConditionalIntegerTable, \#(table), plans
                <4>count. plan.count = counts[index]
                    BY ONLY <4>index, <4>selected, SMT DEF plans, counts
                <4>widths. counts = widths
                    BY ONLY SMT DEF counts, widths, \#(physicalPlans)
                <4>offsets. \#(table).starts = offsets
                    BY ONLY SMT DEF \#(table), offsets
                <4>root. /\ plan.count \in Nat \ {0}
                         /\ starts[plan.count] = 1
                    <5>geometry. /\ widths[index] \in Nat \ {0}
                                  /\ offsets[index][widths[index]] = 1
                        BY ONLY <4>index, SMT DEF widths, offsets
                    <5>. QED BY ONLY <4>selected, <4>count, <4>widths, <4>offsets, <5>geometry, SMT
                <4>planColumns. /\ plan.kinds = kinds[index]
                                /\ plan.left = lhs[index] /\ plan.right = rhs[index]
                                /\ plan.literals = literals[index] /\ plan.reads = reads[index]
                    <5>project. /\ plan.kinds = tags[index]
                                /\ plan.left = lefts[index] /\ plan.right = rights[index]
                                /\ plan.literals = literalValues[index] /\ plan.reads = references[index]
                        BY ONLY <4>index, <4>selected, SMT DEF plans, tags, lefts, rights, literalValues, references
                    <5>columns. /\ tags = kinds /\ lefts = lhs /\ rights = rhs
                                /\ literalValues = literals /\ references = reads
                        BY ONLY SMT DEF tags, lefts, rights, literalValues, references, kinds, lhs, rhs,
                            literals, reads, \#(physicalPlans)
                    <5>. QED BY ONLY <5>project, <5>columns, SMT
                <4>tree. \A node \in 1..plan.count :
                    /\ starts[node] \in 1..node
                    /\ plan.kinds[node] \in {"literal", "read", "add"}
                    /\ (plan.kinds[node] # "add" => starts[node] = node)
                    /\ (plan.kinds[node] = "add" =>
                          /\ plan.left[node] \in 1..(node - 1)
                          /\ plan.right[node] = node - 1
                          /\ starts[node] = starts[plan.left[node]]
                          /\ starts[plan.right[node]] = plan.left[node] + 1)
                    <5>geometry. \A node \in 1..widths[index] :
                        LET start == offsets[index]
                            kind == kinds[index][node]
                            leftChild == lhs[index][node]
                            rightChild == rhs[index][node]
                        IN /\ start[node] \in 1..node
                           /\ kind \in {"literal", "read", "add"}
                           /\ (kind # "add" => start[node] = node)
                           /\ (kind = "add" =>
                                  /\ leftChild \in 1..(node - 1)
                                  /\ rightChild = node - 1
                                  /\ start[node] = start[leftChild]
                                  /\ start[rightChild] = leftChild + 1)
                        BY ONLY <4>index, SMT DEF widths, offsets, kinds, lhs, rhs
                    <5>. QED BY ONLY <4>selected, <4>count, <4>widths, <4>offsets, <4>planColumns, <5>geometry, SMT
                <4>values. \A node \in 1..plan.count :
                    /\ terms[node] \in Int
                    /\ (plan.kinds[node] = "literal" => terms[node] = plan.literals[node])
                    /\ (plan.kinds[node] = "read" =>
                          terms[node] = Arithmetic!PhysicalRhsBindings(plan, ConditionalBefore, completed)[node])
                    /\ (plan.kinds[node] = "add" => terms[node] = terms[plan.left[node]] + terms[plan.right[node]])
                    <5>terms. /\ terms = \#(values).terms[index]
                              /\ completed = Arithmetic!HistoryPrefix(\#(values).roots, index - 1)
                        BY ONLY <3>arm\#(arm), SMT DEF terms, completed, raw, ConditionalIntegerTable, \#(table)
                    <5>. TAKE node \in 1..plan.count
                    <5>bound. node \in 1..widths[index]
                        BY ONLY (node \in 1..plan.count), <4>count, <4>widths
                    <5>integer. \#(values).terms[index][node] \in Int
                        <6>. DEFINE capturedTerms == \#(capturedTerms)
                        <6>projected. \#(values).terms = capturedTerms
                            BY ONLY SMT DEF \#(values), capturedTerms
                        <6>entry. \#(entryIntegerTypes)
                            BY ONLY ConditionalTypedState, \#(configuredHistory ? "ConditionalCanonicalDecodesIntoAuthoredRange, " : "")SMT DEF ConditionalTypedState, ConditionalIntValues
                        <6>typed. capturedTerms[index][node] \in Int
                            BY ONLY <4>index, <5>bound, <6>entry, SMT DEF capturedTerms, widths
                        <6>. QED BY ONLY <6>projected, <6>typed, SMT
                    <5>literal. kinds[index][node] = "literal" =>
                        \#(values).terms[index][node] = literals[index][node]
                        BY ONLY <4>index, <5>bound, SMT DEF \#(values), widths, kinds, literals
                    <5>reference. kinds[index][node] = "read" =>
                        \#(values).terms[index][node] = Arithmetic!CopyReferenceValue(ConditionalBefore,
                            Arithmetic!HistoryPrefix(\#(values).roots, index - 1), reads[index][node])
                        BY ONLY <4>index, <5>bound, SMT DEF \#(values), widths, kinds, reads,
                            ConditionalBefore, ConditionalLayoutIntKeys, Arithmetic!HistoryPrefix, Arithmetic!CopyReferenceValue
                    <5>read. plan.kinds[node] = "read" =>
                        terms[node] = Arithmetic!PhysicalRhsBindings(plan, ConditionalBefore, completed)[node]
                        <6>. SUFFICES ASSUME plan.kinds[node] = "read"
                                     PROVE terms[node] = Arithmetic!PhysicalRhsBindings(plan, ConditionalBefore, completed)[node]
                            BY PTL
                        <6>columns. /\ kinds[index][node] = "read"
                                    /\ plan.reads[node] = reads[index][node]
                            BY ONLY <4>planColumns, (plan.kinds[node] = "read"), SMT
                        <6>referenceValue. terms[node] = Arithmetic!CopyReferenceValue(ConditionalBefore, completed, plan.reads[node])
                            BY ONLY <5>reference, <5>terms, <6>columns, SMT
                        <6>physicalValue. Arithmetic!PhysicalRhsBindings(plan, ConditionalBefore, completed)[node]
                                           = Arithmetic!CopyReferenceValue(ConditionalBefore, completed, plan.reads[node])
                            BY ONLY (node \in 1..plan.count), (plan.kinds[node] = "read"), SMT
                                DEF Arithmetic!PhysicalRhsBindings
                        <6>. QED BY ONLY <6>referenceValue, <6>physicalValue, SMT
                    <5>sum. kinds[index][node] = "add" =>
                        LET actual == \#(values).terms[index]
                        IN actual[node] = actual[lhs[index][node]] + actual[rhs[index][node]]
                        BY ONLY <4>index, <5>bound, SMT DEF \#(values), widths, kinds, lhs, rhs
                    <5>termType. terms[node] \in Int
                        BY ONLY <5>terms, <5>integer, SMT
                    <5>termLiteral. plan.kinds[node] = "literal" => terms[node] = plan.literals[node]
                        <6>. SUFFICES ASSUME plan.kinds[node] = "literal"
                                     PROVE terms[node] = plan.literals[node]
                            BY PTL
                        <6>columns. /\ kinds[index][node] = "literal" /\ plan.literals[node] = literals[index][node]
                            BY ONLY <4>planColumns, (plan.kinds[node] = "literal"), SMT
                        <6>. QED BY ONLY <6>columns, <5>terms, <5>literal, SMT
                    <5>termSum. plan.kinds[node] = "add" => terms[node] = terms[plan.left[node]] + terms[plan.right[node]]
                        <6>. SUFFICES ASSUME plan.kinds[node] = "add"
                                     PROVE terms[node] = terms[plan.left[node]] + terms[plan.right[node]]
                            BY PTL
                        <6>columns. /\ kinds[index][node] = "add"
                                    /\ plan.left[node] = lhs[index][node]
                                    /\ plan.right[node] = rhs[index][node]
                            BY ONLY <4>planColumns, (plan.kinds[node] = "add"), SMT
                        <6>sum. terms[node] = terms[lhs[index][node]] + terms[rhs[index][node]]
                            BY ONLY <6>columns, <5>terms, <5>sum, SMT
                        <6>. QED BY ONLY <6>columns, <6>sum, SMT
                    <5>. QED BY ONLY <5>termType, <5>termLiteral, <5>read, <5>termSum, PTL
                <4>. QED BY ONLY <4>root, <4>tree, <4>values, SMT DEF Arithmetic!RenderedRhsTerms, starts, terms
            """#
        }.joined(separator: "\n        ")
        let targetsProofs = sources.indices.map { index in
            let arm = index + 1
            let source = sources[index]
            let range = ranges[index]
            return #"""
            <3>authored\#(arm). /\ DOMAIN \#(source)Rows = \#(range)
                            /\ \A i \in DOMAIN \#(source)Rows :
                                   \#(source)Rows[i].target = \#(source)Targets[i]
                BY ONLY \#(source)RowsProjectEmittedColumns, IsaM("simp"), SMT
                    DEF \#(source)NodeCounts
            <3>. DEFINE writes\#(arm) == \#(arms[index].targets)
            <3>project\#(arm). ConditionalSourceRows[\#(arm)].targets = writes\#(arm)
                BY ONLY IsaM("simp") DEF ConditionalSourceRows, writes\#(arm)
            <3>keys\#(arm). \A i \in \#(range) : writes\#(arm)[ConditionalIntegerPosition(\#(arm), i)].target = \#(source)Targets[i]
                BY ONLY SMT DEF writes\#(arm), \#(source)Targets, ConditionalIntegerPosition, ConditionalIntegerPositions
            <3>arm\#(arm). CASE arm = \#(arm)
                BY ONLY <3>arm\#(arm), <3>authored\#(arm), <3>project\#(arm), <3>keys\#(arm), SMT
                    DEF rows, ConditionalIntegerRows
            """#
        }.joined(separator: "\n        ")
        let probeSites = tables.indices.map { index in
            probes.indices.filter { probes[$0].owner == .sharedPrefix || probes[$0].owner == .arm(index) }
        }
        let probeWitnesses = probeSites.enumerated().map { index, sites in
            let probeByCoordinate = Dictionary(uniqueKeysWithValues: sites.map {
                ([compactRows[$0], probes[$0].node], $0 + 1)
            })
            return TLAValue.tuple(arms[index].integerCaptures.enumerated().map { row, capture in
                .tuple(capture.plan.kinds.indices.map { node in .int(probeByCoordinate[[row + 1, node + 1]] ?? 0) })
            })
        }
        let guardProofs = tables.indices.map { index in
            guard !planNames[index].isEmpty else { return emptyArm(index) }
            let arm = index + 1
            let source = sources[index]
            let table = tables[index]
            let plans = planNames[index]
            let values = table + "Values"
            let planDefinitions = plans.joined(separator: ", ")
            let sites = probeSites[index]
            let addCase: String
            if sites.isEmpty {
                addCase = #"""
                            <6>add. CASE actualPlan.kinds[node] = "add"
                                BY ONLY <6>add, <4>range, (node \in 1..actualPlan.count), SMT
                                    DEF actualPlan, \#(planDefinitions)
                """#
            } else {
                let places = sites.map { String($0 + 1) }.joined(separator: ", ")
                let operandDefinitions = sites.map { ", " + probes[$0].operands.name }.joined()
                let position = input.shared == nil ? "<<arm, index, node>>" : "ConditionalJoinedProbePosition(arm, index, node)"
                let positionDefinitions = input.shared == nil ? "" : ", ConditionalJoinedProbePosition, ConditionalSharedCount"
                // The total arithmetic table uses decoded terms. Physical failure probes return words.
                let guardProof = configuredHistory ? #"""
                                <7>guardValue. actualGuards[node] =
                                    physicalBounds(actualTerms[actualPlan.left[node]], actualTerms[actualPlan.right[node]])
                                    BY ONLY <6>add, <4>range, (node \in 1..actualPlan.count), SMT
                                        DEF actualPlan, actualGuards, actualTerms, \#(planDefinitions), \#(values), physicalBounds
                                <7>. QED BY ONLY <6>add, <7>guardValue, <3>bound, SMT
                """# : #"""
                                <7>. DEFINE operands == ConditionalProbePayloads[p][3]
                                <7>left. operands[1] = actualTerms[\#(source)NodeLeft[index][node]]
                                    BY ONLY <7>site, SMT DEF operands, actualTerms, \#(source)NodeLeft,
                                        ConditionalProbePositions, ConditionalProbePayloads, \#(values)\#(operandDefinitions)
                                <7>right. operands[2] = actualTerms[\#(source)NodeRight[index][node]]
                                    BY ONLY <7>site, SMT DEF operands, actualTerms, \#(source)NodeRight,
                                        ConditionalProbePositions, ConditionalProbePayloads, \#(values)\#(operandDefinitions)
                                <7>indices. /\ actualPlan.left[node] = \#(source)NodeLeft[index][node]
                                            /\ actualPlan.right[node] = \#(source)NodeRight[index][node]
                                    BY ONLY <7>location, <2>operands, <4>project, <4>sourceColumns, SMT
                                        DEF expected, Arithmetic!PhysicalAssignmentOperandsMatch
                                <7>physical. actualGuards[node] = physicalBounds(operands[1], operands[2])
                                    BY ONLY <7>site, SMT DEF operands, actualGuards, ConditionalProbePositions, ConditionalProbePayloads,
                                        \#(values), physicalBounds\#(operandDefinitions)
                                <7>. QED BY ONLY <6>add, <7>indices, <7>left, <7>right, <7>physical, <3>bound, SMT
                """#
                addCase = #"""
                            <6>add. CASE actualPlan.kinds[node] = "add"
                                <7>location. /\ node \in 1..\#(source)NodeCounts[index]
                                             /\ \#(source)NodeKinds[index][node] = "add"
                                    BY ONLY <6>add, (node \in 1..actualPlan.count), <2>operands, <4>project, <4>sourceColumns, SMT
                                        DEF expected, Arithmetic!PhysicalAssignmentOperandsMatch
                                <7>. DEFINE p == \#(probeWitnesses[index])[index][node]
                                <7>site. /\ p \in {\#(places)} /\ p \in DOMAIN ConditionalProbePositions
                                          /\ ConditionalProbePositions[p] = \#(position)
                                    BY ONLY <7>location, <3>arm\#(arm), <4>range, SMT
                                        DEF p, \#(source)NodeCounts, \#(source)NodeKinds, ConditionalProbePositions\#(positionDefinitions)
                \#(guardProof)
                """#
            }
            return #"""
            <3>arm\#(arm). CASE arm = \#(arm)
                <4>range. index \in 1..\#(plans.count)
                    BY ONLY <3>arm\#(arm), (arm \in ConditionalArms), (index \in DOMAIN rows),
                        <1>integerRows, <2>shape, SMT DEF rows
                <4>. DEFINE actualPlan == \#(tuple(plans))[index]
                            actualTerms == \#(values).terms[index]
                            actualGuards == \#(values).guards[index]
                <4>project. /\ plan = actualPlan
                            /\ raw.terms[index] = actualTerms /\ raw.guards[index] = actualGuards
                    BY ONLY <3>arm\#(arm), IsaM("simp"), SMT
                        DEF plan, raw, actualPlan, actualTerms, actualGuards, ConditionalIntegerTable, \#(table)
                <4>sourceColumns. /\ expected.count = \#(source)NodeCounts[index]
                                  /\ \A j \in 1..expected.count :
                                         /\ expected.kinds[j] = \#(source)NodeKinds[index][j]
                                         /\ expected.left[j] = \#(source)NodeLeft[index][j]
                                         /\ expected.right[j] = \#(source)NodeRight[index][j]
                    <5>row. /\ rows[index].emitted.count = \#(source)NodeCounts[index]
                            /\ rows[index].emitted.nodes = \#(source)Nodes(index)
                        BY ONLY <3>arm\#(arm), (index \in DOMAIN rows), \#(source)RowsProjectEmittedColumns, SMT
                            DEF rows, ConditionalIntegerRows
                    <5>. QED BY ONLY <5>row, SMT DEF expected, Arithmetic!AssignmentRhsPlan,
                        Arithmetic!ExtractedNodePlan, \#(source)Nodes
                <4>checked. Arithmetic!RenderedRhsGuards(actualPlan, actualTerms, actualGuards)
                    <5>nodes. \A node \in 1..actualPlan.count :
                             actualGuards[node] =
                                (IF actualPlan.kinds[node] = "add"
                                 THEN Arithmetic!GeneratedAddDefined(actualTerms[actualPlan.left[node]],
                                                                      actualTerms[actualPlan.right[node]])
                                 ELSE TRUE)
                        <6>. TAKE node \in 1..actualPlan.count
                        <6>other. CASE actualPlan.kinds[node] # "add"
                            <7>coordinate. /\ node \in 1..\#(source)NodeCounts[index]
                                           /\ \#(source)NodeKinds[index][node] # "add"
                                BY ONLY <6>other, (node \in 1..actualPlan.count), <2>operands, <4>project, <4>sourceColumns, SMT
                                    DEF expected, Arithmetic!PhysicalAssignmentOperandsMatch
                            <7>guardValue. actualGuards[node] = TRUE
                                BY ONLY <4>range, <7>coordinate, SMT DEF actualGuards, \#(values),
                                    \#(source)NodeCounts, \#(source)NodeKinds
                            <7>. QED BY ONLY <6>other, <7>guardValue, SMT
            \#(addCase)
                        <6>. QED BY ONLY <6>other, <6>add
                    <5>. QED BY ONLY <5>nodes DEF Arithmetic!RenderedRhsGuards
                <4>. QED BY ONLY <4>project, <4>checked
            """#
        }.joined(separator: "\n        ")
        let selectedObservation = failureOutput != nil
            ? #"           /\ ActualConditionalHistory = ConditionalOrderedFailure(arm, terminal)"# + "\n"
            : #"           /\ terminal.failure = <<>>"# + "\n"
        func origins(_ bindings: [ConditionalAssignmentOrigin]) -> TLAValue {
            .tuple(bindings.map { .record(["binding": .int($0.binder.ordinal), "field": .int($0.target.ordinal)]) })
        }
        let originDefinitions = input.shared.map { shared in #"""
        ConditionalSharedOrigins == \#(origins(shared.origins))
        ConditionalAssignmentOrigins(arm) == \#(TLAValue.tuple(arms.map { origins($0.origins) }))[arm]
        """# } ?? #"""
        ConditionalAssignmentOrigins(arm) ==
            LET writes == ConditionalSourceRows[arm].targets
                start == \#(firstBodyBinder) + (IF arm = 1 THEN 0 ELSE Len(ConditionalSourceRows[1].targets))
            IN [i \in DOMAIN writes |-> [binding |-> start + (i - 1), field |-> writes[i].field]]
        """#
        let selectedHistoryBody = #"""
                LET terminal == history[Len(rows)]
                IN /\ Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, rows, history)
                   /\ Arithmetic!AssignmentListHistory(TRUE, ConditionalBefore, rows, history)
                   /\ (terminal.failure # <<>> =>
                       Arithmetic!MixedAssignmentFailureMeaning(rows, history, ConditionalSourceRows[arm].evaluation,
                           ConditionalIntegerPositions[arm], ConditionalAssignmentOrigins(arm), Len(rows)))
        \#(selectedObservation)           /\ ConditionalNativeHistory(TRUE) = ConditionalOrderedFailure(arm, terminal)
                   /\ (ConditionalPhysicalStep <=> ConditionalOrderedStep(arm, terminal))
                   /\ (ConditionalNativeStep <=> ConditionalOrderedStep(arm, terminal))
                   /\ (terminal.failure = <<>> =>
                        ConditionalSourceSuccessor(arm, terminal) = ConditionalAuthoredCommit(arm, terminal))
        """#
        let rowDefinitions = #"""
        \#(actual.joined(separator: "\n"))
        \#(wireTables)\#(routedReads.map(\.receipt).filter { !$0.isEmpty }.joined(separator: "\n"))
        ConditionalIntegerRows(arm) ==
            IF arm = 1 THEN \#(sources[0])Rows ELSE \#(sources[1])Rows
        ConditionalIntegerTable(arm) ==
            IF arm = 1 THEN \#(tables[0]) ELSE \#(tables[1])
        \#(originDefinitions)
        LOCAL ConditionalIntegerPositions == \#(TLAValue.tuple(arms.map {
            .tuple($0.integerPositions.map { .int($0 + 1) })
        }))
        ConditionalIntegerPosition(arm, row) == ConditionalIntegerPositions[arm][row]
        \* Keep every authored occurrence in order. Integer slots fetch compact history values.
        \* Boolean literals carry their own value and add no arithmetic failure site.
        ConditionalEvaluationValues(evaluation, completed) ==
            [i \in DOMAIN evaluation |->
                IF evaluation[i].kind = "integer" THEN completed[evaluation[i].slot]
                ELSE evaluation[i].value]
        ConditionalFailurePrefix(arm, row, completed) ==
            Arithmetic!MixedAssignmentFailurePrefix(ConditionalSourceRows[arm].evaluation,
                ConditionalIntegerPositions[arm], ConditionalAssignmentOrigins(arm), row, completed)
        ConditionalLabeledFailure(arm, row, payload, completed) ==
            LET origin == ConditionalAssignmentOrigins(arm)[ConditionalIntegerPosition(arm, row)]
            IN <<[source |-> ConditionalEntry, action |-> ConditionalActionOrdinal, branch |-> arm - 1,
                  site |-> origin.binding, target |-> origin.field, payload |-> payload,
                  before |-> ConditionalFailurePrefix(arm, row, completed)]>>
        ConditionalAuthoredCommit(arm, terminal) ==
            LET row == ConditionalSourceRows[arm]
            IN Arithmetic!MixedAssignmentSourceCommit(ConditionalStateKeys, ConditionalStateBefore,
                    row.targets, row.evaluation, terminal.completed)
        ConditionalOrderedFailure(arm, terminal) ==
            IF terminal.failure = <<>> THEN <<>>
            ELSE ConditionalLabeledFailure(arm, terminal.failure.site, terminal.failure.payload, terminal.completed)

        """# + "\n"
        let physicalCellNames = indices.map { "ConditionalPhysicalHistoryCell\($0)" }
        let physicalEventNames = indices.map { "ConditionalPhysicalEvent\($0)" }
        let physicalEvents = failureOutput?.historyEvents ?? []
        let physicalCellDefinitions = zip(physicalCellNames, physicalEvents).map {
            let declaration = "\($0) == \($1.body)"
            return configuredHistory ? #"\* SwiftTLA raw history cell: \#(declaration)"# : "LOCAL \(declaration)"
        } + (configuredHistory ? probes.map {
            #"\* SwiftTLA raw history guard: \#($0.failed.name)"#
        } : zip(physicalEventNames, physicalEvents).map {
            "LOCAL \($0) == \($1.event)"
        })
        let physicalHistory = physicalCellNames.joined(separator: " \\o ")
        let entry = tuple(input.fields.map(\.formalName))
        let wireCells = try zip(probes, physicalEvents).enumerated().map { offset, pair in
            let (probe, physicalEvent) = pair
            let index = offset + 1
            let cell = physicalCellNames[offset]
            let event = physicalEventNames[offset]
            let owner: String
            let origins: [ConditionalAssignmentOrigin]
            let originOperator: String
            switch probe.owner {
            case .sharedPrefix:
                owner = "0"
                guard let shared = input.shared else { throw InitialFailureEvidenceError.unsupportedGeneratedOutput }
                origins = shared.origins
                originOperator = "ConditionalSharedOrigins"
            case .arm(let arm):
                owner = String(arm + 1)
                origins = arms[arm].origins
                originOperator = "ConditionalAssignmentOrigins(\(owner))"
            }
            let originDefinitions = input.shared == nil
                ? "ConditionalAssignmentOrigins, ConditionalSourceRows" : "ConditionalSharedOrigins, ConditionalAssignmentOrigins"
            let ownerName = input.shared == nil ? "arm" : "owner"
            let selectedOrigin = input.shared == nil ? "ConditionalAssignmentOrigins(arm)" : "ConditionalProbeOrigins(owner)"
            let assignmentPosition = input.shared == nil ? "ConditionalIntegerPosition(arm, place[2])"
                : "ConditionalProbeAssignmentPosition(owner, place[2])"
            let branch = input.shared == nil ? "arm - 1" : #"IF owner = 0 THEN <<>> ELSE owner - 1"#
            let branchDefinition = input.shared == nil ? "" : "\n            branch == \(branch)"
            let branchValue = input.shared == nil ? branch : "branch"
            let joinDefinitions = ", ConditionalIntegerPosition, ConditionalIntegerPositions"
                + (input.shared == nil ? "" : ", ConditionalProbeOrigins, ConditionalProbeAssignmentPosition, ConditionalSharedIntegerPositions")
            let originFacts = origins.prefix(probe.row).enumerated().map { position, origin in
                "\(originOperator)[\(position + 1)] = [binding |-> \(origin.binder.ordinal), field |-> \(origin.target.ordinal)]"
            }
            guard originFacts.count == probe.row, let siteOrigin = originFacts.last else {
                throw InitialFailureEvidenceError.unsupportedGeneratedOutput
            }
            let priorOrigins = originFacts.dropLast()
            let beforeOrigins: String
            if priorOrigins.isEmpty {
                beforeOrigins = ""
            } else {
                let claim = priorOrigins.count == 1 ? priorOrigins[priorOrigins.startIndex] :
                    priorOrigins.map { "/\\ " + $0 }.joined(separator: "\n                    ")
                beforeOrigins = #"""
                        <4>origins. \#(claim)
                            BY ONLY SMT DEF \#(originDefinitions)

                """#
            }
            let beforeFacts = priorOrigins.isEmpty ? "" : "<4>origins, "
            let physicalProof = configuredHistory ? "BY ONLY ConditionalRawHistoryCell\(index)UsesNamedGuard"
                : "BY ONLY SMT DEF \(cell), \(probe.failed.name), \(event)"
            let block = #"""
            <2>cell\#(index). \#(cell) = ConditionalExportedProbe(\#(index))
                <3>physical. \#(cell) =
                    IF \#(probe.failed.name) THEN \#(event) ELSE <<>>
                    \#(physicalProof)
                <3>payload. \#(event) =
                    LET place == ConditionalProbePositions[\#(index)]
                        \#(ownerName) == place[1]
                        origin == \#(selectedOrigin)[\#(assignmentPosition)]\#(branchDefinition)
                    IN <<[source |-> ConditionalEntry, action |-> ConditionalActionOrdinal, branch |-> \#(branchValue),
                          site |-> origin.binding, target |-> origin.field, payload |-> ConditionalProbePayloads[\#(index)],
                          before |-> ConditionalProbeBefore[\#(index)]]>>
                    <4>position. ConditionalProbePositions[\#(index)] = <<\#(owner), \#(compactRows[offset]), \#(probe.node)>>
                        BY ONLY SMT DEF ConditionalProbePositions
                    <4>labels. /\ ConditionalEntry = \#(entry)
                               /\ ConditionalActionOrdinal = \#(input.actionLayout.id.ordinal)
                               /\ \#(siteOrigin)
                        BY ONLY SMT DEF ConditionalEntry, ConditionalActionOrdinal, \#(originDefinitions)
                    <4>operands. ConditionalProbePayloads[\#(index)] = \#(physicalEvent.payload)
                        BY ONLY SMT DEF ConditionalProbePayloads, \#(probe.operation.name), \#(probe.operands.name)
            \#(beforeOrigins)        <4>before. ConditionalProbeBefore[\#(index)] = \#(physicalEvent.before)
                        BY ONLY \#(beforeFacts)SMT DEF ConditionalProbeBefore
                    <4>. QED BY ONLY <4>position, <4>labels, <4>operands, <4>before, SMT DEF \#(event)\#(joinDefinitions)
                <3>. QED BY ONLY <3>physical, <3>payload, SMT DEF ConditionalExportedProbe, ConditionalProbeGuards
            """#
            return "    " + block.replacingOccurrences(of: "\n", with: "\n    ")
        }.joined(separator: "\n")
        let wireCellFacts = indices.map { "<2>cell\($0)" }.joined(separator: ", ")
        let probeWire = failureOutput.map { observation in
            let raw = configuredHistory ? #"""
            \* SwiftTLA raw history operator: \#(observation.history)
                <2>actual. ConditionalPhysicalHistory = \#(physicalHistory)
                    BY ONLY ConditionalRawHistoryConcatenation, Zenon DEF ConditionalPhysicalHistory
            """# : #"""
                <2>actual. ActualConditionalHistory = \#(physicalHistory)
                    BY ONLY SMT DEF ActualConditionalHistory, \#(observation.history), \#(physicalCellNames.joined(separator: ", "))
            """#
            return #"""
            <1>probeWire. \#(exactHistory) = ConditionalExportedHistory
            \#(raw)
            \#(wireCells)
                <2>. QED BY ONLY <2>actual, \#(wireCellFacts), SMT DEF ConditionalExportedHistory
            """#
        } ?? ""
        let exportedProbe = input.shared == nil ? #"""
        LOCAL ConditionalExportedProbe(p) ==
            LET place == ConditionalProbePositions[p]
                arm == place[1]
                origin == ConditionalAssignmentOrigins(arm)[ConditionalIntegerPosition(arm, place[2])]
            IN IF ConditionalProbeGuards[p] THEN
                <<[source |-> ConditionalEntry, action |-> ConditionalActionOrdinal, branch |-> arm - 1,
                  site |-> origin.binding, target |-> origin.field, payload |-> ConditionalProbePayloads[p],
                  before |-> ConditionalProbeBefore[p]]>>
               ELSE <<>>
        """# : #"""
        LOCAL ConditionalJoinedProbePosition(arm, row, node) ==
            <<IF row <= ConditionalSharedCount THEN 0 ELSE arm, row, node>>
        LOCAL ConditionalProbeTable(owner) ==
            IF owner = 0 THEN ConditionalSharedTable ELSE ConditionalIntegerTable(owner)
        LOCAL ConditionalProbeCount(owner) ==
            IF owner = 0 THEN ConditionalSharedCount ELSE Len(ConditionalIntegerRows(owner))
        LOCAL ConditionalProbeOrigins(owner) ==
            IF owner = 0 THEN ConditionalSharedOrigins ELSE ConditionalAssignmentOrigins(owner)
        LOCAL ConditionalProbeAssignmentPosition(owner, row) ==
            IF owner = 0 THEN ConditionalSharedIntegerPositions[row] ELSE ConditionalIntegerPosition(owner, row)
        LOCAL ConditionalProbeFailurePrefix(owner, row, completed) ==
            IF owner # 0 THEN ConditionalFailurePrefix(owner, row, completed)
            ELSE Arithmetic!MixedAssignmentFailurePrefix(ConditionalSharedEvaluation,
                    ConditionalSharedIntegerPositions, ConditionalSharedOrigins, row, completed)
        LOCAL ConditionalExportedProbe(p) ==
            LET place == ConditionalProbePositions[p]
                owner == place[1]
                origin == ConditionalProbeOrigins(owner)[ConditionalProbeAssignmentPosition(owner, place[2])]
                branch == IF owner = 0 THEN <<>> ELSE owner - 1
            IN IF ConditionalProbeGuards[p] THEN
                <<[source |-> ConditionalEntry, action |-> ConditionalActionOrdinal, branch |-> branch,
                  site |-> origin.binding, target |-> origin.field, payload |-> ConditionalProbePayloads[p],
                  before |-> ConditionalProbeBefore[p]]>>
               ELSE <<>>
        """#
        let probeDefinitions = failureOutput != nil ? #"""
        LOCAL ConditionalProbePositions == \#(coordinates)
        LOCAL ConditionalProbeGuards == \#(tuple(guardNames))
        LOCAL ConditionalProbePayloads == \#(payloads)
        LOCAL ConditionalProbeBefore == \#(beforeFrames)
        \#(exportedProbe)
        LOCAL ConditionalExportedHistory == \#(events)
        \#(physicalCellDefinitions.joined(separator: "\n"))
        """# + "\n" : ""
        var sharedFailureSteps = ""
        var prefixDefinitions = ""
        var failureObservation = ""
        var beforeSelection = ""
        if let shared = input.shared {
            let inventory = try conditionalSharedInventory(input, nativePlanNames: Array(native.captureNames[0].prefix(shared.captures.count)))
            let selector = try conditionalSharedSelectorProof(input)
            let failure = try conditionalSharedFailureProof(native: input.native, physicalCount: shared.origins.count,
                integerPositions: shared.integerPositions,
                guardNames: probes.map(\.failed.name),
                projectedPayload: projectedPayload, projectedPrefix: projectedPrefix, configuredHistory: configuredHistory,
                overflow: failureOutput.map { (aggregate: $0.aggregate, evaluationCheck: $0.evaluationCheck) },
                actionName: input.actionLayout.renderedName,
                tableDefinitions: ["ConditionalSharedTableValues"] + shared.captures.indices.map { "ConditionalSharedTablePlan\($0 + 1)" })
            prefixDefinitions = [inventory.definitions, failure.planDefinitions, selector.definitions,
                "ConditionalSelectedArm == ConditionalSourceDecision[1]", failure.collectorDefinitions].joined(separator: "\n") + "\n"
            failureObservation = failure.observationDefinition + "\n"
            beforeSelection = [inventory.renderedSteps, selector.runSteps, native.inventorySteps, inventory.nativeSteps,
                failure.inventorySteps, selector.decisionSteps].joined(separator: "\n") + "\n"
            // The shared failure case consumes the same single emitted probe sequence as the selected-arm case.
            sharedFailureSteps = failure.failureSteps
        }
        let sourceHistoryGate = input.shared == nil ? "" :
            "IF ConditionalSharedTerminal.failure # <<>> THEN ConditionalSharedEvent(ConditionalSharedTerminal) ELSE "
        let sourceStepGate = input.shared == nil ? "" :
            "IF ConditionalSharedTerminal.failure # <<>> THEN FALSE ELSE "
        let historyGate = input.shared == nil ? "" : #"""
            IF ConditionalSharedTerminal.failure # <<>> THEN
                /\ Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, ConditionalSharedRows, ConditionalSharedRun)
                /\ Arithmetic!AssignmentListHistory(TRUE, ConditionalBefore, ConditionalSharedRows, ConditionalSharedRun)
                /\ ConditionalSharedFailureObservations
            ELSE
        """# + "\n"
        let configured = input.configuredIntegers != nil
        let tableFrame = configured ? "ConditionalConfiguredMaterializes(ConditionalDecodeState(ConditionalRawPostState(arm)))" : #"""
        ConditionalStateAfter = Arithmetic!CopyMaterializedState(ConditionalStateKeys, ConditionalStateBefore,
                      ConditionalEvaluationValues(row.evaluation, raw.roots), ConditionalPhysicalRoutes(arm))
        """#
        let typedPost = configured ? "ConditionalTypedState' /\\ " : ""
        let rawPost = configured ? #"""
        LOCAL ConditionalPhysicalIntegerTable(arm) ==
            IF arm = 1 THEN \#(tables[0])Wire ELSE \#(tables[1])Wire
        LOCAL ConditionalRawPostState(arm) ==
            Arithmetic!CopyMaterializedState(ConditionalStateKeys, ConditionalPhysicalStateBefore,
                ConditionalEvaluationValues(ConditionalSourceRows[arm].evaluation, ConditionalPhysicalIntegerTable(arm).roots),
                ConditionalPhysicalRoutes(arm))
        """# + "\n" : ""
        let routeDefinitions = #"""
        LOCAL ConditionalPhysicalRouteTable == \#(TLAValue.tuple(arms.map(\.physicalRoutes)))
        LOCAL ConditionalPhysicalRoutes(arm) == ConditionalPhysicalRouteTable[arm]
        \#(rawPost)ConditionalTableStep(arm) ==
            LET raw == ConditionalIntegerTable(arm)
                row == ConditionalSourceRows[arm]
            IN /\ Arithmetic!RenderedAssignmentsPass(raw,
                      IF arm = 1 THEN \#(arms[0].integerCaptures.count) ELSE \#(arms[1].integerCaptures.count))
               /\ \#(tableFrame)
        \#(native.definitions.replacingOccurrences(of: " /\\ ConditionalNativeMaterializes(arm, ConditionalStateAfter)", with: " /\\ " + typedPost + "ConditionalNativeMaterializes(arm, ConditionalStateAfter)"))
        \#(failureObservation)ConditionalOrderedStep(arm, terminal) ==
            terminal.failure = <<>> /\ \#(typedPost)ConditionalStateAfter = ConditionalSourceSuccessor(arm, terminal)
        ConditionalSourceHistory == \#(sourceHistoryGate)ConditionalOrderedFailure(ConditionalSelectedArm, ConditionalIntegerTerminal(ConditionalSelectedArm))
        ConditionalSourceStep == \#(sourceStepGate)ConditionalOrderedStep(ConditionalSelectedArm, ConditionalIntegerTerminal(ConditionalSelectedArm))
        ConditionalObservationUsesOrderedRows ==
        \#(historyGate)    LET arm == ConditionalSelectedArm
                rows == ConditionalIntegerRows(arm)
            IN \E history :
        \#(selectedHistoryBody)
        """#
        let mixedOrderArms = sources.indices.map { index in
            let arm = index + 1
            let source = sources[index]
            let range = ranges[index]
            let count = arms[index].origins.count
            return #"""
            <2>arm\#(arm). CASE arm = \#(arm)
                <3>. DEFINE evaluation == \#(arms[index].evaluation)
                <3>projection. ConditionalSourceRows[arm].evaluation = evaluation
                    BY ONLY <2>arm\#(arm), IsaM("auto"), SMT DEF ConditionalSourceRows, evaluation
                <3>typedOrder. Arithmetic!MixedAssignmentOrder(evaluation, ConditionalIntegerPositions[\#(arm)])
                    BY ONLY SMT DEF evaluation, ConditionalIntegerPositions, Arithmetic!MixedAssignmentOrder
                <3>order. Arithmetic!MixedAssignmentOrder(ConditionalSourceRows[arm].evaluation, ConditionalIntegerPositions[arm])
                    BY ONLY <2>arm\#(arm), <3>projection, <3>typedOrder, Zenon
                <3>source. DOMAIN \#(source)Rows = \#(range)
                    BY ONLY \#(source)RowsProjectEmittedColumns, IsaM("simp"), SMT
                        DEF \#(source)NodeCounts
                <3>positions. DOMAIN ConditionalIntegerPositions[arm] = \#(range)
                    BY ONLY <2>arm\#(arm), SMT DEF ConditionalIntegerPositions
                <3>slots. DOMAIN ConditionalIntegerPositions[arm] = DOMAIN ConditionalIntegerRows(arm)
                    BY ONLY <2>arm\#(arm), <3>source, <3>positions, SMT DEF ConditionalIntegerRows
                <3>evaluations. DOMAIN evaluation = 1..\#(count)
                    BY ONLY SMT DEF evaluation
                <3>origins. DOMAIN ConditionalAssignmentOrigins(arm) = 1..\#(count)
                    BY ONLY <2>arm\#(arm), IsaM("simp"), SMT DEF ConditionalAssignmentOrigins, ConditionalSourceRows
                <3>frame. DOMAIN ConditionalAssignmentOrigins(arm) = DOMAIN ConditionalSourceRows[arm].evaluation
                    BY ONLY <3>projection, <3>evaluations, <3>origins, Zenon
                <3>. QED BY ONLY <3>order, <3>slots, <3>frame, PTL
            """#
        }.joined(separator: "\n")
        let rowSteps = #"""
        <1>integerKeys. /\ ConditionalIntKeys = ConditionalLayoutIntKeys
                         /\ \#(sources[0])Fields = ConditionalLayoutIntKeys
                         /\ \#(sources[1])Fields = ConditionalLayoutIntKeys
            BY ONLY SMT DEF ConditionalIntKeys, ConditionalLayoutIntKeys,
                \#(sources[0])Fields, \#(sources[1])Fields
        <1>integerEntry. ConditionalBefore \in Arithmetic!AssignmentBindings
            \#(entryProof)BY ONLY \#(entryFacts)ConditionalTypedState, <1>integerKeys, SMT DEF ConditionalTypedState, ConditionalBefore,
                ConditionalLayoutIntKeys, ConditionalIntValues, Arithmetic!AssignmentBindings, Arithmetic!AssignmentIntValues
        <1>integerRows. \A arm \in ConditionalArms :
            LET rows == ConditionalIntegerRows(arm)
                raw == ConditionalIntegerTable(arm)
            IN /\ Arithmetic!SupportedAssignmentList(rows)
               /\ Len(rows) = IF arm = 1 THEN \#(arms[0].integerCaptures.count) ELSE \#(arms[1].integerCaptures.count)
               /\ DOMAIN rows = DOMAIN raw.plans
               /\ \A i \in DOMAIN rows : rows[i].target = ConditionalSourceRows[arm].targets[ConditionalIntegerPosition(arm, i)].target
            <2>. TAKE arm \in ConditionalArms
            <2>. DEFINE rows == ConditionalIntegerRows(arm)
                        raw == ConditionalIntegerTable(arm)
            <2>cases. arm = 1 \/ arm = 2
                BY ONLY <1>shape, (arm \in ConditionalArms), SMT
            <2>support. Arithmetic!SupportedAssignmentList(rows)
                BY ONLY <2>cases, \#(supported), SMT DEF rows, ConditionalIntegerRows
            <2>length. Len(rows) = IF arm = 1 THEN \#(arms[0].integerCaptures.count) ELSE \#(arms[1].integerCaptures.count)
                BY ONLY <2>cases, \#(supported), SMT DEF rows, ConditionalIntegerRows
            <2>domains. DOMAIN rows = DOMAIN raw.plans
                \#(domainProofs)
                <3>source. DOMAIN rows = IF arm = 1 THEN \#(ranges[0]) ELSE \#(ranges[1])
                    BY ONLY <2>cases, <3>source1, <3>source2, SMT DEF rows, ConditionalIntegerRows
                <3>physical. DOMAIN raw.plans = IF arm = 1 THEN \#(ranges[0]) ELSE \#(ranges[1])
                    BY ONLY <2>cases, <3>plans1, <3>plans2, SMT DEF raw, ConditionalIntegerTable
                <3>. QED BY ONLY <3>source, <3>physical
            <2>targets. \A i \in DOMAIN rows : rows[i].target = ConditionalSourceRows[arm].targets[ConditionalIntegerPosition(arm, i)].target
                \#(targetsProofs)
                <3>. QED BY ONLY <2>cases, <3>arm1, <3>arm2, SMT
            <2>. QED BY ONLY <2>support, <2>length, <2>domains, <2>targets
        <1>mixedOrder. \A arm \in ConditionalArms :
            /\ Arithmetic!MixedAssignmentOrder(ConditionalSourceRows[arm].evaluation, ConditionalIntegerPositions[arm])
            /\ DOMAIN ConditionalIntegerPositions[arm] = DOMAIN ConditionalIntegerRows(arm)
            /\ DOMAIN ConditionalAssignmentOrigins(arm) = DOMAIN ConditionalSourceRows[arm].evaluation
            <2>. TAKE arm \in ConditionalArms
            <2>cases. arm = 1 \/ arm = 2
                BY ONLY <1>shape, (arm \in ConditionalArms), SMT
        \#(mixedOrderArms)
            <2>. QED BY ONLY <2>cases, <2>arm1, <2>arm2, PTL
        <1>integerInventory. \A arm \in ConditionalArms :
            Arithmetic!RenderedAssignmentInventory(ConditionalIntegerRows(arm), ConditionalBefore,
                                                    ConditionalIntegerTable(arm))
            <2>. TAKE arm \in ConditionalArms
            <2>. DEFINE rows == ConditionalIntegerRows(arm)
                        raw == ConditionalIntegerTable(arm)
            <2>cases. arm = 1 \/ arm = 2
                BY ONLY <1>shape, (arm \in ConditionalArms), SMT
            <2>shape. /\ Len(rows) \in Nat /\ DOMAIN rows = 1..Len(rows)
                      /\ DOMAIN rows = DOMAIN raw.plans
                BY ONLY <1>integerRows, (arm \in ConditionalArms), SMT DEF rows, raw, Arithmetic!SupportedAssignmentList
            <2>. SUFFICES \A index \in DOMAIN rows :
                 LET plan == raw.plans[index]
                 IN /\ Arithmetic!PhysicalAssignmentReadsMatchRoutes(rows, index, plan)
                    /\ Arithmetic!RenderedRhsTerms(plan, ConditionalBefore, Arithmetic!HistoryPrefix(raw.roots, index - 1),
                                                   raw.starts[index], raw.terms[index])
                    /\ Arithmetic!RenderedRhsGuards(plan, raw.terms[index], raw.guards[index])
                    /\ raw.roots[index] = raw.terms[index][plan.count]
                BY DEF rows, raw, Arithmetic!RenderedAssignmentInventory
            <2>. TAKE index \in DOMAIN rows
            <2>. DEFINE plan == raw.plans[index]
                        expected == Arithmetic!AssignmentRhsPlan(rows[index])
                        completed == Arithmetic!HistoryPrefix(raw.roots, index - 1)
            <2>operands. Arithmetic!PhysicalAssignmentOperandsMatch(rows[index], plan)
                \#(operandCases)
                <3>. QED BY ONLY <2>cases, <3>arm1, <3>arm2
            <2>matches. Arithmetic!PhysicalAssignmentReadsMatchRoutes(rows, index, plan)
                <3>. DEFINE prefixCount == Len(rows) - 1
                \#(routedReads.map(\.proof).joined(separator: "\n        "))
                <3>. QED BY ONLY <2>cases, <3>arm1, <3>arm2, SMT
            <2>terms. Arithmetic!RenderedRhsTerms(plan, ConditionalBefore, completed, raw.starts[index], raw.terms[index])
                <3>. DEFINE starts == raw.starts[index]
                            terms == raw.terms[index]
                \#(renderedTermProofs)
                <3>. QED BY ONLY <2>cases, <3>arm1, <3>arm2, SMT
            <2>guards. Arithmetic!RenderedRhsGuards(plan, raw.terms[index], raw.guards[index])
                <3>. DEFINE physicalBounds(lhs, rhs) ==
                    IF (lhs >= -1000000000 /\ lhs <= 1000000000 /\ rhs >= -1000000000 /\ rhs <= 1000000000)
                    THEN TRUE
                    ELSE IF rhs > 0 THEN lhs <= \#(TLAValue.int(Int.max)) - rhs
                    ELSE IF rhs < 0 THEN lhs >= \#(TLAValue.int(Int.min)) - rhs ELSE TRUE
                <3>bound. \A lhs, rhs : physicalBounds(lhs, rhs) = Arithmetic!GeneratedAddDefined(lhs, rhs)
                    BY ONLY SMT DEF physicalBounds, Arithmetic!GeneratedAddDefined, Arithmetic!SmallAddOperands
                \#(guardProofs)
                <3>. QED BY ONLY <2>cases, <3>arm1, <3>arm2
            <2>roots. raw.roots[index] = raw.terms[index][plan.count]
                \#(rootCases)
                <3>. QED BY ONLY <2>cases, <3>arm1, <3>arm2
            <2>. QED BY ONLY <2>matches, <2>terms, <2>guards, <2>roots DEF plan, completed
        """# + "\n"
        let sharedPlanNames = input.shared?.captures.indices.map { "ConditionalSharedTablePlan\($0 + 1)" } ?? []
        let sharedPhysicalTables = (["ConditionalSharedTable"] + sharedPlanNames + tableDefinitions)
            .joined(separator: ", ")
        let sharedEvaluatedTables = sharedPhysicalTables + ", ConditionalSharedTableValues, "
            + (configuredHistory ? "ConditionalSharedTableWire, ConditionalSharedTableWireValues, " : "")
            + tables.map { $0 + "Values" }.joined(separator: ", ")
        let hasPrefix = input.shared != nil
        let probePosition = hasPrefix ? "ConditionalJoinedProbePosition(arm, row, node)" : "<<arm, row, node>>"
        let inventoryClaim = #"""
        \A arm \in ConditionalArms :
            LET raw == ConditionalIntegerTable(arm)
                count == Len(ConditionalIntegerRows(arm))
            IN \A row \in 1..count : \A node \in 1..raw.plans[row].count :
               raw.plans[row].kinds[node] = "add" =>
                   \E p \in DOMAIN ConditionalProbePositions : ConditionalProbePositions[p] = \#(probePosition)
        """#
        let inventoryLevel = hasPrefix ? "<3>" : "<2>"
        let columnLevel = hasPrefix ? "<4>" : "<3>"
        let witnessLevel = hasPrefix ? "<5>" : "<4>"
        let probeInventoryCases = tables.indices.map { index in
            let arm = index + 1
            let table = tables[index]
            let plans = planNames[index]
            let captures = ghostCaptures[index]
            let widthColumn = TLAValue.tuple(captures.map { .int($0.plan.kinds.count) })
            let kindColumn = TLAValue.tuple(captures.map { .tuple($0.plan.kinds) })
            let planDefinitions = (["actualPlans", "widths", "kinds"] + plans).joined(separator: ", ")
            let position = hasPrefix ? "ConditionalJoinedProbePosition(\(arm), row, node)" : "<<\(arm), row, node>>"
            let positionDefinitions = hasPrefix ? ", ConditionalJoinedProbePosition, ConditionalSharedCount" : ""
            if captures.isEmpty {
                return #"""
                    \#(inventoryLevel)arm\#(arm). CASE arm = \#(arm)
                        BY ONLY \#(inventoryLevel)arm\#(arm), \#(inventoryLevel)length, SMT
                """#
            }
            return #"""
                \#(inventoryLevel)arm\#(arm). CASE arm = \#(arm)
                    \#(columnLevel). DEFINE actualPlans == \#(tuple(plans))
                                widths == \#(widthColumn)
                                kinds == \#(kindColumn)
                                witnesses == \#(probeWitnesses[index])
                    \#(columnLevel)physical. raw.plans = actualPlans
                        BY ONLY \#(inventoryLevel)arm\#(arm), IsaM("simp"), SMT
                            DEF raw, ConditionalIntegerTable, \#(table), actualPlans
                    \#(columnLevel)columns. \A row \in 1..\#(captures.count) :
                                  /\ actualPlans[row].count = widths[row]
                                  /\ actualPlans[row].kinds = kinds[row]
                        BY ONLY SMT DEF \#(planDefinitions)
                    \#(columnLevel)coverage. \A row \in 1..\#(captures.count) : \A node \in 1..widths[row] :
                        kinds[row][node] = "add" =>
                           \E p \in DOMAIN ConditionalProbePositions :
                              ConditionalProbePositions[p] = \#(position)
                        \#(witnessLevel). TAKE row \in 1..\#(captures.count)
                        \#(witnessLevel). TAKE node \in 1..widths[row]
                        \#(witnessLevel). SUFFICES ASSUME kinds[row][node] = "add" PROVE
                            \E p \in DOMAIN ConditionalProbePositions :
                               ConditionalProbePositions[p] = \#(position)
                            BY SMT
                        \#(witnessLevel). DEFINE p == witnesses[row][node]
                        \#(witnessLevel)site. /\ p \in 1..\#(probes.count)
                                 /\ ConditionalProbePositions[p] = \#(position)
                            BY ONLY (row \in 1..\#(captures.count)), (node \in 1..widths[row]),
                                (kinds[row][node] = "add"), SMT
                                DEF p, widths, kinds, witnesses, ConditionalProbePositions\#(positionDefinitions)
                        \#(witnessLevel). QED BY ONLY <1>probeSlots, \#(witnessLevel)site, SMT
                    \#(columnLevel). QED BY ONLY \#(inventoryLevel)arm\#(arm), \#(inventoryLevel)length, \#(columnLevel)physical, \#(columnLevel)columns, \#(columnLevel)coverage, SMT
            """#
        }.joined(separator: "\n")
        let inventoryProof = #"""
            \#(inventoryLevel). TAKE arm \in ConditionalArms
            \#(inventoryLevel). DEFINE raw == ConditionalIntegerTable(arm)
                        count == Len(ConditionalIntegerRows(arm))
            \#(inventoryLevel)cases. arm = 1 \/ arm = 2
                BY ONLY <1>shape, (arm \in ConditionalArms), SMT
            \#(inventoryLevel)length. count = IF arm = 1 THEN \#(arms[0].integerCaptures.count) ELSE \#(arms[1].integerCaptures.count)
                BY ONLY (arm \in ConditionalArms), <1>integerRows, SMT DEF count
        \#(probeInventoryCases)
            \#(inventoryLevel). QED BY ONLY \#(inventoryLevel)cases, \#(inventoryLevel)arm1, \#(inventoryLevel)arm2, SMT
        """#
        let sharedCaptures = input.shared?.captures ?? []
        let probeValues = failureOutput.map { _ in
            let shared = input.shared != nil
            let owner = shared ? "owner" : "arm"
            let rawTable = shared ? "ConditionalProbeTable(owner)" : "ConditionalIntegerTable(arm)"
            let sourceRows = shared
                ? "IF owner = 0 THEN ConditionalSharedRows ELSE ConditionalIntegerRows(owner)"
                : "ConditionalIntegerRows(arm)"
            let frame = shared ? "ConditionalProbeFailurePrefix(owner, row, completed)" : "ConditionalFailurePrefix(arm, row, completed)"
            let tableSelectors = shared ? "ConditionalProbeTable, ConditionalIntegerTable" : "ConditionalIntegerTable"
            let frameDefinitions = "ConditionalFailurePrefix, ConditionalAssignmentOrigins, ConditionalSourceRows, "
                + "ConditionalIntegerPosition, ConditionalIntegerPositions, Arithmetic!MixedAssignmentFailurePrefix, "
                + "Arithmetic!MixedAssignmentPrefixValues"
                + (shared ? ", ConditionalProbeFailurePrefix, ConditionalSharedOrigins, ConditionalSharedEvaluation, ConditionalSharedIntegerPositions" : "")
            let payloadCases = probes.enumerated().map { index, probe in
                let position = index + 1
                let ownerValue: String
                let table: String
                let plan: String
                let capture: OrderedRHSPhysicalAction.Capture
                let row = compactRows[index]
                let node = probe.node
                switch probe.owner {
                case .sharedPrefix:
                    ownerValue = "0"
                    table = "ConditionalSharedTable"
                    plan = sharedPlanNames[row - 1]
                    capture = sharedCaptures[row - 1]
                case .arm(let arm):
                    ownerValue = String(arm + 1)
                    table = tables[arm]
                    plan = planNames[arm][row - 1]
                    capture = arms[arm].integerCaptures[row - 1]
                }
                let values = table + "Values"
                let observedValues = configuredHistory ? table + "WireValues" : values
                let left = capture.plan.left[node - 1]
                let right = capture.plan.right[node - 1]
                let reachedOperands: String
                let reachedFacts: String
                if configuredHistory {
                    let arm: Int
                    let sharedCorrespondence: String
                    switch probe.owner {
                    case .sharedPrefix:
                        arm = 0
                        sharedCorrespondence = #"""
                    <4>prefixWire. ConditionalSharedTableWire.terms[\#(row)] = ConditionalFirstIntegerTableWire.terms[\#(row)]
                        BY ONLY <1>sharedWirePrefix, <1>sharedRows, SMT
                            DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix, ConditionalSharedCount
                    <4>prefixMath. ConditionalSharedTable.terms[\#(row)] = ConditionalFirstIntegerTable.terms[\#(row)]
                        BY ONLY <1>sharedTablePrefix, <1>sharedRows, SMT
                            DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix, ConditionalSharedCount, ConditionalIntegerTable
                    """# + "\n"
                    case .arm(let selected):
                        arm = selected
                        sharedCorrespondence = ""
                    }
                    let joined = tables[arm]
                    let wire = joined + "Wire"
                    let reached = joined + "PhysicalReachedTerms"
                    let prior = arms[arm].integerCaptures.prefix(row).enumerated().flatMap { prefixRow, prior in
                        prior.additionNodes.filter { prefixRow + 1 < row || $0 < node }
                            .map { "\(wire).guards[\(prefixRow + 1)][\($0)]" }
                    }.joined(separator: " /\\ ")
                    let condition = prior.isEmpty ? "TRUE" : prior
                    let arrival = #"""
                    <4>arrives. \#(condition)
                        BY ONLY <3>probe\#(position), ConditionalProbeGuards[p], SMT
                            DEF ConditionalProbeGuards, \#(probe.failed.name), \#(wire), \#(wire)Values,
                                ConfiguredPhysicalLess, ConfiguredPhysicalCanAdd, ConfiguredPhysicalAdd
                    """# + "\n"
                    if case .sharedPrefix = probe.owner {
                        let children = [left, right].enumerated().map { index, child in
                            let operand = "\(probe.operands.name)[\(index + 1)]"
                            let word = "\(wire).terms[\(row)][\(child)]"
                            let value = "\(values).terms[\(row)][\(child)]"
                            return #"""
                            <4>child\#(index + 1). /\ \#(operand) \in ConfiguredValues
                                               /\ ConfiguredDecode(\#(operand)) = \#(value)
                                <5>meaning. /\ \#(word) \in ConfiguredValues
                                             /\ \#(reached)[\#(row)][\#(child)] = <<\#(joined).terms[\#(row)][\#(child)]>>
                                    BY ONLY <4>arrives, <1>wireArm1, PTL
                                <5>reached. \#(reached)[\#(row)][\#(child)] = <<ConfiguredDecode(\#(word))>>
                                    BY ONLY <4>arrives, SMT DEF \#(reached), \#(wire), \#(wire)Values
                                <5>. QED BY ONLY <5>meaning, <5>reached, <4>wirePair, <4>prefixMath, SMT DEF \#(table)
                            """#
                        }.joined(separator: "\n    ")
                        reachedOperands = #"""
                        \#(sharedCorrespondence)\#(arrival)<4>wirePair. /\ \#(probe.operands.name)[1] = \#(wire).terms[\#(row)][\#(left)]
                                      /\ \#(probe.operands.name)[2] = \#(wire).terms[\#(row)][\#(right)]
                            BY ONLY <4>pair, <4>prefixWire, SMT DEF ConditionalSharedTableWire
                        \#(children)
                        <4>decoded. /\ ConfiguredDecode(\#(probe.operands.name)[1]) = \#(values).terms[\#(row)][\#(left)]
                                    /\ ConfiguredDecode(\#(probe.operands.name)[2]) = \#(values).terms[\#(row)][\#(right)]
                            BY ONLY <4>child1, <4>child2, PTL
                        """# + "\n"
                    } else {
                        reachedOperands = #"""
                        \#(arrival)<4>children. /\ \#(reached)[\#(row)][\#(left)] = <<\#(values).terms[\#(row)][\#(left)]>>
                                     /\ \#(reached)[\#(row)][\#(right)] = <<\#(values).terms[\#(row)][\#(right)]>>
                            BY ONLY <4>arrives, <1>wireArm\#(arm + 1), SMT DEF \#(table)
                        <4>decoded. /\ ConfiguredDecode(\#(probe.operands.name)[1]) = \#(values).terms[\#(row)][\#(left)]
                                    /\ ConfiguredDecode(\#(probe.operands.name)[2]) = \#(values).terms[\#(row)][\#(right)]
                            BY ONLY <4>arrives, <4>children, <4>pair, SMT DEF \#(reached), \#(wire), \#(observedValues)
                        """# + "\n"
                    }
                    reachedFacts = "<4>decoded, "
                } else {
                    reachedOperands = ""
                    reachedFacts = ""
                }
                let chooseTable: String
                let columnProof: String
                if shared, case .arm = probe.owner {
                    chooseTable = #"""
                    <4>selectedTable. raw = \#(table)
                        BY ONLY <4>coordinate, SMT DEF raw, ConditionalProbeTable, ConditionalIntegerTable
                    """# + "\n"
                    columnProof = "BY ONLY <4>coordinate, <4>selectedTable, SMT DEF \(table)"
                } else {
                    chooseTable = ""
                    columnProof = "BY ONLY <4>coordinate, SMT DEF raw, \(tableSelectors), \(table)"
                }
                return #"""
                <3>probe\#(position). CASE p = \#(position)
                    <4>coordinate. /\ \#(owner) = \#(ownerValue) /\ row = \#(row) /\ node = \#(node)
                        BY ONLY <3>probe\#(position), SMT DEF place, \#(owner), row, node, ConditionalProbePositions
                \#(chooseTable)    <4>columns. /\ raw.plans[row] = \#(plan)
                                 /\ raw.terms[row] = \#(values).terms[\#(row)]
                        \#(columnProof)
                    <4>indices. /\ raw.plans[row].left[node] = \#(left)
                                 /\ raw.plans[row].right[node] = \#(right)
                        BY ONLY <4>coordinate, <4>columns, SMT DEF \#(plan)
                    <4>pair. \#(probe.operands.name) =
                        <<\#(observedValues).terms[\#(row)][\#(left)], \#(observedValues).terms[\#(row)][\#(right)]>>
                        <5>scope. \#(probe.operands.name) = <<\#(probe.operands.name)[1], \#(probe.operands.name)[2]>>
                            BY ONLY SMT DEF \#(probe.operands.name)
                        <5>left. \#(probe.operands.name)[1] = \#(observedValues).terms[\#(row)][\#(left)]
                            BY ONLY SMT DEF \#(probe.operands.name), \#(observedValues)
                        <5>right. \#(probe.operands.name)[2] = \#(observedValues).terms[\#(row)][\#(right)]
                            BY ONLY SMT DEF \#(probe.operands.name), \#(observedValues)
                        <5>. QED BY ONLY <5>scope, <5>left, <5>right, SMT
                    <4>header. ConditionalProbePayloads[p] = <<"integerOverflow", "addition", \#(probe.operands.name)>>
                        BY ONLY <3>probe\#(position), SMT DEF ConditionalProbePayloads, \#(probe.operation.name)
                \#(reachedOperands)    <4>. QED BY ONLY <4>columns, <4>indices, <4>pair, <4>header, \#(reachedFacts)SMT
                        DEF failure, Arithmetic!RenderedAssignmentFailure, Arithmetic!RenderedTermOverflow, Arithmetic!GeneratedOverflow\#(probeDecodeDefinitions)
                """#
            }.joined(separator: "\n        ")
            let payloadFacts = indices.map { "<3>probe\($0)" }.joined(separator: ", ")
            let defaultBefore = #"""
                BY ONLY <1>probeSlots, <1>probeReach, \#(prefixObservationFacts)(p \in DOMAIN ConditionalProbePositions), SMT
                    DEF completed, raw, row, \#(owner), place, ConditionalProbePositions, ConditionalProbeBefore,
                        \#(tableSelectors), \#(frameDefinitions), Arithmetic!HistoryPrefix\#(probeDecodeDefinitions),
                        \#(shared ? sharedEvaluatedTables : evaluatedTables)
            """#
            let beforeProof: String
            if configuredHistory, let sharedInput = input.shared {
                let sharedCases = probes.enumerated().map { index, probe in
                    let label = "<3>before\(index + 1)"
                    let row = compactRows[index]
                    let isShared: Bool
                    let arm: Int
                    let captures: [OrderedRHSPhysicalAction.Capture]
                    let physicalCaptures: [OrderedRHSPhysicalAction.Capture]
                    let integerPositions: [Int]
                    switch probe.owner {
                    case .sharedPrefix:
                        isShared = true
                        arm = 0
                        captures = sharedInput.captures
                        physicalCaptures = input.physical.sharedCaptures
                        integerPositions = sharedInput.integerPositions
                    case .arm(let selected):
                        isShared = false
                        arm = selected
                        captures = arms[arm].integerCaptures
                        physicalCaptures = input.physical.captures(in: arm == 0 ? input.physical.ifTrue : input.physical.ifFalse)
                        integerPositions = arms[arm].integerPositions
                    }
                    let physicalPrefix = physicalCaptures.prefix(probe.row - 1)
                    let slots = Dictionary(uniqueKeysWithValues: integerPositions.enumerated().map { ($0.element, $0.offset + 1) })
                    let math = tables[arm]
                    let wire = math + "Wire"
                    let reached = math + "PhysicalReachedTerms"
                    let armNumber = arm + 1
                    let table = isShared ? "ConditionalSharedTable" : math
                    let wireTable = table + "Wire"
                    let sourceOrigins = origins(arms[arm].origins)
                    let originEndpoint = isShared ? "ConditionalSharedOrigins" : "ConditionalAssignmentOrigins(\(armNumber))"
                    let originDefinitions = isShared ? "ConditionalSharedOrigins" : "ConditionalAssignmentOrigins"
                    let frameDefinitions = isShared
                        ? "ConditionalSharedEvaluation, ConditionalSharedIntegerPositions, ConditionalSharedOrigins"
                        : "ConditionalFailurePrefix, ConditionalSourceRows, ConditionalIntegerPositions, ConditionalAssignmentOrigins"
                    let ownerValue = isShared ? "0" : "\(armNumber)"
                    let reachedOwner = isShared ? "" : #"""
                        <4>armOwner. row > ConditionalSharedCount
                            BY ONLY <4>coordinate, SMT DEF ConditionalSharedCount

                    """#
                    let prior = captures.prefix(row).enumerated().flatMap { offset, capture in
                        capture.additionNodes.filter { offset + 1 < row || $0 < probe.node }
                            .map { "\(wire).guards[\(offset + 1)][\($0)]" }
                    }.joined(separator: " /\\ ")
                    let reach = prior.isEmpty ? "TRUE" : prior
                    let wireFrame = tuple(physicalPrefix.enumerated().map { offset, capture in
                        let value = slots[offset].map { "\(wire).roots[\($0)]" } ?? "\(capture.plan.literals[0])"
                        return "cell(\(offset + 1), \(value))"
                    })
                    let sourceFrame = tuple(physicalPrefix.enumerated().map { offset, capture in
                        let value = slots[offset].map { "\(math).roots[\($0)]" } ?? "\(capture.plan.literals[0])"
                        return "cell(\(offset + 1), \(value))"
                    })
                    let slotsBefore = 0..<(row - 1)
                    let completedValues = tuple(slotsBefore.map { "\(math).roots[\($0 + 1)]" })
                    let rootProofs = slotsBefore.map { offset in
                        let slot = offset + 1
                        let correspondence = isShared ? #"""
                        <5>slot\#(slot). \#(slot) \in DOMAIN ConditionalSharedRows
                            BY ONLY <1>sharedRows, SMT DEF ConditionalSharedCount
                        <5>root\#(slot). ConditionalSharedTable.roots[\#(slot)] = \#(math).roots[\#(slot)]
                            BY ONLY <5>slot\#(slot), <1>sharedTablePrefix, SMT
                                DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix, ConditionalIntegerTable

                        """# : ""
                        let facts = isShared ? "<5>root\(slot), " : ""
                        return #"""
                        \#(correspondence)                        <5>cell\#(slot). completed[\#(slot)] = projection[\#(slot)]
                            BY ONLY <5>raw, \#(facts)SMT DEF projection, Arithmetic!HistoryPrefix
                        """#
                    }.joined(separator: "\n        ")
                    let rootFacts = slotsBefore.map { "<5>cell\($0 + 1), " }.joined()
                    let cellProofs = physicalPrefix.enumerated().map { offset, capture in
                        let physical = offset + 1
                        guard let slot = slots[offset] else {
                            return #"""
                            <4>cell\#(physical). cell(\#(physical), \#(capture.plan.literals[0])).target \notin DOMAIN ConditionalIntegerFieldNames
                                BY ONLY SMT DEF cell, \#(originDefinitions), ConditionalIntegerFieldNames
                            """#
                        }
                        let last = captures[slot - 1].terms.count
                        let w = "\(wire).roots[\(slot)]"
                        let term = "\(wire).terms[\(slot)][\(last)]"
                        let value = "\(math).roots[\(slot)]"
                        let wireIdentity = isShared ? ", <1>sharedWirePrefix, <1>sharedRows" : ""
                        let wireRoot = isShared ? " /\\ \(wireTable).roots[\(slot)] = \(w)" : ""
                        let wireIdentityDefs = isShared ? ", ConditionalSharedCount, Arithmetic!RenderedAssignmentTablesAgreeOnPrefix" : ""
                        return #"""
                        <4>cell\#(physical). /\ cell(\#(physical), \#(w)).target \in DOMAIN ConditionalIntegerFieldNames\#(wireRoot)
                                           /\ \#(w) \in ConfiguredValues
                                           /\ ConfiguredDecode(\#(w)) = \#(value)
                            <5>identity. /\ cell(\#(physical), \#(w)).target \in DOMAIN ConditionalIntegerFieldNames\#(wireRoot)
                                BY ONLY SMT\#(wireIdentity) DEF cell, \#(originDefinitions),
                                    ConditionalIntegerFieldNames\#(wireIdentityDefs)
                            <5>meaning. /\ \#(term) \in ConfiguredValues
                                        /\ \#(reached)[\#(slot)][\#(last)] = <<\#(math).terms[\#(slot)][\#(last)]>>
                                BY ONLY <4>arrives, <1>wireArm\#(armNumber), PTL
                            <5>physical. /\ \#(w) = \#(term)
                                         /\ \#(reached)[\#(slot)][\#(last)] = <<ConfiguredDecode(\#(w))>>
                                BY ONLY <4>arrives, SMT DEF \#(reached), \#(wire), \#(wire)Values
                            <5>source. \#(value) = \#(math).terms[\#(slot)][\#(last)]
                                BY ONLY SMT DEF \#(math), \#(math)Values
                            <5>. QED BY ONLY <5>identity, <5>meaning, <5>physical, <5>source, SMT
                        """#
                    }.joined(separator: "\n    ")
                    let cells = physicalPrefix.indices.map { "<4>cell\($0 + 1), " }.joined()
                    let sourceProof = isShared ? #"""
                            BY ONLY <4>coordinate, <4>completed, SMT DEF ConditionalProbeFailurePrefix, sourceFrame, cell,
                                \#(frameDefinitions),
                                Arithmetic!MixedAssignmentFailurePrefix, Arithmetic!MixedAssignmentPrefixValues
                    """# : #"""
                            <5>. DEFINE evaluation == \#(arms[arm].evaluation)
                                        positions == \#(TLAValue.tuple(integerPositions.map { .int($0 + 1) }))
                                        written == \#(sourceOrigins)
                            <5>dispatch. ConditionalProbeFailurePrefix(owner, row, completed) =
                                Arithmetic!MixedAssignmentFailurePrefix(ConditionalSourceRows[\#(armNumber)].evaluation,
                                    ConditionalIntegerPositions[\#(armNumber)], \#(originEndpoint), row, completed)
                                BY ONLY <4>coordinate, SMT DEF ConditionalProbeFailurePrefix, ConditionalFailurePrefix
                            <5>evaluation. ConditionalSourceRows[\#(armNumber)].evaluation = evaluation
                                BY ONLY IsaM("simp") DEF evaluation, ConditionalSourceRows
                            <5>positions. ConditionalIntegerPositions[\#(armNumber)] = positions
                                BY ONLY SMT DEF ConditionalIntegerPositions, positions
                            <5>origins. \#(originEndpoint) = written
                                BY ONLY SMT DEF ConditionalAssignmentOrigins, written
                            <5>frame. Arithmetic!MixedAssignmentFailurePrefix(evaluation, positions, written, row, completed) = sourceFrame
                                BY ONLY <4>coordinate, <4>completed, <5>origins, SMT DEF evaluation, positions, written, sourceFrame, cell,
                                    Arithmetic!MixedAssignmentFailurePrefix, Arithmetic!MixedAssignmentPrefixValues
                            <5>. QED BY ONLY <5>dispatch, <5>evaluation, <5>positions, <5>origins, <5>frame, SMT
                    """#
                    return #"""
                    \#(label). CASE p = \#(index + 1)
                        <4>coordinate. /\ owner = \#(ownerValue) /\ row = \#(row) /\ raw = \#(table)
                            BY ONLY \#(label), SMT DEF place, owner, row, raw, ConditionalProbePositions, ConditionalProbeTable, ConditionalIntegerTable
                        \#(reachedOwner)<4>. DEFINE cell(i, v) == [binding |-> \#(originEndpoint)[i].binding,
                                                   target |-> \#(originEndpoint)[i].field, value |-> v]
                                    wireFrame == \#(wireFrame)
                                    sourceFrame == \#(sourceFrame)
                        <4>arrives. \#(reach)
                            BY ONLY \#(label), ConditionalProbeGuards[p], SMT
                                DEF ConditionalProbeGuards, \#(probe.failed.name), \#(wire), \#(wire)Values,
                                    ConfiguredPhysicalCanAdd, ConfiguredPhysicalAdd, ConfiguredPhysicalLess
                        \#(cellProofs)
                        <4>actual. ConditionalProbeBefore[p] = wireFrame
                            BY ONLY \#(label), \#(cells)SMT DEF ConditionalProbeBefore, wireFrame, cell,
                                \#(wireTable), \#(wireTable)Values
                        <4>decoded. ConditionalDecodePrefix(wireFrame) = sourceFrame
                            BY ONLY \#(cells)SMT DEF ConditionalDecodePrefix, wireFrame, sourceFrame, cell
                        <4>completed. completed = \#(completedValues)
                            <5>. DEFINE projection == \#(completedValues)
                            <5>raw. completed = Arithmetic!HistoryPrefix(\#(table).roots, \#(row - 1))
                                BY ONLY <4>coordinate DEF completed
                            <5>domain. DOMAIN completed = 1..\#(row - 1) /\ DOMAIN projection = 1..\#(row - 1)
                                BY ONLY <5>raw, SMT DEF Arithmetic!HistoryPrefix, projection
                            \#(rootProofs)
                            <5>. QED BY ONLY <5>raw, <5>domain, \#(rootFacts)SMT DEF projection, Arithmetic!HistoryPrefix
                        <4>source. ConditionalProbeFailurePrefix(owner, row, completed) = sourceFrame
                        \#(sourceProof)
                        <4>. QED BY ONLY <4>actual, <4>decoded, <4>source, SMT
                    """#
                }.joined(separator: "\n    ")
                let cases = indices.map { "<3>before\($0)" }.joined(separator: ", ")
                beforeProof = #"""
                    <3>domain. p \in 1..\#(probes.count)
                        BY ONLY <1>probeSlots, (p \in DOMAIN ConditionalProbePositions), SMT
                    \#(sharedCases)
                    <3>. QED BY ONLY <3>domain, \#(cases), SMT
                """#
            } else {
                beforeProof = defaultBefore
            }
            return #"""
            <1>probeValues. \A p \in DOMAIN ConditionalProbePositions :
                ConditionalProbeGuards[p] =>
                    LET place == ConditionalProbePositions[p]
                        \#(owner) == place[1]
                        row == place[2]
                        node == place[3]
                        raw == \#(rawTable)
                        rows == \#(sourceRows)
                        completed == Arithmetic!HistoryPrefix(raw.roots, row - 1)
                        failure == Arithmetic!RenderedAssignmentFailure(rows, ConditionalBefore, raw, row, node)
                    IN /\ \#(projectedPayload) = failure.payload
                       /\ \#(projectedPrefix) = \#(frame)
                <2>. TAKE p \in DOMAIN ConditionalProbePositions
                <2>. SUFFICES ASSUME ConditionalProbeGuards[p]
                    PROVE LET place == ConditionalProbePositions[p]
                              \#(owner) == place[1]
                              row == place[2]
                              node == place[3]
                              raw == \#(rawTable)
                              rows == \#(sourceRows)
                              completed == Arithmetic!HistoryPrefix(raw.roots, row - 1)
                              failure == Arithmetic!RenderedAssignmentFailure(rows, ConditionalBefore, raw, row, node)
                          IN /\ \#(projectedPayload) = failure.payload
                             /\ \#(projectedPrefix) = \#(frame)
                    OBVIOUS
                <2>. DEFINE place == ConditionalProbePositions[p]
                            \#(owner) == place[1]
                            row == place[2]
                            node == place[3]
                            raw == \#(rawTable)
                            rows == \#(sourceRows)
                            completed == Arithmetic!HistoryPrefix(raw.roots, row - 1)
                            failure == Arithmetic!RenderedAssignmentFailure(rows, ConditionalBefore, raw, row, node)
                <2>payload. \#(projectedPayload) = failure.payload
                    <3>domain. p \in 1..\#(probes.count)
                        BY ONLY <1>probeSlots, (p \in DOMAIN ConditionalProbePositions), SMT
                \#(payloadCases)
                    <3>. QED BY ONLY <3>domain, \#(payloadFacts), SMT
                <2>before. ConditionalProbeGuards[p] => \#(projectedPrefix) = \#(frame)
                    \#(beforeProof)
                <2>. QED BY ONLY <2>payload, <2>before, ConditionalProbeGuards[p], PTL DEF failure, completed, rows, raw, node, row, \#(owner), place
            """#
        } ?? ""
        func armProbeReachSteps() throws -> String {
            let rowCounts = tuple(arms.map { String($0.integerCaptures.count) })
            let widths = tuple(arms.map { tuple($0.integerCaptures.map { String($0.plan.kinds.count) }) })
            let widthCases = sources.enumerated().map { index, source in
                let arm = index + 1
                return #"""
                            <4>arm\#(arm). CASE a = \#(arm)
                                BY ONLY <4>arm\#(arm), (i \in DOMAIN rows), \#(source)RowsProjectEmittedColumns, SMT
                                    DEF rows, ConditionalIntegerRows, widths, \#(source)NodeCounts
                """#
            }.joined(separator: "\n")
            let reachCases = try probes.enumerated().map { index, probe in
                guard case .arm(let armIndex) = probe.owner else {
                    throw InitialFailureEvidenceError.unsupportedGeneratedOutput
                }
                let place = index + 1
                let arm = armIndex + 1
                let row = compactRows[index]
                let node = probe.node
                let captures = arms[armIndex].integerCaptures
                let table = tables[armIndex]
                let values = table + "Values"
                func guardCell(_ row: Int, _ node: Int) -> String { "\(values).guards[\(row)][\(node)]" }
                let priorGuards = captures.prefix(row - 1).enumerated().flatMap { index, capture in
                    capture.guards.indices.map { guardCell(index + 1, $0 + 1) }
                }
                let earlierNodes = captures[row - 1].guards.indices.prefix(node - 1).map { guardCell(row, $0 + 1) }
                let prior = priorGuards.isEmpty ? "TRUE" : priorGuards.joined(separator: " /\\ ")
                let rejected = (earlierNodes + ["~" + guardCell(row, node)]).joined(separator: " /\\ ")
                return #"""
                    <2>probe\#(place). CASE p = \#(place)
                    <3>. DEFINE earlierRows == \#(prior)
                                rejectedNode == \#(rejected)
                    <3>coordinates. /\ place = <<\#(arm), \#(row), \#(node)>>
                                     /\ arm \in ConditionalArms /\ raw = \#(table)
                        BY ONLY <2>probe\#(place), <1>shape, SMT DEF place, arm, raw, ConditionalProbePositions, ConditionalIntegerTable
                    <3>columns. /\ count = rowCounts[\#(arm)]
                                 /\ raw.guards = \#(values).guards
                                 /\ \A i \in 1..rowCounts[\#(arm)] : raw.plans[i].count = widths[\#(arm)][i]
                        BY ONLY <3>coordinates, <2>dimensions, SMT DEF arm, raw, count, \#(table)
                    <3>bounds. /\ \#(row) \in 1..count /\ \#(node) \in 1..raw.plans[\#(row)].count
                        BY ONLY <3>columns, SMT DEF rowCounts, widths
                    <3>prior. Arithmetic!RenderedAssignmentsPass(raw, \#(row - 1)) <=> earlierRows
                        BY ONLY <3>columns, SMT DEF rowCounts, widths, earlierRows,
                            Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses
                    <3>first. Arithmetic!FirstRejectedRenderedGuard(raw.guards[\#(row)], raw.plans[\#(row)].count, \#(node)) <=> rejectedNode
                        BY ONLY <3>columns, <3>bounds, SMT DEF rowCounts, widths, rejectedNode,
                            Arithmetic!FirstRejectedRenderedGuard, Arithmetic!EveryRenderedGuardPasses
                    <3>observed. ConditionalProbeGuards[p] <=> (arm = ConditionalSelectedArm /\ earlierRows /\ rejectedNode)
                        BY ONLY <2>probe\#(place), <2>selection, <3>coordinates, \#(configuredHistory
                            ? "ConditionalTypedState, <1>wireArm\(arm), ConfiguredPhysicalLessReadsDecodedValues, " : "")SMT
                            DEF arm, ConditionalProbeGuards, earlierRows, rejectedNode, \#(values), \#(probe.failed.name)\#(configuredHistory
                            ? ", ConditionalTypedState, \(table)Wire, \(table)WireValues, ConfiguredPhysicalAdd, ConfiguredPhysicalCanAdd, ConfiguredPhysicalLess" : "")
                    <3>. QED BY ONLY <3>coordinates, <3>bounds, <3>prior, <3>first, <3>observed, SMT
                        DEF arm, Arithmetic!RenderedAssignmentFailsAt
                """#
            }.joined(separator: "\n")
            let reachLabels = indices.map { "<2>probe" + $0 }.joined(separator: ", ")
            return #"""
            <1>probeReach. \A p \in DOMAIN ConditionalProbePositions :
                LET place == ConditionalProbePositions[p]
                    arm == place[1]
                    raw == ConditionalIntegerTable(arm)
                    count == Len(ConditionalIntegerRows(arm))
                IN /\ arm \in ConditionalArms
                   /\ place[2] \in 1..count /\ place[3] \in 1..raw.plans[place[2]].count
                   /\ (ConditionalProbeGuards[p] <=> arm = ConditionalSelectedArm /\
                       Arithmetic!RenderedAssignmentFailsAt(raw, count, place[2], place[3]))
                <2>. TAKE p \in DOMAIN ConditionalProbePositions
                <2>. DEFINE place == ConditionalProbePositions[p]
                            arm == place[1]
                            raw == ConditionalIntegerTable(arm)
                            count == Len(ConditionalIntegerRows(arm))
                            rowCounts == \#(rowCounts)
                            widths == \#(widths)
                <2>selection. ConditionalSelectedArm = (IF \#(input.entryComparison) THEN 1 ELSE 2)
                    BY ONLY SMT DEF ConditionalSelectedArm, ConditionalArmFor, ConditionalSourceComparison,
                        ConditionalBefore, ConditionalLayoutIntKeys, Arithmetic!CopyReferenceValue
                <2>dimensions. \A a \in ConditionalArms :
                    LET table == ConditionalIntegerTable(a)
                    IN /\ Len(ConditionalIntegerRows(a)) = rowCounts[a]
                       /\ \A i \in 1..rowCounts[a] : table.plans[i].count = widths[a][i]
                    <3>. TAKE a \in ConditionalArms
                    <3>. DEFINE rows == ConditionalIntegerRows(a)
                                table == ConditionalIntegerTable(a)
                    <3>shape. /\ Len(rows) = rowCounts[a] /\ DOMAIN rows = 1..rowCounts[a]
                        BY ONLY <1>shape, (a \in ConditionalArms), <1>integerRows, SMT
                            DEF rows, rowCounts, Arithmetic!SupportedAssignmentList
                    <3>inventory. Arithmetic!RenderedAssignmentInventory(rows, ConditionalBefore, table)
                        BY ONLY (a \in ConditionalArms), <1>integerInventory, SMT DEF rows, table
                    <3>physicalCounts. \A i \in DOMAIN rows : table.plans[i].count = rows[i].emitted.count
                        <4>. TAKE i \in DOMAIN rows
                        <4>operands. Arithmetic!PhysicalAssignmentOperandsMatch(rows[i], table.plans[i])
                            BY ONLY (i \in DOMAIN rows), <3>inventory, SMT
                                DEF Arithmetic!RenderedAssignmentInventory, Arithmetic!PhysicalAssignmentReadsMatchRoutes
                        <4>. QED BY ONLY <4>operands DEF Arithmetic!PhysicalAssignmentOperandsMatch,
                            Arithmetic!AssignmentRhsPlan, Arithmetic!ExtractedNodePlan
                    <3>sourceCounts. \A i \in DOMAIN rows : rows[i].emitted.count = widths[a][i]
                        <4>. TAKE i \in DOMAIN rows
            \#(widthCases)
                        <4>. QED BY ONLY (a \in ConditionalArms), <1>shape, <4>arm1, <4>arm2, SMT
                    <3>. QED BY ONLY <3>shape, <3>physicalCounts, <3>sourceCounts, SMT DEF rows, table
            \#(reachCases)
                <2>. QED BY ONLY (p \in DOMAIN ConditionalProbePositions), <1>probeSlots, \#(reachLabels), SMT
                    DEF place, arm, raw, count
            """#
        }
        let sharedReachCases = probes.enumerated().map { index, probe in
            let row = compactRows[index]
            let node = probe.node
            let isShared: Bool
            let arm: Int
            switch probe.owner {
            case .sharedPrefix:
                isShared = true
                arm = 0
            case .arm(let selected):
                isShared = false
                arm = selected
            }
            let position = index + 1
            let math = tables[arm]
            let wire = math + "Wire"
            let target = isShared ? "ConditionalSharedTable" : math
            let ownerValue = isShared ? "0" : "\(arm + 1)"
            let captures = arms[arm].integerCaptures
            let relevant = captures.prefix(row).enumerated().flatMap { offset, capture in
                capture.additionNodes.filter { offset + 1 < row || $0 <= node }.map { (offset + 1, $0) }
            }
            let prior = Array(relevant.dropLast())
            func conjunction(_ entries: [(Int, Int)], _ table: String) -> String {
                entries.isEmpty ? "TRUE" : entries.map { "\(table).guards[\($0.0)][\($0.1)]" }.joined(separator: " /\\ ")
            }
            let priorWire = conjunction(prior, wire)
            let priorMath = conjunction(prior, math)
            let wireNode = "\(wire).guards[\(row)][\(node)]"
            let mathNode = "\(math).guards[\(row)][\(node)]"
            let lifts = relevant.enumerated().map { offset, coordinate in
                let (r, n) = coordinate
                let before = conjunction(Array(relevant.prefix(offset)), wire)
                return #"""
                    <4>lift\#(offset + 1). (\#(before)) => (\#(wire).guards[\#(r)][\#(n)] <=> \#(math).guards[\#(r)][\#(n)])
                        BY ONLY <1>wireArm\#(arm + 1), PTL
                """#
            }.joined(separator: "\n")
            let liftFacts = relevant.indices.map { "<4>lift\($0 + 1), " }.joined()
            let scopedSelector = input.physical.sharedScope(input.physical.predicate)
            let selected = isShared ? "TRUE" : (arm == 0 ? "(\(scopedSelector))" : "~(\(scopedSelector))")
            let width = captures[row - 1].plan.kinds.count
            let plan = isShared ? sharedPlanNames[row - 1] : planNames[arm][row - 1]
            let source = sources[arm]
            let length = isShared ? #"""
                    <4>length. count = ConditionalSharedCount
                        BY ONLY <4>coordinate, <1>integerRows, SMT DEF count, ConditionalProbeCount, ConditionalIntegerRows
            """# : #"""
                    <4>length. count = \#(captures.count)
                        <5>member. \#(arm + 1) \in ConditionalArms
                            BY ONLY <1>shape, SMT
                        <5>length. Len(ConditionalIntegerRows(\#(arm + 1))) = \#(captures.count)
                            BY ONLY <5>member, <1>integerRows, SMT
                        <5>count. count = Len(ConditionalIntegerRows(\#(arm + 1)))
                            BY ONLY <4>coordinate, SMT DEF count, ConditionalProbeCount
                        <5>. QED BY ONLY <5>count, <5>length, SMT
            """#
            let dimensions = length + "\n" + #"""
                    <4>width. raw.plans[row].count = \#(width)
                        <5>plans. \#(target).plans = \#(tuple(isShared ? sharedPlanNames : planNames[arm]))
                            BY ONLY SMT DEF \#(target)
                        <5>plan. raw.plans[row] = \#(plan)
                            BY ONLY <4>coordinate, <5>plans, SMT
                        <5>source. \#(source)Rows[\#(row)].emitted.count = \#(width)
                            BY ONLY \#(source)RowsProjectEmittedColumns, SMT DEF \#(source)NodeCounts
                        <5>count. \#(plan).count = \#(source)Rows[\#(row)].emitted.count
                            BY ONLY <5>source, SMT DEF \#(plan)
                        <5>. QED BY ONLY <5>plan, <5>count, <5>source, SMT
            """#
            let prefixRows = captures.prefix(row).enumerated().map { offset, capture in
                let r = offset + 1
                let width = capture.plan.kinds.count
                let end = r == row ? node - 1 : width
                let guardVector = "\(math).guards[\(r)]"
                let adds = capture.additionNodes.map { (r, $0) }
                let condition = conjunction(adds.filter { $0.1 <= end }, math)
                let entries = (1...width).map { n in capture.additionNodes.contains(n) ? "\(guardVector)[\(n)]" : "TRUE" }
                let column = tuple(entries)
                let physicalPlan = planNames[arm][offset]
                let rowProjection = isShared ? #"""
                        <6>projection. /\ raw.guards[\#(r)] = \#(guardVector)
                                       /\ raw.plans[\#(r)].count = \#(math).plans[\#(r)].count
                            BY ONLY <4>coordinate, <1>shape, <1>sharedGuardColumns, SMT
                                DEF ConditionalSharedCount, ConditionalIntegerTable
                """# : #"""
                        <6>projection. /\ raw.guards[\#(r)] = \#(guardVector)
                                       /\ raw.plans[\#(r)].count = \#(math).plans[\#(r)].count
                            BY ONLY <4>coordinate, SMT
                """#
                let limit = r == row ? "node - 1" : "raw.plans[\(r)].count"
                let planWidth = r == row ? "" : #"""
                        <6>plan. \#(math).plans[\#(r)] = \#(physicalPlan)
                            BY ONLY SMT DEF \#(math)
                        <6>limit. raw.plans[\#(r)].count = \#(end)
                            BY ONLY <6>projection, <6>plan, SMT DEF \#(physicalPlan)

                """#
                let limitFacts = r == row ? "<4>coordinate" : "<6>limit"
                return #"""
                    <5>row\#(r). Arithmetic!EveryRenderedGuardPasses(raw.guards[\#(r)], \#(limit)) <=> (\#(condition))
                \#(rowProjection)
                        <6>shape. \#(guardVector) = \#(column)
                            BY ONLY SMT DEF \#(math), \#(math)Values
                \#(planWidth)        <6>. QED BY ONLY <6>projection, <6>shape, \#(limitFacts), SMT DEF Arithmetic!EveryRenderedGuardPasses
                """#
            }.joined(separator: "\n")
            let earlierFacts = (0..<(row - 1)).map { "<5>row\($0 + 1), " }.joined()
            let earlier = conjunction(prior.filter { $0.0 < row }, math)
            let local = conjunction(prior.filter { $0.0 == row }, math)
            let rejectedProjection = isShared
                ? "<1>shape, <1>sharedGuardColumns, SMT DEF ConditionalSharedCount, ConditionalIntegerTable" : "SMT"
            let mathProof = #"""
                    <4>math. falls <=> ((\#(priorMath)) /\ ~\#(mathNode))
                        <5>form. falls <=>
                            (/\ Arithmetic!RenderedAssignmentsPass(raw, row - 1)
                             /\ Arithmetic!EveryRenderedGuardPasses(raw.guards[row], node - 1)
                             /\ ~raw.guards[row][node])
                            BY ONLY <4>bounds DEF falls, Arithmetic!RenderedAssignmentFailsAt, Arithmetic!FirstRejectedRenderedGuard
                \#(prefixRows)
                        <5>earlier. Arithmetic!RenderedAssignmentsPass(raw, row - 1) <=> (\#(earlier))
                            BY ONLY <4>coordinate, \#(earlierFacts)SMT DEF Arithmetic!RenderedAssignmentsPass
                        <5>local. Arithmetic!EveryRenderedGuardPasses(raw.guards[row], node - 1) <=> (\#(local))
                            BY ONLY <4>coordinate, <5>row\#(row), SMT
                        <5>rejected. raw.guards[row][node] = \#(mathNode)
                            BY ONLY <4>coordinate, \#(rejectedProjection)
                        <5>. QED BY ONLY <5>form, <5>earlier, <5>local, <5>rejected, SMT
            """#
            let selectCut = isShared ? "" : #"""
                    <4>selection. ASSUME (\#(priorWire)) /\ ~\#(wireNode)
                                  PROVE \#(selected) <=> (Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                                      /\ ConditionalPhysicalDecision = <<\#(ownerValue)>>)
                        <5>fails. falls
                            BY ONLY ((\#(priorWire)) /\ ~\#(wireNode)), <4>lift, <4>math, PTL
                        <5>earlier. Arithmetic!RenderedAssignmentsPass(raw, row - 1)
                            BY ONLY <5>fails DEF falls, Arithmetic!RenderedAssignmentFailsAt
                        <5>arm. \#(ownerValue) \in ConditionalArms
                            BY ONLY <4>coordinate, <4>owner, SMT
                        <5>rows. 1..ConditionalSharedCount \subseteq 1..(row - 1)
                            BY ONLY <4>coordinate, <4>owner, SMT DEF ConditionalSharedCount
                        <5>mathPass. Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                            <6>all. \A i \in 1..ConditionalSharedCount :
                                Arithmetic!EveryRenderedGuardPasses(ConditionalSharedTable.guards[i], ConditionalSharedTable.plans[i].count)
                                <7>. TAKE i \in 1..ConditionalSharedCount
                                <7>columns. /\ ConditionalSharedTable.guards[i] = raw.guards[i]
                                             /\ ConditionalSharedTable.plans[i].count = raw.plans[i].count
                                    BY ONLY (i \in 1..ConditionalSharedCount), <5>arm, <4>coordinate, <1>sharedGuardColumns, SMT
                                        DEF ConditionalIntegerTable
                                <7>joined. Arithmetic!EveryRenderedGuardPasses(raw.guards[i], raw.plans[i].count)
                                    BY ONLY (i \in 1..ConditionalSharedCount), <5>rows, <5>earlier, SMT
                                        DEF Arithmetic!RenderedAssignmentsPass
                                <7>. QED BY ONLY <7>columns, <7>joined
                            <6>. QED BY ONLY <6>all DEF Arithmetic!RenderedAssignmentsPass
                        <5>wirePass. Arithmetic!RenderedAssignmentsPass(ConditionalSharedTableWire, ConditionalSharedCount)
                            BY ONLY <5>mathPass, <1>sharedWirePasses, PTL
                        <5>selects. \#(selected) <=> ConditionalPhysicalDecision = <<\#(ownerValue)>>
                            BY ONLY <5>wirePass, SMT DEF ConditionalPhysicalDecision
                        <5>. QED BY ONLY <5>mathPass, <5>selects, PTL

            """#
            return #"""
                <3>probe\#(position). CASE p = \#(position)
                    <4>coordinate. /\ owner = \#(ownerValue) /\ row = \#(row) /\ node = \#(node)
                                   /\ raw = \#(target)
                        BY ONLY <3>probe\#(position), SMT DEF place, owner, row, node, raw, ConditionalProbePositions,
                            ConditionalProbeTable, ConditionalIntegerTable
                    <4>owner. /\ (owner = 0 \/ owner \in ConditionalArms)
                              /\ (owner = 0 <=> row <= ConditionalSharedCount)
                        BY ONLY <4>coordinate, <1>shape, SMT DEF ConditionalArms, ConditionalSharedCount
                \#(dimensions)
                    <4>bounds. /\ row \in 1..count /\ node \in 1..raw.plans[row].count
                        BY ONLY <4>coordinate, <4>length, <4>width, SMT DEF ConditionalSharedCount
                    <4>wire. ConditionalProbeGuards[p] <=> ((\#(priorWire)) /\ ~\#(wireNode) /\ \#(selected))
                        BY ONLY <3>probe\#(position), SMT
                            DEF ConditionalProbeGuards, \#(probe.failed.name), \#(wire), \#(wire)Values,
                                ConfiguredPhysicalCanAdd, ConfiguredPhysicalLess, ConfiguredPhysicalAdd
                \#(lifts)
                    <4>lift. ((\#(priorWire)) /\ ~\#(wireNode)) <=> ((\#(priorMath)) /\ ~\#(mathNode))
                        BY ONLY \#(liftFacts)PTL
                \#(mathProof)
                \#(selectCut)    <4>. QED BY ONLY <4>coordinate, <4>owner, <4>bounds, <4>wire, <4>lift, <4>math,
                        \#(isShared ? "" : "<4>selection, ")SMT
            """#
        }.joined(separator: "\n    ")
        let sharedReachProof = #"""
                    <2>. TAKE p \in DOMAIN ConditionalProbePositions
                    <2>. DEFINE place == ConditionalProbePositions[p]
                                owner == place[1]
                                row == place[2]
                                node == place[3]
                                raw == ConditionalProbeTable(owner)
                                count == ConditionalProbeCount(owner)
                                falls == Arithmetic!RenderedAssignmentFailsAt(raw, count, row, node)
                    <2>indexed. /\ (owner = 0 \/ owner \in ConditionalArms)
                                /\ (owner = 0 <=> row <= ConditionalSharedCount)
                                /\ row \in 1..count /\ node \in 1..raw.plans[row].count
                                /\ (ConditionalProbeGuards[p] <=> IF owner = 0 THEN falls
                                     ELSE /\ Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                                          /\ ConditionalPhysicalDecision = <<owner>> /\ falls)
                        <3>domain. p \in 1..\#(probes.count)
                            BY ONLY <1>probeSlots, (p \in DOMAIN ConditionalProbePositions), SMT
                \#(sharedReachCases)
                        <3>. QED BY ONLY <3>domain, \#(indices.map { "<3>probe\($0)" }.joined(separator: ", ")), SMT
                    <2>. QED BY ONLY <2>indexed
        """#
        let ownerSteps = try failureOutput.map { _ in
            if input.shared != nil {
                return #"""
                <1>probeInventory.
                    /\ \A row \in 1..ConditionalSharedCount : \A node \in 1..ConditionalSharedTable.plans[row].count :
                        ConditionalSharedTable.plans[row].kinds[node] = "add" =>
                           \E p \in DOMAIN ConditionalProbePositions : ConditionalProbePositions[p] = <<0, row, node>>
                    /\ \#(inventoryClaim.replacingOccurrences(of: "\n", with: "\n    "))
                    <2>joined. \#(inventoryClaim.replacingOccurrences(of: "\n", with: "\n    "))
                    \#(inventoryProof.replacingOccurrences(of: "\n", with: "\n    "))
                    <2>prefix. \A row \in 1..ConditionalSharedCount : \A node \in 1..ConditionalSharedTable.plans[row].count :
                        ConditionalSharedTable.plans[row].kinds[node] = "add" =>
                           \E p \in DOMAIN ConditionalProbePositions : ConditionalProbePositions[p] = <<0, row, node>>
                        <3>. TAKE row \in 1..ConditionalSharedCount
                        <3>. TAKE node \in 1..ConditionalSharedTable.plans[row].count
                        <3>range. row \in 1..Len(ConditionalIntegerRows(1))
                            BY ONLY (row \in 1..ConditionalSharedCount), <1>sharedRows, <1>sharedPrefix, SMT
                                DEF Arithmetic!AssignmentRhsRowsArePrefix
                        <3>physical. ConditionalSharedTable.plans[row] = ConditionalIntegerTable(1).plans[row]
                            BY ONLY (row \in 1..ConditionalSharedCount), <1>sharedRows, <1>sharedTablePrefix, SMT
                                DEF Arithmetic!RenderedAssignmentTablesAgreeOnPrefix
                        <3>. QED BY ONLY (row \in 1..ConditionalSharedCount),
                            (node \in 1..ConditionalSharedTable.plans[row].count), <1>shape,
                            <2>joined, <3>range, <3>physical, SMT DEF ConditionalJoinedProbePosition
                    <2>. QED BY ONLY <2>joined, <2>prefix
                <1>probeReach. \A p \in DOMAIN ConditionalProbePositions :
                    LET place == ConditionalProbePositions[p]
                        owner == place[1]
                        row == place[2]
                        node == place[3]
                        raw == ConditionalProbeTable(owner)
                        count == ConditionalProbeCount(owner)
                        falls == Arithmetic!RenderedAssignmentFailsAt(raw, count, row, node)
                    IN /\ (owner = 0 \/ owner \in ConditionalArms)
                       /\ (owner = 0 <=> row <= ConditionalSharedCount)
                       /\ row \in 1..count /\ node \in 1..raw.plans[row].count
                       /\ (ConditionalProbeGuards[p] <=> IF owner = 0 THEN falls
                            ELSE /\ Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                                 /\ ConditionalPhysicalDecision = <<owner>>
                                 /\ falls)
                \#(configuredHistory ? sharedReachProof : #"""
                    BY ONLY <1>shape, <1>integerRows, <1>probeSlots, SMT
                        DEF ConditionalProbePositions, ConditionalProbeGuards, ConditionalProbeTable, ConditionalProbeCount,
                        ConditionalIntegerTable, ConditionalIntegerRows, ConditionalSharedCount, ConditionalPhysicalDecision, Arithmetic!RenderedAssignmentFailsAt,
                        Arithmetic!RenderedAssignmentsPass, Arithmetic!FirstRejectedRenderedGuard,
                        Arithmetic!EveryRenderedGuardPasses, \#(sharedEvaluatedTables), \#(guardNames.joined(separator: ", "))
                """#)
                \#(probeValues)
                <1>probeUnique. \A p, q \in DOMAIN ConditionalProbePositions :
                                  ConditionalProbeGuards[p] /\ ConditionalProbeGuards[q] => p = q
                    <2>triples. \A p \in DOMAIN ConditionalProbePositions :
                        LET pos == ConditionalProbePositions[p]
                        IN pos = <<pos[1], pos[2], pos[3]>>
                        BY ONLY <1>probeSlots, IsaM("simp"), SMT DEF ConditionalProbePositions
                    <2>. TAKE p, q \in DOMAIN ConditionalProbePositions
                    <2>. SUFFICES ASSUME ConditionalProbeGuards[p], ConditionalProbeGuards[q] PROVE p = q BY Zenon
                    <2>. DEFINE point == ConditionalProbePositions[p]
                                other == ConditionalProbePositions[q]
                                passes == Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                    <2>left. /\ Arithmetic!RenderedAssignmentFailsAt(ConditionalProbeTable(point[1]), ConditionalProbeCount(point[1]),
                                                                   point[2], point[3])
                             /\ (point[1] # 0 => passes /\ ConditionalPhysicalDecision = <<point[1]>>)
                        BY ONLY <1>probeReach, (p \in DOMAIN ConditionalProbePositions), ConditionalProbeGuards[p], SMT DEF point, passes
                    <2>right. /\ Arithmetic!RenderedAssignmentFailsAt(ConditionalProbeTable(other[1]), ConditionalProbeCount(other[1]),
                                                                    other[2], other[3])
                              /\ (other[1] # 0 => passes /\ ConditionalPhysicalDecision = <<other[1]>>)
                        BY ONLY <1>probeReach, (q \in DOMAIN ConditionalProbePositions), ConditionalProbeGuards[q], SMT DEF other, passes
                    <2>sharedRejects. ASSUME NEW pos, pos[1] = 0,
                                            Arithmetic!RenderedAssignmentFailsAt(ConditionalProbeTable(pos[1]), ConditionalProbeCount(pos[1]),
                                                                                 pos[2], pos[3])
                                      PROVE ~passes
                        <3>failure. Arithmetic!RenderedAssignmentFailsAt(ConditionalSharedTable, ConditionalSharedCount, pos[2], pos[3])
                            BY ONLY (pos[1] = 0),
                                Arithmetic!RenderedAssignmentFailsAt(ConditionalProbeTable(pos[1]), ConditionalProbeCount(pos[1]), pos[2], pos[3]),
                                SMT DEF ConditionalProbeTable, ConditionalProbeCount
                        <3>. QED BY ONLY <3>failure, SMT DEF passes, Arithmetic!RenderedAssignmentFailsAt,
                            Arithmetic!FirstRejectedRenderedGuard, Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses
                    <2>owners. point[1] = other[1]
                        <3>mixed. (point[1] = 0) <=> (other[1] = 0)
                            BY ONLY <2>left, <2>right, <2>sharedRejects, SMT
                        <3>selected. point[1] # 0 /\ other[1] # 0 => point[1] = other[1]
                            BY ONLY <2>left, <2>right, SMT
                        <3>. QED BY ONLY <3>mixed, <3>selected, SMT
                    <2>same. /\ point[2] = other[2] /\ point[3] = other[3]
                        <3>sameTable. Arithmetic!RenderedAssignmentFailsAt(ConditionalProbeTable(point[1]), ConditionalProbeCount(point[1]),
                                                                          other[2], other[3])
                            BY ONLY <2>owners, <2>right, SMT
                        <3>. QED BY ONLY <2>left, <3>sameTable, Arithmetic!RenderedAssignmentFailurePositionIsUnique
                    <2>coordinate. point = other
                        BY ONLY <2>owners, <2>same, <2>triples,
                            (p \in DOMAIN ConditionalProbePositions), (q \in DOMAIN ConditionalProbePositions), SMT DEF point, other
                    <2>. QED BY ONLY <2>coordinate, <1>probeSlots, (p \in DOMAIN ConditionalProbePositions),
                        (q \in DOMAIN ConditionalProbePositions), SMT DEF point, other
                \#(probeWire)
                """#
            }
            let reachSteps = try armProbeReachSteps()
            return #"""
            <1>probeInventory. \#(inventoryClaim)
            \#(inventoryProof)
            \#(reachSteps)
            \#(probeValues)
            <1>probeUnique. \A p, q \in DOMAIN ConditionalProbePositions :
                              ConditionalProbeGuards[p] /\ ConditionalProbeGuards[q] => p = q
                <2>triples. \A p \in DOMAIN ConditionalProbePositions :
                    LET pos == ConditionalProbePositions[p]
                    IN pos = <<pos[1], pos[2], pos[3]>>
                    BY ONLY <1>probeSlots, IsaM("simp"), SMT DEF ConditionalProbePositions
                <2>. TAKE p, q \in DOMAIN ConditionalProbePositions
                <2>. SUFFICES ASSUME ConditionalProbeGuards[p], ConditionalProbeGuards[q] PROVE p = q BY Zenon
                <2>. DEFINE point == ConditionalProbePositions[p]
                            other == ConditionalProbePositions[q]
                            raw == ConditionalIntegerTable(ConditionalSelectedArm)
                            end == Len(ConditionalIntegerRows(ConditionalSelectedArm))
                <2>left. /\ point[1] = ConditionalSelectedArm
                         /\ Arithmetic!RenderedAssignmentFailsAt(raw, end, point[2], point[3])
                    BY ONLY <1>probeReach, (p \in DOMAIN ConditionalProbePositions), ConditionalProbeGuards[p], SMT DEF point, raw, end
                <2>right. /\ other[1] = ConditionalSelectedArm
                          /\ Arithmetic!RenderedAssignmentFailsAt(raw, end, other[2], other[3])
                    BY ONLY <1>probeReach, (q \in DOMAIN ConditionalProbePositions), ConditionalProbeGuards[q], SMT DEF other, raw, end
                <2>same. /\ point[2] = other[2] /\ point[3] = other[3]
                    BY ONLY <2>left, <2>right, Arithmetic!RenderedAssignmentFailurePositionIsUnique
                <2>coordinate. point = other
                    BY ONLY <2>left, <2>right, <2>same, <2>triples,
                        (p \in DOMAIN ConditionalProbePositions), (q \in DOMAIN ConditionalProbePositions), SMT DEF point, other
                <2>. QED BY ONLY <2>coordinate, <1>probeSlots, (p \in DOMAIN ConditionalProbePositions),
                    (q \in DOMAIN ConditionalProbePositions), SMT DEF point, other
            \#(probeWire)
            """#
        } ?? ""
        let probeSteps = failureOutput == nil ? "" : #"""
        <1>probeSlots. /\ DOMAIN ConditionalProbePositions = 1..\#(probes.count)
                        /\ DOMAIN ConditionalProbeGuards = DOMAIN ConditionalProbePositions
                        /\ \A p, q \in DOMAIN ConditionalProbePositions :
                                ConditionalProbePositions[p] = ConditionalProbePositions[q] => p = q
            BY ONLY SMT DEF ConditionalProbePositions, ConditionalProbeGuards
        \#(ownerSteps)
        <1>probeEmpty. \A p \in DOMAIN ConditionalProbePositions :
                          /\ ConditionalExportedProbe(p) \o <<>> = ConditionalExportedProbe(p)
                          /\ <<>> \o ConditionalExportedProbe(p) = ConditionalExportedProbe(p)
                          /\ (~ConditionalProbeGuards[p] => ConditionalExportedProbe(p) = <<>>)
            BY ONLY EmptySeq, ConcatEmptySeq, SMT DEF ConditionalExportedProbe, Seq
        <1>probeOne. \A p \in DOMAIN ConditionalProbePositions :
                         ConditionalProbeGuards[p] => \#(exactHistory) = ConditionalExportedProbe(p)
            <2>. TAKE p \in DOMAIN ConditionalProbePositions
            <2>. SUFFICES ASSUME ConditionalProbeGuards[p]
                 PROVE \#(exactHistory) = ConditionalExportedProbe(p)
                OBVIOUS
            \#(cases)
            <2>. QED BY ONLY <1>probeSlots, \#(indices.map { "<2>probe" + $0 }.joined(separator: ", ")), SMT
        <1>probeNone. (\A p \in DOMAIN ConditionalProbePositions : ~ConditionalProbeGuards[p]) =>
                          \#(exactHistory) = <<>>
            <2>inactive. (\A p \in DOMAIN ConditionalProbePositions : ~ConditionalProbeGuards[p]) => (\#(inactive))
                BY ONLY <1>probeSlots, SMT
            <2>. QED BY ONLY <1>probeSlots, <1>probeWire, <1>probeEmpty, <2>inactive, ConcatEmptySeq, EmptySeq, SMT
                DEF ConditionalExportedHistory
        """# + "\n"
        let prefixPassed = input.shared == nil ? "" : "<1>prefixPass, "
        let selectedPrefix = input.shared == nil ? "" : #"""
            <2>sharedPassed. Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                BY ONLY <1>prefixPass, <1>sharedPasses, Zenon
            <2>decision. ConditionalPhysicalDecision = <<arm>>
                BY ONLY <1>selectedPhysical, Zenon DEF arm
            <2>armType. arm \in ConditionalArms
                BY ONLY <1>selector DEF arm
            <2>prefix. /\ Arithmetic!RenderedAssignmentsPass(ConditionalSharedTable, ConditionalSharedCount)
                       /\ ConditionalPhysicalDecision = <<arm>>
                       /\ arm \in ConditionalArms
                BY ONLY <2>sharedPassed, <2>decision, <2>armType, Zenon
            <2>joinedPrefix. Arithmetic!RenderedAssignmentsPass(raw, ConditionalSharedCount)
                <3>indices. \A slot \in 1..ConditionalSharedCount :
                              Arithmetic!EveryRenderedGuardPasses(raw.guards[slot], raw.plans[slot].count)
                    <4>. TAKE slot \in 1..ConditionalSharedCount
                    <4>columns. /\ raw.guards[slot] = ConditionalSharedTable.guards[slot]
                                 /\ raw.plans[slot].count = ConditionalSharedTable.plans[slot].count
                        BY ONLY <2>armType, (slot \in 1..ConditionalSharedCount), <1>sharedGuardColumns, SMT DEF raw
                    <4>pass. Arithmetic!EveryRenderedGuardPasses(
                                ConditionalSharedTable.guards[slot], ConditionalSharedTable.plans[slot].count)
                        BY ONLY <2>sharedPassed, (slot \in 1..ConditionalSharedCount), SMT DEF Arithmetic!RenderedAssignmentsPass
                    <4>. QED BY ONLY <4>columns, <4>pass, SMT
                <3>. QED BY ONLY <3>indices DEF Arithmetic!RenderedAssignmentsPass
        """# + "\n"
        let localFailure = input.shared == nil ? "" : #"""
                    <4>local. /\ row > ConditionalSharedCount
                              /\ ~(row <= ConditionalSharedCount)
                        <5>sharedNat. ConditionalSharedCount \in Nat
                            BY ONLY SMT DEF ConditionalSharedCount
                        <5>positive. row \in Int /\ 1 <= row
                            BY ONLY <4>row, SMT
                        <5>rejected. /\ node \in 1..raw.plans[row].count
                                      /\ ~raw.guards[row][node]
                            BY ONLY <4>node, SMT DEF Arithmetic!RenderedAssignmentFailsAt, Arithmetic!FirstRejectedRenderedGuard
                        <5>outside. row \notin 1..ConditionalSharedCount
                            <6>. SUFFICES ASSUME row \in 1..ConditionalSharedCount PROVE FALSE
                                OBVIOUS
                            <6>passes. Arithmetic!EveryRenderedGuardPasses(raw.guards[row], raw.plans[row].count)
                                BY ONLY (row \in 1..ConditionalSharedCount), <2>joinedPrefix, SMT
                                    DEF Arithmetic!RenderedAssignmentsPass
                            <6>guard. raw.guards[row][node]
                                BY ONLY <5>rejected, <6>passes, SMT DEF Arithmetic!EveryRenderedGuardPasses
                            <6>. QED BY ONLY <5>rejected, <6>guard, PTL
                        <5>. QED BY ONLY <5>sharedNat, <5>positive, <5>outside, SMT
        """# + "\n"
        let selectedProbeOwner = input.shared == nil ? "" : #"""
                    <4>nonshared. arm # 0
                        <5>coordinates. /\ ConditionalProbePositions[p][1] = arm
                                         /\ ConditionalProbePositions[p][2] = row
                            BY ONLY <4>probe, IsaM("simp"), SMT
                        <5>sharedCoordinate. ConditionalProbePositions[p][1] = 0 <=>
                                               ConditionalProbePositions[p][2] <= ConditionalSharedCount
                            BY ONLY (p \in DOMAIN ConditionalProbePositions), <1>probeReach, Zenon
                        <5>later. ~(row <= ConditionalSharedCount)
                            BY ONLY <4>local
                        <5>. QED BY ONLY <5>coordinates, <5>sharedCoordinate, <5>later, Zenon
        """# + "\n"
        let prefixMatch = input.shared == nil ? "" : "<2>prefix, "
        let prefixProbeActual = input.shared == nil ? "" : "<2>prefix, <4>nonshared, "
        let localMatch = input.shared == nil ? "" : "<4>local, "
        let positionMatch = input.shared == nil ? "" : ", ConditionalJoinedProbePosition, ConditionalSharedCount"
        let probePath = input.shared == nil ? "" : ", ConditionalProbeTable, ConditionalProbeCount"
        let probePrefix = input.shared == nil ? "" : ", ConditionalProbeFailurePrefix, ConditionalProbeOrigins, ConditionalFailurePrefix"
        let probeOrigin = ", ConditionalAssignmentOrigins, ConditionalIntegerPosition, ConditionalIntegerPositions"
            + (input.shared == nil ? "" : ", ConditionalProbeOrigins, ConditionalProbeAssignmentPosition, ConditionalSharedIntegerPositions")
        let physicalEmptyProvers = configuredHistory ? ", IsaM(\"simp\"), SMT" : ""
        let physicalEmptyDefinitions = configuredHistory ? ", ActualConditionalHistory, ConditionalDecodeHistory" : ""
        let rawEventContext = input.shared == nil ? "" : ", ConditionalProbeOrigins, ConditionalProbeAssignmentPosition"
        let physicalSingleton = configuredHistory ? #"""
                    <4>. DEFINE origin == ConditionalAssignmentOrigins(arm)[ConditionalIntegerPosition(arm, row)]
                                event == [source |-> ConditionalEntry, action |-> ConditionalActionOrdinal, branch |-> arm - 1,
                                    site |-> origin.binding, target |-> origin.field,
                                    payload |-> ConditionalProbePayloads[p], before |-> ConditionalProbeBefore[p]]
                    <4>rawSingleton. ConditionalExportedProbe(p) = <<event>>
                        BY ONLY <4>probe, <4>fires, \#(prefixProbeActual)SMT DEF ConditionalExportedProbe, event, origin\#(rawEventContext)
                    <4>decodedSingleton. ActualConditionalHistory = <<[event EXCEPT
                        !.payload = ConditionalDecodePayload(@), !.before = ConditionalDecodePrefix(@)]>>
                        BY ONLY <4>label, <4>rawSingleton, ConditionalDecodeSingletonHistory, SMT
        """# + "\n" : ""
        let physicalFailure = configuredHistory ? #"""
                    <4>. DEFINE authoredEvent == [source |-> ConditionalEntry, action |-> ConditionalActionOrdinal,
                        branch |-> arm - 1, site |-> origin.binding, target |-> origin.field,
                        payload |-> terminal.failure.payload, before |-> ConditionalFailurePrefix(arm, row, terminal.completed)]
                    <4>decodedFields. [event EXCEPT !.payload = ConditionalDecodePayload(@),
                            !.before = ConditionalDecodePrefix(@)] = authoredEvent
                        BY ONLY <4>data, IsaM("simp"), SMT DEF event, authoredEvent
                    <4>actualEvent. ActualConditionalHistory = <<authoredEvent>>
                        BY ONLY <4>decodedSingleton, <4>decodedFields, Zenon
                    <4>failureShape. /\ terminal.failure.site = row
                                      /\ DOMAIN terminal.failure = {"before", "site", "payload"}
                        BY ONLY <4>result, IsaM("simp"), SMT DEF Arithmetic!RenderedAssignmentFailure
                    <4>nonempty. terminal.failure # <<>>
                        BY ONLY <4>failureShape, EmptySeq, IsaM("simp"), SMT
                    <4>sourceLabel. ConditionalSourceHistory =
                            ConditionalLabeledFailure(arm, row, terminal.failure.payload, terminal.completed)
                        BY ONLY \#(prefixPassed)<4>failureShape, <4>nonempty, IsaM("simp"), SMT
                            DEF ConditionalSourceHistory, ConditionalOrderedFailure, arm, terminal
                    <4>sourceEvent. ConditionalLabeledFailure(arm, row, terminal.failure.payload, terminal.completed)
                            = <<authoredEvent>>
                        BY ONLY IsaM("simp"), SMT DEF ConditionalLabeledFailure, authoredEvent, origin
                    <4>. QED BY ONLY <4>actualEvent, <4>sourceLabel, <4>sourceEvent, Zenon
        """# : #"""
                    <4>. QED BY ONLY \#(prefixPassed)\#(prefixProbeActual)<4>label, <4>data, <4>prefix, <4>fires, <4>probe, <4>result, SMT
                        DEF ConditionalExportedProbe, ConditionalSourceHistory, arm, terminal, ConditionalOrderedFailure, ConditionalLabeledFailure,
                            Arithmetic!RenderedAssignmentFailure\#(probeOrigin)
        """#
        let physicalSteps = failureOutput != nil ? #"""
        <1>physicalHistory. ActualConditionalHistory = ConditionalSourceHistory
            <2>. DEFINE arm == ConditionalSelectedArm
                        rows == ConditionalIntegerRows(arm)
                        raw == ConditionalIntegerTable(arm)
                        last == Len(rows)
                        terminal == ConditionalIntegerTerminal(arm)
            <2>input. /\ Arithmetic!SupportedAssignmentList(rows)
                      /\ Arithmetic!RenderedAssignmentInventory(rows, ConditionalBefore, raw)
                BY ONLY <1>selector, <1>integerRows, <1>integerInventory, SMT DEF arm, rows, raw
            <2>reached. Arithmetic!RenderedAssignmentHistoryAt(rows, ConditionalBefore, raw, ConditionalIntegerRun(arm), last)
                BY ONLY <1>selector, <1>integerOutcomes DEF arm, rows, raw, last
        \#(selectedPrefix)    <2>physical. ActualConditionalHistory = ConditionalSourceHistory
                <3>pass. CASE Arithmetic!RenderedAssignmentsPass(raw, last)
                    <4>empty. terminal.failure = <<>>
                        BY ONLY <3>pass, <2>reached, SMT DEF Arithmetic!RenderedAssignmentHistoryAt, ConditionalIntegerTerminal, rows, last, terminal
                    <4>disabled. \A p \in DOMAIN ConditionalProbePositions : ~ConditionalProbeGuards[p]
                        BY ONLY <3>pass, \#(prefixMatch)<1>probeReach, SMT DEF arm, rows, raw, last,
                            Arithmetic!RenderedAssignmentsPass, Arithmetic!RenderedAssignmentFailsAt,
                            Arithmetic!FirstRejectedRenderedGuard, Arithmetic!EveryRenderedGuardPasses\#(probePath)
                    <4>. QED BY ONLY \#(prefixPassed)<4>empty, <4>disabled, <1>probeNone\#(physicalEmptyProvers)
                        DEF ConditionalOrderedFailure, ConditionalSourceHistory, arm, terminal\#(physicalEmptyDefinitions)
                <3>fail. CASE ~Arithmetic!RenderedAssignmentsPass(raw, last)
                    <4>first. \E row \in 1..last : \E node \in 1..raw.plans[row].count :
                                      Arithmetic!RenderedAssignmentFailsAt(raw, last, row, node)
                        BY ONLY <3>fail, <2>input, Arithmetic!WholeGuardTableHasAnExactFirstFailureSite, SMT DEF last
                    <4>row. PICK row \in 1..last : \E node \in 1..raw.plans[row].count :
                                    Arithmetic!RenderedAssignmentFailsAt(raw, last, row, node)
                        BY ONLY <4>first, Zenon
                    <4>node. PICK node \in 1..raw.plans[row].count :
                                    Arithmetic!RenderedAssignmentFailsAt(raw, last, row, node)
                        BY ONLY <4>row, Zenon
                    <4>result. /\ raw.plans[row].kinds[node] = "add"
                                /\ terminal.failure = Arithmetic!RenderedAssignmentFailure(rows, ConditionalBefore, raw, row, node)
                                /\ terminal.completed = Arithmetic!HistoryPrefix(raw.roots, row - 1)
                        BY ONLY <4>row, <4>node, <2>reached, SMT DEF Arithmetic!RenderedAssignmentHistoryAt, ConditionalIntegerTerminal, rows, last, terminal
        \#(localFailure)            <4>probe. PICK p \in DOMAIN ConditionalProbePositions :
                                       ConditionalProbePositions[p] = <<arm, row, node>>
                        BY ONLY <4>row, <4>node, <4>result, \#(localMatch)<1>selector, <1>probeInventory, SMT DEF arm, rows, raw, last\#(positionMatch)
        \#(selectedProbeOwner)            <4>fires. ConditionalProbeGuards[p]
                        BY ONLY <4>probe, <4>node, \#(prefixProbeActual)<1>probeReach, SMT DEF arm, rows, raw, last\#(probePath)
                    \#(projectionLabel)
                    <4>data. /\ \#(projectedPayload) = terminal.failure.payload
                               /\ \#(projectedPrefix) = ConditionalFailurePrefix(arm, row, terminal.completed)
                        BY ONLY <4>probe, <4>fires, <4>result, \#(prefixProbeActual)<1>probeValues, SMT DEF rows, raw\#(probePath)\#(probePrefix)
                    <4>prefix. LET positions == ConditionalIntegerPositions[arm]
                                   source == ConditionalSourceRows[arm].evaluation
                                   values == Arithmetic!MixedAssignmentPrefixValues(source, terminal.completed,
                                                                                      positions[row] - 1)
                               IN /\ DOMAIN values = 1..(positions[row] - 1)
                                  /\ \A i \in DOMAIN values : source[i].kind = "integer" =>
                                         source[i].slot \in DOMAIN terminal.completed
                        <5>rowDomain. DOMAIN rows = 1..last
                            BY ONLY <2>input, SMT DEF Arithmetic!SupportedAssignmentList, last
                        <5>order. /\ Arithmetic!MixedAssignmentOrder(ConditionalSourceRows[arm].evaluation,
                                                                     ConditionalIntegerPositions[arm])
                                  /\ DOMAIN ConditionalIntegerPositions[arm] = DOMAIN rows
                            BY ONLY <1>selector, <1>mixedOrder, SMT DEF arm, rows
                        <5>position. row \in DOMAIN ConditionalIntegerPositions[arm]
                            BY ONLY <4>row, <5>rowDomain, <5>order, Zenon
                        <5>completedDomain. DOMAIN terminal.completed = 1..(row - 1)
                            <6>prefixDomain. DOMAIN Arithmetic!HistoryPrefix(raw.roots, row - 1) = 1..(row - 1)
                                BY ONLY IsaM("simp"), SMT DEF Arithmetic!HistoryPrefix
                            <6>. QED BY ONLY <4>result, <6>prefixDomain, Zenon
                        <5>scope. /\ arm \in ConditionalArms
                                   /\ row \in DOMAIN ConditionalIntegerPositions[arm]
                                   /\ Arithmetic!MixedAssignmentOrder(ConditionalSourceRows[arm].evaluation,
                                                                        ConditionalIntegerPositions[arm])
                                   /\ DOMAIN terminal.completed = 1..(row - 1)
                            BY ONLY <1>selector, <5>order, <5>position, <5>completedDomain, Zenon DEF arm
                        <5>. QED BY ONLY <5>scope, Arithmetic!PrecedingMixedOccurrencesUseOnlyCompletedIntegers, SMT
        \#(physicalSingleton)\#(physicalFailure)
                <3>. QED BY ONLY <3>pass, <3>fail, SMT
            <2>. QED BY ONLY <2>physical
        """# + "\n" : #"""
        <1>totalArms. \A arm \in ConditionalArms : ConditionalIntegerTerminal(arm).failure = <<>>
            <2>. TAKE arm \in ConditionalArms
            <2>. DEFINE rows == ConditionalIntegerRows(arm)
                        raw == ConditionalIntegerTable(arm)
                        last == Len(rows)
            <2>count. last = IF arm = 1 THEN \#(arms[0].integerCaptures.count) ELSE \#(arms[1].integerCaptures.count)
                BY ONLY (arm \in ConditionalArms), <1>integerRows, SMT DEF last, rows
            <2>pass. Arithmetic!RenderedAssignmentsPass(raw, last)
                BY ONLY (arm \in ConditionalArms), <1>shape, <2>count, SMT
                    DEF raw, ConditionalIntegerTable, \#(evaluatedTables),
                        Arithmetic!RenderedAssignmentsPass, Arithmetic!EveryRenderedGuardPasses
            <2>. QED BY ONLY (arm \in ConditionalArms), <1>integerOutcomes, <2>pass, SMT
                DEF rows, raw, last, ConditionalIntegerTerminal, Arithmetic!RenderedAssignmentHistoryAt
        <1>total. ConditionalIntegerTerminal(ConditionalSelectedArm).failure = <<>>
            BY ONLY <1>selector, <1>totalArms
        <1>totalHistories. /\ ConditionalSourceHistory = <<>>
                           /\ ConditionalNativeHistory(TRUE) = <<>>
            BY ONLY \#(prefixPassed)<1>total, <1>nativeHistory, SMT DEF ConditionalSourceHistory, ConditionalOrderedFailure
        """# + "\n"
        let successorSteps = #"""
        <1>finalRoutes. \A arm \in ConditionalArms :
                          ConditionalPhysicalRoutes(arm) = ConditionalSourceRows[arm].finalRoutes
            BY ONLY <1>shape, IsaM("simp"), SMT DEF ConditionalPhysicalRoutes, ConditionalPhysicalRouteTable, ConditionalSourceRows
        <1>step. ConditionalPhysicalStep <=> ConditionalSourceStep
            <2>. DEFINE arm == ConditionalSelectedArm
                        rows == ConditionalIntegerRows(arm)
                        raw == ConditionalIntegerTable(arm)
                        last == Len(rows)
                        terminal == ConditionalIntegerTerminal(arm)
            <2>reached. Arithmetic!RenderedAssignmentHistoryAt(rows, ConditionalBefore, raw, ConditionalIntegerRun(arm), last)
                BY ONLY <1>selector, <1>integerOutcomes DEF arm, rows, raw, last
            <2>input. /\ Arithmetic!SupportedAssignmentList(rows)
                      /\ Arithmetic!RenderedAssignmentInventory(rows, ConditionalBefore, raw)
                BY ONLY <1>selector, <1>integerRows, <1>integerInventory, SMT DEF arm, rows, raw
            <2>length. last = IF arm = 1 THEN \#(arms[0].integerCaptures.count) ELSE \#(arms[1].integerCaptures.count)
                BY ONLY <1>selector, <1>integerRows, SMT DEF arm, last, rows
            <2>pass. CASE Arithmetic!RenderedAssignmentsPass(raw, last)
                <3>captured. /\ terminal.failure = <<>>
                             /\ terminal.completed = Arithmetic!HistoryPrefix(raw.roots, last)
                    BY ONLY <2>pass, <2>reached, SMT
                        DEF terminal, ConditionalIntegerTerminal, arm, last, rows, Arithmetic!RenderedAssignmentHistoryAt
                <3>rootFrame. /\ DOMAIN raw.roots = 1..last
                               /\ raw.roots = [i \in DOMAIN raw.roots |-> raw.roots[i]]
                    <4>first. CASE arm = 1
                        BY ONLY <4>first, <2>length, SMT DEF raw, ConditionalIntegerTable, \#(tables[0]), \#(tables[0])Values
                    <4>second. CASE arm = 2
                        BY ONLY <4>second, <2>length, SMT DEF raw, ConditionalIntegerTable, \#(tables[1]), \#(tables[1])Values
                    <4>. QED BY ONLY <4>first, <4>second, <1>selector, <1>shape, SMT DEF arm
                <3>complete. terminal.completed = raw.roots
                    BY ONLY <3>captured, <3>rootFrame, SMT DEF Arithmetic!HistoryPrefix
                <3>successor. Arithmetic!CopyMaterializedState(ConditionalStateKeys, ConditionalStateBefore,
                    ConditionalEvaluationValues(ConditionalSourceRows[arm].evaluation, raw.roots), ConditionalPhysicalRoutes(arm)) =
                        ConditionalSourceSuccessor(arm, terminal)
                    BY ONLY <3>complete, <1>selector, <1>finalRoutes, SMT DEF arm, ConditionalSourceSuccessor
                <3>. QED BY ONLY \#(prefixPassed)<2>pass, <2>length, <3>captured, <3>successor, <1>tableStep, SMT
                    DEF ConditionalTableStep, ConditionalSourceStep, ConditionalOrderedStep, arm, raw
            <2>fail. CASE ~Arithmetic!RenderedAssignmentsPass(raw, last)
                <3>position. PICK row \in 1..last : \E node \in 1..raw.plans[row].count :
                                      Arithmetic!RenderedAssignmentFailsAt(raw, last, row, node)
                    BY ONLY <2>fail, <2>input, Arithmetic!WholeGuardTableHasAnExactFirstFailureSite, SMT DEF last
                <3>node. PICK node \in 1..raw.plans[row].count : Arithmetic!RenderedAssignmentFailsAt(raw, last, row, node)
                    BY ONLY <3>position, Zenon
                <3>failure. terminal.failure # <<>>
                    BY ONLY <3>position, <3>node, <2>reached, SMT DEF terminal, rows, last, ConditionalIntegerTerminal,
                        Arithmetic!RenderedAssignmentHistoryAt, Arithmetic!RenderedAssignmentFailure
                <3>. QED BY ONLY \#(prefixPassed)<2>fail, <3>failure, <2>length, <1>tableStep, SMT
                    DEF ConditionalTableStep, ConditionalSourceStep, ConditionalOrderedStep, arm, last, terminal, raw
            <2>. QED BY ONLY \#(prefixPassed)<2>pass, <2>fail, SMT
        <1>authoredCommit. \A arm \in ConditionalArms :
            LET terminal == ConditionalIntegerTerminal(arm)
            IN terminal.failure = <<>> =>
                ConditionalSourceSuccessor(arm, terminal) = ConditionalAuthoredCommit(arm, terminal)
            <2>. TAKE arm \in ConditionalArms
            <2>. DEFINE row == ConditionalSourceRows[arm]
                        rows == ConditionalIntegerRows(arm)
                        terminal == ConditionalIntegerTerminal(arm)
                        history == ConditionalIntegerRun(arm)
                        positions == ConditionalIntegerPositions[arm]
                        values == ConditionalEvaluationValues(row.evaluation, terminal.completed)
            <2>ready. /\ Arithmetic!SupportedAssignmentList(rows) /\ Len(rows) \in Nat
                       /\ Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, rows, history)
                       /\ DOMAIN positions = DOMAIN rows
                       /\ Arithmetic!MixedAssignmentOrder(row.evaluation, positions)
                BY ONLY (arm \in ConditionalArms), <1>mixedOrder, <1>integerRows, <1>integerRuns, SMT
                    DEF row, rows, positions, history, Arithmetic!SupportedAssignmentList
            <2>layout. /\ Len(row.targets) \in Nat /\ DOMAIN row.targets = DOMAIN row.evaluation
                        /\ Len(row.targets) = Len(row.evaluation)
                        /\ Arithmetic!MixedAssignmentCommitRoutes(ConditionalStateKeys, row.targets, row.finalRoutes, row.finalWriters)
                <3>arms. arm = 1 \/ arm = 2
                    BY ONLY (arm \in ConditionalArms), <1>shape, SMT
                \#(commitLayoutProof)
                <3>. QED BY ONLY <3>arms, <3>arm1, <3>arm2, PTL
            <2>prefix. Arithmetic!AssignmentPrefixMeaning(ConditionalBefore, rows, history, Len(rows))
                BY ONLY <2>ready, <1>integerEntry, Arithmetic!OrderedAssignmentHistoriesRetainTheExactFirstFailurePrefix, SMT
            <2>typed. terminal.completed \in Seq(ConditionalIntValues)
                BY ONLY <2>ready, SMT DEF terminal, ConditionalIntegerTerminal, history, rows, ConditionalIntValues,
                    Arithmetic!AssignmentListHistory, Arithmetic!AssignmentPrefixStates, Arithmetic!AssignmentIntValues
            <2>complete. terminal.failure = <<>> => DOMAIN terminal.completed = DOMAIN positions
                BY ONLY <2>typed, <2>prefix, <2>ready, LenProperties, SMT
                    DEF terminal, ConditionalIntegerTerminal, history, rows,
                        Arithmetic!AssignmentPrefixMeaning, Arithmetic!SupportedAssignmentList
            <2>values. values = Arithmetic!MixedAssignmentPrefixValues(row.evaluation, terminal.completed, Len(row.targets))
                BY ONLY <2>layout, <2>ready, IsaM("simp"), SMT DEF values, ConditionalEvaluationValues,
                    Arithmetic!MixedAssignmentOrder, Arithmetic!MixedAssignmentPrefixValues
            <2>success. ASSUME terminal.failure = <<>>
                PROVE ConditionalSourceSuccessor(arm, terminal) = ConditionalAuthoredCommit(arm, terminal)
                <3>bounds. /\ \#(TLAValue.int(Int.min)) \in Int
                           /\ \#(TLAValue.int(Int.max)) \in Int
                           /\ \#(TLAValue.int(Int.min)) <= -2000000000
                           /\ 2000000000 <= \#(TLAValue.int(Int.max))
                    BY ONLY SMT
                <3>. DEFINE count == Len(row.targets)
                            emitted == Arithmetic!CopyMaterializedState(ConditionalStateKeys, ConditionalStateBefore, values, row.finalRoutes)
                            authored == Arithmetic!MixedAssignmentSourceCommit(ConditionalStateKeys, ConditionalStateBefore,
                                            row.targets, row.evaluation, terminal.completed)
                <3>count. count \in Nat /\ count \in 0..Len(row.targets)
                    BY ONLY <2>layout, SMT DEF count
                <3>keys. /\ DOMAIN emitted = ConditionalStateKeys /\ DOMAIN authored = ConditionalStateKeys
                    BY ONLY IsaM("simp") DEF emitted, authored, Arithmetic!CopyMaterializedState, Arithmetic!MixedAssignmentSourceCommit
                <3>pointwise. \A key \in ConditionalStateKeys : emitted[key] = authored[key]
                    <4>. TAKE key \in ConditionalStateKeys
                    <4>. DEFINE chosen == Arithmetic!DirectCopyRoutes(ConditionalStateKeys, row.targets)[count][key]
                    <4>writer. /\ Arithmetic!LastDirectCopy(row.targets, count, key, row.finalWriters[key])
                               /\ row.finalRoutes[key] = Arithmetic!DirectCopyReference(key, row.finalWriters[key])
                        BY ONLY <2>layout, (key \in ConditionalStateKeys), SMT DEF count, Arithmetic!MixedAssignmentCommitRoutes
                    <4>route. chosen = Arithmetic!DirectCopyReference(key, row.finalWriters[key])
                        BY ONLY <3>bounds, <3>count, <4>writer, (key \in ConditionalStateKeys),
                            Arithmetic!RecordedWriterSuppliesTheProjectedRead, SMT DEF chosen
                    <4>source. authored[key] = Arithmetic!CopyReferenceValue(ConditionalStateBefore, values, chosen)
                        BY ONLY <2>values, <3>count, (key \in ConditionalStateKeys), SMT
                            DEF authored, chosen, count, Arithmetic!MixedAssignmentSourceCommit,
                                Arithmetic!DirectCopyRoutes, Arithmetic!DirectCopyReference, Arithmetic!CopyReferenceValue
                    <4>physical. emitted[key] = Arithmetic!CopyReferenceValue(ConditionalStateBefore, values, row.finalRoutes[key])
                        BY ONLY (key \in ConditionalStateKeys), IsaM("simp") DEF emitted, Arithmetic!CopyMaterializedState
                    <4>. QED BY ONLY <4>writer, <4>route, <4>source, <4>physical, SMT
                <3>commit. emitted = authored
                    BY ONLY <3>keys, <3>pointwise, IsaM("(auto intro!: fcnCong)")
                        DEF emitted, authored, Arithmetic!CopyMaterializedState, Arithmetic!MixedAssignmentSourceCommit
                <3>. QED BY ONLY <3>commit DEF ConditionalSourceSuccessor, ConditionalAuthoredCommit, row, values, emitted, authored
            <2>. QED BY ONLY <2>success DEF terminal
        <1>certified. ConditionalObservationUsesOrderedRows
            <2>. DEFINE arm == ConditionalSelectedArm
                        rows == ConditionalIntegerRows(arm)
            <2>prefixMeaning. ConditionalIntegerTerminal(arm).failure # <<>> =>
                Arithmetic!MixedAssignmentFailureMeaning(rows, ConditionalIntegerRun(arm),
                    ConditionalSourceRows[arm].evaluation, ConditionalIntegerPositions[arm],
                    ConditionalAssignmentOrigins(arm), Len(rows))
                BY ONLY <1>selector, <1>mixedOrder, <1>integerRows, <1>integerEntry, <1>integerRuns,
                    Arithmetic!MixedAssignmentHistoryLiftsTheExactFirstFailurePrefix, SMT
                    DEF arm, rows, ConditionalIntegerTerminal, Arithmetic!SupportedAssignmentList
            <2>exists. \E history :
        \#(selectedHistoryBody)
                <3>. WITNESS ConditionalIntegerRun(arm)
        """# + "\n"
        let certification = failureOutput != nil ? #"""
                <3>. QED BY ONLY <1>authoredCommit, <2>prefixMeaning, \#(prefixPassed)<1>selector, <1>integerRuns, <1>physicalHistory, <1>nativeHistory, <1>step, <1>nativeSuccess, SMT
                    DEF ConditionalIntegerTerminal, ConditionalSourceHistory, ConditionalSourceStep, arm, rows
            <2>. QED BY ONLY <2>exists, \#(prefixPassed)SMT DEF ConditionalObservationUsesOrderedRows, arm, rows
        """# : #"""
                <3>. QED BY ONLY <1>authoredCommit, <2>prefixMeaning, \#(prefixPassed)<1>selector, <1>integerRuns, <1>total, <1>nativeHistory, <1>step, <1>nativeSuccess, SMT
                    DEF ConditionalIntegerTerminal, ConditionalSourceStep, arm, rows
            <2>. QED BY ONLY <2>exists, \#(prefixPassed)SMT DEF ConditionalObservationUsesOrderedRows, arm, rows
        """#
        let definitions = rowDefinitions + prefixDefinitions + probeDefinitions + routeDefinitions
        if input.shared != nil {
            return (native.rowDefinitions, definitions, rowSteps + beforeSelection + probeSteps + sharedFailureSteps + "\n",
                    native.selectedSteps + "\n" + physicalSteps + successorSteps + certification)
        }
        return (native.rowDefinitions, definitions, "", rowSteps + probeSteps + native.steps + "\n" + physicalSteps + successorSteps + certification)
    }

    private static func conditionalTypePreservationProof(_ arms: [ConditionalOverflowArm], sharedPrefix: Bool,
                                                         configuredIntegers: Bool) -> String {
        if configuredIntegers {
            return #"""
            LOCAL THEOREM ConditionalSourceStepPreservesType ==
                ASSUME ConditionalTypedState, ConditionalSourceStep
                PROVE ConditionalTypedState'
            BY ONLY ConditionalSourceStep, SMT DEF ConditionalSourceStep, ConditionalOrderedStep
            """#
        }
        let counts = arms.map { $0.integerCaptures.count }
        let roleCases = arms.indices.map { index in
            let arm = index + 1
            return #"""
            <2>arm\#(arm). CASE arm = \#(arm)
                BY ONLY <2>arm\#(arm), <1>count, EmptySeq, SeqDef, IsaM("auto"), SMT
                    DEF evaluation, routes, row, ConditionalSourceRows, ConditionalStateKeys, ConditionalLayoutIntKeys
            """#
        }.joined(separator: "\n        ")
        let roleFacts = arms.indices.map { "<2>arm\($0 + 1)" }.joined(separator: ", ")
        let reachedArm = sharedPrefix ? #"""
        <1>prefixPass. ConditionalSharedTerminal.failure = <<>>
            BY ONLY ConditionalSourceStep, SMT DEF ConditionalSourceStep
        """# + "\n" : ""
        let armDefinitions = sharedPrefix
            ? "ConditionalSourceDecision, ConditionalArmAt"
            : "ConditionalArmFor"
        let reach = sharedPrefix ? "<1>prefixPass, " : ""
        return #"""
        LOCAL THEOREM ConditionalSourceStepPreservesType ==
            ASSUME ConditionalTypedState, ConditionalSourceStep
            PROVE ConditionalTypedState'
        PROOF
        <1>. DEFINE arm == ConditionalSelectedArm
                    rows == ConditionalIntegerRows(arm)
                    last == Len(rows)
                    history == ConditionalIntegerRun(arm)
                    terminal == ConditionalIntegerTerminal(arm)
                    row == ConditionalSourceRows[arm]
                    completed == terminal.completed
                    evaluation == row.evaluation
                    routes == row.finalRoutes
                    captures == ConditionalEvaluationValues(evaluation, completed)
                    values(key) == IF key \in ConditionalLayoutIntKeys THEN ConditionalIntValues ELSE BOOLEAN
        \#(reachedArm)<1>arm. arm = 1 \/ arm = 2
            BY ONLY \#(reach)SMT DEF arm, ConditionalSelectedArm, \#(armDefinitions)
        <1>count. last = IF arm = 1 THEN \#(counts[0]) ELSE \#(counts[1])
            BY ONLY <1>arm, ConditionalFirstIntegerSourceAssignmentsAreSupported,
                ConditionalSecondIntegerSourceAssignmentsAreSupported, SMT DEF rows, last, ConditionalIntegerRows
        <1>supported. Arithmetic!SupportedAssignmentList(rows)
            BY ONLY <1>arm, ConditionalFirstIntegerSourceAssignmentsAreSupported,
                ConditionalSecondIntegerSourceAssignmentsAreSupported, SMT DEF rows, ConditionalIntegerRows
        <1>history. Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, rows, history)
            BY ONLY ConditionalTypedState, \#(reach)ConditionalSelectedSourceHistoryIsCertified DEF arm, rows, history
        <1>keys. ConditionalIntKeys = ConditionalLayoutIntKeys
            BY ONLY SMT DEF ConditionalIntKeys, ConditionalLayoutIntKeys
        <1>entry. ConditionalBefore \in Arithmetic!AssignmentBindings
            BY ONLY ConditionalTypedState, <1>keys, SMT DEF ConditionalTypedState, ConditionalBefore,
                ConditionalLayoutIntKeys, ConditionalIntValues, Arithmetic!AssignmentBindings, Arithmetic!AssignmentIntValues
        <1>transition. /\ terminal.failure = <<>>
                       /\ ConditionalStateAfter = Arithmetic!CopyMaterializedState(
                              ConditionalStateKeys, ConditionalStateBefore, captures, routes)
            BY ONLY ConditionalSourceStep DEF ConditionalSourceStep, ConditionalOrderedStep, ConditionalSourceSuccessor,
                arm, terminal, row, completed, evaluation, routes, captures
        <1>terminal. terminal \in Arithmetic!AssignmentPrefixStates
            BY ONLY <1>count, <1>history, SMT DEF terminal, history, last, ConditionalIntegerTerminal,
                Arithmetic!AssignmentListHistory
        <1>completed. completed \in Seq(ConditionalIntValues)
            BY ONLY <1>terminal, SMT DEF completed, Arithmetic!AssignmentPrefixStates,
                Arithmetic!AssignmentIntValues, ConditionalIntValues
        <1>prefix. Arithmetic!AssignmentPrefixMeaning(ConditionalBefore, rows, history, last)
            BY ONLY <1>supported, <1>entry, <1>history, <1>count,
                Arithmetic!OrderedAssignmentHistoriesRetainTheExactFirstFailurePrefix, SMT DEF last
        <1>length. Len(completed) = last
            BY ONLY <1>prefix, <1>transition, SMT DEF Arithmetic!AssignmentPrefixMeaning,
                terminal, history, last, ConditionalIntegerTerminal, completed
        <1>roles. \A key \in ConditionalStateKeys :
                routes[key] = <<"state", key>> \/
                (\E i \in DOMAIN evaluation :
                    /\ routes[key] = <<"capture", i>>
                    /\ IF key \in ConditionalLayoutIntKeys
                       THEN evaluation[i].kind = "integer" /\ evaluation[i].slot \in 1..last
                       ELSE evaluation[i].kind = "boolean" /\ evaluation[i].value \in BOOLEAN)
            \#(roleCases)
            <2>. QED BY ONLY <1>arm, \#(roleFacts), SMT
        <1>before. \A key \in ConditionalStateKeys : ConditionalStateBefore[key] \in values(key)
            BY ONLY ConditionalTypedState, SMT DEF values, ConditionalTypedState, ConditionalStateBefore,
                ConditionalLayoutIntKeys, ConditionalStateKeys
        <1>after. \A key \in ConditionalStateKeys : ConditionalStateAfter[key] \in values(key)
            <2>. TAKE key \in ConditionalStateKeys
            <2>field. ConditionalStateAfter[key] =
                Arithmetic!CopyReferenceValue(ConditionalStateBefore, captures, routes[key])
                BY ONLY (key \in ConditionalStateKeys), <1>transition, SMT DEF Arithmetic!CopyMaterializedState
            <2>. QED BY ONLY (key \in ConditionalStateKeys), <2>field, <1>roles, <1>before,
                <1>completed, <1>length, ElementOfSeq, LenProperties, SMT
                    DEF values, captures, ConditionalEvaluationValues, Arithmetic!CopyReferenceValue
        <1>. QED BY ONLY <1>after, SMT DEF values, ConditionalTypedState, ConditionalStateAfter,
            ConditionalLayoutIntKeys, ConditionalStateKeys
        """#
    }

    private static func configuredConditionalInitialProof(
        _ fields: [(String, AuthoredCopySyntax.ConditionalInput.Initializer)]
    ) throws -> (predicate: String, proof: String) {
        var authored = ["ConditionalTypedState"]
        var rawFacts: [String] = []
        var guards: [String] = []
        var fieldsProof: [String] = []
        var fieldLabels: [String] = []
        var guardLabels: [String] = []
        for (index, field) in fields.enumerated() {
            let (name, initial) = field
            let fieldLabel = "<2>field\(index + 1)"
            let decoded = initial.predicate(for: initial.type == .int ? "ConfiguredDecode(\(name))" : name)
            authored.append(decoded)
            if initial.type != .int {
                rawFacts.append(decoded)
                continue
            }
            let values: [TLAValue]
            let isSet: Bool
            if case .set(let members) = initial.literal {
                values = members.sorted { $0.description.utf8.lexicographicallyPrecedes($1.description.utf8) }
                isSet = true
            } else {
                values = [initial.literal]
                isSet = false
            }
            let words = try values.map { value -> String in
                guard case .int(let integer) = value else { throw InitialFailureEvidenceError.unsupportedGeneratedOutput }
                return ConfiguredInt64.literal(integer)
            }
            let raw = isSet ? "\(name) \\in {\(words.joined(separator: ", "))}" : "\(name) = \(words[0])"
            let literals = zip(words, values).enumerated().map { position, pair in
                #"""
                    <3>word\#(position + 1). /\ \#(pair.0) \in ConfiguredValues
                                 /\ ConfiguredDecode(\#(pair.0)) = \#(pair.1)
                        BY ONLY SMT DEF ConfiguredValues, ConfiguredHigh, ConfiguredLimb, ConfiguredDecode
                """#
            }.joined(separator: "\n")
            let facts = words.indices.map { "<3>word\($0 + 1)" }
            let factsPrefix = facts.isEmpty ? "" : facts.joined(separator: ", ") + ", "
            rawFacts.append(raw)
            fieldLabels.append(fieldLabel)
            let guardLabel = "<2>range\(index + 1)"
            guards.append("ConfiguredPhysicalInRange(\(name))")
            guardLabels.append(guardLabel)
            fieldsProof.append(#"""
                \#(fieldLabel). (\#(raw)) <=> (\#(name) \in ConfiguredValues /\ \#(decoded))
                \#(literals)
                    <3>forward. (\#(raw)) => (\#(name) \in ConfiguredValues /\ \#(decoded))
                        BY ONLY \#(factsPrefix)SMT
                    <3>reverse. (\#(name) \in ConfiguredValues /\ \#(decoded)) => (\#(raw))
                        BY ONLY \#(factsPrefix)ConfiguredDecodeIsInjective, SMT
                    <3>. QED BY ONLY <3>forward, <3>reverse, PTL
                \#(guardLabel). (\#(raw)) => ConfiguredPhysicalInRange(\#(name))
                    <3>canonical. (\#(raw)) => \#(name) \in ConfiguredValues
                        BY ONLY \#(fieldLabel), PTL
                    <3>shape. (\#(raw)) => \#(name) \in STRING \X Int \X Int \X Int \X Int
                        BY ONLY <3>canonical, SMT DEF ConfiguredValues, ConfiguredHigh, ConfiguredLimb
                    <3>. QED BY ONLY <3>canonical, <3>shape, ConfiguredPhysicalRangeTestsCanonicalLimbs, SMT
                """#)
        }
        let rawPredicate = rawFacts.joined(separator: " /\\ ")
        let rawWithGuards = (rawFacts + guards).joined(separator: " /\\ ")
        let guardFacts = guardLabels.joined(separator: ", ")
        let fieldFacts = fieldLabels.joined(separator: ", ")
        let proof = #"""
        <1>initial. Init <=> ConditionalSourceInit
        \#(fieldsProof.joined(separator: "\n"))
            <2>emitted. Init <=> (\#(rawWithGuards))
                BY ONLY SMT DEF Init, ConfiguredPhysicalInRange
            <2>guarded. (\#(rawWithGuards)) <=> (\#(rawPredicate))
                BY ONLY \#(guardFacts), PTL
            <2>authored. (\#(rawPredicate)) <=> ConditionalSourceInit
                BY ONLY \#(fieldFacts), SMT DEF ConditionalSourceInit, ConditionalTypedState
            <2>. QED BY ONLY <2>emitted, <2>guarded, <2>authored, PTL

        """#
        return (authored.joined(separator: " /\\ "), proof)
    }

    private static func conditionalConfiguredProof(name: String, actionProof: String, cfgProof: String,
                                                   initialPredicate: String?, configuredInitialProof: String?,
                                                   actionLayout: CompiledActionLayout,
                                                   authoredLabel: TLAValue, nativeAction: NativeConditionalActionOutput,
                                                   sendBindingModule: String, observesFailures: Bool, sharedPrefix: Bool,
                                                   descriptors: [ConditionalOverflowArm], configuredIntegers: Bool) -> String {
        let initName = initialPredicate == nil ? "Init" : "ConditionalSourceInit"
        let initDefinition = initialPredicate.map { "ConditionalSourceInit == \($0)\n" } ?? ""
        let initClaim = initialPredicate == nil ? "" : "    /\\ (Init <=> ConditionalSourceInit)\n"
        let initProof = initialPredicate == nil ? "" : configuredInitialProof ?? "<1>initial. Init <=> ConditionalSourceInit\n    BY ONLY SMT DEF Init, ConditionalSourceInit\n"
        let initFact = initialPredicate == nil ? "" : "<1>initial, "
        let typedClaims = initialPredicate == nil ? "" : #"""
            /\ (Spec => []ConditionalTypedState)
            /\ (ConditionalConfiguredBehavior => []ConditionalTypedState)

        """#
        let typeFacts = initialPredicate == nil ? "" : "<1>modelTyped, <1>sourceTyped, "
        let behaviorStatement = initialPredicate == nil
            ? "[]ConditionalTypedState => (Spec <=> ConditionalConfiguredBehavior)"
            : "Spec <=> ConditionalConfiguredBehavior"
        let typeProof = initialPredicate == nil ? "" : conditionalTypePreservationProof(descriptors,
            sharedPrefix: sharedPrefix, configuredIntegers: configuredIntegers) + "\n\n"
        let invariantProof = initialPredicate == nil ? "" : #"""
        <1>initialType. ConditionalSourceInit => ConditionalTypedState
            \#(configuredInitialProof == nil ? "BY ONLY SMT DEF ConditionalSourceInit, ConditionalTypedState, ConditionalIntValues" : "BY ONLY PTL DEF ConditionalSourceInit")
        <1>stutterType. ConditionalTypedState /\ UNCHANGED vars => ConditionalTypedState'
            BY ONLY SMT DEF ConditionalTypedState, vars
        <1>sourceStepType. ConditionalTypedState /\ [ConditionalSourceStep]_vars => ConditionalTypedState'
            BY ONLY <1>stutterType, ConditionalSourceStepPreservesType, PTL
        <1>modelStepType. ConditionalTypedState /\ [Next]_vars => ConditionalTypedState'
            BY ONLY <1>stuttering, <1>sourceStepType, PTL
        <1>modelTyped. Spec => []ConditionalTypedState
            BY ONLY <1>initial, <1>initialType, <1>spec, <1>modelStepType, PTL
        <1>sourceTyped. ConditionalConfiguredBehavior => []ConditionalTypedState
            BY ONLY <1>initialType, <1>sourceStepType, PTL DEF ConditionalConfiguredBehavior

        """#
        let observations = observesFailures ? #"""
                  /\ (ConditionalSelectedEvaluationCheck <=> ConditionalSourceHistory = <<>>)
                  /\ (ConditionalSelectedEvaluationCheck <=> ActualConditionalHistory = <<>>)
                  /\ (ConditionalSelectedEvaluationCheck <=> ConditionalNativeHistory(TRUE) = <<>>)
        """# + "\n" : #"""
                  /\ ConditionalSourceHistory = <<>>
                  /\ ConditionalNativeHistory(TRUE) = <<>>
        """# + "\n"
        let selection = observesFailures
            ? "NormalOrderedRHSCFGSelectsSpecDeadlockAndEvaluationChecking"
            : "NormalOrderedRHSCFGSelectsSpecAndDeadlock"
        let failedBeforeChoice = sharedPrefix ? #"""
            IF ConditionalSharedTerminal.failure # <<>> THEN
                [kind |-> "evaluationFailure", current |-> ConditionalSnapshot(ConditionalStateBefore),
                 value |-> ConditionalSharedTerminal.failure.payload]
            ELSE
        """# + "\n" : ""
        let reachedPremise = sharedPrefix ? ", ConditionalSharedTerminal.failure = <<>>" : ""
        let reachedFact = sharedPrefix ? "(ConditionalSharedTerminal.failure = <<>>), " : ""
        let armFacts = sharedPrefix ? "<2>prefixPass, " : ""
        let armDefinitions = sharedPrefix ? "ConditionalSourceDecision, ConditionalArmAt" : "ConditionalArmFor"
        let sharedSend = sharedPrefix ? #"""
            <2>shared. CASE ConditionalSharedTerminal.failure # <<>>
                <3>observed. ConditionalSharedFailureObservations
                    BY ONLY ConditionalTypedState, <2>shared, ActualConditionalHistoryMatchesTheAuthoredArms, SMT
                        DEF ConditionalObservationUsesOrderedRows
                <3>sourceRun. Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore, ConditionalSharedRows, ConditionalSharedRun)
                    BY ONLY ConditionalTypedState, <2>shared, ActualConditionalHistoryMatchesTheAuthoredArms, SMT
                        DEF ConditionalObservationUsesOrderedRows
                <3>length. /\ Len(ConditionalSharedRows) = ConditionalSharedCount /\ ConditionalSharedCount \in Nat
                    BY ONLY ConditionalSharedIntegerSourceAssignmentsAreSupported, SMT
                        DEF ConditionalSharedRows, ConditionalSharedCount
                <3>reason. ConditionalSharedTerminal.failure.payload \in Arithmetic!ArithmeticFailures
                    BY ONLY <3>sourceRun, <3>length, <2>shared, SMT
                        DEF ConditionalSharedTerminal, Arithmetic!AssignmentListHistory,
                            Arithmetic!AssignmentPrefixStates, Arithmetic!AssignmentFailureEvents
                <3>queue. /\ queue.callbacks = <<>>
                          /\ queue.reasons = <<ConditionalSharedTerminal.failure.payload>>
                    BY ONLY <1>nativeQueue, <3>observed, SMT DEF queue, ConditionalSharedFailureObservations
                <3>sequences. /\ queue.callbacks \in Seq({prior})
                              /\ queue.reasons \in Seq(Arithmetic!ArithmeticFailures)
                              /\ <<>> \notin Arithmetic!ArithmeticFailures
                    BY ONLY <3>queue, <3>reason, EmptySeq, SeqDef, LenProperties, SMT
                        DEF Arithmetic!ArithmeticFailures
                <3>send. ConditionalPublicSend = outcome
                    BY ONLY <1>nativeQueue, <1>sendRoute, <3>sequences,
                        ConditionalSend!DecodedSendUsesTheFirstErrorOrCommitsExactlyOneCallback
                        DEF ConditionalPublicSend, queue, outcome, prior, binding
                <3>queueRewrite. outcome = ConditionalSend!PublicSendOutcome(binding, prior, ConditionalSendHandle,
                    queue.callbacks, <<ConditionalSharedTerminal.failure.payload>>)
                    BY ONLY <3>queue, Zenon DEF outcome
                <3>canonical. ConditionalSend!PublicSendOutcome(binding, prior, ConditionalSendHandle,
                    queue.callbacks, <<ConditionalSharedTerminal.failure.payload>>) =
                    [kind |-> "evaluationFailure", current |-> prior, value |-> ConditionalSharedTerminal.failure.payload]
                    BY ONLY ConditionalSend!EmptyAndSingletonSendQueuesHaveTheirLengths, IsaM("auto"), SMT
                        DEF ConditionalSend!PublicSendOutcome
                <3>returned. outcome =
                    [kind |-> "evaluationFailure", current |-> prior, value |-> ConditionalSharedTerminal.failure.payload]
                    BY ONLY <3>queueRewrite, <3>canonical, Zenon
                <3>authored. ConditionalSourcePublicSend =
                    [kind |-> "evaluationFailure", current |-> prior, value |-> ConditionalSharedTerminal.failure.payload]
                    BY ONLY <2>shared, IsaM("simp"), SMT DEF ConditionalSourcePublicSend, prior
                <3>. QED BY ONLY <3>send, <3>returned, <3>authored, Zenon
            <2>. SUFFICES ASSUME ConditionalSharedTerminal.failure = <<>>
                          PROVE ConditionalPublicSend = ConditionalSourcePublicSend
                BY <2>shared, SMT
            <2>prefixPass. ConditionalSharedTerminal.failure = <<>> OBVIOUS
        """# + "\n" : ""
        return #"""
        ---- MODULE \#(name) ----
        EXTENDS \#(actionProof), CallerInputPageBlock1
        LOCAL INSTANCE SequenceTheorems
        LOCAL ConditionalSend == INSTANCE \#(sendBindingModule)

        \#(cfgProof)

        \#(initDefinition)ConditionalConfiguredBehavior == \#(initName) /\ [][ConditionalSourceStep]_vars

        ConditionalSendHandle == \#(TLAValue.string(nativeAction.handle))
        ConditionalAuthoredActionLabel == \#(authoredLabel)
        ConditionalCompiledActionLabels ==
            [name \in {\#(TLAValue.string(actionLayout.renderedName))} |-> \#(TLAValue.string(actionLayout.declaration.name))]
        ConditionalNativeFormalNames ==
            [handle \in {ConditionalSendHandle} |-> \#(TLAValue.string(nativeAction.formalLabel))]

        ConditionalPublicSend ==
            LET binding == ConditionalSend!CatalogSendBinding
                route == ConditionalSend!DecodedSendReceiver(binding, ConditionalSendHandle)
                queue == ConditionalNativeVisitorOutput[route.visitor]
            IN ConditionalSend!DecodedPublicSend(binding, ConditionalSnapshot(ConditionalStateBefore),
                    ConditionalSendHandle, queue.callbacks, queue.reasons)
        ConditionalSourcePublicSend ==
        \#(failedBeforeChoice)    LET arm == ConditionalSelectedArm
                terminal == ConditionalIntegerTerminal(arm)
                after == ConditionalSourceSuccessor(arm, terminal)
            IN IF terminal.failure # <<>>
               THEN [kind |-> "evaluationFailure", current |-> ConditionalSnapshot(ConditionalStateBefore),
                     value |-> terminal.failure.payload]
               ELSE [kind |-> "success", current |-> ConditionalSnapshot(after),
                     value |-> [action |-> ConditionalSendHandle, before |-> ConditionalStateBefore, after |-> after]]

        ConditionalPublicSendNamesTheAuthoredAction ==
            LET sent == ConditionalPublicSend
                handle == sent.value.action
                name == ConditionalNativeFormalNames[handle]
            IN sent.kind = "success" =>
                /\ handle \in DOMAIN ConditionalNativeFormalNames
                /\ name \in DOMAIN ConditionalCompiledActionLabels
                /\ ConditionalCompiledActionLabels[name] = ConditionalAuthoredActionLabel

        LOCAL THEOREM ConditionalSelectedSourceHistoryIsCertified ==
            ASSUME ConditionalTypedState\#(reachedPremise)
            PROVE Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore,
                      ConditionalIntegerRows(ConditionalSelectedArm), ConditionalIntegerRun(ConditionalSelectedArm))
        PROOF
        <1>exists. \E history : Arithmetic!AssignmentListHistory(FALSE, ConditionalBefore,
                                 ConditionalIntegerRows(ConditionalSelectedArm), history)
            BY ONLY ConditionalTypedState, \#(reachedFact)ActualConditionalHistoryMatchesTheAuthoredArms, SMT
                DEF ConditionalObservationUsesOrderedRows
        <1>. QED BY ONLY <1>exists, SMT DEF ConditionalIntegerRun

        THEOREM ConditionalPublicSendUsesTheAuthoredVisitor ==
            ASSUME ConditionalTypedState
            PROVE /\ ConditionalPublicSend = ConditionalSourcePublicSend
                  /\ ConditionalPublicSendNamesTheAuthoredAction
        PROOF
        <1>nativeQueue. ConditionalNativeVisitorOutput[ConditionalSendVisitor] = ConditionalCertifiedVisitorOutput
            BY ONLY ActualConditionalHistoryMatchesTheAuthoredArms, ConditionalTypedState
        <1>sendRoute. /\ ConditionalSend!DecodedSendOperands(ConditionalSend!CatalogSendBinding, ConditionalSendHandle)
                       /\ ConditionalSend!DecodedSendReceiver(ConditionalSend!CatalogSendBinding, ConditionalSendHandle).visitor
                              = ConditionalSendVisitor
            <2>receivers. ConditionalSend!CatalogSendBinding.receivers =
                <<[handle |-> ConditionalSendHandle, slot |-> "_execution", visitor |-> ConditionalSendVisitor]>>
                BY ONLY ConditionalSend!CatalogSendBindingReceivers, SMT DEF ConditionalSendHandle, ConditionalSendVisitor
            <2>picked. (CHOOSE index \in DOMAIN ConditionalSend!CatalogSendBinding.receivers :
                            ConditionalSend!CatalogSendBinding.receivers[index].handle = ConditionalSendHandle) = 1
                BY ONLY <2>receivers, SMT
            <2>. QED BY ONLY <2>receivers, <2>picked, ConditionalSend!CatalogSendBindingDecodesReceiverOperands, SMT
                DEF ConditionalSendHandle, ConditionalSend!DecodedSendReceiver
        <1>nativeSend. ConditionalPublicSend = ConditionalSourcePublicSend
            <2>. DEFINE arm == ConditionalSelectedArm
                        rows == ConditionalIntegerRows(arm)
                        terminal == ConditionalIntegerTerminal(arm)
                        prior == ConditionalSnapshot(ConditionalStateBefore)
                        next == ConditionalSnapshot(ConditionalSourceSuccessor(arm, terminal))
                        queue == ConditionalCertifiedVisitorOutput
                        binding == ConditionalSend!CatalogSendBinding
                        outcome == ConditionalSend!PublicSendOutcome(binding, prior, ConditionalSendHandle,
                                                                   queue.callbacks, queue.reasons)
            \#(sharedSend)<2>count. Len(rows) \in Nat
                BY ONLY \#(armFacts)ConditionalFirstIntegerSourceAssignmentsAreSupported,
                    ConditionalSecondIntegerSourceAssignmentsAreSupported, SMT
                    DEF arm, rows, ConditionalSelectedArm, \#(armDefinitions), ConditionalIntegerRows
            <2>terminal. terminal \in Arithmetic!AssignmentPrefixStates
                BY ONLY ConditionalTypedState, \#(armFacts)ConditionalSelectedSourceHistoryIsCertified, <2>count, SMT
                    DEF arm, rows, terminal, ConditionalIntegerTerminal, Arithmetic!AssignmentListHistory
            <2>failure. terminal.failure # <<>> => terminal.failure.payload \in Arithmetic!ArithmeticFailures
                BY ONLY <2>terminal, SMT DEF Arithmetic!AssignmentPrefixStates, Arithmetic!AssignmentFailureEvents
            <2>callbacks. queue.callbacks \in Seq({next})
                BY ONLY \#(armFacts)EmptySeq, SeqDef, LenProperties, SMT DEF queue, next, arm, terminal, ConditionalCertifiedVisitorOutput
            <2>reasons. /\ queue.reasons \in Seq(Arithmetic!ArithmeticFailures)
                         /\ <<>> \notin Arithmetic!ArithmeticFailures
                BY ONLY \#(armFacts)<2>failure, EmptySeq, SeqDef, LenProperties, SMT
                    DEF queue, arm, terminal, ConditionalCertifiedVisitorOutput, Arithmetic!ArithmeticFailures
            <2>send. ConditionalPublicSend = outcome
                BY ONLY <1>nativeQueue, <1>sendRoute, <2>callbacks, <2>reasons,
                    ConditionalSend!DecodedSendUsesTheFirstErrorOrCommitsExactlyOneCallback
                    DEF ConditionalPublicSend, queue, outcome, prior, binding
            <2>source. outcome = ConditionalSourcePublicSend
                <3>succeeded. CASE terminal.failure = <<>>
                    <4>queue. /\ queue.callbacks = <<next>>
                              /\ queue.reasons = <<>>
                        BY ONLY \#(armFacts)<3>succeeded, SMT
                            DEF queue, next, arm, terminal, ConditionalCertifiedVisitorOutput
                    <4>queueRewrite. outcome = ConditionalSend!PublicSendOutcome(
                        binding, prior, ConditionalSendHandle, <<next>>, <<>>)
                        BY ONLY <4>queue, Zenon DEF outcome
                    <4>canonical. ConditionalSend!PublicSendOutcome(
                        binding, prior, ConditionalSendHandle, <<next>>, <<>>) =
                        [kind |-> "success", current |-> next,
                            value |-> [action |-> ConditionalSendHandle, before |-> prior[2], after |-> next[2]]]
                        BY ONLY ConditionalSend!EmptyAndSingletonSendQueuesHaveTheirLengths, IsaM("auto"), SMT
                            DEF ConditionalSend!PublicSendOutcome
                    <4>outcome. outcome = [kind |-> "success", current |-> next,
                        value |-> [action |-> ConditionalSendHandle, before |-> prior[2], after |-> next[2]]]
                        BY ONLY <4>queueRewrite, <4>canonical, Zenon
                    <4>authored. ConditionalSourcePublicSend = [kind |-> "success", current |-> next,
                        value |-> [action |-> ConditionalSendHandle, before |-> prior[2], after |-> next[2]]]
                        BY ONLY \#(armFacts)<3>succeeded, SMT
                            DEF ConditionalSourcePublicSend, prior, next, arm, terminal, ConditionalSnapshot
                    <4>. QED BY ONLY <4>outcome, <4>authored, SMT
                <3>failed. CASE terminal.failure # <<>>
                    <4>queue. queue.reasons = <<terminal.failure.payload>>
                        BY ONLY \#(armFacts)<3>failed, SMT
                            DEF queue, arm, terminal, ConditionalCertifiedVisitorOutput
                    <4>queueRewrite. outcome = ConditionalSend!PublicSendOutcome(
                        binding, prior, ConditionalSendHandle, queue.callbacks, <<terminal.failure.payload>>)
                        BY ONLY <4>queue, Zenon DEF outcome
                    <4>canonical. ConditionalSend!PublicSendOutcome(
                        binding, prior, ConditionalSendHandle, queue.callbacks, <<terminal.failure.payload>>) =
                        [kind |-> "evaluationFailure", current |-> prior, value |-> terminal.failure.payload]
                        BY ONLY ConditionalSend!EmptyAndSingletonSendQueuesHaveTheirLengths, IsaM("auto"), SMT
                            DEF ConditionalSend!PublicSendOutcome
                    <4>outcome. outcome = [kind |-> "evaluationFailure", current |-> prior,
                        value |-> terminal.failure.payload]
                        BY ONLY <4>queueRewrite, <4>canonical, Zenon
                    <4>authored. ConditionalSourcePublicSend = [kind |-> "evaluationFailure", current |-> prior,
                        value |-> terminal.failure.payload]
                        BY ONLY \#(armFacts)<3>failed, SMT
                            DEF ConditionalSourcePublicSend, prior, arm, terminal
                    <4>. QED BY ONLY <4>outcome, <4>authored, SMT
                <3>. QED BY ONLY <3>succeeded, <3>failed, SMT
            <2>. QED BY ONLY <2>send, <2>source
        <1>returnedLabel. ConditionalPublicSendNamesTheAuthoredAction
            <2>handle. ConditionalPublicSend.kind = "success" =>
                       ConditionalPublicSend.value.action = ConditionalSendHandle
                BY ONLY <1>nativeSend, SMT DEF ConditionalSourcePublicSend
            <2>. QED BY ONLY <2>handle, SMT DEF ConditionalPublicSendNamesTheAuthoredAction,
                ConditionalNativeFormalNames, ConditionalCompiledActionLabels,
                ConditionalSendHandle, ConditionalAuthoredActionLabel
        <1>. QED BY ONLY <1>nativeSend, <1>returnedLabel

        \#(typeProof)THEOREM NormalConditionalConfigurationUsesTheAuthoredArms ==
            /\ LocalOrderedRHSActualCFG = LocalOrderedRHSExpectedCFG
        \#(initClaim)    /\ (ConditionalTypedState =>
                  /\ (Next <=> ConditionalSourceStep)
                  /\ (ConditionalNativeStep <=> ConditionalSourceStep)
        \#(observations)          /\ ConditionalPublicSend = ConditionalSourcePublicSend
                  /\ ConditionalPublicSendNamesTheAuthoredAction
                  /\ ConditionalObservationUsesOrderedRows)
        \#(typedClaims)    /\ (\#(behaviorStatement))
        PROOF
        \#(initProof)<1>checked. ConditionalTypedState =>
                  /\ (Next <=> ConditionalSourceStep)
                  /\ (ConditionalNativeStep <=> ConditionalSourceStep)
        \#(observations)          /\ ConditionalPublicSend = ConditionalSourcePublicSend
                  /\ ConditionalPublicSendNamesTheAuthoredAction
                  /\ ConditionalObservationUsesOrderedRows
            BY ONLY ActualConditionalHistoryMatchesTheAuthoredArms, ConditionalPublicSendUsesTheAuthoredVisitor, SMT
        <1>stuttering. ConditionalTypedState => ([Next]_vars <=> [ConditionalSourceStep]_vars)
            BY ONLY <1>checked, PTL
        <1>always. []ConditionalTypedState => (([][Next]_vars) <=> ([][ConditionalSourceStep]_vars))
            BY ONLY <1>stuttering, PTL
        <1>spec. Spec <=> Init /\ [][Next]_vars
            BY ONLY DEF Spec, vars
        \#(invariantProof)<1>behavior. \#(behaviorStatement)
            BY ONLY \#(initFact)\#(typeFacts)<1>spec, <1>always, PTL DEF ConditionalConfiguredBehavior
        <1>. QED BY ONLY \#(selection), \#(initFact)\#(typeFacts)<1>checked, <1>behavior, Zenon

        ====
        """#
    }
}

struct NativeConditionalVisit {
    struct Continuation {
        let id: Int
        let arguments: [String]
    }

    let predicate: [String]
    let ifTrue: Continuation
    let ifFalse: Continuation
}

// Check the labels and closures of the actual call before interpreting their children.
func nativeConditionalVisit(_ syntax: Syntax?) -> NativeConditionalVisit? {
    func words(_ syntax: some SyntaxProtocol) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).map(\.text)
    }
    func directCall(_ attempt: TryExprSyntax) -> FunctionCallExprSyntax? {
        guard attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        return call
    }
    func closure(_ argument: LabeledExprSyntax, label: String?) -> ClosureExprSyntax? {
        guard argument.label?.text == label,
              let value = argument.expression.as(ClosureExprSyntax.self),
              value.signature == nil, value.statements.count == 1 else { return nil }
        return value
    }
    func branch(_ argument: LabeledExprSyntax, label: String) -> NativeConditionalVisit.Continuation? {
        guard let body = closure(argument, label: label)?.statements.first?.item,
              let attempt = body.as(TryExprSyntax.self)
                ?? body.as(ExpressionStmtSyntax.self)?.expression.as(TryExprSyntax.self),
              let call = directCall(attempt),
              let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
              let id = Int(name.dropFirst("_actionPart".count)), name == "_actionPart\(id)" else { return nil }
        let arguments = call.arguments.compactMap { argument -> String? in
            guard argument.label == nil,
                  let reference = argument.expression.as(DeclReferenceExprSyntax.self),
                  reference.argumentNames == nil else { return nil }
            return reference.baseName.text
        }
        guard arguments.count == call.arguments.count else { return nil }
        return .init(id: id, arguments: arguments)
    }
    guard let attempt = syntax?.as(TryExprSyntax.self), !attempt.hasError,
          let call = directCall(attempt),
          words(call.calledExpression) == ["SwiftTLA", ".", "_NativeMachineOperations", ".", "visitConditional"],
          call.arguments.count == 3 else { return nil }
    let arguments = Array(call.arguments)
    guard let predicate = closure(arguments[0], label: nil),
          let ifTrue = branch(arguments[1], label: "ifTrue"),
          let ifFalse = branch(arguments[2], label: "ifFalse"),
          ifTrue.id != ifFalse.id else { return nil }
    return .init(predicate: words(predicate.statements), ifTrue: ifTrue, ifFalse: ifFalse)
}

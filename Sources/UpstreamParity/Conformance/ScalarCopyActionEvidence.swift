import Foundation
import SwiftTLA
import SwiftParser
import SwiftSyntax

// The validator accepts any generated model through its ordinary compile and render outputs.
package enum ScalarCopyActionEvidence {
    package struct Proof: Sendable {
        package let prefix: String
        package let sourceName: String
        package let source: Data
        package let parentName: String
        package let parent: Data
    }

    package static func proof(
        source: TLASpec, compilation: CompiledSpecification, program: CompiledProgram, rendered: RenderedSpecification,
        authoredSource: Data, nativeSource: String, modelName: String
    ) throws -> Proof? {
        guard source.sourceAlgorithms.count == 1, let model = source.sourceAlgorithms.first?.model,
              let frontend = model.directScalarCopyInput(enclosingIntRoots: source.enclosingIntRoots) else { return nil }
        guard let inputText = String(data: authoredSource, encoding: .utf8), !inputText.utf8.contains(0),
              let selection = try? AuthoredCopySyntax.select(source: inputText, modelName: modelName),
              frontend.algorithm.utf8.elementsEqual(selection.algorithm.utf8),
              let receipt = try? decodedParserSource(nativeSource,
                  insideMachine: selection.namespace),
              receipt.resolved.algorithm.utf8.elementsEqual(selection.algorithm.utf8),
              Set(receipt.resolved.fields.map { Array($0.utf8) }) == Set(frontend.fields.map { Array($0.utf8) }),
              let independentProof = try? AuthoredCopySyntax.proofInputs(selection, comparingParsedRows: true,
                  lexicalSource: receipt.lexical, authoredBytes: Array(authoredSource), expectedFields: frontend.fields)
        else { throw InitialFailureEvidenceError.unsupportedGeneratedOutput }
        let layout = compilation.layout
        let output = rendered.tlaBundle
        let parsed = receipt.resolved
        guard program.identity == compilation.identity, layout.parameters.isEmpty, layout.checkingRegisters.isEmpty,
              output.imports.isEmpty, case .compiled(let id, _, _) = output.provenance,
              id == compilation.identity else { return nil }
        let checked = try compilation.render()
        guard checked.actions == rendered.actions,
              checked.tlaBundle.root.name == output.root.name,
              checked.tlaBundle.root.tla.utf8.elementsEqual(output.root.tla.utf8),
              let cfg = output.root.cfg, let checkedCFG = checked.tlaBundle.root.cfg,
              checkedCFG.utf8.elementsEqual(cfg.utf8) else { return nil }

        let variables = layout.variables.filter { $0.declaration.origin == .source }
        let counters = layout.variables.filter { $0.declaration.origin == .programCounter }
        let fields = Set(variables.map { $0.declaration.name })
        guard counters.count == 1, let counter = counters.first?.formalName,
              layout.variables.count == variables.count + 1, !variables.isEmpty,
              fields.count == variables.count, Set(variables.map(\.formalName)).count == variables.count else { return nil }
        let actualRows = copyRows(frontend)
        let parsedRows = copyRows(parsed)
        let labels = actualRows.map(\.label)
        let actions = layout.actions.filter { !$0.isTermination }
        let terminalActions = layout.actions.filter(\.isTermination)
        guard Set(fields.map { Array($0.utf8) }) == Set(frontend.fields.map { Array($0.utf8) }) else {
            throw InitialFailureEvidenceError.unsupportedGeneratedOutput
        }
        guard !labels.isEmpty, Set(labels).count == labels.count,
              actions.map({ $0.declaration.name }) == labels, terminalActions.count == 1,
              let terminating = terminalActions.first,
              terminating.declaration.name == CompilerControlSymbol.terminatingAction.rawValue,
              Set(compilation.scalarCopyRoutes.keys) == Set(labels),
              let catalog = StraightLineRenderedActionCheck.unboundActionCatalog(in: rendered, layout: layout)
        else { return nil }

        func control(_ owner: ControlOwner, _ label: String) throws -> String? {
            let matches = layout.controlLocations.filter { $0.owner == owner && $0.sourceName == label }
            guard matches.count == 1, let location = matches.first else { return nil }
            return try CompiledValue.controlLocation(location.id).rendered(using: layout).description
        }
        let done = CompilerControlSymbol.done.rawValue
        let entryControls = try labels.compactMap { try control(.sequential(algorithm: model.name), $0) }
        guard labels.count == entryControls.count,
              let terminal = try control(.generated(algorithm: model.name, purpose: done), done),
              Set(entryControls + [terminal]).count == labels.count + 1 else { return nil }

        // Use a fresh prefix for generated operators and their temporary binders in the imported module's namespace.
        var prefix = "SwiftTLACopy"
        while output.root.tla.contains(prefix) || output.root.name.contains(prefix) { prefix += "_" }
        let before = prefix + "Before"
        let after = prefix + "After"
        let index = prefix + "Index"
        let key = prefix + "Key"
        let label = prefix + "Label"
        let rules = prefix + "Rules"
        let authoredModule = prefix + "Authored"
        let authoredInstance = prefix + "Source"
        let proofModule = prefix + "ActionProof"
        let authoredProof = """
        ---- MODULE \(authoredModule) ----
        EXTENDS Naturals, Sequences, TLAPS

        WitnessCopyFields == \(TLAValue.set(Set(fields.map(TLAValue.string))))
        WitnessCopyActionRows == \(TLAValue.tuple(actualRows.map(\.value)))
        ParsedCopyFields == \(TLAValue.set(Set(parsed.fields.map(TLAValue.string))))
        ParsedCopyActionRows == \(TLAValue.tuple(parsedRows.map(\.value)))

        THEOREM ParsedDirectCopyRowsMatchTheActualBuilder ==
            /\\ ParsedCopyFields = WitnessCopyFields
            /\\ ParsedCopyActionRows = WitnessCopyActionRows
        PROOF
        <1>fields. ParsedCopyFields = WitnessCopyFields
            BY ONLY IsaM("simp") DEF ParsedCopyFields, WitnessCopyFields
        <1>rows. ParsedCopyActionRows = WitnessCopyActionRows
            BY ONLY IsaM("simp") DEF ParsedCopyActionRows, WitnessCopyActionRows
        <1>. QED BY ONLY <1>fields, <1>rows

        \(independentProof)
        ====

        """
        let nativeReads = try nativeScalarCopyReads(nativeSource, program: program,
            authored: .init(source: inputText, name: modelName))
        let fieldsByID = Dictionary(uniqueKeysWithValues: variables.map { ($0.id, $0.declaration.name) })
        let rows = try actualRows.enumerated().map { offset, row in
            let number = offset + 1
            guard let receipt = compilation.scalarCopyRoutes[row.label],
                  receipt.reads.count == row.copyCount,
                  Set(receipt.writes.keys) == fields,
                  let comparison = compilation.orderedActionComparisons[actions[offset].id],
                  let targets = compilation.orderedSequentialAssignmentTargets[actions[offset].id],
                  let observed = nativeReads[actions[offset].id],
                  let lowered = loweredCopyReads(comparison, targets: targets,
                                               copies: frontend.rows[offset].copies, fields: fieldsByID),
                  observed.map(\.declaration) == lowered.binders,
                  observed.map(\.reference).elementsEqual(receipt.reads, by: sameCopyRead),
                  lowered.reads.elementsEqual(receipt.reads, by: sameCopyRead)
            else { throw InitialFailureEvidenceError.unsupportedGeneratedOutput }
            let entry = entryControls[offset]
            let next = number < labels.count ? entryControls[number] : terminal
            return try copyProofRow(number, count: row.copyCount, lowered: lowered, native: observed, writes: receipt.writes,
                action: actions[offset].renderedName, entry: entry, next: next, counter: counter,
                prefix: prefix)
        }
        let stateNames = variables.map { ($0.declaration.name, $0.formalName) }
        let entries = "<<\(entryControls.joined(separator: ", "))>>"
        let nextControls = "<<\((Array(entryControls.dropFirst()) + [terminal]).joined(separator: ", "))>>"
        let catalogProof = catalog.proofSource(prefix: prefix)
        let dispatch = prefix + "Dispatch"
        let branch = prefix + "SourceBranch"
        let sourceLabeled = prefix + "SourceLabeled"
        let emittedLabeled = prefix + "EmittedLabeled"
        let terminatingRule = prefix + "SourceTermination"
        let labelsAt = prefix + "Labels"
        let entryAt = prefix + "Entries"
        let nextAt = prefix + "Destinations"
        let proof = #"""
        ---- MODULE \#(proofModule) ----
        EXTENDS \#(output.root.name), TLAPS

        \#(rules) == INSTANCE ScalarCopyOutputBinding
        \#(catalogProof.dispatch)
        \#(authoredInstance) == INSTANCE \#(authoredModule)

        \#(before) == [\#(key) \in \#(authoredInstance)!WitnessCopyFields |->
            \#(cases(stateNames, key: key))]
        \#(after) == [\#(key) \in \#(authoredInstance)!WitnessCopyFields |->
            \#(cases(stateNames.map { ($0.0, $0.1 + "'") }, key: key))]
        \#(entryAt) == \#(entries)
        \#(nextAt) == \#(nextControls)
        \#(labelsAt) == \#(TLAValue.tuple(labels.map(TLAValue.string)))
        \#(prefix)Keys == \#(authoredInstance)!AuthoredCopyFields
        \#(prefix)Rows == \#(authoredInstance)!AuthoredCopyActionRows
        \#(prefix)FormalNames == [\#(key) \in \#(prefix)Keys |->
            \#(cases(stateNames.map { ($0.0, TLAValue.string($0.1).description) }, key: key))]
        \#(prefix)ControlKey == \#(TLAValue.string(counter))
        \#(prefix)ControlBefore == \#(counter)
        \#(prefix)ControlAfter == \#(counter)'
        \#(prefix)TerminalControl == \#(terminal)
        \#(prefix)TerminalLabel == \#(TLAValue.string(terminating.declaration.name))

        \#(branch)(\#(index)) ==
            /\ \#(counter) = \#(entryAt)[\#(index)]
            /\ \#(counter)' = \#(nextAt)[\#(index)]
            /\ \#(rules)!SourceCopyBranch(\#(authoredInstance)!AuthoredCopyFields,
                \#(authoredInstance)!AuthoredCopyActionRows[\#(index)].copies, \#(before), \#(after))
        \#(terminatingRule) ==
            /\ \#(counter) = \#(terminal)
            /\ UNCHANGED \#(counter)
            /\ \#(before) = \#(after)

        THEOREM \#(prefix)ActualSourceLabelOrder ==
            /\ DOMAIN \#(prefix)Rows = DOMAIN \#(labelsAt)
            /\ \A \#(index) \in DOMAIN \#(labelsAt) :
                \#(prefix)Rows[\#(index)].label = \#(labelsAt)[\#(index)]
            BY \#(authoredInstance)!AuthoredCopyFrontendProducesTheCompilerRows, SMT
                DEF \#(prefix)Rows, \#(authoredInstance)!WitnessCopyActionRows, \#(labelsAt)

        THEOREM \#(prefix)ActualFrontendSuppliesTheScheduledCopyRows ==
            \A \#(index) \in DOMAIN \#(prefix)Rows :
                LET copies == \#(prefix)Rows[\#(index)].copies
                    scheduled == \#(rules)!DirectCopyScheduledReceipt(\#(prefix)Keys, copies)
                IN /\ Len(copies) \in Nat
                   /\ DOMAIN copies = 1..Len(copies)
                   /\ \A position \in DOMAIN copies :
                          copies[position].target \in \#(prefix)Keys /\ copies[position].read \in \#(prefix)Keys
                   /\ \#(rules)!CopyPlan(\#(prefix)Keys, copies, scheduled.reads, scheduled.writes,
                          \#(rules)!DirectCopyRoutes(\#(prefix)Keys, copies))
        PROOF
        <1>. TAKE \#(index) \in DOMAIN \#(prefix)Rows
        <1>. DEFINE fields == \#(prefix)Keys
                    copies == \#(prefix)Rows[\#(index)].copies
                    raw == \#(authoredInstance)!AuthoredCopySteps[\#(index)].copies
                    origins == \#(authoredInstance)!AuthoredCopyOrigins
                    scheduled == \#(rules)!DirectCopyScheduledReceipt(fields, copies)
        <1>input. \#(rules)!DirectCopyTypedSyntax(fields, origins, raw)
            BY ONLY (\#(index) \in DOMAIN \#(prefix)Rows), \#(authoredInstance)!AuthoredCopyFrontendProducesTheCompilerRows, SMT
                DEF fields, raw, origins, \#(prefix)Keys, \#(prefix)Rows, \#(rules)!DirectCopyTypedSyntax
        <1>resolved. copies = \#(rules)!DirectCopyResolvedSyntax(origins, raw)
            BY ONLY (\#(index) \in DOMAIN \#(prefix)Rows), \#(authoredInstance)!AuthoredCopyFrontendProducesTheCompilerRows, SMT
                DEF copies, origins, raw, \#(prefix)Rows, \#(rules)!DirectCopyResolvedSyntax
        <1>shape. /\ Len(copies) = Len(raw)
                   /\ DOMAIN copies = DOMAIN raw
                   /\ \A position \in DOMAIN raw : copies[position].target \in fields /\ copies[position].read \in fields
            BY ONLY <1>input, <1>resolved, \#(rules)!DirectCopyTypedFrontendConstructsTheCompleteCapturePlan, SMT
        <1>plan. \#(rules)!CopyPlan(fields, copies, scheduled.reads, scheduled.writes, \#(rules)!DirectCopyRoutes(fields, copies))
            BY ONLY <1>input, <1>resolved, \#(rules)!DirectCopyTypedFrontendConstructsTheCompleteCapturePlan, SMT
                DEF scheduled
        <1>. QED BY ONLY <1>input, <1>shape, <1>plan, SMT
            DEF fields, copies, scheduled, \#(rules)!DirectCopyTypedSyntax

        \#(rows.joined(separator: "\n"))

        \#(sourceLabeled)(\#(label)) ==
            \/ \E \#(index) \in DOMAIN \#(authoredInstance)!AuthoredCopyActionRows :
                \#(authoredInstance)!AuthoredCopyActionRows[\#(index)].label = \#(label) /\ \#(branch)(\#(index))
            \/ \#(label) = \#(TLAValue.string(terminating.declaration.name)) /\ \#(terminatingRule)
        \#(catalogProof.body)

        THEOREM \#(prefix)ActualLayoutKeys ==
            /\ \#(prefix)Keys = \#(TLAValue.set(Set(fields.map(TLAValue.string))))
            /\ \#(before) = [\#(key) \in \#(prefix)Keys |-> \#(before)[\#(key)]]
            /\ \#(after) = [\#(key) \in \#(prefix)Keys |-> \#(after)[\#(key)]]
            BY \#(authoredInstance)!AuthoredCopyFrontendProducesTheCompilerRows, SMT
                DEF \#(prefix)Keys, \#(before), \#(after), \#(authoredInstance)!WitnessCopyFields

        THEOREM \#(prefix)ActualTerminationRetainsTheCompleteFrame ==
            \#(terminating.renderedName) <=> \#(terminatingRule)
            BY SMT DEF \#(terminating.renderedName), \#(terminatingRule), \#(before), \#(after),
                \#(authoredInstance)!WitnessCopyFields

        THEOREM \#(prefix)ActualLabeledActionsAndNext ==
            /\ \A \#(label) : \#(emittedLabeled)(\#(label)) <=> \#(sourceLabeled)(\#(label))
            /\ (Next <=> (\E \#(label) : \#(sourceLabeled)(\#(label))))
        PROOF
        <1>domain. /\ DOMAIN \#(prefix)Rows = 1..\#(labels.count)
                   /\ DOMAIN \#(prefix)ActualAuthoredLabels = 1..\#(labels.count + 1)
            BY ONLY \#(prefix)ActualSourceLabelOrder, SMT
                DEF \#(labelsAt), \#(prefix)ActualAuthoredLabels, \#(prefix)ActualActionRoutes
        <1>liveLabels. \A i \in DOMAIN \#(prefix)Rows :
            \#(prefix)ActualAuthoredLabels[i] = \#(prefix)Rows[i].label
            BY ONLY \#(prefix)ActualSourceLabelOrder, <1>domain, SMT
                DEF \#(labelsAt), \#(prefix)ActualAuthoredLabels, \#(prefix)ActualActionRoutes
        <1>terminalLabel. \#(prefix)ActualAuthoredLabels[\#(labels.count + 1)] = \#(prefix)TerminalLabel
            BY ONLY SMT DEF \#(prefix)TerminalLabel, \#(prefix)ActualAuthoredLabels, \#(prefix)ActualActionRoutes
        <1>liveActions. \A i \in DOMAIN \#(prefix)Rows :
            \#(prefix)ActualActionValues[i] <=> \#(branch)(i)
            BY ONLY <1>domain, \#(labels.indices.map { prefix + "Row" + String($0 + 1) }.joined(separator: ", ")), SMT
                DEF \#(prefix)ActualActionValues
        <1>terminalAction. \#(prefix)ActualActionValues[\#(labels.count + 1)] <=> \#(terminatingRule)
            BY ONLY \#(prefix)ActualTerminationRetainsTheCompleteFrame, SMT DEF \#(prefix)ActualActionValues
        <1>selected. \A \#(label) : \#(emittedLabeled)(\#(label)) <=> \#(sourceLabeled)(\#(label))
            <2>. TAKE \#(label)
            <2>forward. ASSUME \#(emittedLabeled)(\#(label)) PROVE \#(sourceLabeled)(\#(label))
                <3>row. PICK i \in DOMAIN \#(prefix)ActualAuthoredLabels :
                    \#(prefix)ActualAuthoredLabels[i] = \#(label) /\ \#(prefix)ActualActionValues[i]
                    BY ONLY \#(emittedLabeled)(\#(label)) DEF \#(emittedLabeled), \#(dispatch)!CatalogLabeledBranches
                <3>live. CASE i \in DOMAIN \#(prefix)Rows
                    BY ONLY <3>live, <3>row, <1>liveLabels, <1>liveActions, SMT
                        DEF \#(sourceLabeled), \#(prefix)Rows
                <3>terminal. CASE i \notin DOMAIN \#(prefix)Rows
                    <4>index. i = \#(labels.count + 1)
                        BY ONLY <3>terminal, (i \in DOMAIN \#(prefix)ActualAuthoredLabels), <1>domain, SMT
                    <4>. QED BY ONLY <4>index, <3>row, <1>terminalLabel, <1>terminalAction, SMT
                        DEF \#(sourceLabeled), \#(prefix)TerminalLabel
                <3>. QED BY ONLY <3>live, <3>terminal, SMT
            <2>reverse. ASSUME \#(sourceLabeled)(\#(label)) PROVE \#(emittedLabeled)(\#(label))
                <3>shape. (\E i \in DOMAIN \#(prefix)Rows :
                    \#(prefix)Rows[i].label = \#(label) /\ \#(branch)(i))
                    \/ (\#(label) = \#(prefix)TerminalLabel /\ \#(terminatingRule))
                    BY ONLY \#(sourceLabeled)(\#(label)) DEF \#(sourceLabeled), \#(prefix)Rows, \#(prefix)TerminalLabel
                <3>live. ASSUME \E i \in DOMAIN \#(prefix)Rows :
                    \#(prefix)Rows[i].label = \#(label) /\ \#(branch)(i)
                    PROVE \#(emittedLabeled)(\#(label))
                    <4>row. PICK i \in DOMAIN \#(prefix)Rows :
                        \#(prefix)Rows[i].label = \#(label) /\ \#(branch)(i)
                        BY ONLY (\E i \in DOMAIN \#(prefix)Rows :
                            \#(prefix)Rows[i].label = \#(label) /\ \#(branch)(i))
                    <4>. QED BY ONLY <4>row, (i \in DOMAIN \#(prefix)Rows),
                        <1>domain, <1>liveLabels, <1>liveActions, SMT
                        DEF \#(emittedLabeled), \#(dispatch)!CatalogLabeledBranches
                <3>terminal. ASSUME \#(label) = \#(prefix)TerminalLabel, \#(terminatingRule)
                    PROVE \#(emittedLabeled)(\#(label))
                    BY ONLY (\#(label) = \#(prefix)TerminalLabel), \#(terminatingRule),
                        <1>domain, <1>terminalLabel, <1>terminalAction, SMT
                        DEF \#(emittedLabeled), \#(dispatch)!CatalogLabeledBranches
                <3>. QED BY ONLY <3>shape, <3>live, <3>terminal, SMT
            <2>outside. CASE /\ \#(label) # \#(prefix)TerminalLabel
                              /\ \A i \in DOMAIN \#(prefix)Rows : \#(prefix)Rows[i].label # \#(label)
                <3>noSource. ~\#(sourceLabeled)(\#(label))
                    BY ONLY <2>outside, SMT DEF \#(sourceLabeled), \#(prefix)Rows, \#(prefix)TerminalLabel
                <3>. QED BY ONLY <3>noSource, <2>forward, PTL
            <2>known. CASE ~(/\ \#(label) # \#(prefix)TerminalLabel
                              /\ \A i \in DOMAIN \#(prefix)Rows : \#(prefix)Rows[i].label # \#(label))
                BY ONLY <2>forward, <2>reverse, PTL
            <2>. QED BY ONLY <2>outside, <2>known, SMT
        <1>next. Next <=> (\E \#(label) : \#(emittedLabeled)(\#(label)))
            BY ONLY \#(prefix)ActualNextUsesTheCompleteLabeledActionCatalog,
                \#(dispatch)!CatalogLabeledBranchesComposeTheFiniteUnion, SMT DEF \#(emittedLabeled)
        <1>. QED BY <1>selected, <1>next, SMT

        ====

        """#
        return .init(prefix: prefix, sourceName: authoredModule, source: Data(authoredProof.utf8),
                     parentName: proofModule, parent: Data(proof.utf8))
    }

    private static func copyProofRow(
        _ number: Int, count: Int,
        lowered: LoweredCopyReads,
        native: [NativeScalarCopyRead],
        writes verifiedWrites: [String: StraightLineAssignmentCheck.ScalarCopyReceipt.Reference],
        action: String,
        entry: String, next: String, counter: String, prefix: String
    ) throws -> String {
        let before = prefix + "Before"
        let after = prefix + "After"
        let source = prefix + "Source!"
        let rules = prefix + "Rules!"
        let key = prefix + "Key"
        let choice = prefix + "Choice"
        let reads = prefix + "Reads" + String(number)
        let writes = prefix + "Writes" + String(number)
        let captured = prefix + "Captured" + String(number)
        let compiledBranch = prefix + "CompiledBranch" + String(number)
        let lowerOperands = prefix + "LoweredOperations" + String(number)
        let lowerBinders = prefix + "LoweredBinders" + String(number)
        let lowerFields = prefix + "LoweredFields" + String(number)
        let nativeReferences = prefix + "NativeReadReferences" + String(number)
        let nativeDeclarations = prefix + "NativeReadDeclarations" + String(number)
        let fixedRead = TLAValue.tuple(lowered.reads.map(reference))
        let fixedWrite = cases(verifiedWrites.sorted(by: { $0.key < $1.key }).map { ($0.key, reference($0.value).description) },
                               key: key)

        func capture(_ index: Int) -> String { prefix + "Capture" + String(index) }
        func binding(_ read: StraightLineAssignmentCheck.ScalarCopyReceipt.Reference, at index: Int) throws -> String {
            switch read {
            case .state(let field) where verifiedWrites[field] != nil:
                return "\(before)[\(TLAValue.string(field))]"
            case .capture(let position) where (1..<index).contains(position):
                return capture(position)
            default: throw InitialFailureEvidenceError.unsupportedGeneratedOutput
            }
        }
        let history = try lowered.reads.enumerated().map { offset, read in
            "LET \(capture(offset + 1)) == \(try binding(read, at: offset + 1)) IN"
        } + ["<<\((1...count).map(capture).joined(separator: ", "))>>"]

        return #"""
        \#(reads) == \#(fixedRead)
        LOCAL \#(lowerBinders) == \#(TLAValue.tuple(lowered.binders.map { .int($0.ordinal) }))
        LOCAL \#(lowerOperands) == \#(TLAValue.tuple(lowered.operations))
        LOCAL \#(lowerFields) == \#(TLAValue.function(lowered.fields))
        LOCAL \#(nativeReferences) == \#(TLAValue.tuple(native.map { reference($0.reference) }))
        LOCAL \#(nativeDeclarations) == \#(TLAValue.tuple(native.map { .int($0.declaration.ordinal) }))
        \#(writes) == [\#(key) \in \#(source)WitnessCopyFields |-> \#(fixedWrite)]
        LOCAL \#(captured) ==
            \#(history.joined(separator: "\n    "))

        \#(compiledBranch) ==
            /\ \#(prefix)ControlBefore = \#(prefix)Entries[\#(number)]
            /\ \#(prefix)ControlAfter = \#(prefix)Destinations[\#(number)]
            /\ \#(rules)CompiledCopyBranch(\#(prefix)Keys, \#(before), \#(reads), \#(writes), \#(after))

        THEOREM \#(prefix)Row\#(number) ==
            /\ (\#(action) <=> \#(prefix)SourceBranch(\#(number)))
            /\ (\#(compiledBranch) <=> \#(prefix)SourceBranch(\#(number)))
        PROOF
        <1>. DEFINE fields == \#(source)WitnessCopyFields
                    copies == \#(source)WitnessCopyActionRows[\#(number)].copies
                    routes == \#(rules)DirectCopyRoutes(fields, copies)
                    result(\#(choice)) == \#(rules)CopyMaterializedState(fields, \#(before), \#(choice), \#(writes))
        <1>row. \#(number) \in DOMAIN \#(prefix)Rows
            BY ONLY \#(prefix)ActualSourceLabelOrder, SMT DEF \#(prefix)Labels
        <1>shape. /\ Len(copies) \in Nat
                   /\ DOMAIN copies = 1..Len(copies)
                   /\ \A position \in DOMAIN copies :
                        copies[position].target \in fields /\ copies[position].read \in fields
            BY ONLY <1>row, \#(prefix)ActualFrontendSuppliesTheScheduledCopyRows,
                \#(source)AuthoredCopyFrontendProducesTheCompilerRows, SMT
                DEF fields, copies, \#(prefix)Keys, \#(prefix)Rows
        <1>checked. \#(rules)ReceiptNamesLastWriters(fields, copies, \#(reads), \#(writes))
            BY SMT DEF \#(rules)ReceiptNamesLastWriters, \#(rules)CopyReceiptNamesWriter, \#(rules)CopyReceiptOrdinal,
                \#(rules)LastDirectCopy, \#(rules)DirectCopyReference, fields, copies,
                \#(source)WitnessCopyActionRows, \#(source)WitnessCopyFields, \#(reads), \#(writes)
        <1>lowered.
            /\ DOMAIN \#(lowerBinders) = DOMAIN copies /\ DOMAIN \#(lowerOperands) = DOMAIN copies
            /\ \A i \in DOMAIN copies :
                   /\ Len(\#(lowerOperands)[i]) = 2
                   /\ \#(lowerOperands)[i][1] \in {"state", "binding"}
                   /\ \#(reads)[i] = \#(rules)LoweredCopyOperandReference(\#(lowerBinders),\#(lowerFields),\#(lowerOperands)[i])
                   /\ (\#(lowerOperands)[i][1] = "state" => \#(lowerOperands)[i][2] \in DOMAIN \#(lowerFields))
                   /\ (\#(lowerOperands)[i][1] = "binding" =>
                         \E j \in 1..(i-1) : \#(lowerBinders)[j] = \#(lowerOperands)[i][2])
            /\ \A i,j \in DOMAIN \#(lowerBinders) : \#(lowerBinders)[i] = \#(lowerBinders)[j] => i = j
            BY SMT DEF \#(reads), \#(lowerBinders), \#(lowerOperands), \#(lowerFields), copies,
                \#(source)WitnessCopyActionRows, \#(rules)LoweredCopyOperandReference
        <1>native.
            /\ \#(nativeDeclarations) = \#(lowerBinders)
            /\ \#(nativeReferences) = \#(reads)
            BY ONLY IsaM("simp") DEF \#(nativeDeclarations), \#(lowerBinders), \#(nativeReferences), \#(reads)
        <1>plan. \#(rules)CopyPlan(fields, copies, \#(nativeReferences), \#(writes), routes)
            BY ONLY <1>shape, <1>checked, <1>lowered, <1>native, \#(rules)VerifiedLoweredOperandsSupplyTheCheckedCopyPlan,
                SMT DEF routes
        <1>earlier.
            /\ Len(\#(reads)) \in Nat
            /\ DOMAIN \#(reads) = 1..Len(\#(reads))
            /\ \A position \in DOMAIN \#(reads) :
                 \#(reads)[position][1] = "capture" => \#(reads)[position][2] \in 1..(position - 1)
            BY SMT DEF \#(reads)
        <1>known. \#(rules)CopyCaptureHistory(\#(before), \#(reads), \#(captured))
            BY SMT DEF \#(reads), \#(captured), \#(rules)CopyCaptureHistory, \#(rules)CopyReferenceValue
        <1>writeReferences. \A key \in fields :
            \#(writes)[key][1] = "capture" => \#(writes)[key][2] \in DOMAIN \#(reads)
            BY SMT DEF \#(writes), \#(reads), fields, \#(source)WitnessCopyFields
        <1>materialized. \A \#(choice) :
            \#(rules)CopyCaptureHistory(\#(before), \#(reads), \#(choice)) =>
                result(\#(choice)) = result(\#(captured))
            PROOF
            <2>. SUFFICES ASSUME NEW \#(choice), \#(rules)CopyCaptureHistory(\#(before), \#(reads), \#(choice))
                         PROVE result(\#(choice)) = result(\#(captured))
                OBVIOUS
            <2>same. \A position \in DOMAIN \#(reads) : \#(choice)[position] = \#(captured)[position]
                BY <1>earlier, <1>known, \#(rules)CopyCaptureHistoryIsUnique, SMT
            <2>. QED BY <2>same, <1>writeReferences, SMT
                DEF result, \#(rules)CopyMaterializedState, \#(rules)CopyReferenceValue
        <1>physical. \#(action) <=>
            (/\ \#(counter) = \#(entry)
             /\ \#(counter)' = \#(next)
             /\ \#(after) = result(\#(captured)))
            BY SMT DEF \#(action), \#(before), \#(after), result, \#(captured), \#(writes), fields,
                \#(source)WitnessCopyFields, \#(rules)CopyMaterializedState, \#(rules)CopyReferenceValue
        <1>compiled. \#(rules)CompiledCopyBranch(fields, \#(before), \#(reads), \#(writes), \#(after)) <=>
                         \#(after) = result(\#(captured))
            BY <1>known, <1>materialized, SMT DEF result, \#(rules)CompiledCopyBranch
        <1>authored. \#(rules)CompiledCopyBranch(fields, \#(before), \#(reads), \#(writes), \#(after)) <=>
                     \#(rules)SourceCopyBranch(\#(source)AuthoredCopyFields,
                         \#(source)AuthoredCopyActionRows[\#(number)].copies, \#(before), \#(after))
            BY <1>plan, <1>native, \#(source)AuthoredCopyFrontendProducesTheCompilerRows,
                \#(rules)OrderedScalarCopyPlanPreservesTheCompleteBranch, SMT DEF fields, copies
        <1>. QED BY <1>physical, <1>compiled, <1>authored, \#(source)AuthoredCopyFrontendProducesTheCompilerRows, SMT
            DEF \#(prefix)SourceBranch, \#(prefix)Entries, \#(prefix)Destinations, \#(compiledBranch),
                \#(prefix)Keys, \#(prefix)ControlBefore, \#(prefix)ControlAfter, fields

        """#
    }

    private static func sameCopyRead(
        _ observed: StraightLineAssignmentCheck.ScalarCopyReceipt.Reference,
        _ scheduled: StraightLineAssignmentCheck.ScalarCopyReceipt.Reference
    ) -> Bool {
        switch (observed, scheduled) {
        case (.state(let actual), .state(let expected)):
            actual.utf8.elementsEqual(expected.utf8)
        case (.capture(let actual), .capture(let expected)):
            actual == expected
        default:
            false
        }
    }

    private static func reference(_ value: StraightLineAssignmentCheck.ScalarCopyReceipt.Reference) -> TLAValue {
        switch value {
        case .state(let field): .tuple([.string("state"), .string(field)])
        case .capture(let index): .tuple([.string("capture"), .int(index)])
        }
    }

    private static func decodedParserSource(_ source: String, insideMachine: Bool) throws
        -> (resolved: DirectCopySource, lexical: DirectCopyLexicalSource) {
        let syntax = Parser.parse(source: source)
        let entries = try nativeEvidenceDeclarations(syntax, insideMachine: insideMachine)
            .compactMap { $0.as(FunctionDeclSyntax.self) }
            .filter { $0.name.text == "visitValidationOutcomes" }
        guard !syntax.hasError, entries.count == 1, let entry = entries.first else {
            throw InitialFailureEvidenceError.unsupportedGeneratedOutput
        }

        func receipts(marked prefix: String) -> [String] {
            entry.leadingTrivia.compactMap { piece in
                guard case .lineComment(let line) = piece, line.hasPrefix(prefix) else { return nil }
                return String(line.dropFirst(prefix.count))
            }
        }
        let resolved = receipts(marked: "// SwiftTLA.DirectCopySource.v1 ")
        let lexical = receipts(marked: "// SwiftTLA.DirectCopyLexicalSource.v1 ")
        guard resolved.count == 1, lexical.count == 1, let resolvedText = resolved.first,
              let lexicalText = lexical.first, let resolvedBytes = Data(base64Encoded: resolvedText),
              let lexicalBytes = Data(base64Encoded: lexicalText) else {
            throw InitialFailureEvidenceError.unsupportedGeneratedOutput
        }
        let decoder = JSONDecoder()
        return (try decoder.decode(DirectCopySource.self, from: resolvedBytes),
            try decoder.decode(DirectCopyLexicalSource.self, from: lexicalBytes))
    }

    private struct LoweredCopyReads {
        let reads: [StraightLineAssignmentCheck.ScalarCopyReceipt.Reference]
        let binders: [BinderID]
        let operations: [TLAValue]
        let fields: [TLAValue: TLAValue]
    }

    private static func loweredCopyReads(
        _ comparison: StraightLineAssignmentCheck.CompiledComparison,
        targets: [BinderID: VariableID], copies: [DirectCopySource.Copy], fields: [VariableID: String]
    ) -> LoweredCopyReads? {
        let definitions = comparison.reads.keys.sorted { $0.ordinal < $1.ordinal }
        guard definitions.map(\.ordinal).elementsEqual(comparison.bodyBinderOrdinals),
              definitions.count == copies.count, targets.count == copies.count else { return nil }
        let positions = Dictionary(uniqueKeysWithValues: definitions.enumerated().map { ($0.element, $0.offset + 1) })
        var projected: [StraightLineAssignmentCheck.ScalarCopyReceipt.Reference] = []
        var operations: [TLAValue] = []
        var names: [TLAValue: TLAValue] = [:]
        for (index, binder) in definitions.enumerated() {
            guard let target = targets[binder].flatMap({ fields[$0] }),
                  target.utf8.elementsEqual(copies[index].target.utf8),
                  let reads = comparison.reads[binder], reads.count == 1 else { return nil }
            let sourceRead = copies[index].read
            switch reads[0].operation {
            case .stateVariable(let id):
                guard let name = fields[id], name.utf8.elementsEqual(sourceRead.utf8) else { return nil }
                names[.int(id.ordinal)] = .string(name)
                operations.append(.tuple([.string("state"), .int(id.ordinal)]))
                projected.append(.state(name))
            case .boundValue(let id):
                guard let position = positions[id], position <= index,
                      targets[id].flatMap({ fields[$0] })?.utf8.elementsEqual(sourceRead.utf8) == true
                else { return nil }
                operations.append(.tuple([.string("binding"), .int(id.ordinal)]))
                projected.append(.capture(position))
            default:
                return nil
            }
        }
        return .init(reads: projected, binders: definitions, operations: operations, fields: names)
    }

    private static func copyRows(_ source: DirectCopySource) -> [CopyRow] {
        source.rows.map { row in
            copyRow(label: row.label, copies: row.copies.map { ($0.target, $0.read) }, fields: source.fields)
        }
    }

    struct CopyRow {
        let label: String
        let copyCount: Int
        let value: TLAValue
    }

    static func copyRows(_ components: [_OrderedIntSourceComponent]) -> (fields: Set<String>, rows: [CopyRow])? {
        let declarations = components.prefix {
            if case .variable = $0 { return true }
            return false
        }
        let fields = Set(declarations.compactMap { component -> String? in
            guard case .variable(let root, _) = component else { return nil }
            return root
        })
        guard fields.count == declarations.count else { return nil }
        var rows: [CopyRow] = []
        for component in components.dropFirst(declarations.count) {
            guard case .step(let label, let assignments) = component, !assignments.isEmpty else { return nil }
            var copies: [(target: String, read: String)] = []
            for assignment in assignments {
                guard case .variable(let read) = assignment.value,
                      fields.contains(read), fields.contains(assignment.root) else { return nil }
                copies.append((assignment.root, read))
            }
            rows.append(copyRow(label: label, copies: copies, fields: fields))
        }
        return (fields, rows)
    }

    private static func copyRow(label: String, copies: [(target: String, read: String)], fields: Set<String>) -> CopyRow {
        let values = copies.map { copy in
            TLAValue.record(["target": .string(copy.target), "read": .string(copy.read)])
        }
        let frame = fields.subtracting(copies.map(\.target))
        return .init(label: label, copyCount: copies.count, value: .record([
            "label": .string(label), "copies": .tuple(values), "frame": .set(Set(frame.map(TLAValue.string)))
        ]))
    }

    private static func cases(_ values: [(String, String)], key: String) -> String {
        guard let fallback = values.last else { return "FALSE" }
        guard values.count > 1 else { return fallback.1 }
        let arms = values.dropLast().map { key + " = " + TLAValue.string($0.0).description + " -> " + $0.1 }
        return "CASE " + arms.joined(separator: " [] ") + " [] OTHER -> " + fallback.1
    }
}

extension StraightLineRenderedActionCheck.FiniteActionCatalog {
    func proofSource(prefix: String, exportDispatch: Bool = false) -> (dispatch: String, body: String) {
        let index = prefix + "Index"
        let label = prefix + "Label"
        let emittedLabeled = prefix + "EmittedLabeled"
        let actualRoutes = invocations.map {
            TLAValue.record(TLARecord([.init("formal", .string($0.renderedName)), .init("authored", .string($0.sourceName))]))
        }
        let emittedBefore = "<<\(frameFields.joined(separator: ", "))>>"
        let emittedAfter = "<<\(frameFields.map { $0 + "'" }.joined(separator: ", "))>>"
        let dispatch = prefix + "Dispatch"
        let values = prefix + "ActualActionValues"
        let fold = prefix + "PhysicalNextPrefix"
        let width = physicalInvocations.count
        let emittedValues = "<<\(physicalInvocations.joined(separator: ", "))>>"
        let foldNames = (0...width).map { "\(fold)\($0)" }
        let folds = physicalInvocations.enumerated().map { index, invocation in
            #"LOCAL \#(foldNames[index + 1]) == \#(foldNames[index]) \/ \#(invocation)"#
        }.joined(separator: "\n")
        let physicalDefinitions = ((physicalInvocations == ["Next"] ? [] : ["Next"]) + foldNames)
            .joined(separator: ", ")
        let foldProof = physicalInvocations.enumerated().map { index, invocation in
            let slot = index + 1
            return #"""
            <2>prefix\#(slot). \#(dispatch)!ActionCatalogPrefix(\#(values), \#(slot)) <=> \#(foldNames[slot])
                <3>append. \#(dispatch)!ActionCatalogPrefix(\#(values), \#(slot)) <=>
                    (\#(dispatch)!ActionCatalogPrefix(\#(values), \#(index)) \/ \#(values)[\#(slot)])
                    BY ONLY \#(dispatch)!ActionCatalogPrefixAddsOneDisjunct, SMT
                <3>operand. \#(values)[\#(slot)] <=> \#(invocation)
                    BY ONLY IsaM("simp") DEF \#(values)
                <3>. QED BY ONLY <2>prefix\#(index), <3>append, <3>operand, PTL DEF \#(foldNames[slot])
            """#
        }.joined(separator: "\n    ")

        let dispatchSource = #"""
        \#(exportDispatch ? "" : "LOCAL ")\#(dispatch) == INSTANCE ActionOutcomeInterface
            WITH UpdateValues <- {}, FailureValues <- {}, NoFailure <- <<>>
        """#
        let body = #"""
        \#(prefix)ActualActionRoutes == \#(TLAValue.tuple(actualRoutes))
        \#(prefix)ActualFormalLabels ==
            [\#(index) \in DOMAIN \#(prefix)ActualActionRoutes |-> \#(prefix)ActualActionRoutes[\#(index)].formal]
        \#(prefix)ActualAuthoredLabels ==
            [\#(index) \in DOMAIN \#(prefix)ActualActionRoutes |-> \#(prefix)ActualActionRoutes[\#(index)].authored]
        \#(prefix)ActualActionValues == \#(emittedValues)
        \#(prefix)ActualFrameFields == \#(TLAValue.tuple(frameFields.map(TLAValue.string)))
        \#(prefix)ActualFrameBefore == \#(emittedBefore)
        \#(prefix)ActualFrameAfter == \#(emittedAfter)
        LOCAL \#(foldNames[0]) == FALSE
        \#(folds)
        \#(emittedLabeled)(\#(label)) ==
            \#(dispatch)!CatalogLabeledBranches(\#(prefix)ActualActionValues, \#(prefix)ActualAuthoredLabels, \#(label))

        THEOREM \#(prefix)ActualNextUsesTheCompleteLabeledActionCatalog ==
            /\ DOMAIN \#(prefix)ActualActionValues = DOMAIN \#(prefix)ActualAuthoredLabels
            /\ DOMAIN \#(prefix)ActualFormalLabels = DOMAIN \#(prefix)ActualAuthoredLabels
            /\ (Next <=> (\E \#(index) \in DOMAIN \#(prefix)ActualActionValues : \#(prefix)ActualActionValues[\#(index)]))
            /\ vars = \#(prefix)ActualFrameBefore
            /\ vars' = \#(prefix)ActualFrameAfter
            /\ ([Next]_vars <=> ((\E \#(index) \in DOMAIN \#(prefix)ActualActionValues :
                       \#(prefix)ActualActionValues[\#(index)]) \/ \#(prefix)ActualFrameAfter = \#(prefix)ActualFrameBefore))
        PROOF
        <1>inventory.
            /\ DOMAIN \#(prefix)ActualActionValues = DOMAIN \#(prefix)ActualAuthoredLabels
            /\ DOMAIN \#(prefix)ActualFormalLabels = DOMAIN \#(prefix)ActualAuthoredLabels
            BY ONLY SMT DEF \#(prefix)ActualActionValues, \#(prefix)ActualActionRoutes,
                \#(prefix)ActualFormalLabels, \#(prefix)ActualAuthoredLabels
        <1>next. Next <=> (\E \#(index) \in DOMAIN \#(prefix)ActualActionValues : \#(prefix)ActualActionValues[\#(index)])
            <2>physical. Next <=> \#(foldNames[width])
                BY ONLY PTL DEF \#(physicalDefinitions)
            <2>domain. DOMAIN \#(values) = 1..\#(width)
                BY ONLY IsaM("simp") DEF \#(values)
            <2>prefix0. \#(dispatch)!ActionCatalogPrefix(\#(values), 0) <=> \#(foldNames[0])
                BY ONLY \#(dispatch)!EmptyActionCatalogPrefix, SMT DEF \#(foldNames[0])
            \#(foldProof)
            <2>union. (\E \#(index) \in DOMAIN \#(values) : \#(values)[\#(index)])
                        <=> \#(dispatch)!ActionCatalogPrefix(\#(values), \#(width))
                BY ONLY <2>domain, SMT DEF \#(dispatch)!ActionCatalogPrefix
            <2>. QED BY ONLY <2>physical, <2>prefix\#(width), <2>union, PTL
        <1>frame. /\ vars = \#(prefix)ActualFrameBefore
                   /\ vars' = \#(prefix)ActualFrameAfter
            BY ONLY DEF vars, \#(prefix)ActualFrameBefore, \#(prefix)ActualFrameAfter
        <1>stutter. [Next]_vars <=> ((\E \#(index) \in DOMAIN \#(prefix)ActualActionValues :
             \#(prefix)ActualActionValues[\#(index)]) \/ \#(prefix)ActualFrameAfter = \#(prefix)ActualFrameBefore)
            <2>step. [Next]_vars <=> (Next \/ vars' = vars)
                BY ONLY SMT
            <2>unchanged. (vars' = vars) <=> (\#(prefix)ActualFrameAfter = \#(prefix)ActualFrameBefore)
                BY ONLY <1>frame, SMT
            <2>. QED BY ONLY <2>step, <2>unchanged, <1>next, PTL
        <1>. QED BY ONLY <1>inventory, <1>next, <1>frame, <1>stutter
        """#
        return (dispatchSource, body)
    }
}

import Foundation
import SwiftTLA

package enum OrderedRHSTLAProof {
    private static func integerRepresentation(_ type: CompiledValueType, program: CompiledProgram)
        -> (type: TLAValue, domain: TLAValue, cases: TLAValue)? {
        let members: [CompiledValue]
        let enumCases: [(name: String, value: CompiledValue)]
        let name: String?
        switch type {
        case .named(let nominal):
            guard let declaration = program.enums.cases[nominal] else { return nil }
            name = nominal
            enumCases = declaration
            members = declaration.map(\.value)
        case .finite(let values):
            name = nil
            enumCases = []
            members = values
        default:
            return nil
        }
        let integers: [TLAValue] = members.compactMap {
            if case .integer(let value) = $0 { return .int(value) }
            return nil
        }
        guard !integers.isEmpty, integers.count == members.count else { return nil }
        let typeName: TLAValue = if let name {
            .tuple([.string("named"), .string(name)])
        } else {
            .tuple([.string("finite"), .tuple(integers)])
        }
        return (typeName, .set(Set(integers)), .tuple(zip(enumCases, integers).map { declared, formal in
            .tuple([.string(declared.name), formal])
        }))
    }

    private static func verifiedExpression(_ root: CompiledExpression, resolved: Bool, program: CompiledProgram, childAliases: [String]? = nil)
        -> String? {
        enum Part {
            case node(CompiledExpression)
            case text(String)
        }
        var result = ""
        var pending: [Part] = [.node(root)]
        while let part = pending.popLast() {
            switch part {
            case .text(let text):
                result += text
            case .node(let node):
                let resultType: TLAValue?
                if !resolved {
                    resultType = nil
                } else if node.resultType == .int {
                    resultType = .string("int")
                } else {
                    guard let representation = integerRepresentation(node.resultType, program: program) else { return nil }
                    resultType = representation.type
                }
                var suffix = resultType.map { ">>, resultType |-> \($0)" } ?? ">>"
                let operation: String
                switch node.operation {
                case .value(.integer(let value)): operation = "<<\"literal\", \(TLAValue.int(value))>>"
                case .stateVariable(let id): operation = "<<\"state\", \(id.ordinal)>>"
                case .boundValue(let id): operation = "<<\"binding\", \(id.ordinal)>>"
                case .add: operation = "\"add\""
                case .convert:
                    guard resolved, let child = program.integerReadComputation(node),
                          child.hasSameOccurrence(as: node.children[0]),
                          let representation = integerRepresentation(child.resultType, program: program)
                    else { return nil }
                    operation = "\"convert\""
                    let data = TLAValue.record([
                        "sourceType": representation.type, "destinationType": .string("int"),
                        "formalDomain": representation.domain, "cases": representation.cases,
                    ])
                    suffix += ", projection |-> \(data)"
                default: return nil
                }
                result += "[operation |-> \(operation), children |-> <<"
                pending.append(.text(suffix + "]"))
                if let childAliases {
                    guard childAliases.count == node.children.count,
                          (node.operation == .add && childAliases.count == 2)
                            || (node.operation == .convert && childAliases.count == 1)
                            || (node.operation != .add && node.operation != .convert && childAliases.isEmpty)
                    else { return nil }
                    result += childAliases.joined(separator: ", ")
                } else if node.operation == .add {
                    guard node.children.count == 2 else { return nil }
                    pending.append(.node(node.children[1]))
                    pending.append(.text(", "))
                    pending.append(.node(node.children[0]))
                } else if node.operation == .convert {
                    pending.append(.node(node.children[0]))
                } else if !node.children.isEmpty {
                    return nil
                }
            }
        }
        return result
    }

    private static func comparisonProjections(
        _ definition: StraightLineAssignmentCheck.VerifiedDefinition, program: CompiledProgram
    ) -> String? {
        guard !definition.readProjections.isEmpty else { return "" }
        var pending = [(definition.original, definition.value)]
        var next = definition.readProjections.makeIterator()
        var projection = next.next()
        var pop = 0
        var entries: [String] = []
        while let (original, returned) = pending.popLast() {
            pop += 1
            if returned.operation == .convert {
                guard let observed = projection, observed.pop == pop,
                      observed.original.hasSameOccurrence(as: original),
                      observed.wrapper.hasSameOccurrence(as: returned),
                      original.operation == observed.child.operation,
                      observed.expectedType == .int, returned.resultType == observed.expectedType,
                      observed.incomingType == observed.child.resultType,
                      returned.children.count == 1,
                      returned.children[0].hasSameOccurrence(as: observed.child),
                      let representation = integerRepresentation(observed.incomingType, program: program)
                else { return nil }
                entries.append("[pop |-> \(pop), sourceType |-> \(representation.type), destinationType |-> \(TLAValue.string("int")), formalDomain |-> \(representation.domain), cases |-> \(representation.cases)]")
                projection = next.next()
            } else {
                guard original.operation == returned.operation, original.children.count == returned.children.count
                else { return nil }
                pending.append(contentsOf: zip(original.children, returned.children))
            }
        }
        guard projection == nil else { return nil }
        return ", readProjections |-> <<" + entries.joined(separator: ", ") + ">>"
    }

    static func verifiedAssignmentDefinitionRows(_ verified: [StraightLineAssignmentCheck.VerifiedDefinition],
                                                 program: CompiledProgram) -> [String]? {
        var rows: [String] = []
        for definition in verified {
            guard let original = verifiedExpression(definition.original, resolved: false, program: program),
                  let value = verifiedExpression(definition.value, resolved: true, program: program),
                  let projections = comparisonProjections(definition, program: program) else { return nil }
            rows.append("[binder |-> \(definition.binder.ordinal), original |-> \(original), value |-> \(value)\(projections)]")
        }
        return rows
    }

    /// Project the verifier's two returned roots along the physical plan's child positions.
    private static func verifiedNodes(_ plan: OrderedRHSPhysicalAction.Plan, row: Int) -> String? {
        let count = plan.kinds.count
        guard count > 0, plan.left.count == count, plan.right.count == count else { return nil }
        var definitions = ["RHSOutputCell\(count) == RHSOutputRoot"]
        var children = Set<Int>()
        for index in plan.kinds.indices.reversed() where plan.kinds[index] == .string("add") {
            guard case .int(let left) = plan.left[index], case .int(let right) = plan.right[index],
                  (1..<(index + 1)).contains(left), (1..<(index + 1)).contains(right),
                  children.insert(left).inserted, children.insert(right).inserted else { return nil }
            definitions.append("RHSOutputCell\(left) == RHSOutputCell\(index + 1).children[1]")
            definitions.append("RHSOutputCell\(right) == RHSOutputCell\(index + 1).children[2]")
        }
        guard children.count == count - 1 else { return nil }
        let cells = (1...count).map { "RHSOutputCell\($0)" }.joined(separator: ", ")
        let bindings = definitions.joined(separator: "\n              ")
        let root = "RHSOutputVerifiedDefinitions[\(row)]"
        return """
        (LET RHSOutputCells(RHSOutputRoot) ==
             LET
              \(bindings)
             IN <<\(cells)>>
         IN [original |-> RHSOutputCells(\(root).original), value |-> RHSOutputCells(\(root).value)])
        """
    }

    private static func factoredVerifiedRows(_ verified: [StraightLineAssignmentCheck.VerifiedDefinition],
                                             program: CompiledProgram) -> (rows: [String], aliases: [String])? {
        var rows: [String] = []
        var aliases: [String] = []
        func emit(_ root: CompiledExpression, name: String, resolved: Bool) -> Bool {
            var pending = [(root, name)]
            var row: [String] = []
            while let (node, alias) = pending.popLast() {
                let children = node.children.indices.map { alias + "C" + String($0 + 1) }
                guard let value = verifiedExpression(node, resolved: resolved, program: program,
                                                     childAliases: children) else { return false }
                row.append("LOCAL \(alias) == \(value)")
                pending.append(contentsOf: zip(node.children, children))
            }
            aliases.append(contentsOf: row.reversed())
            return true
        }
        for (index, definition) in verified.enumerated() {
            let original = "RHSWordOriginal" + String(index + 1)
            let value = "RHSWordReturned" + String(index + 1)
            guard emit(definition.original, name: original, resolved: false),
                  emit(definition.value, name: value, resolved: true),
                  let projection = comparisonProjections(definition, program: program) else { return nil }
            let definitionRow = "RHSWordVerifiedDefinitionRow" + String(index + 1)
            aliases.append("LOCAL \(definitionRow) == [binder |-> \(definition.binder.ordinal), original |-> \(original), value |-> \(value)\(projection)]")
            rows.append(definitionRow)
        }
        return (rows, aliases)
    }

    /// The route calculus uses the same authored and physical columns for both representations.
    /// The two callers only bind their own table and certificate names.
    private static let assignmentRouteProof = #"""
        THEOREM ActualRenderedRightHandSidesNameTheAuthoredWriters ==
            \A index \in DOMAIN RHSOutputRows :
                RHSOutputInput!Rule!PhysicalAssignmentReadsNameWriters(RHSOutputRows, index, RHSOutputPlans[index])
        PROOF
        <1>domain. /\ Len(RHSOutputRows) \in Nat
                   /\ DOMAIN RHSOutputRows = 1..Len(RHSOutputRows)
                   /\ DOMAIN RHSOutputRows = DOMAIN RHSOutputPlans
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
                DEF RHSOutputInput!Rule!SupportedAssignmentList
        <1>counts. RHSOutputNodeCounts = RHSOutputInput!MasterNodeCounts
            BY ONLY IsaM("simp") DEF RHSOutputNodeCounts, RHSOutputInput!MasterNodeCounts
        <1>kinds. RHSOutputNodeKinds = RHSOutputInput!MasterNodeKinds
            BY ONLY IsaM("simp") DEF RHSOutputNodeKinds, RHSOutputInput!MasterNodeKinds
        <1>literals. RHSOutputNodeLiterals = RHSOutputInput!MasterNodeLiterals
            BY ONLY SMT DEF RHSOutputNodeLiterals, RHSOutputInput!MasterNodeLiterals
        <1>children. /\ RHSOutputNodeLeft = RHSOutputInput!MasterNodeLeft
                     /\ RHSOutputNodeRight = RHSOutputInput!MasterNodeRight
            BY ONLY IsaM("simp")
                DEF RHSOutputNodeLeft, RHSOutputNodeRight, RHSOutputInput!MasterNodeLeft, RHSOutputInput!MasterNodeRight
        <1>. TAKE index \in DOMAIN RHSOutputRows
        <1>. DEFINE physical == RHSOutputPlans[index]
                    expected == RHSOutputInput!Rule!AssignmentRhsPlan(RHSOutputRows[index])
        <1>physicalDomain. index \in DOMAIN RHSOutputPlans
            BY ONLY <1>domain, (index \in DOMAIN RHSOutputRows), SMT
        <1>sourceDomain. index \in DOMAIN RHSOutputInput!MasterNodeCounts
            BY ONLY <1>counts, <1>physicalDomain, SMT DEF RHSOutputPlans
        <1>shape. /\ physical.count = expected.count
                  /\ expected.count = RHSOutputInput!MasterNodeCounts[index]
            <2>source. RHSOutputRows[index].emitted.count = RHSOutputInput!MasterNodeCounts[index]
                BY ONLY <1>sourceDomain, RHSOutputInput!MasterRowsProjectEmittedColumns, SMT DEF RHSOutputRows
            <2>expected. expected.count = RHSOutputRows[index].emitted.count
                BY ONLY DEF expected, RHSOutputInput!Rule!AssignmentRhsPlan, RHSOutputInput!Rule!ExtractedNodePlan
            <2>actual. physical.count = RHSOutputNodeCounts[index]
                BY ONLY <1>physicalDomain, SMT DEF physical,RHSOutputPlans
            <2>. QED BY ONLY <2>source,<2>expected,<2>actual,<1>counts
        <1>physicalColumns. /\ physical.kinds = RHSOutputNodeKinds[index]
                            /\ physical.literals = RHSOutputNodeLiterals[index]
                            /\ physical.left = RHSOutputNodeLeft[index]
                            /\ physical.right = RHSOutputNodeRight[index]
            BY ONLY <1>physicalDomain, SMT DEF physical, RHSOutputPlans
        <1>nodeColumn. RHSOutputRows[index].emitted.nodes = RHSOutputInput!MasterNodes(index)
            BY ONLY <1>sourceDomain, RHSOutputInput!MasterRowsProjectEmittedColumns, SMT DEF RHSOutputRows
        <1>. DEFINE cell(node) == RHSOutputRows[index].emitted.nodes[node]
        <1>sourceCells. \A node \in 1..expected.count :
            /\ cell(node).kind = RHSOutputInput!MasterNodeKinds[index][node]
            /\ cell(node).payload = (IF cell(node).kind = "read"
                                    THEN RHSOutputInput!MasterNodeReadKeys[index][node]
                                    ELSE RHSOutputInput!MasterNodeLiterals[index][node])
            /\ cell(node).left = RHSOutputInput!MasterNodeLeft[index][node]
            /\ cell(node).right = RHSOutputInput!MasterNodeRight[index][node]
            <2>. TAKE node \in 1..expected.count
            <2>node. node \in 1..RHSOutputInput!MasterNodeCounts[index]
                BY ONLY <1>shape, (node \in 1..expected.count), SMT
            <2>kind. cell(node).kind = RHSOutputInput!MasterNodeKinds[index][node]
                BY ONLY <2>node, <1>nodeColumn, SMT DEF cell,RHSOutputInput!MasterNodes
            <2>payload. cell(node).payload = (IF cell(node).kind = "read"
                                             THEN RHSOutputInput!MasterNodeReadKeys[index][node]
                                             ELSE RHSOutputInput!MasterNodeLiterals[index][node])
                BY ONLY <2>node,<2>kind,<1>nodeColumn,SMT DEF cell,RHSOutputInput!MasterNodes
            <2>children. /\ cell(node).left = RHSOutputInput!MasterNodeLeft[index][node]
                         /\ cell(node).right = RHSOutputInput!MasterNodeRight[index][node]
                BY ONLY <2>node, <1>nodeColumn, SMT DEF cell,RHSOutputInput!MasterNodes
            <2>. QED BY ONLY <2>kind, <2>payload, <2>children
        <1>expectedCells. \A node \in 1..expected.count :
            /\ expected.kinds[node] = cell(node).kind
            /\ (expected.kinds[node] = "literal" => expected.literals[node] = cell(node).payload)
            /\ (expected.kinds[node] = "read" => expected.reads[node] = cell(node).payload)
            /\ expected.left[node] = cell(node).left
            /\ expected.right[node] = cell(node).right
            <2>. TAKE node \in 1..expected.count
            <2>kind. expected.kinds[node] = cell(node).kind
                BY ONLY (node \in 1..expected.count), SMT DEF cell, expected,
                    RHSOutputInput!Rule!AssignmentRhsPlan, RHSOutputInput!Rule!ExtractedNodePlan
            <2>literals. expected.kinds[node] = "literal" => expected.literals[node] = cell(node).payload
                BY ONLY <2>kind, (node \in 1..expected.count), SMT DEF cell, expected,
                    RHSOutputInput!Rule!AssignmentRhsPlan, RHSOutputInput!Rule!ExtractedNodePlan
            <2>reads. expected.kinds[node] = "read" => expected.reads[node] = cell(node).payload
                BY ONLY <2>kind, (node \in 1..expected.count), SMT DEF cell, expected,
                    RHSOutputInput!Rule!AssignmentRhsPlan, RHSOutputInput!Rule!ExtractedNodePlan
            <2>children. /\ expected.left[node] = cell(node).left
                         /\ expected.right[node] = cell(node).right
                BY ONLY (node \in 1..expected.count), SMT DEF cell, expected,
                    RHSOutputInput!Rule!AssignmentRhsPlan, RHSOutputInput!Rule!ExtractedNodePlan
            <2>. QED BY ONLY <2>kind, <2>literals, <2>reads, <2>children
        <1>ops. RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch(RHSOutputRows[index], physical)
            <2>nodes. \A node \in 1..expected.count :
                /\ physical.kinds[node] = expected.kinds[node]
                /\ (expected.kinds[node] = "literal" => physical.literals[node] = expected.literals[node])
                /\ (expected.kinds[node] = "add" =>
                      /\ physical.left[node] = expected.left[node]
                      /\ physical.right[node] = expected.right[node])
                BY ONLY <1>physicalColumns, <1>sourceCells, <1>expectedCells, <1>kinds, <1>literals, <1>children, SMT
            <2>. QED BY ONLY <1>shape, <2>nodes DEF RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch, expected
        <1>targetColumns. RHSOutputLoweredTargets = RHSOutputInput!MasterTargets
            BY ONLY IsaM("simp") DEF RHSOutputLoweredTargets, RHSOutputInput!MasterTargets
        <1>targets. \A prior \in DOMAIN RHSOutputRows :
            RHSOutputRows[prior].target = RHSOutputLoweredTargets[prior]
            <2>. TAKE prior \in DOMAIN RHSOutputRows
            <2>domain. prior \in DOMAIN RHSOutputInput!MasterNodeCounts
                BY ONLY (prior \in DOMAIN RHSOutputRows),<1>domain,<1>counts,SMT DEF RHSOutputPlans
            <2>source. RHSOutputRows[prior].target = RHSOutputInput!MasterTargets[prior]
                BY ONLY <2>domain, RHSOutputInput!MasterRowsProjectEmittedColumns, SMT DEF RHSOutputRows
            <2>. QED BY ONLY <2>source,<1>targetColumns
        <1>reads. \A node \in 1..expected.count : expected.kinds[node] = "read" =>
                /\ expected.reads[node] \in RHSOutputInput!MasterFields
                /\ RHSOutputInput!Rule!CopyReceiptNamesWriter(RHSOutputRows, index - 1, expected.reads[node], physical.reads[node])
            <2>. SUFFICES ASSUME NEW node \in 1..expected.count, expected.kinds[node] = "read"
                PROVE /\ expected.reads[node] \in RHSOutputInput!MasterFields
                      /\ RHSOutputInput!Rule!CopyReceiptNamesWriter(RHSOutputRows, index - 1, expected.reads[node], physical.reads[node])
                OBVIOUS
            <2>. DEFINE key == RHSOutputInput!MasterNodeReadKeys[index][node]
                        reference == RHSOutputNodeReads[index][node]
                        writer == RHSOutputInput!Rule!CopyReceiptOrdinal(reference)
            <2>projected. /\ key = expected.reads[node] /\ reference = physical.reads[node]
                <3>physical. reference = physical.reads[node]
                    BY ONLY <1>physicalDomain, SMT DEF reference, physical, RHSOutputPlans
                <3>authored. key = expected.reads[node]
                    BY ONLY <1>sourceCells, <1>expectedCells, (node \in 1..expected.count),
                        (expected.kinds[node] = "read"), SMT DEF key
                <3>. QED BY ONLY <3>physical, <3>authored
            <2>slot. /\ node \in 1..RHSOutputInput!MasterNodeCounts[index]
                     /\ RHSOutputInput!MasterNodeKinds[index][node] = "read"
                BY ONLY <1>shape, <1>sourceCells, <1>expectedCells, (node \in 1..expected.count),
                    (expected.kinds[node] = "read"), SMT
            <2>field. key \in RHSOutputInput!MasterFields
                BY ONLY <1>sourceDomain, <2>slot, SMT
                    DEF key, RHSOutputInput!MasterNodeCounts, RHSOutputInput!MasterNodeReadKeys, RHSOutputInput!MasterFields
            <2>positionColumns. /\ writer \in 0..(index - 1)
                                /\ (writer = 0 \/ RHSOutputLoweredTargets[writer] = key)
                                /\ \A prior \in 1..(index - 1) :
                                      RHSOutputLoweredTargets[prior] = key => prior <= writer
                BY ONLY <1>sourceDomain, <2>slot, SMT
                    DEF key, reference, writer, RHSOutputLoweredTargets,
                        RHSOutputInput!MasterNodeCounts, RHSOutputInput!MasterNodeKinds, RHSOutputInput!MasterNodeReadKeys,
                        RHSOutputNodeReads, RHSOutputInput!Rule!CopyReceiptOrdinal
            <2>earlierRows. /\ 1..(index - 1) \subseteq DOMAIN RHSOutputRows
                            /\ (writer # 0 => writer \in DOMAIN RHSOutputRows)
                BY ONLY <1>domain, (index \in DOMAIN RHSOutputRows), <2>positionColumns, SMT
            <2>position. RHSOutputInput!Rule!LastDirectCopy(RHSOutputRows, index - 1, key, writer)
                BY ONLY <1>targets, <2>positionColumns, <2>earlierRows, SMT DEF RHSOutputInput!Rule!LastDirectCopy
            <2>reference. reference = RHSOutputInput!Rule!DirectCopyReference(key, writer)
                BY ONLY <1>sourceDomain, <2>slot, SMT
                    DEF key, reference, writer, RHSOutputInput!MasterNodeCounts, RHSOutputInput!MasterNodeKinds,
                        RHSOutputInput!MasterNodeReadKeys, RHSOutputNodeReads,
                        RHSOutputInput!Rule!CopyReceiptOrdinal, RHSOutputInput!Rule!DirectCopyReference
            <2>. QED BY ONLY <2>projected, <2>field, <2>position, <2>reference, SMT
                DEF writer, RHSOutputInput!Rule!CopyReceiptNamesWriter
        <1>fieldKeys. RHSOutputKeys = RHSOutputInput!MasterFields
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
        <1>named. RHSOutputInput!Rule!PhysicalAssignmentReadsNameWriters(RHSOutputRows, index, physical)
            BY ONLY <1>ops, <1>reads, <1>fieldKeys, SMT DEF RHSOutputInput!Rule!PhysicalAssignmentReadsNameWriters, expected
        <1>. QED BY ONLY <1>named DEF physical

        THEOREM ActualRenderedRightHandSidesMatchAuthoredAssignmentRoutes ==
            \A index \in DOMAIN RHSOutputRows :
                RHSOutputInput!Rule!PhysicalAssignmentReadsMatchRoutes(RHSOutputRows, index, RHSOutputPlans[index])
        PROOF
        <1>domain. /\ Len(RHSOutputRows) \in Nat
                   /\ DOMAIN RHSOutputRows = 1..Len(RHSOutputRows)
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
                DEF RHSOutputInput!Rule!SupportedAssignmentList
        <1>. TAKE index \in DOMAIN RHSOutputRows
        <1>range. index \in 1..Len(RHSOutputRows)
            BY ONLY <1>domain, (index \in DOMAIN RHSOutputRows), SMT
        <1>. QED BY ONLY <1>range, <1>domain, (index \in DOMAIN RHSOutputRows),
            ActualRenderedRightHandSidesNameTheAuthoredWriters, RHSOutputUsesTheMachineIntegerDomain,
            RHSOutputInput!Rule!NamedAssignmentOperandsMatchTheirRoutes, SMT
        """#

    private static func configuredAssignmentRouteProof() -> String {
        assignmentRouteProof
            .replacingOccurrences(of: "RHSOutputInput!Master", with: "Master")
            .replacingOccurrences(of: "RHSOutputInput!Rule!", with: "")
            .replacingOccurrences(of: "RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory",
                                  with: "RHSWordSourceRowsAreSupportedAndMatchTheActionInventory")
            .replacingOccurrences(of: "RHSOutputUsesTheMachineIntegerDomain",
                                  with: "RHSWordUsesTheMachineIntegerDomain")
            .replacingOccurrences(of: "RHSOutputNodeCounts", with: "RHSWordCounts")
            .replacingOccurrences(of: "RHSOutputNodeKinds", with: "RHSWordKinds")
            .replacingOccurrences(of: "RHSOutputNodeLiterals", with: "RHSWordLiterals")
            .replacingOccurrences(of: "RHSOutputNodeLeft", with: "RHSWordLeft")
            .replacingOccurrences(of: "RHSOutputNodeRight", with: "RHSWordRight")
            .replacingOccurrences(of: "RHSOutputNodeReads", with: "RHSWordReads")
            .replacingOccurrences(of: "RHSOutputLoweredTargets", with: "RHSWordLoweredTargets")
            .replacingOccurrences(of: "RHSOutputPlans", with: "RHSWordPlans")
            .replacingOccurrences(of: "RHSOutputRows", with: "MasterRows")
            .replacingOccurrences(of: "RHSOutputKeys", with: "RHSWordFields")
    }

    /// Source-bound read and guard obligations for the tagged configured output.
    /// The caller imports the normal ConfiguredPhysical companion of this exact module.
    static func configuredReadProof(
        _ rendered: RenderedModule, program: CompiledProgram, selected actionID: ActionID,
        assignmentTargets: [BinderID: VariableID], comparison: StraightLineAssignmentCheck.CompiledComparison,
        source: AuthoredCopySyntax.ArithmeticProofInput
    ) throws -> (name: String, bytes: Data, configuration: String)? {
        let cfg = try rendered.configuration.render(usesSymmetryReduction: false)
        let intrinsic = Set(rendered.configuration.intrinsicInvariants)
        let cfgProof: String
        let cfgTheorem: String
        if let selection = OrderedRHSCFGProof.normalSelection(cfg: cfg, intrinsicInvariants: intrinsic) {
            cfgProof = selection.proof
            cfgTheorem = "NormalOrderedRHSCFGSelectsSpecDeadlockAndEvaluationChecking"
        } else if let selection = OrderedRHSCFGProof.normalTotalSelection(cfg: cfg, intrinsicInvariants: intrinsic) {
            cfgProof = selection
            cfgTheorem = "NormalOrderedRHSCFGSelectsSpecAndDeadlock"
        } else {
            return nil
        }
        let module = rendered.renderedModuleSource
        guard let wire = try ConfiguredInt64.checkingModuleComponents(module).wire,
              let fairness = StraightLineRenderedActionCheck.emittedSpecFairness(
                in: module.components(separatedBy: "\n"), frameFields: program.layout.variables.map(\.formalName)),
              let actionLayout = program.layout.actions.first(where: { $0.id == actionID }),
              source.ordinal == actionID.ordinal,
              source.label.utf8.elementsEqual(actionLayout.declaration.name.utf8),
              let counter = program.layout.variables.first(where: { $0.declaration.origin == .programCounter }),
              case .and(.guard_(let gate), let body) = program[actionID].body,
              let destination = controlDestination(in: body, for: counter.id),
              let verified = program.verifiedDefinitions[actionID],
              let definitions = factoredVerifiedRows(verified, program: program) else { return nil }
        let fields = program.layout.variables.filter { $0.declaration.origin == .source }
        let exit = try CompiledValue.controlLocation(destination).rendered(using: program.layout)
        guard let decoded = OrderedRHSPhysicalAction.decode(in: module, action: actionLayout.renderedName,
            body: body, fields: fields, counter: counter, destination: exit.description, program: program,
            assignmentTargets: assignmentTargets, verified: verified, comparison: comparison) else { return nil }
        let captures = decoded.action.captures
        func tuple(_ terms: [String]) -> String { "<<\(terms.joined(separator: ", "))>>" }
        func scoped(_ prefix: ArraySlice<OrderedRHSPhysicalAction.Capture>, _ term: String) -> String {
            prefix.reversed().reduce(term) { body, capture in
                let definition = "(LET \(capture.binding) == \(capture.rhs) IN \(body))"
                return capture.additionNodes.reversed().reduce(definition) { continuation, site in
                    "(IF \(capture.guards[site - 1]) THEN \(continuation) ELSE <<>>)"
                }
            }
        }
        // Only the two helper identifiers can change spelling. Decode the
        // physical syntax first, before importing its reviewed helper aliases.
        func aliases(_ fragment: String) -> String {
            fragment.replacingOccurrences(of: "\\b\(wire.add)\\b", with: "ConfiguredPhysicalAdd", options: .regularExpression)
                .replacingOccurrences(of: "\\b\(wire.canAdd)\\b", with: "ConfiguredPhysicalCanAdd", options: .regularExpression)
        }
        let name = rendered.moduleName + "ConfiguredReadProof" + String(actionID.ordinal)
        let nodes = captures.enumerated().compactMap { verifiedNodes($0.element.plan, row: $0.offset + 1) }
        guard nodes.count == captures.count else { return nil }
        let nodeRows = nodes.indices.map { "RHSWordVerifiedNodeRow" + String($0 + 1) }
        let nodeAliases = zip(nodeRows, nodes).map { "LOCAL \($0.0) == \($0.1)" }.joined(separator: "\n")
        let stateTerms = fields.map(\.formalName)
        let entryType = stateTerms.map { "\($0) \\in ConfiguredValues" }.joined(separator: " /\\ ")
        let keys = TLAValue.set(Set(fields.map { .string($0.declaration.name) }))
        let rawEntry = lookup(fields, primed: false)
        func column(_ path: KeyPath<OrderedRHSPhysicalAction.Plan, [TLAValue]>) -> String {
            tuple(captures.map { TLAValue.tuple($0.plan[keyPath: path]).description })
        }
        let counts = TLAValue.tuple(captures.map { .int($0.plan.kinds.count) })
        let starts = TLAValue.tuple(captures.map { .tuple($0.starts.map(TLAValue.int)) })
        let guardRows = captures.enumerated().map { row, capture in
            tuple(capture.terms.indices.map { node in
                let guard_ = capture.guards[node]
                let local = capture.additionNodes.prefix { $0 < node + 1 }.reversed().reduce("<<\(guard_)>>") {
                    rest, site in "(IF \(capture.guards[site - 1]) THEN \(rest) ELSE <<>>)"
                }
                return aliases(scoped(captures.prefix(row), local))
            })
        }
        let leafRows = captures.enumerated().map { row, capture in
            tuple(capture.terms.indices.map { node in
                guard capture.plan.kinds[node] != .string("add") else { return "<<>>" }
                let local = capture.additionNodes.prefix { $0 < node + 1 }.reversed().reduce(capture.terms[node]) {
                    rest, site in "(IF \(capture.guards[site - 1]) THEN \(rest) ELSE <<>>)"
                }
                return aliases(scoped(captures.prefix(row), local))
            })
        }
        var canonical: [String] = []
        var canonicalNames: [[String]] = []
        var obligations: [String] = []
        for (row, capture) in captures.enumerated() {
            var names: [String] = []
            for node in capture.terms.indices {
                let key = "RHSWordCell\(row + 1)_\(node + 1)"
                let guards = capture.additionNodes.prefix { $0 <= node + 1 }
                let observation = guards.reversed().reduce("<<\(capture.terms[node])>>") { rest, guardSite in
                    "(IF \(capture.guards[guardSite - 1]) THEN \(rest) ELSE <<>>)"
                }
                let actual = aliases(scoped(captures.prefix(row), observation))
                let prior = (canonicalNames.flatMap { $0 } + names).map { $0 + "Canonical" }
                canonical.append("""
                LOCAL \(key) == \(actual)
                THEOREM \(key)Canonical ==
                    RHSWordEntryCanonical => (\(key) # <<>> => \(key)[1] \\in ConfiguredValues)
                BY ONLY \((prior + ["ConfiguredPhysicalAddRefinesSignedAddition", "SMT"]).joined(separator: ", "))
                    DEF \((["RHSWordEntryCanonical", key] + canonicalNames.flatMap { $0 } + names
                              + ["ConfiguredValues", "ConfiguredHigh", "ConfiguredLimb"]).joined(separator: ", "))
                """)
                names.append(key)
                obligations.append("\(key)Canonical")
            }
            canonicalNames.append(names)
        }
        var observations: [String] = []
        var readLabels: [String] = []
        var readProjections: [String] = []
        for (row, capture) in captures.enumerated() {
            let count = capture.plan.kinds.count
            let root = "RHSWordReturned" + String(row + 1)
            var paths: [Int: [Int]] = [count: []]
            for i in capture.plan.kinds.indices.reversed() where capture.plan.kinds[i] == .string("add") {
                guard let path = paths[i + 1], case .int(let left) = capture.plan.left[i],
                      case .int(let right) = capture.plan.right[i] else { return nil }
                paths[left] = path + [1]
                paths[right] = path + [2]
            }
            for (node, read) in decoded.assignments[row].rhsReads.enumerated() where read != .tuple([]) {
                guard case .tuple(let parts) = read, parts.count == 3,
                      case .int(let ordinal) = parts[1] else { return nil }
                let op: String
                let reference: String
                let tag: String
                switch parts[0] {
                case .string("state"):
                    guard let field = fields.first(where: { $0.id.ordinal == ordinal }) else { return nil }
                    tag = "state"
                    reference = field.formalName
                case .string("binding"):
                    guard case .int(let slot) = parts[2], slot > 0, slot <= row,
                          decoded.assignments[slot - 1].binder.ordinal == ordinal else { return nil }
                    tag = "binding"
                    reference = captures[slot - 1].binding
                default: return nil
                }
                op = TLAValue.tuple([.string(tag), .int(ordinal)]).description
                let earlier = capture.additionNodes.prefix { $0 < node + 1 }
                func reached(_ value: String) -> String {
                    let expression = earlier.reversed().reduce("<<\(value)>>") { rest, site in
                        "(IF \(capture.guards[site - 1]) THEN \(rest) ELSE <<>>)"
                    }
                    return aliases(scoped(captures.prefix(row), expression))
                }
                guard let path = paths[node + 1] else { return nil }
                var parent = root
                var returned = verified[row].value
                var aliasesOnPath: [String] = []
                for child in path {
                    guard returned.children.indices.contains(child - 1) else { return nil }
                    aliasesOnPath.append(parent)
                    parent += "C" + String(child)
                    returned = returned.children[child - 1]
                }
                let alias = parent
                let child = returned.operation == .convert ? alias + "C1" : alias
                let route = #"IF checked.operation = "convert" THEN checked.children[1] ELSE checked"#
                let projection = returned.operation == .convert ? "checked.operation = \"convert\"" : "checked.operation # \"convert\""
                let nodeRow = nodeRows[row]
                let neededDefinitions = ([nodeRow] + aliasesOnPath).joined(separator: ", ")
                let tagComparison = child == alias ? #"# "convert""# : #"= "convert""#
                let childFact = child == alias ? "" : ", <2>selected"
                let selectedChild = child == alias ? "" : """
                    <2>selected. \(alias).children[1] = \(child)
                        BY ONLY DEF \(alias)
                """
                let label = "RHSWordRead\(row + 1)_\(node + 1)"
                readLabels.append(label)
                readProjections.append("""
                    LET checked == RHSOutputVerifiedNodes[\(row + 1)].value[\(node + 1)]
                        child == \(route)
                    IN /\\ \(projection)
                       /\\ child.operation = \(op)
                       /\\ RHSWordObserved.terms[\(row + 1)][\(node + 1)] = \(label)Selected
                """)
                observations.append("""
                LOCAL \(label)Actual == \(reached(capture.terms[node]))
                LOCAL \(label)Selected == \(reached(reference))
                THEOREM \(label) ==
                    LET checked == RHSOutputVerifiedNodes[\(row + 1)].value[\(node + 1)]
                        child == \(route)
                    IN /\\ \(projection)
                       /\\ child.operation = \(op)
                       /\\ RHSWordObserved.terms[\(row + 1)][\(node + 1)] = \(label)Selected
                <1>identity. LET checked == RHSOutputVerifiedNodes[\(row + 1)].value[\(node + 1)]
                                  child == \(route)
                              IN /\\ \(projection)
                                 /\\ child.operation = \(op)
                    <2>path. RHSOutputVerifiedNodes[\(row + 1)].value[\(node + 1)] = \(alias)
                        <3>row. RHSOutputVerifiedNodes[\(row + 1)] = \(nodeRow)
                            BY ONLY SMT DEF RHSOutputVerifiedNodes
                        <3>definition. RHSOutputVerifiedDefinitions[\(row + 1)].value = \(root)
                            <4>index. RHSOutputVerifiedDefinitions[\(row + 1)] = RHSWordVerifiedDefinitionRow\(row + 1)
                                BY ONLY SMT DEF RHSOutputVerifiedDefinitions
                            <4>value. RHSWordVerifiedDefinitionRow\(row + 1).value = \(root)
                                BY ONLY DEF RHSWordVerifiedDefinitionRow\(row + 1)
                            <4>. QED BY ONLY <4>index, <4>value
                        <3>value. \(nodeRow).value[\(node + 1)] = \(alias)
                            BY ONLY <3>definition, SMT DEF \(neededDefinitions)
                        <3>. QED BY ONLY <3>row, <3>value
                    <2>operation. \(child).operation = \(op)
                        BY ONLY DEF \(child)
                    <2>tag. \(alias).operation \(tagComparison)
                        BY ONLY DEF \(alias)
                \(selectedChild)
                    <2>. QED BY ONLY <2>path, <2>tag, <2>operation\(childFact), SMT
                <1>binding. \(label)Actual = \(label)Selected
                    BY ONLY DEF \(label)Actual, \(label)Selected
                <1>cell. RHSWordObserved.terms[\(row + 1)][\(node + 1)] = \(label)Actual
                    <2>terms. RHSWordObserved.terms = RHSWordReachedTable
                        BY ONLY DEF RHSWordObserved
                    <2>index. RHSWordReachedTable[\(row + 1)][\(node + 1)] = RHSWordCell\(row + 1)_\(node + 1)
                        BY ONLY SMT DEF RHSWordReachedTable
                    <2>same. RHSWordCell\(row + 1)_\(node + 1) = \(label)Actual
                        BY ONLY DEF RHSWordCell\(row + 1)_\(node + 1), \(label)Actual
                    <2>. QED BY ONLY <2>terms, <2>index, <2>same
                <1>operand. RHSWordObserved.terms[\(row + 1)][\(node + 1)] = \(label)Selected
                    BY ONLY <1>binding, <1>cell
                <1>. QED BY ONLY <1>identity, <1>operand
                """)
            }
        }
        let projectionBody = readProjections.isEmpty ? "TRUE" : readProjections
            .map { "    /\\ " + $0.replacingOccurrences(of: "\n", with: "\n       ") }
            .joined(separator: "\n")
        let projectionProof = readLabels.isEmpty ? "BY ONLY DEF RHSWordReadProjections" :
            "BY ONLY " + readLabels.joined(separator: ", ") + " DEF RHSWordReadProjections"
        guard case .equal = gate.operation, gate.children.count == 2,
              gate.children[0].operation == .stateVariable(counter.id),
              case .controlLocation(let entryID) = gate.children[1].operation,
              let entryLayout = program.layout.controlLocations.first(where: { $0.id == entryID }),
              let evidence = OrderedRHSPhysicalAction.overflowProbes(in: rendered,
                  actionOrdinal: actionID.ordinal, paths: [captures], requiringNamedBefore: true)
        else { return nil }
        let entryWire = try CompiledValue.controlLocation(entryLayout.id).rendered(using: program.layout).description
        let actualWrites = decoded.action.writes
        let writeRoutes = TLAValue.function(Dictionary(uniqueKeysWithValues: actualWrites.map { (.string($0.key), $0.value) }))
        guard Set(actualWrites.keys) == Set(fields.map(\.declaration.name)) else { return nil }
        // A selected CFG invariant may also include failures from initializers
        // or other checks. Claim ownership only for the exact unary aggregate.
        let moduleLines = Set(module.split(separator: "\n").map(String.init))
        let failureLines = Set(rendered.evaluationFailureDeclarations)
        let selectedInvariant = evidence.aggregate.flatMap { aggregate in
            let owned = rendered.configuration.intrinsicInvariants.filter { name in
                let definition = "\(name) == ~(\(aggregate))"
                return moduleLines.contains(definition) && failureLines.contains(definition)
            }
            return owned.count == 1 ? owned.first : nil
        }
        let liveActions = program.layout.actions.filter { !$0.isTermination }
        let terminalActions = program.layout.actions.filter(\.isTermination)
        let wholeModule = liveActions.map(\.id) == [actionID] && terminalActions.count == 1
        let count = captures.count
        let pc = counter.formalName
        let transition = actionLayout.renderedName
        let terminal = wholeModule ? terminalActions[0].renderedName : ""
        let afterWire = lookup(fields, primed: true)
        let allPass = captures.enumerated().flatMap { row, capture in
            capture.additionNodes.map { "RHSWordObserved.guards[\(row + 1)][\($0)] = <<TRUE>>" }
        }.joined(separator: " /\\ ")
        let rawRoots = captures.reversed().reduce(tuple(captures.map(\.binding))) { continuation, capture in
            "(LET \(capture.binding) == \(capture.rhs) IN \(continuation))"
        }
        func also(_ defs: [String]) -> String { defs.map { ", " + $0 }.joined() }
        var sites: [String] = []
        var namedChecks: [String] = []
        var indexedProbes: [String] = []
        for (index, site) in evidence.sites.enumerated() {
            let at = index + 1
            guard let before = site.before else { return nil }
            let row = site.row
            let node = site.node
            let capture = captures[row - 1]
            guard case .int(let left) = capture.plan.left[node - 1],
                  case .int(let right) = capture.plan.right[node - 1] else { return nil }
            let failure = site.failed.name
            let op = site.operation.name
            let operands = site.operands.name
            let prefix = before.name
            let slot = "RHSWordNamedProbe\(at)"
            sites.append(slot)
            indexedProbes.append("""
            <2>at\(at). CASE k = \(at)
                <3>location. /\\ RHSWordProbeCoordinates[k] = <<\(row),\(node)>>
                             /\\ RHSWordNamedProbes[k] = \(slot)
                    BY ONLY <2>at\(at),SMT DEF RHSWordProbeCoordinates,RHSWordNamedProbes
                <3>children. /\\ RHSWordPlans[\(row)].left[\(node)] = \(left)
                             /\\ RHSWordPlans[\(row)].right[\(node)] = \(right)
                    BY ONLY SMT DEF RHSWordPlans,RHSWordCounts,RHSWordLeft,RHSWordRight
                <3>. QED BY ONLY <3>location,<3>children,\(slot)UsesTheActualCells,SMT
                    DEF \(slot),HistoryPrefix
            """)
            let lhs = "RHSWordObserved.terms[\(row)]"
            let leftCell = "RHSWordCell\(row)_\(left)"
            let rightCell = "RHSWordCell\(row)_\(right)"
            let earlierRoots = (1..<row).map { i in "RHSWordCell\(i)_\(captures[i - 1].plan.kinds.count)" }
            let rootDefinitions = also(earlierRoots)
            namedChecks.append("""
            LOCAL \(slot) ==
                IF \(failure)
                THEN <<[site |-> <<\(row),\(node)>>, operation |-> \(op),
                       operands |-> \(operands), before |-> \(prefix)]>>
                ELSE <<>>

            THEOREM \(slot)UsesTheActualCells ==
                /\\ (\(failure) <=> RHSWordSelected /\\ RHSWordObserved.guards[\(row)][\(node)] = <<FALSE>>)
                /\\ (\(failure) =>
                     /\\ \(op) = "addition"
                     /\\ \(operands) = <<\(lhs)[\(left)][1], \(lhs)[\(right)][1]>>
                     /\\ \(prefix) = [i \\in 1..\(row - 1) |-> RHSWordReachedRoots[i]])
            PROOF
            <1>fires. \(failure) <=> RHSWordSelected /\\ RHSWordObserved.guards[\(row)][\(node)] = <<FALSE>>
                BY ONLY SMT DEF \(failure),RHSWordSelected,RHSWordObserved,ConfiguredPhysicalCanAdd
            <1>operation. \(op) = "addition"
                BY ONLY DEF \(op)
            <1>operands. \(failure) => \(operands) = <<\(lhs)[\(left)][1], \(lhs)[\(right)][1]>>
                BY ONLY <1>fires,SMT DEF \(operands),RHSWordObserved,RHSWordReachedTable,
                    ConfiguredPhysicalCanAdd,\(leftCell),\(rightCell)
            <1>prefix. \(failure) => \(prefix) = [i \\in 1..\(row - 1) |-> RHSWordReachedRoots[i]]
                BY ONLY <1>fires,SMT DEF \(prefix),RHSWordObserved,RHSWordReachedRoots,
                    RHSWordReachedTable,RHSWordPlans,RHSWordCounts,ConfiguredPhysicalCanAdd\(rootDefinitions)
            <1>. QED BY ONLY <1>fires,<1>operation,<1>operands,<1>prefix
            """)
        }
        let rootCases = captures.enumerated().map { index, capture in
            let row = index + 1
            return """
                <2>root\(row). CASE i = \(row)
                    BY ONLY <2>root\(row),RHSWordPhysicalSuccess,SMT
                        DEF RHSWordRawRoots,RHSWordReachedRoots,RHSWordObserved,RHSWordReachedTable,
                            RHSWordPhysicalSuccess,RHSWordPlans,RHSWordCounts,RHSWordCell\(row)_\(capture.plan.kinds.count)
            """
        }.joined(separator: "\n")
        let rootCitations = captures.indices.map { "<2>root\($0 + 1)," }.joined()
        let probeCoordinates = tuple(evidence.sites.map { "<<\($0.row),\($0.node)>>" })
        let probeTerms = tuple(sites)
        let declarations = also(evidence.sites.flatMap { [$0.failed.name,$0.operands.name,$0.operation.name] + ($0.before.map { [$0.name] } ?? []) })
        let indexedFacts = also(sites.indices.map { "<2>at\($0 + 1)" })
        let disabled = "~ENABLED \(transition)" + (wholeModule ? " /\\ ~ENABLED Next" : "")
        let failedNames = evidence.sites.map { $0.failed.name }
        let allSitesSafe = failedNames.isEmpty ? "TRUE" : failedNames.map { "~" + $0 }.joined(separator: " /\\ ")
        let blockedActions = wholeModule ? [("selected",transition,""),("next","Next",",\(transition),\(terminal)")] : [("selected",transition,"")]
        let disabledSteps = blockedActions.map { label, action, extra in
            let blocked = failedNames.enumerated().map { index, name in
                #"""
                <1>\#(label)Site\#(index+1). \#(action) => ~\#(name)
                    BY ONLY SMT DEF \#(action),\#(name)\#(extra)
                """#
            }
            let refs = failedNames.indices.map { "<1>\(label)Site\($0+1), " }.joined()
            let safe = #"""
            <1>\#(label)Safe. \#(action) => RHSWordAllSitesSafe
                BY ONLY \#(refs)PTL DEF RHSWordAllSitesSafe
            <1>\#(label)Bool. \#(action) \in BOOLEAN BY ONLY SMT DEF \#(action)\#(extra)
            <1>\#(label)Enabled. ENABLED \#(action) => ENABLED RHSWordAllSitesSafe
                BY ONLY <1>\#(label)Safe,<1>\#(label)Bool,<1>bool,ENABLEDaxioms
            """#
            return (blocked + [safe]).joined(separator: "\n")
        }
        let enabledFacts = blockedActions.map { "<1>\($0.0)Enabled" }.joined(separator: ", ")
        let stateStep = #"""
        <1>bool. RHSWordAllSitesSafe \in BOOLEAN BY ONLY SMT DEF RHSWordAllSitesSafe
        <1>state. ENABLED RHSWordAllSitesSafe => RHSWordAllSitesSafe
            <2>binary. (RHSWordAllSitesSafe /\ TRUE) \in BOOLEAN BY ONLY <1>bool, SMT
            <2>true. TRUE \in BOOLEAN BY ONLY SMT
            <2>intro. RHSWordAllSitesSafe => (RHSWordAllSitesSafe /\ TRUE) BY ONLY PTL
            <2>lift. (ENABLED RHSWordAllSitesSafe) => ENABLED (RHSWordAllSitesSafe /\ TRUE)
                BY ONLY <1>bool,<2>binary,<2>intro,ENABLEDaxioms
            <2>factor. ASSUME ENABLED (RHSWordAllSitesSafe /\ TRUE) PROVE RHSWordAllSitesSafe
                <3>split. RHSWordAllSitesSafe /\ ENABLED TRUE
                    BY ONLY <1>bool,<2>true,(ENABLED (RHSWordAllSitesSafe /\ TRUE)),ENABLEDaxioms
                <3>. QED BY ONLY <3>split, PTL
            <2>. QED BY ONLY <2>lift,<2>factor,PTL
        """#
        let invariantClaim: String
        let invariantProof: String
        if let invariant = selectedInvariant, let aggregate = evidence.aggregate {
            invariantClaim = "       /\\ (~\(invariant) <=> RHSWordActualEvents # {})"
            invariantProof = """
            <1>aggregate. ~\(invariant) <=> RHSWordActualEvents # {}
                BY ONLY SMT DEF \(invariant),\(aggregate),RHSWordActualEvents,RHSWordNamedProbes,
                    ConfiguredPhysicalCanAdd\(also(sites))\(declarations)
            """
        } else {
            invariantClaim = ""
            invariantProof = ""
        }
        let wholeClaim: String
        let wholeProof: String
        if wholeModule {
            wholeClaim = """
                   /\\ (Next <=> \(transition) \\/ \(terminal))
                   /\\ (RHSWordSelected => ~\(terminal))
                   /\\ ((RHSWordSelected /\\ final.failure # <<>>) => ~Next)
            """
            wholeProof = """
            <1>whole. /\\ (Next <=> \(transition) \\/ \(terminal))
                       /\\ (RHSWordSelected => ~\(terminal))
                BY ONLY SMT DEF Next,\(terminal),RHSWordSelected
            <1>noNext. (RHSWordSelected /\\ final.failure # <<>>) => ~Next
                BY ONLY <1>whole,<1>advance,SMT
            """
        } else {
            wholeClaim = ""
            wholeProof = ""
        }
        let wholeCitations = (wholeModule ? ", <1>whole, <1>noNext" : "")
            + (selectedInvariant == nil ? "" : ", <1>aggregate")
        let physicalOutput = """
        RHSWordSelected == \(pc) = \(entryWire)
        RHSWordRawRoots == \(aliases(rawRoots))
        RHSWordReachedRoots ==
            [i \\in 1..\(count) |-> RHSWordObserved.terms[i][RHSWordPlans[i].count][1]]
        RHSWordAfterWire == [key \\in RHSWordFields |-> \(afterWire)]
        RHSWordFinalRoutes == \(writeRoutes)
        RHSWordPhysicalSuccess == \(allPass.isEmpty ? "TRUE" : allPass)
        RHSWordProbeCoordinates == \(probeCoordinates)
        \(namedChecks.joined(separator: "\n\n"))
        RHSWordNamedProbes == \(probeTerms)
        RHSWordActualEvents ==
            {cell[1] : cell \\in ({RHSWordNamedProbes[k] : k \\in DOMAIN RHSWordNamedProbes} \\ {<<>>})}
        LOCAL RHSWordAllSitesSafe == \(allSitesSafe)
        THEOREM RHSWordAnEmittedFailureDisablesItsAction ==
            RHSWordActualEvents # {} => (\(disabled))
        PROOF
        \(stateStep)
        \(disabledSteps.joined(separator: "\n"))
        <1>fired. RHSWordActualEvents # {} => ~RHSWordAllSitesSafe
            BY ONLY SMT DEF RHSWordAllSitesSafe,RHSWordActualEvents,RHSWordNamedProbes\(also(sites))
        <1>. QED BY ONLY \(enabledFacts),<1>state,<1>fired,PTL
        LOCAL DecodePrefix(words) == [i \\in DOMAIN words |-> Decode(words[i])]
        LOCAL RHSWordNamedPayload(event) ==
            << "integerOverflow", event.operation, DecodePrefix(event.operands) >>
        LOCAL RHSWordMatchingEvent(ghost, history, event) ==
            LET final == history[Len(MasterRows)]
            IN /\\ RenderedAssignmentFailsAt(ghost,Len(MasterRows),event.site[1],event.site[2])
               /\\ final.failure.site = event.site[1]
               /\\ final.failure.payload = RHSWordNamedPayload(event)
               /\\ final.completed = DecodePrefix(event.before)
        LOCAL RHSWordObservesActualOutput(ghost, history) ==
            LET final == history[Len(MasterRows)]
            IN /\\ (\(transition) <=>
                       RHSWordSelected /\\ final.failure = <<>>
                       /\\ \(pc)' = \(exit.description)
                       /\\ \\A key \\in RHSWordFields :
                           (RHSWordAfterWire[key] \\in Canonical /\\ Decode(RHSWordAfterWire[key]) = final.bindings[key]))
               /\\ (RHSWordActualEvents # {} <=> RHSWordSelected /\\ final.failure # <<>>)
               /\\ ((RHSWordSelected /\\ final.failure # <<>>) => (\(disabled)))
               /\\ \\A event \\in RHSWordActualEvents : RHSWordMatchingEvent(ghost,history,event)
        \(wholeClaim)
        \(invariantClaim)

        THEOREM ActualConfiguredWordOutputUsesCertifiedHistory ==
            ASSUME NEW ghost, NEW history,
                   ghost = NominalGhostInventory(MasterRows,RHSWordBefore,RHSWordPlans,RHSWordStarts),
                   SupportedAssignmentList(MasterRows),
                   RenderedAssignmentInventory(MasterRows,RHSWordBefore,ghost),
                   RHSWordEntryCanonical,
                   \\A i \\in DOMAIN MasterRows : GhostRowAgreesWithWordExecution(ghost,RHSWordObserved,i,Canonical,Decode),
                   RenderedAssignmentHistoryAt(MasterRows,RHSWordBefore,ghost,history,Len(MasterRows)),
                   AssignmentPrefixMeaning(RHSWordBefore,MasterRows,history,Len(MasterRows))
            PROVE RHSWordObservesActualOutput(ghost,history)
        PROOF
        <1>. DEFINE final == history[Len(MasterRows)]
        <1>named. \\A k \\in DOMAIN RHSWordNamedProbes :
            LET site == RHSWordProbeCoordinates[k]
                row == site[1]
                node == site[2]
                plan == RHSWordPlans[row]
                terms == RHSWordObserved.terms[row]
            IN /\\ (RHSWordNamedProbes[k] # <<>> <=>
                     RHSWordSelected /\\ RHSWordObserved.guards[row][node] = <<FALSE>>)
               /\\ (RHSWordNamedProbes[k] # <<>> =>
                    RHSWordNamedProbes[k][1] =
                         [site |-> site, operation |-> "addition",
                          operands |-> <<terms[plan.left[node]][1],terms[plan.right[node]][1]>>,
                          before |-> HistoryPrefix(RHSWordReachedRoots,row-1)])
            <2>. TAKE k \\in DOMAIN RHSWordNamedProbes
            <2>range. k \\in 1..\(sites.count)
                BY ONLY (k \\in DOMAIN RHSWordNamedProbes),SMT DEF RHSWordNamedProbes
        \(indexedProbes.map { $0.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n") }.joined(separator: "\n"))
            <2>. QED BY ONLY <2>range\(indexedFacts),SMT
        <1>widths. /\\ DOMAIN RHSWordPlans = DOMAIN RHSWordCounts
                   /\\ \\A i \\in DOMAIN RHSWordCounts :
                        /\\ RHSWordPlans[i].count = RHSWordCounts[i]
                        /\\ RHSWordPlans[i].kinds = RHSWordKinds[i]
            BY ONLY SMT DEF RHSWordPlans
        <1>coordinates. {RHSWordProbeCoordinates[k] : k \\in DOMAIN RHSWordProbeCoordinates} =
                    {site \\in UNION { {<<i,n>> : n \\in 1..RHSWordPlans[i].count}
                                          : i \\in DOMAIN RHSWordPlans} :
                                      RHSWordPlans[site[1]].kinds[site[2]] = "add"}
            BY ONLY SMT DEF RHSWordProbeCoordinates,RHSWordPlans,RHSWordCounts,RHSWordKinds
        <1>coordinateBounds. \\A k \\in DOMAIN RHSWordProbeCoordinates :
            LET site == RHSWordProbeCoordinates[k]
            IN /\\ site = <<site[1],site[2]>>
               /\\ site[1] \\in DOMAIN RHSWordCounts
               /\\ site[2] \\in 1..RHSWordCounts[site[1]]
            BY ONLY SMT DEF RHSWordProbeCoordinates,RHSWordCounts
        <1>route. \\A key \\in RHSWordFields : CopyReceiptNamesWriter(MasterRows,Len(MasterRows),key,RHSWordFinalRoutes[key])
            BY ONLY RHSWordSourceRowsAreSupportedAndMatchTheActionInventory,MasterRowsProjectEmittedColumns,SMT
                DEF RHSWordFields,MasterFields,RHSWordFinalRoutes,MasterTargets,MasterNodeCounts,
                    CopyReceiptNamesWriter,CopyReceiptOrdinal,DirectCopyReference,LastDirectCopy
        <1>plans. ghost.plans = RHSWordPlans
            BY ONLY (ghost = NominalGhostInventory(MasterRows,RHSWordBefore,RHSWordPlans,RHSWordStarts))
                DEF NominalGhostInventory
        <1>rowAgreement. \\A i \\in DOMAIN MasterRows : GhostRowAgreesWithWordExecution(ghost,RHSWordObserved,i,Canonical,Decode)
            OBVIOUS
        <1>inventory. RenderedAssignmentInventory(MasterRows,RHSWordBefore,ghost)
            OBVIOUS
        <1>outcome. RenderedAssignmentHistoryAt(MasterRows,RHSWordBefore,ghost,history,Len(MasterRows))
            OBVIOUS
        <1>rejected. ~RenderedAssignmentsPass(ghost,Len(MasterRows)) <=>
              (\\E i \\in 1..Len(MasterRows) : \\E n \\in 1..ghost.plans[i].count :
                  RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n))
            BY ONLY SupportedAssignmentList(MasterRows),<1>inventory,RHSWordUsesTheMachineIntegerDomain,WholeGuardTableHasAnExactFirstFailureSite,SMT DEF IntegerDomain
        <1>successful. (final.failure = <<>>) <=> RenderedAssignmentsPass(ghost,Len(MasterRows))
            <2>. DEFINE pass == RenderedAssignmentsPass(ghost,Len(MasterRows))
            <2>good. CASE pass
                BY ONLY <2>good,<1>outcome,SMT
                    DEF pass,final,RenderedAssignmentHistoryAt
            <2>bad. CASE ~pass
                <3>rowChoice. PICK i \\in 1..Len(MasterRows) :
                    \\E n \\in 1..ghost.plans[i].count : RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
                    BY ONLY <2>bad,<1>rejected,SMT DEF pass
                <3>. PICK n \\in 1..ghost.plans[i].count : RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
                    BY ONLY <3>rowChoice
                <3>. QED BY ONLY (i \\in 1..Len(MasterRows)),(n \\in 1..ghost.plans[i].count),
                        RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n),<1>outcome,SMT
                      DEF final,RenderedAssignmentHistoryAt,RenderedAssignmentFailure
            <2>. QED BY ONLY <2>good,<2>bad,PTL
        <1>guardRows. \\A i \\in DOMAIN MasterRows :
            (\\A n \\in 1..RHSWordPlans[i].count : RHSWordObserved.guards[i][n] = <<TRUE>>) <=>
                RenderedAssignmentsPass(ghost,i)
            BY ONLY <1>plans,<1>rowAgreement,SMT DEF GhostRowAgreesWithWordExecution,WordRow
        <1>rows. DOMAIN MasterRows = 1..Len(MasterRows) /\\ DOMAIN RHSWordPlans = DOMAIN MasterRows
            BY ONLY RHSWordSourceRowsAreSupportedAndMatchTheActionInventory,
                SupportedAssignmentList(MasterRows),SMT DEF SupportedAssignmentList
        <1>rejects. \\A i \\in DOMAIN MasterRows : \\A n \\in 1..RHSWordPlans[i].count :
            LET w == WordRow(RHSWordObserved,i)
                fails == RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
                plan == RHSWordPlans[i]
            IN /\\ (w.guards[n] = <<FALSE>> <=> fails)
               /\\ (fails =>
                    RenderedAssignmentFailure(MasterRows,RHSWordBefore,ghost,i,n).payload =
                       <<"integerOverflow","addition",
                         <<Decode(w.terms[plan.left[n]][1]), Decode(w.terms[plan.right[n]][1])>>>>)
            <2>. TAKE i \\in DOMAIN MasterRows
            <2>. TAKE n \\in 1..RHSWordPlans[i].count
            <2>. DEFINE w == WordRow(RHSWordObserved,i)
                        fails == RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
            <2>scoped. i \\in 1..Len(MasterRows) /\\ n \\in 1..ghost.plans[i].count
                BY ONLY (i \\in DOMAIN MasterRows),(n \\in 1..RHSWordPlans[i].count),<1>rows,<1>plans
            <2>row. GhostRowAgreesWithWordExecution(ghost,RHSWordObserved,i,Canonical,Decode)
                BY ONLY (i \\in DOMAIN MasterRows),<1>rowAgreement
            <2>failed. /\\ (w.guards[n] = <<FALSE>> <=> fails)
                       /\\ (fails =>
                            RenderedAssignmentFailure(MasterRows,RHSWordBefore,ghost,i,n).payload =
                               <<"integerOverflow","addition",
                                <<Decode(w.terms[ghost.plans[i].left[n]][1]),
                                  Decode(w.terms[ghost.plans[i].right[n]][1])>>>>)
                BY ONLY <2>scoped,<2>row,RHSWordUsesTheMachineIntegerDomain,
                    ConfiguredGuardCellSelectsTheFirstWordFailure,SMT DEF w,fails,WordRow,IntegerDomain,Decode,HistoryDecode
            <2>. QED BY ONLY <2>failed,<1>plans DEF fails,w
        <1>guardSelection. RHSWordPhysicalSuccess <=>
                \\A k \\in DOMAIN RHSWordProbeCoordinates :
                     LET s == RHSWordProbeCoordinates[k]
                     IN RHSWordObserved.guards[s[1]][s[2]] = <<TRUE>>
            BY ONLY SMT DEF RHSWordPhysicalSuccess,RHSWordProbeCoordinates
        <1>probeOwner. \\A k \\in DOMAIN RHSWordProbeCoordinates :
            LET s == RHSWordProbeCoordinates[k]
            IN s[1] \\in 1..Len(MasterRows) /\\ s[2] \\in 1..ghost.plans[s[1]].count
            BY ONLY <1>coordinateBounds,<1>rows,<1>widths,<1>plans,SMT
        <1>firstProbe. final.failure # <<>> <=>
            \\E k \\in DOMAIN RHSWordProbeCoordinates :
                LET s == RHSWordProbeCoordinates[k]
                IN RenderedAssignmentFailsAt(ghost,Len(MasterRows),s[1],s[2])
            <2>forward. ASSUME final.failure # <<>>
                        PROVE \\E k \\in DOMAIN RHSWordProbeCoordinates :
                            LET s == RHSWordProbeCoordinates[k]
                            IN RenderedAssignmentFailsAt(ghost,Len(MasterRows),s[1],s[2])
                <3>rowChoice. PICK i \\in 1..Len(MasterRows) :
                    \\E n \\in 1..ghost.plans[i].count : RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
                    BY ONLY final.failure # <<>>, <1>successful,<1>rejected,SMT
                <3>located. PICK n \\in 1..ghost.plans[i].count : RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
                    BY ONLY <3>rowChoice
                <3>kind. ghost.plans[i].kinds[n] = "add"
                    BY ONLY <3>located,(i \\in 1..Len(MasterRows)),(n \\in 1..ghost.plans[i].count),
                        <1>outcome,SMT DEF RenderedAssignmentHistoryAt
                <3>probe. PICK k \\in DOMAIN RHSWordProbeCoordinates : RHSWordProbeCoordinates[k]= <<i,n>>
                    BY ONLY <1>coordinates,<1>rows,<1>plans,(i \\in 1..Len(MasterRows)),
                        (n \\in 1..ghost.plans[i].count),<3>kind,SMT
                <3>. QED BY ONLY (k \\in DOMAIN RHSWordProbeCoordinates),<3>probe,<3>located,SMT
            <2>reverse. ASSUME \\E k \\in DOMAIN RHSWordProbeCoordinates :
                            LET s == RHSWordProbeCoordinates[k]
                            IN RenderedAssignmentFailsAt(ghost,Len(MasterRows),s[1],s[2])
                        PROVE final.failure # <<>>
                BY <1>probeOwner,<1>successful,<1>rejected,SMT
            <2>. QED BY ONLY <2>forward,<2>reverse,PTL
        <1>passDecision. RHSWordPhysicalSuccess <=> RenderedAssignmentsPass(ghost,Len(MasterRows))
            <2>forward. ASSUME RHSWordPhysicalSuccess
                        PROVE RenderedAssignmentsPass(ghost,Len(MasterRows))
                <3>. SUFFICES ASSUME ~RenderedAssignmentsPass(ghost,Len(MasterRows)) PROVE FALSE
                    BY PTL
                <3>probe. PICK k \\in DOMAIN RHSWordProbeCoordinates :
                        LET s == RHSWordProbeCoordinates[k]
                        IN RenderedAssignmentFailsAt(ghost,Len(MasterRows),s[1],s[2])
                    BY ONLY ~RenderedAssignmentsPass(ghost,Len(MasterRows)),<1>successful,<1>firstProbe,SMT
                <3>rejectedWire. LET s == RHSWordProbeCoordinates[k]
                    IN RHSWordObserved.guards[s[1]][s[2]] = <<FALSE>>
                    BY ONLY <1>rejects,<1>rows,<1>plans,(k \\in DOMAIN RHSWordProbeCoordinates),
                        <1>probeOwner,<3>probe,SMT DEF WordRow
                <3>. QED BY ONLY <1>guardSelection,RHSWordPhysicalSuccess,(k \\in DOMAIN RHSWordProbeCoordinates),
                             <3>rejectedWire,SMT
            <2>reverse. ASSUME RenderedAssignmentsPass(ghost,Len(MasterRows))
                        PROVE RHSWordPhysicalSuccess
                <3>passed. \\A i \\in DOMAIN MasterRows : RenderedAssignmentsPass(ghost,i)
                    BY ONLY RenderedAssignmentsPass(ghost,Len(MasterRows)),<1>rows,SMT DEF RenderedAssignmentsPass
                <3>. QED BY ONLY <3>passed,<1>guardRows,<1>guardSelection,
                            <1>coordinateBounds,<1>rows,<1>widths,SMT
            <2>. QED BY ONLY <2>forward,<2>reverse,PTL
        <1>rootSlots. RHSWordPhysicalSuccess =>
            \\A i \\in 1..Len(MasterRows) : RHSWordRawRoots[i] = RHSWordReachedRoots[i]
            <2>. SUFFICES ASSUME RHSWordPhysicalSuccess,
                                  NEW i \\in 1..Len(MasterRows)
                 PROVE RHSWordRawRoots[i] = RHSWordReachedRoots[i]
                 OBVIOUS
        \(rootCases)
            <2>. QED BY ONLY <1>rows,<1>widths,(i \\in 1..Len(MasterRows)),\(rootCitations)SMT DEF RHSWordCounts
        <1>rawCommit. \(transition) <=>
                RHSWordSelected /\\ RHSWordPhysicalSuccess /\\ \(pc)' = \(exit.description)
                /\\ \\A key \\in RHSWordFields : RHSWordAfterWire[key] =
                      CopyReferenceValue(RHSWordEntry,RHSWordRawRoots,RHSWordFinalRoutes[key])
            BY ONLY SMT DEF \(transition),RHSWordSelected,RHSWordPhysicalSuccess,
                RHSWordAfterWire,RHSWordEntry,RHSWordFinalRoutes,RHSWordFields,RHSWordRawRoots,
                RHSWordObserved,CopyReferenceValue,ConfiguredPhysicalCanAdd,ConfiguredPhysicalAdd
        <1>rootMeaning. RHSWordPhysicalSuccess =>
            \\A i \\in 1..Len(MasterRows) :
               /\\ RHSWordRawRoots[i] \\in Canonical
               /\\ Decode(RHSWordRawRoots[i]) = final.completed[i]
            <2>. SUFFICES ASSUME RHSWordPhysicalSuccess,
                                  NEW i \\in 1..Len(MasterRows)
                 PROVE /\\ RHSWordRawRoots[i] \\in Canonical
                       /\\ Decode(RHSWordRawRoots[i]) = final.completed[i]
                 OBVIOUS
            <2>passes. RenderedAssignmentsPass(ghost,i)
                BY ONLY RHSWordPhysicalSuccess,<1>passDecision,(i \\in 1..Len(MasterRows)),SMT
                    DEF RenderedAssignmentsPass
            <2>terminal. final.completed = HistoryPrefix(ghost.roots,Len(MasterRows))
                BY ONLY RHSWordPhysicalSuccess,<1>passDecision,<1>outcome,SMT
                    DEF final,RenderedAssignmentHistoryAt
            <2>decoded. /\\ RHSWordReachedRoots[i] \\in Canonical
                         /\\ Decode(RHSWordReachedRoots[i]) = ghost.roots[i]
                BY ONLY (i \\in 1..Len(MasterRows)),<1>rows,<2>passes,<1>rowAgreement,<1>plans,SMT
                    DEF GhostRowAgreesWithWordExecution,WordRow,RHSWordReachedRoots
            <2>. QED BY ONLY RHSWordPhysicalSuccess,(i \\in 1..Len(MasterRows)),<2>terminal,<2>decoded,<1>rootSlots,SMT
                DEF HistoryPrefix
        <1>commitMeaning. RHSWordPhysicalSuccess =>
            \\A key \\in RHSWordFields :
                LET wire == CopyReferenceValue(RHSWordEntry,RHSWordRawRoots,RHSWordFinalRoutes[key])
                IN wire \\in Canonical /\\ Decode(wire) = final.bindings[key]
            <2>. SUFFICES ASSUME RHSWordPhysicalSuccess,
                                  NEW key \\in RHSWordFields
                 PROVE LET wire == CopyReferenceValue(RHSWordEntry,RHSWordRawRoots,RHSWordFinalRoutes[key])
                       IN wire \\in Canonical /\\ Decode(wire) = final.bindings[key]
                 OBVIOUS
            <2>ref. CopyReceiptNamesWriter(MasterRows,Len(MasterRows),key,RHSWordFinalRoutes[key])
                BY ONLY (key \\in RHSWordFields),<1>route
            <2>last. RHSWordFinalRoutes[key] = DirectCopyRoutes(RHSWordFields,MasterRows)[Len(MasterRows)][key]
                BY ONLY (key \\in RHSWordFields),<2>ref,<1>rows,SupportedAssignmentList(MasterRows),
                      NamedReceiptReferenceUsesTheLastWriter,SMT DEF SupportedAssignmentList
            <2>frame. final.bindings[key] =
                          CopyReferenceValue(RHSWordBefore,final.completed,RHSWordFinalRoutes[key])
                BY ONLY (key \\in RHSWordFields),RHSWordPhysicalSuccess,<1>passDecision,<1>successful,<2>last,
                     AssignmentPrefixMeaning(RHSWordBefore,MasterRows,history,Len(MasterRows)),SMT
                    DEF final,AssignmentPrefixMeaning,CompletedAssignmentBindings,CopyMaterializedState
            <2>entry. RHSWordEntry[key] \\in Canonical /\\ Decode(RHSWordEntry[key])=RHSWordBefore[key]
                BY ONLY (key \\in RHSWordFields),RHSWordEntryCanonical,SMT
                    DEF RHSWordEntry,RHSWordFields,RHSWordBefore,Canonical,Decode
            <2>. QED BY ONLY (key \\in RHSWordFields),RHSWordPhysicalSuccess,<2>ref,<2>frame,<2>entry,<1>rootMeaning,SMT
                DEF CopyReceiptNamesWriter,CopyReceiptOrdinal,DirectCopyReference,LastDirectCopy,CopyReferenceValue
        <1>advance. \(transition) <=>
                       RHSWordSelected /\\ final.failure = <<>>
                       /\\ \(pc)' = \(exit.description)
                       /\\ \\A key \\in RHSWordFields :
                           (RHSWordAfterWire[key] \\in Canonical /\\ Decode(RHSWordAfterWire[key]) = final.bindings[key])
            BY ONLY <1>rawCommit,<1>commitMeaning,<1>passDecision,<1>successful,ConfiguredDecodeIsInjective,SMT
                DEF Canonical,Decode
        <1>probeDomain. DOMAIN RHSWordNamedProbes = DOMAIN RHSWordProbeCoordinates
            BY ONLY SMT DEF RHSWordNamedProbes,RHSWordProbeCoordinates
        <1>probeLive. \\A k \\in DOMAIN RHSWordNamedProbes :
            LET s == RHSWordProbeCoordinates[k]
            IN RHSWordNamedProbes[k] # <<>> <=>
                RHSWordSelected /\\ RenderedAssignmentFailsAt(ghost,Len(MasterRows),s[1],s[2])
            BY ONLY <1>named,<1>rejects,<1>probeOwner,<1>probeDomain,<1>rows,<1>plans,SMT DEF WordRow
        <1>decodeRoots. \\A i \\in DOMAIN MasterRows :
            RenderedAssignmentsPass(ghost,i) =>
                /\\ RHSWordReachedRoots[i] \\in Canonical
                /\\ Decode(RHSWordReachedRoots[i]) = ghost.roots[i]
            BY ONLY <1>rowAgreement,<1>rows,<1>plans,SMT
               DEF GhostRowAgreesWithWordExecution,WordRow,RHSWordReachedRoots
        <1>presence. RHSWordActualEvents # {} <=> RHSWordSelected /\\ final.failure # <<>>
            BY ONLY <1>probeLive,<1>probeDomain,<1>firstProbe,SMT DEF RHSWordActualEvents
        <1>events. \\A event \\in RHSWordActualEvents : RHSWordMatchingEvent(ghost,history,event)
            <2>. TAKE event \\in RHSWordActualEvents
            <2>slot. PICK k \\in DOMAIN RHSWordNamedProbes :
                   RHSWordNamedProbes[k] # <<>> /\\ event = RHSWordNamedProbes[k][1]
                BY ONLY (event \\in RHSWordActualEvents),SMT DEF RHSWordActualEvents
            <2>. DEFINE i == RHSWordProbeCoordinates[k][1]
                        n == RHSWordProbeCoordinates[k][2]
                        plan == RHSWordPlans[i]
                        terms == RHSWordObserved.terms[i]
            <2>owner. i \\in 1..Len(MasterRows) /\\ n \\in 1..ghost.plans[i].count
                BY ONLY (k \\in DOMAIN RHSWordNamedProbes),<1>probeDomain,<1>probeOwner,SMT DEF i,n
            <2>failure. RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n)
                BY ONLY (k \\in DOMAIN RHSWordNamedProbes),<1>probeLive,<2>slot,SMT DEF i,n
            <2>wire. /\\ event.site = <<i,n>>
                     /\\ event.operation = "addition"
                     /\\ event.operands = <<terms[plan.left[n]][1],terms[plan.right[n]][1]>>
                     /\\ event.before = HistoryPrefix(RHSWordReachedRoots,i-1)
                BY ONLY (k \\in DOMAIN RHSWordNamedProbes),<1>named,<1>probeDomain,
                    <1>coordinateBounds,<2>slot,SMT DEF i,n,plan,terms
            <2>history. /\\ final.failure = RenderedAssignmentFailure(MasterRows,RHSWordBefore,ghost,i,n)
                        /\\ final.completed = HistoryPrefix(ghost.roots,i-1)
                BY ONLY <2>owner,<2>failure,<1>outcome,SMT DEF final,RenderedAssignmentHistoryAt
            <2>operands. final.failure.payload = RHSWordNamedPayload(event)
                BY ONLY <2>owner,<2>failure,<2>history,<2>wire,<1>rejects,<1>rows,<1>plans,SMT
                    DEF plan,terms,WordRow,RHSWordNamedPayload,DecodePrefix
            <2>prefix. final.completed = DecodePrefix(event.before)
                <3>passed. \\A j \\in 1..(i-1) : j \\in DOMAIN MasterRows /\\ RenderedAssignmentsPass(ghost,j)
                    BY ONLY <2>owner,<2>failure,<1>rows,SMT DEF RenderedAssignmentFailsAt,RenderedAssignmentsPass
                <3>. QED BY ONLY <2>wire,<2>history,<3>passed,<1>decodeRoots,SMT DEF HistoryPrefix,DecodePrefix
            <2>. QED BY ONLY <2>wire,<2>failure,<2>history,<2>operands,<2>prefix,SMT
                DEF RHSWordMatchingEvent,RenderedAssignmentFailure,final
        \(wholeProof)
        \(invariantProof)
        <1>. QED BY ONLY <1>advance,<1>presence,RHSWordAnEmittedFailureDisablesItsAction,<1>events\(wholeCitations) DEF RHSWordObservesActualOutput,final
        """

        let proofSource = """
        ---- MODULE \(name) ----
        EXTENDS \(rendered.moduleName)ConfiguredPhysical, TLAPS, \(source.name), CallerInputPageBlock1

        \(cfgProof)

        RHSWordFields == \(keys)
        RHSWordMin == -32768 * 281474976710656
        RHSWordMax == 32768 * 281474976710656 - 1
        HistoryDecode(word) == ConfiguredDecode(word)
        HistoryAdd(left,right) == ConfiguredPhysicalAdd(left,right)
        HistoryCanAdd(left,right) == ConfiguredPhysicalCanAdd(left,right)
        INSTANCE NominalWordAssignmentHistory WITH Keys <- RHSWordFields, SwiftIntMin <- RHSWordMin, SwiftIntMax <- RHSWordMax

        THEOREM RHSWordUsesTheMachineIntegerDomain ==
            IntegerDomain
        BY ONLY SMT DEF IntegerDomain, RHSWordMin, RHSWordMax

        THEOREM RHSWordBoundsMatchTheConfiguredHelpers ==
            ConfiguredSigned = RHSWordMin..RHSWordMax
        BY ONLY DEF ConfiguredSigned, RHSWordMin, RHSWordMax

        RHSWordLowWitness == \(ConfiguredInt64.literal(.min))
        RHSWordHighWitness == \(ConfiguredInt64.literal(.max))
        THEOREM PhysicalWordsRealizeBothConfiguredEndpoints ==
            /\\ ConfiguredPhysicalInRange(RHSWordLowWitness)
            /\\ ConfiguredPhysicalInRange(RHSWordHighWitness)
            /\\ ConfiguredDecode(RHSWordLowWitness) = RHSWordMin
            /\\ ConfiguredDecode(RHSWordHighWitness) = RHSWordMax
        <1>words. /\\ RHSWordLowWitness \\in ConfiguredValues /\\ RHSWordHighWitness \\in ConfiguredValues
            BY ONLY SMT DEF RHSWordLowWitness, RHSWordHighWitness, ConfiguredValues, ConfiguredHigh, ConfiguredLimb
        <1>shape. /\\ RHSWordLowWitness \\in STRING \\X Int \\X Int \\X Int \\X Int
                  /\\ RHSWordHighWitness \\in STRING \\X Int \\X Int \\X Int \\X Int
            BY ONLY <1>words, SMT DEF ConfiguredValues, ConfiguredHigh, ConfiguredLimb
        <1>range. /\\ ConfiguredPhysicalInRange(RHSWordLowWitness)
                  /\\ ConfiguredPhysicalInRange(RHSWordHighWitness)
            BY ONLY <1>shape, <1>words, ConfiguredPhysicalRangeTestsCanonicalLimbs, SMT
        <1>decode. /\\ ConfiguredDecode(RHSWordLowWitness) = RHSWordMin
                   /\\ ConfiguredDecode(RHSWordHighWitness) = RHSWordMax
            BY ONLY SMT DEF RHSWordLowWitness, RHSWordHighWitness, ConfiguredDecode, RHSWordMin, RHSWordMax
        <1>. QED BY ONLY <1>range, <1>decode

        \(definitions.aliases.joined(separator: "\n"))
        RHSOutputVerifiedDefinitions == \(tuple(definitions.rows))
        \(nodeAliases)
        RHSOutputVerifiedNodes == \(tuple(nodeRows))

        THEOREM ReachedConfiguredAdditionUsesItsGuard ==
            ASSUME NEW left \\in ConfiguredValues, NEW right \\in ConfiguredValues
            PROVE /\\ (ConfiguredPhysicalCanAdd(left, right) <=>
                       ConfiguredDecode(left) + ConfiguredDecode(right) \\in ConfiguredSigned)
                  /\\ (ConfiguredPhysicalCanAdd(left, right) =>
                        /\\ ConfiguredPhysicalAdd(left, right) \\in ConfiguredValues
                        /\\ ConfiguredDecode(ConfiguredPhysicalAdd(left, right)) =
                            ConfiguredDecode(left) + ConfiguredDecode(right))
        BY ONLY (left \\in ConfiguredValues), (right \\in ConfiguredValues),
            ConfiguredPhysicalAddRefinesSignedAddition, Zenon

        RHSWordEntryCanonical == \(entryType)
        \(canonical.joined(separator: "\n\n"))

        RHSWordReachedTable == \(tuple(canonicalNames.map(tuple)))
        THEOREM RHSWordReachedTableIsCanonical ==
            RHSWordEntryCanonical =>
                \\A row \\in DOMAIN RHSWordReachedTable :
                    \\A node \\in DOMAIN RHSWordReachedTable[row] :
                        LET observed == RHSWordReachedTable[row][node]
                        IN observed # <<>> => observed[1] \\in ConfiguredValues
        BY ONLY \(obligations.joined(separator: ", ")), SMT DEF RHSWordReachedTable, \(canonicalNames.flatMap { $0 }.joined(separator: ", "))

        RHSWordEntry == [key \\in RHSWordFields |-> \(rawEntry)]
        RHSWordBefore == [key \\in RHSWordFields |-> ConfiguredDecode(RHSWordEntry[key])]
        RHSWordCounts == \(counts)
        RHSWordKinds == \(column(\.kinds))
        RHSWordLiterals == \(column(\.literals))
        RHSWordReads == \(column(\.reads))
        RHSWordLeft == \(column(\.left))
        RHSWordRight == \(column(\.right))
        RHSWordLoweredTargets == \(TLAValue.tuple(decoded.assignments.map { .string($0.target) }))
        RHSWordStarts == \(starts)
        RHSWordPlans == [i \\in DOMAIN RHSWordCounts |->
          [count |-> RHSWordCounts[i], kinds |-> RHSWordKinds[i], literals |-> RHSWordLiterals[i],
           reads |-> RHSWordReads[i], left |-> RHSWordLeft[i], right |-> RHSWordRight[i]]]
        RHSWordObserved == [entry |-> RHSWordEntry, leaves |-> \(tuple(leafRows)),
                            terms |-> RHSWordReachedTable, guards |-> \(tuple(guardRows))]
        LOCAL Canonical == ConfiguredValues
        LOCAL Decode(word) == ConfiguredDecode(word)
        LOCAL Add(left,right) == ConfiguredPhysicalAdd(left,right)
        LOCAL CanAdd(left,right) == ConfiguredPhysicalCanAdd(left,right)

        THEOREM RHSWordCapturedInventory ==
            ASSUME NEW rows, SupportedAssignmentList(rows), DOMAIN rows = DOMAIN RHSWordPlans,
                   RHSWordEntryCanonical
            PROVE CapturedNominalWordBlock(rows,RHSWordBefore,RHSWordPlans,RHSWordObserved,Canonical,Decode,Add,CanAdd)
        PROOF
        <1>entry. \\A key \\in RHSWordFields : RHSWordEntry[key] \\in Canonical /\\ Decode(RHSWordEntry[key])=RHSWordBefore[key]
            BY ONLY RHSWordEntryCanonical, SMT
                DEF RHSWordFields,RHSWordBefore,RHSWordEntry,Canonical,Decode
        <1>. QED BY <1>entry, RHSWordReachedTableIsCanonical, SMT
            DEF CapturedNominalWordBlock, ObservedWordRhs, WordNodeLive, WordRow, WordBlockLive,
                RHSWordObserved,RHSWordPlans,RHSWordCounts,RHSWordKinds,RHSWordLiterals,RHSWordReads,RHSWordLeft,RHSWordRight,
                RHSWordEntry,RHSWordFields,RHSWordBefore,RHSWordReachedTable,CopyReferenceValue,
                Canonical,Decode,Add,CanAdd,ConfiguredDecode,ConfiguredValues,ConfiguredHigh,ConfiguredLimb,
                \(canonicalNames.flatMap { $0 }.joined(separator: ", "))

        THEOREM ActualConfiguredWordsSupplyTheCertifiedOutcome ==
            ASSUME NEW rows, SupportedAssignmentList(rows), DOMAIN rows = DOMAIN RHSWordPlans,
                   RHSWordEntryCanonical,
                   \\A i \\in DOMAIN rows :
                       /\\ PhysicalAssignmentReadsMatchRoutes(rows,i,RHSWordPlans[i])
                       /\\ RenderedGhostGeometry(RHSWordPlans[i],RHSWordStarts[i])
                       /\\ \\A n \\in 1..RHSWordPlans[i].count :
                           RHSWordPlans[i].kinds[n]="literal" => RHSWordPlans[i].literals[n] \\in Int
            PROVE LET ghost == NominalGhostInventory(rows,RHSWordBefore,RHSWordPlans,RHSWordStarts)
                  IN /\\ RenderedAssignmentInventory(rows,RHSWordBefore,ghost)
                     /\\ \\A i \\in DOMAIN rows :
                          GhostRowAgreesWithWordExecution(ghost,RHSWordObserved,i,Canonical,Decode)
                     /\\ \\A i \\in DOMAIN rows : \\A n \\in 1..RHSWordPlans[i].count :
                          LET plan == RHSWordPlans[i]
                              terms == RHSWordObserved.terms[i]
                          IN RenderedAssignmentFailsAt(ghost,Len(rows),i,n) =>
                             /\\ terms[n]= <<>>
                             /\\ RenderedAssignmentFailure(rows,RHSWordBefore,ghost,i,n).payload =
                                  <<"integerOverflow","addition",
                                    <<Decode(terms[plan.left[n]][1]), Decode(terms[plan.right[n]][1])>>>>
                     /\\ \\E history :
                          /\\ AssignmentListHistory(FALSE,RHSWordBefore,rows,history)
                          /\\ \\A i \\in 0..Len(rows) : RenderedAssignmentHistoryAt(rows,RHSWordBefore,ghost,history,i)
                          /\\ \\A i \\in 0..Len(rows) : AssignmentPrefixMeaning(RHSWordBefore,rows,history,i)
        PROOF
        <1>. DEFINE g == NominalGhostInventory(rows,RHSWordBefore,RHSWordPlans,RHSWordStarts)
        <1>captured. CapturedNominalWordBlock(rows,RHSWordBefore,RHSWordPlans,RHSWordObserved,Canonical,Decode,Add,CanAdd)
            BY RHSWordCapturedInventory
        <1>refines. WordAddRefinesSignedArithmetic(Canonical,Decode,Add,CanAdd)
            <2>range. \\A v : InRange(v) <=> v \\in ConfiguredSigned
                BY ONLY RHSWordBoundsMatchTheConfiguredHelpers,RHSWordUsesTheMachineIntegerDomain,SMT
                    DEF IntegerDomain,InRange
            <2>entry. \\A w \\in Canonical : InRange(Decode(w))
                <3>. TAKE w \\in Canonical
                <3>limbs. /\\ w[2] \\in ConfiguredHigh
                          /\\ w[3] \\in ConfiguredLimb /\\ w[4] \\in ConfiguredLimb /\\ w[5] \\in ConfiguredLimb
                    BY ONLY (w \\in Canonical),SMT DEF Canonical,ConfiguredValues
                <3>signed. Decode(w) \\in ConfiguredSigned
                    BY ONLY <3>limbs,SMT DEF Decode,ConfiguredDecode,ConfiguredSigned,ConfiguredHigh,ConfiguredLimb
                <3>. QED BY ONLY <3>signed,<2>range,SMT
            <2>add. \\A a,b \\in Canonical :
                /\\ (CanAdd(a,b) <=> InRange(Decode(a)+Decode(b)))
                /\\ (CanAdd(a,b) => Add(a,b) \\in Canonical /\\ Decode(Add(a,b))=Decode(a)+Decode(b))
                <3>. TAKE a,b \\in Canonical
                <3>physical. /\\ (ConfiguredPhysicalCanAdd(a,b) <=>
                                    ConfiguredDecode(a)+ConfiguredDecode(b) \\in ConfiguredSigned)
                             /\\ (ConfiguredPhysicalCanAdd(a,b) =>
                                  ConfiguredPhysicalAdd(a,b) \\in ConfiguredValues /\\
                                  ConfiguredDecode(ConfiguredPhysicalAdd(a,b))=ConfiguredDecode(a)+ConfiguredDecode(b))
                    BY ONLY (a \\in Canonical),(b \\in Canonical),ReachedConfiguredAdditionUsesItsGuard,SMT DEF Canonical
                <3>. QED BY ONLY <2>range,<3>physical,SMT DEF Decode,Canonical,CanAdd,Add
            <2>. QED BY ONLY <2>entry,<2>add DEF WordAddRefinesSignedArithmetic
        <1>before. RHSWordBefore \\in AssignmentBindings
            <2>entries. \\A key \\in RHSWordFields :
                            RHSWordObserved.entry[key] \\in Canonical /\\ Decode(RHSWordObserved.entry[key])=RHSWordBefore[key]
                BY ONLY <1>captured DEF CapturedNominalWordBlock
            <2>range. \\A word \\in Canonical : Decode(word) \\in AssignmentIntValues
                BY ONLY <1>refines, SMT DEF WordAddRefinesSignedArithmetic, InRange, AssignmentIntValues
            <2>values. \\A key \\in RHSWordFields : RHSWordBefore[key] \\in AssignmentIntValues
                BY ONLY <2>entries, <2>range, SMT
            <2>. QED BY ONLY <2>values, SMT DEF RHSWordBefore, AssignmentBindings
        <1>adapted. /\\ RenderedAssignmentInventory(rows,RHSWordBefore,g)
                     /\\ \\A i \\in DOMAIN rows : GhostRowAgreesWithWordExecution(g,RHSWordObserved,i,Canonical,Decode)
            BY ONLY RHSWordUsesTheMachineIntegerDomain,SupportedAssignmentList(rows),
                (\\A i \\in DOMAIN rows :
                       /\\ PhysicalAssignmentReadsMatchRoutes(rows,i,RHSWordPlans[i])
                       /\\ RenderedGhostGeometry(RHSWordPlans[i],RHSWordStarts[i])
                       /\\ \\A n \\in 1..RHSWordPlans[i].count :
                           RHSWordPlans[i].kinds[n]="literal" => RHSWordPlans[i].literals[n] \\in Int),
                <1>before,<1>captured,<1>refines,ConfiguredPhysicalWordOperationsSupplyTheReachedHistory,
                SMT DEF IntegerDomain,g,Decode,Add,CanAdd,HistoryDecode,HistoryAdd,HistoryCanAdd
        <1>history. PICK history :
                     /\\ AssignmentListHistory(FALSE,RHSWordBefore,rows,history)
                     /\\ \\A i \\in 0..Len(rows) : AssignmentPrefixMeaning(RHSWordBefore,rows,history,i)
            BY RHSWordUsesTheMachineIntegerDomain, <1>before, CertifiedOrderedAssignmentListConstructsCompleteActionOutcome
        <1>observed. \\A i \\in 0..Len(rows) : RenderedAssignmentHistoryAt(rows,RHSWordBefore,g,history,i)
            <2>inventory. RenderedAssignmentInventory(rows,RHSWordBefore,g)
                BY ONLY <1>adapted,PTL
            <2>source. AssignmentListHistory(FALSE,RHSWordBefore,rows,history)
                BY ONLY <1>history,PTL
            <2>. QED BY ONLY RHSWordUsesTheMachineIntegerDomain,SupportedAssignmentList(rows),<1>before,
                <2>inventory,<2>source,PhysicalGuardedAssignmentTablesDetermineTheCompleteOutcome,Zenon
        <1>failed. \\A i \\in DOMAIN rows : \\A n \\in 1..RHSWordPlans[i].count :
            LET plan == RHSWordPlans[i]
                terms == RHSWordObserved.terms[i]
            IN RenderedAssignmentFailsAt(g,Len(rows),i,n) =>
               /\\ terms[n]= <<>>
               /\\ RenderedAssignmentFailure(rows,RHSWordBefore,g,i,n).payload =
                    <<"integerOverflow","addition",
                      <<Decode(terms[plan.left[n]][1]), Decode(terms[plan.right[n]][1])>>>>
            <2>. TAKE i \\in DOMAIN rows, n \\in 1..RHSWordPlans[i].count
            <2>indices. /\\ i \\in 1..Len(rows) /\\ n \\in 1..g.plans[i].count /\\ g.plans[i]=RHSWordPlans[i]
                BY ONLY SupportedAssignmentList(rows),(i \\in DOMAIN rows),(n \\in 1..RHSWordPlans[i].count),SMT
                   DEF g,NominalGhostInventory,SupportedAssignmentList
            <2>row. GhostRowAgreesWithWordExecution(g,RHSWordObserved,i,Canonical,HistoryDecode)
                BY ONLY (i \\in DOMAIN rows),<1>adapted,SMT DEF Decode,HistoryDecode
            <2>. QED BY ONLY RHSWordUsesTheMachineIntegerDomain,<2>indices,<2>row,
                ConfiguredGuardCellSelectsTheFirstWordFailure,SMT DEF WordRow,HistoryDecode,Decode
        <1>. QED BY <1>adapted, <1>history, <1>observed, <1>failed DEF g

        \(observations.joined(separator: "\n\n"))

        LOCAL RHSWordReadProjections ==
        \(projectionBody)
        THEOREM ActualReadCellsFollowTheReturnedProjections ==
            RHSWordReadProjections
        \(projectionProof)

        THEOREM RHSWordSourceRowsAreSupportedAndMatchTheActionInventory ==
            /\\ RHSWordFields = MasterFields
            /\\ SupportedAssignmentList(MasterRows)
            /\\ DOMAIN MasterRows = DOMAIN RHSWordPlans
        PROOF
        <1>keys. RHSWordFields = MasterFields
            BY ONLY DEF RHSWordFields,MasterFields
        <1>rows. SupportedAssignmentList(MasterRows)
            <2>source. Rule!SupportedAssignmentList(MasterRows)
                BY ONLY MasterAssignmentsAreSupported
            <2>keys. MasterFields = RHSWordFields
                BY ONLY DEF MasterFields,RHSWordFields
            <2>range. \\A value : Rule!InRange(value) <=> InRange(value)
                BY ONLY SMT DEF Rule!InRange,InRange,RHSWordMin,RHSWordMax
            <2>array. \\A e : Rule!NodeEmissionArrays(e) <=> NodeEmissionArrays(e)
                BY ONLY DEF Rule!NodeEmissionArrays,NodeEmissionArrays
            <2>payload. \\A v,e : Rule!AllNodePayloadsMatchSource(v,e) <=> AllNodePayloadsMatchSource(v,e)
                BY ONLY DEF Rule!AllNodePayloadsMatchSource,AllNodePayloadsMatchSource,
                    Rule!NodePayloadMatchesSource,NodePayloadMatchesSource
            <2>leaves. \\A v,e : Rule!TypedVisitedSourceInputs(v,e) <=> TypedVisitedSourceInputs(v,e)
                BY ONLY <2>keys,<2>range,SMT DEF Rule!TypedVisitedSourceInputs,TypedVisitedSourceInputs
            <2>certificate. \\A v,e,inverse,fallback :
                    Rule!LiteralReadAddCertificate(v,e,inverse,fallback,MasterFields) <=>
                    LiteralReadAddCertificate(v,e,inverse,fallback,RHSWordFields)
                BY ONLY <2>keys,<2>array,<2>payload,<2>leaves,SMT
                    DEF Rule!LiteralReadAddCertificate,LiteralReadAddCertificate
            <2>. QED BY ONLY <2>source,<2>keys,<2>certificate,SMT
                DEF Rule!SupportedAssignmentList,SupportedAssignmentList,
                    Rule!AssignmentRhsCertificate,AssignmentRhsCertificate
        <1>domain. DOMAIN MasterRows = DOMAIN RHSWordPlans
            <2>source. DOMAIN MasterRows=1..Len(MasterRows)
                BY ONLY <1>rows DEF SupportedAssignmentList
            <2>count. Len(MasterRows)=Len(RHSWordCounts)
                BY ONLY MasterAssignmentsAreSupported, SMT DEF RHSWordCounts
            <2>physical. DOMAIN RHSWordPlans=1..Len(RHSWordCounts)
                BY ONLY SMT DEF RHSWordCounts,RHSWordPlans
            <2>. QED BY ONLY <2>source,<2>count,<2>physical
        <1>. QED BY ONLY <1>keys, <1>rows, <1>domain

        \(configuredAssignmentRouteProof())

        \(physicalOutput)

        THEOREM ThePreparedAuthoredBlockHasTheConfiguredOutcome ==
            ASSUME RHSWordEntryCanonical
            PROVE LET ghost == NominalGhostInventory(MasterRows,RHSWordBefore,RHSWordPlans,RHSWordStarts)
                  IN /\\ LocalOrderedRHSActualCFG = LocalOrderedRHSExpectedCFG
                     /\\ (Spec <=> (Init /\\ [][Next]_vars\(OrderedRHSCFGProof.fairnessSuffix(fairness))))
                     /\\ RHSWordReadProjections
                     /\\ \\A i \\in DOMAIN MasterRows : PhysicalAssignmentReadsMatchRoutes(MasterRows,i,RHSWordPlans[i])
                     /\\ \\A i \\in DOMAIN MasterRows :
                            GhostRowAgreesWithWordExecution(ghost,RHSWordObserved,i,Canonical,Decode)
                     /\\ \\A i \\in DOMAIN MasterRows : \\A n \\in 1..RHSWordPlans[i].count :
                          LET plan == RHSWordPlans[i]
                              terms == RHSWordObserved.terms[i]
                          IN RenderedAssignmentFailsAt(ghost,Len(MasterRows),i,n) =>
                             /\\ terms[n]= <<>>
                             /\\ RenderedAssignmentFailure(MasterRows,RHSWordBefore,ghost,i,n).payload =
                                  <<"integerOverflow","addition",
                                    <<Decode(terms[plan.left[n]][1]), Decode(terms[plan.right[n]][1])>>>>
                     /\\ \\E history :
                          /\\ AssignmentListHistory(FALSE,RHSWordBefore,MasterRows,history)
                          /\\ \\A i \\in 0..Len(MasterRows) : RenderedAssignmentHistoryAt(MasterRows,RHSWordBefore,ghost,history,i)
                          /\\ \\A i \\in 0..Len(MasterRows) : AssignmentPrefixMeaning(RHSWordBefore,MasterRows,history,i)
                          /\\ RHSWordObservesActualOutput(ghost,history)
        PROOF
        <1>. DEFINE g == NominalGhostInventory(MasterRows,RHSWordBefore,RHSWordPlans,RHSWordStarts)
        <1>rows. SupportedAssignmentList(MasterRows)
            BY ONLY RHSWordSourceRowsAreSupportedAndMatchTheActionInventory
        <1>domain. DOMAIN MasterRows = DOMAIN RHSWordPlans
            BY ONLY RHSWordSourceRowsAreSupportedAndMatchTheActionInventory
        <1>routes. \\A i \\in DOMAIN MasterRows : PhysicalAssignmentReadsMatchRoutes(MasterRows,i,RHSWordPlans[i])
            BY ONLY ActualRenderedRightHandSidesMatchAuthoredAssignmentRoutes
        <1>shape. \\A i \\in DOMAIN MasterRows :
                    /\\ RenderedGhostGeometry(RHSWordPlans[i],RHSWordStarts[i])
                    /\\ \\A n \\in 1..RHSWordPlans[i].count :
                        RHSWordPlans[i].kinds[n]="literal" => RHSWordPlans[i].literals[n] \\in Int
            BY <1>domain, SMT DEF RenderedGhostGeometry, RHSWordPlans, RHSWordCounts, RHSWordKinds,
                RHSWordLiterals, RHSWordLeft, RHSWordRight, RHSWordStarts
        <1>certified. /\\ RenderedAssignmentInventory(MasterRows,RHSWordBefore,g)
                     /\\ \\A i \\in DOMAIN MasterRows : GhostRowAgreesWithWordExecution(g,RHSWordObserved,i,Canonical,Decode)
            BY <1>rows,<1>domain,<1>routes,<1>shape,ActualConfiguredWordsSupplyTheCertifiedOutcome DEF g
        <1>history. PICK h :
             /\\ AssignmentListHistory(FALSE,RHSWordBefore,MasterRows,h)
             /\\ \\A i \\in 0..Len(MasterRows) : RenderedAssignmentHistoryAt(MasterRows,RHSWordBefore,g,h,i)
             /\\ \\A i \\in 0..Len(MasterRows) : AssignmentPrefixMeaning(RHSWordBefore,MasterRows,h,i)
            BY <1>rows,<1>domain,<1>routes,<1>shape,ActualConfiguredWordsSupplyTheCertifiedOutcome DEF g
        <1>actual. RHSWordObservesActualOutput(g,h)
            BY <1>rows,<1>certified,<1>history,ActualConfiguredWordOutputUsesCertifiedHistory,SMT
                DEF SupportedAssignmentList,g
        <1>behavior. Spec <=> (Init /\\ [][Next]_vars\(OrderedRHSCFGProof.fairnessSuffix(fairness)))
            BY ONLY DEF Spec,vars
        <1>payload. \\A i \\in DOMAIN MasterRows : \\A n \\in 1..RHSWordPlans[i].count :
            LET plan == RHSWordPlans[i]
                terms == RHSWordObserved.terms[i]
            IN RenderedAssignmentFailsAt(g,Len(MasterRows),i,n) =>
                 /\\ terms[n]= <<>>
                 /\\ RenderedAssignmentFailure(MasterRows,RHSWordBefore,g,i,n).payload =
                       <<"integerOverflow","addition",
                         <<Decode(terms[plan.left[n]][1]), Decode(terms[plan.right[n]][1])>>>>
            BY ONLY RHSWordEntryCanonical,<1>rows,<1>domain,<1>routes,<1>shape,ActualConfiguredWordsSupplyTheCertifiedOutcome DEF g
        <1>observed. \\E history :
             /\\ AssignmentListHistory(FALSE,RHSWordBefore,MasterRows,history)
             /\\ \\A i \\in 0..Len(MasterRows) : RenderedAssignmentHistoryAt(MasterRows,RHSWordBefore,g,history,i)
             /\\ \\A i \\in 0..Len(MasterRows) : AssignmentPrefixMeaning(RHSWordBefore,MasterRows,history,i)
             /\\ RHSWordObservesActualOutput(g,history)
            <2>. WITNESS h
            <2>. QED BY ONLY <1>history,<1>actual
        <1>. QED BY ONLY <1>behavior,<1>routes,<1>certified,<1>payload,<1>observed,\(cfgTheorem),
            ActualReadCellsFollowTheReturnedProjections DEF g
        ====
        """
        return (name, Data(proofSource.utf8), cfg)
    }

    /// The source module owns independently selected authored rows and their certificate support.
    static func render(
        _ rendered: RenderedSpecification, program: CompiledProgram, source: AuthoredCopySyntax.ArithmeticProofInput,
        assignmentTargets: [ActionID: [BinderID: VariableID]], comparisons: [ActionID: StraightLineAssignmentCheck.CompiledComparison]
    ) throws -> (name: String, bytes: Data, failureOperator: String?)? {
        let bundle = rendered.tlaBundle
        let layout = program.layout
        let controls = layout.variables.filter { $0.declaration.origin == .programCounter }
        let roots = layout.variables.filter { $0.declaration.origin == .source }
        let live = layout.actions.filter { !$0.isTermination }
        let terminals = layout.actions.filter(\.isTermination)
        let sourceAction = source.label
        guard bundle.imports.isEmpty, layout.parameters.isEmpty,
              case .compiled(let identity, _, _) = bundle.provenance, identity == program.identity,
              controls.count == 1, let counter = controls.first, !roots.isEmpty,
              roots.count + 1 == layout.variables.count,
              roots.allSatisfy({ program.variableTypes[$0.id] == .int }),
              live.count == source.labels.count, live.indices.contains(source.ordinal),
              zip(live, source.labels).allSatisfy({ $0.0.declaration.name.utf8.elementsEqual($0.1.utf8) }),
              terminals.count == 1, let terminal = terminals.first, layout.actions.last == terminal,
              rendered.actions.map(\.renderedName) == layout.actions.map(\.renderedName),
              rendered.actions.allSatisfy({ $0.arguments.isEmpty }) else { return nil }
        let step = live[source.ordinal]
        guard step.id.ordinal == source.ordinal, program.requiresOrderedIntOutput(step.id) else { return nil }
        let direct = try program.renderModule()
        guard direct.renderedModuleSource.utf8.elementsEqual(bundle.root.tla.utf8),
              let normalCFG = bundle.root.cfg,
              normalCFG.utf8.elementsEqual(try direct.configuration.render(usesSymmetryReduction: false).utf8)
        else { return nil }

        let action = program[step.id]
        let owner = ControlOwner.sequential(algorithm: source.algorithm)
        guard action.bindings.isEmpty,
              case .and(.guard_(let gate), let body) = action.body,
              case .equal = gate.operation, gate.children.count == 2,
              gate.children[0].operation == .stateVariable(counter.id),
              case .controlLocation(let entryID) = gate.children[1].operation,
              let entry = layout.controlLocations.first(where: { $0.id == entryID }),
              entry.owner == owner, entry.sourceName.utf8.elementsEqual(sourceAction.utf8),
              let destinationID = controlDestination(in: body, for: counter.id),
              let destination = layout.controlLocations.first(where: { $0.id == destinationID }) else { return nil }
        let doneName = CompilerControlSymbol.done.rawValue
        let doneOwner = ControlOwner.generated(algorithm: source.algorithm, purpose: doneName)
        let expectedOwner = source.continuation == nil ? doneOwner : owner
        guard destination.owner == expectedOwner, destination.id != entry.id,
              destination.sourceName.utf8.elementsEqual((source.continuation ?? doneName).utf8) else { return nil }
        let entryControl = try CompiledValue.controlLocation(entry.id).rendered(using: layout)
        let endControl = try CompiledValue.controlLocation(destination.id).rendered(using: layout)
        guard let targets = assignmentTargets[step.id], let verified = program.verifiedDefinitions[step.id],
              let comparison = comparisons[step.id],
              let decoded = OrderedRHSPhysicalAction.decode(in: bundle.root.tla, action: step.renderedName,
                  body: body, fields: roots, counter: counter, destination: endControl.description,
                  program: program, assignmentTargets: targets, verified: verified, comparison: comparison) else { return nil }
        guard let verifiedRows = verifiedAssignmentDefinitionRows(verified, program: program) else { return nil }
        let physical = decoded.action

        // Preserve the original one-action packet. In a larger machine the selected action proof
        // has no conclusion about the other actions or the disjunction in Next.
        let wholeModule = live.count == 1
        let suffix = wholeModule ? "" : "\(bundle.root.name)Action\(step.id.ordinal + 1)"
        let name = "SwiftTLAOrderedRHSOutputProof" + suffix
        let identifiers = [bundle.root.name, name, source.name, counter.formalName, step.renderedName,
                           terminal.renderedName] + roots.map(\.formalName)
        guard identifiers.allSatisfy(formalIdentifier), !bundle.root.tla.contains("RHSOutput"),
              ![bundle.root.name, source.name].contains(name) else { return nil }

        guard let evidence = OrderedRHSPhysicalAction.overflowProbes(in: direct, actionOrdinal: step.id.ordinal,
            paths: [physical.captures], requiringNamedBefore: true) else { return nil }
        let probes = evidence.sites
        let prefix = probes.compactMap(\.before)
        guard prefix.count == probes.count else { return nil }

        func tuple(_ values: [String]) -> String { "<<\(values.joined(separator: ", "))>>" }
        let captures = physical.captures
        let verifiedNodeRows = captures.enumerated().compactMap { verifiedNodes($0.element.plan, row: $0.offset + 1) }
        guard verifiedNodeRows.count == captures.count else { return nil }
        let scoped = captures.map { "(LET \($0.binding) == \($0.rhs) IN " }.joined()
        let closed = String(repeating: ")", count: captures.count)
        let guards = tuple(captures.map { tuple($0.guards) })
        let terms = tuple(captures.map { tuple($0.terms) })
        let values = tuple(captures.map(\.binding))
        let counts = TLAValue.tuple(captures.map { .int($0.plan.kinds.count) })
        func column(_ path: KeyPath<OrderedRHSPhysicalAction.Plan, [TLAValue]>) -> TLAValue {
            .tuple(captures.map { .tuple($0.plan[keyPath: path]) })
        }
        let kinds = column(\.kinds)
        let literals = column(\.literals)
        let reads = column(\.reads)
        let left = column(\.left)
        let right = column(\.right)
        let starts = TLAValue.tuple(captures.map { .tuple($0.starts.map(TLAValue.int)) })
        let writeRoutes = TLAValue.function(Dictionary(uniqueKeysWithValues: physical.writes.map {
            (.string($0.key), $0.value)
        }))
        let positions = tuple(probes.map { "<<\($0.row), \($0.node)>>" })
        func definitions(_ names: [String]) -> String { names.map { ", " + $0 }.joined() }
        let operationNames = definitions(probes.map(\.operation.name))
        let operandNames = definitions(probes.map(\.operands.name))
        let prefixNames = definitions(prefix.map(\.name))
        let predicateNames = definitions(probes.map(\.failed.name))
        let aggregateName = definitions(evidence.aggregate.map { [$0] } ?? [])
        let failureGuards = tuple(probes.map(\.failed.name))
        let failureData = zip(probes, prefix).map { site, frame in
            "(IF \(site.failed.name) THEN [operands |-> \(site.operands.name), "
                + "operation |-> \(site.operation.name), prefix |-> \(frame.name)] ELSE <<>>)"
        }.joined(separator: ",\n    ")
        let keys = TLAValue.set(Set(roots.map { .string($0.declaration.name) }))
        let pc = counter.formalName
        let compiledContinuation: String?
        if case .sequential = destination.owner { compiledContinuation = destination.sourceName }
        else { compiledContinuation = nil }
        guard case .sequential(let compiledAlgorithm) = entry.owner else { return nil }
        let compiledRoute = AuthoredCopySyntax.arithmeticRoute(algorithm: compiledAlgorithm,
            label: step.declaration.name, ordinal: step.id.ordinal, continuation: compiledContinuation)
        let routeDefinition: String
        if wholeModule {
            routeDefinition = #"""
            RHSOutputTermination ==
                /\ \#(pc) = RHSOutputExit /\ UNCHANGED \#(pc)
                /\ RHSOutputBefore = RHSOutputAfter
            """#
        } else {
            func formalControl(_ sourceName: String, owner: ControlOwner) throws -> TLAValue? {
                let locations = layout.controlLocations.filter {
                    $0.owner == owner && $0.sourceName.utf8.elementsEqual(sourceName.utf8)
                }
                guard locations.count == 1, let location = locations.first else { return nil }
                return try CompiledValue.controlLocation(location.id).rendered(using: layout)
            }
            let entries = try source.labels.compactMap { try formalControl($0, owner: owner) }
            guard entries.count == source.labels.count, let done = try formalControl(doneName, owner: doneOwner)
            else { return nil }
            let slots = "RHSOutputInput!MasterSelectedSlot"
            let authored = "RHSOutputInput!MasterAuthoredEntries"
            let following = "RHSOutputInput!MasterRouteRules!FollowingSequentialEntry"
            let count = source.labels.count
            routeDefinition = #"""
            RHSOutputCompiledRoute == \#(compiledRoute)
            LOCAL RHSOutputFormalEntries == \#(TLAValue.tuple(entries))
            LOCAL RHSOutputFormalDone == \#(done)
            RHSOutputAuthoredExit == \#(following)(RHSOutputFormalEntries, \#(slots), RHSOutputFormalDone)

            THEOREM ActualSelectedActionUsesTheAuthoredContinuation ==
                /\ RHSOutputCompiledRoute = RHSOutputInput!MasterSelectedRoute
                /\ RHSOutputExit = RHSOutputAuthoredExit
            PROOF
            <1>slots.
                /\ DOMAIN \#(authored) = 1..\#(count)
                /\ DOMAIN RHSOutputFormalEntries = 1..\#(count)
                /\ \#(slots) \in 1..\#(count)
                BY ONLY IsaM("simp") DEF \#(authored), RHSOutputFormalEntries, \#(slots)
            <1>next.
                /\ \#(following)(\#(authored), \#(slots), <<>>) =
                        IF \#(slots) < \#(count) THEN \#(authored)[\#(slots) + 1] ELSE <<>>
                /\ RHSOutputAuthoredExit =
                        IF \#(slots) < \#(count) THEN RHSOutputFormalEntries[\#(slots) + 1] ELSE RHSOutputFormalDone
                BY ONLY <1>slots, RHSOutputInput!MasterRouteRules!FollowingSequentialEntryUsesTheRegisteredOrder, SMT
                    DEF RHSOutputAuthoredExit
            <1>. QED BY ONLY <1>next, IsaM("simp")
                DEF RHSOutputCompiledRoute, RHSOutputInput!MasterSelectedRoute, \#(authored), \#(slots),
                    RHSOutputExit, RHSOutputFormalEntries, RHSOutputFormalDone
            """#
        }
        let routeObservation = wholeModule ? #"""
            /\ (Next <=> (RHSOutputHistoryAdvance(history) \/ RHSOutputTermination))
        """# : #"""
            /\ RHSOutputCompiledRoute = RHSOutputInput!MasterSelectedRoute
        """#
        let routeProof = wholeModule ? #"""
        <1>terminal. \#(terminal.renderedName) <=> RHSOutputTermination
            BY SMT DEF \#(terminal.renderedName), RHSOutputTermination, RHSOutputExit, RHSOutputKeys, RHSOutputBefore, RHSOutputAfter
        <1>next. Next <=> (RHSOutputHistoryAdvance(history) \/ RHSOutputTermination)
            BY ONLY <1>terminal, <1>frame DEF Next
        """# : #"""
        <1>route. RHSOutputCompiledRoute = RHSOutputInput!MasterSelectedRoute
            BY ONLY ActualSelectedActionUsesTheAuthoredContinuation
        """#
        let routeFact = wholeModule ? "<1>next" : "<1>route"
        let proof = #"""
        ---- MODULE \#(name) ----
        EXTENDS \#(bundle.root.name), TLAPS

        RHSOutputKeys == \#(keys)
        RHSOutputStateIDs == \#(TLAValue.function(Dictionary(uniqueKeysWithValues: roots.map {
            (.string($0.declaration.name), .int($0.id.ordinal))
        })))
        RHSOutputMin == \#(TLAValue.int(Int.min))
        RHSOutputMax == \#(TLAValue.int(Int.max))
        RHSOutputInput == INSTANCE \#(source.name)

        RHSOutputRows == RHSOutputInput!MasterRows
        RHSOutputBefore == [key \in RHSOutputKeys |-> \#(lookup(roots, primed: false))]
        RHSOutputAfter == [key \in RHSOutputKeys |-> \#(lookup(roots, primed: true))]
        RHSOutputStateType == RHSOutputBefore \in [RHSOutputKeys -> RHSOutputMin..RHSOutputMax]
        RHSOutputActionLabel == \#(TLAValue.string(sourceAction))
        RHSOutputEntry == \#(entryControl)
        RHSOutputExit == \#(endControl)
        RHSOutputSelected == \#(pc) = RHSOutputEntry
        RHSOutputFailureSelected == \#(evidence.aggregate ?? "FALSE")
        RHSOutputCount == Len(RHSOutputRows)

        RHSOutputNodeCounts == \#(counts)
        RHSOutputNodeKinds == \#(kinds)
        RHSOutputNodeLiterals == \#(literals)
        RHSOutputNodeReads == \#(reads)
        RHSOutputNodeLeft == \#(left)
        RHSOutputNodeRight == \#(right)
        RHSOutputPlans == [index \in DOMAIN RHSOutputNodeCounts |->
            [count |-> RHSOutputNodeCounts[index], kinds |-> RHSOutputNodeKinds[index],
             literals |-> RHSOutputNodeLiterals[index], reads |-> RHSOutputNodeReads[index],
             left |-> RHSOutputNodeLeft[index], right |-> RHSOutputNodeRight[index]]]
        LOCAL RHSOutputStarts == \#(starts)
        LOCAL RHSOutputRaw ==
            \#(scoped)[plans |-> RHSOutputPlans, starts |-> RHSOutputStarts,
                        terms |-> \#(terms), guards |-> \#(guards), roots |-> \#(values)]\#(closed)
        RHSOutputVerifiedDefinitions == \#(tuple(verifiedRows))
        RHSOutputVerifiedNodes == \#(tuple(verifiedNodeRows))
        RHSOutputLoweredTargets == \#(TLAValue.tuple(decoded.assignments.map { .string($0.target) }))
        RHSOutputLoweredBinders == \#(TLAValue.tuple(decoded.assignments.map { .int($0.binder.ordinal) }))
        RHSOutputTypedReads == \#(TLAValue.tuple(decoded.assignments.map { .tuple($0.rhsReads) }))
        RHSOutputWriteRoutes == \#(writeRoutes)
        RHSOutputProbePositions == \#(positions)
        RHSOutputGuards == \#(failureGuards)
        RHSOutputPayloads == <<\#(failureData)>>
        RHSOutputFailureProbeSites == {probe \in DOMAIN RHSOutputGuards : RHSOutputGuards[probe]}
        LOCAL RHSOutputPhysicalNodeSlots ==
            UNION {{<<index, node>> : node \in 1..RHSOutputPlans[index].count} : index \in 1..RHSOutputCount}
        RHSOutputSelectedSubExpressions ==
            {RHSOutputProbePositions[probe] : probe \in RHSOutputFailureProbeSites}

        LOCAL RHSOutputPasses == RHSOutputInput!Rule!RenderedAssignmentsPass(RHSOutputRaw, RHSOutputCount)
        LOCAL RHSOutputFailsAt(place) ==
            RHSOutputInput!Rule!RenderedAssignmentFailsAt(RHSOutputRaw, RHSOutputCount, place[1], place[2])
        LOCAL RHSOutputRawAdvance ==
            /\ RHSOutputSelected /\ RHSOutputPasses
            /\ \#(pc)' = RHSOutputExit
            /\ RHSOutputAfter = RHSOutputInput!Rule!CopyMaterializedState(
                                   RHSOutputKeys, RHSOutputBefore, RHSOutputRaw.roots, RHSOutputWriteRoutes)

        RHSOutputFailureEvent(ordinal, operation, operands, prefix) ==
            [site |-> ordinal, target |-> RHSOutputRows[ordinal].target,
             payload |-> <<"integerOverflow", operation, operands>>, completed |-> prefix,
             before |-> RHSOutputInput!Rule!CompletedAssignmentBindings(RHSOutputBefore, RHSOutputRows, prefix)]

        RHSOutputActualFailures ==
            {LET payload == RHSOutputPayloads[probe]
             IN RHSOutputFailureEvent(RHSOutputProbePositions[probe][1], payload.operation, payload.operands, payload.prefix)
                : probe \in RHSOutputFailureProbeSites}

        RHSOutputHistoryFailures(history) ==
            LET final == history[RHSOutputCount]
            IN IF RHSOutputSelected /\ final.failure # <<>>
               THEN {[site |-> final.failure.site, target |-> RHSOutputRows[final.failure.site].target,
                      payload |-> final.failure.payload, completed |-> final.completed, before |-> final.failure.before]}
               ELSE {}

        RHSOutputHistoryAdvance(history) ==
            LET final == history[RHSOutputCount]
            IN /\ RHSOutputSelected /\ final.failure = <<>>
               /\ \#(pc)' = RHSOutputExit /\ RHSOutputAfter = final.bindings

        \#(routeDefinition)

        RHSOutputSourceHistory(history) ==
            RHSOutputInput!Rule!AssignmentListHistory(FALSE, RHSOutputBefore, RHSOutputRows, history)
        RHSOutputGeneratedHistory(history) ==
            RHSOutputInput!Rule!AssignmentListHistory(TRUE, RHSOutputBefore, RHSOutputRows, history)
        RHSOutputHistoryObservation(history) ==
            /\ (\#(step.renderedName) <=> RHSOutputHistoryAdvance(history))
            /\ RHSOutputActualFailures = RHSOutputHistoryFailures(history)
            /\ RHSOutputFailureSelected = (RHSOutputActualFailures # {})
        \#(routeObservation)

        THEOREM RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory ==
            /\ RHSOutputKeys = RHSOutputInput!MasterFields
            /\ RHSOutputInput!Rule!SupportedAssignmentList(RHSOutputRows)
            /\ RHSOutputCount = \#(physical.captures.count)
            /\ DOMAIN RHSOutputRows = DOMAIN RHSOutputPlans
        PROOF
        <1>fields. RHSOutputKeys = RHSOutputInput!MasterFields
            BY ONLY SMT DEF RHSOutputKeys, RHSOutputInput!MasterFields
        <1>authored. /\ RHSOutputInput!Rule!SupportedAssignmentList(RHSOutputRows)
                     /\ RHSOutputCount = \#(physical.captures.count)
            BY ONLY RHSOutputInput!MasterAssignmentsAreSupported, SMT DEF RHSOutputRows, RHSOutputCount
        <1>domain. DOMAIN RHSOutputRows = DOMAIN RHSOutputPlans
            BY ONLY SMT DEF RHSOutputRows, RHSOutputInput!MasterRows, RHSOutputInput!MasterNodeCounts, RHSOutputPlans, RHSOutputNodeCounts
        <1>. QED BY ONLY <1>fields, <1>authored, <1>domain

        THEOREM RHSOutputUsesTheMachineIntegerDomain ==
            RHSOutputInput!Rule!IntegerDomain
            BY ONLY SMT DEF RHSOutputInput!Rule!IntegerDomain

        \#(assignmentRouteProof)

        THEOREM ActualRenderedWriteRoutesNameTheAuthoredWriters ==
            \A key \in RHSOutputKeys :
                RHSOutputInput!Rule!CopyReceiptNamesWriter(RHSOutputRows, RHSOutputCount, key, RHSOutputWriteRoutes[key])
        BY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, RHSOutputInput!MasterRowsProjectEmittedColumns, SMT
           DEF RHSOutputRows, RHSOutputInput!MasterRows, RHSOutputInput!MasterNodeCounts,
               RHSOutputInput!MasterTargets, RHSOutputWriteRoutes, RHSOutputKeys, RHSOutputCount,
               RHSOutputInput!Rule!CopyReceiptNamesWriter, RHSOutputInput!Rule!CopyReceiptOrdinal,
               RHSOutputInput!Rule!LastDirectCopy, RHSOutputInput!Rule!DirectCopyReference

        THEOREM ActualRenderedWriteRoutesAreTheFinalAuthoredWriters ==
            RHSOutputWriteRoutes = RHSOutputInput!Rule!DirectCopyRoutes(RHSOutputKeys, RHSOutputRows)[RHSOutputCount]
        PROOF
        <1>. DEFINE scheduled == RHSOutputInput!Rule!DirectCopyRoutes(RHSOutputKeys, RHSOutputRows)[RHSOutputCount]
        <1>bounds. /\ Len(RHSOutputRows) \in Nat /\ RHSOutputCount \in 0..Len(RHSOutputRows)
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
                DEF RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
        <1>fields. RHSOutputKeys = RHSOutputInput!MasterFields
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
        <1>points. \A key \in RHSOutputKeys : RHSOutputWriteRoutes[key] = scheduled[key]
            <2>. TAKE key \in RHSOutputKeys
            <2>field. key \in RHSOutputInput!MasterFields
                BY ONLY <1>fields, (key \in RHSOutputKeys)
            <2>named. RHSOutputInput!Rule!CopyReceiptNamesWriter(RHSOutputRows, RHSOutputCount, key, RHSOutputWriteRoutes[key])
                BY ONLY (key \in RHSOutputKeys), ActualRenderedWriteRoutesNameTheAuthoredWriters, SMT
            <2>. QED BY ONLY <1>bounds, <1>fields, <2>field, <2>named, RHSOutputUsesTheMachineIntegerDomain,
                RHSOutputInput!Rule!NamedAssignmentReadRouteIsTheScheduledRoute, SMT DEF scheduled
        <1>actualShape. RHSOutputWriteRoutes = [key \in RHSOutputKeys |-> RHSOutputWriteRoutes[key]]
            BY ONLY SMT DEF RHSOutputWriteRoutes, RHSOutputKeys
        <1>scheduledShape. scheduled = [key \in RHSOutputKeys |-> scheduled[key]]
            BY ONLY <1>bounds, SMT DEF scheduled, RHSOutputInput!Rule!DirectCopyRoutes
        <1>. QED BY ONLY <1>points, <1>actualShape, <1>scheduledShape, SMT DEF scheduled

        THEOREM ActualRenderedTermsAndGuardsSupplyTheAssignmentInventory ==
            ASSUME RHSOutputStateType
            PROVE RHSOutputInput!Rule!RenderedAssignmentInventory(RHSOutputRows, RHSOutputBefore, RHSOutputRaw)
        PROOF
        <1>terms. \A index \in DOMAIN RHSOutputRows :
            RHSOutputInput!Rule!RenderedRhsTerms(RHSOutputPlans[index], RHSOutputBefore,
                RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, index - 1),
                RHSOutputStarts[index], RHSOutputRaw.terms[index])
            <2>domain. DOMAIN RHSOutputRows = DOMAIN RHSOutputNodeCounts
                BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT DEF RHSOutputPlans
            <2>state. \A key \in RHSOutputKeys : RHSOutputBefore[key] \in Int
                BY ONLY RHSOutputStateType, SMT DEF RHSOutputStateType, RHSOutputMin, RHSOutputMax
            <2>. TAKE index \in DOMAIN RHSOutputRows
            <2>. DEFINE plan == RHSOutputPlans[index]
                        starts == RHSOutputStarts[index]
                        terms == RHSOutputRaw.terms[index]
                        completed == RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, index - 1)
            <2>width. index \in DOMAIN RHSOutputNodeCounts
                BY ONLY <2>domain, (index \in DOMAIN RHSOutputRows), SMT
            <2>columns. /\ plan.count = RHSOutputNodeCounts[index]
                        /\ plan.kinds = RHSOutputNodeKinds[index]
                        /\ plan.literals = RHSOutputNodeLiterals[index]
                        /\ plan.reads = RHSOutputNodeReads[index]
                        /\ plan.left = RHSOutputNodeLeft[index]
                        /\ plan.right = RHSOutputNodeRight[index]
                BY ONLY <2>width, SMT DEF plan, RHSOutputPlans
            <2>root. /\ plan.count \in Nat \ {0}
                     /\ starts[plan.count] = 1
                BY ONLY <2>width, <2>columns, SMT DEF starts, RHSOutputStarts, RHSOutputNodeCounts
            <2>tree. \A node \in 1..plan.count :
                /\ starts[node] \in 1..node
                /\ plan.kinds[node] \in {"literal", "read", "add"}
                /\ (plan.kinds[node] # "add" => starts[node] = node)
                /\ (plan.kinds[node] = "add" =>
                      /\ plan.left[node] \in 1..(node - 1)
                      /\ plan.right[node] = node - 1
                      /\ starts[node] = starts[plan.left[node]]
                      /\ starts[plan.right[node]] = plan.left[node] + 1)
                BY ONLY <2>width, <2>columns, SMT
                    DEF starts, RHSOutputStarts, RHSOutputNodeCounts, RHSOutputNodeKinds, RHSOutputNodeLeft, RHSOutputNodeRight
            <2>values. \A node \in 1..plan.count :
                /\ terms[node] \in Int
                /\ (plan.kinds[node] = "literal" => terms[node] = plan.literals[node])
                /\ (plan.kinds[node] = "read" =>
                      terms[node] = RHSOutputInput!Rule!PhysicalRhsBindings(plan, RHSOutputBefore, completed)[node])
                /\ (plan.kinds[node] = "add" => terms[node] = terms[plan.left[node]] + terms[plan.right[node]])
                <3>. TAKE node \in 1..plan.count
                <3>integers. terms[node] \in Int
                    BY ONLY <2>width, <2>columns, <2>state, (node \in 1..plan.count), SMT
                        DEF terms, RHSOutputRaw, RHSOutputNodeCounts, RHSOutputBefore, RHSOutputKeys
                <3>literal. plan.kinds[node] = "literal" => terms[node] = plan.literals[node]
                    BY ONLY <2>width, <2>columns, (node \in 1..plan.count), SMT
                        DEF terms, RHSOutputRaw, RHSOutputNodeCounts, RHSOutputNodeKinds, RHSOutputNodeLiterals
                <3>reference. plan.kinds[node] = "read" =>
                    terms[node] = RHSOutputInput!Rule!CopyReferenceValue(RHSOutputBefore, completed, plan.reads[node])
                    BY ONLY <2>width, <2>columns, (node \in 1..plan.count), SMT
                        DEF terms, completed, RHSOutputRaw, RHSOutputNodeCounts, RHSOutputNodeKinds, RHSOutputNodeReads,
                            RHSOutputBefore, RHSOutputKeys, RHSOutputInput!Rule!HistoryPrefix, RHSOutputInput!Rule!CopyReferenceValue
                <3>read. plan.kinds[node] = "read" =>
                    terms[node] = RHSOutputInput!Rule!PhysicalRhsBindings(plan, RHSOutputBefore, completed)[node]
                    BY ONLY <3>reference, (node \in 1..plan.count), SMT DEF RHSOutputInput!Rule!PhysicalRhsBindings
                <3>sum. plan.kinds[node] = "add" => terms[node] = terms[plan.left[node]] + terms[plan.right[node]]
                    BY ONLY <2>width, <2>columns, (node \in 1..plan.count), SMT
                        DEF terms, RHSOutputRaw, RHSOutputNodeCounts, RHSOutputNodeKinds, RHSOutputNodeLeft, RHSOutputNodeRight
                <3>. QED BY ONLY <3>integers, <3>literal, <3>read, <3>sum
            <2>. QED BY ONLY <2>root, <2>tree, <2>values, SMT
                DEF plan, starts, terms, completed, RHSOutputInput!Rule!RenderedRhsTerms
        <1>guards. \A index \in DOMAIN RHSOutputRows :
            RHSOutputInput!Rule!RenderedRhsGuards(RHSOutputPlans[index], RHSOutputRaw.terms[index], RHSOutputRaw.guards[index])
            BY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
               DEF RHSOutputRaw, RHSOutputPlans, RHSOutputNodeCounts, RHSOutputNodeKinds, RHSOutputNodeLeft, RHSOutputNodeRight,
                   RHSOutputMin, RHSOutputMax,
                   RHSOutputInput!Rule!RenderedRhsGuards, RHSOutputInput!Rule!GeneratedAddDefined, RHSOutputInput!Rule!SmallAddOperands
        <1>roots. \A index \in DOMAIN RHSOutputRows :
            RHSOutputRaw.roots[index] = RHSOutputRaw.terms[index][RHSOutputPlans[index].count]
            BY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
                DEF RHSOutputRaw, RHSOutputPlans, RHSOutputNodeCounts
        <1>. QED BY <1>terms, <1>guards, <1>roots, ActualRenderedRightHandSidesMatchAuthoredAssignmentRoutes,
            SMT DEF RHSOutputInput!Rule!RenderedAssignmentInventory, RHSOutputRaw

        THEOREM RHSOutputEarlierIndexInBoundedInterval ==
            ASSUME NEW n \in Nat, NEW k \in 1..n, NEW i \in 1..(k - 1)
            PROVE i \in 1..n
        PROOF
        <1>limit. /\ n \in Int /\ k \in Int /\ k <= n
            BY ONLY (n \in Nat), (k \in 1..n), SMT
        <1>index. /\ i \in Int /\ 1 <= i /\ i <= k - 1
            BY ONLY <1>limit, (i \in 1..(k - 1)), SMT
        <1>. QED BY ONLY <1>limit, <1>index, SMT

        THEOREM ActualEmittedActionUsesThePhysicalGuardTable ==
            ASSUME RHSOutputStateType
            PROVE
                /\ (\#(step.renderedName) <=> RHSOutputRawAdvance)
                /\ RHSOutputFailureSelected = (RHSOutputSelected /\ ~RHSOutputPasses)
                /\ RHSOutputSelectedSubExpressions =
                    {place \in RHSOutputPhysicalNodeSlots :
                         RHSOutputSelected /\ RHSOutputFailsAt(place)}
                /\ \A probe \in RHSOutputFailureProbeSites :
                    LET place == RHSOutputProbePositions[probe]
                        row == RHSOutputPlans[place[1]]
                        terms == RHSOutputRaw.terms[place[1]]
                    IN RHSOutputPayloads[probe] =
                        [operation |-> "addition", operands |-> <<terms[row.left[place[2]]], terms[row.right[place[2]]]>>,
                         prefix |-> RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, place[1] - 1)]
        PROOF
        <1>advance. \#(step.renderedName) <=> RHSOutputRawAdvance
            BY RHSOutputStateType, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
                DEF \#(step.renderedName), RHSOutputRawAdvance, RHSOutputRaw, RHSOutputPasses, RHSOutputSelected,
                    RHSOutputEntry, RHSOutputExit, RHSOutputAfter, RHSOutputBefore, RHSOutputCount, RHSOutputKeys,
                    RHSOutputWriteRoutes, RHSOutputPlans, RHSOutputNodeCounts, RHSOutputInput!Rule!RenderedAssignmentsPass,
                    RHSOutputInput!Rule!EveryRenderedGuardPasses, RHSOutputInput!Rule!CopyMaterializedState,
                    RHSOutputInput!Rule!CopyReferenceValue
        <1>. DEFINE probes == DOMAIN RHSOutputProbePositions
                    placeAt(probe) == RHSOutputProbePositions[probe]
                    probePlaces == {placeAt(probe) : probe \in probes}
                    guardAt(place) == RHSOutputRaw.guards[place[1]][place[2]]
                    earlier(first, second) ==
                        first[1] < second[1] \/ (first[1] = second[1] /\ first[2] < second[2])
                    physicalPrefix(place) ==
                        \A prior \in RHSOutputPhysicalNodeSlots : earlier(prior, place) => guardAt(prior)
                    probePrefix(probe) ==
                        \A prior \in probes : prior < probe => guardAt(placeAt(prior))
        <1>domains. /\ DOMAIN RHSOutputGuards = probes
                     /\ DOMAIN RHSOutputPayloads = probes
            BY ONLY IsaM("simp") DEF probes, RHSOutputProbePositions, RHSOutputGuards, RHSOutputPayloads
        <1>coordinates. probePlaces =
            {place \in RHSOutputPhysicalNodeSlots : RHSOutputNodeKinds[place[1]][place[2]] = "add"}
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
                DEF probePlaces, probes, placeAt, RHSOutputProbePositions, RHSOutputPhysicalNodeSlots,
                    RHSOutputPlans, RHSOutputNodeCounts, RHSOutputNodeKinds
        <1>order. \A first, second \in probes :
                (first < second) <=> earlier(placeAt(first), placeAt(second))
            BY ONLY SMT DEF probes, placeAt, earlier, RHSOutputProbePositions
        <1>plans. RHSOutputRaw.plans = RHSOutputPlans
            BY ONLY SMT DEF RHSOutputRaw
        <1>inventory. /\ RHSOutputInput!Rule!SupportedAssignmentList(RHSOutputRows)
                       /\ RHSOutputInput!Rule!RenderedAssignmentInventory(RHSOutputRows, RHSOutputBefore, RHSOutputRaw)
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, RHSOutputStateType,
                ActualRenderedTermsAndGuardsSupplyTheAssignmentInventory
        <1>slotBounds. \A place \in RHSOutputPhysicalNodeSlots :
            /\ place[1] \in 1..RHSOutputCount
            /\ place[2] \in 1..RHSOutputPlans[place[1]].count
            <2>. TAKE place \in RHSOutputPhysicalNodeSlots
            <2>row. PICK row \in 1..RHSOutputCount :
                place \in {<<row, node>> : node \in 1..RHSOutputPlans[row].count}
                BY ONLY (place \in RHSOutputPhysicalNodeSlots), SMT DEF RHSOutputPhysicalNodeSlots
            <2>node. PICK node \in 1..RHSOutputPlans[row].count : place = <<row, node>>
                BY ONLY <2>row, SMT
            <2>. QED BY ONLY <2>row, <2>node, SMT
        <1>slotMember. \A row \in 1..RHSOutputCount : \A node \in 1..RHSOutputPlans[row].count :
            <<row, node>> \in RHSOutputPhysicalNodeSlots
            <2>. TAKE row \in 1..RHSOutputCount
            <2>. TAKE node \in 1..RHSOutputPlans[row].count
            <2>. DEFINE rowSlots == {<<row, other>> : other \in 1..RHSOutputPlans[row].count}
            <2>row. rowSlots \in {{<<index, other>> : other \in 1..RHSOutputPlans[index].count} : index \in 1..RHSOutputCount}
                BY ONLY (row \in 1..RHSOutputCount), SMT DEF rowSlots
            <2>node. <<row, node>> \in rowSlots
                BY ONLY (node \in 1..RHSOutputPlans[row].count), SMT DEF rowSlots
            <2>. QED BY ONLY <2>row, <2>node, SMT DEF RHSOutputPhysicalNodeSlots
        <1>rowDomains. /\ DOMAIN RHSOutputRows = 1..RHSOutputCount
                       /\ DOMAIN RHSOutputPlans = DOMAIN RHSOutputRows
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
                DEF RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
        <1>countNat. RHSOutputCount \in Nat
            BY ONLY <1>inventory DEF RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
        <1>nodeCountsNat. \A row \in 1..RHSOutputCount : RHSOutputPlans[row].count \in Nat
            <2>. TAKE row \in 1..RHSOutputCount
            <2>domain. row \in DOMAIN RHSOutputRows
                BY ONLY <1>rowDomains, (row \in 1..RHSOutputCount)
            <2>terms. RHSOutputInput!Rule!RenderedRhsTerms(
                RHSOutputPlans[row], RHSOutputBefore, RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, row - 1),
                RHSOutputRaw.starts[row], RHSOutputRaw.terms[row])
                BY ONLY <2>domain, <1>plans, <1>inventory, SMT
                    DEF RHSOutputInput!Rule!RenderedAssignmentInventory
            <2>. QED BY ONLY <2>terms, SMT DEF RHSOutputInput!Rule!RenderedRhsTerms
        <1>guardRows. \A row \in DOMAIN RHSOutputRows :
            RHSOutputInput!Rule!RenderedRhsGuards(RHSOutputPlans[row], RHSOutputRaw.terms[row], RHSOutputRaw.guards[row])
            BY ONLY <1>plans, <1>inventory, SMT DEF RHSOutputInput!Rule!RenderedAssignmentInventory
        <1>unprobed. \A place \in (RHSOutputPhysicalNodeSlots \ probePlaces) : guardAt(place)
            <2>. TAKE place \in (RHSOutputPhysicalNodeSlots \ probePlaces)
            <2>axes. /\ place[1] \in DOMAIN RHSOutputRows
                     /\ place[1] \in DOMAIN RHSOutputPlans
                     /\ place[2] \in 1..RHSOutputPlans[place[1]].count
                BY ONLY <1>slotBounds, <1>rowDomains, (place \in (RHSOutputPhysicalNodeSlots \ probePlaces)), SMT
            <2>kind. RHSOutputPlans[place[1]].kinds[place[2]] = RHSOutputNodeKinds[place[1]][place[2]]
                BY ONLY <2>axes, SMT DEF RHSOutputPlans
            <2>notAdd. RHSOutputPlans[place[1]].kinds[place[2]] # "add"
                BY ONLY <1>coordinates, <2>kind, (place \in (RHSOutputPhysicalNodeSlots \ probePlaces)), SMT
            <2>. QED BY ONLY <2>axes, <2>notAdd, <1>guardRows, SMT DEF guardAt, RHSOutputInput!Rule!RenderedRhsGuards
        <1>prefix. \A probe \in probes : physicalPrefix(placeAt(probe)) <=> probePrefix(probe)
            BY ONLY <1>coordinates, <1>order, <1>unprobed, SMT
                DEF physicalPrefix, probePrefix, probePlaces
        <1>. DEFINE rowPrefix(place) ==
                /\ \A row \in 1..(place[1] - 1) : \A node \in 1..RHSOutputPlans[row].count :
                       RHSOutputRaw.guards[row][node]
                /\ \A node \in 1..(place[2] - 1) : RHSOutputRaw.guards[place[1]][node]
        <1>physical. \A place \in RHSOutputPhysicalNodeSlots :
            RHSOutputFailsAt(place) <=> (physicalPrefix(place) /\ ~guardAt(place))
            <2>. TAKE place \in RHSOutputPhysicalNodeSlots
            <2>bounds. /\ place[1] \in 1..RHSOutputCount
                       /\ place[2] \in 1..RHSOutputPlans[place[1]].count
                BY ONLY <1>slotBounds, (place \in RHSOutputPhysicalNodeSlots), SMT
            <2>raw. RHSOutputFailsAt(place) <=> (rowPrefix(place) /\ ~guardAt(place))
                BY ONLY <1>plans, <2>bounds, SMT
                    DEF RHSOutputFailsAt, rowPrefix, guardAt, RHSOutputInput!Rule!RenderedAssignmentFailsAt,
                        RHSOutputInput!Rule!RenderedAssignmentsPass, RHSOutputInput!Rule!FirstRejectedRenderedGuard,
                        RHSOutputInput!Rule!EveryRenderedGuardPasses
            <2>fromRows. ASSUME rowPrefix(place)
                          PROVE physicalPrefix(place)
                <3>. SUFFICES ASSUME NEW prior \in RHSOutputPhysicalNodeSlots, earlier(prior, place)
                             PROVE guardAt(prior)
                    BY SMT DEF physicalPrefix
                <3>bounds. /\ prior[1] \in 1..RHSOutputCount
                           /\ prior[2] \in 1..RHSOutputPlans[prior[1]].count
                    BY ONLY <1>slotBounds, (prior \in RHSOutputPhysicalNodeSlots), SMT
                <3>previous. CASE prior[1] < place[1]
                    BY ONLY <3>previous, <3>bounds, <2>bounds, rowPrefix(place), SMT DEF rowPrefix, guardAt
                <3>same. CASE prior[1] = place[1]
                    BY ONLY <3>same, <3>bounds, <2>bounds, earlier(prior, place), rowPrefix(place), SMT
                        DEF earlier, rowPrefix, guardAt
                <3>. QED BY ONLY <3>previous, <3>same, earlier(prior, place), SMT DEF earlier
            <2>fromSlots. ASSUME physicalPrefix(place)
                           PROVE rowPrefix(place)
                <3>rows. \A row \in 1..(place[1] - 1) : \A node \in 1..RHSOutputPlans[row].count :
                                RHSOutputRaw.guards[row][node]
                    <4>. TAKE row \in 1..(place[1] - 1)
                    <4>. TAKE node \in 1..RHSOutputPlans[row].count
                    <4>rowDomain. row \in 1..RHSOutputCount
                        BY ONLY <1>countNat, <2>bounds, (row \in 1..(place[1] - 1)),
                            RHSOutputEarlierIndexInBoundedInterval, SMT
                    <4>slot. <<row, node>> \in RHSOutputPhysicalNodeSlots
                        BY ONLY <1>slotMember, <4>rowDomain, (node \in 1..RHSOutputPlans[row].count), SMT
                    <4>strict. row < place[1]
                        BY ONLY <2>bounds, (row \in 1..(place[1] - 1)), SMT
                    <4>earlier. earlier(<<row, node>>, place)
                        BY ONLY <4>strict, SMT DEF earlier
                    <4>guard. guardAt(<<row, node>>)
                        BY ONLY physicalPrefix(place), <4>slot, <4>earlier, SMT DEF physicalPrefix
                    <4>. QED BY ONLY <4>guard, SMT DEF guardAt
                <3>nodes. \A node \in 1..(place[2] - 1) : RHSOutputRaw.guards[place[1]][node]
                    <4>. TAKE node \in 1..(place[2] - 1)
                    <4>rowDomain. place[1] \in 1..RHSOutputCount
                        BY ONLY <2>bounds
                    <4>nodeCountNat. RHSOutputPlans[place[1]].count \in Nat
                        BY ONLY <1>nodeCountsNat, <4>rowDomain, SMT
                    <4>nodeDomain. node \in 1..RHSOutputPlans[place[1]].count
                        BY ONLY <4>nodeCountNat, <2>bounds, (node \in 1..(place[2] - 1)),
                            RHSOutputEarlierIndexInBoundedInterval, SMT
                    <4>slot. <<place[1], node>> \in RHSOutputPhysicalNodeSlots
                        BY ONLY <1>slotMember, <4>rowDomain, <4>nodeDomain, SMT
                    <4>strict. node < place[2]
                        BY ONLY <2>bounds, (node \in 1..(place[2] - 1)), SMT
                    <4>earlier. earlier(<<place[1], node>>, place)
                        BY ONLY <4>strict, SMT DEF earlier
                    <4>guard. guardAt(<<place[1], node>>)
                        BY ONLY physicalPrefix(place), <4>slot, <4>earlier, SMT DEF physicalPrefix
                    <4>. QED BY ONLY <4>guard, SMT DEF guardAt
                <3>. QED BY ONLY <3>rows, <3>nodes DEF rowPrefix
            <2>. QED BY ONLY <2>raw, <2>fromRows, <2>fromSlots, SMT
        <1>actualProbe. \A probe \in probes :
            RHSOutputGuards[probe] <=> (RHSOutputSelected /\ probePrefix(probe) /\ ~guardAt(placeAt(probe)))
            BY ONLY SMT DEF probes, probePrefix, placeAt, guardAt, RHSOutputRaw, RHSOutputProbePositions,
                RHSOutputGuards, RHSOutputSelected, RHSOutputEntry\#(predicateNames)
        <1>selected. \A probe \in probes :
            RHSOutputGuards[probe] <=> (RHSOutputSelected /\ RHSOutputFailsAt(placeAt(probe)))
            BY ONLY <1>coordinates, <1>prefix, <1>physical, <1>actualProbe, SMT DEF probePlaces
        <1>failedPlaces. \A place \in RHSOutputPhysicalNodeSlots :
            RHSOutputFailsAt(place) => place \in probePlaces
            BY ONLY <1>unprobed, <1>physical, SMT
        <1>sites. RHSOutputSelectedSubExpressions =
            {place \in RHSOutputPhysicalNodeSlots : RHSOutputSelected /\ RHSOutputFailsAt(place)}
            <2>member. \A place : place \in RHSOutputSelectedSubExpressions <=>
                (place \in RHSOutputPhysicalNodeSlots /\ RHSOutputSelected /\ RHSOutputFailsAt(place))
                BY ONLY <1>domains, <1>coordinates, <1>selected, <1>failedPlaces, SMT
                    DEF RHSOutputSelectedSubExpressions, RHSOutputFailureProbeSites, probePlaces, placeAt
            <2>. QED BY ONLY <2>member, SetExtensionality, SMT
        <1>actualAggregate. RHSOutputFailureSelected = (RHSOutputFailureProbeSites # {})
            BY ONLY SMT DEF RHSOutputFailureSelected, RHSOutputFailureProbeSites, RHSOutputGuards\#(aggregateName)\#(predicateNames)
        <1>reached. ~RHSOutputPasses <=>
            (\E row \in 1..RHSOutputCount : \E node \in 1..RHSOutputPlans[row].count : RHSOutputFailsAt(<<row, node>>))
            BY ONLY <1>inventory, <1>plans, RHSOutputUsesTheMachineIntegerDomain,
                RHSOutputInput!Rule!WholeGuardTableHasAnExactFirstFailureSite, SMT
                DEF RHSOutputPasses, RHSOutputFailsAt, RHSOutputCount
        <1>firstFailure. ~RHSOutputPasses <=>
            (\E place \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(place))
            <2>encode. ASSUME \E row \in 1..RHSOutputCount :
                                   \E node \in 1..RHSOutputPlans[row].count : RHSOutputFailsAt(<<row, node>>)
                       PROVE \E place \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(place)
                <3>row. PICK row \in 1..RHSOutputCount :
                    \E node \in 1..RHSOutputPlans[row].count : RHSOutputFailsAt(<<row, node>>)
                    BY ONLY (\E index \in 1..RHSOutputCount : \E node \in 1..RHSOutputPlans[index].count :
                                 RHSOutputFailsAt(<<index, node>>)), SMT
                <3>node. PICK node \in 1..RHSOutputPlans[row].count : RHSOutputFailsAt(<<row, node>>)
                    BY ONLY <3>row, SMT
                <3>slot. <<row, node>> \in RHSOutputPhysicalNodeSlots
                    BY ONLY <1>slotMember, <3>row, <3>node, SMT
                <3>. QED BY ONLY <3>slot, <3>node, Zenon
            <2>decode. ASSUME \E place \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(place)
                       PROVE \E row \in 1..RHSOutputCount :
                                 \E node \in 1..RHSOutputPlans[row].count : RHSOutputFailsAt(<<row, node>>)
                <3>slot. PICK place \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(place)
                    BY ONLY (\E site \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(site)), SMT
                <3>bounds. /\ place[1] \in 1..RHSOutputCount
                           /\ place[2] \in 1..RHSOutputPlans[place[1]].count
                    BY ONLY <3>slot, <1>slotBounds, SMT
                <3>same. RHSOutputFailsAt(<<place[1], place[2]>>)
                    BY ONLY <3>slot, SMT DEF RHSOutputFailsAt
                <3>nodeExists. \E node \in 1..RHSOutputPlans[place[1]].count : RHSOutputFailsAt(<<place[1], node>>)
                    BY ONLY <3>bounds, <3>same, Zenon
                <3>. QED BY ONLY <3>bounds, <3>nodeExists, Zenon
            <2>. QED BY ONLY <1>reached, <2>encode, <2>decode, SMT
        <1>aggregate. RHSOutputFailureSelected = (RHSOutputSelected /\ ~RHSOutputPasses)
            BY ONLY <1>actualAggregate, <1>firstFailure, <1>sites, SMT DEF RHSOutputSelectedSubExpressions
        <1>payloads. \A probe \in RHSOutputFailureProbeSites :
            LET place == RHSOutputProbePositions[probe]
                row == RHSOutputPlans[place[1]]
                terms == RHSOutputRaw.terms[place[1]]
            IN RHSOutputPayloads[probe] =
                [operation |-> "addition", operands |-> <<terms[row.left[place[2]]], terms[row.right[place[2]]]>>,
                 prefix |-> RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, place[1] - 1)]
            <2>. TAKE probe \in RHSOutputFailureProbeSites
            <2>. DEFINE place == placeAt(probe)
                        payload == RHSOutputPayloads[probe]
                        terms == RHSOutputRaw.terms[place[1]]
            <2>active. /\ probe \in probes /\ RHSOutputGuards[probe]
                BY ONLY <1>domains, (probe \in RHSOutputFailureProbeSites), SMT DEF RHSOutputFailureProbeSites
            <2>located. /\ place \in RHSOutputPhysicalNodeSlots
                         /\ place[1] \in DOMAIN RHSOutputPlans
                BY ONLY <1>coordinates, <2>active, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
                    DEF place, probePlaces, RHSOutputPhysicalNodeSlots, RHSOutputCount,
                        RHSOutputInput!Rule!SupportedAssignmentList
            <2>shape. payload = [operation |-> payload.operation, operands |-> payload.operands, prefix |-> payload.prefix]
                BY ONLY <2>active, SMT DEF probes, payload, RHSOutputPayloads, RHSOutputGuards, RHSOutputProbePositions
            <2>operation. payload.operation = "addition"
                BY ONLY <2>active, SMT DEF probes, payload, RHSOutputPayloads, RHSOutputGuards, RHSOutputProbePositions\#(operationNames)
            <2>operands. payload.operands =
                <<terms[RHSOutputNodeLeft[place[1]][place[2]]], terms[RHSOutputNodeRight[place[1]][place[2]]]>>
                BY ONLY <2>active, SMT DEF probes, place, placeAt, terms, payload, RHSOutputPayloads, RHSOutputGuards,
                    RHSOutputProbePositions, RHSOutputRaw, RHSOutputNodeLeft, RHSOutputNodeRight\#(operandNames)
            <2>prefix. payload.prefix = RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, place[1] - 1)
                BY ONLY <2>active, SMT DEF probes, place, placeAt, payload, RHSOutputPayloads, RHSOutputGuards,
                    RHSOutputProbePositions, RHSOutputRaw, RHSOutputInput!Rule!HistoryPrefix\#(prefixNames)
            <2>children. /\ RHSOutputPlans[place[1]].left = RHSOutputNodeLeft[place[1]]
                          /\ RHSOutputPlans[place[1]].right = RHSOutputNodeRight[place[1]]
                BY ONLY <2>located, SMT DEF RHSOutputPlans
            <2>. QED BY ONLY <2>shape, <2>operation, <2>operands, <2>prefix, <2>children, SMT
                DEF place, placeAt, payload, terms
        <1>. QED BY <1>advance, <1>aggregate, <1>sites, <1>payloads

        THEOREM RHSOutputStateSuppliesAssignmentBindings ==
            ASSUME RHSOutputStateType
            PROVE RHSOutputBefore \in RHSOutputInput!Rule!AssignmentBindings
        PROOF
        <1>keys. RHSOutputKeys = RHSOutputInput!MasterFields
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
        <1>. QED BY ONLY <1>keys, RHSOutputStateType, SMT
            DEF RHSOutputStateType, RHSOutputMin, RHSOutputMax,
                RHSOutputInput!Rule!AssignmentBindings, RHSOutputInput!Rule!AssignmentIntValues

        THEOREM ActualTLAActionObservesTheCertifiedAssignmentHistory ==
            ASSUME RHSOutputStateType, NEW history, RHSOutputSourceHistory(history)
            PROVE RHSOutputHistoryObservation(history)
        PROOF
        <1>shape. RHSOutputInput!Rule!SupportedAssignmentList(RHSOutputRows)
            BY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
        <1>inventory. RHSOutputInput!Rule!RenderedAssignmentInventory(RHSOutputRows, RHSOutputBefore, RHSOutputRaw)
            BY RHSOutputStateType, ActualRenderedTermsAndGuardsSupplyTheAssignmentInventory
        <1>history. /\ RHSOutputInput!Rule!RenderedAssignmentHistoryAt(RHSOutputRows, RHSOutputBefore, RHSOutputRaw, history, RHSOutputCount)
                    /\ RHSOutputInput!Rule!AssignmentPrefixMeaning(RHSOutputBefore, RHSOutputRows, history, RHSOutputCount)
            BY ONLY RHSOutputStateType, RHSOutputStateSuppliesAssignmentBindings, RHSOutputUsesTheMachineIntegerDomain,
                RHSOutputSourceHistory(history), <1>shape, <1>inventory,
                RHSOutputInput!Rule!PhysicalGuardedAssignmentTablesDetermineTheCompleteOutcome,
                RHSOutputInput!Rule!OrderedAssignmentHistoriesRetainTheExactFirstFailurePrefix, SMT
                DEF RHSOutputSourceHistory, RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
        <1>plans. RHSOutputRaw.plans = RHSOutputPlans
            BY ONLY SMT DEF RHSOutputRaw
        <1>reached. ~RHSOutputPasses <=>
            (\E index \in 1..RHSOutputCount : \E node \in 1..RHSOutputPlans[index].count : RHSOutputFailsAt(<<index, node>>))
            BY ONLY <1>shape, <1>inventory, <1>plans, RHSOutputUsesTheMachineIntegerDomain,
                RHSOutputInput!Rule!WholeGuardTableHasAnExactFirstFailureSite, SMT
                DEF RHSOutputPasses, RHSOutputFailsAt, RHSOutputCount
        <1>. DEFINE final == history[RHSOutputCount]
                    placeAt(probe) == RHSOutputProbePositions[probe]
                    observed(probe) ==
                        LET payload == RHSOutputPayloads[probe]
                        IN RHSOutputFailureEvent(placeAt(probe)[1], payload.operation, payload.operands, payload.prefix)
                    certified ==
                        [site |-> final.failure.site, target |-> RHSOutputRows[final.failure.site].target,
                         payload |-> final.failure.payload, completed |-> final.completed, before |-> final.failure.before]
        <1>failureAt. \A row \in 1..RHSOutputCount : \A node \in 1..RHSOutputPlans[row].count :
            RHSOutputFailsAt(<<row, node>>) =>
              /\ final.failure = RHSOutputInput!Rule!RenderedAssignmentFailure(RHSOutputRows, RHSOutputBefore, RHSOutputRaw, row, node)
              /\ final.completed = RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, row - 1)
              /\ final.failure # <<>>
            <2>. TAKE row \in 1..RHSOutputCount
            <2>. TAKE node \in 1..RHSOutputPlans[row].count
            <2>failing. ASSUME RHSOutputFailsAt(<<row, node>>)
                 PROVE /\ final.failure = RHSOutputInput!Rule!RenderedAssignmentFailure(RHSOutputRows, RHSOutputBefore, RHSOutputRaw, row, node)
                       /\ final.completed = RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, row - 1)
                       /\ final.failure # <<>>
                <3>projection. /\ final.failure = RHSOutputInput!Rule!RenderedAssignmentFailure(RHSOutputRows, RHSOutputBefore, RHSOutputRaw, row, node)
                               /\ final.completed = RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, row - 1)
                    BY ONLY <1>history, <1>plans, RHSOutputFailsAt(<<row, node>>),
                        (row \in 1..RHSOutputCount), (node \in 1..RHSOutputPlans[row].count), SMT
                        DEF final, RHSOutputFailsAt, RHSOutputInput!Rule!RenderedAssignmentHistoryAt
                <3>. QED BY ONLY <3>projection, SMT DEF RHSOutputInput!Rule!RenderedAssignmentFailure
            <2>. QED BY ONLY <2>failing, SMT
        <1>passed. RHSOutputPasses =>
            /\ final.failure = <<>>
            /\ final.completed = RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, RHSOutputCount)
            BY ONLY <1>history, SMT DEF final, RHSOutputPasses, RHSOutputInput!Rule!RenderedAssignmentHistoryAt
        <1>success. RHSOutputPasses <=> final.failure = <<>>
            BY ONLY <1>passed, <1>reached, <1>failureAt, SMT
        <1>roots. /\ DOMAIN RHSOutputRaw.roots = 1..RHSOutputCount
                   /\ Len(RHSOutputRaw.roots) = RHSOutputCount
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT DEF RHSOutputRaw
        <1>. DEFINE roots == RHSOutputRaw.roots
                    captureSlots == 1..RHSOutputCount
                    captureValues == {roots[index] : index \in captureSlots}
                    completePrefix == RHSOutputInput!Rule!HistoryPrefix(roots, RHSOutputCount)
        <1>rootsAreAFunction. roots \in [captureSlots -> captureValues]
            BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
                DEF roots, captureSlots, captureValues, RHSOutputRaw
        <1>fullPrefix. RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, RHSOutputCount) = RHSOutputRaw.roots
            <2>cells. \A index \in captureSlots : completePrefix[index] = roots[index]
                BY ONLY SMT DEF completePrefix, captureSlots, RHSOutputInput!Rule!HistoryPrefix
            <2>prefixIsAFunction. completePrefix \in [captureSlots -> captureValues]
                BY ONLY <1>rootsAreAFunction, SMT
                    DEF completePrefix, captureSlots, RHSOutputInput!Rule!HistoryPrefix
            <2>. QED BY ONLY <1>rootsAreAFunction, <2>prefixIsAFunction, <2>cells, SMT
                DEF roots, completePrefix
        <1>writes. RHSOutputPasses =>
            final.bindings =
                RHSOutputInput!Rule!CopyMaterializedState(RHSOutputKeys, RHSOutputBefore, RHSOutputRaw.roots, RHSOutputWriteRoutes)
            <2>. SUFFICES ASSUME RHSOutputPasses
                 PROVE final.bindings =
                     RHSOutputInput!Rule!CopyMaterializedState(RHSOutputKeys, RHSOutputBefore, RHSOutputRaw.roots, RHSOutputWriteRoutes)
                OBVIOUS
            <2>complete. final.completed = RHSOutputRaw.roots
                BY ONLY RHSOutputPasses, <1>passed, <1>fullPrefix, SMT
            <2>bindings. final.bindings = RHSOutputInput!Rule!CompletedAssignmentBindings(RHSOutputBefore, RHSOutputRows, final.completed)
                BY ONLY <1>history, SMT DEF final, RHSOutputInput!Rule!AssignmentPrefixMeaning
            <2>keys. RHSOutputKeys = RHSOutputInput!MasterFields
                BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
            <2>. QED BY ONLY <2>complete, <2>bindings, <2>keys, <1>roots,
                ActualRenderedWriteRoutesAreTheFinalAuthoredWriters, SMT DEF RHSOutputInput!Rule!CompletedAssignmentBindings
        <1>actualAdvance. \#(step.renderedName) <=> RHSOutputRawAdvance
            BY ONLY RHSOutputStateType, ActualEmittedActionUsesThePhysicalGuardTable
        <1>frame. \#(step.renderedName) <=> RHSOutputHistoryAdvance(history)
            BY ONLY <1>actualAdvance, <1>success, <1>writes, SMT DEF final, RHSOutputHistoryAdvance, RHSOutputRawAdvance

        <1>places. RHSOutputSelectedSubExpressions =
            {place \in RHSOutputPhysicalNodeSlots : RHSOutputSelected /\ RHSOutputFailsAt(place)}
            BY ONLY RHSOutputStateType, ActualEmittedActionUsesThePhysicalGuardTable
        <1>probeNonempty. (RHSOutputFailureProbeSites # {}) <=> (RHSOutputSelected /\ ~RHSOutputPasses)
            <2>image. (RHSOutputFailureProbeSites # {}) <=> (RHSOutputSelectedSubExpressions # {})
                BY ONLY SMT DEF RHSOutputSelectedSubExpressions
            <2>slots. (\E place \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(place)) <=>
                (\E row \in 1..RHSOutputCount : \E node \in 1..RHSOutputPlans[row].count : RHSOutputFailsAt(<<row, node>>))
                BY ONLY SMT DEF RHSOutputPhysicalNodeSlots
            <2>selection. (RHSOutputSelectedSubExpressions # {}) <=>
                (RHSOutputSelected /\ \E place \in RHSOutputPhysicalNodeSlots : RHSOutputFailsAt(place))
                BY ONLY <1>places, SMT
            <2>. QED BY ONLY <2>image, <2>slots, <2>selection, <1>reached, SMT
        <1>probeValue. \A probe \in RHSOutputFailureProbeSites : observed(probe) = certified
            <2>. TAKE probe \in RHSOutputFailureProbeSites
            <2>. DEFINE place == placeAt(probe)
                        row == place[1]
                        node == place[2]
                        plan == RHSOutputPlans[row]
                        terms == RHSOutputRaw.terms[row]
                        prefix == RHSOutputInput!Rule!HistoryPrefix(RHSOutputRaw.roots, row - 1)
                        operands == <<terms[plan.left[node]], terms[plan.right[node]]>>
            <2>slot. /\ place \in RHSOutputPhysicalNodeSlots /\ RHSOutputFailsAt(place)
                BY ONLY <1>places, (probe \in RHSOutputFailureProbeSites), SMT
                    DEF place, placeAt, RHSOutputSelectedSubExpressions
            <2>coordinate. /\ row \in 1..RHSOutputCount /\ node \in 1..plan.count /\ place = <<row, node>>
                BY ONLY <2>slot, SMT DEF row, node, plan, RHSOutputPhysicalNodeSlots
            <2>history. /\ final.failure = RHSOutputInput!Rule!RenderedAssignmentFailure(RHSOutputRows, RHSOutputBefore, RHSOutputRaw, row, node)
                         /\ final.completed = prefix
                BY ONLY <2>slot, <2>coordinate, <1>failureAt, SMT DEF prefix, plan
            <2>physicalPayload. RHSOutputPayloads[probe] =
                [operation |-> "addition", operands |-> operands, prefix |-> prefix]
                BY ONLY RHSOutputStateType, ActualEmittedActionUsesThePhysicalGuardTable, (probe \in RHSOutputFailureProbeSites), SMT
                    DEF place, placeAt, row, node, plan, terms, prefix, operands
            <2>historyPayload. final.failure =
                [before |-> RHSOutputInput!Rule!CompletedAssignmentBindings(RHSOutputBefore, RHSOutputRows, prefix),
                 site |-> row, payload |-> <<"integerOverflow", "addition", operands>>]
                BY ONLY <2>history, <1>plans, SMT DEF plan, terms, prefix, operands,
                    RHSOutputInput!Rule!RenderedAssignmentFailure, RHSOutputInput!Rule!RenderedTermOverflow,
                    RHSOutputInput!Rule!GeneratedOverflow
            <2>. QED BY ONLY <2>history, <2>historyPayload, <2>physicalPayload, SMT
                DEF observed, certified, row, place, RHSOutputFailureEvent
        <1>actualImage. RHSOutputActualFailures = {observed(probe) : probe \in RHSOutputFailureProbeSites}
            BY ONLY SMT DEF observed, placeAt, RHSOutputActualFailures
        <1>failure. RHSOutputActualFailures = RHSOutputHistoryFailures(history)
            <2>actual. RHSOutputActualFailures = IF RHSOutputFailureProbeSites # {} THEN {certified} ELSE {}
                <3>empty. CASE RHSOutputFailureProbeSites = {}
                    <4>none. \A event : event \notin RHSOutputActualFailures
                        BY ONLY <3>empty, <1>actualImage, SMT
                    <4>emptyImage. RHSOutputActualFailures = {}
                        <5>membership. \A event : (event \in RHSOutputActualFailures) <=> (event \in {})
                            BY ONLY <4>none, SMT
                        <5>. QED BY ONLY <5>membership, SetExtensionality, Zenon
                    <4>. QED BY ONLY <3>empty, <4>emptyImage, IsaM("simp")
                <3>active. CASE RHSOutputFailureProbeSites # {}
                    <4>probe. PICK probe \in RHSOutputFailureProbeSites : TRUE
                        BY ONLY <3>active, SMT
                    <4>includes. certified \in RHSOutputActualFailures
                        BY ONLY <4>probe, <1>actualImage, <1>probeValue, SMT
                    <4>only. \A event \in RHSOutputActualFailures : event = certified
                        <5>. TAKE event \in RHSOutputActualFailures
                        <5>origin. PICK other \in RHSOutputFailureProbeSites : event = observed(other)
                            BY ONLY <1>actualImage, (event \in RHSOutputActualFailures), SMT
                        <5>. QED BY ONLY <5>origin, <1>probeValue, SMT
                    <4>singletonImage. RHSOutputActualFailures = {certified}
                        <5>membership. \A event : (event \in RHSOutputActualFailures) <=> (event \in {certified})
                            BY ONLY <4>includes, <4>only, SMT
                        <5>. QED BY ONLY <5>membership, SetExtensionality, Zenon
                    <4>. QED BY ONLY <3>active, <4>singletonImage, IsaM("simp")
                <3>. QED BY ONLY <3>empty, <3>active
            <2>source. RHSOutputHistoryFailures(history) =
                IF RHSOutputSelected /\ final.failure # <<>> THEN {certified} ELSE {}
                BY ONLY DEF RHSOutputHistoryFailures, final, certified
            <2>. QED BY ONLY <2>actual, <2>source, <1>probeNonempty, <1>success, SMT
        <1>aggregate. RHSOutputFailureSelected = (RHSOutputActualFailures # {})
            <2>emitted. RHSOutputFailureSelected = (RHSOutputSelected /\ ~RHSOutputPasses)
                BY ONLY RHSOutputStateType, ActualEmittedActionUsesThePhysicalGuardTable
            <2>nonempty. (RHSOutputActualFailures # {}) <=> (RHSOutputFailureProbeSites # {})
                BY ONLY <1>actualImage, SMT
            <2>. QED BY ONLY <2>emitted, <2>nonempty, <1>probeNonempty, SMT
        \#(routeProof)
        <1>. QED BY ONLY <1>frame, <1>failure, <1>aggregate, \#(routeFact) DEF RHSOutputHistoryObservation

        THEOREM ActualTLAActionHasACertifiedAssignmentHistory ==
            ASSUME RHSOutputStateType
            PROVE \E history :
                /\ RHSOutputSourceHistory(history)
                /\ RHSOutputGeneratedHistory(history)
                /\ RHSOutputHistoryObservation(history)
        PROOF
        <1>history. PICK history : RHSOutputSourceHistory(history) /\ RHSOutputGeneratedHistory(history)
            BY ONLY RHSOutputStateType, RHSOutputStateSuppliesAssignmentBindings, RHSOutputUsesTheMachineIntegerDomain,
                RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory,
                RHSOutputInput!Rule!CertifiedOrderedAssignmentListConstructsCompleteActionOutcome, SMT
                DEF RHSOutputSourceHistory, RHSOutputGeneratedHistory
        <1>observed. RHSOutputHistoryObservation(history)
            BY RHSOutputStateType, <1>history, ActualTLAActionObservesTheCertifiedAssignmentHistory
        <1>. WITNESS history
        <1>. QED BY <1>history, <1>observed

        ====

        """#
        return (name, Data(proof.utf8), evidence.aggregate)
    }

    private static func controlDestination(in body: CompiledActionExpr, for counter: VariableID) -> ControlLocationID? {
        var pending = [body]
        var destination: ControlLocationID?
        while let action = pending.popLast() {
            switch action {
            case .and(let left, let right):
                pending.append(right)
                pending.append(left)
            case .define(_, _, let continuation):
                pending.append(continuation)
            case .assign(let id, let value) where id == counter:
                guard destination == nil, value.resultType == .controlLocation, value.children.isEmpty,
                      case .controlLocation(let label) = value.operation else { return nil }
                destination = label
            case .unchanged(let id) where id == counter:
                return nil
            case .existsAction, .ifElse, .or:
                return nil
            default:
                break
            }
        }
        return destination
    }

    private static func lookup(_ roots: [CompiledVariableLayout], primed: Bool) -> String {
        let prime = primed ? "'" : ""
        let choices = roots.dropLast().map {
            "key = \(TLAValue.string($0.declaration.name)) -> \($0.formalName)\(prime)"
        }
        let fallback = roots.last.map { $0.formalName + prime } ?? "FALSE"
        return choices.isEmpty ? fallback : "CASE " + choices.joined(separator: " [] ") + " [] OTHER -> " + fallback
    }

    private static func formalIdentifier(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z_][A-Za-z_0-9]*$", options: .regularExpression) != nil
    }
}

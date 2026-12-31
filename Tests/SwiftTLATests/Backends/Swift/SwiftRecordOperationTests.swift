import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct SwiftRecordOperationTests {
    @Test("Swift constructors retain their nominal type through saved values and both emitters")
    func preservesConstructorIdentity() throws {
        let model = try swiftRecordModel()
        let variable = try #require(model.program.layout.variables.first { $0.declaration.name == "packet" })
        let expected = CompiledValueType.nominalRecord("Packet", [
            .init(name: "count", type: .int), .init(name: "ready", type: .bool)
        ])
        #expect(model.program.variableTypes[variable.id] == expected)
        let checked = try checkedModel(source: swiftRecordSource(), declaration: "RecordMachine")
        let packet = try #require(checked.fields.firstIndex { $0.name.swift == "packet" })
        let recordType = checked.fields[packet].type
        guard case .record(let schema) = recordType,
              case .value(let initial) = checked.fields[packet].start,
              case .record(let initialFields) = initial.kind else {
            Issue.record("Expected the nominal Packet constructor at initialization")
            return
        }
        #expect(schema.name == "Packet")
        #expect(schema.fields.map(\.name) == ["count", "ready"])
        #expect(schema.fields.map(\.type) == [.int, .bool])
        #expect(initial.type == recordType)
        #expect(initialFields.map(\.kind) == [.int(0), .bool(false)])
        let process = try #require(checked.processes.first)
        try #require(process.steps.count == 1)
        let advanceIndex = try #require(process.steps.first)
        let advance = checked.actions[advanceIndex]
        #expect(advance.name.swift == "advance")
        try #require(advance.body.count == 4)
        guard case .local(let saved, let original, _) = advance.body[1],
              case .assign(let destination, let constructor, _) = advance.body[2],
              case .record(let arguments) = constructor.kind,
              arguments.count == 2,
              case .apply(.intAdd, let operands) = arguments[0].kind,
              operands.count == 2,
              case .recordField(let savedRead, let field) = operands[0].kind else {
            Issue.record("Expected the saved Packet and its ordered constructor write")
            return
        }
        #expect(checked.locals[saved.index].name.swift == "saved")
        #expect(checked.locals[saved.index].type == recordType)
        #expect(original.kind == .field(.init(packet)))
        #expect(original.type == recordType)
        #expect(destination.index == packet && constructor.type == recordType)
        #expect(savedRead.kind == .local(saved) && savedRead.type == recordType)
        #expect(field == 0 && operands[1].kind == .int(1))
        #expect(arguments[1].kind == .bool(true))
        var emitter = SwiftEmitter(model: model)
        let members = try emitter.machineMembers()
        #expect(!members.flatMap { recordShapes(in: $0) }.contains(["count", "ready"]))
        let swift = members.map(\.description).joined(separator: "\n")
        #expect(!swift.contains(".compile("))
        let formal = try CheckedTurn(source: swiftRecordSource(), declaration: "RecordMachine").bundle.tla
        #expect(formal.contains("count |->"))
        #expect(formal.contains("ready |->"))
        #expect(!formal.contains("RecordMachine.Packet"))

        // A fixed choice among records keeps the records' nominal type.
        for predicate in ["candidate in candidate.count == 2", "$0.count == 2"] {
            do {
                let replacement = "#choose(from: Set([Packet(count: 1, ready: false), Packet(count: 2, ready: false)])) { \(predicate) }"
                let selected = try swiftRecordModel(replacement: replacement)
                let variable = try #require(selected.program.layout.variables.first { $0.declaration.name == "packet" })
                #expect(selected.program.variableTypes[variable.id] == expected)
                let selectedChecked = try checkedModel(source: swiftRecordSource(replacement: replacement), declaration: "RecordMachine")
                let selectedPacket = try #require(selectedChecked.fields.firstIndex { $0.name.swift == "packet" })
                #expect(selectedChecked.fields[selectedPacket].type == recordType)
                let selectedProcess = try #require(selectedChecked.processes.first)
                let stepIndex = try #require(selectedProcess.steps.first)
                let step = selectedChecked.actions[stepIndex]
                try #require(step.body.count == 4)
                guard case .assign(let fieldID, let choice, _) = step.body[2],
                      case .quantified(.choose, let candidate, let collection, let condition) = choice.kind,
                      case .setLiteral(let records) = collection.kind,
                      case .apply(.equal, let reads) = condition.kind,
                      reads.count == 2,
                      case .recordField(let selectedRead, let selectedField) = reads[0].kind else {
                    Issue.record("Expected a typed Packet choice and its bound predicate")
                    continue
                }
                #expect(fieldID.index == selectedPacket && choice.type == recordType)
                #expect(records.count == 2 && records.allSatisfy { $0.type == recordType })
                #expect(selectedChecked.locals[candidate.index].type == recordType)
                #expect(selectedRead.kind == .local(candidate) && selectedRead.type == recordType)
                #expect(selectedField == 0 && reads[1].kind == .int(2))
                var selectedEmitter = SwiftEmitter(model: selected)
                #expect(try !selectedEmitter.machineMembers().isEmpty)
            } catch {
                Issue.record("\(predicate): \(error)")
            }
        }
    }

    @Test("Swift refuses record constructors with wrong identities, fields, and field types")
    func rejectsInvalidConstructors() throws {
        let source = "import SwiftTLA\nimport SwiftTLAMacros\n" + swiftRecordSource()
        try checkRecordWrites(model: source, setup: """
            typealias Packet = RecordMachine.Packet
            typealias Other = RecordMachine.Other
            var packet = Packet(count: 0, ready: false)
            packet = Packet(count: 1, ready: true)
            """, writes: [
                ("packet = Other(count: 1, ready: true)", ["cannot assign value of type", "Other", "Packet"]),
                ("packet = Packet(count: true, ready: true)", ["cannot convert value of type 'Bool'", "type 'Int'"]),
                ("packet = Packet(count: 1)", ["missing argument for parameter 'ready'"]),
                ("packet = Packet(count: 1, ready: true, extra: 2)", ["extra argument 'extra'"]),
                ("packet = Packet(count: 1, count: 2, ready: true)", ["extra argument 'count'"])
            ])
    }
}

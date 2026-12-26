import Foundation
import Testing
@testable import UpstreamParity

struct PrintedValueEvidenceTests {
    @Test("printed TLC values require complete, typed records")
    func rejectsIncompleteOrChangedOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("evaluations.bin")
        var complete = Data("STLAOUT1".utf8)
        complete.append(1)
        for printed in [#"<<1, 3>>"#, #"<<1, 3>>  "two  spaces""#] {
            let value = Array(printed.utf8)
            complete.append(1)
            complete.append(contentsOf: [0, 0, 0, UInt8(value.count)])
            complete.append(contentsOf: value)
        }
        complete.append(contentsOf: [2, 0, 0, 0, 0, 0, 0, 0, 2])
        try complete.write(to: output)

        let captured = try TLCEvaluationOutput(reading: output)
        let tuple = CanonicalValue.tuple([.integer(1), .integer(3)])
        #expect(captured.prints == [.value(tuple), .returning(tuple, .string("two  spaces"))])

        try Data(complete.dropLast(9)).write(to: output)
        #expect(throws: TLCEvaluationOutputError.malformed("missing completion footer")) {
            try TLCEvaluationOutput(reading: output)
        }

        complete[complete.count - 1] = 1
        try complete.write(to: output)
        #expect(throws: TLCEvaluationOutputError.malformed("completion footer")) {
            try TLCEvaluationOutput(reading: output)
        }
    }

    @Test("a record that TLC wraps across lines keeps its field names")
    func wrappedRecordFieldNames() throws {
        let printed = try TLCValueParser.parsePrint("[ label |-> \"x\",\n  record |-> [a |-> 1] ]  TRUE")
        #expect(printed == .returning(.record(["label": .string("x"), "record": .record(["a": .integer(1)])]), .boolean(true)))
        #expect(throws: TLCGraphEventError.self) { try TLCValueParser.parsePrint("[ la bel |-> 1 ]") }
    }
}

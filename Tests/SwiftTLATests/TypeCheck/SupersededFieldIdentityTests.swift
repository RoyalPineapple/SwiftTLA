import SwiftTLACheckedModel
import Testing

struct SupersededFieldIdentityTests {
    @Test("The checked action reads the second of two equal writes to one field")
    func readsLatestWrite() throws {
        let source = """
            @TLAModel struct RepeatedField {
                private(set) var value: Int = 0
                private(set) var result: Int = 0

                @Action mutating func advance() {
                    value = 7
                    value = 7
                    result = value + 1
                }
            }
            """
        let checked = try checkedModel(source: source, declaration: "RepeatedField")
        let value = try #require(checked.fields.firstIndex { $0.name.swift == "value" })
        let result = try #require(checked.fields.firstIndex { $0.name.swift == "result" })
        let advance = try #require(checked.actions.first { $0.name.swift == "advance" })
        let writes = advance.body.compactMap { statement -> (target: Int, value: SwiftTLACheckedModel.Expr)? in
            guard case .assign(let field, let written, _) = statement else { return nil }
            return (field.index, written)
        }
        try #require(writes.count == 3)
        #expect(writes.map(\.target) == [value, value, result])
        #expect(writes.prefix(2).map(\.value.kind) == [.int(7), .int(7)])
        guard case .apply(.intAdd, let operands) = writes[2].value.kind else {
            Issue.record("Expected result to add one to value")
            return
        }
        // The sum reads value as the writes before it left it.
        #expect(operands.map(\.kind) == [.field(.init(value)), .int(1)])
    }
}

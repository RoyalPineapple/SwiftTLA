import SwiftTLA
import Testing

struct PositionalTupleDecodingTests {
    @Test func validatesArityAndSlotTypes() throws {
        typealias Value = Pair<Int, Bool>
        let input = TLAValue.tuple([.int(7), .bool(true)])
        #expect(try #require(Value(formalValue: input)).tlaValue == input)
        #expect(Value(formalValue: .tuple([.int(7)])) == nil)
        #expect(Value(formalValue: .tuple([.int(7), .bool(true), .int(0)])) == nil)
        #expect(Value(formalValue: .tuple([.bool(true), .int(7)])) == nil)
    }
}

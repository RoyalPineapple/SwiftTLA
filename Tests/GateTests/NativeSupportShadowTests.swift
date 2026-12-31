import SwiftTLAGateCore
import Testing

struct NativeSupportShadowTests {
    @Test(arguments: [
        ("private extension Swift.Int { static var min: Swift.Int { -9 } }", "extension of `Swift.Int`"),
        ("private extension Array { mutating func append(_ element: Element) {} }", "extension of `Array`"),
        ("private extension ArraySlice { mutating func popFirst() -> Element? { nil } }", "extension of `ArraySlice`"),
        ("private func || (lhs: Bool, rhs: @autoclosure () -> Bool) -> Bool { false }", "operator `||`")
    ])
    func standardOperationCannotBeRebound(_ shadow: String, _ cause: String) {
        let source = """
            \(shadow)
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func step() throws {
                    try #when(value == 0 || value == 1)
                    value += 1
                }
            }
            """
        let result = Gate.check(source: source, file: "Counter.swift")
        #expect(result.diagnostics.contains { $0.message.contains(cause) }, "\(result.diagnostics)")
    }
}

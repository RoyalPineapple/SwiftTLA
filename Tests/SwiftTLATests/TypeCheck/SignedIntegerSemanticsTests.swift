import SwiftTLAExport
import SwiftTLACompilerSupport
import Foundation
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftParser
import SwiftSyntax
import Testing

@Suite struct SignedIntegerSemanticsTests {
    @Test("large machine integers use small TLA literals in scalar and nested values")
    func largeIntegerRendering() throws {
        let minimum = "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)"
        let maximum = "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)"
        #expect(TLAValue.int(.min).description == minimum)
        #expect(TLAValue.int(.max).description == maximum)
        #expect(TLAValue.int(2_147_483_648).description == "(2 * 1000000000 + 147483648)")
        #expect(TLAValue.int(-2_147_483_648).description == "(-2 * 1000000000 - 147483648)")
        #expect(TLAValue.tuple([.int(.min), .int(Int.max)]).description == "<<\(minimum), \(maximum)>>")
        #expect(TLAValue.set([.int(.min)]).description == "{\(minimum)}")
        let radixBoundaries: [(Int, String)] = [
            (.min, minimum),
            (.max, maximum),
            (0, "0"),
            (1_000_000_000, "1000000000"),
            (-1_000_000_000, "-1000000000"),
            (-2_000_000_000, "(-2 * 1000000000 + 0)"),
            (-2_000_000_001, "(-2 * 1000000000 - 1)"),
            (1_000_000_000_000_000_000, "(1000000000 * 1000000000 + 0)"),
            (1_000_000_000_000_000_001, "(1000000000 * 1000000000 + 1)"),
            (1_000_000_000_999_999_999, "(1000000000 * 1000000000 + 999999999)"),
            (1_000_000_001_000_000_000, "((1 * 1000000000 + 1) * 1000000000 + 0)"),
            (-1_000_000_000_000_000_000, "(-1000000000 * 1000000000 + 0)"),
            (-1_000_000_000_000_000_001, "(-1000000000 * 1000000000 - 1)")
        ]
        func expectedConfiguredWord(_ value: Int) -> String {
            var high = value
            var low: [Int] = []
            for _ in 0..<3 {
                let (quotient, remainder) = high.quotientAndRemainder(dividingBy: 65_536)
                low.append(remainder < 0 ? remainder + 65_536 : remainder)
                high = remainder < 0 ? quotient - 1 : quotient
            }
            let limbs = ([high] + low.reversed()).map(String.init).joined(separator: ", ")
            return "<<\"__SwiftTLA_UTF8_V1__INT64\", \(limbs)>>"
        }
        for (value, expected) in radixBoundaries {
            #expect(TLAValue.int(value).description == expected)
            do {
                let rendered = try checkedModel(source: """
                    @TLAModel struct MinimumIntegerLiteral {
                        private(set) var minimum: Int = \(value)
                    }
                    """, declaration: "MinimumIntegerLiteral").exported().tla
                let scalar = Int32(exactly: value) == nil ? expectedConfiguredWord(value) : String(value)
                let assignment = "Init == minimum = \(scalar)"
                #expect(rendered.split(separator: "\n").contains(Substring(assignment)))
            } catch {
                Issue.record("A valid signed literal \(value) failed its emitted-output check: \(error)")
            }
            if value < 0, value != .min {
                // The generated machine of an authored struct whose stored state starts at the literal.
                let model = try CompiledModel(fixtureSource: """
                @TLAModel
                struct MinimumIntegerLiteral {
                    private(set) var minimum: Int = \(value)
                }
                """, declarationNamed: "MinimumIntegerLiteral")
                func initialStates(in node: Syntax) -> FunctionDeclSyntax? {
                    if let function = node.as(FunctionDeclSyntax.self), function.name.text == "_initialStates" {
                        return function
                    }
                    for child in node.children(viewMode: .sourceAccurate) {
                        if let found = initialStates(in: child) { return found }
                    }
                    return nil
                }
                let declaration = try #require(try model.nativeMembers().compactMap { initialStates(in: Syntax($0)) }.first)
                try #require(!declaration.hasError)
                // Swift evaluates the signed default once in the authored initializer.
                let start = declaration.description.replacingOccurrences(of: "`", with: "")
                #expect(start.components(separatedBy: "MinimumIntegerLiteral()").count == 2)
                #expect(start.contains("SwiftTLA._appendNativeOutcome(&result, _model)"))
                #expect(!start.contains(String(value)))
            }
        }
    }
}

import Foundation
import Testing

@Suite("Generated refinement contracts")
struct GeneratedRefinementContractTests {
    @Test("Every abstract generated state member requires a mapping")
    func missingAbstractStateMappingFailsCompilation() throws {
        let name = "InvalidGeneratedRefinementMapping"
        let file = "\(name).swift"
        let input = packageRoot().appendingPathComponent("Tests/Fixtures/ExternalConsumerContracts/Sources/\(name)/\(file)")
        let source = try String(contentsOf: input, encoding: .utf8)
        let call = "AbstractValueModel()"
        let line = try #require(source.split(separator: "\n", omittingEmptySubsequences: false)
            .firstIndex { $0.contains(call) }) + 1

        let complete = source.replacingOccurrences(of: call, with: "AbstractValueModel(value: count)")
        let accepted = try runGateOnly(files: [(file, complete)])
        try #require(accepted.status == 0, "\(accepted.output)")

        let rejected = try runGateOnly(files: [(file, source)])
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.split(whereSeparator: \.isNewline).contains {
            $0.contains("\(file):\(line):") && $0.contains(
                ": error: Give every setting and state property of `AbstractValueModel`, by name, in the order declared: `AbstractValueModel(value:)`.")
        }, "\(rejected.output)")
    }
}

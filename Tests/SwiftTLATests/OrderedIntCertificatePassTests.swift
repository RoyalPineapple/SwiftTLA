import SwiftTLA
import Testing
@testable import UpstreamParity

struct OrderedIntCertificatePassTests {
    @Test("The driver copies full signed literal payloads through configured word columns")
    func preservesSignedLiteralLimits() throws {
        for value in [Int.min, Int.max, Int(Int32.max) + 1] {
            let result = try OrderedIntCertificatePass.certificate(.value(.int(value)), reads: [])
            let completed = try #require(result)
            #expect(completed.certificate.source == [.literal(value)])
            #expect(completed.certificate.nodes == [.literal(value)])
            #expect(completed.certificate.origins == [1])
            #expect(completed.certificate.indices == [1])
            let bundle = try compiledFixture(OrderedIntCertificatePass.self, in: "../../Sources/UpstreamParity/CompilerPasses/OrderedIntTraversalPass.swift").render(configuration: completed.configuration).tlaBundle
            let configuration = try #require(bundle.root.cfg)
            Attachment.record(Array(bundle.root.tla.utf8), named: "Wide-\(value)-\(bundle.root.name).tla")
            Attachment.record(Array(configuration.utf8), named: "Wide-\(value)-\(bundle.root.name).cfg")
        }
    }

    @Test("The generated driver returns all four arrays with distinct equal-read occurrences")
    func preservesRepeatedOccurrences() throws {
        let read = StateExpr.variable("x")
        let tree = StateExpr.add(.add(read, .value(.int(7))), read)
        let expected = try #require(StraightLineAssignmentCheck.orderedIntCertificate(tree, reads: ["x"]))
        let returned = try OrderedIntCertificatePass.certificate(tree, reads: ["x"])
        let actualRun = try #require(returned)
        let actual = actualRun.certificate
        #expect(actual.source == expected.source)
        #expect(actual.nodes == expected.nodes)
        #expect(actual.origins == expected.origins)
        #expect(actual.indices == expected.indices)
        let source = try InitialFailureEvidence.sourceSyntaxView(actual)
        let reference = try InitialFailureEvidence.sourceSyntaxView(expected)
        #expect(source.origins == reference.origins)
        let reads = actual.nodes.indices.filter { actual.nodes[$0] == .read("x") }
        try #require(reads.count == 2)
        var origins = actual.origins
        origins[reads[1]] = origins[reads[0]]
        let mutant = StraightLineAssignmentCheck.OrderedIntCertificate(source: actual.source, nodes: actual.nodes,
            origins: origins, indices: actual.indices)
        let mutated = try InitialFailureEvidence.sourceSyntaxView(mutant)
        #expect(mutated.origins != reference.origins)
        let bundle = try compiledFixture(OrderedIntCertificatePass.self, in: "../../Sources/UpstreamParity/CompilerPasses/OrderedIntTraversalPass.swift").render(configuration: actualRun.configuration).tlaBundle
        let config = try #require(bundle.root.cfg)
        Attachment.record(Array(bundle.root.tla.utf8), named: "\(bundle.root.name).tla")
        Attachment.record(Array(config.utf8), named: "\(bundle.root.name).cfg")
        let observation = """
        ---- MODULE OrderedIntCertificateTerminal ----
        EXTENDS Integers

        DriverSource == \(source.view)
        DriverNodes == <<\(source.nodes.joined(separator: ", "))>>
        DriverOrigins == \(source.origins)
        DriverInverse == \(source.indices)
        DriverRepeatedOriginMutant == \(mutated.origins)

        ====
        """
        Attachment.record(Array(observation.utf8), named: "OrderedIntCertificateTerminal.tla")
        #expect(try OrderedIntCertificatePass.certificate(tree, reads: []) == nil)
    }
}

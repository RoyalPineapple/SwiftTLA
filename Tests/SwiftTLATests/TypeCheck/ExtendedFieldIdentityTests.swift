import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("The live macro agrees with nested arithmetic, comparisons and lazy reads")
    func nestedOperandClient() throws {
        let run = try runExternalGeneratedConsumer(files: [
            ("Model.swift", NestedFieldIdentityFixtures.model),
            ("Client.swift", NestedFieldIdentityFixtures.client)
        ])
        try #require(run.status == 0, "\(run.output)")
        #expect(run.output.contains("Nested operands matched two starts and six commits"))
    }

    @Test("The signed and wide formal probe sources produce the same outcomes through native send and checking")
    func nestedProbeClients() throws {
        let fixtures = NestedFieldIdentityProbeFixtures.self
        let result = try runExternalGeneratedConsumer(files: [
            ("Signed.swift", fixtures.signedModel), ("Wide.swift", fixtures.wideModel), ("Client.swift", fixtures.client)
        ])
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.split(whereSeparator: \.isNewline).map(String.init) == [
            "signed: two starts, six commits",
            "wide: two starts, two commits"
        ])
    }

    // The machine runs the author's compiled methods, so a same-module overload changes it too. The attached macro
    // cannot see an extension in another file; the whole-file reader rejects one in the model's file.
    @Test("The live macro removes and appends the selected values",
          arguments: [false])
    func removalAndAppendClient(hostile: Bool) throws {
        let fixture = CollectionFieldIdentityFixtures.self
        var sources = [("Model.swift", fixture.model), ("Client.swift", fixture.client)]
        if hostile { sources.append(("Overloads.swift", fixture.overloads)) }
        let run = try runExternalGeneratedConsumer(files: sources)
        try #require(run.status == 0, "\(run.output)")
        let expected = hostile ? "host [1, 4] [2, 2, 42]" : "host [4] [2, 2, 2]"
        #expect(run.output.split(whereSeparator: \.isNewline).map(String.init) == [
            expected, "Collection outcomes matched two starts and four commits"
        ])
    }
}

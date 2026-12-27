import Foundation
@testable import SwiftTLA
import Testing

struct RecordedInitialStateTests {
    private struct Recorder: CheckSiteRecorder {
        let directory: URL
        func beginSearch(retaining: Bool) -> URL? { retaining ? directory : nil }
        func source(_ id: Int) {}
        func site(_ phase: String) {}
        func action(_ value: (any Sendable)?, at source: Int) {}
        func fairness(_ names: [String]) {}
        func temporal(_ property: any Sendable, at id: Int?) {}
    }

    @Test("The selected root uses its recorded bindings even when the ordinal exceeds the admitted count")
    func selectedReceipt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = try DividingStartModel.Machine.makeMachine(.init(divisor: 1, quotient: 1, steps: 0))
        try CheckBreadcrumbs.$current.withValue(Recorder(directory: directory)) {
            var discovery = Discovery.Writer(maximumStates: 1, directory: CheckBreadcrumbs.current?.beginSearch(retaining: true))
            try discovery.append(id: 0, source: nil, slot: 0, occurrence: 2, machine: root, action: nil)
        }
        let path = try DiscoveryReceipt.path(in: directory, source: 0)
        let bytes = try PropertyListEncoder().encode(path)
        let recorded = try PropertyListDecoder().decode([DiscoveryReceipt].self, from: bytes)
        let first = try #require(recorded.first)
        #expect(first.occurrence == 2)
        let saved = try #require(try first.start)
        let expected = try root.formalProjection(of: root.snapshot)
        #expect(saved == expected)
        let selected = try #require(try DividingStartModel.Machine._recordedInitial(saved))
        #expect(selected.snapshot == root.snapshot)
    }

    @Test("Recovery selects one typed start even when a sibling divides by zero")
    func selectedOnly() throws {
        typealias Machine = DividingStartModel.Machine
        var root = try Machine.makeMachine(.init(divisor: 1, quotient: 1, steps: 0))
        let saved = try root.formalProjection(of: root.snapshot)
        let selected = try #require(try Machine._recordedInitial(saved))
        #expect(selected.snapshot == root.snapshot)
        #expect(try Machine._recordedInitial(.init(validating: [])) == nil)

        try root.step(.step)
        let later = try root.formalProjection(of: root.snapshot)
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Machine._recordedInitial(later) }
    }
}

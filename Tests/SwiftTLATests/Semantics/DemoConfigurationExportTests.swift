import Foundation
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

/// The demo tests check typed Swift projections. Check the same names and values at the TLC boundary.
struct DemoConfigurationExportTests {
    private func export(_ path: String, settings: [String: String]) throws -> CheckedGraphSpecification {
        let file = packageRoot().appendingPathComponent("Demo/ApplePlatformDemo/Sources/\(path).swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path, values: settings)
        return try CheckedGraphSpecification(result: result, declaration: file.deletingPathExtension().lastPathComponent)
    }

    @Test(arguments: [2, 8])
    func cameraLimits(attempts: Int) throws {
        let rendered = try export("AVPipeline/CameraWorkflow", settings: ["attemptLimit": String(attempts), "mediaLimit": "2"])
        let lines = rendered.tlaBundle.cfg.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.contains("CONSTANT attemptLimit = \(attempts)"))
        #expect(lines.contains("CONSTANT mediaLimit = 2"))
    }

    @Test(arguments: [true, false])
    func ticketPolicy(reserve: Bool) throws {
        let rendered = try export("TicketBooking/TicketOffice", settings: ["reserveFirst": String(reserve)])
        #expect(rendered.invariantNames.contains("oneSeat"))
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT oneSeat"))
        #expect(rendered.tlaBundle.cfg.contains("CONSTANT reserveFirst = " + (reserve ? "TRUE" : "FALSE")))
    }
}

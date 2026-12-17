import Foundation
import SwiftTLA
import SwiftTLABuildChecks
import TicketBooking

public enum TicketOfficeCheckCommand {
    private struct Input: Decodable {
        let runID: String
        let reserveFirst: Bool
        let property: String
        let expectation: ValidationExpectation
        let maximumStates: Int
        let timeoutSeconds: Double
        let comparison: NativeStateComparison
        let strict: Bool
        let toolVersions: [String: String]
        let manifest: String?
        let cacheDirectory: String?
        let stagingDirectory: String?
        let fresh: Bool
    }

    private struct Output: Encodable {
        let receipt: BuildCheckReceipt
        let source: BuildCheckCacheResult.Source
        let severity: BuildCheckSeverity
        let stagedEntry: String?
    }

    private enum InputError: Error, CustomStringConvertible {
        case unknownProperty(String)

        var description: String {
            switch self {
            case let .unknownProperty(name): "Ticket Office has no selected property named '\(name)'."
            }
        }
    }

    public static func main() {
        do {
            let input = try JSONDecoder().decode(Input.self, from: FileHandle.standardInput.readDataToEndOfFile())
            let result = try run(input)
            let decision = result.receipt.decision(policy: input.strict ? .strict : .warn)
            let output = Output(receipt: result.receipt, source: result.source, severity: decision.severity,
                stagedEntry: result.stagedEntry)
            for diagnostic in decision.diagnostics { writeDiagnostic(diagnostic.xcodeDescription) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let json = try encoder.encode(output)
            FileHandle.standardOutput.write(json)
            FileHandle.standardOutput.write(Data("\n".utf8))
            if decision.severity == .error { exit(1) }
        } catch {
            writeDiagnostic("error: Ticket Office build check: \(error)")
            exit(1)
        }
    }

    private static func run(_ input: Input) throws
        -> (receipt: BuildCheckReceipt, source: BuildCheckCacheResult.Source, stagedEntry: String?) {
        guard input.property == "oneSeat" else { throw InputError.unknownProperty(input.property) }
        let expectsViolation = input.expectation == .violated
        let scenario = TicketOffice.Machine.ValidationScenario.run("ticket-office",
            configuration: .init(reserveFirst: input.reserveFirst),
            checking: expectsViolation ? [] : [.oneSeat], expectingViolations: expectsViolation ? [.oneSeat] : [], deadlock: nil)
        let request = try BuildCheckRequest(name: "oneSeat", scenario: scenario, maximumStates: input.maximumStates,
            timeoutSeconds: input.timeoutSeconds, stateComparison: input.comparison)
        let origin = BuildCheckOrigin(runID: input.runID, toolVersions: input.toolVersions)
        if let file = input.manifest, let directory = input.cacheDirectory, let stage = input.stagingDirectory {
            let manifest = try JSONDecoder().decode(BuildCheckInputManifest.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
            let cache = BuildCheckCache(directory: URL(fileURLWithPath: directory))
            let result = try cache.run(request: request, scenario: scenario, origin: origin, inputs: manifest, fresh: input.fresh,
                stagingDirectory: URL(fileURLWithPath: stage))
            return (result.receipt, result.source, result.stagedEntry)
        }
        return (try BuildCheck.run(request: request, scenario: scenario, origin: origin).receipt, .fresh, nil)
    }

    private static func writeDiagnostic(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

import Foundation
import SwiftParser
import SwiftSyntaxMacroExpansion
import SwiftTLAModelExpansion
import Testing

private enum FeatureShape: String {
    case empty, reducer, machine

    func source(limit: Int) -> String {
        switch self {
        case .empty:
            """
            struct Feature {
                var value: Int { 0 }

                @inline(never)
                mutating func advance() throws -> Bool { false }
            }
            """
        case .reducer:
            """
            struct Feature {
                private(set) var value = 0

                @inline(never)
                mutating func advance() throws -> Bool {
                    guard value < \(limit) else { return false }
                    value += 1
                    return true
                }
            }
            """
        case .machine:
            """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            enum Counter {
                struct State { var value: Int = 0 }
                enum Action: String, CaseIterable, Sendable { case advance }
                static let spec: TLASpec = #spec(State.self, actions: Action.self) { state in
                    Do(Action.advance) {
                        Guard(state.value < \(limit))
                        Assign(state.value, to: state.value + 1)
                    }
                }
            }
            """
        }
    }

    var machineAdapter: String {
        self == .machine ? #"""
        import SwiftTLA

        struct Feature {
            private var machine: Counter.Machine
            var value: Int { machine.state.value }

            init() throws {
                machine = try Counter.Machine.makeMachine()
            }

            @inline(never)
            mutating func advance() throws -> Bool {
                do {
                    try machine.send(.advance)
                    return true
                } catch GeneratedMachineError.noMatchingSuccessor {
                    return false
                }
            }
        }

        func checkCounter(limit: Int) throws {
            let machine = try Counter.Machine.makeMachine()
            let start = ContinuousClock.now
            let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: limit + 1)
            let graphWall = ContinuousClock.now - start
            precondition(graph.transitions.count == limit + 1)
            let terminal = graph.transitions.keys.first { $0.state.value == limit }!
            let traceStart = ContinuousClock.now
            let trace = try graph.trace(to: terminal)
            let traceWall = ContinuousClock.now - traceStart
            precondition(trace.count == limit + 1 && trace.first?.state == machine.snapshot)
            precondition(trace.dropFirst().allSatisfy { $0.action == .advance })

            let cap = max(1, limit / 2)
            do {
                _ = try ReachabilityGraph(initialMachines: [machine], maximumStates: cap)
                preconditionFailure("A capped search must report the budget")
            } catch ExplorationError.stateLimitExceeded(let reached) {
                precondition(reached == cap)
            }
            print("feature-check states=\(graph.transitions.count) traceRows=\(trace.count)"
                + " cap=\(cap) graphWall=\(graphWall) traceWall=\(traceWall)")
        }
        """# : ""
    }

    var client: String {
        let bound = #"let limit = ProcessInfo.processInfo.environment["SWIFTTLA_FEATURE_COST_EDIT"] == "guardEdit" ? 32 : 64"#
        let check = self == .machine ? #"""
        if ProcessInfo.processInfo.environment["SWIFTTLA_FEATURE_COST_CHECK"] == "1" {
            try checkCounter(limit: limit)
            return
        }
        """# : ""
        return #"""
        import Foundation

        @main struct Client {
            static func main() throws {
                \#(self == .empty ? "" : bound)
                \#(check)
                let expected = \#(self == .empty ? "0" : "limit")
                let seed = benchmarkSeed()
                let runs = 1024
                let attempts = 65
                var checksum = 0
                var accepted = 0
                var warmupCommits = 0
                var elapsed: Duration = .zero
                for run in 0..<runs {
                    var feature = try Feature.make()
                    let warmup = (seed + run) % 4
                    var prepared = 0
                    for _ in 0..<warmup {
                        if try feature.advance() { prepared += 1 }
                    }
                    let expectedPrepared = expected == 0 ? 0 : warmup
                    precondition(prepared == expectedPrepared && feature.value == expectedPrepared)
                    warmupCommits += prepared
                    let start = ContinuousClock.now
                    let committed = try sendFeatureActions(attempts, through: &feature)
                    elapsed += ContinuousClock.now - start
                    precondition(committed == expected - expectedPrepared && feature.value == expected)
                    accepted += committed
                    checksum += feature.value
                }
                precondition(checksum == runs * expected && accepted + warmupCommits == runs * expected)
                print("feature-runtime attempts=\(runs * attempts) accepted=\(accepted) wall=\(elapsed)"
                    + " checksum=\(checksum) version=\(displayVersion) inputSeed=\(seed) warmupCommits=\(warmupCommits)")
            }
        }

        extension Feature {
            static func make() throws -> Self { \#(self == .machine ? "try Self()" : "Self()") }
        }
        """#
    }
}

private let featureWorkload = #"""
@inline(never)
func sendFeatureActions(_ attempts: Int, through feature: inout Feature) throws -> Int {
    var accepted = 0
    for _ in 0..<attempts {
        if try feature.advance() { accepted += 1 }
    }
    return accepted
}
"""#

private enum FeatureEdit: String {
    case baseline, guardEdit, unrelated

    var limit: Int { self == .guardEdit ? 32 : 64 }
    var displayVersion: Int { self == .unrelated ? 2 : 1 }
}

struct ExternalFeatureCostTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTTLA_FEATURE_COST_SHAPE"] != nil))
    func sample() async throws {
        let env = ProcessInfo.processInfo.environment
        try #require(env["SWIFTTLA_VALIDATION_SCRATCH_PATH"] != nil, "Run this benchmark through scripts/local-validation.sh")
        let shape = try #require(env["SWIFTTLA_FEATURE_COST_SHAPE"].flatMap(FeatureShape.init(rawValue:)),
            "Choose empty, reducer or machine")
        let edit = try #require(FeatureEdit(rawValue: env["SWIFTTLA_FEATURE_COST_EDIT"] ?? "baseline"))
        let host = env["SWIFTTLA_FEATURE_COST_HOST"] ?? "plugin"
        try #require(host == "plugin" || (shape == .machine && host == "preexpanded"))
        try #require(shape != .empty || edit != .guardEdit, "The empty feature has no guard")
        try #require(env["SWIFTTLA_FEATURE_COST_CHECK"] != "1" || shape == .machine, "Checking requires the machine shape")
        let configuration = env["SWIFTTLA_FEATURE_COST_CONFIGURATION"] ?? "release"
        try #require(["debug", "release"].contains(configuration))
        let key = "\(shape.rawValue)-\(edit.rawValue)-\(host)-\(configuration)"
        print("feature-build-start sample=\(key)")
        let destination = try env["SWIFTTLA_FEATURE_COST_ARTIFACTS"].map { path in
            try #require(path.hasPrefix("/"), "Supply an absolute artifacts directory")
            var isDirectory: ObjCBool = false
            try #require(FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue)
            return URL(fileURLWithPath: path)
        }
        let authored = shape.source(limit: edit.limit)
        let feature: String
        if host == "preexpanded" {
            let (expansion, diagnostics, elapsed) = await onGeneratorStack {
                let start = ContinuousClock.now
                let file = Parser.parse(source: authored)
                let context = BasicMacroExpansionContext(
                    sourceFiles: [file: .init(moduleName: "GeneratedConsumer", fullFilePath: "Feature.swift")])
                let expansion = Result { try MacroExpansionHost.expandEngineModel(file, in: context) }
                return (expansion, context.diagnostics.map(\.message), ContinuousClock.now - start)
            }
            try #require(diagnostics.isEmpty, Comment(rawValue: diagnostics.joined(separator: "\n")))
            feature = try expansion.get()
            print("feature-expansion sample=\(key) wall=\(elapsed) bytes=\(feature.utf8.count)")
        } else {
            feature = authored
        }
        let benchmark = ExternalConsumerBenchmark(optimized: configuration == "release",
            executableOutput: destination?.appendingPathComponent(key), silOutput: nil,
            linksSwiftTLA: shape == .machine, loadsModelPlugins: shape == .machine && host == "plugin",
            linkMapOutput: destination?.appendingPathComponent(key + ".linkmap"))
        let files = [
            ("Feature.swift", feature),
            ("Adapter.swift", shape.machineAdapter),
            ("Client.swift", shape.client),
            ("Presentation.swift", "let displayVersion = \(edit.displayVersion)\n"),
            ("Workload.swift", featureWorkload), ("Input.swift", externalBenchmarkInput)
        ]
        let result = try runExternalGeneratedConsumer(files: files, benchmark: benchmark, recordBuild: { build in
            print("feature-build sample=\(key) wall=\(build.wallTime) executableBytes=\(build.executableBytes)"
                + " peakRSSBytes=\(build.maximumResidentBytes.map(String.init) ?? "unavailable")")
        })
        try #require(result.status == 0, Comment(rawValue: result.output))
        print(result.output, terminator: "")
    }
}

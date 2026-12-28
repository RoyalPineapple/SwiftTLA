import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// TLC's states and steps for each model with services. The Swift checker draws a service's outcomes from the
    /// runtime, and the export from the step the gate writes; `ServiceGraphTests` in Tests/TestingTests holds the Swift
    /// checker to the same counts.
    @Test func modelsWithServicesHaveTheStatesTLCFinds() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures")
        let expected: [(String, file: String, states: Int, edges: Int, raw: Int, sites: Int)] = [
            ("ServicePayment", "ServiceCallFixtures.swift", 11, 14, 19, 1),
            ("ServiceLock", "ServiceCallFixtures.swift", 4, 4, 8, 1),
            ("FailingPayment", "ServiceThrowsFixtures.swift", 12, 16, 12, 1),
            ("FailingRefund", "ServiceThrowsFixtures.swift", 43, 78, 43, 2),
            ("LibraryVisit", "ServiceCallFixtures.swift", 7, 10, 7, 0),
        ]
        for (name, fileName, states, edges, raw, sites) in expected {
            let file = folder.appendingPathComponent(fileName)
            let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, events) = try runTLC(model, in: directory)
            try #require(status == 0, "\(name): \(log)")
            #expect(log.contains(" \(raw) distinct states found"), "\(name): \(log)")
            try checkReplies(model, events: events, sites: sites,
                projectedStates: states, projectedEdges: edges)
        }
    }

    /// Check every raw edge before quotienting by authored state. Preserve each action and
    /// both endpoints, including the terminating self-loop of a finished process.
    private func checkReplies(
        _ model: Model, events: URL, sites: Int, projectedStates: Int? = nil, projectedEdges: Int? = nil
    ) throws {
        let names = try model.exported().identifiers
        let replies = Dictionary(uniqueKeysWithValues: names.replyWitnesses.map { ($0.key.text, $0.value.text) })
        let hidden = Set(replies.values)
        #expect(hidden.count == sites, "\(model.name.swift)")
        var observed: Set<String> = []
        var states: Set<String> = []
        var edges: Set<String> = []
        func subject(_ state: Event.State) -> String {
            Event.State(bindings: state.bindings.filter { !hidden.contains($0.name) }).value
        }
        func bits(_ state: Event.State) throws -> [String: String] {
            let flags = state.bindings.filter { hidden.contains($0.name) }
            try #require(flags.count == sites && flags.allSatisfy { $0.tla == "TRUE" || $0.tla == "FALSE" })
            return Dictionary(uniqueKeysWithValues: flags.map { ($0.name, $0.tla) })
        }
        for line in try Data(contentsOf: events).split(separator: 10) {
            let event = try JSONDecoder().decode(Event.self, from: Data(line))
            switch event.type {
            case "initial":
                let initial = try #require(event.state)
                let flags = try bits(initial)
                #expect(flags.values.allSatisfy { $0 == "FALSE" })
                states.insert(subject(initial))
            case "transition":
                let source = try #require(event.source)
                let target = try #require(event.target)
                let action = try #require(event.action).name
                let before = try bits(source), after = try bits(target)
                let changed = Set(hidden.filter { before[$0] != after[$0] })
                let owed = Set(replies[action].map { [$0] } ?? [])
                #expect(changed == owed, "\(model.name.swift).\(action)")
                observed.formUnion(changed)
                states.insert(subject(target))
                edges.insert("\(subject(source)) -\(action)-> \(subject(target))")
            default: break
            }
        }
        #expect(observed == hidden, "\(model.name.swift)")
        if let projectedStates { #expect(states.count == projectedStates, "\(model.name.swift)") }
        if let projectedEdges { #expect(edges.count == projectedEdges, "\(model.name.swift)") }
    }

    @Test func aReplyFulfillsOnlyItsOwnPromise() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures")
        let checks: [(String, file: String, claim: String, violated: Bool, sites: Int)] = [
            ("ServicePoll", "EveryInputLeadsToIdleFixtures", "eventuallyMarked", true, 1),
            ("ThrowingPoll", "EveryInputLeadsToIdleFixtures", "eventuallyDone", true, 1),
            ("UnpromisedLock", "ServiceCallFixtures", "locksAgain", true, 0),
            ("DuplicatePoll", "ServiceReplyFairnessFixtures", "eventuallyMarked", true, 1),
            ("IndependentReplies", "ServiceReplyFairnessFixtures", "eventuallyDone", false, 2),
            ("ReplyWithNoise", "ServiceReplyFairnessFixtures", "eventuallyDone", false, 1),
            ("ReplyActionBoundary", "ServiceReplyFairnessFixtures", "eventuallyDone", false, 1),
            ("ReplyStateBoundary", "ServiceReplyFairnessFixtures", "eventuallyDone", true, 1),
            ("ReusedReplySite", "ServiceLifetimeControls", "twice", false, 1),
            ("OneAnswerPoll", "ServiceLifetimeControls", "advances", true, 1),
            ("ReturningOrFailing", "ServiceLifetimeControls", "resolved", false, 1),
            ("UnpromisedPoll", "ServiceLifetimeControls", "eventuallyMarked", true, 0),
        ]
        for (name, fileName, claim, violated, sites) in checks {
            let file = folder.appendingPathComponent(fileName + ".swift")
            let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
            let model = try #require(result.models.first { $0.name.swift == name }, "\(result.diagnostics)")
            let module = try model.exported()
            #expect(module.configuration.contains("PROPERTY \(claim)\n"), "\(name)")
            #expect(module.identifiers.replyWitnesses.count == sites, "\(name)")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, events) = try runTLC(model, in: directory)
            if violated {
                #expect(status == 13 && log.contains("Temporal property \(claim) was violated."), "\(name): \(log)")
                if sites == 1 {
                    let bit = try #require(module.identifiers.replyWitnesses.values.first)
                    #expect(log.contains("\(bit.text) = TRUE") && log.contains("\(bit.text) = FALSE"), "\(name): \(log)")
                }
            } else {
                #expect(status == 0, "\(name): \(log)")
            }
            // The action constraint admits no edge. TLC has no fair continuation in that graph.
            if name != "ReplyActionBoundary" {
                try checkReplies(model, events: events, sites: sites)
            } else {
                #expect(log.contains(" 1 distinct states found"), "\(log)")
                // The sole reachable state fails the goal. Without fairness its
                // implicit loop violates the same property. Re-admitting the
                // reply instead permits real progress through finish.
                let unfair = module.configuration.replacingOccurrences(of: "SPECIFICATION Spec", with: "INIT Init\nNEXT Next")
                let (code, failure, _) = try runTLC(model, in: directory, configurationOverride: unfair)
                #expect(code == 13 && failure.contains("Temporal property \\(claim) was violated."), "\\(failure)")
                let open = module.configuration.replacingOccurrences(of: "ACTION_CONSTRAINT onlyFinish\n", with: "")
                let (complete, progress, _) = try runTLC(model, in: directory, configurationOverride: open)
                #expect(complete == 0 && progress.contains(" 3 distinct states found"), "\\(progress)")
            }
        }
    }

    /// One call site, two live ids. Merging their promises admits a cycle
    /// serving only the first lamp while the second waits forever.
    @Test func everyLiveCopyOwnsItsReply() throws {
        let checked = Gate.check(source: """
            @TLAModel
            struct WaitingLamp {
                protocol Timer: Sendable { func signal() async }
                @Service @Fair var timer: any Timer
                private(set) var on = false
                private(set) var awake = false
                @Action mutating func begin() { awake = true }
                @Step private mutating func available() throws { try #when(awake) }

                @Process private mutating func reacting() async throws {
                    try await available()
                    while true {
                        await timer.signal()
                        try await turnOn()
                    }
                }

                @Step private mutating func turnOn() { on = true }
            }

            @TLAModel
            struct WaitingRoom {
                @Owned private(set) var lamps: [MemberID<WaitingLamp>: WaitingLamp] = [:]
                @Action mutating func pair(_ id: MemberID<WaitingLamp>) throws {
                    try #when(lamps[id] == nil)
                    lamps[id] = WaitingLamp()
                }
                @Action mutating func begin(_ id: MemberID<WaitingLamp>, _ peer: MemberID<WaitingLamp>) throws {
                    try #when(id != peer && lamps[id] != nil && lamps[peer] != nil)
                    lamps[id]?.begin()
                    lamps[peer]?.begin()
                }
                @Temporal var allServed: TemporalProperty { .eventuallyAlways(lamps.values.allSatisfy { !$0.awake || $0.on }) }
            }
            """, file: "WaitingRoom.swift")
        let holder = try #require(checked.models.first { $0.name.swift == "WaitingRoom" }, "\(checked.diagnostics)")
        let module = try holder.exported()
        let settings = """
            CONSTANT WaitingLampIDs = { LampA, LampB }
            """
        let configuration = settings + "\n" + module.configuration
        #expect(configuration.contains("PROPERTY allServed\n"))
        #expect(module.identifiers.replyWitnesses.count == 1)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(holder, in: directory, configurationOverride: configuration)
        #expect(status == 0 && log.contains(" 53 distinct states found"), "\(log)")
    }

    @Test func aViewKeepsAReplyEvenWhenItChangesNoSubjectField() throws {
        let model = try GateTests.model("""
            @TLAModel struct WaitForReply {
                protocol Timer: Sendable { func wait() async }
                @Service @Fair var timer: any Timer
                private(set) var marks = 0
                @Action mutating func clear() throws {
                    try #when(marks > 0)
                    marks = 0
                }
                @StateView var observation: Bool { isEnabled(.action(.clear)) }
                @Process private mutating func run() async throws {
                    while true { await timer.wait() }
                }
            }
            """)
        let module = try model.exported()
        let view = try #require(module.checks.views.first)
        let selected = try module.checks.selecting([], checkDeadlock: false, view: view)
        let line = try #require(selected.split(separator: "\n").first { $0.hasPrefix("VIEW ") })
        let erased = selected.replacingOccurrences(of: String(line), with: "VIEW \(view.text)")
        #expect(selected != erased)
        for (configuration, states) in [(selected, 2), (erased, 1)] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, log, events) = try runTLC(model, in: directory, configurationOverride: configuration)
            try #require(status == 0, "\(log)")
            #expect(log.contains(" \(states) distinct states found"), "\(log)")
            if states == 2 { try checkReplies(model, events: events, sites: 1, projectedStates: 1, projectedEdges: 1) }
        }
    }

    /// A request's arguments are part of the step: an argument that traps in Swift fails the export's definedness
    /// check in TLC at the same state. `ServiceCallTests.trappingArgument` holds the Swift checker to the same crash.
    @Test func aRequestArgumentThatTrapsFailsInTLC() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ServiceCallFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "TrappingRequestArgument" }, "\(result.diagnostics)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        #expect(status != 0, "\(stdout)")
        #expect(stdout.contains("Invariant visit_defined is violated"), "\(stdout)")
        #expect(stdout.contains("visits = 1"), "\(stdout)")
    }
}

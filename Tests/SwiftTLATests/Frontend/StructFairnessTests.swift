import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Typed action families in struct fairness declarations")
struct StructFairnessTests {
    private let fixture = "StructFairnessFixtures.swift"

    @Test("The SwiftTLAMacros qualifier preserves weak fairness of Next")
    func qualifiedFairness() throws {
        let plain = try StructNextFairCountdown.Machine.makeMachine(configuration: .init(start: 0))
        let qualified = try QualifiedNextFairCountdown.Machine.makeMachine(configuration: .init(start: 0))
        let expected = try plain.fairnessConditions()
        let actual = try qualified.fairnessConditions()
        #expect(expected.count == 1)
        #expect(actual.map(\.name) == expected.map(\.name))
        #expect(actual.map(\.isStrong) == [false])
        #expect(actual.first?.matches(.tick) == true)

        let plainRun = StructNextFairCountdown.Machine.ValidationScenario.run("Countdown",
            configuration: .init(start: 3), checking: [.Done], deadlock: nil)
        let qualifiedRun = QualifiedNextFairCountdown.Machine.ValidationScenario.run("Countdown",
            configuration: .init(start: 3), checking: [.Done], deadlock: nil)
        let plainGraph = try plainRun.explore(maximumStates: 10)
        let qualifiedGraph = try qualifiedRun.explore(maximumStates: 10)
        #expect(plainGraph.temporalResults[.Done]?.status == .satisfied)
        #expect(qualifiedGraph.temporalResults[.Done]?.status == .satisfied)
        let plainModel = try compiledFixture(StructNextFairCountdown.self, in: "StructModelFixtures.swift")
        let qualifiedModel = try compiledFixture(QualifiedNextFairCountdown.self, in: "StructModelFixtures.swift")
        let plainWF = try plainModel.render(validation: plainRun).tlaBundle.tla.split(separator: "\n").filter { $0.contains("WF_") }
        let qualifiedWF = try qualifiedModel.render(validation: qualifiedRun).tlaBundle.tla.split(separator: "\n").filter { $0.contains("WF_") }
        #expect(!plainWF.isEmpty)
        #expect(qualifiedWF == plainWF)
    }

    @Test("A foreign qualifier cannot silently drop a fairness declaration")
    func rejectForeignFairness() {
        let source = """
        @TLAModel struct Foreign {
            var n = 0
            @Action("Inc") mutating func inc() { n += 1 }
            @Other.Fairness var progress: FairnessRule<Action> { .weak(.next) }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Foreign")
            Issue.record("Expected an unsupported fairness qualifier")
        } catch {
            #expect(String(describing: error).contains("@SwiftTLAMacros.Fairness"))
        }
    }

    @Test("The first argument selects a process and the remaining payload is existential")
    func processGroup() throws {
        let spec = try syntaxSource(FairGroup.self, in: fixture)
        #expect(spec.fairness == [
            .strongFairnessEachActionGroup(["Take", "Drop"]),
            .weakFairnessActionGroup(["Take", "Drop"])
        ])
        let configuration = try FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup.Machine.makeMachine(configuration: configuration)
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 3)
        let first = try #require(conditions.first { $0.isStrong && $0.matches(.drop(seat: 1)) })
        #expect(first.matches(.take(seat: 1, active: true)))
        #expect(first.matches(.take(seat: 1, active: false)))
        #expect(!first.matches(.take(seat: 2, active: true)))
        let combined = try #require(conditions.first { !$0.isStrong })
        #expect(combined.matches(.take(seat: 1, active: true)))
        #expect(combined.matches(.drop(seat: 2)))
        let tla = try compiledFixture(FairGroup.self, in: fixture).render(configuration: configuration).tlaBundle.tla
        #expect(tla.contains("SF_"))
        #expect(tla.contains("WF_"))
    }

    @Test("Selecting an exclusion changes the per-seat group and keeps the global obligation")
    func selectedProfile() throws {
        let config = try FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup.Machine.makeMachine(configuration: config)
        let run = FairGroup.Machine.ValidationScenario.run("Reduced", configuration: config,
            checking: [], fairness: .onlyTake)
        let selected = try run.fairnessConditions(on: machine)
        #expect(selected.count == 3)
        #expect(selected.filter { $0.isStrong }.allSatisfy { !$0.matches(.drop(seat: 1)) })
        #expect(selected.contains { !$0.isStrong && $0.matches(.drop(seat: 1)) })
        #expect(try machine.fairnessConditions().contains { $0.isStrong && $0.matches(.drop(seat: 1)) })
    }

    @Test("A return progresses one client, a crash changes the projection without preserving the guard")
    func projectedProgress() throws {
        let machine = try FairProjection.Machine.makeMachine()
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 3)
        let returns = conditions.filter { !$0.matches(.crash) }
        #expect(returns.count == 2)
        var returned = machine
        try returned.send(.giveBack(client: .left))
        var changed = 0
        for condition in returns {
            #expect(condition.matches(.giveBack(client: .right)))
            let changes = try #require(condition.changes)
            if try changes(machine.snapshot, returned.snapshot) { changed += 1 }
        }
        #expect(changed == 1)
        let normal = try #require(conditions.first { $0.matches(.crash) })
        let progresses = try #require(normal.changes)
        #expect(try progresses(machine.snapshot, returned.snapshot))
        var crashed = machine
        try crashed.send(.crash)
        #expect(try !progresses(machine.snapshot, crashed.snapshot))
    }

    @Test("A group cannot change a seat, repeat an action or mix populations", arguments: [
        ".strong(anyOf: [.take(seat: seat + 1)])",
        ".weak(anyOf: [.take(seat: seat), .take(seat: seat)])",
        ".strong(anyOf: [.drop(seat: seat)])",
        ".weak(anyOf: [.take])"
    ])
    func rejectsWrongProcess(rule: String) {
        let source = """
        @TLAModel struct Bad {
            var value = 0
            @Action("Take") mutating func take(@In(1...2) seat: Int) { value = seat }
            @Action("Drop") mutating func drop(@In(1...3) seat: Int) { value = seat }
            @Fairness func progress(@In(1...2) seat: Int) -> FairnessRule<Action> { \(rule) }
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "Bad")
        }
    }

    /// The message a model's rejection carries, or nil when the model compiles.
    private func rejection(_ source: String, model: String) -> String? {
        do {
            _ = try CompiledModel(source: source, declarationNamed: model)
            return nil
        } catch {
            return String(describing: error)
        }
    }

    private static func family(fairness: String, extra: String = "") -> String {
        """
        @TLAModel struct FairFamily {
            var value = 0
            var members: ClosedRange<Int> { 1...2 }

            @Process("Visits", fairness: \(fairness))
            static func visit(@In(\\Self.members) member: Int) async throws {
                while true {
                    try await rest(member)
                    try await work(member)
                }
            }

            func rest(_ member: Int) {}
            mutating func work(_ member: Int) { value = member }
            \(extra)
        }
        """
    }

    @Test("Fairness on a family's @Process makes each member fair over its turns, without the excluded ones", arguments: [
        (".weak", AlgorithmFairness.weak, [String]()),
        (".strong", AlgorithmFairness.strong, [String]()),
        (".weak(excluding: [Position.rest])", AlgorithmFairness.weak, ["rest"]),
        (".strong(excluding: [Position.rest])", AlgorithmFairness.strong, ["rest"])
    ])
    func processFairness(written: String, policy: AlgorithmFairness, excluded: [String]) throws {
        let spec = try CompiledModel(source: Self.family(fairness: written), declarationNamed: "FairFamily").parsedSpecification
        let processes = spec.sourceAlgorithms.flatMap(\.model.processes)
        try #require(processes.count == 1)
        #expect(processes[0].fairness == policy)
        #expect(processes[0].fairnessExcludedLabels == excluded.map { AlgorithmLabelModel(name: $0) })
        #expect(spec.fairness.isEmpty)
        // Two turns per member: an excluded turn leaves one in the member's group.
        let lowered = try spec.loweredSourceModel().fairness
        try #require(lowered.count == 1)
        switch (policy, lowered[0]) {
        case (.weak, .weakFairnessEachActionGroup(let names)), (.strong, .strongFairnessEachActionGroup(let names)):
            #expect(names.count == 2 - excluded.count)
        default:
            Issue.record("Expected one obligation per member, found \(lowered[0])")
        }
    }

    @Test("Process fairness names the family's own turns once, by position", arguments: [
        (".weak(excluding: [])", "Process fairness is `.weak` or `.strong`"),
        (".weakForEach", "Process fairness is `.weak` or `.strong`"),
        (".weak(excluding: [.rest])", "Name an excluded turn by its position"),
        (".weak(excluding: [Position.missing])", "Exclude an awaited turn of this process."),
        (".weak(excluding: [Position.rest, Position.rest])", "Exclude each process turn only once.")
    ])
    func rejectsProcessFairness(written: String, message: String) {
        let reason = rejection(Self.family(fairness: written), model: "FairFamily")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("A single process has no members to be fair to")
    func rejectsSingleProcessFairness() {
        let source = """
        @TLAModel struct FairSingle {
            var value = 0
            @Process("Count", fairness: .weak)
            static func count() async throws {
                while true { try await step() }
            }
            mutating func step() { value = 1 - value }
        }
        """
        let reason = rejection(source, model: "FairSingle")
        #expect(reason?.contains("Only a process family takes fairness") == true, "\(reason ?? "accepted")")
    }

    @Test("A process family's fairness is written on its @Process, not in @Fairness", arguments: [
        (".weakForEachProcess(excluding: [])", "fairness: .weak)"),
        (".strongForEachProcess(excluding: [.rest])", "fairness: .strong)")
    ])
    func rejectsProcessFairnessRule(rule: String, replacement: String) {
        let source = Self.family(fairness: ".weak", extra: "@Fairness var progress: FairnessRule<Action> { \(rule) }")
            .replacingOccurrences(of: "@Process(\"Visits\", fairness: .weak)", with: "@Process(\"Visits\")")
        let reason = rejection(source, model: "FairFamily")
        #expect(reason?.contains("Write a process family's fairness on the process: `@Process(\"Name\", \(replacement)") == true,
            "\(reason ?? "accepted")")
    }

    @Test("The fairness of one action is written on the action", arguments: [
        (".weak(.inc)", "`@Action(\"Inc\", fairness: .weak)`"),
        (".strong(.inc)", "`@Action(\"Inc\", fairness: .strong)`"),
        (".weak(.inc, on: n)", "`@Action(\"Inc\", fairness: .weak, on: \\Self.n)`")
    ])
    func rejectsFairnessOfOneAction(rule: String, replacement: String) {
        let source = """
        @TLAModel struct OneAction {
            var n = 0
            @Action("Inc") mutating func inc() throws {
                try require(n < 2)
                n += 1
            }
            @Fairness var progress: FairnessRule<Action> { \(rule) }
        }
        """
        let reason = rejection(source, model: "OneAction")
        #expect(reason?.contains("Write the fairness of one action on the action: \(replacement)") == true,
            "\(reason ?? "accepted")")
    }

    @Test("@Fairness keeps one action's rule that @Action cannot write: a projection beyond a model property")
    func keepsProjectionBeyondProperty() throws {
        let source = """
        @TLAModel struct OneAction {
            struct Counter: Hashable, Sendable {
                var value: Int
            }
            var counter = Counter(value: 0)
            @Action("Inc") mutating func inc() throws {
                try require(counter.value < 2)
                counter.value += 1
            }
            @Fairness var progress: FairnessRule<Action> { .weak(.inc, on: counter.value) }
        }
        """
        let spec = try CompiledModel(source: source, declarationNamed: "OneAction").parsedSpecification
        try #require(spec.fairness.count == 1)
        guard case .projected(.weakFairness("Inc"), _) = spec.fairness[0] else {
            Issue.record("Expected projected weak fairness of Inc, found \(spec.fairness[0])")
            return
        }
    }
}

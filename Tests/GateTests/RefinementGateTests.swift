import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// `@Refinement` returns the simpler model itself; the export checks it as TLC's `INSTANCE`.
@Suite struct RefinementGateTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    @Test func theUnitStepComparisonKeepsItsNameAndFullBehavior() throws {
        let path = Self.folder.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/UpstreamParity/ValidationModels/RefinementScenarioCounter.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        for stride in ["1", "2"] {
            let result = Gate.check(source: source, file: path.path, values: ["stride": stride])
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let model = try #require(result.models.last)
            let mapping = try #require(model.refinements.first)
            #expect(mapping.name.displayLabel == "Unit-step behavior")
            #expect(mapping.behavior == .specification)
            let module = try model.exported()
            #expect(module.configuration.contains("CONSTANT stride = \(stride)"))
            #expect(module.configuration.contains("PROPERTY UnitSteps"))
            #expect(module.tla.contains("INSTANCE UnitCounter WITH value <- count"))
            #expect(module.tla.contains("UnitSteps == UnitSteps_target!Spec"))
        }
        let missing = source.replacingOccurrences(of: "RefinementUnitCounter(value: count)", with: "RefinementUnitCounter()")
        let result = Gate.check(source: missing, file: path.path)
        #expect(result.diagnostics.contains { $0.message.contains("RefinementUnitCounter(value:)") })
    }

    @Test func aRefinementBecomesTheCommittedModules() throws {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Tally.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Tally.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Tally", "Digits", "DigitsSkipping", "DigitsUnfair"])
        for model in result.models {
            let committed = Self.folder.appendingPathComponent("Exported/\(model.name.swift).tla")
            #expect(try model.exported().tla == String(contentsOf: committed, encoding: .utf8))
        }
        let digits = try #require(result.models.first { $0.name.swift == "Digits" })
        #expect(digits.dump.contains("refinement asTally = Tally(limit: 8, count: "), "\(digits.dump)")
        #expect(try digits.exported().configuration.contains("PROPERTY asTally"))
    }

    @Test func aRefinementMayBeWrittenBeforeItsTarget() throws {
        let source = """
            @TLAModel struct Fine {
                private(set) var n = 0
                @Action @Fair mutating func up() throws { try #when(n < 2); n += 1 }
                @Refinement var coarse: Coarse { Coarse(m: n) }
            }
            @TLAModel struct Coarse {
                private(set) var m = 0
                @Action @Fair mutating func up() throws { try #when(m < 2); m += 1 }
            }

            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["Fine", "Coarse"])
    }

    @Test func aSafetyMappingKeepsTheInitializerOrderAndUsesOnlyStartAndSteps() throws {
        let source = """
            @TLAModel struct Target {
                private(set) var value = 0
                let limit: Int
                @Action @Fair mutating func tick() throws { try #when(value < limit); value += 1 }
            }
            @TLAModel struct Fine {
                let bound: Int
                private(set) var count = 0
                @Action mutating func add() throws { try #when(count <= bound); count += 1 }
                @Refinement(behavior: .initialAndNext) var simple: Target { Target(value: count, limit: bound + 1) }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.last)
        let mapping = try #require(model.refinements.first)
        #expect(mapping.behavior == .initialAndNext)
        #expect(mapping.target.settings.map(\.name.swift) == ["limit"])
        #expect(mapping.settings.map(\.type) == [.int])
        #expect(mapping.target.fields.map(\.name.swift) == ["value"])
        #expect(mapping.fields.map(\.type) == [.int])
        let tla = try model.exported().tla
        #expect(tla.contains("INSTANCE Target WITH limit <- bound + 1, value <- count"))
        #expect(tla.contains("simple_target!Init /\\ [][simple_target!Next]_simple_state"))
        #expect(!tla.contains("simple_target!Spec"))
    }

    @Test(arguments: ["switch: bound, repeat: count", "`switch`: bound, `repeat`: count"])
    func escapedSettingsAndStateKeepTheirSwiftLabelsAndFormalNames(arguments: String) throws {
        let source = """
            @TLAModel struct Target {
                @TLAName("upperBound") let `switch`: Int
                @TLAName("total") private(set) var `repeat` = 0
                @Action mutating func tick() throws { try #when(`repeat` < `switch`); `repeat` += 1 }
            }
            @TLAModel struct Fine {
                let bound: Int
                private(set) var count = 0
                @Action mutating func tick() throws { try #when(count < bound); count += 1 }
                @Refinement var simpler: Target { Target(\(arguments)) }
            }
            """
        let result = Gate.check(source: source, file: "EscapedRefinement.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Fine" })
        let mapping = try #require(model.refinements.first)
        #expect(mapping.target.settings.map(\.name.unescapedSwift) == ["switch"])
        #expect(mapping.target.fields.map(\.name.unescapedSwift) == ["repeat"])
        #expect(mapping.settings.map(\.kind) == [.setting(SettingID(0))])
        #expect(mapping.fields.map(\.kind) == [.field(FieldID(0))])
        #expect(try model.exported().tla.contains("INSTANCE Target WITH upperBound <- bound, total <- count"))
    }

    @Test func aLinkedMemberKeepsItsOwnDoorAndInbox() throws {
        let dispatcher = try String(contentsOf: Self.folder.appendingPathComponent("Models/Dispatcher.swift"), encoding: .utf8)
        let source = dispatcher + """

            @TLAModel struct DetailedDispatcher {
                @Linked var worker = Signal()

                @Process private static func run() async throws { try await start() }
                @Step private mutating func start() throws { try $worker.send(.wake) }

                @Refinement var simple: Dispatcher { Dispatcher(worker: $worker) }
            }
            """
        let result = Gate.check(source: source, file: "D.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.last)
        let mapping = try #require(model.refinements.first)
        #expect(mapping.target.fields.map(\.name.swift) == ["$worker", "$worker.inbox", "position"])
        for (index, field) in mapping.fields.enumerated() {
            guard case .field(let id) = field.kind else {
                Issue.record("The mapping must preserve the member, its queue and the waiting position")
                continue
            }
            #expect(id.index == index)
        }
        let invalid = source.replacingOccurrences(of: "Dispatcher(worker: $worker)", with: "Dispatcher(worker: worker)")
        let bad = Gate.check(source: invalid, file: "D.swift")
        #expect(bad.diagnostics.first?.message.contains("worker: $worker") == true)
    }

    @Test func aFamilyCanMapDifferentStepLabels() throws {
        let source = """
            @TLAModel(refinementTarget: true) struct Waiting {
                private(set) var value = 0
                @Process private static func run(@In(1...2) id: Int) async throws {
                    while true {
                        try await enter(id)
                        try await leave(id)
                    }
                }
                @TLAName("start") @Step private mutating func enter(_ id: Int) { value += 1 }
                @TLAName("end") @Step private mutating func leave(_ id: Int) { value -= 1 }
            }
            @TLAModel struct Detailed {
                private(set) var value = 0
                private(set) var labels: TotalMap<Int, String> = TotalMap(keys: 1...2, repeating: "start")
                @Refinement var simpler: Waiting {
                    Waiting(value: value, position: SwiftTLA.formalProjection(labels))
                }
            }
            """
        let accepted = Gate.check(source: source, file: "Position.swift")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let model = try #require(accepted.models.last)
        let mapping = try #require(model.refinements.first)
        #expect(mapping.fields.last?.type == mapping.target.fields.last?.type)
        let text = try model.exported().tla
        #expect(text.contains("INSTANCE Waiting WITH"))
        #expect(text.contains("position <-"))
        let invalid = source.replacingOccurrences(of: "formalProjection(labels)", with: "formalProjection(value)")
        let bad = Gate.check(source: invalid, file: "Position.swift")
        #expect(bad.diagnostics.first?.message.contains("one step label for each process") == true, "\(bad.diagnostics)")
    }

    @Test func processLocalsAreKeptByNameAndType() throws {
        let source = """
            @TLAModel struct Target {
                private(set) var value = 0
                @Process private static func run() async throws {
                    let saved = try await read()
                    try await write(saved)
                }
                @Step private mutating func read() -> Int { value }
                @Step private mutating func write(_ n: Int) { value = n }
            }
            """
        let concrete = source.replacingOccurrences(of: "struct Target", with: "struct Detailed")
            .replacingOccurrences(of: "private(set) var value = 0", with:
                "private(set) var value = 0\n    @Refinement var simple: Target { Target(value: value) }")
        let result = Gate.check(source: source + "\n" + concrete, file: "Saved.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let mapping = try #require(result.models.last?.refinements.first)
        guard case .field(let saved) = mapping.fields.last?.kind else {
            Issue.record("The last field must carry the kept value")
            return
        }
        #expect(mapping.target.fields[saved.index].name.swift == "process.saved")
        let otherName = concrete.replacingOccurrences(of: "saved", with: "other")
        let otherType = concrete.replacingOccurrences(of: "Int { value }", with: "Bool { true }")
            .replacingOccurrences(of: "n: Int) { value = n }", with: "n: Bool) { value = n ? 1 : 0 }")
        for changed in [otherName, otherType] {
            let bad = Gate.check(source: source + "\n" + changed, file: "Saved.swift")
            #expect(bad.diagnostics.first?.message.contains("matching generated state for `process.saved`") == true,
                "\(bad.diagnostics)")
        }
    }

    @Test(arguments: [
        ("@Refinement var r: Coarse { Coarse(m: n) }",
            "`Coarse` is not a `@TLAModel` of this module that the gate accepted, so nothing can refine it.", "Coarse"),
        ("@Refinement var r: Target { Target(m: n) }",
            "Give every setting and state property of `Target`, by name, in the order declared: `Target(limit:m:)`.", "Target(m: n)"),
        ("@Refinement var r: Target { Target(limit: 1) }",
            "Give every setting and state property of `Target`, by name, in the order declared: `Target(limit:m:)`.", "Target(limit: 1)"),
        ("@Refinement var r: Target { Target(m: n, limit: 1) }",
            "Give every setting and state property of `Target`, by name, in the order declared: `Target(limit:m:)`.", "Target(m: n, limit: 1)"),
        ("@Refinement var r: Target { Target(limit: 1, limit: n) }",
            "Supply each refinement field once with its Swift label.", "limit: n"),
        ("@Refinement(behavior: .eventual) var r: Target { Target(limit: 1, m: n) }",
            "Choose `.specification` or `.initialAndNext` for the refinement's behavior.", "behavior: .eventual"),
        ("@Refinement(.initialAndNext) var r: Target { Target(limit: 1, m: n) }",
            "Choose `.specification` or `.initialAndNext` for the refinement's behavior.", ".initialAndNext"),
        ("@Refinement(mode: .specification) var r: Target { Target(limit: 1, m: n) }",
            "Choose `.specification` or `.initialAndNext` for the refinement's behavior.", "mode: .specification"),
        ("@Refinement(behavior: .initialAndNext, behavior: .specification) var r: Target { Target(limit: 1, m: n) }",
            "Choose `.specification` or `.initialAndNext` for the refinement's behavior.", "behavior: .initialAndNext, behavior: .specification"),
        ("@Refinement var r: Target { .init(limit: 1, m: n) }", nil, nil),
        ("@Refinement var r: Target { Target(1, m: n) }", nil, nil),
        ("@Refinement var r: Target { Target(limit: true, m: n) }", "`limit` is int, not bool.", "true"),
        ("@Refinement var r: Target { let t = Target(limit: 1, m: n); return t }",
            "A refinement is `@Refinement var name: Model { Model(setting: value, field: value) }`.", "@Refinement var r: Target { let t = Target(limit: 1, m: n); return t }")
    ] as [(String, String?, String?)])
    func aRefinementOutsideTheSubsetIsRefused(member: String, message: String?, place: String?) throws {
        let source = """
            @TLAModel struct Target {
                let limit: Int
                private(set) var m = 0
                @Action mutating func up() throws { try #when(m < limit); m += 1 }
            }
            @TLAModel struct M {
                private(set) var n = 0
                \(member)
            }

            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(!result.models.contains { $0.name.swift == "M" })
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        if let message { #expect(diagnostic.message == message) }
        if let place {
            let bytes = Array(source.utf8)[diagnostic.span.utf8]
            #expect(String(decoding: bytes, as: UTF8.self) == place)
        }
    }
}

extension RefinementGateTests {
    @Test func aSettingCanUseHelpersThatReadOnlyFixedInputs() throws {
        let source = """
            @TLAModel struct Narrow {
                let limit: Int
                private(set) var value = 0
                @Action mutating func tick() { value += 1 }
            }
            @TLAModel struct Wide {
                let limit: Int
                private(set) var count = 0
                var upper: Int { limit + 1 }
                var bound: Int { upper }
                @Action mutating func tick() { count += 1 }
                @Refinement var narrow: Narrow { Narrow(limit: bound, value: count) }
            }
            """
        let result = Gate.check(source: source, file: "Bounds.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.last).exported()
        #expect(module.tla.contains("limit <- bound"))
        let changing = source.replacingOccurrences(of: "limit + 1", with: "count + 1")
        let invalid = Gate.check(source: changing, file: "Bounds.swift")
        #expect(invalid.diagnostics.contains { $0.message.contains("must stay fixed") })
    }
}

extension RefinementGateTests {
    @Test func aDirectRefinementKeepsSpecAndTheEnclosingBehaviorMovesAside() throws {
        let source = """
            @TLAModel struct Narrow {
                private(set) var value = 0
                @Action mutating func tick() { value += 1 }
            }
            @TLAModel struct Detailed {
                private(set) var count = 0
                @TLAName("SwiftTLABehavior") @Action mutating func tick() { count += 1 }
                @TLAName("Spec") @Refinement var narrow: Narrow { Narrow(value: count) }
            }
            """
        let result = Gate.check(source: source, file: "Direct.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let exported = try #require(result.models.last).exported()
        let spec = try #require(TLAName("Spec"))
        #expect(exported.configuration.hasPrefix("SPECIFICATION SwiftTLABehavior_\n"))
        #expect(exported.tla.contains("Spec == Spec_target!Spec"))
        #expect(exported.configuration.contains("PROPERTY Spec\n"))
        let selected = try exported.checks.selecting([spec], checkDeadlock: false)
        #expect(selected.contains("PROPERTY Spec\n"))

        let renamed = source.replacingOccurrences(of: "@TLAName(\"Spec\")", with: "@TLAName(\"Refinement\")")
        let mutant = Gate.check(source: renamed, file: "Direct.swift")
        try #require(mutant.diagnostics.isEmpty, "\(mutant.diagnostics)")
        let other = try #require(mutant.models.last).exported()
        #expect(other.configuration.hasPrefix("SPECIFICATION Spec\n"))
        #expect(other.configuration.contains("PROPERTY Refinement\n"))
        #expect(throws: ExportedConfiguration.SelectionError.self) {
            try other.checks.selecting([spec], checkDeadlock: false)
        }
    }

    @Test func auxiliaryStateProjectsToBothLockMachines() throws {
        let directory = Self.folder.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Sources/UpstreamPorts/locks_auxiliary_vars")
        let sources = try ["LockHS", "Peterson", "Lock"].map { name in
            let url = directory.appendingPathComponent(name + ".swift")
            return (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let result = Gate.check(sources: sources)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let history = try #require(result.models.first).exported()
        #expect(history.tla.contains("INSTANCE Lock WITH"))
        #expect(history.tla.contains("INSTANCE Peterson WITH"))
        #expect(history.tla.contains("c <- flags"))
        #expect(history.tla.contains("turn <- h_turn"))
        #expect(history.tla.contains("h_turn \\in {1, 2}"))
        #expect(history.tla.contains("DOMAIN translatedPC"))
        #expect(history.configuration.contains("INVARIANT PSpec_defined"))
        #expect(history.configuration.hasPrefix("SPECIFICATION SwiftTLABehavior\n"))
        #expect(history.configuration.contains("PROPERTY Spec\nPROPERTY PSpec"))
    }
}

extension RefinementGateTests {
    @Test func aMemberMappingNamesOneWholeMachine() throws {
        let source = """
            @TLAModel struct FiniteJob {
                private(set) var value = 0
                @Process private static func run() async throws { try await finish() }
                @Step private mutating func finish() { value = 0 }
            }
            @TLAModel struct Single {
                @Owned private(set) var worker = FiniteJob()
            }
            @TLAModel struct Pair {
                @Owned private(set) var worker = FiniteJob()
                @Owned private(set) var other = FiniteJob()
                private(set) var useOther = false
                @Action mutating func select() { useOther = true }
                @Refinement(behavior: .initialAndNext) var simple: Single { Single(worker: (self.other)) }
            }
            """
        let accepted = Gate.check(source: source, file: "Pair.swift")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let pair = try #require(accepted.models.last)
        let mapping = try #require(pair.refinements.first)
        guard case .field(let field) = mapping.fields.first?.kind else {
            Issue.record("Expected a complete member")
            return
        }
        #expect(pair.fields[field.index].name.swift == "other")
        let projected = source.replacingOccurrences(of: "(self.other)", with: "(SwiftTLA.formalProjection(other))")
        let rejected = Gate.check(source: projected, file: "Pair.swift")
        #expect(rejected.diagnostics.contains { $0.message.contains("pass Swift values directly") })
        let switching = source.replacingOccurrences(of: "(self.other)", with: "useOther ? other : worker")
        let result = Gate.check(source: switching, file: "Pair.swift")
        #expect(result.diagnostics.contains { $0.message.contains("one owned member") })
    }
}

extension RefinementGateTests {
    @Test func narrowingAFormalProjectionChecksTheTargetDomain() throws {
        let source = """
            @TLAModel struct Abstract {
                enum Mode: String, CaseIterable { case on, off }
                enum Member: CaseIterable { case first, second }
                struct Entry: Hashable { let member: Member; let enabled: Bool }
                private(set) var mode: Mode = .off
                private(set) var selected: Entry = Entry(member: .first, enabled: false)
                @Action mutating func start() { mode = .on }
            }
            @TLAModel struct Concrete {
                enum Atom: CaseIterable { case first, second, third }
                struct Item: Hashable { let enabled: Bool; let member: Atom }
                private(set) var mode = "off"
                private(set) var item: Item = Item(enabled: false, member: .first)
                @Action mutating func start() { mode = "on" }
                @Refinement var simpler: Abstract {
                    Abstract(mode: SwiftTLA.formalProjection(mode), selected: SwiftTLA.formalProjection(item))
                }
            }
            """
        let accepted = Gate.check(source: source, file: "Projection.swift")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let model = try #require(accepted.models.last)
        let exported = try model.exported()
        #expect(exported.tla.contains("mode \\in {\"on\", \"off\"}"))
        #expect(exported.configuration.contains("INVARIANT simpler_defined"))
        for change in [
            source.replacingOccurrences(of: "Mode: String, CaseIterable", with: "Mode: CaseIterable"),
            source.replacingOccurrences(of: "let member: Atom", with: "let key: Atom")
                .replacingOccurrences(of: "false, member:", with: "false, key:"),
            source.replacingOccurrences(of: "SwiftTLA.formalProjection(mode)", with: "mode")
        ] {
            #expect(!Gate.check(source: change, file: "InvalidProjection.swift").diagnostics.isEmpty)
        }
    }
}

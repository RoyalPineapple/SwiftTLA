import Testing
@testable import SwiftTLA

struct EnumEncodingTests {
    @Test("mixed formal tags retain nominal identity instead of projecting to a scalar")
    func retainsNominalType() throws {
        let types = try CompiledTypeContext(enums: .init(cases: ["Datum": [
            (name: "model", value: .constant("d1")),
            (name: "text", value: .string("d1_OF_DATUM")),
        ]]), formalNames: [:])
        #expect(types.namedRepresentations["Datum"] == nil)
        #expect(types.canProjectRead(.named("Datum"), to: .named("Datum")))
        #expect(!types.canProjectRead(.named("Datum"), to: .string))
        #expect(!types.canProjectRead(.named("Datum"), to: .modelValue))
        #expect(types.canProjectRead(.finite([.constant("d1")]), to: .named("Datum")))
        #expect(!types.canProjectRead(.finite([.string("d1")]), to: .named("Datum")))
    }

    @Test("generated enum transitions and exports retain model values and strings")
    func preservesFormalTags() throws {
        let authored = SetExpr<String>.literal(Expr(EncodedEnumDomain.Datum.text).assuming(String.self), Expr("e\u{301}"))
        let exactStrings: Set<TLAValue> = [.string("\u{e9}")]
        #expect(try compiledValue(authored.stateExpr) == .set(exactStrings))
        for value in EncodedEnumDomain.Datum.allCases {
            #expect(try compiledValue(Expr(value).rawValue.stateExpr) == .canonicalSwiftString(value.rawValue))
        }
        let scenario = try #require(EncodedEnumDomain.Machine.validationScenarios().first)
        let machines = try scenario.initialMachines()
        let token = try #require(TLAStateProjection.Token(validating: "value"))
        let expected: Set<TLAValue> = [.constant("d1"), .constant("d2"), .string("\u{e9}")]
        typealias Datum = EncodedEnumDomain.Datum
        let members: FormalSet<Datum> = [.first, .second, .text, .first]
        #expect(members.count == 3)
        #expect(members.tlaValue == .set(expected))
        #expect(FormalSet<Datum>(formalValue: members.tlaValue) == members)
        #expect(Set([members, FormalSet<Datum>(Datum.allCases.reversed())]).count == 1)
        var mapping: FormalDictionary<Datum, Datum> = [.first: .second, .second: .text]
        #expect(mapping.count == 2)
        #expect(mapping[.first]?.tlaValue == .constant("d2"))
        #expect(mapping[.second]?.tlaValue == .string("\u{e9}"))
        let before = mapping
        mapping[.second] = .first
        #expect(mapping != before)
        #expect(FormalDictionary<Datum, Datum>(formalValue: mapping.tlaValue) == mapping)
        #expect(machines.count == 3)
        #expect(try Set(machines.compactMap { try $0.formalProjection(of: $0.snapshot).value(for: token) }) == expected)
        let initial = try #require(machines.first)
        let states = EncodedEnumDomain.Datum.allCases.map {
            EncodedEnumDomain.State(chosen: 7, value: $0, rawText: initial.state.rawText, texts: initial.state.texts)
        }
        #expect(Set(states).count == 3)
        let actions = EncodedEnumDomain.Datum.allCases.map { EncodedEnumDomain.Action.select(next: $0) }
        #expect(Set(actions).count == 3)
        let rawToken = try #require(TLAStateProjection.Token(validating: "rawText"))
        let textsToken = try #require(TLAStateProjection.Token(validating: "texts"))
        let projection = try initial.formalProjection(of: initial.snapshot)
        #expect(projection.value(for: rawToken) == .string("\u{e9}"))
        #expect(projection.value(for: textsToken) == .set(exactStrings))
        #expect(initial.state.texts.count == 1)
        #expect(try initial.violatedInvariants(checking: [.CanonicalSpellingsAreOne], atLevel: 1).isEmpty)
        #expect(try EncodedEnumDomain.Machine.makeMachine(initial.state, configuration: initial.configuration).snapshot == initial.snapshot)
        // The initial text is the composed spelling; the decomposed one is the same string and the same state.
        let decomposedText = EncodedEnumDomain.State(chosen: initial.state.chosen, value: initial.state.value,
            rawText: "e\u{301}", texts: ["e\u{301}"])
        #expect(decomposedText == initial.state)
        #expect(Set([initial.state, decomposedText]).count == 1)
        #expect(try EncodedEnumDomain.Machine.makeMachine(decomposedText, configuration: initial.configuration).snapshot == initial.snapshot)
        let candidates = try initial.actionCandidates()
        #expect(candidates.count == 3)
        #expect(try Set(candidates.flatMap { try initial.formalCall(for: $0).arguments }) == expected)
        let firstConfiguration = try EncodedEnumDomain.Configuration(nominal: .first)
        let sameConfiguration = try EncodedEnumDomain.Configuration(nominal: .first)
        let secondConfiguration = try EncodedEnumDomain.Configuration(nominal: .second)
        #expect(firstConfiguration == sameConfiguration)
        #expect(firstConfiguration != secondConfiguration)
        #expect(Set([firstConfiguration, sameConfiguration, secondConfiguration]).count == 2)
        #expect(throws: GeneratedMachineStateDiagnostic.self) {
            _ = try EncodedEnumDomain.Configuration(nominal: .text)
        }
        let secondMachines = try EncodedEnumDomain.Machine.initialMachines(configuration: secondConfiguration)
        let secondMachine = try #require(secondMachines.first)
        #expect(throws: ExplorationError.configurationMismatch) {
            _ = try ReachabilityGraph(initialMachines: [initial, secondMachine], maximumStates: 3)
        }
        for var machine in machines {
            for value in EncodedEnumDomain.Datum.allCases {
                try machine.send(.select(next: value))
                let after = machine.state
                #expect(after.value.rawValue.utf8.elementsEqual(value.rawValue.utf8))
                #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == value.tlaValue)
                let reached = try machine.formalProjection(of: machine.snapshot)
                #expect(reached.value(for: rawToken) == .string("\u{e9}"))
                #expect(reached.value(for: textsToken) == .set(exactStrings))
                #expect(try machine.violatedInvariants(checking: [.CanonicalSpellingsAreOne, .RawValueSpelling], atLevel: 2).isEmpty)
                #expect(EncodedEnumDomain.Datum(formalValue: value.tlaValue)?.tlaValue == value.tlaValue)
            }
        }
        #expect(EncodedEnumDomain.Datum(formalValue: .string("d1")) == nil)
        #expect(EncodedEnumDomain.Datum(formalValue: .constant("e\u{301}")) == nil)
        #expect(EncodedEnumDomain.Datum.text.tlaValue == .string("\u{e9}"))
        #expect(EncodedEnumDomain.Datum.text.tlaValue != .string("e\u{301}"))
        let graph = try scenario.explore(maximumStates: 3)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.allSatisfy { $0.count == 3 })
        #expect(graph.safetyViolations.isEmpty)
        let text = try #require(machines.first { $0.state.value.rawValue.utf8.elementsEqual("\u{e9}".utf8) })
        #expect(try text.formalProjection(of: text.snapshot).value(for: token) == .string("\u{e9}"))
        let exactJSON = try TLAJSONStateProjection(validatingJSON: ["chosen": 7, "value": "\u{e9}", "rawText": "\u{e9}", "texts": ["\u{e9}"]])
        let exact = try #require(try text.selectedInitialMachine(from: exactJSON))
        #expect(exact.state.value == .text)
        #expect(exact.state.chosen == 7)
        #expect(try exact.formalProjection(of: exact.snapshot).value(for: token) == .string("\u{e9}"))
        let missingTextJSON = try TLAJSONStateProjection(validatingJSON:
            ["chosen": 7, "value": "\u{e9}", "rawText": "\u{e9}", "texts": [String]()])
        #expect(try text.selectedInitialMachine(from: missingTextJSON) == nil)
        let bundle = try compiledFixture(EncodedEnumDomain.self, in: "EnumEncodingFixtures.swift").render(validation: scenario).tlaBundle
        #expect(bundle.tla.contains("CONSTANTS d1, d2"))
        #expect(bundle.tla.contains(TLAValue.string("\u{e9}").description))
    }
}

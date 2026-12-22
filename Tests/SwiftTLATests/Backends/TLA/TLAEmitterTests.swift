import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Checked specification rendering")
struct TLAEmitterTests {
    @Test("Signed division uses a positive formal divisor")
    func rendersSignedDivision() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct SignedDivision {
                private(set) var value = 5
                @Action mutating func divide() { value = value / -2 }
                @Action mutating func remainder() { value = value % -2 }
            }
            """, declaration: "SignedDivision")
        #expect(try turn.definition("SwiftAbs") == "IF n < 0 THEN -n ELSE n")
        #expect(try turn.definition("SwiftDiv")
            == #"IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)"#)
        #expect(try turn.definition("SwiftRem") == "a - b * SwiftDiv(a, b)")
        #expect(try turn.definition("divide").contains("value' = SwiftDiv(value, -2)"))
        #expect(try turn.definition("remainder").contains("value' = SwiftRem(value, -2)"))
    }

    @Test("Powerset operands retain their grouping inside function domains")
    func groupsPowersetRangeOperand() throws {
        let interval = TLA.infix(.range, .int(1), .int(2))
        let domain = TLA.functionSet(interval, .prefix(.powerSet, interval))
        #expect(domain.syntax.is(FunctionSetExprSyntax.self))
        #expect(domain.syntax.operands.map { $0.as(ParenExprSyntax.self)?.expression.operatorText } == ["..", "SUBSET"])
        #expect(domain.text == "[(1..2) -> (SUBSET (1..2))]")
    }

    @Test("Typed instance arguments keep arithmetic, conditional order and function updates")
    func expressionArguments() throws {
        let sum = TLA.infix(.plus, .int(1), .int(2))
        let test = TLA.infix(.less, .int(1), sum)
        let predicate = TLA.ifThenElse(test, .bool(true), .bool(false))
        let tuple = TLA.tuple([.int(1), .int(2)])
        let update = TLA.except(tuple, index: .int(1), sum)
        let value = TLA.ifThenElse(predicate, update, tuple)
        #expect(value.syntax.is(IfExprSyntax.self))
        #expect(value.syntax.operands[0].is(IfExprSyntax.self))
        #expect(value.syntax.operands[1].is(ExceptExprSyntax.self))
        #expect(value.syntax.operands[2].is(TupleExprSyntax.self))
        let instance = TLADeclaration.instance(TLAName("Copy")!, of: TLAName("Target")!, with: [(TLAName("Items")!, value)])
        let module = TLAModule(name: TLAName("M")!, extending: [], [instance])
        let parsed = TLAPlusParser.Parser.parse(source: module.text)
        try #require(!parsed.hasError)
        let copy = try #require(parsed.module.units.first?.as(ModuleDefinitionDeclSyntax.self))
        #expect(copy.instantiation.withClause?.substitutions.first?.replacement.is(ParenExprSyntax.self) == true)
        #expect(copy.trimmedDescription == "Copy == INSTANCE Target WITH Items <- (IF IF 1 < 1 + 2 THEN TRUE ELSE FALSE "
            + "THEN [<<1, 2>> EXCEPT ![1] = 1 + 2] ELSE <<1, 2>>)")
    }

    @Test("Independent record comprehensions retain their Cartesian domain and skip unused operands")
    func rendersCartesianRecordDomains() throws {
        func product(_ outer: String, _ inner: String, right: String = "y", left: String = "x") throws -> String {
            let model = try checkedModel(source: """
                @TLAModel struct Grid {
                    struct Entry: Hashable { let right: Int; let left: Int }
                    let size: Int
                    private(set) var chosen: Entry
                    init(size: Int) {
                        self.size = size
                        chosen = #anyOf(Set((\(outer)).flatMap { x in
                            (\(inner)).map { y in Entry(right: \(right), left: \(left)) }
                        }))
                    }
                }
                """, declaration: "Grid")
            return try model.exported().tla
        }
        #expect(try product("0...size", "0...size").contains("[right: 0..size, left: 0..size]"))
        #expect(try product("0..<0", "0...2").contains("[right: 0..2, left: 0..0 - 1]"))
        #expect(try product("0...2", "0..<0").contains("[right: 0..0 - 1, left: 0..2]"))
        let fallible = try product("0..<0", "0...(1 / 0)")
        #expect(fallible.contains(#"ASSUME \A x \in 0..0 - 1 : 0 /= 0"#))
        #expect(fallible.contains("IF 0..0 - 1 = {} THEN {} ELSE [right: 0..SwiftDiv(1, 0), left: 0..0 - 1]"))
        #expect(try product("0...size", "0...x").contains("UNION"))
        for right in ["x", "0", "y + 1"] {
            #expect(try product("0...size", "1...2", right: right).contains("UNION"))
        }
    }

    @Test("Set members are preserved in nested values and the empty set stays distinct")
    func canonicalSetSerialization() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Sets {
                private(set) var nested: Set<Set<Int>> = [[], [2, 1]]
                private(set) var pair: Set<Int> = [2, 1]
                @Action mutating func reset() { pair = [] }
            }
            """, declaration: "Sets")
        #expect(try turn.definition("Init").contains("nested = {{}, {2, 1}}"))
        #expect(try turn.definition("Init").contains("pair = {2, 1}"))
        #expect(try turn.definition("reset").contains("pair' = {}"))
        let nested = TLAValue.set([.set([]), .set([.int(2), .int(1)])])
        #expect(nested == .set([.set([.int(1), .int(2)]), .set([])]))
        #expect(TLA.tuple([.int(2), .set([.int(1), .int(2)]), .int(1)]).text == "<<2, {1, 2}, 1>>")
    }

    @Test("Resolved action names reach enabledness, Next and simple fairness")
    func rendersResolvedActionNames() throws {
        // A low-level action may have punctuation where a Swift method cannot.
        let compiled = try TLASpec(name: "ResolvedActionNames", variables: [.init(name: "count", initial: .int(0))],
            actions: ["advance-step", "advance_step"].map { .init(name: $0, body: .unchanged(.named("count"))) },
            invariants: [.init(name: "CanAdvance", body: .enabledAction("advance-step")),
                .init(name: "CanAlsoAdvance", body: .enabledAction("advance_step"))]).compile()
        #expect(compiled.semantics.behavior.actions.map(\.renderedName) == ["advance_step", "advance_step__2"])
        for (marker, group, strength) in [("@Fair", ".weak", "WF"), ("@Fair(.strong)", ".strong", "SF")] {
            let turn = try CheckedTurn(source: """
                \(marker) @TLAModel struct ResolvedActionNames {
                    private(set) var count = 0
                    @TLAName("advance_step") \(marker) @Action mutating func first() {}
                    @TLAName("advance_step__2") @Action mutating func second() {}
                    @Invariant var CanAdvance: Bool { isEnabled(.action(.first)) }
                    @Invariant var CanAlsoAdvance: Bool { isEnabled(.action(.second)) }
                    @Fairness var group: FairnessRule<Action> { \(group)(anyOf: [.first, .second]) }
                }
                """, declaration: "ResolvedActionNames")
            #expect(try turn.definition("CanAdvance") == "ENABLED advance_step")
            #expect(try turn.definition("CanAlsoAdvance") == "ENABLED advance_step__2")
            let next = try turn.definition("Next")
            #expect(next.contains("\\/ advance_step\n"))
            #expect(next.contains("\\/ advance_step__2"))
            #expect(try turn.definition("group") == next)
            let spec = try turn.definition("Spec")
            #expect(spec.hasPrefix(#"Init /\ [][Next]_count"#))
            for action in ["advance_step", "Next", "group"] {
                #expect(spec.components(separatedBy: "\(strength)_count(\(action))").count == 2)
            }
        }
        for names in [["Spec"], ["Init"], ["count"], ["Next", "advance"], ["Next"],
                      ["WF_count"], ["SF_count"], ["_1"], ["WF_count", "_WF_count"], ["_1", "v_1"],
                      ["TRUE"], ["FALSE"], ["BOOLEAN"], ["STRING"], ["TRUE", "TRUE__2"]] {
            let varied = try TLASpec(name: "ResolvedActionNames", variables: [
                .init(name: "count", initial: .int(0))
            ], constants: [.init("Spec__2", .constant("Spec__2"))],
                actions: names.map { .init(name: $0, body: .unchanged(.named("count"))) },
                invariants: [.init(name: "CanAdvance", body: .enabledAction(names[0]))]).compile()
            let formalNames = Set(varied.semantics.behavior.actions.map(\.renderedName))
            #expect(formalNames.isDisjoint(with: ["Init", "Spec", "count", "Spec__2", "WF_count", "SF_count", "_1",
                                                 "TRUE", "FALSE", "BOOLEAN", "STRING"]))
            #expect(varied.semantics.behavior.actions.map(\.declaration.name) == names)
            if names.count > 1 { #expect(!formalNames.contains("Next")) }
            let methods = names.map { "@Action mutating func \($0)() {}" }.joined(separator: "\n")
            let turn = try CheckedTurn(source: """
                @TLAModel struct ResolvedActionNames {
                    let Spec__2 = 2
                    private(set) var count = 0
                    \(methods)
                    @Invariant var CanAdvance: Bool { isEnabled(.action(.\(names[0]))) }
                }
                """, declaration: "ResolvedActionNames")
            let actionName = try turn.action(names[0])
            #expect(try turn.definition("CanAdvance") == "ENABLED \(actionName)")
            #expect(try turn.definition(actionName).hasPrefix("UNCHANGED "))
        }
    }

    @Test("Action dependencies are declared before their enabledness consumers")
    func declaresActionsBeforeEnablednessConsumers() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct EnablednessOrder {
                private(set) var count = 0
                @Action mutating func advance() throws { try #when(isEnabled(.action(.ready))); count = 1 }
                @Action mutating func ready() {}
                @Invariant var CanAdvance: Bool { isEnabled(.action(.advance)) }
                @Constraint var StateConstraint: Bool { isEnabled(.action(.ready)) }
            }
            """, declaration: "EnablednessOrder")
        let rendered = turn.bundle.tla
        let ready = try #require(rendered.range(of: "ready =="))
        let advance = try #require(rendered.range(of: "advance =="))
        let invariant = try #require(rendered.range(of: "CanAdvance =="))
        let constraint = try #require(rendered.range(of: "StateConstraint =="))
        #expect(ready.lowerBound < advance.lowerBound)
        #expect(advance.lowerBound < invariant.lowerBound)
        #expect(ready.lowerBound < constraint.lowerBound)
    }

    @Test("Parameterized enabledness and whole-action fairness quantify finite domains")
    func quantifiesActionParameters() throws {
        for (marker, strength) in [("@Fair", "WF"), ("@Fair(.strong)", "SF")] {
            let turn = try CheckedTurn(source: """
                @TLAModel struct ParameterizedReferences {
                    private(set) var count = 0
                    \(marker) @Action mutating func advance(@In(1...2) amount: Int) { count = amount }
                    @Invariant var CanAdvance: Bool { (1...2).contains { amount in isEnabled(.action(.advance(amount: amount))) } }
                    @Fairness func promise(@In(1...2) amount: Int) -> FairnessRule<Action> {
                        .weak(anyOf: [.advance(amount: amount)])
                    }
                }
                """, declaration: "ParameterizedReferences")
            let action = #"\E amount \in 1..2 : advance(amount)"#
            #expect(try turn.definition("Next") == action)
            #expect(try turn.definition("CanAdvance") == #"\E amount \in 1..2 : IF amount \in 1..2 THEN ENABLED advance(amount) ELSE FALSE"#)
            #expect(try turn.definition("Spec").contains("\(strength)_count(\(action))"))
            let signature = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("promise(") })
            let binding = try #require(signature.wholeMatch(of: #/promise\((participant[0-9]*)\) == advance\((\w+)\)/#))
            #expect(binding.1 == binding.2)
            #expect(try turn.definition("Spec").contains("\\A \(binding.1) \\in 1..2 : WF_count(promise(\(binding.1)))"))
        }
    }

    @Test("Model values cannot alias module variables")
    func rejectsModelValueDeclarationCollision() throws {
        #expect(throws: CompilationDiagnostic.self) {
            _ = try TLASpec(name: "Collision", variables: [
                .init(name: "d1", initial: .constant("d1"))
            ], actions: [], invariants: []).compile()
        }
        let turn = try CheckedTurn(source: """
            @TLAModel struct Collision {
                \(Self.member)
                private(set) var d1: Member = .d1
            }
            """, declaration: "Collision")
        #expect(try turn.definition("Init") == "d1 = d1_")
        #expect(turn.bundle.cfg.contains("CONSTANT d1_ = d1\n"))
    }

    private static let member = """
        enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
            case d1
            static let finiteValues = allCases
            var tlaValue: TLAValue { .constant(rawValue) }
            init?(formalValue: TLAValue) {
                guard case .constant(let name) = formalValue else { return nil }
                self.init(rawValue: name)
            }
        }
        """

    @Test("Quantifier binders cannot capture model values discovered in their bodies")
    func avoidsModelValueCapture() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Capture {
                \(Self.member)
                private(set) var value: Member = .d1
                @Invariant var Check: Bool { Set([Member.d1]).allSatisfy { d1 in d1 == .d1 } }
            }
            """, declaration: "Capture")
        #expect(try turn.definition("Check").contains(#"\A d12 \in {d1} : d12 = d1"#))
    }

    @Test("Model values in nested literals are declared and assigned once", arguments: [
        "Member = .d1", "Set<Member> = [.d1]", "[Member] = [.d1, .d1]",
        "Row = Row(value: .d1)", "[Member: Set<Member>] = [.d1: [.d1]]"
    ])
    func declaresNestedModelValues(value: String) throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct ModelValues {
                \(Self.member)
                struct Row: Hashable { let value: Member }
                private(set) var value: \(value)
            }
            """, declaration: "ModelValues")
        #expect(turn.bundle.tla.components(separatedBy: "CONSTANT d1\n").count == 2)
        #expect(turn.exported.configuration.components(separatedBy: "CONSTANT d1 = d1\n").count == 2)
        #expect(turn.bundle.cfg.components(separatedBy: "CONSTANT d1 = d1\n").count == 2)
    }

    @Test("Structured operation syntax uses resolved operand positions and binding identities")
    func structuredOperationSyntax() throws {
        func name(_ text: String) -> TLA { .name(TLAName(text)!) }
        let a = name("a"), b = name("b")
        let operators: [(SwiftTLAExport.TLAInfixOperator, String)] = [
            (.plus, "a + b"), (.minus, "a - b"), (.times, "a * b"), (.modulus, "a % b"),
            (.equal, "a = b"), (.notEqual, "a /= b"), (.less, "a < b"), (.lessOrEqual, "a <= b"),
            (.greater, "a > b"), (.greaterOrEqual, "a >= b"), (.isIn, "a \\in b"),
            (.subsetOrEqual, "a \\subseteq b"), (.union, "a \\union b"),
            (.intersection, "a \\intersect b"), (.setDifference, "a \\ b"),
            (.concatenation, "a \\o b"), (.range, "a..b")
        ]
        for (operation, expected) in operators {
            let expression = TLA.infix(operation, a, b)
            #expect(expression.text == expected)
            #expect(expression.syntax.operands.map(\.trimmedDescription) == ["a", "b"])
        }
        let item = TLAName("item")!, items = name("Items")
        let sum = TLA.infix(.plus, .name(item), .int(1))
        let condition = TLA.infix(.greater, .name(item), .int(0))
        #expect(TLA.map(sum, item, in: items).text == #"{item + 1 : item \in Items}"#)
        #expect(TLA.quantified(.forAll, item, in: items, condition).text == #"\A item \in Items : item > 0"#)
        #expect(TLA.function(item, in: items, sum).text == #"[item \in Items |-> item + 1]"#)
        #expect(TLA.except(name("table"), index: name("key"), name("value")).text == "[table EXCEPT ![key] = value]")
        #expect(TLA.letIn(item, name("value"), name("body")).text == "LET item == value IN body")
        let nested = TLA.ifThenElse(.ifThenElse(name("condition"), .prefix(.not, name("guard")), .bool(false)),
            .ifThenElse(name("yes"), .bool(true), name("no")), .prefix(.not, name("fallback")))
        #expect(nested.text == "IF IF condition THEN ~guard ELSE FALSE THEN IF yes THEN TRUE ELSE no ELSE ~fallback")
        #expect(TLA.infix(.isIn, .int(1), name("members")).text == #"1 \in members"#)
    }

    @Test("Ordered conditions select their own value before any later condition")
    func orderedCaseSpelling() throws {
        let cases = [
            ("a ? b : (c ? d : e)", "IF a THEN b ELSE IF c THEN d ELSE e"),
            ("a ? b : (c ? d : (e ? f : g))", "IF a THEN b ELSE IF c THEN d ELSE IF e THEN f ELSE g"),
            ("a ? b : c", "IF a THEN b ELSE c")
        ]
        for (expression, expected) in cases {
            let turn = try CheckedTurn(source: """
                @TLAModel struct OrderedCases {
                    private(set) var a = true
                    private(set) var b = true
                    private(set) var c = true
                    private(set) var d = true
                    private(set) var e = true
                    private(set) var f = true
                    private(set) var g = true
                    @Invariant var order: Bool { \(expression) }
                }
                """, declaration: "OrderedCases")
            #expect(try turn.definition("order") == expected)
        }
        // An unmatched low-level CASE has no default, unlike a Swift conditional.
        let compilation = try TLASpec(name: "Cases", variables: [], actions: [], invariants: []).compile()
        let evaluator = IREvaluator(variableValues: [:], operators: compilation.semantics.operators)
        let first = CompiledCaseBranch(condition: .value(.boolean(false)), value: .value(.integer(1)))
        let second = CompiledCaseBranch(condition: .value(.boolean(true)), value: .value(.integer(2)))
        #expect(try evaluator.evaluate(.caseExpr(first, [second], otherwise: nil)) == .integer(2))
        #expect(throws: EvalError.noMatchingCase) { try evaluator.evaluate(.caseExpr(first, [], otherwise: nil)) }
    }

    @Test("Selected Boolean branches retain ordered evaluation failures in TLA output")
    func selectedBooleanFailures() throws {
        let expressions = [
            ("enabled && 1 % divisor == 0", "enabled => divisor /= 0"),
            ("enabled || 1 % divisor == 0", #"enabled \/ divisor /= 0"#),
            ("enabled ? true : 1 % divisor == 0", #"enabled \/ divisor /= 0"#),
            ("!(1 % divisor == 0)", "divisor /= 0")
        ]
        for (expression, guardText) in expressions {
            let turn = try CheckedTurn(source: """
                @TLAModel struct BooleanFailures {
                    private(set) var divisor = -2
                    private(set) var enabled = true
                    @Action mutating func compute() { enabled = \(expression) }
                }
                """, declaration: "BooleanFailures")
            // Swift remainder accepts a negative divisor. Only zero fails.
            #expect(try turn.definition(turn.safety("compute")) == guardText)
            #expect(try turn.definition(turn.failure("compute")).contains(#""divisionByZero", <<divisor>>"#))
            #expect(try turn.definition("compute").contains("SwiftRem(1, divisor)"))
        }
        let turn = try CheckedTurn(source: """
            @TLAModel struct BooleanFailures {
                private(set) var first = 0
                private(set) var second = 0
                private(set) var enabled = true
                @Action mutating func compute() { enabled = 1 % first == 0 && 1 % second == 0 }
            }
            """, declaration: "BooleanFailures")
        let failures = try turn.definition(turn.failure("compute"))
        let first = try #require(failures.range(of: #""divisionByZero", <<first>>"#))
        let second = try #require(failures.range(of: #""divisionByZero", <<second>>"#))
        #expect(failures.hasPrefix("IF first /= 0 THEN "))
        #expect(second.lowerBound < first.lowerBound)
    }

    @Test("Action and temporal grammar render resolved typed operands directly")
    func rendersResolvedOperands() throws {
        let selected = TLAName("selected")!, saved = TLAName("saved")!
        let count = TLA.name(TLAName("count")!)
        let assignment = TLA.infix(.equal, .prime(count), .int(1))
        let yes = TLA.bool(true), no = TLA.bool(false)
        let domain = TLA.set([.int(1)])
        let action = TLA.quantified(.exists, selected, in: domain, .letIn(saved, .int(1),
            .ifThenElse(yes, .infix(.and, assignment, .prefix(.unchanged, count)), .infix(.or, no, assignment))))
        #expect(action.text == #"\E selected \in {1} : LET saved == 1 IN IF TRUE THEN count' = 1 /\ UNCHANGED count ELSE FALSE \/ count' = 1"#)
        let exists = TLA.quantified(.exists, selected, in: domain, yes)
        #expect(TLA.infix(.equal, exists, yes).text == #"(\E selected \in {1} : TRUE) = TRUE"#)
        let properties: [(TLA, String)] = [
            (.prefix(.always, yes), "[]TRUE"), (.prefix(.eventually, yes), "<>TRUE"),
            (.prefix(.always, .prefix(.eventually, yes)), "[]<>TRUE"),
            (.prefix(.eventually, .prefix(.always, yes)), "<>[]TRUE"),
            (.infix(.leadsTo, yes, no), "TRUE ~> FALSE")
        ]
        for (property, expected) in properties { #expect(property.text == expected) }
    }

    @Test("Direct assignments guard fallible values and report their failures")
    func guardsFallibleDirectAssignment() throws {
        // DieHardest used to exhaust the Debug worker stack while visiting a
        // fallible operand under nested actions. Keep both predicate queries deep.
        let guards = (0..<64).map { "try #when(\($0.isMultiple(of: 3)))" }.joined(separator: "\n")
        let turn = try CheckedTurn(source: """
            @TLAModel struct DirectAssignment {
                private(set) var result = 0
                @Action mutating func pick() { result = #choose(from: Set<Int>()) { candidate in true } }
                @Action mutating func missing() { result = #choose(from: Set([1])) { candidate in false } }
                @Action mutating func divide() { result = 1 / 0 }
                @Action mutating func nested() throws {
                    \(guards)
                    result = #choose(from: Set<Int>()) { candidate in true }
                }
                @Action mutating func guarded() throws {
                    \(guards)
                    result = 1 / 0
                }
            }
            """, declaration: "DirectAssignment")
        for (name, reason) in [("pick", "noSatisfyingChoice"), ("missing", "noSatisfyingChoice"), ("divide", "divisionByZero")] {
            let action = try turn.definition(name)
            #expect(try action.hasPrefix("IF \(turn.safety(name)) THEN result' = "))
            #expect(action.hasSuffix("ELSE FALSE"))
            #expect(try turn.definition(turn.failure(name)).contains("\"\(reason)\""))
            #expect(turn.bundle.cfg.contains("INVARIANT \(name)_defined\n"))
        }
        #expect(try turn.definition(turn.safety("pick")) == #"{candidate \in {} : TRUE} /= {}"#)
        #expect(try turn.definition(turn.safety("missing")).contains(#"\in {1} : FALSE} /= {}"#))
        #expect(try turn.definition("pick").contains(#"SwiftMin({candidate \in {} : TRUE})"#))
        #expect(try turn.definition(turn.safety("divide")) == "0 /= 0")
        for (deep, direct) in [("nested", "pick"), ("guarded", "divide")] {
            let predicate = try turn.definition(turn.safety(deep))
            #expect(predicate.components(separatedBy: "TRUE => ").count == 23)
            #expect(predicate.components(separatedBy: "FALSE => ").count == 43)
            #expect(try turn.definition(turn.failure(deep)) == turn.definition(turn.failure(direct)))
        }
    }

    @Test("A failed first scheduled write has an empty prefix and a direct failure has no write prefix")
    func distinguishesAbsentAndEmptyFailurePrefixes() throws {
        let source = """
            @TLAModel
            struct FailurePrefixes {
                private(set) var result = 0
                private(set) var operand = 9223372036854775807
                @Action mutating func direct() throws {
                    try #when(1 + operand > 0)
                    result = 1
                }
                @Action mutating func scheduled() {
                    result = 1 + operand
                }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "FailurePrefixes")
        let direct = try turn.definition(turn.failure("direct"))
        let scheduled = try turn.definition(turn.failure("scheduled"))
        #expect(direct == scheduled)
        #expect(direct.contains(#""integerOverflow.addition", <<<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>, operand>>"#))
        // A failing guard has no write site. A failed first assignment has a site with no predecessors.
        let reports = turn.exported.checks.actionSites
        #expect(reports.count == 1)
        let site = try turn.definition(turn.sites("scheduled"))
        #expect(site.contains("site |-> 0, target |-> 0, before |-> <<>>"))
    }

    @Test("Infallible assignments do not emit an evaluation-failure invariant")
    func omitsInfallibleEvaluationCheck() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct InfallibleAssignment {
                private(set) var result = 0
                @Action mutating func advance() { result = 1 }
            }
            """, declaration: "InfallibleAssignment")
        #expect(turn.bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") } == ["INVARIANT TypeOK"])
        #expect(turn.exported.checks.actionSafety.isEmpty)
        #expect(turn.exported.checks.actionFailure.isEmpty)
    }

    @Test("A successful left action exposes a right-hand evaluation failure")
    func reportsFailureAfterConjunctiveAssignment() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct ConjunctiveFailure {
                private(set) var result = 0
                @Action mutating func divide() { result = 1; result = 1 / 0 }
                @Action mutating func pick() { result = 1; result = #choose(from: Set<Int>()) { candidate in true } }
            }
            """, declaration: "ConjunctiveFailure")
        for (name, reason) in [("divide", "divisionByZero"), ("pick", "noSatisfyingChoice")] {
            #expect(try turn.definition(turn.failure(name)).contains("\"\(reason)\""))
            let before = try turn.definition(turn.before(name))
            #expect(before.hasPrefix("LET __write"))
            #expect(before.contains(" == 1 IN <<__write"))
            #expect(try turn.definition(turn.sites(name)).contains("site |-> 1, target |-> 0, before |-> <<[binding |-> 0, target |-> 0]>>"))
        }
    }

    @Test("An undefined existential domain disables its TLA action and reports the failure")
    func guardsUndefinedChoiceDomain() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct UndefinedChoiceDomain {
                private(set) var result = 0
                @Action mutating func pick() throws {
                    let candidate = try #oneOf(Set([1 / result]))
                    result = candidate
                }
            }
            """, declaration: "UndefinedChoiceDomain")
        #expect(try turn.definition("pick") == #"IF result /= 0 THEN \E candidate \in {SwiftDiv(1, result)} : result' = candidate ELSE FALSE"#)
        #expect(try turn.definition(turn.failure("pick")).contains(#""divisionByZero", <<result>>"#))
    }

    @Test("Sibling lexical scopes stay separate in rendered state and action expressions")
    func delimitsSiblingLexicalScopes() throws {
        let item = TLAName("item")!, yes = TLA.bool(true), domain = TLA.set([.int(1)])
        let scopes = [
            TLA.quantified(.forAll, item, in: domain, yes),
            .quantified(.exists, item, in: domain, yes),
            .choose(item, in: domain, yes),
            .letIn(item, domain, yes),
            .ifThenElse(yes, yes, yes)
        ]
        for scope in scopes {
            let siblings = TLA.infix(.equal, scope, scope)
            #expect(siblings.text == "(\(scope.text)) = (\(scope.text))")
            #expect(TLA.infix(.and, scope, scope).text == "(\(scope.text)) /\\ (\(scope.text))")
            #expect(siblings.syntax.operands.allSatisfy { $0.is(ParenExprSyntax.self) })
        }
        let turn = try CheckedTurn(source: """
            @TLAModel struct SiblingOperators {
                private(set) var value = 0
                private var item: Bool { true }
                @Invariant var Check: Bool { item && item }
                @Invariant var distinct: Bool {
                    Set([1]).allSatisfy { n in n == value } && Set([2]).allSatisfy { n in n == value }
                }
            }
            """, declaration: "SiblingOperators")
        #expect(try turn.definition("item") == "TRUE")
        #expect(try turn.definition("Check").hasPrefix("item /\\ item"))
        #expect(try turn.definition("distinct") == #"(\A n \in {1} : n = value) /\ (\A n2 \in {2} : n2 = value)"#)
    }

    @Test("Nested checked views render their operands once without capturing source names")
    func checkedViewsPreserveOperandOwnership() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct CheckedViews {
                private(set) var _checkedValue = 1
                @Action mutating func read() { let _checkedValue = [self._checkedValue]; self._checkedValue = _checkedValue[0] }
            }
            """, declaration: "CheckedViews")
        let value = try turn.definition("read")
        #expect(value.contains("LET _checkedValue2 == <<_checkedValue>> IN _checkedValue' = _checkedValue2[0 + 1]"))
        #expect(try turn.definition(turn.safety("read")).contains("LET _checkedValue2 == <<_checkedValue>> IN "))
        let compilation = try TLASpec(name: "Views", variables: [], actions: [], invariants: []).compile()
        let evaluator = IREvaluator(variableValues: [:], operators: compilation.semantics.operators)
        var nested = IRExpr.value(.integer(123456789))
        for _ in 0..<64 { nested = .assertView(nested, .integer) }
        #expect(try evaluator.evaluate(nested) == .integer(123456789))
        let bindings = (1..<64).map { "let stored\($0) = stored\($0 - 1) + 1" }.joined(separator: "\n")
        let long = try checkedModel(source: """
            @TLAModel struct LongView {
                private(set) var result = 0
                @Action mutating func read() {
                    let stored0 = 123456789
                    \(bindings)
                    result = stored63
                }
            }
            """, declaration: "LongView").exported().tla
        #expect(long.components(separatedBy: "123456789").count == 2)
        #expect(long.components(separatedBy: "LET stored").count == 65)
        #expect(long.utf8.count < 20_000)
    }

    @Test("Sequence reads use the bounds of the operand at each read site")
    func sequenceViewsShareChecksAtTheirReadSites() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct ReadViews {
                private(set) var items: [Int] = [1]
                private(set) var words: [String] = ["ok"]
                private(set) var number = 0
                private(set) var word = ""
                @Action mutating func read() { number = items[0] }
                @Action mutating func text() { word = words[0] }
                @Action mutating func afterWrite() { items = [number]; number = items[0] }
            }
            """, declaration: "ReadViews")
        for (action, operand) in [("read", "items"), ("text", "words"), ("afterWrite", "<<number>>")] {
            let predicate = try turn.definition(turn.safety(action))
            #expect(predicate == "0 \\in 0..Len(\(operand)) - 1")
            #expect(try turn.definition(action).contains("\(operand)[0 + 1]"))
        }
        #expect(try turn.definition("TypeOK").contains(#"items \in Seq(Int)"#))
        #expect(try turn.definition("TypeOK").contains(#"words \in Seq(STRING)"#))
    }

    @Test("compilation rejects a module name that requires renderer rewriting")
    func compilationRejectsInvalidModuleName() {
        for name in ["Invalid Root", "MODULE"] {
            do {
                _ = try TLASpec(name: name, variables: [], actions: [], invariants: []).compile()
                Issue.record("Expected an invalid module name diagnostic for \(name).")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .invalidSpecificationName)
                #expect(diagnostic.stage == .validation)
            } catch {
                Issue.record("Expected CompilationDiagnostic, got \(error).")
            }
        }
    }

    @Test("an invalid closure cannot render a bundle")
    func invalidClosureHasNoRenderedOutcome() throws {
        let invalid = TLASpec(
            name: "InvalidRoot",
            variables: [],
            actions: [],
            invariants: [],
            importConfigurations: [.init(moduleName: "Missing", replacements: [])]
        )
        #expect(throws: CompilationDiagnostic.self) {
            try invalid.compile()
        }
    }

    @Test("A shared dependency has one module and a path for each owner")
    func renderDeduplicatesClosureDependencies() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Support { private(set) var count = 0 }
            @TLAModel struct Left {
                private(set) var count = 0
                @Refinement var support: Support { Support(count: count) }
            }
            @TLAModel struct Right {
                private(set) var count = 0
                @Refinement var support: Support { Support(count: count) }
            }
            @TLAModel struct Root {
                private(set) var count = 0
                @Refinement var left: Left { Left(count: count) }
                @Refinement var right: Right { Right(count: count) }
            }
            """, declaration: "Root", identity: CompilationIdentity(value: "root"))
        let bundle = turn.bundle
        #expect(bundle.files.map(\.name) == ["Left", "Right", "Support", "Root"])
        #expect(Set(bundle.files.map(\.name)).count == bundle.files.count)
        guard case let .compiled(_, ownership, dependencies) = bundle.provenance else {
            Issue.record("A checked model with a native identity produced an external bundle.")
            return
        }
        #expect(ownership.map(\.moduleName) == ["Root", "Left", "Support", "Right", "Support"])
        #expect(ownership.map(\.structuralPath) == [
            [], ["left_target"], ["left_target", "support_target"], ["right_target"], ["right_target", "support_target"]
        ])
        #expect(dependencies.map(\.importingModule) == ["Root", "Left", "Root", "Right"])
        #expect(dependencies.map(\.importedModule) == ["Left", "Support", "Right", "Support"])
    }

    @Test("compilation rejects malformed CASE expressions")
    func compilationRejectsMalformedCases() {
        let cases: [(StateExpr, String)] = [
            (.caseExpr([.bool(true)], nil), "an unmatched CASE branch"),
            (.caseExpr([], nil), "no CASE branches"),
            (.caseExpr([], .int(1)), "no CASE branches")
        ]

        for (index, testCase) in cases.enumerated() {
            let specification = TLASpec(
                name: "MalformedCase\(index)",
                variables: [],
                actions: [],
                invariants: [],
                formalOperatorDefinitions: [
                    .init(name: "Choice", parameters: [], body: testCase.0)
                ]
            )
            do {
                _ = try specification.compile()
                Issue.record("Expected malformed CASE expression \(index) to fail compilation.")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .invalidFormalDeclaration)
                #expect(diagnostic.stage == .validation)
                #expect(diagnostic.actual == testCase.1)
            } catch {
                Issue.record("Expected CompilationDiagnostic, got \(error).")
            }
        }
    }
}

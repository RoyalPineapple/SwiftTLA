import Testing

@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Typed facade contracts")
struct TypedFacadeContractTests {
  typealias Packet = GeneratedSwiftRecord.Packet

  @Test("indexed writable locations remain readable through their assignment-target contract")
  func indexedAssignmentTargets() {
    func read<Target: AssignmentTarget>(_ target: Target) -> Expr<Target.Value> {
      target.expr
    }
    let cars = Var<Function<CarID, Int>>("cars")
    let concrete = cars[CarID.carA]
    let symbolic = cars[Expr(CarID.carB)]
    let concreteMatches: Bool = read(concrete).stateExpr == cars.expr[CarID.carA].stateExpr
    let symbolicMatches: Bool = read(symbolic).stateExpr == cars.expr[Expr(CarID.carB)].stateExpr
    #expect(concreteMatches)
    #expect(symbolicMatches)
  }

  @Test("Boolean expressions and literals compose temporal implications")
  func typedTemporalImplications() {
    let ready = Var<Bool>("ready")
    let completed = Expr<Bool>(true)
    #expect(ready.leadsTo(completed).map(\.stateExpr) == .leadsTo(.variable("ready"), .value(.bool(true))))
    #expect(completed.leadsTo(false).map(\.stateExpr) == .leadsTo(.value(.bool(true)), .value(.bool(false))))
    #expect(true.leadsTo(ready).map(\.stateExpr) == .leadsTo(.value(.bool(true)), .variable("ready")))
  }

  @Test("Boolean literals compose on either side of typed comparisons", arguments: [false, true])
  func booleanLiteralComparisons(value: Bool) throws {
    let expression = Expr(value)
    let opposite: Bool = !value
    let predicates: [Expr<Bool>] = [
      expression == value, value == expression,
      expression != opposite, opposite != expression
    ]
    for predicate in predicates {
      #expect(try compiledValue(predicate.raw) == .bool(true))
    }
  }

  @Test("Native predicates short-circuit and symbolic predicates retain their one-based reads")
  func nativeAndSymbolicReads() throws {
    let values = [4, 7]
    func accepted(_ slot: Int) -> Bool {
      slot >= 0 && slot < values.count && values[slot] == values[1] && values[slot] != values[0]
    }
    #expect(!accepted(-1))
    #expect(!accepted(values.count))

    let slot = Var<Int>("slot")
    let read = values[slot + 1]
    let same = read == Expr(7)
    let different = read != Expr(4)
    let predicate = same && different
    for index in values.indices {
      #expect(try compiledValue(predicate.raw, values: [("slot", .int(index))]) == .bool(accepted(index)))
    }
  }

  @Test("Set comparisons accept equal and distinct formal storage types")
  func symbolicSetComparisons() throws {
    let left = Set([4, 7]).expr
    let right = Set([7, 4]).expr
    let other = SetExpr<Int>.literal(4)
    let equal = left == right
    let unequal = left != right
    let differentStorage = left != other
    #expect(try compiledValue(equal.raw) == .bool(true))
    #expect(try compiledValue(unequal.raw) == .bool(false))
    #expect(try compiledValue(differentStorage.raw) == .bool(true))
  }

  @Test("Integer-backed identities compare within their declared domain")
  func orderedIdentityPredicates() throws {
    enum Rank: Int, FiniteTLAValueDomain {
      case low = 1, high = 2
      static var defaultValue: Self { .low }
      static let finiteValues: [Self] = [.low, .high]
    }
    let low = Expr(Rank.low)
    let high = Expr(Rank.high)
    let ordered: Expr<Bool> = low < high && low <= high && high > low && high >= low
    #expect(try compiledValue(ordered.raw) == .bool(true))
    #expect(try compiledValue((high < low).raw) == .bool(false))
  }

  enum CarID: String, CaseIterable, FiniteTLAValueDomain {
    case carA
    case carB

    static var defaultValue: Self { .carA }
    static let finiteValues = allCases
  }

  enum PersonID: String, CaseIterable, FiniteTLAValueDomain {
    case alice
    case bob

    static var defaultValue: Self { .alice }
    static let finiteValues = allCases
  }

  @Test("Conditional branches retain enum context for values and expressions")
  func conditionalBranchesAcceptEnumLiterals() throws {
    let person = PersonID.bob.expr
    let literalFirst = If(true, then: .alice, else: person)
    let literalLast = If(false, then: person, else: .alice)
    #expect(try compiledValue(literalFirst.stateExpr) == .string("alice"))
    #expect(try compiledValue(literalLast.stateExpr) == .string("alice"))
  }

  @Test("Collection expressions retain contextual enum literals")
  func collectionExpressionsAcceptEnumLiterals() throws {
    let empty = SetExpr<PersonID>().expr
    let inserted = empty.inserting(.alice)
    #expect(try compiledValue(inserted.stateExpr) == .set([.string("alice")]))
    #expect(try compiledValue(inserted.contains(.alice).stateExpr) == .bool(true))
    let sequence = TupleExpr<PersonID>().expr.appending(.alice)
    #expect(try compiledValue(sequence.stateExpr) == .tuple([.string("alice")]))
  }

  @Test("typed record reads, set mutation, and function updates evaluate")
  func typedFacadeLowersAndEvaluates() throws {
    let cars = Var<Function<CarID, Packet>>("cars")
    let calls = Var<SetExpr<PersonID>>("calls")

    #expect(
      cars[.carA].count.raw
        == .recordAccess(
          .functionApply(.variable("cars"), .value(.string("carA"))),
          "count"
        ))
    #expect(
      calls.inserting(.alice)
        == .assign(
          .named("calls"),
          .union(.variable("calls"), .setLiteral([.value(.string("alice"))]))
        ))

    let update = cars.updating(.carA) { car in
      Packet.expression(count: 2, ready: car.ready)
    }
    let expected = StateExpr.except(
      .variable("cars"),
      .value(.string("carA")),
      .recordLiteral(.init(orderedFields: [
        .init(name: "count", value: .int(2)),
        .init(name: "ready", value: .recordAccess(
          .functionApply(.variable("cars"), .value(.string("carA"))), "ready"))
      ]))
    )
    #expect(update.raw == expected)

    let value = try compiledValue(update.raw, values: [
      ("cars", .function([
        .string("carA"): .record(["count": .int(0), "ready": .bool(false)]),
        .string("carB"): .record(["count": .int(1), "ready": .bool(true)])
      ]))
    ])
    #expect(
      value
        == .function([
          .string("carA"): .record(["count": .int(2), "ready": .bool(false)]),
          .string("carB"): .record(["count": .int(1), "ready": .bool(true)])
        ]))
  }

  @Test("ordinary Swift record expressions are usable as set elements")
  func recordExpressionSetOperationsLowerAndEvaluate() throws {
    let closed = Packet.expression(count: 0, ready: false)
    let open = Packet.expression(count: 1, ready: true)
    let cars = Function<CarID, Packet>.literal((.carA, closed), (.carB, open))
    let calls = Var<SetExpr<Packet>>("calls")
    let literal = SetExpr<Packet>.literal(closed, open)

    #expect(
      closed.raw == .recordLiteral(.init(orderedFields: [
        .init(name: "count", value: .int(0)), .init(name: "ready", value: .bool(false))
      ])))
    #expect(literal.raw == .setLiteral([closed.raw, open.raw]))
    #expect(
      calls.inserting(closed)
        == .assign(.named("calls"), .union(.variable("calls"), .setLiteral([closed.raw]))))
    #expect(
      calls.removing(closed)
        == .assign(.named("calls"), .setDifference(.variable("calls"), .setLiteral([closed.raw]))))
    #expect(calls.contains(closed).raw == .in(closed.raw, .variable("calls")))
    guard case .functionLiteral = cars.raw else {
      Issue.record("Expected the typed function literal to lower to StateExpr.functionLiteral")
      return
    }
    #expect(
      try compiledValue(cars.raw)
        == .function([
          .string("carA"): .record(["count": .int(0), "ready": .bool(false)]),
          .string("carB"): .record(["count": .int(1), "ready": .bool(true)])
        ]))
  }

  @Test("finite string domains choose a declared default")
  func finiteDomainDefaultIsValidatedAndUsable() {
    #expect(CarID.defaultValue == .carA)
    #expect(PersonID.defaultValue == .alice)
    #expect(CarID.tlaValues == [.string("carA"), .string("carB")])
  }

  @Test("An external client cannot erase expression types or access package-only statement builders")
  func invalidTypedFacadeUsesDoNotTypeCheck() throws {
    let setup = #"""
    import SwiftTLA

    enum CarID: String, FiniteTLAValueDomain {
      case car
      static var defaultValue: Self { .car }
      static let finiteValues = [CarID.car]
    }
    enum PersonID: String, FiniteTLAValueDomain {
      case person
      static var defaultValue: Self { .person }
      static let finiteValues = [PersonID.person]
    }
    let cars = Expr<Function<CarID, Int>>(.variable("cars"))
    let validIndex: Expr<Int> = cars[CarID.car]
    let rawValue: TLAValue = .int(0)
    let rawExpr = Expr<TLAValue>(.variable("raw"))
    let explicitValue = StateExpr.value(.int(1))
    """#
    let wrongBool = "'Int' and 'Bool'"
    let wrongSet = "'Int' conform to 'FormalSetValue'"
    var cases: [(statement: String, reason: String)] = [
      ("let wrongIndex: Expr<Int> = cars[PersonID.person]", "no exact matches in call to subscript"),
      ("let exists = Exists(in: SetExpr<Int>.literal(1)) { _ in Expr<Int>(1) }", wrongBool),
      ("let forall = ForAll(in: SetExpr<Int>.literal(1)) { _ in Expr<Int>(1) }", wrongBool),
      ("let condition = If(Expr<Int>(1), then: 1, else: 2)", wrongBool),
      ("let intersection = SetExpr<Int>.literal(1).intersection(Expr<Int>(1))", wrongSet),
      ("let subset = SetExpr<Int>.literal(1).isSubset(of: Expr<Int>(1))", wrongSet),
      (#"let lower = IntRange("zero", through: 1)"#, "no exact matches in call to global function 'IntRange'"),
      ("let upper = IntRange(0, through: true)", "no exact matches in call to global function 'IntRange'"),
      (#"let range = IntRange(Expr<String>("zero"), through: Expr<Int>(1))"#, "'String' and 'Int'"),
      ("let source = Expr<Int>(1).leadsTo(Expr<Bool>(true))", wrongBool),
      ("let target = Expr<Bool>(true).leadsTo(Expr<Int>(1))", wrongBool),
      (#"let string = { (f: LocalRecursion<Int, Int>) in f("wrong") }"#, "'Int' and 'String'"),
      ("let boolean = { (f: LocalRecursion<Int, Int>) in f(Expr<Bool>(true)) }", wrongBool),
      (#"let output = LetRec("Output", over: IntRange(0, through: 1), taking: Int.self, { (_: LocalRecursion<Int, Int>, _: WithValue<Int>) in true }, in: { f in f(0) })"#, wrongBool),
      (#"let result: Expr<Int> = LetRec("Result", over: IntRange(0, through: 1), taking: Int.self, { (_: LocalRecursion<Int, Int>, _: WithValue<Int>) in 1 }, in: { _ in true })"#, "'Expr<Bool>' to type 'Expr<Int>'"),
      (#"let widened = TLASpec("WidenedBuilder") {}"#, "'TLASpec' initializer is inaccessible"),
    ]
    for name in ["Guard", "Assert", "Macro", "Do", "SpecComponent", "MacroParameter", "Var", "ActionExpr", "ActionTarget"] {
      cases.append(("let hidden\(name) = \(name)", "cannot find '\(name)' in scope"))
    }
    for member in ["becomes(explicitValue)", "floor", "updated(at: 1, to: 2)", "applying(1)", "isIn(StateExpr.set([1]))",
                   "flattened", "subsets", "domain", "integerDivided(by: 1)"] {
      let name = member.prefix { $0 != "(" }
      cases.append(("let value_\(name) = rawValue.\(member)", "has no member '\(name)'"))
      cases.append(("let expr_\(name) = rawExpr.\(member)", "has no dynamic member '\(name)'"))
    }
    for (receiver, prefix) in [("rawValue", "value"), ("rawExpr", "expr")] {
      let typed = "'StateExpr' conform to 'TypedExpression'"
      for (member, reason) in [
        ("union(StateExpr.set([1]))", typed), ("intersection(StateExpr.set([1]))", typed),
        ("subtracting(StateExpr.set([1]))", typed), ("isSubset(of: StateExpr.set([1]))", typed),
        ("cardinality", "FormalSetValue"), ("isEmpty", "property 'isEmpty'"), ("count", "property 'count'"),
        ("head", "FormalSequenceValue"), ("tail", "FormalSequenceValue"),
        ("filtering(.value(.bool(true)))", "FormalSetValue"), ("mapping(.value(.int(1)))", "FormalSetValue"),
        ("appending(.value(.int(1)))", "FormalSequenceValue"), ("concatenating(.tupleLiteral([]))", "FormalSequenceValue"),
        ("at(1)", "method 'at'"),
      ] {
        let name = member.prefix { $0 != "(" }
        cases.append(("let \(prefix)_\(name) = \(receiver).\(member)", reason))
      }
    }

    // One external compilation. Each declaration owns its diagnostic, even when two have the same reason.
    let preamble = setup.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let source = (preamble + cases.map(\.statement)).joined(separator: "\n")
    let client = try runExternalGeneratedConsumer(files: [("Facade.swift", source)], run: false)
    #expect(client.status != 0)
    let errors = client.output.split(separator: "\n").filter { $0.contains(": error:") }
    for index in preamble.indices {
      #expect(!errors.contains { $0.contains("Facade.swift:\(index + 1):") }, "Invalid client setup: \(preamble[index])")
    }
    for (index, item) in cases.enumerated() {
      let diagnostics = errors.filter { $0.contains("Facade.swift:\(preamble.count + index + 1):") }
      #expect(diagnostics.contains { $0.contains(item.reason) }, "\(item.statement) expected \(item.reason), got \(diagnostics)")
    }
  }

  @Test("malformed struct operations report source-local errors")
  func invalidTypedDSLReportsSourceLocalDiagnostics() throws {
    func client(field: String, domain: String) -> String {
      """
      import SwiftTLA
      import SwiftTLAMacros

      @TLAModel
      struct CarPark {
          enum CarID: String, FiniteTLAValueDomain { case one }
          struct Car: Hashable, Sendable { var floor: Int }
          private(set) var cars: [CarID: Car] = [CarID.one: Car(floor: 0)]

          @Action mutating func advance() {
              cars[.one]!.\(field) = 2
          }
      }

      @TLAModel
      struct Selection {
          private(set) var selected = 0

          @Action mutating func select(@In(\(domain)) person: Int) {
              selected = person
          }
      }

      @main struct Client {
          static func main() {
              var lot = CarPark()
              lot.advance()
              print(lot.cars[.one]!.floor)
          }
      }
      """
    }

    let valid = try runExternalGeneratedConsumer(client(field: "floor", domain: "Set([1])"))
    try #require(valid.status == 0, "\(valid.output)")
    #expect(valid.output == "2\n")

    let wrongDomain = #"Set(["alice"])"#
    let source = client(field: "person", domain: wrongDomain)
    let invalid = try runExternalGeneratedConsumer(files: [("Writes.swift", source)], run: false)
    try #require(invalid.status != 0)
    let errors = invalid.output.split(separator: "\n").filter { $0.contains(": error:") }
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    for (token, reason) in [
      ("person = 2", "Value of type 'Car' has no member 'person'."),
      (wrongDomain, "The domain of 'person' is a finite collection of the parameter's type."),
    ] {
      let row = try #require(lines.firstIndex { $0.contains(token) })
      let start = try #require(lines[row].firstRange(of: token)?.lowerBound)
      let column = lines[row][..<start].utf8.count + 1
      let location = "Writes.swift:\(row + 1):\(column): error:"
      #expect(errors.contains { $0.contains(location) && $0.contains(reason) }, "Expected \(location) \(reason), got \(errors)")
    }
  }

  @Test("formal AST construction is explicit")
  func formalASTConstructionIsExplicit() {
    let raw = Var<TLAValue>("raw")
    let expression = StateExpr.variable(raw.name)
    let action = ActionExpr.assign(.named(raw.name), expression.updated(at: 1, to: 2))

    #expect(
      action
        == .assign(
          .named("raw"),
          .except(.variable("raw"), .value(.int(1)), .value(.int(2)))
        ))
  }
}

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
let wrongDomain = cars[.person]
let rawValue: TLAValue = .int(0)
let rawExpr = Expr<TLAValue>(.variable("raw"))
let explicitValue = StateExpr.value(.int(1))

let valueRawAssignment = rawValue.becomes(explicitValue)
let exprRawAssignment = rawExpr.becomes(explicitValue)
let valueDynamicMember = rawValue.floor
let exprDynamicMember = rawExpr.floor

let valueUpdated = rawValue.updated(at: 1, to: 2)
let exprUpdated = rawExpr.updated(at: 1, to: 2)
let valueApplying = rawValue.applying(1)
let exprApplying = rawExpr.applying(1)
let valueUnion = rawValue.union(StateExpr.set([1]))
let exprUnion = rawExpr.union(StateExpr.set([1]))
let valueIntersection = rawValue.intersection(StateExpr.set([1]))
let exprIntersection = rawExpr.intersection(StateExpr.set([1]))
let valueSubtracting = rawValue.subtracting(StateExpr.set([1]))
let exprSubtracting = rawExpr.subtracting(StateExpr.set([1]))
let valueSubset = rawValue.isSubset(of: StateExpr.set([1]))
let exprSubset = rawExpr.isSubset(of: StateExpr.set([1]))
let valueMembership = rawValue.isIn(StateExpr.set([1]))
let exprMembership = rawExpr.isIn(StateExpr.set([1]))

let valueCardinality = rawValue.cardinality
let exprCardinality = rawExpr.cardinality
let valueIsEmpty = rawValue.isEmpty
let exprIsEmpty = rawExpr.isEmpty
let valueFlattened = rawValue.flattened
let exprFlattened = rawExpr.flattened
let valueSubsets = rawValue.subsets
let exprSubsets = rawExpr.subsets
let valueDomain = rawValue.domain
let exprDomain = rawExpr.domain
let valueCount = rawValue.count
let exprCount = rawExpr.count
let valueHead = rawValue.head
let exprHead = rawExpr.head
let valueTail = rawValue.tail
let exprTail = rawExpr.tail

let valueFiltering = rawValue.filtering(.value(.bool(true)))
let exprFiltering = rawExpr.filtering(.value(.bool(true)))
let valueMapping = rawValue.mapping(.value(.int(1)))
let exprMapping = rawExpr.mapping(.value(.int(1)))
let valueAppending = rawValue.appending(.value(.int(1)))
let exprAppending = rawExpr.appending(.value(.int(1)))
let valueConcatenating = rawValue.concatenating(.tupleLiteral([]))
let exprConcatenating = rawExpr.concatenating(.tupleLiteral([]))
let valueAt = rawValue.at(1)
let exprAt = rawExpr.at(1)
let valueIntegerDivision = rawValue.integerDivided(by: 1)
let exprIntegerDivision = rawExpr.integerDivided(by: 1)

print(
  wrongDomain,
  valueRawAssignment,
  exprRawAssignment,
  valueDynamicMember,
  exprDynamicMember,
  valueUpdated,
  exprUpdated,
  valueApplying,
  exprApplying,
  valueUnion,
  exprUnion,
  valueIntersection,
  exprIntersection,
  valueSubtracting,
  exprSubtracting,
  valueSubset,
  exprSubset,
  valueMembership,
  exprMembership,
  valueCardinality,
  exprCardinality,
  valueIsEmpty,
  exprIsEmpty,
  valueFlattened,
  exprFlattened,
  valueSubsets,
  exprSubsets,
  valueDomain,
  exprDomain,
  valueCount,
  exprCount,
  valueHead,
  exprHead,
  valueTail,
  exprTail,
  valueFiltering,
  exprFiltering,
  valueMapping,
  exprMapping,
  valueAppending,
  exprAppending,
  valueConcatenating,
  exprConcatenating,
  valueAt,
  exprAt,
  valueIntegerDivision,
  exprIntegerDivision
)

let nonBooleanExistential = Exists(in: SetExpr<Int>.literal(1)) { _ in Expr<Int>(1) }
let nonBooleanUniversal = ForAll(in: SetExpr<Int>.literal(1)) { _ in Expr<Int>(1) }
let nonBooleanWhen = Guard(1)
let nonBooleanAssertion = Assert(Expr<Int>(1))
let nonBooleanCondition = If(Expr<Int>(1), then: 1, else: 2)
let scalarIntersection = SetExpr<Int>.literal(1).intersection(Expr<Int>(1))
let scalarSubset = SetExpr<Int>.literal(1).isSubset(of: Expr<Int>(1))
let nonBooleanActionGuard = require(Expr<Int>(1))
let stringRangeLowerBound = IntRange("zero", through: 1)
let booleanRangeUpperBound = IntRange(0, through: true)
let nonIntegerRangeExpression = IntRange(Expr<String>("zero"), through: Expr<Int>(1))
let integerMacro = Macro { (value: MacroParameter<Int>) in Assert(value > 0) }
let wrongMacroArgument = integerMacro(Expr<Bool>(true))
let missingMacroArgument = integerMacro()
let pairMacro = Macro { (number: MacroParameter<Int>, flag: MacroParameter<Bool>) in Assert(flag || number > 0) }
let swappedMacroArguments = pairMacro(Expr<Bool>(true), Expr<Int>(1))
let nonBooleanLeadsToSource = Expr<Int>(1).leadsTo(Expr<Bool>(true))
let nonBooleanLeadsToTarget = Expr<Bool>(true).leadsTo(Expr<Int>(1))

// Separate initializers diagnose both calls even when module emission stops early.
let rejectRecursiveString = { (recursion: LocalRecursion<Int, Int>) in recursion("wrong") }
let rejectRecursiveBoolean = { (recursion: LocalRecursion<Int, Int>) in recursion(Expr<Bool>(true)) }

let wrongRecursiveOutput = LetRec("Output", over: IntRange(0, through: 1), taking: Int.self, { (_: LocalRecursion<Int, Int>, _: WithValue<Int>) in true }, in: { recursion in recursion(0) })
let wrongLetResult: Expr<Int> = LetRec("Result", over: IntRange(0, through: 1), taking: Int.self, { (_: LocalRecursion<Int, Int>, _: WithValue<Int>) in 1 }, in: { _ in true })

let threeParameterMacro = Macro { (first: MacroParameter<Int>, second: MacroParameter<Int>, third: MacroParameter<Int>) in
  Assert(first + second == third)
}
let labeledMacroArgument = integerMacro(value: Expr<Int>(1))

struct UnregisteredDeclaration: SpecComponent {}
let widenedBuilder = TLASpec("WidenedBuilder") { UnregisteredDeclaration() }

enum DomainTestAction: String, CaseIterable, Sendable { case select }
let missingDoDomain = Do(DomainTestAction.select) { (value: Expr<Int>) in Assert(value > 0) }
let extraDoDomain = Do(DomainTestAction.select, over: SetExpr<Int>.literal(1), SetExpr<Int>.literal(2), SetExpr<Int>.literal(3), SetExpr<Int>.literal(4)) { _, _, _, _ in Skip() }
let reversedDoDomainTypes = Do(DomainTestAction.select, over: SetExpr<Int>.literal(1), SetExpr<Bool>.literal(true)) { (flag: Expr<Bool>, value: Expr<Int>) in Assert(flag || value > 0) }

let legacyVariable = Var<Int>("count")
let legacyAction: ActionExpr = .unchanged(.named("count"))
let legacyTarget: ActionTarget = .named("count")
let legacyRegister: CheckingRegister<Int>? = nil

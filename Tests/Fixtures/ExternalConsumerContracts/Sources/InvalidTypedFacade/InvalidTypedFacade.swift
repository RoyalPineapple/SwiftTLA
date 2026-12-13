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

let cars = Var<Function<CarID, Int>>("cars")
let wrongDomain = cars[.person]
let rawVar = Var<TLAValue>("raw")
let rawExpr = Expr<TLAValue>(.variable("raw"))
let explicitValue = StateExpr.value(.int(1))

let varRawAssignment = rawVar.becomes(explicitValue)
let exprRawAssignment = rawExpr.becomes(explicitValue)
let varDynamicMember = rawVar.floor
let exprDynamicMember = rawExpr.floor

let varUpdated = rawVar.updated(at: 1, to: 2)
let exprUpdated = rawExpr.updated(at: 1, to: 2)
let varApplying = rawVar.applying(1)
let exprApplying = rawExpr.applying(1)
let varUnion = rawVar.union(StateExpr.set([1]))
let exprUnion = rawExpr.union(StateExpr.set([1]))
let varIntersection = rawVar.intersection(StateExpr.set([1]))
let exprIntersection = rawExpr.intersection(StateExpr.set([1]))
let varSubtracting = rawVar.subtracting(StateExpr.set([1]))
let exprSubtracting = rawExpr.subtracting(StateExpr.set([1]))
let varSubset = rawVar.isSubset(of: StateExpr.set([1]))
let exprSubset = rawExpr.isSubset(of: StateExpr.set([1]))
let varMembership = rawVar.isIn(StateExpr.set([1]))
let exprMembership = rawExpr.isIn(StateExpr.set([1]))

let varCardinality = rawVar.cardinality
let exprCardinality = rawExpr.cardinality
let varIsEmpty = rawVar.isEmpty
let exprIsEmpty = rawExpr.isEmpty
let varFlattened = rawVar.flattened
let exprFlattened = rawExpr.flattened
let varSubsets = rawVar.subsets
let exprSubsets = rawExpr.subsets
let varDomain = rawVar.domain
let exprDomain = rawExpr.domain
let varCount = rawVar.count
let exprCount = rawExpr.count
let varHead = rawVar.head
let exprHead = rawExpr.head
let varTail = rawVar.tail
let exprTail = rawExpr.tail

let varFiltering = rawVar.filtering(.value(.bool(true)))
let exprFiltering = rawExpr.filtering(.value(.bool(true)))
let varMapping = rawVar.mapping(.value(.int(1)))
let exprMapping = rawExpr.mapping(.value(.int(1)))
let varAppending = rawVar.appending(.value(.int(1)))
let exprAppending = rawExpr.appending(.value(.int(1)))
let varConcatenating = rawVar.concatenating(.tupleLiteral([]))
let exprConcatenating = rawExpr.concatenating(.tupleLiteral([]))
let varAt = rawVar.at(1)
let exprAt = rawExpr.at(1)
let varIntegerDivision = rawVar.integerDivided(by: 1)
let exprIntegerDivision = rawExpr.integerDivided(by: 1)

print(
  wrongDomain,
  varRawAssignment,
  exprRawAssignment,
  varDynamicMember,
  exprDynamicMember,
  varUpdated,
  exprUpdated,
  varApplying,
  exprApplying,
  varUnion,
  exprUnion,
  varIntersection,
  exprIntersection,
  varSubtracting,
  exprSubtracting,
  varSubset,
  exprSubset,
  varMembership,
  exprMembership,
  varCardinality,
  exprCardinality,
  varIsEmpty,
  exprIsEmpty,
  varFlattened,
  exprFlattened,
  varSubsets,
  exprSubsets,
  varDomain,
  exprDomain,
  varCount,
  exprCount,
  varHead,
  exprHead,
  varTail,
  exprTail,
  varFiltering,
  exprFiltering,
  varMapping,
  exprMapping,
  varAppending,
  exprAppending,
  varConcatenating,
  exprConcatenating,
  varAt,
  exprAt,
  varIntegerDivision,
  exprIntegerDivision
)

let nonBooleanExistential = Exists(in: SetExpr<Int>.literal(1)) { _ in Expr<Int>(1) }
let nonBooleanUniversal = ForAll(in: SetExpr<Int>.literal(1)) { _ in Expr<Int>(1) }
let nonBooleanWhen = Guard(1)
let nonBooleanAssertion = Assert(Expr<Int>(1))
let nonBooleanCondition = If(Expr<Int>(1), then: 1, else: 2)
let scalarIntersection = SetExpr<Int>.literal(1).intersection(Expr<Int>(1))
let scalarSubset = SetExpr<Int>.literal(1).isSubset(of: Expr<Int>(1))
let nonBooleanActionGuard = Var<Int>("guarded").becomes(1).when(Expr<Int>(1))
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

@_spi(FormalLibrary) import SwiftTLA
import SwiftTLADeclarations

/// The upstream parameterized ClientCentric module, with typed operation constructors.
/// The isolation operators use the higher-order formal definitions in the imported modules.
@TLALibrary
package enum ClientCentric: TLAFormalLibrary {
  @_TLARecordValue
  package struct Operation<Key: TLAValueType, Value: TLAValueType>: Sendable {
    package let op: String
    package let key: Key
    package let value: Value
  }

  /// Typed calls to a configured formal ClientCentric instance.
  package struct Bound<Key: TLAValueType & Hashable, Value: TLAValueType & Hashable, Entry: TLAValueType & Hashable> {
    package init(Keys _: Set<Key>, Values _: Set<Value>) {}

    package func r(_ key: Key, _ value: Value) -> Entry {
      entry(ClientCentric.r(key, value))
    }

    package func w(_ key: Key, _ value: Value) -> Entry {
      entry(ClientCentric.w(key, value))
    }

    private func entry(_ operation: ClientCentric.Operation<Key, Value>) -> Entry {
      let value = operation.tlaValue
      guard let result = Entry(formalValue: value), result.tlaValue == value else {
        preconditionFailure("The ClientCentric operation type must preserve the formal operation record.")
      }
      return result
    }

    // The generated machine evaluates the linked isolation operator.
    // swiftlint:disable:next identifier_name unavailable_function
    package func SnapshotIsolation(_ initial: [Key: Value], _ transactions: Set<[Entry]>) -> Bool {
      preconditionFailure("Evaluate ClientCentric operators through the generated machine.")
    }
  }

  package static func r<Key: TLAValueType, Value: TLAValueType>(_ k: Key, _ v: Value) -> Operation<Key, Value> {
    Operation(op: "read", key: k, value: v)
  }

  package static func w<Key: TLAValueType, Value: TLAValueType>(_ k: Key, _ v: Value) -> Operation<Key, Value> {
    Operation(op: "write", key: k, value: v)
  }

  private static func call(_ name: String, _ values: StateExpr...) -> StateExpr {
    .operatorApplication(.reference(name, arity: values.count), values.map(FormalCallArgument.value))
  }

  private static func op(_ name: String, arity: Int) -> FormalOperator {
    .reference(name, arity: arity)
  }

  package static let module = TLASpec(
    formalLibrary: "ClientCentric",
    extending: [.integers, .naturals, .tlc],
    imports: [KeyValueStoreUtil.module],
    variableParameters: ["Keys", "Values"],
    operators: operators
  )

  private static let operators: [FormalOperatorDecl] = [
    FormalDefinition("executionStates", parameters: [.value("execution")], body: .functionLiteral(
      .integerRange(.int(1), .tupleLength(.variable("execution"))), "i",
      .recordAccess(.tupleDynamicAccess(.variable("execution"), .variable("i")), "parentState")
    )),
    FormalDefinition("executionTransactions", parameters: [.value("execution")], body: .setMap(
      .recordAccess(.variable("ep"), "transaction"), "ep",
      call("SeqToSet", .variable("execution"))
    )),
    FormalDefinition("parentState", parameters: [.value("execution"), .value("transaction")], body: .letValue(
      "ind",
      .choose(
        .integerRange(.int(1), .tupleLength(.variable("execution"))), "i",
        .equal(
          .recordAccess(.tupleDynamicAccess(.variable("execution"), .variable("i")), "transaction"),
          .variable("transaction")
        )
      ),
      .recordAccess(.tupleDynamicAccess(.variable("execution"), .variable("ind")), "parentState")
    )),
    FormalDefinition("earlierInTransaction", parameters: [.value("transaction"), .value("op1"), .value("op2")], body: .lessThan(
      call("Index", .variable("transaction"), .variable("op1")),
      call("Index", .variable("transaction"), .variable("op2"))
    )),
    FormalDefinition("beforeOrEqualInExecution", parameters: [.value("execution"), .value("state1"), .value("state2")], body: .letValue(
      "states", call("executionStates", .variable("execution")),
      .lessOrEqual(
        call("Index", .variable("states"), .variable("state1")),
        call("Index", .variable("states"), .variable("state2"))
      )
    )),
    FormalDefinition("ReadStates", parameters: [.value("execution"), .value("operation"), .value("transaction")], body: .letValue(
      "Se", call("SeqToSet", call("executionStates", .variable("execution"))),
      .letValue(
        "sp", call("parentState", .variable("execution"), .variable("transaction")),
        .setFilter(.variable("Se"), "s", .and(
          call("beforeOrEqualInExecution", .variable("execution"), .variable("s"), .variable("sp")),
          .or(
            .equal(
              .functionApply(.variable("s"), .recordAccess(.variable("operation"), "key")),
              .recordAccess(.variable("operation"), "value")
            ),
            .or(
              .exists(call("SeqToSet", .variable("transaction")), "write", .and(
                .and(
                  .equal(.recordAccess(.variable("write"), "op"), .value(.string("write"))),
                  .equal(
                    .recordAccess(.variable("write"), "key"),
                    .recordAccess(.variable("operation"), "key")
                  )
                ),
                .and(
                  .equal(
                    .recordAccess(.variable("write"), "value"),
                    .recordAccess(.variable("operation"), "value")
                  ),
                  call("earlierInTransaction", .variable("transaction"), .variable("write"), .variable("operation"))
                )
              )),
              .equal(.recordAccess(.variable("operation"), "op"), .value(.string("write")))
            )
          )
        ))
      )
    )),
    FormalDefinition("Preread", parameters: [.value("execution"), .value("transaction")], body: .forAll(
      call("SeqToSet", .variable("transaction")), "operation",
      .notEqual(
        call("ReadStates", .variable("execution"), .variable("operation"), .variable("transaction")),
        .setLiteral([])
      )
    )),
    FormalDefinition("PrereadAll", parameters: [.value("execution"), .value("transactions")], body: .forAll(
      .variable("transactions"), "transaction",
      call("Preread", .variable("execution"), .variable("transaction"))
    )),
    FormalDefinition("Complete", parameters: [.value("execution"), .value("transaction"), .value("state")], body: .letValue(
      "setOfAllReadStatesOfOperation",
      .setMap(
        call("ReadStates", .variable("execution"), .variable("operation"), .variable("transaction")),
        "operation", call("SeqToSet", .variable("transaction"))
      ),
      .letValue(
        "readStatesForEmptyTransaction",
        .setFilter(
          call("SeqToSet", call("executionStates", .variable("execution"))), "s",
          call(
            "beforeOrEqualInExecution", .variable("execution"), .variable("s"),
            call("parentState", .variable("execution"), .variable("transaction"))
          )
        ),
        .in(
          .variable("state"),
          call("INTERSECTION", .union(.variable("setOfAllReadStatesOfOperation"), .setLiteral([.variable("readStatesForEmptyTransaction")])))
        )
      )
    )),
    FormalDefinition("WriteSet", parameters: [.value("transaction")], body: .letValue(
      "writes",
      .setFilter(
        call("SeqToSet", .variable("transaction")), "operation",
        .equal(.recordAccess(.variable("operation"), "op"), .value(.string("write")))
      ),
      .setMap(.recordAccess(.variable("operation"), "key"), "operation", .variable("writes"))
    )),
    FormalDefinition("NoConf", parameters: [.value("execution"), .value("transaction"), .value("state")], body: .letValue(
      "Sp", call("parentState", .variable("execution"), .variable("transaction")),
      .letValue(
        "delta",
        .setFilter(.domain(.variable("Sp")), "key", .notEqual(
          .functionApply(.variable("Sp"), .variable("key")),
          .functionApply(.variable("state"), .variable("key"))
        )),
        .equal(
          .intersection(.variable("delta"), call("WriteSet", .variable("transaction"))),
          .setLiteral([])
        )
      )
    )),
    FormalDefinition("ComesStrictBefore", parameters: [.value("t1"), .value("t2"), .value("timestamps")], body: .lessThan(
      .recordAccess(.functionApply(.variable("timestamps"), .variable("t1")), "commit"),
      .recordAccess(.functionApply(.variable("timestamps"), .variable("t2")), "start")
    )),
    FormalDefinition("effects", parameters: [.value("state"), .value("transaction")], body: .operatorApplication(
      op("ReduceSeq", arity: 3), [
        .operator(.lambda(FormalLambda(parameters: ["o", "newState"], body: .ifThenElse(
          .equal(.recordAccess(.variable("o"), "op"), .value(.string("write"))),
          .except(
            .variable("newState"), .recordAccess(.variable("o"), "key"),
            .recordAccess(.variable("o"), "value")
          ),
          .variable("newState")
        )))),
        .value(.variable("transaction")), .value(.variable("state"))
      ]
    )),
    FormalDefinition("executions", parameters: [.value("initialState"), .value("transactions")], body: .letValue(
      "orderings", call("PermSeqs", .variable("transactions")),
      .letValue(
        "accummulator", StateExpr.record([
          "execution": .tupleLiteral([]), "nextState": .variable("initialState")
        ]),
        .setMap(
          .letValue(
            "executionAcc",
            .operatorApplication(
              op("ReduceSeq", arity: 3), [
                .operator(.lambda(FormalLambda(parameters: ["t", "acc"], body: StateExpr.record([
                "execution": .tupleAppend(
                  .recordAccess(.variable("acc"), "execution"),
                  StateExpr.record([
                    "parentState": .recordAccess(.variable("acc"), "nextState"),
                    "transaction": .variable("t")
                  ])
                ),
                "nextState": call("effects", .recordAccess(.variable("acc"), "nextState"), .variable("t"))
                ])))),
                .value(.variable("ordering")), .value(.variable("accummulator"))
              ]
            ),
            .recordAccess(.variable("executionAcc"), "execution")
          ),
          "ordering", .variable("orderings")
        )
      )
    )),
    FormalDefinition("executionSatisfiesCT", parameters: [
      .value("execution"), .operator("commitTest", arity: 2)
    ], body: .letValue(
      "transactions", call("executionTransactions", .variable("execution")),
      .forAll(
        .variable("transactions"), "transaction",
        .operatorApplication(op("commitTest", arity: 2), [
          .value(.variable("transaction")), .value(.variable("execution"))
        ])
      )
    )),
    FormalDefinition("satisfyIsolationLevel", parameters: [
      .value("initialState"), .value("transactions"), .operator("commitTest", arity: 2)
    ], body: .exists(
      call("executions", .variable("initialState"), .variable("transactions")), "execution",
      .forAll(
        .variable("transactions"), "transaction",
        .operatorApplication(op("commitTest", arity: 2), [
          .value(.variable("transaction")), .value(.variable("execution"))
        ])
      )
    )),
    FormalDefinition("CT_SER", parameters: [.value("transaction"), .value("execution")], body: call(
      "Complete", .variable("execution"), .variable("transaction"),
      call("parentState", .variable("execution"), .variable("transaction"))
    )),
    FormalDefinition("Serializability", parameters: [.value("initialState"), .value("transactions")], body: .operatorApplication(
      op("satisfyIsolationLevel", arity: 3), [
        .value(.variable("initialState")), .value(.variable("transactions")), .operator(op("CT_SER", arity: 2))
      ]
    )),
    FormalDefinition("CT_SI", parameters: [.value("transaction"), .value("execution")], body: .exists(
      call("SeqToSet", call("executionStates", .variable("execution"))), "state",
      .and(
        call("Complete", .variable("execution"), .variable("transaction"), .variable("state")),
        call("NoConf", .variable("execution"), .variable("transaction"), .variable("state"))
      )
    )),
    FormalDefinition("SnapshotIsolation", parameters: [.value("initialState"), .value("transactions")], body: .operatorApplication(
      op("satisfyIsolationLevel", arity: 3), [
        .value(.variable("initialState")), .value(.variable("transactions")), .operator(op("CT_SI", arity: 2))
      ]
    )),
    FormalDefinition("CT_SSER", parameters: [.value("timestamps"), .value("transaction"), .value("execution")], body: .letValue(
      "Sp", call("parentState", .variable("execution"), .variable("transaction")),
      .and(
        call("Complete", .variable("execution"), .variable("transaction"), .variable("Sp")),
        .forAll(call("executionTransactions", .variable("execution")), "otherTransaction", .or(
          .not(call("ComesStrictBefore", .variable("otherTransaction"), .variable("transaction"), .variable("timestamps"))),
          call("beforeOrEqualInExecution", .variable("execution"),
               call("parentState", .variable("execution"), .variable("otherTransaction")), .variable("Sp"))
        ))
      )
    )),
    FormalDefinition("StrictSerializability", parameters: [.value("initialState"), .value("transactions"), .value("timestamps")], body: .exists(
      call("executions", .variable("initialState"), .variable("transactions")), "execution",
      .forAll(.variable("transactions"), "transaction", call(
        "CT_SSER", .variable("timestamps"), .variable("transaction"), .variable("execution")
      ))
    )),
    FormalDefinition("CT_RC", parameters: [.value("transaction"), .value("execution")], body: call(
      "Preread", .variable("execution"), .variable("transaction")
    )),
    FormalDefinition("ReadCommitted", parameters: [.value("initialState"), .value("transactions")], body: .operatorApplication(
      op("satisfyIsolationLevel", arity: 3), [
        .value(.variable("initialState")), .value(.variable("transactions")), .operator(op("CT_RC", arity: 2))
      ]
    )),
    FormalDefinition("CT_RU", parameters: [.value("transaction"), .value("execution")], body: .value(.bool(true))),
    FormalDefinition("ReadUncommitted", parameters: [.value("initialState"), .value("transactions")], body: .operatorApplication(
      op("satisfyIsolationLevel", arity: 3), [
        .value(.variable("initialState")), .value(.variable("transactions")), .operator(op("CT_RU", arity: 2))
      ]
    )),
  ]
}

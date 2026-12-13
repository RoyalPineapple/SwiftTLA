// Multiple readers may share access while a writer needs exclusive access.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ReadersWriters/ReadersWriters.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ReadersWritersModel {
    package enum RequestKind: String, TLAValueType {
        case read, write
        package static var defaultValue: Self { .read }
    }

    package struct Request: Hashable, Sendable {
        package let kind: RequestKind
        package let actor: Int
    }

    package struct Configuration: Sendable {
        @TLAName("NumActors") package let actorCount: Int
        // The AP instance exposes StopActivity(actor); MC observes the enclosing Stop action.
        package let exposeStoppingActor: Bool
    }

    package struct State {
        package var readers: Set<Int> = Set<Int>()
        package var writers: Set<Int> = Set<Int>()
        @TLAName("waiting") package var requestQueue: [Request] = [Request]()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("TryRead") case enqueueReadRequest(actor: Int)
        @TLAName("TryWrite") case enqueueWriteRequest(actor: Int)
        @TLAName("ReadOrWrite") case grantNextRequest
        @TLAName("Stop") case releaseAnyActiveActor
        @TLAName("StopActivity") case releaseActor(actor: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ReadersWriters") { state, config in
            Extends(.finiteSets, .naturals, .sequences)
            let actors = IntRange(1, through: config.actorCount)
            // TryRead puts the actor in line. Look for ReadOrWrite later in the trace to see when access begins.
            let enqueueReadRequest = Do(Action.Label.enqueueReadRequest, over: actors) { actor in
                let request = Request.expression(kind: RequestKind.read, actor: actor)
                Guard(!state.requestQueue.contains(request))
                state.requestQueue.append(request)
            }
            let enqueueWriteRequest = Do(Action.Label.enqueueWriteRequest, over: actors) { actor in
                let request = Request.expression(kind: RequestKind.write, actor: actor)
                Guard(!state.requestQueue.contains(request))
                state.requestQueue.append(request)
            }
            // Only the head can advance. A writer waiting for the last reader also blocks readers queued behind it.
            let grantNextRequest = Do(Action.Label.grantNextRequest, when: !state.requestQueue.isEmpty && state.writers.isEmpty) {
                let request = state.requestQueue.head()
                If(request.kind == RequestKind.read) {
                    state.readers.insert(request.actor)
                } else: {
                    Guard(request.kind == RequestKind.write && state.readers.isEmpty)
                    state.writers.insert(request.actor)
                }
                state.requestQueue.set(state.requestQueue.tail())
            }
            let finishActivity = Macro { (actor: MacroParameter<Int>) in
                If(state.readers.contains(actor)) {
                    state.readers.remove(actor)
                } else: {
                    state.writers.remove(actor)
                }
            }
            let releaseAnyActiveActor = Do(Action.Label.releaseAnyActiveActor, when: !config.exposeStoppingActor) {
                With(state.readers.union(state.writers)) { actor in
                    finishActivity(actor)
                }
            }
            Do(Action.Label.releaseActor, over: actors) { actor in
                Guard(config.exposeStoppingActor && (state.readers.contains(actor) || state.writers.contains(actor)))
                finishActivity(actor)
            }

            WeakFairness(each: enqueueReadRequest)
            WeakFairness(each: enqueueWriteRequest)
            WeakFairness(grantNextRequest)
            WeakFairness(releaseAnyActiveActor)

            Invariant("TypeOK") {
                state.readers.isSubset(of: actors)
                state.writers.isSubset(of: actors)
                state.requestQueue.allSatisfy { request in
                    (request.kind == RequestKind.read || request.kind == RequestKind.write)
                        && actors.contains(request.actor)
                }
            }
            Invariant("Safety") {
                state.readers.isEmpty || state.writers.isEmpty
                state.writers.count <= 1
            }
            Temporal("Liveness", forEach: actors) { actor in .all([
                .alwaysEventually(state.readers.contains(actor)), .alwaysEventually(state.writers.contains(actor)),
                .alwaysEventually(!state.readers.contains(actor)), .alwaysEventually(!state.writers.contains(actor)),
            ]) }
        }
    }
}

package enum ReadersWritersChecks {
    package typealias Run = ReadersWritersModel.Machine.ValidationScenario

    private static func safety(actorCount: Int, name: String) -> Run {
        .run(name, configuration: .init(actorCount: actorCount, exposeStoppingActor: true),
             checking: [.Safety], behavior: .initialAndNext)
    }

    private static func fair(actorCount: Int, name: String) -> Run {
        .run(name, configuration: .init(actorCount: actorCount, exposeStoppingActor: false),
             checking: [.TypeOK, .Safety, .Liveness])
    }

    package static let publishedSafety = safety(actorCount: 3, name: "APReadersWriters")
    package static let publishedFair = fair(actorCount: 3, name: "MC")

    // Must-fail check for Liveness, whose four upstream conjunctions are regrouped per actor.
    // INIT/NEXT drops fairness, so a behavior may stutter at Init, where readers is empty.
    // That violates []<>(actor \in readers) for every actor.
    package static let unfairTwoActors: Run = .run("UnfairTwoActors",
             configuration: .init(actorCount: 2, exposeStoppingActor: false),
             checking: [.TypeOK, .Safety], expectingViolations: [.Liveness],
             deadlock: nil, behavior: .initialAndNext)

    package static let scenarios = [
        publishedSafety, safety(actorCount: 2, name: "APReadersWritersTwoActors"),
        publishedFair, fair(actorCount: 2, name: "MCTwoActors"),
        unfairTwoActors
    ]
}

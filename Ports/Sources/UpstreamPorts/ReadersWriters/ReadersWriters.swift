// Multiple readers may share access while a writer needs exclusive access.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ReadersWriters/ReadersWriters.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ReadersWritersModel {
    package enum RequestKind: String, TLAValueType {
        case read, write
        package static var defaultValue: Self { .read }
    }

    package struct Request: Hashable, Sendable {
        package let kind: RequestKind
        package let actor: Int
    }

    package struct State {
        package var readers: Set<Int> = Set<Int>()
        package var writers: Set<Int> = Set<Int>()
        @TLAName("waiting") package var requestQueue: [Request] = Array<Request>()
    }

    package enum Action: Hashable, Sendable {
        @TLAName("TryRead") case enqueueReadRequest(actor: Int)
        @TLAName("TryWrite") case enqueueWriteRequest(actor: Int)
        @TLAName("ReadOrWrite") case grantNextRequest
        @TLAName("Stop") case releaseAnyActiveActor
        @TLAName("StopActivity") case releaseActor(actor: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ReadersWriters") { state, scope in
            Extends(.finiteSets, .naturals, .sequences)
            let actorCount = scope.parameter(tlaName: "NumActors", as: Int.self, in: Int.all)
            // The AP instance exposes StopActivity(actor); MC observes the enclosing Stop action.
            let exposeStoppingActor = scope.parameter(as: Bool.self)
            let actors = IntRange(1, through: actorCount)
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
            let releaseAnyActiveActor = Do(Action.Label.releaseAnyActiveActor, when: !exposeStoppingActor) {
                With(state.readers.union(state.writers)) { actor in
                    finishActivity(actor)
                }
            }
            Do(Action.Label.releaseActor, over: actors) { actor in
                Guard(exposeStoppingActor && (state.readers.contains(actor) || state.writers.contains(actor)))
                finishActivity(actor)
            }

            WeakFairness(each: enqueueReadRequest)
            WeakFairness(each: enqueueWriteRequest)
            WeakFairness(grantNextRequest)
            WeakFairness(releaseAnyActiveActor)

            let typeOK = Invariant("TypeOK") {
                state.readers.isSubset(of: actors)
                state.writers.isSubset(of: actors)
                state.requestQueue.allSatisfy { request in
                    (request.kind == RequestKind.read || request.kind == RequestKind.write)
                        && actors.contains(request.actor)
                }
            }
            let safety = Invariant("Safety") {
                state.readers.isEmpty || state.writers.isEmpty
                state.writers.count <= 1
            }
            let Liveness = Temporal(forEach: actors) { actor in .all([
                .alwaysEventually(state.readers.contains(actor)), .alwaysEventually(state.writers.contains(actor)),
                .alwaysEventually(!state.readers.contains(actor)), .alwaysEventually(!state.writers.contains(actor)),
            ]) }

            Validation("APReadersWriters") {
                Bind(actorCount, to: 3)
                Bind(exposeStoppingActor, to: true)
            }.behavior(.initialAndNext).checking(only: [safety])
            Validation("APReadersWritersTwoActors") {
                Bind(actorCount, to: 2)
                Bind(exposeStoppingActor, to: true)
            }.behavior(.initialAndNext).checking(only: [safety])
            Validation("MC") {
                Bind(actorCount, to: 3)
                Bind(exposeStoppingActor, to: false)
            }.checking(only: [typeOK, safety, Liveness])
            Validation("MCTwoActors") {
                Bind(actorCount, to: 2)
                Bind(exposeStoppingActor, to: false)
            }.checking(only: [typeOK, safety, Liveness])
        }
    }
}

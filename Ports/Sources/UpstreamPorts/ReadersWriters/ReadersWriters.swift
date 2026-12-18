// Multiple readers may share access while a writer needs exclusive access.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ReadersWriters/ReadersWriters.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "ReadersWriters")
package struct ReadersWritersModel {
    package enum RequestKind: String, CaseIterable {
        case read, write
    }

    package struct Request: Hashable, Sendable {
        package let kind: RequestKind
        package let actor: Int
    }

    @TLAName("NumActors") package let actorCount: Int
    // The AP instance exposes StopActivity(actor). MC observes the enclosing Stop action.
    package let exposeStoppingActor: Bool

    private(set) package var readers: Set<Int> = []
    private(set) package var writers: Set<Int> = []
    @TLAName("waiting") private(set) package var requestQueue: [Request] = []

    var actors: ClosedRange<Int> { 1...actorCount }

    // TryRead puts the actor in line. ReadOrWrite records when access begins.
    @Fair(.each) @TLAName("TryRead") @Action mutating func enqueueReadRequest(@In(\Self.actors) actor: Int) throws {
        let request = Request(kind: RequestKind.read, actor: actor)
        try require(!requestQueue.contains(request))
        requestQueue.append(request)
    }

    @Fair(.each) @TLAName("TryWrite") @Action mutating func enqueueWriteRequest(@In(\Self.actors) actor: Int) throws {
        let request = Request(kind: RequestKind.write, actor: actor)
        try require(!requestQueue.contains(request))
        requestQueue.append(request)
    }

    // Only the head can advance. A writer waiting for the last reader also blocks readers queued behind it.
    @Fair @TLAName("ReadOrWrite") @Action mutating func grantNextRequest() throws {
        try require(!requestQueue.isEmpty && writers.isEmpty)
        let request = requestQueue[0]
        if request.kind == .read {
            readers.insert(request.actor)
        } else {
            try require(request.kind == .write && readers.isEmpty)
            writers.insert(request.actor)
        }
        requestQueue = Array(requestQueue.dropFirst())
    }

    @Fair @TLAName("Stop") @Action mutating func releaseAnyActiveActor() throws {
        try require(!exposeStoppingActor)
        let actor = try oneOf(readers.union(writers))
        if readers.contains(actor) { readers.remove(actor) } else { writers.remove(actor) }
    }

    @TLAName("StopActivity") @Action mutating func releaseActor(@In(\Self.actors) actor: Int) throws {
        try require(exposeStoppingActor && (readers.contains(actor) || writers.contains(actor)))
        if readers.contains(actor) { readers.remove(actor) } else { writers.remove(actor) }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        readers.isSubset(of: Set(actors)) && writers.isSubset(of: Set(actors))
            && requestQueue.allSatisfy { request in actors.contains(request.actor) }
    }
    @TLAName("Safety") @Invariant var safety: Bool { (readers.isEmpty || writers.isEmpty) && writers.count <= 1 }

    @TLAName("Liveness") @Temporal func liveness(@In(\Self.actors) actor: Int) -> TemporalProperty {
        .all([
            .alwaysEventually(readers.contains(actor)), .alwaysEventually(writers.contains(actor)),
            .alwaysEventually(!readers.contains(actor)), .alwaysEventually(!writers.contains(actor))
        ])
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

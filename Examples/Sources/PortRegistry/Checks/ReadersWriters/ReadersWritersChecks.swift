import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum ReadersWritersChecks {
    package typealias Run = PortCheck<ReadersWritersModel.Machine>

    private static func safety(actorCount: Int, name: String) -> Run {
        .init(name, configuration: .init(actorCount: actorCount, exposeStoppingActor: true),
             checking: [.Safety], behavior: .initialAndNext)
    }

    private static func fair(actorCount: Int, name: String) -> Run {
        .init(name, configuration: .init(actorCount: actorCount, exposeStoppingActor: false),
             checking: [.TypeOK, .Safety, .Liveness])
    }

    package static let publishedSafety = safety(actorCount: 3, name: "APReadersWriters")
    package static let publishedFair = fair(actorCount: 3, name: "MC")

    // Must-fail check for Liveness, whose four upstream conjunctions are regrouped per actor.
    // INIT/NEXT drops fairness, so a behavior may stutter at Init, where readers is empty.
    // That violates []<>(actor \in readers) for every actor.
    package static let unfairTwoActors: Run = .init("UnfairTwoActors",
             configuration: .init(actorCount: 2, exposeStoppingActor: false),
             checking: [.TypeOK, .Safety], expectingViolations: [.Liveness],
             deadlock: nil, behavior: .initialAndNext)

    package static let scenarios = [
        publishedSafety, safety(actorCount: 2, name: "APReadersWritersTwoActors"),
        publishedFair, fair(actorCount: 2, name: "MCTwoActors"),
        unfairTwoActors
    ]
}

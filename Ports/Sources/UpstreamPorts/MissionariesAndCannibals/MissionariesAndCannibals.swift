// A boat transports people across a river while each bank must remain safe.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla.
@TLAModel
package enum MissionariesAndCannibalsModel {
    package enum Person: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case m1, m2, m3, c1, c2, c3
        case apM1 = "m1_OF_PERSON", apM2 = "m2_OF_PERSON", apM3 = "m3_OF_PERSON"
        case apC1 = "c1_OF_PERSON", apC2 = "c2_OF_PERSON", apC3 = "c3_OF_PERSON"

        package static var defaultValue: Self { .m1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue {
            switch self {
            case .m1, .m2, .m3, .c1, .c2, .c3: .constant(rawValue)
            case .apM1, .apM2, .apM3, .apC1, .apC2, .apC3: .string(rawValue)
            }
        }
    }

    package enum Bank: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case east = "E", west = "W"

        package static var defaultValue: Self { .east }
        package static let finiteValues = allCases
    }

    package struct Configuration {
        @TLAName("Missionaries") package let missionaries: FormalSet<Person>
        @TLAName("Cannibals") package let cannibals: FormalSet<Person>
    }

    package struct State {
        @TLAName("bank_of_boat") package var boat: Bank = .east
        @TLAName("who_is_on_bank") package var people: FormalDictionary<Bank, FormalSet<Person>>
    }

    package enum Action: String, CaseIterable, Sendable {
        case crossRiver = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MissionariesAndCannibals") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let banks = Bank.all
            let people = config.missionaries.union(config.cannibals)
            let state = State.initially(in: scope,
                people: .value(FormalDictionary<Bank, FormalSet<Person>>.mapping(over: banks) { bank in
                    If(bank == Bank.east, then: people, else: FormalSet<Person>())
                }))

            Do(Action.crossRiver) {
                With(Subsets(of: state.people[state.boat])) { passengers in
                    let other = If(state.boat == Bank.east, then: Bank.west, else: Bank.east)
                    let departing = state.people[state.boat].subtracting(passengers)
                    let arriving = state.people[other].union(passengers)
                    Guard(SetExpr<Int>.literal(1, 2).contains(passengers.expr.count))
                    Guard(departing.isSubset(of: config.cannibals)
                        || departing.intersection(config.cannibals).count
                            <= departing.intersection(config.missionaries).count)
                    Guard(arriving.isSubset(of: config.cannibals)
                        || arriving.intersection(config.cannibals).count
                            <= arriving.intersection(config.missionaries).count)
                    state.people.set(
                        FormalDictionary<Bank, FormalSet<Person>>.mapping(over: banks) { bank in
                            If(bank == state.boat, then: departing, else: arriving)
                        })
                    state.boat.set(other)
                }
            }
            Invariant("TypeOK") {
                banks.contains(state.boat)
                    && Functions(from: banks, to: Subsets(of: people)).contains(state.people)
            }
            Invariant("Solution") { !state.people[Bank.east].isEmpty }
        }
    }
}

package enum MissionariesAndCannibalsChecks {
    package typealias Run = MissionariesAndCannibalsModel.Machine.ValidationScenario

    package static let missionariesAndCannibals = run("MissionariesAndCannibals",
        missionaries: [.m1, .m2, .m3], cannibals: [.c1, .c2, .c3])
    package static let apMissionariesAndCannibals = run("APMissionariesAndCannibals",
        missionaries: [.apM1, .apM2, .apM3], cannibals: [.apC1, .apC2, .apC3])
    package static let pair = run("Pair", missionaries: [.m1], cannibals: [.c1])
    package static let apPair = run("APPair", missionaries: [.apM1], cannibals: [.apC1])
    package static let scenarios = [missionariesAndCannibals, apMissionariesAndCannibals, pair, apPair]

    private static func run(_ name: String, missionaries: FormalSet<MissionariesAndCannibalsModel.Person>,
                            cannibals: FormalSet<MissionariesAndCannibalsModel.Person>) -> Run {
        .run(name, configuration: .init(missionaries: missionaries, cannibals: cannibals),
             checking: [.TypeOK], expectingViolations: [.Solution])
    }
}

// A boat transports people across a river while each bank must remain safe.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla.
@TLAModel
package enum MissionariesAndCannibalsModel {
    package enum Person: String, CaseIterable, FiniteTLAValueDomain {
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

    package enum Bank: String, CaseIterable, TLAValueType {
        case E, W

        package static var defaultValue: Self { .E }
    }

    private enum Step: String, CaseIterable { case next = "Next" }

    package static var spec: TLASpec {
        #spec("MissionariesAndCannibals") { scope in
            Extends(.integers, .finiteSets)
            let configuredPeople = Set<Set<Person>>([
                Set([.m1, .m2, .m3]), Set([.c1, .c2, .c3]),
                Set([.apM1, .apM2, .apM3]), Set([.apC1, .apC2, .apC3])
            ])
            let Missionaries = scope.parameter(as: Set<Person>.self, in: configuredPeople)
            let Cannibals = scope.parameter(as: Set<Person>.self, in: configuredPeople)
            let Banks = SetExpr<Bank>.literal(.E, .W)
            let People = Missionaries.union(Cannibals)
            let bank_of_boat = scope.sharedVar(initial: Bank.E)
            let who_is_on_bank = scope.sharedVar(initial:
                Dictionary<Bank, Set<Person>>.mapping(over: Banks) { bank in
                    If(bank == Bank.E, then: People, else: Set<Person>())
                })

            Do(Step.next) {
                With(Subsets(of: who_is_on_bank[bank_of_boat])) { passengers in
                    let other = If(bank_of_boat == Bank.E, then: Bank.W, else: Bank.E)
                    let departing = who_is_on_bank[bank_of_boat].subtracting(passengers)
                    let arriving = who_is_on_bank[other].union(passengers)
                    Guard(SetExpr<Int>.literal(1, 2).contains(passengers.expr.count))
                    Guard(departing.isSubset(of: Cannibals)
                        || departing.intersection(Cannibals).count
                            <= departing.intersection(Missionaries).count)
                    Guard(arriving.isSubset(of: Cannibals)
                        || arriving.intersection(Cannibals).count
                            <= arriving.intersection(Missionaries).count)
                    who_is_on_bank.set(
                        Dictionary<Bank, Set<Person>>.mapping(over: Banks) { bank in
                            If(bank == bank_of_boat, then: departing, else: arriving)
                        })
                    bank_of_boat.set(other)
                }
            }
            Invariant("TypeOK") {
                Banks.contains(bank_of_boat)
                    && Functions(from: Banks, to: Subsets(of: People)).contains(who_is_on_bank)
            }
            Invariant("Solution") { !who_is_on_bank[Bank.E].isEmpty }
        }
    }
}

package enum MissionariesAndCannibalsChecks {
    package typealias Run = MissionariesAndCannibalsModel.Machine.ValidationScenario

    package static var missionariesAndCannibals: Run {
        get throws {
            try .run("MissionariesAndCannibals",
                     configuration: .init(Missionaries: [.m1, .m2, .m3], Cannibals: [.c1, .c2, .c3]),
                     checking: [.TypeOK],
                     expectingViolations: [.Solution])
        }
    }

    package static var apMissionariesAndCannibals: Run {
        get throws {
            try .run("APMissionariesAndCannibals",
                     configuration: .init(Missionaries: [.apM1, .apM2, .apM3], Cannibals: [.apC1, .apC2, .apC3]),
                     checking: [.TypeOK],
                     expectingViolations: [.Solution])
        }
    }

    package static var scenarios: [Run] { get throws { try [missionariesAndCannibals, apMissionariesAndCannibals] } }
}

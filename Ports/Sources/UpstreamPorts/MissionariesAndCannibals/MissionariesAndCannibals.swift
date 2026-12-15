// A boat transports people across a river while each bank must remain safe.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla.
@TLAModel
package struct MissionariesAndCannibalsModel {
    package enum Person: String, CaseIterable {
        case m1, m2, m3, c1, c2, c3
        case apM1 = "m1_OF_PERSON", apM2 = "m2_OF_PERSON", apM3 = "m3_OF_PERSON"
        case apC1 = "c1_OF_PERSON", apC2 = "c2_OF_PERSON", apC3 = "c3_OF_PERSON"

        package var tlaValue: TLAValue {
            switch self {
            case .m1, .m2, .m3, .c1, .c2, .c3: .constant(rawValue)
            case .apM1, .apM2, .apM3, .apC1, .apC2, .apC3: .string(rawValue)
            }
        }
    }

    package enum Bank: String, CaseIterable {
        case east = "E", west = "W"
    }

    @TLAName("Missionaries") package let missionaries: Set<Person>
    @TLAName("Cannibals") package let cannibals: Set<Person>

    @TLAName("bank_of_boat") package var boat: Bank = .east
    @TLAName("who_is_on_bank") package var people: [Bank: Set<Person>]

    init(missionaries: Set<Person>, cannibals: Set<Person>) {
        self.missionaries = missionaries
        self.cannibals = cannibals
        people = [.east: missionaries.union(cannibals), .west: []]
    }

    /// The banks are safe when cannibals there do not outnumber missionaries, unless no missionary is there.
    @Action("Next") mutating func crossRiver() {
        // Upstream picks `passengers \in SUBSET who_is_on_bank[bank_of_boat]` with one or two members: exactly the
        // sets `{first, second}` of two (possibly equal) people on the boat's bank.
        let first = oneOf(people[boat]!)
        let second = oneOf(people[boat]!)
        let passengers = Set<Person>([first, second])
        let other: Bank = boat == .east ? .west : .east
        let departing = people[boat]!.subtracting(passengers)
        let arriving = people[other]!.union(passengers)
        require((1...2).contains(passengers.count))
        require(departing.isSubset(of: cannibals)
            || departing.intersection(cannibals).count <= departing.intersection(missionaries).count)
        require(arriving.isSubset(of: cannibals)
            || arriving.intersection(cannibals).count <= arriving.intersection(missionaries).count)
        people[boat] = departing
        people[other] = arriving
        boat = other
    }

    @Invariant("TypeOK") var typeOK: Bool {
        Set<Bank>([.east, .west]).contains(boat)
            && Set(people.keys) == Set<Bank>([.east, .west])
            && people.values.allSatisfy { bank in bank.isSubset(of: missionaries.union(cannibals)) }
    }

    @Invariant("Solution") var solution: Bool { !people[.east]!.isEmpty }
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

    private static func run(_ name: String, missionaries: Set<MissionariesAndCannibalsModel.Person>,
                            cannibals: Set<MissionariesAndCannibalsModel.Person>) -> Run {
        .run(name, configuration: .init(missionaries: missionaries, cannibals: cannibals),
             checking: [.TypeOK], expectingViolations: [.Solution])
    }
}

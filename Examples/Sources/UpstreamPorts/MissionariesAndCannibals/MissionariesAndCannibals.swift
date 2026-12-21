// A boat transports people across a river while each bank must remain safe.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MissionariesAndCannibals/MissionariesAndCannibals.tla

import SwiftTLA
import SwiftTLAMacros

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

    @TLAName("bank_of_boat") private(set) package var boat: Bank = .east
    @TLAName("who_is_on_bank") private(set) package var people: TotalMap<Bank, Set<Person>>

    init(missionaries: Set<Person>, cannibals: Set<Person>) {
        self.missionaries = missionaries
        self.cannibals = cannibals
        people = TotalMap { bank in bank == .east ? missionaries.union(cannibals) : Set<Person>() }
    }

    func isSafe(_ bank: Set<Person>) -> Bool {
        bank.isSubset(of: cannibals) || bank.intersection(cannibals).count <= bank.intersection(missionaries).count
    }

    @TLAName("Next") @Action mutating func crossRiver() throws {
        let first = try #oneOf(people[boat])
        let second = try #oneOf(people[boat])
        // Choosing the same person twice gives a solo crossing.
        let passengers = Set([first, second])
        let other: Bank = boat == .east ? .west : .east
        let departing = people[boat].subtracting(passengers)
        let arriving = people[other].union(passengers)
        try #when(isSafe(departing) && isSafe(arriving))
        people[boat] = departing
        people[other] = arriving
        boat = other
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(people.keys) == Set(Bank.allCases)
            && people.values.allSatisfy { $0.isSubset(of: missionaries.union(cannibals)) }
    }

    @TLAName("Solution") @Invariant var solution: Bool { !people[.east].isEmpty }
}

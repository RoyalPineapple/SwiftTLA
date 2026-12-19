// Creatures meet in pairs, change color, and count their meetings.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Chameneos/Chameneos.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Chameneos") @TLAModel
package struct ChameneosModel {
    package enum Hue: String, CaseIterable {
        case blue, red, yellow
    }

    package enum FadedToken: CaseIterable {
        @TLAName("Faded") case faded
    }

    package enum EmptyMeetingPlace: CaseIterable {
        @TLAName("MeetingPlaceEmpty") case empty
    }

    /// A creature's color: one of the hues, or faded once it stops meeting.
    package enum Color: Hashable, Sendable {
        case colored(Hue)
        case faded
    }

    package struct CreatureState: Hashable, Sendable {
        package var color: Color
        package var meetings: Int
    }

    /// The meeting place: vacant, or holding the creature that waits for a partner.
    package enum WaitingPlace: Hashable, Sendable {
        case vacant
        case waiting(creature: Int)
    }

    @TLAName("N") package let meetingLimit: Int
    @TLAName("M") package let creatureCount: Int
    @TLAName("Faded") package let faded: FadedToken
    @TLAName("MeetingPlaceEmpty") package let empty: EmptyMeetingPlace

    private(set) package var chameneoses: TotalMap<Int, CreatureState>
    private(set) package var meetingPlace: WaitingPlace
    private(set) package var numMeetings: Int = 0

    static let initialColors = Set<Hue>([.blue, .red, .yellow])
    var creatureIDs: ClosedRange<Int> { 1...creatureCount }

    init(meetingLimit: Int, creatureCount: Int, faded: FadedToken, empty: EmptyMeetingPlace) {
        self.meetingLimit = meetingLimit
        self.creatureCount = creatureCount
        self.faded = faded
        self.empty = empty
        chameneoses = #anyOf(TotalMap.all(from: 1...creatureCount, to: Set<CreatureState>([
            CreatureState(color: Color.colored(Hue.blue), meetings: 0),
            CreatureState(color: Color.colored(Hue.red), meetings: 0),
            CreatureState(color: Color.colored(Hue.yellow), meetings: 0),
        ])))
        meetingPlace = WaitingPlace.vacant
    }

    @Assumption var validPopulation: Bool { meetingLimit > 0 && creatureCount > 0 }

    @TLAName("Next") @Action mutating func next() throws {
        let creature = try #oneOf(creatureIDs)
        try #when(chameneoses[creature].color != Color.faded)
        // A later Next must choose a different creature to complete the meeting.
        switch meetingPlace {
        case .vacant:
            if numMeetings < meetingLimit {
                meetingPlace = WaitingPlace.waiting(creature: creature)
            } else {
                chameneoses[creature] = CreatureState(color: Color.faded, meetings: chameneoses[creature].meetings)
            }
        case .waiting(let waiting):
            try #when(waiting != creature)
            // Neither creature is faded: a creature fades only while the meeting place is vacant.
            let myColor = #choose(from: Self.initialColors) { hue in chameneoses[creature].color == Color.colored(hue) }
            let otherColor = #choose(from: Self.initialColors) { hue in chameneoses[waiting].color == Color.colored(hue) }
            let newColor = myColor == otherColor ? myColor : #choose(from: Self.initialColors) { color in
                color != myColor && color != otherColor
            }
            meetingPlace = WaitingPlace.vacant
            chameneoses[creature] = CreatureState(color: Color.colored(newColor), meetings: chameneoses[creature].meetings + 1)
            chameneoses[waiting] = CreatureState(color: Color.colored(newColor), meetings: chameneoses[waiting].meetings + 1)
            numMeetings += 1
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(chameneoses.keys) == Set(creatureIDs)
            && creatureIDs.allSatisfy { id in (0...meetingLimit).contains(chameneoses[id].meetings) }
            && (meetingPlace == WaitingPlace.vacant || creatureIDs.contains { id in meetingPlace == WaitingPlace.waiting(creature: id) })
    }

    // Each meeting increments two personal counts and one shared count.
    @TLAName("SumMet") @Invariant var sumMet: Bool {
        let meetings = (1...creatureCount).map { id in chameneoses[id].meetings }
        let total = meetings.foldRight(0) { count, accumulated in count + accumulated }
        return numMeetings != meetingLimit || total == 2 * meetingLimit
    }
}

package enum ChameneosChecks {
    package typealias Run = ChameneosModel.Machine.ValidationScenario

    package static let chameneos = run("Chameneos", meetingLimit: 4, creatureCount: 4)
    package static let oneMeeting = run("OneMeeting", meetingLimit: 1, creatureCount: 2)

    private static func run(_ name: String, meetingLimit: Int, creatureCount: Int) -> Run {
        .run(name, configuration: .init(meetingLimit: meetingLimit, creatureCount: creatureCount,
                                        faded: .faded, empty: .empty),
             checking: [.TypeOK, .SumMet], deadlock: nil)
    }
}

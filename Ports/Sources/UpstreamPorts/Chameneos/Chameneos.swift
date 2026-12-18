// Creatures meet in pairs, change color, and count their meetings.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Chameneos/Chameneos.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Chameneos/Chameneos.tla
@TLAModel(named: "Chameneos")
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

    package typealias Color = OneOf<Hue, FadedToken>
    package typealias CreatureState = Pair<Color, Int>
    package typealias WaitingPlace = OneOf<Int, EmptyMeetingPlace>

    @TLAName("N") package let meetingLimit: Int
    @TLAName("M") package let creatureCount: Int
    @TLAName("Faded") package let faded: FadedToken
    @TLAName("MeetingPlaceEmpty") package let empty: EmptyMeetingPlace

    private(set) package var chameneoses: [Int: CreatureState]
    private(set) package var meetingPlace: WaitingPlace
    private(set) package var numMeetings: Int = 0

    static let initialColors = Set<Hue>([.blue, .red, .yellow])
    var creatureIDs: ClosedRange<Int> { 1...creatureCount }
    var fadedColor: Color { Color.second(faded) }
    var emptyPlace: WaitingPlace { WaitingPlace.second(empty) }

    init(meetingLimit: Int, creatureCount: Int, faded: FadedToken, empty: EmptyMeetingPlace) {
        self.meetingLimit = meetingLimit
        self.creatureCount = creatureCount
        self.faded = faded
        self.empty = empty
        chameneoses = anyOf(Dictionary.all(from: 1...creatureCount, to: Set<CreatureState>([
            Pair(first: Color.first(Hue.blue), second: 0),
            Pair(first: Color.first(Hue.red), second: 0),
            Pair(first: Color.first(Hue.yellow), second: 0),
        ])))
        meetingPlace = WaitingPlace.second(empty)
    }

    @Assumption var validPopulation: Bool { meetingLimit > 0 && creatureCount > 0 }

    @TLAName("Next") @Action mutating func next() throws {
        let creature = try oneOf(creatureIDs)
        try require(chameneoses[creature]!.first != fadedColor)
        // A later Next must choose a different creature to complete the meeting.
        if meetingPlace == emptyPlace {
            if numMeetings < meetingLimit {
                meetingPlace = WaitingPlace.first(creature)
            } else {
                chameneoses[creature] = Pair(first: fadedColor, second: chameneoses[creature]!.second)
            }
        } else {
            try require(meetingPlace != WaitingPlace.first(creature))
            let waiting = meetingPlace.firstValue!
            let myColor = chameneoses[creature]!.first.firstValue!
            let otherColor = chameneoses[waiting]!.first.firstValue!
            let newColor = myColor == otherColor ? myColor : Self.initialColors.first(where: { color in
                color != myColor && color != otherColor
            })!
            meetingPlace = emptyPlace
            chameneoses[creature] = Pair(first: Color.first(newColor), second: chameneoses[creature]!.second + 1)
            chameneoses[waiting] = Pair(first: Color.first(newColor), second: chameneoses[waiting]!.second + 1)
            numMeetings += 1
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(chameneoses.keys) == Set(creatureIDs)
            && creatureIDs.allSatisfy { id in
                let color = chameneoses[id]!.first
                return (color == Color.first(Hue.blue) || color == Color.first(Hue.red)
                    || color == Color.first(Hue.yellow) || color == fadedColor)
                    && (0...meetingLimit).contains(chameneoses[id]!.second)
            }
            && (meetingPlace == emptyPlace || creatureIDs.contains { id in meetingPlace == WaitingPlace.first(id) })
    }

    // Each meeting increments two personal counts and one shared count.
    @TLAName("SumMet") @Invariant var sumMet: Bool {
        let meetings = (1...creatureCount).map { id in chameneoses[id]!.second }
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

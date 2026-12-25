import SwiftTLA
import SwiftTLAMacros

/// A roll whose value 2 is refused: a running model takes 1 or 3 in place, trying the next value after a refused one.
@TLAModel
struct BlockedRoll {
    private(set) var value = 0
    private(set) var blocked = 2

    @Action mutating func roll() throws {
        let next = try #oneOf(1...3)
        try #when(next != blocked)
        value = next
    }
}

/// Two doors, the first always shut.
@TLAModel
struct ShutFirstDoors {
    private(set) var opened = 0

    @Action mutating func first() throws {
        try #when(opened == 5, "the first door is shut")
        opened = 1
    }

    @Action mutating func second() throws {
        try #when(opened == 0, "the second door is open only once")
        opened = 2
    }
}

/// A hall whose own action picks a door with an `if` on a `#oneOf`: the first door refuses, so every run takes the second.
@TLAModel
struct PickingHall {
    @Owned private(set) var doors = ShutFirstDoors()

    @Action mutating func enter() throws {
        if try #oneOf([true, false]) {
            try doors.first()
        } else {
            try doors.second()
        }
    }
}

/// A sink behind a wire that holds one message.
@TLAModel
struct SingleSlotSink {
    private(set) var got = 0

    @Action mutating func put() {
        got = 1
    }
}

/// Each action's `#oneOf` has a value that sends on the wire to the sink, which a full wire refuses only after the step.
@TLAModel
struct WireFeeder {
    @Linked var sink = SingleSlotSink()
    private(set) var local = 0

    @Action mutating func go() throws {
        try #when(local < 2)
        if try #oneOf([true, false]) {
            try $sink.send(.put)
        } else {
            local += 1
        }
    }

    @Action mutating func poke() throws {
        if try #oneOf([true, false]) {
            try $sink.send(.put)
        } else {
            try #when(local > 100, "local is too small")
        }
    }
}

/// A worker whose one process turn rolls, and refuses a 2: a holder takes the turn on the worker's struct in place.
@TLAModel
struct DiceWorker {
    private(set) var rolled = 0

    @Process private static func run() async throws {
        try await roll()
    }

    @Step private mutating func roll() throws {
        let next = try #oneOf(1...3)
        try #when(next != 2, "two is refused")
        rolled = next
    }
}

/// Holds a dice worker; its own action leaves the worker alone.
@TLAModel
struct DiceDesk {
    @Owned private(set) var worker = DiceWorker()
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings == 0)
        rings += 1
    }
}

/// A worker whose looping turn picks how much to add: each pick comes back to the same place with a write, a real step.
@TLAModel
struct LoopWriter {
    private(set) var count = 0

    @Process private static func run() async throws {
        while true { try await spin() }
    }

    @Step private mutating func spin() throws {
        let add = try #oneOf([1, 2])
        try #when(count + add <= 3, "the count stays at most 3")
        count += add
    }
}

/// Holds a loop writer.
@TLAModel
struct LoopWriterDesk {
    @Owned private(set) var writer = LoopWriter()
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings == 0)
        rings += 1
    }
}

/// A bell whose looping turn writes nothing and only says which tone it picked: a real step back at the same place.
@TLAModel
struct LoopBell {
    @Outputs enum Output: Hashable, Sendable { case rang(tone: Int) }

    @Process private static func run() async throws {
        while true { try await ring() }
    }

    @Step private mutating func ring() throws {
        let tone = try #oneOf([1, 2])
        outputs.rang(tone: tone)
    }
}

/// Holds a loop bell and counts up to two tones. The bell never stops, so the desk never takes an input, and only a
/// check runs it.
@TLAModel
struct LoopBellDesk {
    @Owned private(set) var bell = LoopBell()
    private(set) var heard = 0
    private(set) var last = 0
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings == 0)
        rings += 1
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: LoopBell.Output) {
        switch output {
        case .rang(let tone):
            if heard < 2 { heard += 1 }
            last = tone
        }
    }
}

/// A die that refuses a 2.
@TLAModel
struct TableDice {
    private(set) var face = 0

    @Action mutating func roll() throws {
        let next = try #oneOf(1...3)
        try #when(next != 2, "two is blocked")
        face = next
    }
}

/// A holder whose own action picks a bet and then rolls its owned die.
@TLAModel
struct BettingTable {
    @Owned private(set) var dice = TableDice()
    private(set) var bet = 0
    private(set) var rounds = 0

    @Action mutating func play() throws {
        let stake = try #oneOf([1, 2])
        try #when(rounds < 2, "two rounds")
        try dice.roll()
        bet = stake
        rounds += 1
    }
}

/// A die whose roll refuses a 2. Its holders' own actions have no `#oneOf` of their own.
@TLAModel
struct ReachedDice {
    private(set) var face = 0

    @Action mutating func roll() throws {
        let next = try #oneOf(1...3)
        try #when(next != 2, "two is blocked")
        face = next
    }
}

/// A holder whose action only calls its die: the pick is in the member.
@TLAModel
struct DiceCup {
    @Owned private(set) var dice = ReachedDice()
    private(set) var rounds = 0

    @Action mutating func shake() throws {
        try #when(rounds < 2, "two rounds")
        try dice.roll()
        rounds += 1
    }
}

/// A holder two levels up: the pick is in its member's member.
@TLAModel
struct DiceTray {
    @Owned private(set) var cup = DiceCup()
    private(set) var served = 0

    @Action mutating func serve() throws {
        try #when(served < 2, "two serves")
        try cup.shake()
        served += 1
    }
}

/// A switch a holder flips.
@TLAModel
struct FlipSwitch {
    private(set) var on = false

    @Action mutating func flip() throws {
        on = !on
    }
}

/// A holder whose action picks in a helper and then flips its member.
@TLAModel
struct HelperPicker {
    @Owned private(set) var light = FlipSwitch()
    private(set) var value = 0

    @Action mutating func go() throws {
        try #when(value < 3, "the value stays below 3")
        try pick()
        try light.flip()
    }

    private mutating func pick() throws {
        let next = try #oneOf([1, 2, 3])
        try #when(next != value, "a new value")
        value = next
    }
}

/// A bell that says it rang.
@TLAModel
struct DoorBell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings < 2, "two rings")
        rings += 1
        outputs.rang()
    }
}

/// A holder whose `@Outputs(of:)` method picks how much each ring counts.
@TLAModel
struct BellCounter {
    @Owned private(set) var bell = DoorBell()
    private(set) var heard = 0

    @Action mutating func press() throws {
        try bell.ring()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: DoorBell.Output) throws {
        switch output {
        case .rang:
            let weight = try #oneOf([1, 2])
            heard += weight
        }
    }
}

/// A member whose turn picks and refuses one value, heard by its holder's `@Outputs(of:)` method: the run tries the
/// next value, so the holder's input waits until the member has talked, as in the check.
@TLAModel
struct PickTalker {
    @Outputs enum Output: Hashable, Sendable { case said(n: Int) }
    private(set) var said = 0

    @Process private static func run() async throws {
        try await talk()
    }

    @Step private mutating func talk() throws {
        let value = try #oneOf([1, 2, 3])
        try #when(value != 2, "two is refused")
        said = value
        outputs.said(n: value)
    }
}

@TLAModel
struct PickTalkDesk {
    @Owned private(set) var talker = PickTalker()
    private(set) var heard = 0
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings == 0)
        rings += 1
    }

    @Outputs(of: \Self.talker)
    private mutating func talkerSaid(_ output: PickTalker.Output) {
        switch output {
        case .said(let value): heard = value
        }
    }
}

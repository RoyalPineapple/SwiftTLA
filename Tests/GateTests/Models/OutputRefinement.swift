// A system delivers its outputs in the same step. The lamp is the state that remains.
@Outputs enum LampEvent { case lit }

@TLAModel struct Lamp {
    private(set) var on = false

    @Action mutating func light() throws {
        try #when(!on)
        on = true
    }
}

@TLAModel(outputs: LampEvent.self) struct SimplePanel {
    @Owned private(set) var lamp = Lamp()

    @Action mutating func light() throws {
        try lamp.light()
        outputs.lit()
    }
}

@TLAModel(outputs: LampEvent.self) struct DetailedPanel {
    @Owned private(set) var lamp = Lamp()
    private(set) var uses = 0

    @Action mutating func light() throws {
        try lamp.light()
        outputs.lit()
        uses += 1
    }

    @Refinement var panel: SimplePanel { SimplePanel(lamp: lamp) }
}

// A model without members retains its output sequence. The mapping must carry it.
@TLAModel(outputs: LampEvent.self) struct SimpleSwitch {
    private(set) var on = false

    @Action mutating func light() throws {
        try #when(!on)
        on = true
        outputs.lit()
    }
}

@TLAModel(outputs: LampEvent.self) struct DetailedSwitch {
    private(set) var uses = 0

    @Action mutating func light() throws {
        try #when(uses == 0)
        uses += 1
        outputs.lit()
    }

    @Refinement var simple: SimpleSwitch { SimpleSwitch(on: uses > 0) }
}

// A system delivers its outputs in the same step. The lamp is the state that remains.

@TLAModel struct Lamp {
    private(set) var on = false

    @Action mutating func light() throws {
        try #when(!on)
        on = true
    }
}

@TLAModel struct SimplePanel {
    @Outputs enum Output { case lit }

    @Owned private(set) var lamp = Lamp()

    @Action mutating func light() throws {
        try lamp.light()
        outputs.lit()
    }
}

@TLAModel struct DetailedPanel {
    @Outputs enum Output { case lit }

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
@TLAModel struct SimpleSwitch {
    @Outputs enum Output { case lit }

    private(set) var on = false

    @Action mutating func light() throws {
        try #when(!on)
        on = true
        outputs.lit()
    }
}

@TLAModel struct DetailedSwitch {
    @Outputs enum Output { case lit }

    private(set) var uses = 0

    @Action mutating func light() throws {
        try #when(uses == 0)
        uses += 1
        outputs.lit()
    }

    @Refinement var simple: SimpleSwitch { SimpleSwitch(on: uses > 0) }
}

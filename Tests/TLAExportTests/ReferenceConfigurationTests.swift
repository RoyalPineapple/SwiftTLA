import SwiftTLAExport
import Testing

struct ReferenceConfigurationTests {
    @Test func preservesReferenceConfigurationBytes() throws {
        let declarations = "INIT Start\nNEXT Move\n\n\\* keep  spacing\nCONSTRAINT Bound\nINVARIANT First\nINVARIANT WF_legacy"
        let configuration = try ExportedConfiguration.reference(declarations: declarations, checkDeadlock: true,
            invariants: ["Last"], properties: ["Progress"], postcondition: "Complete")
        #expect(configuration == #"""
        CHECK_DEADLOCK TRUE
        INIT Start
        NEXT Move

        \* keep  spacing
        CONSTRAINT Bound
        INVARIANT First
        INVARIANT WF_legacy
        INVARIANT Last
        PROPERTY Progress
        POSTCONDITION Complete

        """#)
    }

    @Test func oneCheckCannotIntroduceASecondDirective() {
        #expect(throws: ExportDefect.self) {
            try ExportedConfiguration.reference(declarations: "", checkDeadlock: false, invariants: ["Safe\nINIT Start"], properties: [])
        }
    }
}

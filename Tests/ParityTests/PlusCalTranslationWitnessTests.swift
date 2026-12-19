import Testing
import SwiftTLA
import UpstreamParity

struct PlusCalTranslationWitnessTests {
    private let header = "---- MODULE TranslationWitness ----\n"
    private let algorithm = """
        (* --algorithm TranslationWitness {
          { Start: skip; }
        } *)

        """
    private let decoys = #"""
        QuotedStart == "é \\* BEGIN TRANSLATION"
        QuotedEnd == "\\* END TRANSLATION"
        (*
        \* BEGIN TRANSLATION
        FakeBody == 0
        \* END TRANSLATION
        *)
        \* This line mentions \* BEGIN TRANSLATION and \* END TRANSLATION.

        """#
    private let opener = "\\* BEGIN TRANSLATION\n"
    private let closer = "\\* END TRANSLATION\n"
    private let footer = "Stable == TRUE\n====\n"

    @Test("The translator may change the owned region while leaving marker decoys and surrounding bytes intact")
    func acceptsOwnedTranslationWithMarkerDecoys() throws {
        let before = header + algorithm + decoys
        let original = bundle(before + opener + "Init == TRUE\n" + closer + footer)
        let checksummedOpener = #"\** BEGIN TRANSLATION (chksum(pcal) = "1234" /\ chksum(tla) = "5678")"# + "\n"
        let translated = before + checksummedOpener + "Init == FALSE\n" + closer + footer

        let result = try GeneratedTLCOracle.translatorBundle(translated, replacingTranslationIn: original)

        #expect(result.tla.utf8.elementsEqual(translated.utf8))
        #expect(result.cfg == original.cfg)
    }

    @Test("The file must contain an owned translation with a body")
    func rejectsMissingOrEmptyTranslation() throws {
        let before = header + algorithm + decoys
        let variants = [before + footer, before + opener + closer + footer]
        for variant in variants {
            #expect(throws: GeneratedTLCOracle.Error.invalidOutcome("Expected a complete PlusCal translation section")) {
                try GeneratedTLCOracle.translatorBundle(variant, replacingTranslationIn: bundle(variant))
            }
        }
    }

    @Test("A decoy marker pair cannot hide a change outside the owned translation")
    func rejectsOutsideChangesHiddenByDecoyMarkers() throws {
        let before = header + algorithm + decoys
        let translation = opener + "Init == TRUE\n" + closer
        let original = bundle(before + translation + footer)
        let variants = [
            before.replacing("FakeBody == 0", with: "FakeBody == 1") + translation + footer,
            before + translation + footer.replacing("Stable == TRUE", with: "Stable == FALSE")
        ]
        for variant in variants {
            #expect(throws: GeneratedTLCOracle.Error.invalidOutcome("The translator changed source outside the translation section")) {
                try GeneratedTLCOracle.translatorBundle(variant, replacingTranslationIn: original)
            }
        }
    }

    private func bundle(_ tla: String) -> TLAModuleBundle {
        .external(root: .init(name: "TranslationWitness", tla: tla, cfg: "SPECIFICATION Spec\n"))
    }
}

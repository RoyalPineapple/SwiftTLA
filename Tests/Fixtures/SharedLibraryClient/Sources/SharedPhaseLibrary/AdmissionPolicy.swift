import SwiftTLA
import SwiftTLADeclarations

@TLALibrary
public enum AdmissionPolicy {
    public static func permits(_ ready: Bool, _ locked: Bool) -> Bool {
        ready ? !locked : false
    }
}

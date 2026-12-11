import SwiftTLA

public enum UpstreamFormalModules {
    public static let providers = TLAStandardLibrary.formalModules.merging(
        ["ClientCentric": ClientCentric.module, "KeyValueStoreUtil": KeyValueStoreUtil.module]) { $1 }
}

---- MODULE CompiledAssignmentEntry ----
EXTENDS TLAPS, Integers, NaturalsInduction, Sequences, CompilerInputPageBlock60, CompilerInputPageBlock61, CallerInputPageBlock12, CallerInputPageBlock26, CallerInputPageBlock27, CallerInputPageBlock70, CallerInputPageBlock71

LOCAL CompiledFrameCheckerSource60 ==
    /\ \A j \in 1..16: CompilerInputByte[61184 + j - 1] = <<32, 32, 32, 32, 32, 118, 97, 114, 32, 97, 99, 116, 105, 111, 110, 80>>[j]
       \* CompilerInputPage3825
    /\ \A j \in 1..16: CompilerInputByte[61200 + j - 1] = <<97, 105, 114, 115, 58, 32, 91, 40, 65, 99, 116, 105, 111, 110, 69, 120>>[j]
       \* CompilerInputPage3826
    /\ \A j \in 1..16: CompilerInputByte[61216 + j - 1] = <<112, 114, 44, 32, 67, 111, 109, 112, 105, 108, 101, 100, 65, 99, 116, 105>>[j]
       \* CompilerInputPage3827
    /\ \A j \in 1..16: CompilerInputByte[61232 + j - 1] = <<111, 110, 69, 120, 112, 114, 41, 93, 32, 61, 32, 91, 40, 97, 99, 116>>[j]
       \* CompilerInputPage3828
    /\ \A j \in 1..16: CompilerInputByte[61248 + j - 1] = <<105, 111, 110, 46, 98, 111, 100, 121, 44, 32, 98, 111, 100, 121, 41, 93>>[j]
       \* CompilerInputPage3829
    /\ \A j \in 1..16: CompilerInputByte[61264 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 119, 104, 105, 108, 101, 32, 108>>[j]
       \* CompilerInputPage3830
    /\ \A j \in 1..16: CompilerInputByte[61280 + j - 1] = <<101, 116, 32, 40, 115, 111, 117, 114, 99, 101, 44, 32, 99, 111, 109, 112>>[j]
       \* CompilerInputPage3831
    /\ \A j \in 1..16: CompilerInputByte[61296 + j - 1] = <<105, 108, 101, 100, 41, 32, 61, 32, 97, 99, 116, 105, 111, 110, 80, 97>>[j]
       \* CompilerInputPage3832
    /\ \A j \in 1..16: CompilerInputByte[61312 + j - 1] = <<105, 114, 115, 46, 112, 111, 112, 76, 97, 115, 116, 40, 41, 32, 123, 10>>[j]
       \* CompilerInputPage3833
    /\ \A j \in 1..16: CompilerInputByte[61328 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 115, 119, 105, 116>>[j]
       \* CompilerInputPage3834
    /\ \A j \in 1..16: CompilerInputByte[61344 + j - 1] = <<99, 104, 32, 40, 115, 111, 117, 114, 99, 101, 44, 32, 99, 111, 109, 112>>[j]
       \* CompilerInputPage3835
    /\ \A j \in 1..16: CompilerInputByte[61360 + j - 1] = <<105, 108, 101, 100, 41, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3836
    /\ \A j \in 1..16: CompilerInputByte[61376 + j - 1] = <<32, 32, 32, 32, 99, 97, 115, 101, 32, 40, 46, 97, 115, 115, 105, 103>>[j]
       \* CompilerInputPage3837
    /\ \A j \in 1..16: CompilerInputByte[61392 + j - 1] = <<110, 40, 108, 101, 116, 32, 116, 97, 114, 103, 101, 116, 44, 32, 95, 41>>[j]
       \* CompilerInputPage3838
    /\ \A j \in 1..16: CompilerInputByte[61408 + j - 1] = <<44, 32, 46, 97, 115, 115, 105, 103, 110, 40, 108, 101, 116, 32, 105, 100>>[j]
       \* CompilerInputPage3839
    /\ \A j \in 1..16: CompilerInputByte[61424 + j - 1] = <<44, 32, 95, 41, 41, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3840

LOCAL THEOREM CompiledFrameCheckerSource60Matches == CompiledFrameCheckerSource60
    BY ONLY CompilerInputPageBlock60AtFileOffsets, PTL DEF CompiledFrameCheckerSource60

LOCAL CompiledFrameCheckerSource61 ==
    /\ \A j \in 1..16: CompilerInputByte[61440 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 40, 46, 117, 110, 99, 104, 97, 110>>[j]
       \* CompilerInputPage3841
    /\ \A j \in 1..16: CompilerInputByte[61456 + j - 1] = <<103, 101, 100, 40, 108, 101, 116, 32, 116, 97, 114, 103, 101, 116, 41, 44>>[j]
       \* CompilerInputPage3842
    /\ \A j \in 1..16: CompilerInputByte[61472 + j - 1] = <<32, 46, 117, 110, 99, 104, 97, 110, 103, 101, 100, 40, 108, 101, 116, 32>>[j]
       \* CompilerInputPage3843
    /\ \A j \in 1..16: CompilerInputByte[61488 + j - 1] = <<105, 100, 41, 41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3844
    /\ \A j \in 1..16: CompilerInputByte[61504 + j - 1] = <<32, 32, 32, 32, 32, 32, 103, 117, 97, 114, 100, 32, 116, 97, 114, 103>>[j]
       \* CompilerInputPage3845
    /\ \A j \in 1..16: CompilerInputByte[61520 + j - 1] = <<101, 116, 73, 68, 40, 116, 97, 114, 103, 101, 116, 41, 32, 61, 61, 32>>[j]
       \* CompilerInputPage3846
    /\ \A j \in 1..16: CompilerInputByte[61536 + j - 1] = <<105, 100, 32, 101, 108, 115, 101, 32, 123, 32, 116, 104, 114, 111, 119, 32>>[j]
       \* CompilerInputPage3847
    /\ \A j \in 1..16: CompilerInputByte[61552 + j - 1] = <<102, 114, 97, 109, 101, 77, 105, 115, 109, 97, 116, 99, 104, 40, 41, 32>>[j]
       \* CompilerInputPage3848
    /\ \A j \in 1..16: CompilerInputByte[61568 + j - 1] = <<125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 97>>[j]
       \* CompilerInputPage3849
    /\ \A j \in 1..16: CompilerInputByte[61584 + j - 1] = <<115, 101, 32, 40, 46, 103, 117, 97, 114, 100, 95, 44, 32, 46, 103, 117>>[j]
       \* CompilerInputPage3850
    /\ \A j \in 1..16: CompilerInputByte[61600 + j - 1] = <<97, 114, 100, 95, 41, 58, 32, 98, 114, 101, 97, 107, 10, 32, 32, 32>>[j]
       \* CompilerInputPage3851
    /\ \A j \in 1..16: CompilerInputByte[61616 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 40, 46>>[j]
       \* CompilerInputPage3852
    /\ \A j \in 1..16: CompilerInputByte[61632 + j - 1] = <<101, 120, 105, 115, 116, 115, 65, 99, 116, 105, 111, 110, 40, 95, 44, 32>>[j]
       \* CompilerInputPage3853
    /\ \A j \in 1..16: CompilerInputByte[61648 + j - 1] = <<95, 44, 32, 108, 101, 116, 32, 99, 104, 105, 108, 100, 41, 44, 32, 46>>[j]
       \* CompilerInputPage3854
    /\ \A j \in 1..16: CompilerInputByte[61664 + j - 1] = <<101, 120, 105, 115, 116, 115, 65, 99, 116, 105, 111, 110, 40, 95, 44, 32>>[j]
       \* CompilerInputPage3855
    /\ \A j \in 1..16: CompilerInputByte[61680 + j - 1] = <<95, 44, 32, 108, 101, 116, 32, 108, 111, 119, 101, 114, 101, 100, 41, 41>>[j]
       \* CompilerInputPage3856
    /\ \A j \in 1..16: CompilerInputByte[61696 + j - 1] = <<44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3857
    /\ \A j \in 1..16: CompilerInputByte[61712 + j - 1] = <<32, 32, 32, 40, 46, 100, 101, 102, 105, 110, 101, 40, 95, 44, 32, 95>>[j]
       \* CompilerInputPage3858
    /\ \A j \in 1..16: CompilerInputByte[61728 + j - 1] = <<44, 32, 108, 101, 116, 32, 99, 104, 105, 108, 100, 41, 44, 32, 46, 100>>[j]
       \* CompilerInputPage3859
    /\ \A j \in 1..16: CompilerInputByte[61744 + j - 1] = <<101, 102, 105, 110, 101, 40, 95, 44, 32, 95, 44, 32, 108, 101, 116, 32>>[j]
       \* CompilerInputPage3860
    /\ \A j \in 1..16: CompilerInputByte[61760 + j - 1] = <<108, 111, 119, 101, 114, 101, 100, 41, 41, 58, 10, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3861
    /\ \A j \in 1..16: CompilerInputByte[61776 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111>>[j]
       \* CompilerInputPage3862
    /\ \A j \in 1..16: CompilerInputByte[61792 + j - 1] = <<110, 80, 97, 105, 114, 115, 46, 97, 112, 112, 101, 110, 100, 40, 40, 99>>[j]
       \* CompilerInputPage3863
    /\ \A j \in 1..16: CompilerInputByte[61808 + j - 1] = <<104, 105, 108, 100, 44, 32, 108, 111, 119, 101, 114, 101, 100, 41, 41, 10>>[j]
       \* CompilerInputPage3864
    /\ \A j \in 1..16: CompilerInputByte[61824 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 97, 115, 101>>[j]
       \* CompilerInputPage3865
    /\ \A j \in 1..16: CompilerInputByte[61840 + j - 1] = <<32, 40, 46, 105, 102, 69, 108, 115, 101, 40, 95, 44, 32, 108, 101, 116>>[j]
       \* CompilerInputPage3866
    /\ \A j \in 1..16: CompilerInputByte[61856 + j - 1] = <<32, 121, 101, 115, 44, 32, 108, 101, 116, 32, 110, 111, 41, 44, 32, 46>>[j]
       \* CompilerInputPage3867
    /\ \A j \in 1..16: CompilerInputByte[61872 + j - 1] = <<105, 102, 69, 108, 115, 101, 40, 95, 44, 32, 108, 101, 116, 32, 108, 111>>[j]
       \* CompilerInputPage3868
    /\ \A j \in 1..16: CompilerInputByte[61888 + j - 1] = <<119, 101, 114, 101, 100, 89, 101, 115, 44, 32, 108, 101, 116, 32, 108, 111>>[j]
       \* CompilerInputPage3869
    /\ \A j \in 1..16: CompilerInputByte[61904 + j - 1] = <<119, 101, 114, 101, 100, 78, 111, 41, 41, 58, 10, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3870
    /\ \A j \in 1..16: CompilerInputByte[61920 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111>>[j]
       \* CompilerInputPage3871
    /\ \A j \in 1..16: CompilerInputByte[61936 + j - 1] = <<110, 80, 97, 105, 114, 115, 46, 97, 112, 112, 101, 110, 100, 40, 40, 110>>[j]
       \* CompilerInputPage3872
    /\ \A j \in 1..16: CompilerInputByte[61952 + j - 1] = <<111, 44, 32, 108, 111, 119, 101, 114, 101, 100, 78, 111, 41, 41, 10, 32>>[j]
       \* CompilerInputPage3873
    /\ \A j \in 1..16: CompilerInputByte[61968 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 97>>[j]
       \* CompilerInputPage3874
    /\ \A j \in 1..16: CompilerInputByte[61984 + j - 1] = <<99, 116, 105, 111, 110, 80, 97, 105, 114, 115, 46, 97, 112, 112, 101, 110>>[j]
       \* CompilerInputPage3875
    /\ \A j \in 1..16: CompilerInputByte[62000 + j - 1] = <<100, 40, 40, 121, 101, 115, 44, 32, 108, 111, 119, 101, 114, 101, 100, 89>>[j]
       \* CompilerInputPage3876
    /\ \A j \in 1..16: CompilerInputByte[62016 + j - 1] = <<101, 115, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3877
    /\ \A j \in 1..16: CompilerInputByte[62032 + j - 1] = <<32, 99, 97, 115, 101, 32, 40, 46, 97, 110, 100, 40, 108, 101, 116, 32>>[j]
       \* CompilerInputPage3878
    /\ \A j \in 1..16: CompilerInputByte[62048 + j - 1] = <<108, 101, 102, 116, 44, 32, 108, 101, 116, 32, 114, 105, 103, 104, 116, 41>>[j]
       \* CompilerInputPage3879
    /\ \A j \in 1..16: CompilerInputByte[62064 + j - 1] = <<44, 32, 46, 97, 110, 100, 40, 108, 101, 116, 32, 108, 111, 119, 101, 114>>[j]
       \* CompilerInputPage3880
    /\ \A j \in 1..16: CompilerInputByte[62080 + j - 1] = <<101, 100, 76, 101, 102, 116, 44, 32, 108, 101, 116, 32, 108, 111, 119, 101>>[j]
       \* CompilerInputPage3881
    /\ \A j \in 1..16: CompilerInputByte[62096 + j - 1] = <<114, 101, 100, 82, 105, 103, 104, 116, 41, 41, 44, 10, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3882
    /\ \A j \in 1..16: CompilerInputByte[62112 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 40, 46, 111>>[j]
       \* CompilerInputPage3883
    /\ \A j \in 1..16: CompilerInputByte[62128 + j - 1] = <<114, 40, 108, 101, 116, 32, 108, 101, 102, 116, 44, 32, 108, 101, 116, 32>>[j]
       \* CompilerInputPage3884
    /\ \A j \in 1..16: CompilerInputByte[62144 + j - 1] = <<114, 105, 103, 104, 116, 41, 44, 32, 46, 111, 114, 40, 108, 101, 116, 32>>[j]
       \* CompilerInputPage3885
    /\ \A j \in 1..16: CompilerInputByte[62160 + j - 1] = <<108, 111, 119, 101, 114, 101, 100, 76, 101, 102, 116, 44, 32, 108, 101, 116>>[j]
       \* CompilerInputPage3886
    /\ \A j \in 1..16: CompilerInputByte[62176 + j - 1] = <<32, 108, 111, 119, 101, 114, 101, 100, 82, 105, 103, 104, 116, 41, 41, 58>>[j]
       \* CompilerInputPage3887
    /\ \A j \in 1..16: CompilerInputByte[62192 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3888
    /\ \A j \in 1..16: CompilerInputByte[62208 + j - 1] = <<32, 97, 99, 116, 105, 111, 110, 80, 97, 105, 114, 115, 46, 97, 112, 112>>[j]
       \* CompilerInputPage3889
    /\ \A j \in 1..16: CompilerInputByte[62224 + j - 1] = <<101, 110, 100, 40, 40, 114, 105, 103, 104, 116, 44, 32, 108, 111, 119, 101>>[j]
       \* CompilerInputPage3890
    /\ \A j \in 1..16: CompilerInputByte[62240 + j - 1] = <<114, 101, 100, 82, 105, 103, 104, 116, 41, 41, 10, 32, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3891
    /\ \A j \in 1..16: CompilerInputByte[62256 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111>>[j]
       \* CompilerInputPage3892
    /\ \A j \in 1..16: CompilerInputByte[62272 + j - 1] = <<110, 80, 97, 105, 114, 115, 46, 97, 112, 112, 101, 110, 100, 40, 40, 108>>[j]
       \* CompilerInputPage3893
    /\ \A j \in 1..16: CompilerInputByte[62288 + j - 1] = <<101, 102, 116, 44, 32, 108, 111, 119, 101, 114, 101, 100, 76, 101, 102, 116>>[j]
       \* CompilerInputPage3894
    /\ \A j \in 1..16: CompilerInputByte[62304 + j - 1] = <<41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 100>>[j]
       \* CompilerInputPage3895
    /\ \A j \in 1..16: CompilerInputByte[62320 + j - 1] = <<101, 102, 97, 117, 108, 116, 58, 32, 116, 104, 114, 111, 119, 32, 102, 114>>[j]
       \* CompilerInputPage3896
    /\ \A j \in 1..16: CompilerInputByte[62336 + j - 1] = <<97, 109, 101, 77, 105, 115, 109, 97, 116, 99, 104, 40, 41, 10, 32, 32>>[j]
       \* CompilerInputPage3897
    /\ \A j \in 1..16: CompilerInputByte[62352 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32>>[j]
       \* CompilerInputPage3898
    /\ \A j \in 1..16: CompilerInputByte[62368 + j - 1] = <<32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 103, 117>>[j]
       \* CompilerInputPage3899
    /\ \A j \in 1..16: CompilerInputByte[62384 + j - 1] = <<97, 114, 100, 32, 97, 99, 116, 105, 111, 110, 46, 98, 105, 110, 100, 105>>[j]
       \* CompilerInputPage3900
    /\ \A j \in 1..16: CompilerInputByte[62400 + j - 1] = <<110, 103, 115, 46, 97, 108, 108, 83, 97, 116, 105, 115, 102, 121, 40, 123>>[j]
       \* CompilerInputPage3901

LOCAL THEOREM CompiledFrameCheckerSource61Matches == CompiledFrameCheckerSource61
    BY ONLY CompilerInputPageBlock61AtFileOffsets, PTL DEF CompiledFrameCheckerSource61

CompiledFrameCheckerSource == CompiledFrameCheckerSource60 /\ CompiledFrameCheckerSource61

THEOREM ActualCompiledFrameCheckerSource == CompiledFrameCheckerSource
    BY ONLY CompiledFrameCheckerSource60Matches, CompiledFrameCheckerSource61Matches DEF CompiledFrameCheckerSource

LOCAL CompiledCatalogBodySource12 ==
    /\ \A j \in 1..16: CallerInputByte[11824 + j - 1] = <<32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101>>[j]
       \* CallerInputPage740
    /\ \A j \in 1..16: CallerInputByte[11840 + j - 1] = <<116, 32, 97, 99, 116, 105, 111, 110, 115, 58, 32, 91, 67, 111, 109, 112>>[j]
       \* CallerInputPage741
    /\ \A j \in 1..16: CallerInputByte[11856 + j - 1] = <<105, 108, 101, 100, 65, 99, 116, 105, 111, 110, 93, 32, 61, 32, 116, 114>>[j]
       \* CallerInputPage742
    /\ \A j \in 1..16: CallerInputByte[11872 + j - 1] = <<121, 32, 122, 105, 112, 40, 115, 112, 101, 99, 46, 97, 99, 116, 105, 111>>[j]
       \* CallerInputPage743
    /\ \A j \in 1..16: CallerInputByte[11888 + j - 1] = <<110, 115, 44, 32, 108, 97, 121, 111, 117, 116, 46, 97, 99, 116, 105, 111>>[j]
       \* CallerInputPage744
    /\ \A j \in 1..16: CallerInputByte[11904 + j - 1] = <<110, 115, 41, 46, 109, 97, 112, 32, 123, 10, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage745
    /\ \A j \in 1..16: CallerInputByte[11920 + j - 1] = <<32, 32, 32, 32, 32, 32, 116, 114, 121, 32, 108, 111, 119, 101, 114, 40>>[j]
       \* CallerInputPage746
    /\ \A j \in 1..16: CallerInputByte[11936 + j - 1] = <<36, 48, 46, 48, 44, 32, 105, 100, 58, 32, 36, 48, 46, 49, 46, 105>>[j]
       \* CallerInputPage747
    /\ \A j \in 1..16: CallerInputByte[11952 + j - 1] = <<100, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32>>[j]
       \* CallerInputPage748
    /\ \A j \in 1..16: CallerInputByte[11968 + j - 1] = <<32, 32, 32, 32, 32, 108, 101, 116, 32, 97, 99, 116, 105, 111, 110, 115>>[j]
       \* CallerInputPage749
    /\ \A j \in 1..16: CallerInputByte[11984 + j - 1] = <<66, 121, 73, 68, 32, 61, 32, 68, 105, 99, 116, 105, 111, 110, 97, 114>>[j]
       \* CallerInputPage750

LOCAL THEOREM CompiledCatalogBodySource12Matches == CompiledCatalogBodySource12
    BY ONLY CallerInputPageBlock12AtFileOffsets, PTL DEF CompiledCatalogBodySource12

LOCAL CompiledCatalogBodySource26 ==
    /\ \A j \in 1..16: CallerInputByte[25776 + j - 1] = <<32, 32, 32, 114, 101, 116, 117, 114, 110, 32, 67, 111, 109, 112, 105, 108>>[j]
       \* CallerInputPage1612
    /\ \A j \in 1..16: CallerInputByte[25792 + j - 1] = <<101, 100, 83, 101, 109, 97, 110, 116, 105, 99, 115, 40, 10, 32, 32, 32>>[j]
       \* CallerInputPage1613
    /\ \A j \in 1..16: CallerInputByte[25808 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 98, 101, 104, 97, 118, 105, 111>>[j]
       \* CallerInputPage1614
    /\ \A j \in 1..16: CallerInputByte[25824 + j - 1] = <<114, 58, 32, 46, 105, 110, 105, 116, 40, 10, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1615
    /\ \A j \in 1..16: CallerInputByte[25840 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 104, 101, 99, 107, 68>>[j]
       \* CallerInputPage1616
    /\ \A j \in 1..16: CallerInputByte[25856 + j - 1] = <<101, 97, 100, 108, 111, 99, 107, 58, 32, 115, 112, 101, 99, 46, 99, 104>>[j]
       \* CallerInputPage1617
    /\ \A j \in 1..16: CallerInputByte[25872 + j - 1] = <<101, 99, 107, 68, 101, 97, 100, 108, 111, 99, 107, 44, 10, 32, 32, 32>>[j]
       \* CallerInputPage1618
    /\ \A j \in 1..16: CallerInputByte[25888 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 112, 97, 114>>[j]
       \* CallerInputPage1619
    /\ \A j \in 1..16: CallerInputByte[25904 + j - 1] = <<97, 109, 101, 116, 101, 114, 68, 111, 109, 97, 105, 110, 115, 58, 32, 112>>[j]
       \* CallerInputPage1620
    /\ \A j \in 1..16: CallerInputByte[25920 + j - 1] = <<97, 114, 97, 109, 101, 116, 101, 114, 68, 111, 109, 97, 105, 110, 115, 44>>[j]
       \* CallerInputPage1621
    /\ \A j \in 1..16: CallerInputByte[25936 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1622
    /\ \A j \in 1..16: CallerInputByte[25952 + j - 1] = <<32, 99, 104, 101, 99, 107, 105, 110, 103, 82, 101, 103, 105, 115, 116, 101>>[j]
       \* CallerInputPage1623
    /\ \A j \in 1..16: CallerInputByte[25968 + j - 1] = <<114, 73, 110, 105, 116, 105, 97, 108, 105, 122, 97, 116, 105, 111, 110, 115>>[j]
       \* CallerInputPage1624
    /\ \A j \in 1..16: CallerInputByte[25984 + j - 1] = <<58, 32, 99, 104, 101, 99, 107, 105, 110, 103, 82, 101, 103, 105, 115, 116>>[j]
       \* CallerInputPage1625
    /\ \A j \in 1..16: CallerInputByte[26000 + j - 1] = <<101, 114, 73, 110, 105, 116, 105, 97, 108, 105, 122, 97, 116, 105, 111, 110>>[j]
       \* CallerInputPage1626
    /\ \A j \in 1..16: CallerInputByte[26016 + j - 1] = <<115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1627
    /\ \A j \in 1..16: CallerInputByte[26032 + j - 1] = <<32, 32, 32, 118, 97, 108, 105, 100, 97, 116, 105, 111, 110, 83, 99, 101>>[j]
       \* CallerInputPage1628
    /\ \A j \in 1..16: CallerInputByte[26048 + j - 1] = <<110, 97, 114, 105, 111, 115, 58, 32, 115, 99, 101, 110, 97, 114, 105, 111>>[j]
       \* CallerInputPage1629
    /\ \A j \in 1..16: CallerInputByte[26064 + j - 1] = <<115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1630
    /\ \A j \in 1..16: CallerInputByte[26080 + j - 1] = <<32, 32, 32, 105, 110, 105, 116, 105, 97, 108, 105, 122, 97, 116, 105, 111>>[j]
       \* CallerInputPage1631
    /\ \A j \in 1..16: CallerInputByte[26096 + j - 1] = <<110, 115, 58, 32, 111, 114, 100, 101, 114, 101, 100, 73, 110, 105, 116, 105>>[j]
       \* CallerInputPage1632
    /\ \A j \in 1..16: CallerInputByte[26112 + j - 1] = <<97, 108, 105, 122, 97, 116, 105, 111, 110, 115, 44, 10, 32, 32, 32, 32>>[j]
       \* CallerInputPage1633
    /\ \A j \in 1..16: CallerInputByte[26128 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 110, 105, 116>>[j]
       \* CallerInputPage1634
    /\ \A j \in 1..16: CallerInputByte[26144 + j - 1] = <<105, 97, 108, 73, 110, 118, 97, 114, 105, 97, 110, 116, 58, 32, 105, 110>>[j]
       \* CallerInputPage1635
    /\ \A j \in 1..16: CallerInputByte[26160 + j - 1] = <<105, 116, 105, 97, 108, 73, 110, 118, 97, 114, 105, 97, 110, 116, 44, 10>>[j]
       \* CallerInputPage1636
    /\ \A j \in 1..16: CallerInputByte[26176 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1637
    /\ \A j \in 1..16: CallerInputByte[26192 + j - 1] = <<97, 99, 116, 105, 111, 110, 115, 58, 32, 97, 99, 116, 105, 111, 110, 115>>[j]
       \* CallerInputPage1638
    /\ \A j \in 1..16: CallerInputByte[26208 + j - 1] = <<44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1639
    /\ \A j \in 1..16: CallerInputByte[26224 + j - 1] = <<32, 32, 101, 110, 97, 98, 108, 101, 100, 65, 99, 116, 105, 111, 110, 73>>[j]
       \* CallerInputPage1640
    /\ \A j \in 1..16: CallerInputByte[26240 + j - 1] = <<110, 100, 105, 99, 101, 115, 58, 32, 101, 110, 97, 98, 108, 101, 100, 65>>[j]
       \* CallerInputPage1641
    /\ \A j \in 1..16: CallerInputByte[26256 + j - 1] = <<99, 116, 105, 111, 110, 115, 46, 105, 110, 100, 105, 99, 101, 115, 44, 10>>[j]
       \* CallerInputPage1642
    /\ \A j \in 1..16: CallerInputByte[26272 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1643
    /\ \A j \in 1..16: CallerInputByte[26288 + j - 1] = <<101, 110, 97, 98, 108, 101, 100, 65, 99, 116, 105, 111, 110, 68, 101, 112>>[j]
       \* CallerInputPage1644
    /\ \A j \in 1..16: CallerInputByte[26304 + j - 1] = <<101, 110, 100, 101, 110, 99, 105, 101, 115, 58, 32, 101, 110, 97, 98, 108>>[j]
       \* CallerInputPage1645
    /\ \A j \in 1..16: CallerInputByte[26320 + j - 1] = <<101, 100, 65, 99, 116, 105, 111, 110, 115, 46, 100, 101, 112, 101, 110, 100>>[j]
       \* CallerInputPage1646
    /\ \A j \in 1..16: CallerInputByte[26336 + j - 1] = <<101, 110, 99, 105, 101, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1647
    /\ \A j \in 1..16: CallerInputByte[26352 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 105, 110, 118, 97, 114, 105, 97, 110>>[j]
       \* CallerInputPage1648
    /\ \A j \in 1..16: CallerInputByte[26368 + j - 1] = <<116, 115, 58, 32, 65, 114, 114, 97, 121, 40, 115, 116, 97, 116, 101, 80>>[j]
       \* CallerInputPage1649
    /\ \A j \in 1..16: CallerInputByte[26384 + j - 1] = <<114, 111, 112, 101, 114, 116, 105, 101, 115, 46, 112, 114, 101, 102, 105, 120>>[j]
       \* CallerInputPage1650
    /\ \A j \in 1..16: CallerInputByte[26400 + j - 1] = <<40, 115, 112, 101, 99, 46, 105, 110, 118, 97, 114, 105, 97, 110, 116, 115>>[j]
       \* CallerInputPage1651
    /\ \A j \in 1..16: CallerInputByte[26416 + j - 1] = <<46, 99, 111, 117, 110, 116, 41, 41, 44, 10, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1652
    /\ \A j \in 1..16: CallerInputByte[26432 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 114, 101, 97, 99, 104, 97>>[j]
       \* CallerInputPage1653
    /\ \A j \in 1..16: CallerInputByte[26448 + j - 1] = <<98, 105, 108, 105, 116, 121, 80, 114, 111, 112, 101, 114, 116, 105, 101, 115>>[j]
       \* CallerInputPage1654
    /\ \A j \in 1..16: CallerInputByte[26464 + j - 1] = <<58, 32, 65, 114, 114, 97, 121, 40, 115, 116, 97, 116, 101, 80, 114, 111>>[j]
       \* CallerInputPage1655
    /\ \A j \in 1..16: CallerInputByte[26480 + j - 1] = <<112, 101, 114, 116, 105, 101, 115, 46, 100, 114, 111, 112, 70, 105, 114, 115>>[j]
       \* CallerInputPage1656
    /\ \A j \in 1..16: CallerInputByte[26496 + j - 1] = <<116, 40, 115, 112, 101, 99, 46, 105, 110, 118, 97, 114, 105, 97, 110, 116>>[j]
       \* CallerInputPage1657
    /\ \A j \in 1..16: CallerInputByte[26512 + j - 1] = <<115, 46, 99, 111, 117, 110, 116, 41, 41, 44, 10, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1658
    /\ \A j \in 1..16: CallerInputByte[26528 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 116, 101, 109, 112, 111>>[j]
       \* CallerInputPage1659
    /\ \A j \in 1..16: CallerInputByte[26544 + j - 1] = <<114, 97, 108, 80, 114, 111, 112, 101, 114, 116, 105, 101, 115, 58, 32, 116>>[j]
       \* CallerInputPage1660
    /\ \A j \in 1..16: CallerInputByte[26560 + j - 1] = <<101, 109, 112, 111, 114, 97, 108, 80, 114, 111, 112, 101, 114, 116, 105, 101>>[j]
       \* CallerInputPage1661
    /\ \A j \in 1..16: CallerInputByte[26576 + j - 1] = <<115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1662
    /\ \A j \in 1..16: CallerInputByte[26592 + j - 1] = <<32, 32, 32, 102, 97, 105, 114, 110, 101, 115, 115, 58, 32, 99, 111, 109>>[j]
       \* CallerInputPage1663
    /\ \A j \in 1..16: CallerInputByte[26608 + j - 1] = <<112, 105, 108, 101, 100, 70, 97, 105, 114, 110, 101, 115, 115, 44, 10, 32>>[j]
       \* CallerInputPage1664

LOCAL THEOREM CompiledCatalogBodySource26Matches == CompiledCatalogBodySource26
    BY ONLY CallerInputPageBlock26AtFileOffsets, PTL DEF CompiledCatalogBodySource26

LOCAL CompiledCatalogBodySource27 ==
    /\ \A j \in 1..16: CallerInputByte[26624 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 102>>[j]
       \* CallerInputPage1665
    /\ \A j \in 1..16: CallerInputByte[26640 + j - 1] = <<97, 105, 114, 110, 101, 115, 115, 80, 114, 111, 102, 105, 108, 101, 115, 58>>[j]
       \* CallerInputPage1666
    /\ \A j \in 1..16: CallerInputByte[26656 + j - 1] = <<32, 102, 97, 105, 114, 110, 101, 115, 115, 80, 114, 111, 102, 105, 108, 101>>[j]
       \* CallerInputPage1667
    /\ \A j \in 1..16: CallerInputByte[26672 + j - 1] = <<115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1668
    /\ \A j \in 1..16: CallerInputByte[26688 + j - 1] = <<32, 32, 32, 99, 111, 110, 115, 116, 114, 97, 105, 110, 116, 58, 32, 99>>[j]
       \* CallerInputPage1669
    /\ \A j \in 1..16: CallerInputByte[26704 + j - 1] = <<111, 110, 115, 116, 114, 97, 105, 110, 116, 44, 10, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1670
    /\ \A j \in 1..16: CallerInputByte[26720 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111>>[j]
       \* CallerInputPage1671
    /\ \A j \in 1..16: CallerInputByte[26736 + j - 1] = <<110, 67, 111, 110, 115, 116, 114, 97, 105, 110, 116, 58, 32, 97, 99, 116>>[j]
       \* CallerInputPage1672
    /\ \A j \in 1..16: CallerInputByte[26752 + j - 1] = <<105, 111, 110, 67, 111, 110, 115, 116, 114, 97, 105, 110, 116, 44, 10, 32>>[j]
       \* CallerInputPage1673
    /\ \A j \in 1..16: CallerInputByte[26768 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 97>>[j]
       \* CallerInputPage1674
    /\ \A j \in 1..16: CallerInputByte[26784 + j - 1] = <<115, 115, 117, 109, 101, 58, 32, 97, 115, 115, 117, 109, 101, 46, 109, 97>>[j]
       \* CallerInputPage1675
    /\ \A j \in 1..16: CallerInputByte[26800 + j - 1] = <<112, 32, 123, 32, 46, 105, 110, 105, 116, 40, 101, 120, 112, 114, 101, 115>>[j]
       \* CallerInputPage1676
    /\ \A j \in 1..16: CallerInputByte[26816 + j - 1] = <<115, 105, 111, 110, 58, 32, 36, 48, 44, 32, 101, 110, 97, 98, 108, 101>>[j]
       \* CallerInputPage1677
    /\ \A j \in 1..16: CallerInputByte[26832 + j - 1] = <<100, 65, 99, 116, 105, 111, 110, 115, 58, 32, 91, 93, 44, 10, 32, 32>>[j]
       \* CallerInputPage1678
    /\ \A j \in 1..16: CallerInputByte[26848 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage1679
    /\ \A j \in 1..16: CallerInputByte[26864 + j - 1] = <<32, 32, 99, 108, 97, 117, 115, 101, 83, 111, 117, 114, 99, 101, 79, 102>>[j]
       \* CallerInputPage1680
    /\ \A j \in 1..16: CallerInputByte[26880 + j - 1] = <<102, 115, 101, 116, 115, 58, 32, 115, 112, 101, 99, 46, 97, 115, 115, 117>>[j]
       \* CallerInputPage1681
    /\ \A j \in 1..16: CallerInputByte[26896 + j - 1] = <<109, 112, 116, 105, 111, 110, 115, 46, 109, 97, 112, 40, 92, 46, 115, 111>>[j]
       \* CallerInputPage1682
    /\ \A j \in 1..16: CallerInputByte[26912 + j - 1] = <<117, 114, 99, 101, 79, 102, 102, 115, 101, 116, 41, 41, 32, 125, 41, 44>>[j]
       \* CallerInputPage1683
    /\ \A j \in 1..16: CallerInputByte[26928 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 111, 112, 101>>[j]
       \* CallerInputPage1684
    /\ \A j \in 1..16: CallerInputByte[26944 + j - 1] = <<114, 97, 116, 111, 114, 115, 58, 32, 111, 112, 101, 114, 97, 116, 111, 114>>[j]
       \* CallerInputPage1685
    /\ \A j \in 1..16: CallerInputByte[26960 + j - 1] = <<115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 102>>[j]
       \* CallerInputPage1686
    /\ \A j \in 1..16: CallerInputByte[26976 + j - 1] = <<111, 114, 109, 97, 108, 77, 111, 100, 117, 108, 101, 82, 101, 112, 108, 97>>[j]
       \* CallerInputPage1687
    /\ \A j \in 1..16: CallerInputByte[26992 + j - 1] = <<99, 101, 109, 101, 110, 116, 115, 58, 32, 102, 111, 114, 109, 97, 108, 77>>[j]
       \* CallerInputPage1688
    /\ \A j \in 1..16: CallerInputByte[27008 + j - 1] = <<111, 100, 117, 108, 101, 82, 101, 112, 108, 97, 99, 101, 109, 101, 110, 116>>[j]
       \* CallerInputPage1689
    /\ \A j \in 1..16: CallerInputByte[27024 + j - 1] = <<115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 109>>[j]
       \* CallerInputPage1690
    /\ \A j \in 1..16: CallerInputByte[27040 + j - 1] = <<111, 100, 117, 108, 101, 73, 110, 115, 116, 97, 110, 99, 101, 115, 58, 32>>[j]
       \* CallerInputPage1691
    /\ \A j \in 1..16: CallerInputByte[27056 + j - 1] = <<109, 111, 100, 117, 108, 101, 73, 110, 115, 116, 97, 110, 99, 101, 115, 10>>[j]
       \* CallerInputPage1692
    /\ \A j \in 1..16: CallerInputByte[27072 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 41, 10, 32, 32, 32, 32, 125, 10>>[j]
       \* CallerInputPage1693

LOCAL THEOREM CompiledCatalogBodySource27Matches == CompiledCatalogBodySource27
    BY ONLY CallerInputPageBlock27AtFileOffsets, PTL DEF CompiledCatalogBodySource27

LOCAL CompiledCatalogBodySource70 ==
    /\ \A j \in 1..16: CallerInputByte[71280 + j - 1] = <<32, 91, 58, 93, 10, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116>>[j]
       \* CallerInputPage4456
    /\ \A j \in 1..16: CallerInputByte[71296 + j - 1] = <<32, 98, 111, 100, 121, 32, 61, 32, 116, 114, 121, 32, 108, 111, 119, 101>>[j]
       \* CallerInputPage4457
    /\ \A j \in 1..16: CallerInputByte[71312 + j - 1] = <<114, 40, 97, 99, 116, 105, 111, 110, 46, 98, 111, 100, 121, 44, 32, 97>>[j]
       \* CallerInputPage4458
    /\ \A j \in 1..16: CallerInputByte[71328 + j - 1] = <<116, 58, 32, 34, 97, 99, 116, 105, 111, 110, 115, 46, 92, 40, 97, 99>>[j]
       \* CallerInputPage4459
    /\ \A j \in 1..16: CallerInputByte[71344 + j - 1] = <<116, 105, 111, 110, 46, 110, 97, 109, 101, 41, 46, 98, 111, 100, 121, 34>>[j]
       \* CallerInputPage4460
    /\ \A j \in 1..16: CallerInputByte[71360 + j - 1] = <<44, 32, 115, 99, 111, 112, 101, 58, 32, 115, 99, 111, 112, 101, 44, 10>>[j]
       \* CallerInputPage4461
    /\ \A j \in 1..16: CallerInputByte[71376 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 100, 105, 115, 112>>[j]
       \* CallerInputPage4462
    /\ \A j \in 1..16: CallerInputByte[71392 + j - 1] = <<108, 97, 99, 101, 100, 65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84>>[j]
       \* CallerInputPage4463
    /\ \A j \in 1..16: CallerInputByte[71408 + j - 1] = <<97, 114, 103, 101, 116, 115, 58, 32, 97, 99, 116, 105, 111, 110, 46, 100>>[j]
       \* CallerInputPage4464
    /\ \A j \in 1..16: CallerInputByte[71424 + j - 1] = <<105, 115, 112, 108, 97, 99, 101, 100, 65, 115, 115, 105, 103, 110, 109, 101>>[j]
       \* CallerInputPage4465
    /\ \A j \in 1..16: CallerInputByte[71440 + j - 1] = <<110, 116, 84, 97, 114, 103, 101, 116, 115, 44, 10, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4466
    /\ \A j \in 1..16: CallerInputByte[71456 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 115, 99, 104, 101, 100, 117, 108, 101, 100>>[j]
       \* CallerInputPage4467
    /\ \A j \in 1..16: CallerInputByte[71472 + j - 1] = <<84, 97, 114, 103, 101, 116, 115, 58, 32, 115, 99, 104, 101, 100, 117, 108>>[j]
       \* CallerInputPage4468
    /\ \A j \in 1..16: CallerInputByte[71488 + j - 1] = <<101, 100, 84, 97, 114, 103, 101, 116, 115, 44, 32, 97, 115, 115, 105, 103>>[j]
       \* CallerInputPage4469
    /\ \A j \in 1..16: CallerInputByte[71504 + j - 1] = <<110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116, 115, 58, 32, 38, 97>>[j]
       \* CallerInputPage4470
    /\ \A j \in 1..16: CallerInputByte[71520 + j - 1] = <<115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116, 115>>[j]
       \* CallerInputPage4471
    /\ \A j \in 1..16: CallerInputByte[71536 + j - 1] = <<41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 103, 117, 97, 114, 100, 32>>[j]
       \* CallerInputPage4472
    /\ \A j \in 1..16: CallerInputByte[71552 + j - 1] = <<97, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116>>[j]
       \* CallerInputPage4473
    /\ \A j \in 1..16: CallerInputByte[71568 + j - 1] = <<115, 46, 99, 111, 117, 110, 116, 32, 61, 61, 32, 115, 99, 104, 101, 100>>[j]
       \* CallerInputPage4474
    /\ \A j \in 1..16: CallerInputByte[71584 + j - 1] = <<117, 108, 101, 100, 84, 97, 114, 103, 101, 116, 115, 46, 99, 111, 117, 110>>[j]
       \* CallerInputPage4475
    /\ \A j \in 1..16: CallerInputByte[71600 + j - 1] = <<116, 32, 101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4476
    /\ \A j \in 1..16: CallerInputByte[71616 + j - 1] = <<32, 32, 32, 32, 32, 116, 104, 114, 111, 119, 32, 83, 101, 108, 102, 46>>[j]
       \* CallerInputPage4477
    /\ \A j \in 1..16: CallerInputByte[71632 + j - 1] = <<105, 110, 118, 97, 108, 105, 100, 84, 114, 97, 118, 101, 114, 115, 97, 108>>[j]
       \* CallerInputPage4478
    /\ \A j \in 1..16: CallerInputByte[71648 + j - 1] = <<40, 97, 116, 58, 32, 34, 97, 99, 116, 105, 111, 110, 115, 46, 92, 40>>[j]
       \* CallerInputPage4479
    /\ \A j \in 1..16: CallerInputByte[71664 + j - 1] = <<97, 99, 116, 105, 111, 110, 46, 110, 97, 109, 101, 41, 46, 97, 115, 115>>[j]
       \* CallerInputPage4480

LOCAL THEOREM CompiledCatalogBodySource70Matches == CompiledCatalogBodySource70
    BY ONLY CallerInputPageBlock70AtFileOffsets, PTL DEF CompiledCatalogBodySource70

LOCAL CompiledCatalogBodySource71 ==
    /\ \A j \in 1..16: CallerInputByte[71680 + j - 1] = <<105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116, 115, 34, 41>>[j]
       \* CallerInputPage4481
    /\ \A j \in 1..16: CallerInputByte[71696 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4482
    /\ \A j \in 1..16: CallerInputByte[71712 + j - 1] = <<32, 32, 32, 105, 102, 32, 33, 97, 115, 115, 105, 103, 110, 109, 101, 110>>[j]
       \* CallerInputPage4483
    /\ \A j \in 1..16: CallerInputByte[71728 + j - 1] = <<116, 84, 97, 114, 103, 101, 116, 115, 46, 105, 115, 69, 109, 112, 116, 121>>[j]
       \* CallerInputPage4484
    /\ \A j \in 1..16: CallerInputByte[71744 + j - 1] = <<32, 123, 32, 111, 114, 100, 101, 114, 101, 100, 83, 101, 113, 117, 101, 110>>[j]
       \* CallerInputPage4485
    /\ \A j \in 1..16: CallerInputByte[71760 + j - 1] = <<116, 105, 97, 108, 65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97>>[j]
       \* CallerInputPage4486
    /\ \A j \in 1..16: CallerInputByte[71776 + j - 1] = <<114, 103, 101, 116, 115, 91, 105, 100, 93, 32, 61, 32, 97, 115, 115, 105>>[j]
       \* CallerInputPage4487
    /\ \A j \in 1..16: CallerInputByte[71792 + j - 1] = <<103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116, 115, 32, 125, 10>>[j]
       \* CallerInputPage4488
    /\ \A j \in 1..16: CallerInputByte[71808 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 98, 111, 100, 121>>[j]
       \* CallerInputPage4489
    /\ \A j \in 1..16: CallerInputByte[71824 + j - 1] = <<66, 105, 110, 100, 101, 114, 79, 114, 100, 105, 110, 97, 108, 115, 32, 61>>[j]
       \* CallerInputPage4490
    /\ \A j \in 1..16: CallerInputByte[71840 + j - 1] = <<32, 99, 104, 101, 99, 107, 105, 110, 103, 66, 111, 100, 121, 66, 105, 110>>[j]
       \* CallerInputPage4491
    /\ \A j \in 1..16: CallerInputByte[71856 + j - 1] = <<100, 101, 114, 79, 114, 100, 105, 110, 97, 108, 115, 32, 63, 32, 102, 105>>[j]
       \* CallerInputPage4492
    /\ \A j \in 1..16: CallerInputByte[71872 + j - 1] = <<114, 115, 116, 66, 111, 100, 121, 66, 105, 110, 100, 101, 114, 46, 46, 60>>[j]
       \* CallerInputPage4493
    /\ \A j \in 1..16: CallerInputByte[71888 + j - 1] = <<110, 101, 120, 116, 66, 105, 110, 100, 101, 114, 79, 114, 100, 105, 110, 97>>[j]
       \* CallerInputPage4494
    /\ \A j \in 1..16: CallerInputByte[71904 + j - 1] = <<108, 32, 58, 32, 110, 105, 108, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4495
    /\ \A j \in 1..16: CallerInputByte[71920 + j - 1] = <<108, 101, 116, 32, 111, 114, 100, 101, 114, 101, 100, 32, 61, 32, 116, 114>>[j]
       \* CallerInputPage4496
    /\ \A j \in 1..16: CallerInputByte[71936 + j - 1] = <<121, 32, 83, 116, 114, 97, 105, 103, 104, 116, 76, 105, 110, 101, 65, 115>>[j]
       \* CallerInputPage4497
    /\ \A j \in 1..16: CallerInputByte[71952 + j - 1] = <<115, 105, 103, 110, 109, 101, 110, 116, 67, 104, 101, 99, 107, 46, 118, 101>>[j]
       \* CallerInputPage4498
    /\ \A j \in 1..16: CallerInputByte[71968 + j - 1] = <<114, 105, 102, 121, 67, 111, 109, 112, 105, 108, 101, 100, 40, 97, 99, 116>>[j]
       \* CallerInputPage4499
    /\ \A j \in 1..16: CallerInputByte[71984 + j - 1] = <<105, 111, 110, 44, 32, 98, 105, 110, 100, 105, 110, 103, 115, 58, 32, 98>>[j]
       \* CallerInputPage4500
    /\ \A j \in 1..16: CallerInputByte[72000 + j - 1] = <<105, 110, 100, 105, 110, 103, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4501
    /\ \A j \in 1..16: CallerInputByte[72016 + j - 1] = <<32, 32, 32, 32, 32, 98, 111, 100, 121, 58, 32, 98, 111, 100, 121, 44>>[j]
       \* CallerInputPage4502
    /\ \A j \in 1..16: CallerInputByte[72032 + j - 1] = <<32, 108, 97, 121, 111, 117, 116, 58, 32, 108, 97, 121, 111, 117, 116, 44>>[j]
       \* CallerInputPage4503
    /\ \A j \in 1..16: CallerInputByte[72048 + j - 1] = <<32, 98, 111, 100, 121, 66, 105, 110, 100, 101, 114, 79, 114, 100, 105, 110>>[j]
       \* CallerInputPage4504
    /\ \A j \in 1..16: CallerInputByte[72064 + j - 1] = <<97, 108, 115, 58, 32, 98, 111, 100, 121, 66, 105, 110, 100, 101, 114, 79>>[j]
       \* CallerInputPage4505
    /\ \A j \in 1..16: CallerInputByte[72080 + j - 1] = <<114, 100, 105, 110, 97, 108, 115, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4506
    /\ \A j \in 1..16: CallerInputByte[72096 + j - 1] = <<32, 105, 102, 32, 108, 101, 116, 32, 111, 114, 100, 101, 114, 101, 100, 32>>[j]
       \* CallerInputPage4507
    /\ \A j \in 1..16: CallerInputByte[72112 + j - 1] = <<123, 32, 111, 114, 100, 101, 114, 101, 100, 65, 99, 116, 105, 111, 110, 66>>[j]
       \* CallerInputPage4508
    /\ \A j \in 1..16: CallerInputByte[72128 + j - 1] = <<111, 100, 121, 66, 105, 110, 100, 101, 114, 79, 114, 100, 105, 110, 97, 108>>[j]
       \* CallerInputPage4509
    /\ \A j \in 1..16: CallerInputByte[72144 + j - 1] = <<115, 91, 105, 100, 93, 32, 61, 32, 111, 114, 100, 101, 114, 101, 100, 32>>[j]
       \* CallerInputPage4510
    /\ \A j \in 1..16: CallerInputByte[72160 + j - 1] = <<125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 116, 114, 121, 32, 98, 111>>[j]
       \* CallerInputPage4511
    /\ \A j \in 1..16: CallerInputByte[72176 + j - 1] = <<100, 121, 46, 118, 101, 114, 105, 102, 121, 66, 114, 97, 110, 99, 104, 119>>[j]
       \* CallerInputPage4512
    /\ \A j \in 1..16: CallerInputByte[72192 + j - 1] = <<105, 115, 101, 67, 111, 110, 116, 105, 110, 117, 97, 116, 105, 111, 110, 40>>[j]
       \* CallerInputPage4513
    /\ \A j \in 1..16: CallerInputByte[72208 + j - 1] = <<97, 116, 58, 32, 34, 97, 99, 116, 105, 111, 110, 115, 46, 92, 40, 97>>[j]
       \* CallerInputPage4514
    /\ \A j \in 1..16: CallerInputByte[72224 + j - 1] = <<99, 116, 105, 111, 110, 46, 110, 97, 109, 101, 41, 46, 98, 111, 100, 121>>[j]
       \* CallerInputPage4515
    /\ \A j \in 1..16: CallerInputByte[72240 + j - 1] = <<34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 114, 101, 116, 117, 114>>[j]
       \* CallerInputPage4516
    /\ \A j \in 1..16: CallerInputByte[72256 + j - 1] = <<110, 32, 67, 111, 109, 112, 105, 108, 101, 100, 65, 99, 116, 105, 111, 110>>[j]
       \* CallerInputPage4517
    /\ \A j \in 1..16: CallerInputByte[72272 + j - 1] = <<40, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 100>>[j]
       \* CallerInputPage4518
    /\ \A j \in 1..16: CallerInputByte[72288 + j - 1] = <<58, 32, 105, 100, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4519
    /\ \A j \in 1..16: CallerInputByte[72304 + j - 1] = <<32, 32, 98, 105, 110, 100, 105, 110, 103, 115, 58, 32, 98, 105, 110, 100>>[j]
       \* CallerInputPage4520
    /\ \A j \in 1..16: CallerInputByte[72320 + j - 1] = <<105, 110, 103, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j]
       \* CallerInputPage4521
    /\ \A j \in 1..16: CallerInputByte[72336 + j - 1] = <<32, 32, 98, 111, 100, 121, 58, 32, 98, 111, 100, 121, 10, 32, 32, 32>>[j]
       \* CallerInputPage4522
    /\ \A j \in 1..16: CallerInputByte[72352 + j - 1] = <<32, 32, 32, 32, 32, 41, 10, 32, 32, 32, 32, 125, 10, 10, 32, 32>>[j]
       \* CallerInputPage4523
    /\ \A j \in 1..16: CallerInputByte[72368 + j - 1] = <<32, 32, 112, 114, 105, 118, 97, 116, 101, 32, 109, 117, 116, 97, 116, 105>>[j]
       \* CallerInputPage4524
    /\ \A j \in 1..16: CallerInputByte[72384 + j - 1] = <<110, 103, 32, 102, 117, 110, 99, 32, 108, 111, 119, 101, 114, 66, 105, 110>>[j]
       \* CallerInputPage4525
    /\ \A j \in 1..16: CallerInputByte[72400 + j - 1] = <<100, 105, 110, 103, 115, 40, 95, 32, 98, 105, 110, 100, 105, 110, 103, 115>>[j]
       \* CallerInputPage4526

LOCAL THEOREM CompiledCatalogBodySource71Matches == CompiledCatalogBodySource71
    BY ONLY CallerInputPageBlock71AtFileOffsets, PTL DEF CompiledCatalogBodySource71

CompiledCatalogBodySource == CompiledCatalogBodySource12 /\ CompiledCatalogBodySource26 /\ CompiledCatalogBodySource27 /\ CompiledCatalogBodySource70 /\ CompiledCatalogBodySource71

THEOREM ActualCompiledCatalogBodySource == CompiledCatalogBodySource
    BY ONLY CompiledCatalogBodySource12Matches, CompiledCatalogBodySource26Matches, CompiledCatalogBodySource27Matches, CompiledCatalogBodySource70Matches, CompiledCatalogBodySource71Matches DEF CompiledCatalogBodySource

\* Store the pending comparison stack with the next pop at index one.
LOCAL FramePair(source,compiled) == <<source,compiled>>

\* Index the reversed Swift array after popLast() and the subsequent appends.
LOCAL FramePopAndPush(pending,added,width) ==
    LET kept == {slot+width-1 : slot \in DOMAIN pending \ {1}}
    IN [slot \in (1..width) \cup kept |->
        IF slot \in 1..width THEN added[slot] ELSE pending[slot-width+1]]

LOCAL THEOREM ALastFramePairIsReplacedByThePushedPairs ==
    ASSUME NEW top, NEW first, NEW second
    PROVE /\ FramePopAndPush(<<top>>,<<first>>,1) = <<first>>
          /\ FramePopAndPush(<<top>>,<<first,second>>,2) = <<first,second>>
PROOF
<1>. DEFINE single == FramePopAndPush(<<top>>,<<first>>,1)
            double == FramePopAndPush(<<top>>,<<first,second>>,2)
            one == [slot \in {1} |-> first]
            two == [slot \in {1,2} |-> IF slot=1 THEN first ELSE second]
<1>none. /\ {slot+1-1 : slot \in DOMAIN <<top>> \ {1}}={}
         /\ {slot+2-1 : slot \in DOMAIN <<top>> \ {1}}={}
    BY ONLY SMT
<1>ranges. /\ 1..1={1} /\ 1..2={1,2}
    BY ONLY SMT
<1>single. single=one
    BY ONLY <1>none,<1>ranges,IsaM("simp"),SMT DEF single,one,FramePopAndPush
<1>double. double=two
    <2>domain. DOMAIN double={1,2} /\ DOMAIN two={1,2}
        BY ONLY <1>none,<1>ranges,SMT DEF double,two,FramePopAndPush
    <2>first. double[1]=first
        BY ONLY <1>none,<1>ranges,<2>domain,SMT DEF double,FramePopAndPush
    <2>second. double[2]=second
        BY ONLY <1>none,<1>ranges,<2>domain,SMT DEF double,FramePopAndPush
    <2>equal. \A slot \in {1,2} : double[slot]=two[slot]
        BY ONLY <2>first,<2>second,SMT DEF two
    <2>. QED BY ONLY <2>domain,<2>equal,IsaM("auto"),SMTT(15) DEF double,two,FramePopAndPush
<1>tuple. /\ one = <<first>> /\ two = <<first,second>>
    BY ONLY IsaM("simp"),SMT DEF one,two
<1>. QED BY ONLY <1>single,<1>double,<1>tuple,SMT DEF single,double

LOCAL THEOREM PoppingTheTopOfTwoFramePairsLeavesTheOther ==
    ASSUME NEW top, NEW later
    PROVE FramePopAndPush(<<top,later>>,<<>>,0) = <<later>>
PROOF
<1>. DEFINE popped == FramePopAndPush(<<top,later>>,<<>>,0)
            rest == [slot \in {1} |-> later]
<1>one. {slot+0-1 : slot \in DOMAIN <<top,later>> \ {1}}={1}
    BY ONLY SMT
<1>empty. 1..0={}
    BY ONLY SMT
<1>domain. DOMAIN popped={1} /\ DOMAIN rest={1}
    BY ONLY <1>one,<1>empty,SMT DEF popped,rest,FramePopAndPush
<1>value. popped[1]=later
    BY ONLY <1>one,<1>empty,<1>domain,SMT DEF popped,FramePopAndPush
<1>equal. \A slot \in {1} : popped[slot]=rest[slot]
    BY ONLY <1>value,SMT DEF rest
<1>reindexed. popped=rest
    BY ONLY <1>domain,<1>equal,IsaM("auto"),SMTT(15) DEF popped,rest,FramePopAndPush
<1>tuple. rest = <<later>>
    BY ONLY IsaM("simp"),SMT DEF rest
<1>. QED BY ONLY <1>reindexed,<1>tuple,SMT DEF popped

LOCAL CompiledFrameVisit(pending,targetIDs) ==
    IF CompiledFrameCheckerSource /\ pending # <<>>
    THEN
        LET source == pending[1][1]
            compiled == pending[1][2]
        IN IF source.kind # compiled.kind THEN "mismatch"
           ELSE CASE source.kind \in {"assign","unchanged"} ->
                    IF source.target \in DOMAIN targetIDs /\ targetIDs[source.target]=compiled.target
                    THEN FramePopAndPush(pending,<<>>,0) ELSE "mismatch"
                [] source.kind="guard" -> FramePopAndPush(pending,<<>>,0)
                [] source.kind \in {"exists","define"} -> FramePopAndPush(pending,<<FramePair(source.body,compiled.body)>>,1)
                [] source.kind="ifElse" ->
                    FramePopAndPush(pending,<<FramePair(source.yes,compiled.yes),FramePair(source.no,compiled.no)>>,2)
                [] source.kind \in {"and","or"} ->
                    FramePopAndPush(pending,<<FramePair(source.left,compiled.left),FramePair(source.right,compiled.right)>>,2)
                [] OTHER -> "mismatch"
    ELSE "mismatch"

\* Projection of a normal NamedAction return. walk records the actual
\* verifyCompiled constructor/target loop on the exact body returned by lower.
ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned) ==
    /\ CompiledCatalogBodySource /\ CompiledFrameCheckerSource
    /\ steps \in Nat
    /\ walk[0] = <<FramePair(action.body,returned.body)>>
    /\ \A t \in 0..(steps-1) :
           /\ walk[t] # <<>>
           /\ walk[t+1]=CompiledFrameVisit(walk[t],targetIDs)
           /\ walk[t+1] # "mismatch"
    /\ walk[steps] = <<>>

\* The registration is zipped with the layout before lowering and publication.
CompiledReturnedCatalog(actions,layout,Lower(_,_)) ==
    IF CompiledCatalogBodySource
    THEN [i \in DOMAIN actions |-> Lower(actions[i],layout[i].id)]
    ELSE "unrecognized compiled catalog"

THEOREM TheReturnedCatalogUsesTheActionAndIDAtItsRegistration ==
    ASSUME NEW actions, NEW layout, NEW Lower(_,_), NEW i \in DOMAIN actions,
           DOMAIN actions=DOMAIN layout
    PROVE CompiledReturnedCatalog(actions,layout,Lower)[i]=Lower(actions[i],layout[i].id)
    BY ONLY ActualCompiledCatalogBodySource,(i \in DOMAIN actions),SMT DEF CompiledReturnedCatalog

CompiledFrameEntryBody(root,start) == IF start=0 THEN root ELSE root.right

CompiledFrameEntryPrefix(root,start) ==
    start=0 \/ (start=2 /\ root.kind="and" /\ root.left.kind="guard")

CompiledFrameDefinitionColumn(root,column,count) ==
    /\ column[1]=root /\ DOMAIN column=1..(count+1)
    /\ \A i \in 1..count : column[i].kind="define" /\ column[i].body=column[i+1]

SourceAssignmentEntry(source,definitions,count,start) ==
    /\ CompiledFrameEntryPrefix(source,start)
    /\ CompiledFrameDefinitionColumn(CompiledFrameEntryBody(source,start),definitions,count)

CompiledAssignmentEntryShape(first,raw,count,start) ==
    /\ CompiledFrameEntryPrefix(first,start)
    /\ CompiledFrameDefinitionColumn(CompiledFrameEntryBody(first,start),raw,count)

LOCAL THEOREM AnActualCompiledFramePairIsVisitedBeforeTheEmptyReturn ==
    ASSUME NEW action, NEW targetIDs, NEW walk, NEW steps, NEW returned,
           ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
           NEW t \in 0..steps, walk[t] # <<>>
    PROVE /\ t+1 \in 0..steps /\ walk[t+1]=CompiledFrameVisit(walk[t],targetIDs)
          /\ walk[t+1] # "mismatch"
PROOF
<1>end. steps \in Nat /\ walk[steps] = <<>>
    BY ONLY ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned)
        DEF ActualReturnedCompiledAction
<1>more. /\ t \in 0..(steps-1) /\ t+1 \in 0..steps
    BY ONLY (t \in 0..steps),(walk[t] # <<>>),<1>end,SMT
<1>. QED BY ONLY <1>more,ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),SMT
    DEF ActualReturnedCompiledAction

LOCAL THEOREM TheFirstCompiledDefinitionPairComesFromTheSameEntry ==
    ASSUME NEW action, NEW targetIDs, NEW walk, NEW steps, NEW returned,
           ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
           NEW start, CompiledFrameEntryPrefix(action.body,start)
    PROVE /\ start \in 0..steps /\ CompiledFrameEntryPrefix(returned.body,start)
          /\ walk[start] = <<FramePair(CompiledFrameEntryBody(action.body,start),CompiledFrameEntryBody(returned.body,start))>>
PROOF
<1>. DEFINE source == action.body
            compiled == returned.body
<1>actual. /\ CompiledFrameCheckerSource /\ steps \in Nat /\ walk[0] = <<FramePair(source,compiled)>>
    BY ONLY ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned)
        DEF ActualReturnedCompiledAction,source,compiled
<1>direct. CASE start=0
    BY ONLY <1>direct,<1>actual,SMT DEF CompiledFrameEntryPrefix,CompiledFrameEntryBody,source,compiled
<1>guarded. CASE start#0
    <2>shape. start=2 /\ source.kind="and" /\ source.left.kind="guard"
        BY ONLY <1>guarded,CompiledFrameEntryPrefix(action.body,start),SMT DEF CompiledFrameEntryPrefix,source
    <2>first. /\ 1 \in 0..steps /\ walk[1]=CompiledFrameVisit(walk[0],targetIDs)
              /\ walk[1] # "mismatch"
        BY ONLY <1>actual,ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
           AnActualCompiledFramePairIsVisitedBeforeTheEmptyReturn,IsaM("simp"),SMT
    <2>root. compiled.kind="and"
        BY ONLY <1>actual,<2>shape,<2>first,IsaM("simp"),SMT DEF CompiledFrameVisit,FramePair
    <2>. DEFINE children == <<FramePair(source.left,compiled.left),FramePair(source.right,compiled.right)>>
    <2>pushed. walk[1]=FramePopAndPush(<<FramePair(source,compiled)>>,children,2)
        BY ONLY <1>actual,<2>shape,<2>first,<2>root,SMT DEF CompiledFrameVisit,FramePair,children
    <2>pending. walk[1]=children
        BY ONLY <2>pushed,ALastFramePairIsReplacedByThePushedPairs,SMT DEF children
    <2>second. /\ 2 \in 0..steps /\ walk[2]=CompiledFrameVisit(walk[1],targetIDs)
               /\ walk[2] # "mismatch"
        BY ONLY <2>first,<2>pending,ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
           AnActualCompiledFramePairIsVisitedBeforeTheEmptyReturn,SMT DEF children
    <2>guard. compiled.left.kind="guard"
        BY ONLY <1>actual,<2>shape,<2>pending,<2>second,IsaM("simp"),SMT DEF CompiledFrameVisit,FramePair,children
    <2>popped. walk[2]=FramePopAndPush(children,<<>>,0)
        BY ONLY <1>actual,<2>shape,<2>pending,<2>second,<2>guard,SMT
            DEF CompiledFrameVisit,FramePair,children
    <2>next. walk[2] = <<FramePair(source.right,compiled.right)>>
        BY ONLY <2>popped,PoppingTheTopOfTwoFramePairsLeavesTheOther,SMT DEF children
    <2>. QED BY ONLY <2>shape,<2>root,<2>guard,<2>second,<2>next,SMT
        DEF CompiledFrameEntryPrefix,CompiledFrameEntryBody,source,compiled
<1>. QED BY ONLY <1>direct,<1>guarded,SMT

LOCAL THEOREM TheActualFrameCompareDescendsTheSameDefinitionChild ==
    ASSUME NEW action, NEW targetIDs, NEW walk, NEW steps, NEW returned,
           ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
           NEW t \in 0..steps, NEW source, NEW compiled,
           walk[t] = <<FramePair(source,compiled)>>, source.kind="define"
    PROVE /\ t+1 \in 0..steps /\ compiled.kind="define"
          /\ walk[t+1] = <<FramePair(source.body,compiled.body)>>
PROOF
<1>recognized. CompiledFrameCheckerSource
    BY ONLY ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned) DEF ActualReturnedCompiledAction
<1>next. /\ t+1 \in 0..steps /\ walk[t+1]=CompiledFrameVisit(walk[t],targetIDs)
         /\ walk[t+1] # "mismatch"
    BY ONLY (t \in 0..steps),(walk[t] = <<FramePair(source,compiled)>>),
       ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
       AnActualCompiledFramePairIsVisitedBeforeTheEmptyReturn,IsaM("simp"),SMT
<1>kind. compiled.kind="define"
    BY ONLY <1>recognized,<1>next,(walk[t] = <<FramePair(source,compiled)>>),(source.kind="define"),
        IsaM("simp"),SMT DEF CompiledFrameVisit,FramePair
<1>. DEFINE child == <<FramePair(source.body,compiled.body)>>
<1>pushed. walk[t+1]=FramePopAndPush(<<FramePair(source,compiled)>>,child,1)
    BY ONLY <1>recognized,<1>next,<1>kind,(walk[t] = <<FramePair(source,compiled)>>),
        (source.kind="define"),SMT DEF CompiledFrameVisit,FramePair,child
<1>. QED BY ONLY <1>next,<1>kind,<1>pushed,ALastFramePairIsReplacedByThePushedPairs,SMT DEF child

THEOREM TheReturnedCompiledActionSuppliesItsDefinitionEntry ==
    ASSUME NEW action, NEW targetIDs, NEW walk, NEW steps, NEW returned, NEW definitions,
           NEW count \in Nat, NEW start \in Nat,
           SourceAssignmentEntry(action.body,definitions,count,start),
           ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned)
    PROVE \E raw :
             /\ CompiledAssignmentEntryShape(returned.body,raw,count,start)
             /\ \A i \in 1..(count+1) :
                    /\ start+i-1 \in 0..steps
                    /\ walk[start+i-1] = << <<definitions[i],raw[i]>> >>
PROOF
<1>. DEFINE time(i) == start+i-1
            raw == [i \in 1..(count+1) |-> walk[time(i)][1][2]]
            paired(i) == /\ time(i) \in 0..steps
                         /\ walk[time(i)] = <<FramePair(definitions[i],raw[i])>>
            P(k) == k <= count => paired(k+1)
<1>source. /\ CompiledFrameEntryPrefix(action.body,start)
           /\ definitions[1]=CompiledFrameEntryBody(action.body,start)
           /\ \A i \in 1..count : definitions[i].kind="define" /\ definitions[i].body=definitions[i+1]
    BY ONLY SourceAssignmentEntry(action.body,definitions,count,start)
        DEF SourceAssignmentEntry,CompiledFrameDefinitionColumn
<1>entry. /\ start \in 0..steps /\ CompiledFrameEntryPrefix(returned.body,start)
          /\ walk[start] = <<FramePair(CompiledFrameEntryBody(action.body,start),CompiledFrameEntryBody(returned.body,start))>>
    BY ONLY <1>source,ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
        TheFirstCompiledDefinitionPairComesFromTheSameEntry,SMT
<1>root. raw[1]=CompiledFrameEntryBody(returned.body,start)
    BY ONLY <1>entry,(count \in Nat),(start \in Nat),IsaM("simp"),SMT DEF raw,time,FramePair
<1>zero. P(0)
    BY ONLY <1>source,<1>entry,<1>root,(start \in Nat),SMT DEF P,paired,time
<1>edge. ASSUME NEW i \in 1..count, paired(i)
          PROVE /\ paired(i+1) /\ raw[i].kind="define" /\ raw[i].body=raw[i+1]
    <2>before. /\ time(i) \in 0..steps /\ walk[time(i)] = <<FramePair(definitions[i],raw[i])>>
        BY ONLY paired(i) DEF paired
    <2>source. definitions[i].kind="define" /\ definitions[i].body=definitions[i+1]
        BY ONLY (i \in 1..count),<1>source,SMT
    <2>next. /\ time(i)+1 \in 0..steps /\ raw[i].kind="define"
             /\ walk[time(i)+1] = <<FramePair(definitions[i].body,raw[i].body)>>
        BY ONLY <2>before,<2>source,ActualReturnedCompiledAction(action,targetIDs,walk,steps,returned),
            TheActualFrameCompareDescendsTheSameDefinitionChild,SMT
    <2>index. /\ i+1 \in 1..(count+1) /\ time(i+1)=time(i)+1
        BY ONLY (i \in 1..count),(count \in Nat),(start \in Nat),SMT DEF time
    <2>body. raw[i].body=raw[i+1]
        BY ONLY <2>index,<2>next,IsaM("simp"),SMT DEF raw,FramePair
    <2>. QED BY ONLY <2>next,<2>body,<2>source,<2>index,SMT DEF paired
<1>advance. \A k \in Nat : P(k) => P(k+1)
    <2>. TAKE k \in Nat
    <2>nontrivial. ASSUME P(k), k+1 <= count PROVE paired(k+1+1)
        <3>index. k <= count /\ k+1 \in 1..count
            BY ONLY (k \in Nat),(count \in Nat),(k+1 <= count),SMT
        <3>pending. paired(k+1)
            BY ONLY <3>index,P(k),PTL DEF P
        <3>. QED BY ONLY <3>index,<3>pending,<1>edge,IsaM("blast"),SMT
    <2>. QED BY ONLY <2>nontrivial,IsaM("blast"),SMT DEF P
<1>induction. \A k \in Nat : P(k)
    BY ONLY <1>zero,<1>advance,NatInduction
<1>pairs. \A i \in 1..(count+1) : paired(i)
    <2>. TAKE i \in 1..(count+1)
    <2>index. /\ i-1 \in Nat /\ i-1 <= count /\ i-1+1=i
        BY ONLY (i \in 1..(count+1)),(count \in Nat),SMT
    <2>. QED BY ONLY <2>index,<1>induction,SMT DEF P
<1>column. /\ DOMAIN raw=1..(count+1)
           /\ \A i \in 1..count : raw[i].kind="define" /\ raw[i].body=raw[i+1]
    BY ONLY (count \in Nat),<1>pairs,<1>edge,SMT DEF raw
<1>. WITNESS raw
<1>. QED BY ONLY <1>entry,<1>root,<1>column,<1>pairs,SMT
    DEF CompiledAssignmentEntryShape,CompiledFrameDefinitionColumn,paired,time,FramePair
====

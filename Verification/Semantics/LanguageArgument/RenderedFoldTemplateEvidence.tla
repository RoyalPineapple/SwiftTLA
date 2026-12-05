---- MODULE RenderedFoldTemplateEvidence ----
EXTENDS ExpressionOutcomePreservation, CompilerInputPageBlock104, CompilerInputPageBlock105, CompilerInputPageBlock106

\* The exact source pages cover the foldFunction renderer branch. In the
\* reviewed Swift interpretation, the arity check admits two parameters and
\* the scheduled interpolations bind children 2, 1 and 0 as sequence, base
\* and combiner. The emitted singleton domains capture the sequence and
\* base, then each member and its completed suffix, before the combiner.
\* This byte check does not prove the Swift renderer or TLC evaluator.
\* The value history below is for a total combiner. A configured failing
\* fold still needs a theorem linking reached physical calls and failures
\* to the native and source observations. The executable control checks
\* that boundary for one accumulator-ignoring division, not all folds.

LOCAL TemplatePage104 ==
    /\ \A j \in 1..16 : CompilerInputByte[106368 + j - 1] = <<41, 34, 41, 93, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6649
    /\ \A j \in 1..16 : CompilerInputByte[106384 + j - 1] = <<32, 32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 102, 111, 108, 100>>[j] \* CompilerInputPage6650
    /\ \A j \in 1..16 : CompilerInputByte[106400 + j - 1] = <<70, 117, 110, 99, 116, 105, 111, 110, 40, 108, 101, 116, 32, 98, 105, 110>>[j] \* CompilerInputPage6651
    /\ \A j \in 1..16 : CompilerInputByte[106416 + j - 1] = <<100, 101, 114, 115, 41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6652
    /\ \A j \in 1..16 : CompilerInputByte[106432 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 103, 117, 97, 114, 100>>[j] \* CompilerInputPage6653
    /\ \A j \in 1..16 : CompilerInputByte[106448 + j - 1] = <<32, 98, 105, 110, 100, 101, 114, 115, 46, 99, 111, 117, 110, 116, 32, 61>>[j] \* CompilerInputPage6654
    /\ \A j \in 1..16 : CompilerInputByte[106464 + j - 1] = <<61, 32, 50, 44, 32, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 46>>[j] \* CompilerInputPage6655
    /\ \A j \in 1..16 : CompilerInputByte[106480 + j - 1] = <<99, 104, 105, 108, 100, 114, 101, 110, 46, 99, 111, 117, 110, 116, 32, 61>>[j] \* CompilerInputPage6656

LOCAL THEOREM ExactTemplatePage104 == TemplatePage104
    BY ONLY CompilerInputPageBlock104AtFileOffsets,PTL DEF TemplatePage104

LOCAL TemplatePage105 ==
    /\ \A j \in 1..16 : CompilerInputByte[106496 + j - 1] = <<61, 32, 51, 32, 101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6657
    /\ \A j \in 1..16 : CompilerInputByte[106512 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6658
    /\ \A j \in 1..16 : CompilerInputByte[106528 + j - 1] = <<32, 32, 32, 116, 104, 114, 111, 119, 32, 67, 111, 109, 112, 105, 108, 101>>[j] \* CompilerInputPage6659
    /\ \A j \in 1..16 : CompilerInputByte[106544 + j - 1] = <<100, 86, 97, 108, 117, 101, 84, 121, 112, 101, 46, 100, 105, 97, 103, 110>>[j] \* CompilerInputPage6660
    /\ \A j \in 1..16 : CompilerInputByte[106560 + j - 1] = <<111, 115, 116, 105, 99, 40, 34, 114, 101, 110, 100, 101, 114, 105, 110, 103>>[j] \* CompilerInputPage6661
    /\ \A j \in 1..16 : CompilerInputByte[106576 + j - 1] = <<46, 102, 111, 108, 100, 34, 44, 32, 34, 115, 101, 113, 117, 101, 110, 99>>[j] \* CompilerInputPage6662
    /\ \A j \in 1..16 : CompilerInputByte[106592 + j - 1] = <<101, 32, 102, 111, 108, 100, 32, 114, 101, 113, 117, 105, 114, 101, 115, 32>>[j] \* CompilerInputPage6663
    /\ \A j \in 1..16 : CompilerInputByte[106608 + j - 1] = <<116, 119, 111, 32, 112, 97, 114, 97, 109, 101, 116, 101, 114, 115, 44, 32>>[j] \* CompilerInputPage6664
    /\ \A j \in 1..16 : CompilerInputByte[106624 + j - 1] = <<97, 32, 98, 111, 100, 121, 44, 32, 97, 32, 98, 97, 115, 101, 44, 32>>[j] \* CompilerInputPage6665
    /\ \A j \in 1..16 : CompilerInputByte[106640 + j - 1] = <<97, 110, 100, 32, 97, 32, 115, 101, 113, 117, 101, 110, 99, 101, 34, 41>>[j] \* CompilerInputPage6666
    /\ \A j \in 1..16 : CompilerInputByte[106656 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6667
    /\ \A j \in 1..16 : CompilerInputByte[106672 + j - 1] = <<32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6668
    /\ \A j \in 1..16 : CompilerInputByte[106688 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 115>>[j] \* CompilerInputPage6669
    /\ \A j \in 1..16 : CompilerInputByte[106704 + j - 1] = <<101, 113, 117, 101, 110, 99, 101, 32, 61, 32, 108, 111, 99, 97, 108, 78>>[j] \* CompilerInputPage6670
    /\ \A j \in 1..16 : CompilerInputByte[106720 + j - 1] = <<97, 109, 101, 40, 34, 102, 111, 108, 100, 83, 101, 113, 117, 101, 110, 99>>[j] \* CompilerInputPage6671
    /\ \A j \in 1..16 : CompilerInputByte[106736 + j - 1] = <<101, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6672
    /\ \A j \in 1..16 : CompilerInputByte[106752 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 98, 97, 115, 101>>[j] \* CompilerInputPage6673
    /\ \A j \in 1..16 : CompilerInputByte[106768 + j - 1] = <<32, 61, 32, 108, 111, 99, 97, 108, 78, 97, 109, 101, 40, 34, 102, 111>>[j] \* CompilerInputPage6674
    /\ \A j \in 1..16 : CompilerInputByte[106784 + j - 1] = <<108, 100, 66, 97, 115, 101, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6675
    /\ \A j \in 1..16 : CompilerInputByte[106800 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116>>[j] \* CompilerInputPage6676
    /\ \A j \in 1..16 : CompilerInputByte[106816 + j - 1] = <<32, 99, 111, 109, 98, 105, 110, 101, 32, 61, 32, 108, 111, 99, 97, 108>>[j] \* CompilerInputPage6677
    /\ \A j \in 1..16 : CompilerInputByte[106832 + j - 1] = <<78, 97, 109, 101, 40, 34, 102, 111, 108, 100, 67, 111, 109, 98, 105, 110>>[j] \* CompilerInputPage6678
    /\ \A j \in 1..16 : CompilerInputByte[106848 + j - 1] = <<101, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6679
    /\ \A j \in 1..16 : CompilerInputByte[106864 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 102, 111, 108, 100>>[j] \* CompilerInputPage6680
    /\ \A j \in 1..16 : CompilerInputByte[106880 + j - 1] = <<32, 61, 32, 108, 111, 99, 97, 108, 78, 97, 109, 101, 40, 34, 102, 111>>[j] \* CompilerInputPage6681
    /\ \A j \in 1..16 : CompilerInputByte[106896 + j - 1] = <<108, 100, 83, 117, 102, 102, 105, 120, 34, 41, 10, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6682
    /\ \A j \in 1..16 : CompilerInputByte[106912 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108>>[j] \* CompilerInputPage6683
    /\ \A j \in 1..16 : CompilerInputByte[106928 + j - 1] = <<101, 116, 32, 105, 110, 100, 101, 120, 32, 61, 32, 108, 111, 99, 97, 108>>[j] \* CompilerInputPage6684
    /\ \A j \in 1..16 : CompilerInputByte[106944 + j - 1] = <<78, 97, 109, 101, 40, 34, 102, 111, 108, 100, 73, 110, 100, 101, 120, 34>>[j] \* CompilerInputPage6685
    /\ \A j \in 1..16 : CompilerInputByte[106960 + j - 1] = <<41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6686
    /\ \A j \in 1..16 : CompilerInputByte[106976 + j - 1] = <<32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 115, 101, 116, 117, 112, 32>>[j] \* CompilerInputPage6687
    /\ \A j \in 1..16 : CompilerInputByte[106992 + j - 1] = <<61, 32, 108, 111, 99, 97, 108, 78, 97, 109, 101, 40, 34, 102, 111, 108>>[j] \* CompilerInputPage6688
    /\ \A j \in 1..16 : CompilerInputByte[107008 + j - 1] = <<100, 83, 101, 116, 117, 112, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6689
    /\ \A j \in 1..16 : CompilerInputByte[107024 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116>>[j] \* CompilerInputPage6690
    /\ \A j \in 1..16 : CompilerInputByte[107040 + j - 1] = <<32, 97, 114, 103, 117, 109, 101, 110, 116, 115, 32, 61, 32, 108, 111, 99>>[j] \* CompilerInputPage6691
    /\ \A j \in 1..16 : CompilerInputByte[107056 + j - 1] = <<97, 108, 78, 97, 109, 101, 40, 34, 102, 111, 108, 100, 65, 114, 103, 117>>[j] \* CompilerInputPage6692
    /\ \A j \in 1..16 : CompilerInputByte[107072 + j - 1] = <<109, 101, 110, 116, 115, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6693
    /\ \A j \in 1..16 : CompilerInputByte[107088 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32>>[j] \* CompilerInputPage6694
    /\ \A j \in 1..16 : CompilerInputByte[107104 + j - 1] = <<114, 101, 115, 117, 108, 116, 32, 61, 32, 108, 111, 99, 97, 108, 78, 97>>[j] \* CompilerInputPage6695
    /\ \A j \in 1..16 : CompilerInputByte[107120 + j - 1] = <<109, 101, 40, 34, 102, 111, 108, 100, 82, 101, 115, 117, 108, 116, 34, 41>>[j] \* CompilerInputPage6696
    /\ \A j \in 1..16 : CompilerInputByte[107136 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6697
    /\ \A j \in 1..16 : CompilerInputByte[107152 + j - 1] = <<32, 32, 32, 32, 32, 108, 101, 116, 32, 110, 101, 120, 116, 32, 61, 32>>[j] \* CompilerInputPage6698
    /\ \A j \in 1..16 : CompilerInputByte[107168 + j - 1] = <<108, 111, 99, 97, 108, 78, 97, 109, 101, 40, 34, 102, 111, 108, 100, 78>>[j] \* CompilerInputPage6699
    /\ \A j \in 1..16 : CompilerInputByte[107184 + j - 1] = <<101, 120, 116, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6700
    /\ \A j \in 1..16 : CompilerInputByte[107200 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 112, 97>>[j] \* CompilerInputPage6701
    /\ \A j \in 1..16 : CompilerInputByte[107216 + j - 1] = <<114, 97, 109, 101, 116, 101, 114, 115, 32, 61, 32, 116, 114, 121, 32, 98>>[j] \* CompilerInputPage6702
    /\ \A j \in 1..16 : CompilerInputByte[107232 + j - 1] = <<105, 110, 100, 101, 114, 115, 46, 109, 97, 112, 40, 98, 105, 110, 100, 101>>[j] \* CompilerInputPage6703
    /\ \A j \in 1..16 : CompilerInputByte[107248 + j - 1] = <<114, 78, 97, 109, 101, 41, 46, 106, 111, 105, 110, 101, 100, 40, 115, 101>>[j] \* CompilerInputPage6704
    /\ \A j \in 1..16 : CompilerInputByte[107264 + j - 1] = <<112, 97, 114, 97, 116, 111, 114, 58, 32, 34, 44, 32, 34, 41, 10, 32>>[j] \* CompilerInputPage6705
    /\ \A j \in 1..16 : CompilerInputByte[107280 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6706
    /\ \A j \in 1..16 : CompilerInputByte[107296 + j - 1] = <<32, 32, 32, 47, 47, 32, 69, 118, 97, 108, 117, 97, 116, 101, 32, 115>>[j] \* CompilerInputPage6707
    /\ \A j \in 1..16 : CompilerInputByte[107312 + j - 1] = <<101, 116, 117, 112, 32, 97, 110, 100, 32, 101, 97, 99, 104, 32, 115, 117>>[j] \* CompilerInputPage6708
    /\ \A j \in 1..16 : CompilerInputByte[107328 + j - 1] = <<102, 102, 105, 120, 32, 98, 101, 102, 111, 114, 101, 32, 112, 97, 115, 115>>[j] \* CompilerInputPage6709
    /\ \A j \in 1..16 : CompilerInputByte[107344 + j - 1] = <<105, 110, 103, 32, 99, 111, 110, 99, 114, 101, 116, 101, 32, 118, 97, 108>>[j] \* CompilerInputPage6710
    /\ \A j \in 1..16 : CompilerInputByte[107360 + j - 1] = <<117, 101, 115, 32, 116, 111, 32, 116, 104, 101, 32, 98, 121, 45, 110, 97>>[j] \* CompilerInputPage6711
    /\ \A j \in 1..16 : CompilerInputByte[107376 + j - 1] = <<109, 101, 32, 111, 112, 101, 114, 97, 116, 111, 114, 46, 10, 32, 32, 32>>[j] \* CompilerInputPage6712
    /\ \A j \in 1..16 : CompilerInputByte[107392 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6713
    /\ \A j \in 1..16 : CompilerInputByte[107408 + j - 1] = <<32, 112, 97, 114, 116, 115, 46, 97, 112, 112, 101, 110, 100, 40, 34, 40>>[j] \* CompilerInputPage6714
    /\ \A j \in 1..16 : CompilerInputByte[107424 + j - 1] = <<76, 69, 84, 32, 92, 40, 115, 101, 113, 117, 101, 110, 99, 101, 41, 32>>[j] \* CompilerInputPage6715
    /\ \A j \in 1..16 : CompilerInputByte[107440 + j - 1] = <<61, 61, 32, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6716
    /\ \A j \in 1..16 : CompilerInputByte[107456 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 115, 99, 104, 101, 100, 117>>[j] \* CompilerInputPage6717
    /\ \A j \in 1..16 : CompilerInputByte[107472 + j - 1] = <<108, 101, 40, 91, 46, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 40>>[j] \* CompilerInputPage6718
    /\ \A j \in 1..16 : CompilerInputByte[107488 + j - 1] = <<101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 46, 99, 104, 105, 108, 100>>[j] \* CompilerInputPage6719
    /\ \A j \in 1..16 : CompilerInputByte[107504 + j - 1] = <<114, 101, 110, 91, 50, 93, 41, 44, 32, 46, 116, 101, 120, 116, 40, 34>>[j] \* CompilerInputPage6720

LOCAL THEOREM ExactTemplatePage105 == TemplatePage105
    BY ONLY CompilerInputPageBlock105AtFileOffsets,PTL DEF TemplatePage105

LOCAL TemplatePage106 ==
    /\ \A j \in 1..16 : CompilerInputByte[107520 + j - 1] = <<32, 92, 40, 98, 97, 115, 101, 41, 32, 61, 61, 32, 34, 41, 44, 32>>[j] \* CompilerInputPage6721
    /\ \A j \in 1..16 : CompilerInputByte[107536 + j - 1] = <<46, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 40, 101, 120, 112, 114>>[j] \* CompilerInputPage6722
    /\ \A j \in 1..16 : CompilerInputByte[107552 + j - 1] = <<101, 115, 115, 105, 111, 110, 46, 99, 104, 105, 108, 100, 114, 101, 110, 91>>[j] \* CompilerInputPage6723
    /\ \A j \in 1..16 : CompilerInputByte[107568 + j - 1] = <<49, 93, 41, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6724
    /\ \A j \in 1..16 : CompilerInputByte[107584 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 46, 116, 101>>[j] \* CompilerInputPage6725
    /\ \A j \in 1..16 : CompilerInputByte[107600 + j - 1] = <<120, 116, 40, 34, 32, 92, 40, 99, 111, 109, 98, 105, 110, 101, 41, 40>>[j] \* CompilerInputPage6726
    /\ \A j \in 1..16 : CompilerInputByte[107616 + j - 1] = <<92, 40, 112, 97, 114, 97, 109, 101, 116, 101, 114, 115, 41, 41, 32, 61>>[j] \* CompilerInputPage6727
    /\ \A j \in 1..16 : CompilerInputByte[107632 + j - 1] = <<61, 32, 34, 41, 44, 32, 46, 101, 120, 112, 114, 101, 115, 115, 105, 111>>[j] \* CompilerInputPage6728
    /\ \A j \in 1..16 : CompilerInputByte[107648 + j - 1] = <<110, 40, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 46, 99, 104, 105>>[j] \* CompilerInputPage6729
    /\ \A j \in 1..16 : CompilerInputByte[107664 + j - 1] = <<108, 100, 114, 101, 110, 91, 48, 93, 41, 44, 10, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6730
    /\ \A j \in 1..16 : CompilerInputByte[107680 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6731
    /\ \A j \in 1..16 : CompilerInputByte[107696 + j - 1] = <<32, 32, 32, 46, 116, 101, 120, 116, 40, 34, 32, 73, 78, 32, 40, 67>>[j] \* CompilerInputPage6732
    /\ \A j \in 1..16 : CompilerInputByte[107712 + j - 1] = <<72, 79, 79, 83, 69, 32, 92, 40, 114, 101, 115, 117, 108, 116, 41, 32>>[j] \* CompilerInputPage6733
    /\ \A j \in 1..16 : CompilerInputByte[107728 + j - 1] = <<92, 92, 105, 110, 32, 123, 40, 76, 69, 84, 32, 92, 40, 102, 111, 108>>[j] \* CompilerInputPage6734
    /\ \A j \in 1..16 : CompilerInputByte[107744 + j - 1] = <<100, 41, 91, 92, 40, 105, 110, 100, 101, 120, 41, 32, 92, 92, 105, 110>>[j] \* CompilerInputPage6735
    /\ \A j \in 1..16 : CompilerInputByte[107760 + j - 1] = <<32, 49, 46, 46, 40, 76, 101, 110, 40, 92, 40, 115, 101, 116, 117, 112>>[j] \* CompilerInputPage6736
    /\ \A j \in 1..16 : CompilerInputByte[107776 + j - 1] = <<41, 91, 49, 93, 41, 32, 43, 32, 49, 41, 93, 32, 61, 61, 32, 34>>[j] \* CompilerInputPage6737
    /\ \A j \in 1..16 : CompilerInputByte[107792 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6738
    /\ \A j \in 1..16 : CompilerInputByte[107808 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 43, 32, 34>>[j] \* CompilerInputPage6739
    /\ \A j \in 1..16 : CompilerInputByte[107824 + j - 1] = <<73, 70, 32, 92, 40, 105, 110, 100, 101, 120, 41, 32, 62, 32, 76, 101>>[j] \* CompilerInputPage6740
    /\ \A j \in 1..16 : CompilerInputByte[107840 + j - 1] = <<110, 40, 92, 40, 115, 101, 116, 117, 112, 41, 91, 49, 93, 41, 32, 84>>[j] \* CompilerInputPage6741
    /\ \A j \in 1..16 : CompilerInputByte[107856 + j - 1] = <<72, 69, 78, 32, 92, 40, 115, 101, 116, 117, 112, 41, 91, 50, 93, 32>>[j] \* CompilerInputPage6742
    /\ \A j \in 1..16 : CompilerInputByte[107872 + j - 1] = <<34, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6743
    /\ \A j \in 1..16 : CompilerInputByte[107888 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 43, 32>>[j] \* CompilerInputPage6744
    /\ \A j \in 1..16 : CompilerInputByte[107904 + j - 1] = <<34, 69, 76, 83, 69, 32, 40, 67, 72, 79, 79, 83, 69, 32, 92, 40>>[j] \* CompilerInputPage6745
    /\ \A j \in 1..16 : CompilerInputByte[107920 + j - 1] = <<110, 101, 120, 116, 41, 32, 92, 92, 105, 110, 32, 123, 92, 40, 99, 111>>[j] \* CompilerInputPage6746
    /\ \A j \in 1..16 : CompilerInputByte[107936 + j - 1] = <<109, 98, 105, 110, 101, 41, 40, 92, 40, 97, 114, 103, 117, 109, 101, 110>>[j] \* CompilerInputPage6747
    /\ \A j \in 1..16 : CompilerInputByte[107952 + j - 1] = <<116, 115, 41, 91, 49, 93, 44, 32, 92, 40, 97, 114, 103, 117, 109, 101>>[j] \* CompilerInputPage6748
    /\ \A j \in 1..16 : CompilerInputByte[107968 + j - 1] = <<110, 116, 115, 41, 91, 50, 93, 41, 32, 58, 32, 34, 10, 32, 32, 32>>[j] \* CompilerInputPage6749
    /\ \A j \in 1..16 : CompilerInputByte[107984 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6750
    /\ \A j \in 1..16 : CompilerInputByte[108000 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 43, 32, 34, 92, 40, 97, 114>>[j] \* CompilerInputPage6751
    /\ \A j \in 1..16 : CompilerInputByte[108016 + j - 1] = <<103, 117, 109, 101, 110, 116, 115, 41, 32, 92, 92, 105, 110, 32, 123, 60>>[j] \* CompilerInputPage6752
    /\ \A j \in 1..16 : CompilerInputByte[108032 + j - 1] = <<60, 92, 40, 115, 101, 116, 117, 112, 41, 91, 49, 93, 91, 92, 40, 105>>[j] \* CompilerInputPage6753
    /\ \A j \in 1..16 : CompilerInputByte[108048 + j - 1] = <<110, 100, 101, 120, 41, 93, 44, 32, 92, 40, 102, 111, 108, 100, 41, 91>>[j] \* CompilerInputPage6754
    /\ \A j \in 1..16 : CompilerInputByte[108064 + j - 1] = <<92, 40, 105, 110, 100, 101, 120, 41, 32, 43, 32, 49, 93, 62, 62, 125>>[j] \* CompilerInputPage6755
    /\ \A j \in 1..16 : CompilerInputByte[108080 + j - 1] = <<125, 32, 58, 32, 84, 82, 85, 69, 41, 32, 34, 10, 32, 32, 32, 32>>[j] \* CompilerInputPage6756
    /\ \A j \in 1..16 : CompilerInputByte[108096 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6757
    /\ \A j \in 1..16 : CompilerInputByte[108112 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 43, 32, 34, 73, 78, 32, 92, 40>>[j] \* CompilerInputPage6758
    /\ \A j \in 1..16 : CompilerInputByte[108128 + j - 1] = <<102, 111, 108, 100, 41, 91, 49, 93, 41, 32, 58, 32, 92, 40, 115, 101>>[j] \* CompilerInputPage6759
    /\ \A j \in 1..16 : CompilerInputByte[108144 + j - 1] = <<116, 117, 112, 41, 32, 92, 92, 105, 110, 32, 123, 60, 60, 92, 40, 115>>[j] \* CompilerInputPage6760
    /\ \A j \in 1..16 : CompilerInputByte[108160 + j - 1] = <<101, 113, 117, 101, 110, 99, 101, 41, 44, 32, 92, 40, 98, 97, 115, 101>>[j] \* CompilerInputPage6761
    /\ \A j \in 1..16 : CompilerInputByte[108176 + j - 1] = <<41, 62, 62, 125, 125, 32, 58, 32, 84, 82, 85, 69, 41, 41, 34, 41>>[j] \* CompilerInputPage6762
    /\ \A j \in 1..16 : CompilerInputByte[108192 + j - 1] = <<93, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6763

LOCAL THEOREM ExactTemplatePage106 == TemplatePage106
    BY ONLY CompilerInputPageBlock106AtFileOffsets,PTL DEF TemplatePage106

TemplateBytesMatch ==
    /\ TemplatePage104
    /\ TemplatePage105
    /\ TemplatePage106

THEOREM CheckedFoldTemplateBytes == TemplateBytesMatch
    BY ONLY ExactTemplatePage104,ExactTemplatePage105,ExactTemplatePage106 DEF TemplateBytesMatch

THEOREM CheckedFoldTemplateAndDescendingValueHistory ==
    ASSUME NEW A, NEW xs \in Seq(A), NEW V, NEW base \in V,
           NEW combine \in [A -> [V -> V]]
    PROVE LET suffix == RenderedFoldSuffix(xs,base,combine)
              history == [i \in 0..Len(xs) |->
                  [kind |-> "value",value |-> suffix[Len(xs)+1-i]]]
              Step(j,old) == [kind |-> "value",value |-> combine[xs[j]][old.value]]
          IN /\ TemplateBytesMatch
             /\ FoldSuffixEquation(xs,base,combine,suffix)
             /\ FoldTrace(xs,[kind |-> "value",value |-> base],history,Step)
             /\ history[Len(xs)].value=suffix[1]
    BY CheckedFoldTemplateBytes,RenderedFoldSuffixUsesDescendingIndices
====

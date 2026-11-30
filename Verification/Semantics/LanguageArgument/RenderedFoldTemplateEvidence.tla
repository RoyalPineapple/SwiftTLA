---- MODULE RenderedFoldTemplateEvidence ----
EXTENDS ExpressionOutcomePreservation, CompilerInputPageBlock93, CompilerInputPageBlock94, CompilerInputPageBlock95

\* Exact input pages cover the complete foldFunction switch case. The Swift
\* interpretation is reviewed: the guard fixes arity, names bind the
\* emitted terms without capture, and schedule emits children 2, 1, 0 in
\* that lexical order. This does not check a Swift execution semantics.

LOCAL TemplatePage93 ==
    /\ \A j \in 1..16 : CompilerInputByte[95200 + j - 1] = <<41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5951
    /\ \A j \in 1..16 : CompilerInputByte[95216 + j - 1] = <<32, 32, 99, 97, 115, 101, 32, 46, 102, 111, 108, 100, 70, 117, 110, 99>>[j] \* CompilerInputPage5952

LOCAL THEOREM ExactTemplatePage93 == TemplatePage93
    BY ONLY CompilerInputPageBlock93AtFileOffsets,PTL DEF TemplatePage93

LOCAL TemplatePage94 ==
    /\ \A j \in 1..16 : CompilerInputByte[95232 + j - 1] = <<116, 105, 111, 110, 40, 108, 101, 116, 32, 98, 105, 110, 100, 101, 114, 115>>[j] \* CompilerInputPage5953
    /\ \A j \in 1..16 : CompilerInputByte[95248 + j - 1] = <<41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5954
    /\ \A j \in 1..16 : CompilerInputByte[95264 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 103, 117, 97, 114, 100, 32, 98, 105, 110>>[j] \* CompilerInputPage5955
    /\ \A j \in 1..16 : CompilerInputByte[95280 + j - 1] = <<100, 101, 114, 115, 46, 99, 111, 117, 110, 116, 32, 61, 61, 32, 50, 44>>[j] \* CompilerInputPage5956
    /\ \A j \in 1..16 : CompilerInputByte[95296 + j - 1] = <<32, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 46, 99, 104, 105, 108>>[j] \* CompilerInputPage5957
    /\ \A j \in 1..16 : CompilerInputByte[95312 + j - 1] = <<100, 114, 101, 110, 46, 99, 111, 117, 110, 116, 32, 61, 61, 32, 51, 32>>[j] \* CompilerInputPage5958
    /\ \A j \in 1..16 : CompilerInputByte[95328 + j - 1] = <<101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5959
    /\ \A j \in 1..16 : CompilerInputByte[95344 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 116>>[j] \* CompilerInputPage5960
    /\ \A j \in 1..16 : CompilerInputByte[95360 + j - 1] = <<104, 114, 111, 119, 32, 67, 111, 109, 112, 105, 108, 101, 100, 86, 97, 108>>[j] \* CompilerInputPage5961
    /\ \A j \in 1..16 : CompilerInputByte[95376 + j - 1] = <<117, 101, 84, 121, 112, 101, 46, 100, 105, 97, 103, 110, 111, 115, 116, 105>>[j] \* CompilerInputPage5962
    /\ \A j \in 1..16 : CompilerInputByte[95392 + j - 1] = <<99, 40, 34, 114, 101, 110, 100, 101, 114, 105, 110, 103, 46, 102, 111, 108>>[j] \* CompilerInputPage5963
    /\ \A j \in 1..16 : CompilerInputByte[95408 + j - 1] = <<100, 34, 44, 32, 34, 115, 101, 113, 117, 101, 110, 99, 101, 32, 102, 111>>[j] \* CompilerInputPage5964
    /\ \A j \in 1..16 : CompilerInputByte[95424 + j - 1] = <<108, 100, 32, 114, 101, 113, 117, 105, 114, 101, 115, 32, 116, 119, 111, 32>>[j] \* CompilerInputPage5965
    /\ \A j \in 1..16 : CompilerInputByte[95440 + j - 1] = <<112, 97, 114, 97, 109, 101, 116, 101, 114, 115, 44, 32, 97, 32, 98, 111>>[j] \* CompilerInputPage5966
    /\ \A j \in 1..16 : CompilerInputByte[95456 + j - 1] = <<100, 121, 44, 32, 97, 32, 98, 97, 115, 101, 44, 32, 97, 110, 100, 32>>[j] \* CompilerInputPage5967
    /\ \A j \in 1..16 : CompilerInputByte[95472 + j - 1] = <<97, 32, 115, 101, 113, 117, 101, 110, 99, 101, 34, 41, 10, 32, 32, 32>>[j] \* CompilerInputPage5968
    /\ \A j \in 1..16 : CompilerInputByte[95488 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5969
    /\ \A j \in 1..16 : CompilerInputByte[95504 + j - 1] = <<32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5970
    /\ \A j \in 1..16 : CompilerInputByte[95520 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 115, 101, 113, 117, 101>>[j] \* CompilerInputPage5971
    /\ \A j \in 1..16 : CompilerInputByte[95536 + j - 1] = <<110, 99, 101, 32, 61, 32, 108, 111, 99, 97, 108, 78, 97, 109, 101, 40>>[j] \* CompilerInputPage5972
    /\ \A j \in 1..16 : CompilerInputByte[95552 + j - 1] = <<34, 102, 111, 108, 100, 83, 101, 113, 117, 101, 110, 99, 101, 34, 41, 10>>[j] \* CompilerInputPage5973
    /\ \A j \in 1..16 : CompilerInputByte[95568 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5974
    /\ \A j \in 1..16 : CompilerInputByte[95584 + j - 1] = <<32, 32, 32, 32, 108, 101, 116, 32, 98, 97, 115, 101, 32, 61, 32, 108>>[j] \* CompilerInputPage5975
    /\ \A j \in 1..16 : CompilerInputByte[95600 + j - 1] = <<111, 99, 97, 108, 78, 97, 109, 101, 40, 34, 102, 111, 108, 100, 66, 97>>[j] \* CompilerInputPage5976
    /\ \A j \in 1..16 : CompilerInputByte[95616 + j - 1] = <<115, 101, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5977
    /\ \A j \in 1..16 : CompilerInputByte[95632 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 99, 111, 109>>[j] \* CompilerInputPage5978
    /\ \A j \in 1..16 : CompilerInputByte[95648 + j - 1] = <<98, 105, 110, 101, 32, 61, 32, 108, 111, 99, 97, 108, 78, 97, 109, 101>>[j] \* CompilerInputPage5979
    /\ \A j \in 1..16 : CompilerInputByte[95664 + j - 1] = <<40, 34, 102, 111, 108, 100, 67, 111, 109, 98, 105, 110, 101, 34, 41, 10>>[j] \* CompilerInputPage5980
    /\ \A j \in 1..16 : CompilerInputByte[95680 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5981
    /\ \A j \in 1..16 : CompilerInputByte[95696 + j - 1] = <<32, 32, 32, 32, 108, 101, 116, 32, 102, 111, 108, 100, 32, 61, 32, 108>>[j] \* CompilerInputPage5982
    /\ \A j \in 1..16 : CompilerInputByte[95712 + j - 1] = <<111, 99, 97, 108, 78, 97, 109, 101, 40, 34, 102, 111, 108, 100, 83, 117>>[j] \* CompilerInputPage5983
    /\ \A j \in 1..16 : CompilerInputByte[95728 + j - 1] = <<102, 102, 105, 120, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5984
    /\ \A j \in 1..16 : CompilerInputByte[95744 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 105>>[j] \* CompilerInputPage5985
    /\ \A j \in 1..16 : CompilerInputByte[95760 + j - 1] = <<110, 100, 101, 120, 32, 61, 32, 108, 111, 99, 97, 108, 78, 97, 109, 101>>[j] \* CompilerInputPage5986
    /\ \A j \in 1..16 : CompilerInputByte[95776 + j - 1] = <<40, 34, 102, 111, 108, 100, 73, 110, 100, 101, 120, 34, 41, 10, 32, 32>>[j] \* CompilerInputPage5987
    /\ \A j \in 1..16 : CompilerInputByte[95792 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5988
    /\ \A j \in 1..16 : CompilerInputByte[95808 + j - 1] = <<32, 32, 108, 101, 116, 32, 112, 97, 114, 97, 109, 101, 116, 101, 114, 115>>[j] \* CompilerInputPage5989
    /\ \A j \in 1..16 : CompilerInputByte[95824 + j - 1] = <<32, 61, 32, 116, 114, 121, 32, 98, 105, 110, 100, 101, 114, 115, 46, 109>>[j] \* CompilerInputPage5990
    /\ \A j \in 1..16 : CompilerInputByte[95840 + j - 1] = <<97, 112, 40, 98, 105, 110, 100, 101, 114, 78, 97, 109, 101, 41, 46, 106>>[j] \* CompilerInputPage5991
    /\ \A j \in 1..16 : CompilerInputByte[95856 + j - 1] = <<111, 105, 110, 101, 100, 40, 115, 101, 112, 97, 114, 97, 116, 111, 114, 58>>[j] \* CompilerInputPage5992
    /\ \A j \in 1..16 : CompilerInputByte[95872 + j - 1] = <<32, 34, 44, 32, 34, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5993
    /\ \A j \in 1..16 : CompilerInputByte[95888 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 112, 97, 114, 116, 115>>[j] \* CompilerInputPage5994
    /\ \A j \in 1..16 : CompilerInputByte[95904 + j - 1] = <<46, 97, 112, 112, 101, 110, 100, 40, 34, 40, 76, 69, 84, 32, 92, 40>>[j] \* CompilerInputPage5995
    /\ \A j \in 1..16 : CompilerInputByte[95920 + j - 1] = <<115, 101, 113, 117, 101, 110, 99, 101, 41, 32, 61, 61, 32, 34, 41, 10>>[j] \* CompilerInputPage5996
    /\ \A j \in 1..16 : CompilerInputByte[95936 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage5997
    /\ \A j \in 1..16 : CompilerInputByte[95952 + j - 1] = <<32, 32, 32, 32, 115, 99, 104, 101, 100, 117, 108, 101, 40, 91, 46, 101>>[j] \* CompilerInputPage5998
    /\ \A j \in 1..16 : CompilerInputByte[95968 + j - 1] = <<120, 112, 114, 101, 115, 115, 105, 111, 110, 40, 101, 120, 112, 114, 101, 115>>[j] \* CompilerInputPage5999
    /\ \A j \in 1..16 : CompilerInputByte[95984 + j - 1] = <<115, 105, 111, 110, 46, 99, 104, 105, 108, 100, 114, 101, 110, 91, 50, 93>>[j] \* CompilerInputPage6000
    /\ \A j \in 1..16 : CompilerInputByte[96000 + j - 1] = <<41, 44, 32, 46, 116, 101, 120, 116, 40, 34, 32, 92, 40, 98, 97, 115>>[j] \* CompilerInputPage6001
    /\ \A j \in 1..16 : CompilerInputByte[96016 + j - 1] = <<101, 41, 32, 61, 61, 32, 34, 41, 44, 32, 46, 101, 120, 112, 114, 101>>[j] \* CompilerInputPage6002
    /\ \A j \in 1..16 : CompilerInputByte[96032 + j - 1] = <<115, 115, 105, 111, 110, 40, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110>>[j] \* CompilerInputPage6003
    /\ \A j \in 1..16 : CompilerInputByte[96048 + j - 1] = <<46, 99, 104, 105, 108, 100, 114, 101, 110, 91, 49, 93, 41, 44, 10, 32>>[j] \* CompilerInputPage6004
    /\ \A j \in 1..16 : CompilerInputByte[96064 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6005
    /\ \A j \in 1..16 : CompilerInputByte[96080 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 46, 116, 101, 120, 116, 40, 34, 32, 92>>[j] \* CompilerInputPage6006
    /\ \A j \in 1..16 : CompilerInputByte[96096 + j - 1] = <<40, 99, 111, 109, 98, 105, 110, 101, 41, 40, 92, 40, 112, 97, 114, 97>>[j] \* CompilerInputPage6007
    /\ \A j \in 1..16 : CompilerInputByte[96112 + j - 1] = <<109, 101, 116, 101, 114, 115, 41, 41, 32, 61, 61, 32, 34, 41, 44, 32>>[j] \* CompilerInputPage6008
    /\ \A j \in 1..16 : CompilerInputByte[96128 + j - 1] = <<46, 101, 120, 112, 114, 101, 115, 115, 105, 111, 110, 40, 101, 120, 112, 114>>[j] \* CompilerInputPage6009
    /\ \A j \in 1..16 : CompilerInputByte[96144 + j - 1] = <<101, 115, 115, 105, 111, 110, 46, 99, 104, 105, 108, 100, 114, 101, 110, 91>>[j] \* CompilerInputPage6010
    /\ \A j \in 1..16 : CompilerInputByte[96160 + j - 1] = <<48, 93, 41, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6011
    /\ \A j \in 1..16 : CompilerInputByte[96176 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 46, 116, 101>>[j] \* CompilerInputPage6012
    /\ \A j \in 1..16 : CompilerInputByte[96192 + j - 1] = <<120, 116, 40, 34, 32, 92, 40, 102, 111, 108, 100, 41, 91, 92, 40, 105>>[j] \* CompilerInputPage6013
    /\ \A j \in 1..16 : CompilerInputByte[96208 + j - 1] = <<110, 100, 101, 120, 41, 32, 92, 92, 105, 110, 32, 49, 46, 46, 40, 76>>[j] \* CompilerInputPage6014
    /\ \A j \in 1..16 : CompilerInputByte[96224 + j - 1] = <<101, 110, 40, 92, 40, 115, 101, 113, 117, 101, 110, 99, 101, 41, 41, 32>>[j] \* CompilerInputPage6015
    /\ \A j \in 1..16 : CompilerInputByte[96240 + j - 1] = <<43, 32, 49, 41, 93, 32, 61, 61, 32, 34, 10, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6016

LOCAL THEOREM ExactTemplatePage94 == TemplatePage94
    BY ONLY CompilerInputPageBlock94AtFileOffsets,PTL DEF TemplatePage94

LOCAL TemplatePage95 ==
    /\ \A j \in 1..16 : CompilerInputByte[96256 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6017
    /\ \A j \in 1..16 : CompilerInputByte[96272 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 43, 32, 34, 73, 70, 32, 92, 40, 105>>[j] \* CompilerInputPage6018
    /\ \A j \in 1..16 : CompilerInputByte[96288 + j - 1] = <<110, 100, 101, 120, 41, 32, 62, 32, 76, 101, 110, 40, 92, 40, 115, 101>>[j] \* CompilerInputPage6019
    /\ \A j \in 1..16 : CompilerInputByte[96304 + j - 1] = <<113, 117, 101, 110, 99, 101, 41, 41, 32, 84, 72, 69, 78, 32, 92, 40>>[j] \* CompilerInputPage6020
    /\ \A j \in 1..16 : CompilerInputByte[96320 + j - 1] = <<98, 97, 115, 101, 41, 32, 34, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6021
    /\ \A j \in 1..16 : CompilerInputByte[96336 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6022
    /\ \A j \in 1..16 : CompilerInputByte[96352 + j - 1] = <<32, 32, 32, 32, 43, 32, 34, 69, 76, 83, 69, 32, 92, 40, 99, 111>>[j] \* CompilerInputPage6023
    /\ \A j \in 1..16 : CompilerInputByte[96368 + j - 1] = <<109, 98, 105, 110, 101, 41, 40, 92, 40, 115, 101, 113, 117, 101, 110, 99>>[j] \* CompilerInputPage6024
    /\ \A j \in 1..16 : CompilerInputByte[96384 + j - 1] = <<101, 41, 91, 92, 40, 105, 110, 100, 101, 120, 41, 93, 44, 32, 92, 40>>[j] \* CompilerInputPage6025
    /\ \A j \in 1..16 : CompilerInputByte[96400 + j - 1] = <<102, 111, 108, 100, 41, 91, 92, 40, 105, 110, 100, 101, 120, 41, 32, 43>>[j] \* CompilerInputPage6026
    /\ \A j \in 1..16 : CompilerInputByte[96416 + j - 1] = <<32, 49, 93, 41, 32, 73, 78, 32, 92, 40, 102, 111, 108, 100, 41, 91>>[j] \* CompilerInputPage6027
    /\ \A j \in 1..16 : CompilerInputByte[96432 + j - 1] = <<49, 93, 41, 34, 41, 93, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CompilerInputPage6028

LOCAL THEOREM ExactTemplatePage95 == TemplatePage95
    BY ONLY CompilerInputPageBlock95AtFileOffsets,PTL DEF TemplatePage95

TemplateBytesMatch ==
    /\ TemplatePage93
    /\ TemplatePage94
    /\ TemplatePage95

THEOREM CheckedFoldTemplateBytes == TemplateBytesMatch
    BY ONLY ExactTemplatePage93,ExactTemplatePage94,ExactTemplatePage95 DEF TemplateBytesMatch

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

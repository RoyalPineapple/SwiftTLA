#!/bin/bash
# usage: cc.sh dir   (fresh per-file objects of SwiftTLA, SwiftTLAMacros, Declarations, StandardLibraries, SwiftTLATesting + old archive for deps)
export PATH=/opt/swift/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH
O=/home/user/rev/pr646/.build/out; I=$O/Intermediates.noindex/SwiftTLA.build/Debug-linux-x86_64
OBJS=""; for t in SwiftTLA SwiftTLAMacros SwiftTLADeclarations SwiftTLAStandardLibraries SwiftTLATesting; do OBJS="$OBJS $(ls $I/$t-t.build/Objects-normal/x86_64/*.o)"; done
cd "$1"
swiftc -swift-version 6 -package-name pr646 -parse-as-library $(cat /mnt/project-files/soundness/review-679/cases/chk/inc.txt) $(cat /mnt/project-files/soundness/review-679/cases/chk/plug.txt) *.swift $OBJS /home/user/rev/opw/lib/libAll.a -lTesting -l_TestingInterop -lstdc++ -o probe 2>&1 | grep -v "DecodingError\|Corrupted" | head -40

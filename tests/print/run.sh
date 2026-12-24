#!/usr/bin/env bash
# 인쇄 규약 시험(리눅스). swift, ippeveprinter(cups-ipp-utils), libcupsimage2-dev 가 있어야 한다.
set -euo pipefail
export PATH="$PATH:/usr/share/swift/usr/bin:/usr/sbin"
cd "$(dirname "$0")/../.."
T=$(mktemp -d); mkdir -p "$T/spool" "$T/out"
swiftc -swift-version 5 -O -o "$T/print-smoke" HWP4tvOS/Print/{IppMessage,RasterStream,PrintSettings,IppClient}.swift tests/print/main.swift
cc -o "$T/decode" tests/print/decode.c -lcupsimage -lcups
ippeveprinter -v -2 -k -r off -d "$T/spool" -p 8631 -n localhost -f image/urf,image/pwg-raster -s 120,120 "Virtual Printer" > "$T/printer.log" 2>&1 &
P=$!; trap 'kill $P 2>/dev/null || true' EXIT
for _ in $(seq 40); do (echo > /dev/tcp/localhost/8631) 2>/dev/null && break; sleep 0.25; done
"$T/print-smoke" ipp://localhost:8631/ipp/print "$T/out" | tee "$T/log" || { tail -40 "$T/printer.log"; exit 1; }
ls -l "$T/spool"
bad=0
while read -r _ name w h dpi sum _; do
  for f in "$T/out/$name.ras" $(find "$T/spool" -type f -name "*$name*"); do
    got=$("$T/decode" "$f") || bad=1
    if [ "$got" = "$w $h $dpi $sum" ]; then echo "ok   $(basename "$f") = $got"; else echo "FAIL $(basename "$f"): $got ≠ $w $h $dpi $sum"; bad=1; fi
  done
done < <(grep '^SUM ' "$T/log")
exit $bad

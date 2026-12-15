#!/bin/bash
# Sample only the selected Aftertone instance. No media metadata is collected.
set -euo pipefail
pid=${1:?Pass the Aftertone process ID}
seconds=${2:-30}
[[ "$pid" =~ ^[1-9][0-9]*$ && "$seconds" =~ ^[1-9][0-9]*$ ]] || exit 2
[[ "$(ps -p "$pid" -o comm=)" == */Aftertone.app/Contents/MacOS/NeedleReplica ]] || {
    echo "Expected an Aftertone process" >&2; exit 1;
}
samples=$(mktemp -d)
trap 'rm -rf "$samples"' EXIT
export LC_ALL=C
for ((i=0; i<seconds; i++)); do
    sleep 1
    ps -p "$pid" -o %cpu=,rss= >> "$samples/usage"
done
for column in 1 2; do
    awk -v column="$column" '{print $column}' "$samples/usage" | sort -n |
        awk -v column="$column" '{a[NR]=$1} END {
            divisor = column == 1 ? 1 : 1024
            median = (a[int((NR+1)/2)] + a[int((NR+2)/2)]) / 2
            printf "%s (%d samples) median %.2f peak %.2f\n", (column == 1 ? "CPU %" : "RSS MiB"), NR, median/divisor, a[NR]/divisor
        }'
done

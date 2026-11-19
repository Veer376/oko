#!/bin/sh
# usage: run.sh CLIPS_DIR COHORT [ROUNDS] [COLD_TRIALS]
# Each arm runs in its own process so memory and CPU are attributable: one warm
# pass over every clip per round (arm order alternates), then COLD_TRIALS
# fresh-process first presses per arm on the first clip, then scoring.
# ARMS overrides the arm list. Keep other heavy work off the Mac while it runs.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
clips=$1
cohort=$2
rounds=${3:-3}
trials=${4:-5}
arms=${ARMS:-"parakeet dictation-en-IN dictation-en-US speech-en-IN speech-en-US"}
swift build -c release --package-path "$here" >/dev/null
probe="$here/.build/release/stt-probe"
mkdir -p "$here/results"
warm="$here/results/$cohort-warm.jsonl"
cold="$here/results/$cohort-cold.jsonl"
: > "$warm"
: > "$cold"
reversed=$(printf '%s\n' $arms | tail -r | tr '\n' ' ')
round=1
while [ "$round" -le "$rounds" ]; do
    if [ $((round % 2)) -eq 1 ]; then order=$arms; else order=$reversed; fi
    for arm in $order; do
        echo "warm round $round: $arm" >&2
        "$probe" run --arm "$arm" --clips "$clips" --round "$round" >> "$warm"
    done
    round=$((round + 1))
done
first=$(ls "$clips"/*.wav | head -n 1)
trial=1
while [ "$trial" -le "$trials" ]; do
    for arm in $arms; do
        sleep 3 # let the previous process's helper or XPC service exit
        echo "cold trial $trial: $arm" >&2
        "$probe" cold --arm "$arm" --clip "$first" --round "$trial" >> "$cold"
    done
    trial=$((trial + 1))
done
python3 "$here/score.py" "$cohort" "$clips"

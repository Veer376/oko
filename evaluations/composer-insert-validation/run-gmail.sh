#!/bin/sh
# Run from a Terminal session that already passes the permission preflight.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$here/../.."
binary="$here/.build/composer-insert-validation"
case "${1:-}" in
    trial)
        [ "$#" -eq 5 ] || exit 64
        case "$2" in A|B|C1|C2|D) ;; *) exit 64;; esac
        case "$3" in O1|O1-empty|O2|O3) ;; *) exit 64;; esac
        case "$4" in T1|T2) ;; *) exit 64;; esac
        case "$5" in 1|2|3) ;; *) exit 64;; esac
        command=$(printf '{"command":"gmailTrial","method":"%s","operation":"%s","textCase":"%s","repetition":%s,"situation":"F"}' "$2" "$3" "$4" "$5")
        ;;
    reopen)
        [ "$#" -eq 2 ] || exit 64
        case "$2" in OKO-7F3A-*) ;; *) exit 64;; esac
        case "$2" in *[!A-F0-9OK-]*) exit 64;; esac
        command=$(printf '{"command":"gmailReopened","id":"%s","reopenedSameDraftFromDrafts":true}' "$2")
        ;;
    *) printf '%s\n' 'Usage: run-gmail.sh trial METHOD OPERATION TEXT_CASE REPETITION | reopen ATTEMPT_ID' >&2; exit 64;;
esac
# This is process stdin, not keyboard input to Gmail. A failed confirmation
# leaves the harness unarmed. The process exits after this one operation.
printf '%s\n' '{"command":"confirm","presentUserConfirmedSafeComposer":true,"gmail":true}' "$command" |
    "$binary" serve --bundle com.google.Chrome | tee -a "$here/gmail-terminal.jsonl"

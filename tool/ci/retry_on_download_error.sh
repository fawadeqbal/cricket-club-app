#!/usr/bin/env bash
# Runs a build command and runs it again, up to 3 tries 90 s apart, only
# when it failed on a download: Maven Central (or Google's Maven) refusing
# GitHub's runners with "429 Too Many Requests", a 5xx, or a dropped
# connection. Any other failure (a compile error, a failed check) stops at
# once with the command's own exit code.
#
# Usage: tool/ci/retry_on_download_error.sh flutter build apk --release ...
# RETRY_WAIT sets the seconds between tries (90 by default).
set -uo pipefail

log="${RUNNER_TEMP:-/tmp}/build-attempt.log"
wait="${RETRY_WAIT:-90}" # seconds between tries
network='status code (429|5[0-9][0-9])|Could not (GET|HEAD) |Could not resolve|Connection reset|Read timed out|Connect timed out|Remote host terminated'

for try in 1 2 3; do
  "$@" 2>&1 | tee "$log"
  code=${PIPESTATUS[0]}
  [ "$code" -eq 0 ] && exit 0
  if ! grep -qE "$network" "$log"; then
    exit "$code"
  fi
  if [ "$try" -eq 3 ]; then
    echo "::error::Downloads were still refused after 3 tries."
    exit "$code"
  fi
  echo "::warning::A download was refused (try $try of 3). Trying again in ${wait} s."
  sleep "$wait"
done

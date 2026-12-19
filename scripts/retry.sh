#!/bin/bash
set -Eeuo pipefail
for delay in 10 30; do
    if "$@"; then exit 0; fi
    echo "::warning::${1} ${2:-} failed. Retrying in ${delay}s." >&2
    sleep "$delay"
done
exec "$@"

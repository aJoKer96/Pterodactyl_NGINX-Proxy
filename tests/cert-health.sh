#!/bin/bash
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p run letsencrypt/config/{renewal,live/sample}
sed "s|/home/container|$tmp|g" "$root/docker/cert-health" > check
reject() { if bash check > /dev/null 2>&1; then echo 'Expected failure' >&2; exit 1; fi; }
date +%s > run/renew.started
bash check
echo 1 > run/renew.started
reject
date +%s > run/renew.ok
touch letsencrypt/config/renewal/sample.conf
reject
for days in 1 30; do
    openssl req -x509 -newkey rsa:2048 -nodes -days "$days" -subj /CN=example.invalid \
        -keyout "$tmp/key" -out letsencrypt/config/live/sample/fullchain.pem 2>/dev/null
    if (( days == 1 )); then reject; else bash check; fi
done
touch run/reload.pending
reject
rm run/reload.pending
touch run/renew.failed
reject
rm run/renew.failed
echo 1 > run/renew.ok
reject
echo 'Certificate health tests passed'

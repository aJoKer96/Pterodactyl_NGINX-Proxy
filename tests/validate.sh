#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
for file in docker/start.sh docker/proxyctl docker/cert-health tests/*.sh scripts/*.sh; do bash -n "$file"; done
python3 -m json.tool egg/egg-nginx-proxy.json >/dev/null
python3 -c 'import json;print(json.load(open("egg/egg-nginx-proxy.json"))["scripts"]["installation"]["script"])' | bash -n
bash tests/cert-health.sh
bash tests/renew.sh
python3 tests/maintenance.py

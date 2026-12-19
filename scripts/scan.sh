#!/bin/bash
# Export the tested image. The scanner never receives the Docker socket or GHCR credentials.
set -Eeuo pipefail
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
scanner=aquasec/trivy:0.77.0
bash scripts/retry.sh docker pull "$scanner"
docker save -o "$dir/image.tar" "$1"
mkdir "$dir/result"
bash scripts/retry.sh docker run --rm -v "$dir/image.tar:/scan/image.tar:ro" -v "$dir/result:/result" "$scanner" image \
    --input /scan/image.tar --scanners vuln --severity HIGH,CRITICAL \
    --exit-code 0 --format json --timeout 7m --output /result/report.json
python3 - "$dir/result/report.json" <<'PY'
import json, os, sys
with open(sys.argv[1]) as fp:
    report = json.load(fp)
rows = [v for r in report.get('Results') or [] for v in r.get('Vulnerabilities') or []]
if 'SchemaVersion' not in report:
    raise ValueError('Unrecognized scan output')
with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as summary:
    print('### Trivy · HIGH / CRITICAL', file=summary)
    print(f'{len(rows)} package findings. See scan log for details.', file=summary)
if rows:
    print(f'::warning::Trivy found {len(rows)} high/critical package findings. Review scan log.')
for item in rows:
    print('Finding:', item['Severity'], item['VulnerabilityID'], item['PkgName'],
          item['InstalledVersion'], 'fixed in', item.get('FixedVersion', 'unknown'))
PY

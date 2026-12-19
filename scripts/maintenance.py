"""Public read-only checks. Also usable on an independent host with Python 3."""
import datetime as dt
import json
import pathlib
import re
import sys
import time
import urllib.request

REPOS = ('aJoKer96/Pterodactyl-WebStack', 'aJoKer96/Pterodactyl_NGINX-Proxy')
UTC = dt.timezone.utc


def get_json(url):
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers={'User-Agent': 'jk-build-monitor/1.0'})
            with urllib.request.urlopen(req, timeout=15) as result:
                return json.load(result)
        except (OSError, ValueError):
            if attempt == 2:
                raise
            time.sleep(3 * (attempt + 1))


def check_build(repo):
    url = f'https://api.github.com/repos/{repo}/actions/workflows/build-image.yml/runs'
    runs = get_json(url + '?branch=main&event=schedule&status=success&per_page=1')['workflow_runs']
    if not runs:
        raise ValueError(f'{repo}: no successful scheduled run')
    stamp = dt.datetime.fromisoformat(runs[0]['updated_at'].replace('Z', '+00:00'))
    if dt.datetime.now(UTC) - stamp > dt.timedelta(hours=48):
        raise ValueError(f'{repo}: last successful scheduled run {stamp} is older than 48h')
    print(f'{repo}: last successful scheduled run {stamp}')


def check_pma():
    source = (pathlib.Path(__file__).resolve().parents[1] / 'Dockerfile').read_text()
    pin = re.search(r'^ARG PHPMYADMIN_VERSION=(\S+)$', source, re.M)
    if not pin:
        return
    version = get_json('https://www.phpmyadmin.net/home_page/version.json')['version']
    if not re.fullmatch(r'\d+(?:\.\d+){2,3}', version):
        raise ValueError('Unexpected stable version format')
    if version != pin[1]:
        raise ValueError(f'phpMyAdmin {pin[1]} pinned, upstream {version}. Review release and SHA256.')
    print('phpMyAdmin pin matches upstream', version)


if __name__ == '__main__':
    failed = False
    for func, args in [(check_build, (repo,)) for repo in REPOS] + [(check_pma, ())]:
        try:
            func(*args)
        except (OSError, ValueError, TypeError, KeyError) as error:
            print(f'::error::{func.__name__}: {error}', file=sys.stderr)
            failed = True
    sys.exit(int(failed))

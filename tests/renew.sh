#!/bin/bash
set -Eeuo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir run
sed -e "s|/home/container|$tmp|g" -e "s|/opt/nginx-proxy|$tmp|g" "$root/docker/proxyctl" > proxyctl
cat > certbot <<'STUB'
#!/bin/bash
case "$*" in
    *--dry-run*) exit 0 ;;
    *--deploy-hook*) [[ $* == *"touch $PWD/run/reload.pending"* ]] || exit 2 ;;
    *) exit 2 ;;
esac
if [[ -f renewed ]]; then touch run/reload.pending; fi
[[ ! -e certbot-error ]]
STUB
cat > nginx <<'STUB'
#!/bin/bash
[[ ! -f config-error ]] || exit 1
if [[ $* == *'-s reload' ]]; then touch reloaded; fi
STUB
chmod +x certbot nginx proxyctl
export PATH="$tmp:$PATH"
proxyctl renew-test
[[ ! -e run/renew.ok ]]
proxyctl renew
[[ -s run/renew.ok && ! -e reloaded ]]
touch renewed config-error
if proxyctl renew; then exit 1; fi
[[ -e run/reload.pending && -e run/renew.failed ]]
rm renewed config-error
proxyctl renew
[[ -e reloaded && ! -e run/reload.pending && ! -e run/renew.failed ]]
touch certbot-error
if proxyctl renew; then exit 1; fi
[[ -e run/renew.failed ]]
echo 'Renewal and deferred reload checks passed.'

#!/bin/bash
set -Eeuo pipefail
umask 027
cd /home/container
# The primary allocation is provided by Wings. The additional HTTPS allocation
# must match the administrator-controlled HTTPS_PORT egg variable.
export SERVER_PORT="${SERVER_PORT:-80}" HTTPS_PORT="${HTTPS_PORT:-443}"
for port in "$SERVER_PORT" "$HTTPS_PORT"; do
    if ! [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
        echo '[nginx-proxy] ERROR: HTTP and HTTPS ports must be integers from 1 to 65535'; exit 1
    fi
done
if [[ "$SERVER_PORT" == "$HTTPS_PORT" ]]; then
    echo '[nginx-proxy] ERROR: HTTP and HTTPS ports must be different'; exit 1
fi
export HTTPS_SUFFIX=":$HTTPS_PORT"
if [[ "$HTTPS_PORT" == 443 ]]; then export HTTPS_SUFFIX=''; fi
# No extra capabilities or host sysctl changes.
if [[ -r /proc/sys/net/ipv4/ip_unprivileged_port_start ]]; then
    read -r first_unprivileged < /proc/sys/net/ipv4/ip_unprivileged_port_start
    if (( first_unprivileged > SERVER_PORT || first_unprivileged > HTTPS_PORT )); then
        echo "[nginx-proxy] ERROR: unprivileged port floor is $first_unprivileged; requested $SERVER_PORT/$HTTPS_PORT. Check container configuration."
        exit 1
    fi
fi
mkdir -p config/sites-enabled config/examples run tmp/{client,proxy,fastcgi,uwsgi,scgi} acme-webroot letsencrypt/{config,work,logs}
chmod 0700 letsencrypt letsencrypt/{config,work,logs}
export TMPDIR=/home/container/tmp
for src in /opt/nginx-proxy/examples/*.example; do
    dst="config/examples/${src##*/}"
    [[ -e "$dst" ]] || cp "$src" "$dst"
done
# Regenerate on every startup. Empty legacy include files keep existing v0.1
# vhosts using our include-based template working, without trusting PROXY headers.
printf 'listen %s;\n' "$SERVER_PORT" > run/listen-http.conf
printf 'listen %s ssl;\n' "$HTTPS_PORT" > run/listen-https.conf
: > run/ingress.conf
: > run/guard.conf
cat > run/acme.conf <<'CONF'
location ^~ /.well-known/acme-challenge/ {
    root /home/container/acme-webroot;
    default_type text/plain;
    try_files $uri =404;
}
CONF
envsubst '${SERVER_PORT} ${HTTPS_PORT} ${HTTPS_SUFFIX}' < /opt/nginx-proxy/nginx.conf.template > run/nginx.conf
echo "[nginx-proxy] HTTP $SERVER_PORT / HTTPS $HTTPS_PORT (ensure both allocations match)"
if [[ "$SERVER_PORT" != 80 ]]; then
    echo '[nginx-proxy] NOTE: public ACME HTTP-01 still requires TCP port 80 to reach this listener.'
fi
proxyctl check
# HTTP can respond before the readiness delay ends. Publish the grace-period
# timestamp before opening the listeners, without replacing renew.ok.
started_tmp=$(mktemp run/renew.started.XXXXXXXX)
date +%s > "$started_tmp"
mv -fT "$started_tmp" run/renew.started
nginx -p /home/container/ -c /home/container/run/nginx.conf -g 'daemon off;' &
nginx_pid=$!
renew_pid=''; console_pid=''
shutdown() {
    trap '' TERM INT
    [[ -z "$renew_pid" ]] || kill "$renew_pid" 2>/dev/null || true
    [[ -z "$console_pid" ]] || kill "$console_pid" 2>/dev/null || true
    kill -QUIT "$nginx_pid" 2>/dev/null || true
    wait "$nginx_pid" 2>/dev/null || true
    exit "${1:-0}"
}
trap 'shutdown 0' TERM INT
sleep 1
kill -0 "$nginx_pid" || { wait "$nginx_pid"; exit 1; }
echo '[nginx-proxy] ready'
renew_loop() {
    sleep 60
    while :; do
        proxyctl renew || echo '[nginx-proxy] Renewal failed; inspect logs and retry.'
        proxyctl cert-health || echo "[nginx-proxy] Check certificate health above." >&2
        sleep 43200
    done
}
renew_loop & renew_pid=$!
console_loop() {
    local line cmd arg1 arg2 extra
    while IFS= read -r line; do
        read -r cmd arg1 arg2 extra <<< "$line"
        [[ -n "$cmd" ]] || continue
        case "$cmd" in
            help|check|reload|status|cert-list|cert-health|renew|renew-test)
                if [[ -z "$arg1" ]]; then proxyctl "$cmd" || true; else echo '[nginx-proxy] Unexpected arguments'; fi ;;
            cert)
                if [[ -n "$arg1" && -n "$arg2" && -z "$extra" ]]; then proxyctl cert "$arg1" "$arg2" || true; else echo 'Usage: cert DOMAIN EMAIL'; fi ;;
            *) echo '[nginx-proxy] Unknown command. Type help.' ;;
        esac
    done
}
exec 3<&0
console_loop <&3 & console_pid=$!
set +e
wait "$nginx_pid"
rc=$?
set -e
shutdown "$rc"

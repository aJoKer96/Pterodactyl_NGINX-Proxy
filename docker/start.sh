#!/bin/bash
set -Eeuo pipefail
umask 027
cd /home/container
export SERVER_PORT="${SERVER_PORT:-18080}" HTTPS_PORT="${HTTPS_PORT:-18443}"
[[ "$SERVER_PORT" == 18080 && "$HTTPS_PORT" == 18443 ]] || { echo '[nginx-proxy] ERROR: require allocations 18080 and 18443'; exit 1; }
mode=${PROXY_PROTOCOL:-1}
trusted=${TRUSTED_PROXY_IP:-172.18.0.1}
mkdir -p config/sites-enabled config/examples run tmp/{client,proxy,fastcgi,uwsgi,scgi} acme-webroot letsencrypt/{config,work,logs}
chmod 0700 letsencrypt letsencrypt/{config,work,logs}
for src in /opt/nginx-proxy/examples/*.example; do
    dst="config/examples/${src##*/}"
    [[ -e "$dst" ]] || cp "$src" "$dst"
done
if [[ "$mode" == 1 ]]; then
    python3 -c 'import ipaddress,sys; ipaddress.IPv4Address(sys.argv[1])' "$trusted"
    export PROXY_OPTION=proxy_protocol
    cat > run/ingress.conf <<CONF
set_real_ip_from $trusted;
real_ip_header proxy_protocol;
geo \$realip_remote_addr \$trusted_ingress { default 0; $trusted 1; }
CONF
    printf '%s\n' 'if ($trusted_ingress = 0) { return 403; }' > run/guard.conf
elif [[ "$mode" == 0 ]]; then
    export PROXY_OPTION=''
    : > run/ingress.conf; : > run/guard.conf
else
    echo '[nginx-proxy] ERROR: PROXY_PROTOCOL must be 0 or 1'; exit 1
fi
printf 'listen 18080 %s;\n' "$PROXY_OPTION" > run/listen-http.conf
printf 'listen 18443 ssl %s;\n' "$PROXY_OPTION" > run/listen-https.conf
cat > run/acme.conf <<'CONF'
location ^~ /.well-known/acme-challenge/ {
    root /home/container/acme-webroot;
    default_type text/plain;
    try_files $uri =404;
}
CONF
envsubst '${PROXY_OPTION}' < /opt/nginx-proxy/nginx.conf.template > run/nginx.conf
proxyctl check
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
            help|check|reload|status|cert-list|renew|renew-test)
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

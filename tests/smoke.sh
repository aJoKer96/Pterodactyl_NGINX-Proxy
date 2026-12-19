#!/bin/bash
set -Eeuo pipefail
image=${1:?image required}
http_bind=${2:-80}
https_bind=${3:-443}
net=nginx-proxy-smoke-$$
proxy=nginx-proxy-$$
backend=nginx-proxy-backend-$$
cleanup() {
    rc=$?
    if (( rc != 0 )); then docker logs "$proxy" 2>&1 || true; fi
    docker rm -f "$proxy" "$backend" >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true
    exit "$rc"
}
trap cleanup EXIT
docker network create "$net" >/dev/null
# Fixture returns the received request headers as JSON.
docker run -d --name "$backend" --network "$net" --entrypoint python3 "$image" -u -c '
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        body=json.dumps(dict(self.headers)).encode()
        self.send_response(200)
        self.send_header("Content-Type","application/json")
        self.send_header("Content-Length",str(len(body)))
        self.end_headers()
        self.wfile.write(body)
HTTPServer(("0.0.0.0",9000),Handler).serve_forever()' >/dev/null
# Use unprivileged user, no capabilities and a read-only root FS, like Wings.
# Host binds use ephemeral loopback ports; container uses selected ports.
docker run -dit --name "$proxy" --network "$net" --cap-drop ALL \
    --security-opt no-new-privileges --read-only \
    --sysctl net.ipv4.ip_unprivileged_port_start=0 \
    --tmpfs /home/container:rw,uid=1000,gid=1000,mode=0750 \
    --tmpfs /tmp:rw,mode=1777 \
    -e SERVER_PORT="$http_bind" -e HTTPS_PORT="$https_bind" -e PROXY_PROTOCOL=1 \
    -p "127.0.0.1::$http_bind" -p "127.0.0.1::$https_bind" "$image" >/dev/null
http_port=$(docker port "$proxy" "$http_bind/tcp" | cut -d: -f2)
https_port=$(docker port "$proxy" "$https_bind/tcp" | cut -d: -f2)
http="http://127.0.0.1:$http_port"
for i in $(seq 1 30); do
    if [[ $(curl -s -o /dev/null -w '%{http_code}' "$http/" || true) == 404 ]]; then break; fi
    sleep 1
done
[[ $(curl -s -o /dev/null -w '%{http_code}' "$http/") == 404 ]]
docker exec "$proxy" bash -c 'mkdir -p acme-webroot/.well-known/acme-challenge; echo smoke > acme-webroot/.well-known/acme-challenge/token'
[[ $(curl -fsS "$http/.well-known/acme-challenge/token") == smoke ]]
docker exec "$proxy" proxyctl cert-health
# Unknown TLS SNI must not serve a default certificate.
if curl -kfsS --noproxy '*' --resolve "unknown.invalid:$https_port:127.0.0.1" "https://unknown.invalid:$https_port/"; then
    echo 'Unexpected successful unknown-SNI request' >&2; exit 1
fi
# Local self-signed fixture only; no ACME network calls.
docker exec "$proxy" bash -c 'mkdir -p letsencrypt/config/live/example.com; openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=example.com -keyout letsencrypt/config/live/example.com/privkey.pem -out letsencrypt/config/live/example.com/fullchain.pem >/dev/null 2>&1'
if docker exec "$proxy" proxyctl cert-health; then echo "Missing expiry warning"; exit 1; fi
docker exec "$proxy" sed "s@172.18.0.1:15400@$backend:9000@" /opt/nginx-proxy/examples/site.conf.example | docker exec -i "$proxy" tee config/sites-enabled/smoke.conf >/dev/null
docker exec "$proxy" sed -i '/server_name example.com;/a\    include /home/container/run/guard.conf;' config/sites-enabled/smoke.conf
docker exec "$proxy" proxyctl reload
for i in $(seq 1 15); do
    if [[ $(curl -s -H 'Host: example.com' -o /dev/null -w '%{http_code}' "$http/") == 308 ]]; then break; fi
    sleep 1
done
[[ $(curl -s -H 'Host: example.com' -o /dev/null -w '%{http_code}' "$http/") == 308 ]]
suffix=""
if [[ "$https_bind" != 443 ]]; then suffix=":$https_bind"; fi
[[ $(curl -s -H 'Host: example.com' -o /dev/null -w '%{redirect_url}' "$http/") == "https://example.com$suffix/" ]]
[[ $(curl -fsS -H 'Host: example.com' "$http/.well-known/acme-challenge/token") == smoke ]]
# Spoofed forwarding headers must not pass through to upstream.
https="https://example.com:$https_port/"
response=$(curl -kfsS --noproxy '*' --resolve "example.com:$https_port:127.0.0.1" \
    -H 'X-Forwarded-For: 203.0.113.200' -H 'X-Real-IP: 203.0.113.200' \
    -H 'X-Forwarded-Proto: http' -H 'Forwarded: for=203.0.113.200' "$https")
python3 - "$response" "$https_bind" <<'PY'
import json,sys
h={k.lower():v for k,v in json.loads(sys.argv[1]).items()}
assert h['host']=='example.com'
assert h['x-forwarded-for']==h['x-real-ip']!='203.0.113.200'
assert h['x-forwarded-proto']=='https' and h['x-forwarded-port']==sys.argv[2]
assert 'forwarded' not in h
PY
# Bad config cannot be reloaded; old workers continue serving.
docker exec "$proxy" bash -c 'echo invalid_directive > config/sites-enabled/bad.conf'
if docker exec "$proxy" proxyctl reload; then echo 'Expected invalid config to fail' >&2; exit 1; fi
curl -kfsS --noproxy '*' --resolve "example.com:$https_port:127.0.0.1" "$https" >/dev/null
docker exec "$proxy" rm config/sites-enabled/bad.conf
docker exec "$proxy" proxyctl check
docker stop -t 20 "$proxy" >/dev/null
[[ $(docker inspect "$proxy" --format '{{.State.ExitCode}}') == 0 ]]
echo 'Smoke tests passed.'

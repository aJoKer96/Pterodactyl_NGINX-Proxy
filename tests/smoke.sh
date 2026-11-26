#!/bin/bash
set -Eeuo pipefail
image=${1:?image required}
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
gateway=$(docker network inspect "$net" --format '{{(index .IPAM.Config 0).Gateway}}')
docker run -d --name "$backend" --network "$net" --entrypoint python3 "$image" -m http.server 9000 --bind 0.0.0.0 >/dev/null
docker run -dit --name "$proxy" --network "$net" -e PROXY_PROTOCOL=1 -e TRUSTED_PROXY_IP="$gateway" -p 127.0.0.1::18080 -p 127.0.0.1::18443 "$image" >/dev/null
http_port=$(docker port "$proxy" 18080/tcp | cut -d: -f2)
https_port=$(docker port "$proxy" 18443/tcp | cut -d: -f2)
http="http://127.0.0.1:$http_port"
for i in $(seq 1 30); do
    if [[ $(curl --haproxy-protocol -s -o /dev/null -w '%{http_code}' "$http/" || true) == 404 ]]; then break; fi
    sleep 1
done
[[ $(curl --haproxy-protocol -s -o /dev/null -w '%{http_code}' "$http/") == 404 ]]
docker exec "$proxy" bash -c 'mkdir -p acme-webroot/.well-known/acme-challenge; echo smoke > acme-webroot/.well-known/acme-challenge/token'
[[ $(curl --haproxy-protocol -fsS "$http/.well-known/acme-challenge/token") == smoke ]]
# A sibling container is not a trusted ingress, even with a PROXY header.
proxy_ip=$(docker inspect "$proxy" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')
[[ $(docker exec "$backend" curl --haproxy-protocol -s -o /dev/null -w '%{http_code}' "http://$proxy_ip:18080/") == 403 ]]
# Local, self-signed fixture only; no ACME requests in CI.
docker exec "$proxy" bash -c 'mkdir -p letsencrypt/config/live/example.com; openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=example.com -keyout letsencrypt/config/live/example.com/privkey.pem -out letsencrypt/config/live/example.com/fullchain.pem >/dev/null 2>&1'
docker exec "$proxy" sed "s@172.18.0.1:15400@$backend:9000@" /opt/nginx-proxy/examples/site.conf.example | docker exec -i "$proxy" tee config/sites-enabled/smoke.conf >/dev/null
docker exec "$proxy" proxyctl reload
for i in $(seq 1 15); do
    if [[ $(curl --haproxy-protocol -s -H 'Host: example.com' -o /dev/null -w '%{http_code}' "$http/") == 308 ]]; then break; fi
    sleep 1
done
[[ $(curl --haproxy-protocol -s -H 'Host: example.com' -o /dev/null -w '%{http_code}' "$http/") == 308 ]]
curl --haproxy-protocol -kfsS --noproxy '*' --resolve "example.com:$https_port:127.0.0.1" "https://example.com:$https_port/" | grep -q 'Directory listing'
# Bad configuration cannot be reloaded; old worker keeps serving.
docker exec "$proxy" bash -c 'echo invalid_directive > config/sites-enabled/bad.conf'
if docker exec "$proxy" proxyctl reload; then echo 'Expected invalid config to fail' >&2; exit 1; fi
curl --haproxy-protocol -kfsS --noproxy '*' --resolve "example.com:$https_port:127.0.0.1" "https://example.com:$https_port/" >/dev/null
docker exec "$proxy" rm config/sites-enabled/bad.conf
docker exec "$proxy" proxyctl check
docker stop -t 20 "$proxy" >/dev/null
[[ $(docker inspect "$proxy" --format '{{.State.ExitCode}}') == 0 ]]
echo 'Smoke tests passed.'

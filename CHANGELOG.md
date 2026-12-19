# Changelog

## 0.2.2

- Certificate expiry and renewal health checks, Docker health status and deferred reload retries.
- Build retries, refreshed Actions, Dependabot, Trivy and independent scheduled build checks.
- Preserve 0.2.1 allocations, persistent data, VHost templates and rolling tag.

## 0.2.1 – Configurable listener ports
- HTTP follows the primary allocation (`SERVER_PORT`); HTTPS uses editable-by-admin `HTTPS_PORT` (default 443).
- Validate distinct ports 1–65535 and container unprivileged port floor.
- Generate all listeners from validated values; new VHost example uses dynamic HTTPS redirect and forwarded port.
- Test default and custom ports in Docker CI; HTTP-01 still requires external TCP 80.

## 0.2.0 – Direct HTTP/HTTPS
- Native Pterodactyl allocations: primary 80, additional 443; direct IPv4 ingress.
- Remove host HAProxy template and PROXY protocol configuration/variables.
- Keep empty generated legacy ingress/guard includes so old include-based vhosts continue to work.
- Check unprivileged container port floor; no added capabilities or host sysctl changes.
- Preserve persistent data, certificate commands and renewal scheduling.
- Update image workflow and direct HTTP/TLS smoke tests (including spoofed forwarding headers).
- Add migration guide and versioned VHost example; remove obsolete duplicate egg from repository manually.

## 0.1.0
- Initial NGINX + Certbot proxy with host TCP forwarder and high internal ports.

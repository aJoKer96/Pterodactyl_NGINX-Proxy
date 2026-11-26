# Pterodactyl_NGINX-Proxy v0.1.0

Ein dedizierter, administrativer Nginx-Reverse-Proxy für Pterodactyl 1.x. Debian 13 Slim, Nginx, Certbot, kein PHP/SQL. Architektur bewusst ohne privilegierten Container, Host-Networking, Docker-Socket oder Änderungen am Panel.

## Architektur

Pterodactyl Panel 1.15.2 verweigert Allocations <= 1024 ([Quellcode](https://github.com/pterodactyl/panel/blob/v1.15.2/app/Services/Allocations/AssignmentService.php)). Deshalb:

```
Internet :80/:443 -> HAProxy (Host, TCP + PROXY v2)
                   -> 172.18.0.1:18080/:18443 -> NGINX Proxy (Wings)
                   -> 172.18.0.1:15400 -> JK-Webstack (HTTP)
```

HAProxy leitet Bytes weiter; TLS, SNI, Routing, Zertifikate und HTTP-Header bleiben Nginx-Aufgabe. HAProxy ist eine kleine separate Host-Komponente, nicht über Pterodactyl verwaltet. Auf dem bisherigen Wings-Host wurden interne Allocations als Bindings an der Bridge-IP angezeigt. Die tatsächliche Bindung mit `docker ps` kontrollieren; nicht pauschal davon ausgehen, dass 127.0.0.1 auf jedem Wings-Host umgesetzt wird. Die Beispieladresse 172.18.0.1 ist an den tatsächlichen Host anzupassen. Kein direkter Zugriff aus dem Internet auf die Backend-Ports! Diese v0.1 ist IPv4-first; keine AAAA-Einträge ohne funktionierenden IPv6-Frontend-Pfad.

## 1. GitHub und Image

Neues Repository [`aJoKer96/Pterodactyl_NGINX-Proxy`](https://github.com/aJoKer96/Pterodactyl_NGINX-Proxy) anlegen, alle Dateien inkl. `.github` pushen. Der Workflow leitet den GHCR-Pfad aus dem vollständigen Repository-Namen in Kleinbuchstaben ab: `ghcr.io/ajoker96/pterodactyl_nginx-proxy:0.1.0`. Bei anderen Repository-Namen muss die Image-URL im Egg entsprechend angepasst werden. Workflow startet auf main, täglich (03:23 UTC) und manuell. `pull` und `no-cache` sind aktiviert; APT-Pakete werden aktualisiert. Die CI veröffentlicht erst nach Smoke-Tests. Tags `0.1.0` und `latest` sind rollierend, `build-<run-id>-<attempt>` identifiziert einen Build. Für streng unveränderliche Deployments den Digest verwenden. GHCR-Paket öffentlich machen oder Registry-Zugriff in Wings konfigurieren.

Für ein leeres GitHub-Repository:

```bash
git init
git add .
git commit -m "Initial release Pterodactyl NGINX Proxy v0.1.0"
git branch -M main
git remote add origin https://github.com/aJoKer96/Pterodactyl_NGINX-Proxy.git
git push -u origin main
```

## 2. Pterodactyl

- Egg `egg/egg-nginx-proxy.json` importieren (Admin > Nests).
- Node: zwei **interne** Allocations auf der Bridge-IP (in diesem Beispiel 172.18.0.1:18080 und 172.18.0.1:18443); die tatsächliche Docker-Bindung kontrollieren. Wenn stattdessen 127.0.0.1 verwendet wird, HAProxy-Ziel und Firewall-Regeln entsprechend der tatsächlichen Bindung anpassen. Keine öffentliche IP für diese Ports.
- Server: Primary 18080, Additional 18443, Start `/opt/nginx-proxy/start.sh`; Standardvariablen `HTTPS_PORT=18443`, `PROXY_PROTOCOL=1`, `TRUSTED_PROXY_IP=172.18.0.1` (tatsächliche Quell-IP des Host-Forwarders einsetzen). 512 MiB RAM, 1 GiB Disk, 100% CPU als Ausgangspunkt, nach Bedarf erhöhen. Nur vertrauenswürdiger Administrator als Owner; kein Kunde/anderer Serverbenutzer. Config- und Certbot-Dateien sind durch den Serverbesitzer lesbar!
- Starten; Konsole meldet `[nginx-proxy] ready`. Kein Zertifikat nötig für den ersten Start. Unbekannte HTTP-Hosts liefern 404 (außer ACME-Challenge), unbekannte TLS-SNI werden abgewiesen.
- `PROXY_PROTOCOL=0` ist nur ein temporärer interner Testmodus für direkten HTTP-Zugriff, kein Produktionsmodus mit dem mitgelieferten HAProxy.

## 3. Root-Host: TCP-Forwarder und Isolation

Vorher `ss -ltnp '( sport = :80 or sport = :443 )'` und `ip -4 addr show pterodactyl0` prüfen. Vorhandene Listener, insbesondere Wings, nicht blind stoppen. Falls Wings eigene Zertifikate nutzt, dessen bisherige Erneuerung unabhängig beibehalten; der Proxy darf nicht die Panel-/Wings-API unterbrechen.

HAProxy aus Debian installieren (`apt install haproxy`). `host/haproxy.cfg.example` lokal als Vorlage nutzen, Ziel-IP prüfen. Bei bestehender HAProxy-Installation die Frontends/Backends in die vorhandene Konfiguration integrieren, nicht überschreiben. Sonst vorhandene Konfiguration sichern und dedizierte Vorlage als `/etc/haproxy/haproxy.cfg` übernehmen. `haproxy -c -f /etc/haproxy/haproxy.cfg` muss erfolgreich sein. Dann `systemctl enable --now haproxy` bzw. `systemctl reload haproxy`. Falls bestehender Webserver Ports belegt, erst nach getestetem Migrationsplan umschalten.

**Sicherheitsvoraussetzung:** Der PROXY-Header ist nicht authentifiziert. Nginx akzeptiert ihn nur von `TRUSTED_PROXY_IP` und lehnt HTTP anderer Quelladressen ab; bei Docker-Hairpin/Userland-Proxy können andere Container jedoch ggf. als Gateway erscheinen. Die zwei Forwarder-Zielports müssen deshalb exklusiv für lokale Host-Prozesse erreichbar sein. Zusätzlich Backend-Ports 15400/15404 nicht öffentlich routen. Provider-Firewall und Host-Firewall prüfen; Docker-Publishing kann reguläre INPUT-Firewallregeln umgehen. Beispiel für Docker mit iptables-Backend, **nur nach Prüfung der bestehenden Regeln** (nicht automatisch anwenden):

```
iptables -I INPUT 1 ! -i lo -d 172.18.0.1 -p tcp -m multiport --dports 18080,18443 -j DROP
iptables -I DOCKER-USER 1 -p tcp -m conntrack --ctorigdst 172.18.0.1 --ctorigdstport 18080 -j DROP
iptables -I DOCKER-USER 1 -p tcp -m conntrack --ctorigdst 172.18.0.1 --ctorigdstport 18443 -j DROP
```

Bei nftables-Backend entsprechendes Regelwerk in eigener Chain mit geeigneter Priorität erstellen; die obigen Regeln sind nicht universell. Sie sind absichtlich nicht als automatisches Host-Skript enthalten. Aus einem anderen Pterodactyl-Container **beide** Host-Zielports testen (Verbindung muss scheitern), direkt an die Proxy-Container-IP muss HTTP mit PROXY-Header 403 liefern, vom HAProxy über Port 80 muss HTTP funktionieren. Echte Client-IP in Logs prüfen. Regeln persistent verwalten. Keine IP-basierte Authentifizierung allein auf Basis von Forwarded-Headern. HTTP/HTTPS 80/443 TCP in Provider-/Host-Firewall freigeben, keine UDP-Freigabe nötig.

## 4. Erste Domain und HTTPS

1. DNS-A-Record auf die öffentliche Root-IP setzen. HTTP/80 muss aus dem Internet den HAProxy und Nginx erreichen. Falls Cloudflare genutzt wird, für den Ersttest DNS-only und richtige TLS-Konfiguration prüfen.
2. In Pterodactyl-Konsole `cert example.com admin@example.com` eingeben. Nur echte eigene Domain und E-Mail benutzen, kein Wildcard. Certbot nutzt HTTP-01 webroot. Der Default-vHost beantwortet die Challenge auch vor Einrichtung des eigentlichen VHosts.
3. Nach erfolgreichem Certbot-Lauf `config/examples/site.conf.example` nach `config/sites-enabled/example.com.conf` kopieren. Alle `example.com` ersetzen und `proxy_pass` auf gewünschten internen Backend-Port einstellen (z. B. `http://172.18.0.1:15400`). Datei nur als `.conf` aktivieren, wenn Zertifikat vorhanden ist.
4. In Konsole `check`, dann `reload` ausführen. HTTPS und HTTP-Redirect von extern prüfen. Backend-Erreichbarkeit aus dem Proxy-Container separat prüfen (z. B. `docker exec <proxy-id> curl -I http://172.18.0.1:15400/`). Falls Docker-Hairpin zum Backend nicht funktioniert, Netzwerkregeln/Backend-Adresse gezielt prüfen statt Host-Networking einzuschalten.
5. `renew-test` prüft die Verlängerung über Let's-Encrypt-Staging. `renew` wird nach 60 Sekunden und dann alle 12 Stunden automatisch ausgeführt; nur fällige Zertifikate werden erneuert, danach wird Nginx bei erfolgreicher Erneuerung neu geladen. Verlängerung funktioniert nur bei laufendem Proxy und erreichbarer Challenge.

phpMyAdmin nicht ungeprüft öffentlich machen. Eine Domain pro VHost. DNS-01/Wildcards, HTTP/3 und TCP-/UDP-Proxy für Gameserver sind bewusst nicht Teil dieses MVP. Große Uploads/Timeouts anpassen. Reverse-Proxy-Header werden im Beispiel überschrieben (kein blindes Vertrauen auf Client-XFF); Anwendungen müssen den Proxy korrekt als vertrauenswürdig konfigurieren.

## 5. Konsolenkommandos

| Befehl | Funktion |
|---|---|
| `help` | Befehlsübersicht |
| `check` | nginx -t |
| `reload` | Konfiguration testen, dann Reload |
| `status` | Versionen / Prozess |
| `cert DOMAIN EMAIL` | Einzelzertifikat per HTTP-01 beziehen |
| `cert-list` | Zertifikate anzeigen |
| `renew` | Fällige Zertifikate erneuern |
| `renew-test` | Testverlängerung |

Alternativ auf dem Host `docker exec <proxy-id> proxyctl check` usw. Das Image verwendet bewusst einen festen Startup-Pfad, keine Auswertung beliebiger STARTUP-Shell-Befehle. Stop mit Pterodactyl ^C bzw. SIGTERM führt zu graceful Nginx-Shutdown.

## 6. Daten und Updates

`/home/container` bleibt durch Pterodactyl persistent. `config/sites-enabled/` enthält aktive VHosts; `config/examples/` enthält unverbindliche Beispiele; `letsencrypt/` enthält private Schlüssel, ACME-Account und Renewal-Konfiguration; `acme-webroot/` enthält Challenge-Dateien; `run/` und `tmp/` sind generiert. Private Schlüssel niemals zu Git pushen; Backups verschlüsselt, zugriffsbeschränkt und mit Symlinks sichern.

Nach erfolgreichem GitHub-Build: Pterodactyl-Backup/Sicherung bei sauber gestopptem Proxy, neu starten und Image-ID/Version prüfen. Falls Wings nicht aktualisiert: Image gezielt auf dem Host pullen, dann über Panel neu starten; Reinstall nur bei Bedarf. Installation legt lediglich fehlende Verzeichnisse an. Alte funktionierende Digest-Version für Rollback festhalten. Bei fehlerhafter VHost-Konfiguration startet das Image absichtlich nicht; über Dateimanager/SFTP korrigieren. Der Workflow führt HTTP-/TLS-/Proxy-/ACME-Webroot-/Reload-/Stop-Smoke-Tests aus, **kein** vollständiges Schwachstellenaudit oder reales Let's-Encrypt-Zertifikat in CI. HAProxy und Host-Firewall sind vor Produktivsetzung separat zu testen. Kein automatisches Deployment.

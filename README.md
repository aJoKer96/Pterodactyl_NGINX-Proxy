# Pterodactyl_NGINX-Proxy v0.2.2

Direkter NGINX-Reverse-Proxy für Pterodactyl/Wings: Debian 13 Slim, NGINX, Certbot, kein PHP/SQL. Entwickelt für das Panel 2.0.0-beta.3 mit Dynamic Allocations und Wings 1.13.5. Kein HAProxy, kein PROXY-Protokoll, kein Host-Networking, kein Docker-Socket und keine zusätzlichen Container-Capabilities.

## Architektur

```
Internet TCP 80/443
  -> öffentliche IPv4 der Wings-Node:80/443 (Docker-Portmapping)
  -> NGINX-Proxy-Container:80/443
  -> interne Backend-Allocation (z. B. 172.18.0.1:15400, Pterodactyl-WebStack)
```

`127.0.0.1` kann von Wings auf die Docker-Bridge-IP umgesetzt werden. Für den Proxy selbst daher die **öffentliche Node-IPv4** wählen; für Backends die tatsächliche interne Bindung prüfen. NGINX nimmt direkt HTTP/TLS an. Header werden im VHost-Beispiel aus der tatsächlichen TCP-Quelladresse des NGINX-Prozesses neu gesetzt, statt Client-Header zu vertrauen. Die Erhaltung der öffentlichen Client-IP hängt vom Netzwerkpfad/Docker-NAT ab und ist extern zu testen. IPv4-first: AAAA nur bei funktionierendem IPv6-Pfad setzen.

## Portkonfiguration

HTTP verwendet `SERVER_PORT` (Primary Allocation, empfohlen 80). HTTPS verwendet `HTTPS_PORT` (Egg-Variable, Standard 443), passend zur zusätzlichen Allocation auf derselben IP. Beide Ports können unabhängig zwischen 1 und 65535 gewählt werden, müssen aber verschieden sein. Beispiel: `18080, 18443` im Dynamic-Allocations-Feld und `HTTPS_PORT=18443` unter Startup. Wings liefert den Primary-Port automatisch, aber das Image kann zusätzliche Host-Mappings nicht zuverlässig ermitteln; die HTTPS-Variable wird nicht automatisch synchronisiert. `EXPOSE 80/tcp 443/tcp` sind nur Default-Metadaten, keine Einschränkung. Bei anderen Ports die externe Firewall entsprechend prüfen. Let's Encrypt HTTP-01 benötigt weiterhin extern TCP 80, auch wenn der HTTP-Listener intern einen anderen Port verwendet. Ohne Weiterleitung von öffentlichem Port 80 ist HTTP-01 bei abweichendem HTTP-Port nicht möglich.

## 1. Von 0.2.1 auf 0.2.2 wechseln

Das Image heißt `ghcr.io/ajoker96/pterodactyl_nginx-proxy:0.2.2`. Auch `0.2.1` und `latest` bleiben rollende Tags. Die Tags `0.1.0` und `0.2.0` werden nicht überschrieben. Vor dem Push den bisherigen Build-Tag oder Digest sichern und bei Bedarf für einen kontrollierten Wechsel fest auswählen. Der nächste Pull eines rollenden Tags kann die neue Version laden.

1. Vor dem Wechsel das Egg, die aktuellen Ports und das bisherige Image dokumentieren. Eine geprüfte Sicherung von `/home/container` inklusive `config/` und `letsencrypt/` mit allen Symlinks und privaten Schlüsseln erstellen. Diese Daten niemals ins Repository kopieren.
2. Nach erfolgreicher CI das neue Image auf der Wings-Node abrufen. Bei Bedarf `docker pull ghcr.io/ajoker96/pterodactyl_nginx-proxy:0.2.2` nutzen. Das bestehende 0.2.1-Egg funktioniert mit seinem rollenden Tag. Für den neuen Tag das vorhandene Egg mit `egg/egg-nginx-proxy.json` aktualisieren und die Image-Auswahl beim Server prüfen. Allocations und `HTTPS_PORT` beibehalten.
3. Über das Panel sauber neu starten. Kein Reinstall nötig. In der Konsole `status`, `check`, `cert-list` und `cert-health` prüfen. Alle vorhandenen VHosts und Zertifikate bleiben erhalten. Danach von außen HTTPS und HTTP-Redirect testen. Einmalig mit `renew-test` den ACME-Test gegen Staging durchführen.
4. Bei Problemen stoppen und den gesicherten Build bzw. Digest und das alte Egg wieder auswählen. Konfiguration bei Bedarf aus der Sicherung wiederherstellen. Der Tag `0.2.1` ist kein fixes Rollback-Ziel.

Die folgenden Abschnitte zur Portwahl und Migration betreffen vor allem Neuinstallationen und bestehende 0.1.x-Installationen.

## 2. Vorprüfung auf dem Wings-Host (Root-Server, nicht Panel-V-Server)

```bash
ss -ltnup '( sport = :80 or sport = :443 )'
docker ps --format 'table {{.Names}}\t{{.Ports}}\t{{.Image}}'
ip -4 addr show pterodactyl0
```

Bei belegten Ports zuerst Ursache prüfen (Wings, Webserver, Docker, ggf. alter HAProxy); keine Dienste pauschal beenden. Docker-Portmapping kann auch ohne `ss`-Listener aktiv sein. Provider-/Host-Firewall für öffentliche TCP 80/443 kontrollieren. Docker kann normale INPUT-Regeln umgehen; keine UDP-Freigabe nötig, auch wenn Wings beide Protokolle publiziert. Backend-Ports nicht öffentlich freigeben. Falls Wings selbst Port 443 belegt oder dessen Zertifikatsverlängerung auf Port 80 angewiesen ist, zuerst separate Lösung planen. Keine automatische Firewall-/Dienständerung.

Der Proxy bleibt UID/GID 1000. Wings entfernt normalerweise NET_BIND_SERVICE, Docker setzt meist `net.ipv4.ip_unprivileged_port_start=0` im Container. Das Startup prüft diesen Wert; wenn einer der konfigurierten Ports darunter liegt, wird mit Diagnose abgebrochen. Nicht den globalen Host-Sysctl ändern oder Container privilegieren. Falls nötig zuerst die tatsächliche Wings-Konfiguration untersuchen. `EXPOSE` ist nur Image-Metadatum; die beiden Allocations müssen im Panel gesetzt werden.

## 3. Bestehenden Proxy migrieren (empfohlen)

1. Proxy im Panel stoppen. Backup der persistenten Serverdateien erstellen; insbesondere `config/` und `letsencrypt/` inklusive Symlinks, privater Schlüssel und Renewal-Konfiguration. Export des alten Eggs, alte Allocation-Zuordnung, Image-Tag/Digest und Startup-Konfiguration für Rollback notieren. Keine Neuinstallation notwendig.
2. Das **bestehende** Egg unter Admin > Eggs aus `egg/egg-nginx-proxy.json` aktualisieren (Update from import), nicht duplizieren. Dadurch bleiben Egg-ID, bestehende Server-Zuordnungen und Dynamic-Allocations-Presets erhalten. Pterodactyl 2.0-beta.3 löscht beim Import-Update nicht mehr enthaltene Egg-Variablen; `PROXY_PROTOCOL` und `TRUSTED_PROXY_IP` sind absichtlich entfernt. `HTTPS_PORT` wird mit Standard 443 wieder eingeführt; bei Upgrade von v0.1.0 kann der alte Serverwert 18443 erhalten bleiben, deshalb explizit prüfen und setzen. Falls mehrere Server das Egg verwenden, alle in der Migration berücksichtigen.
3. Beim gestoppten Proxy unter Admin > Servers > Proxy > Build, in Dynamic Allocations die **öffentliche Node-IPv4** und `80, 443` eingeben. 80 wird Primary, 443 Additional. Speichern; alte nicht gewünschte Bindings werden freigegeben. Falls ein Egg-Preset existiert, auf `80, 443` umstellen, damit neue Server korrekt vorgeschlagen werden. Kein manueller Allocation-Pool nötig.
4. Unter Startup das Docker-Image explizit auf `ghcr.io/ajoker96/pterodactyl_nginx-proxy:0.2.2` setzen und Startup `/opt/nginx-proxy/start.sh` kontrollieren. `HTTPS_PORT` explizit passend zur zusätzlichen Allocation setzen (443 für die Standardkonfiguration). Das Egg-Update allein ändert das gespeicherte Image des bestehenden Servers nicht zuverlässig. Falls die neue Option nicht sofort sichtbar ist, Seite neu laden.
5. Sicherstellen, dass der neue Build in GHCR veröffentlicht ist. Auf dem Wings-Host bei Bedarf `docker pull ghcr.io/ajoker96/pterodactyl_nginx-proxy:0.2.2` ausführen. Dann über das Panel starten. Konsole muss `[nginx-proxy] ready` melden; danach `docker ps` auf beide öffentlichen Mappings kontrollieren. Das Image validiert beide Listener-Ports, kann aber das zusätzliche Host-Portmapping nicht selbst zuverlässig prüfen.
6. Vorhandene VHosts mit `run/listen-http.conf`, `run/listen-https.conf`, `run/guard.conf` funktionieren weiter: Startup erzeugt neue Listener und leere alte Kompatibilitäts-Includes. Bei abweichendem HTTPS-Port vorhandene VHosts mit festem HTTPS-Redirect oder `X-Forwarded-Port 443` auf die neue Vorlage (`$proxy_https_suffix`, `$server_port`) umstellen. Der Standard 80/443 ist davon nicht betroffen. Eigene VHosts mit fest codierten alten Listenern, `proxy_protocol`, `real_ip_header proxy_protocol` oder alten Trust-Regeln müssen manuell geprüft und auf direkte Listener umgestellt werden. Generierte `run/`-Dateien nicht manuell bearbeiten. Bestehende Beispiele werden nicht überschrieben; die neue Vorlage liegt unter `config/examples/site-v0.2.1.conf.example`.

Für einen neuen Proxy das Egg importieren und in der nativen Servererstellung öffentliche Node-IP und `80, 443` wählen. Nur vertrauenswürdiger Administrator als Owner (Zugriff auf Schlüssel und Configs). 512 MiB RAM, 1 GiB Disk, 100% CPU als Ausgangspunkt.

## 4. Erste Domain und HTTPS

Nach Start liefert ein unbekannter HTTP-Host 404, HTTPS mit unbekanntem SNI lehnt den TLS-Handshake ab. Das ist normal, solange noch kein VHost eingerichtet ist. Der HTTP-Default-VHost bedient bereits die ACME-Challenge.

1. DNS-A-Record einer eigenen Domain auf die öffentliche IPv4 der Wings-Node setzen. Öffentlicher TCP-Port 80 muss den HTTP-Listener erreichen (auch bei einem abweichenden internen HTTP-Port). Bei Cloudflare zum Ersttest gegebenenfalls DNS-only nutzen und keine unpassenden AAAA-Einträge setzen.
2. In Pterodactyl-Konsole `cert example.com admin@example.com` mit eigener Domain/E-Mail ausführen. Certbot nutzt HTTP-01 per Webroot. Keine Wildcards. Private Schlüssel und Zertifikate bleiben persistent.
3. `config/examples/site-v0.2.1.conf.example` nach `config/sites-enabled/example.com.conf` kopieren, alle `example.com` ersetzen, `proxy_pass` auf den tatsächlichen internen Backend-Port setzen, z. B. `http://172.18.0.1:15400`. Erst nach erfolgreicher Zertifikatserstellung aktivieren. Kein ungeprüftes öffentliches phpMyAdmin.
4. `check`, dann `reload` in der Konsole. HTTP-Redirect und HTTPS von einem externen Gerät testen. Backend-Verbindung separat aus dem Proxy-Container prüfen (`docker exec <proxy-id> curl -I http://172.18.0.1:15400/`). Docker-Hairpin-/Firewall-Probleme gezielt prüfen, kein Host-Networking einschalten. Wenn die Backend-Anwendung Forwarded-Header verwendet, nur diesem Proxy vertrauen und direkten externen Zugriff auf das Backend verhindern.
5. `renew-test` testet Verlängerung mit Let's Encrypt Staging. `renew` läuft automatisch 60 Sekunden nach Start und dann alle 12 Stunden. Fällige Zertifikate werden erneuert, der Deploy-Hook markiert einen notwendigen Reload. Nach dem Certbot-Lauf wird die Konfiguration geprüft und einmal neu geladen. Der Proxy muss dafür laufen und die HTTP-01-Challenge erreichbar sein.

## 5. Konsolenbefehle

| Befehl | Funktion |
|---|---|
| `help` | Übersicht |
| `status` | Versionen und Master-Prozess |
| `check` | NGINX-Konfiguration testen |
| `reload` | Testen und neu laden |
| `cert DOMAIN EMAIL` | Einzelzertifikat via HTTP-01 |
| `cert-health` | Lokale Restlaufzeiten, letzte Verlängerungsprüfung und ausstehende Reloads prüfen |
| `cert-list` | Zertifikate auflisten |
| `renew` | Fällige Zertifikate verlängern |
| `renew-test` | Verlängerung testen |

Alternativ `docker exec <proxy-id> proxyctl check` usw. Konfigurationsfehler verhindern bewusst den Start/Reload; im Dateimanager/SFTP korrigieren. Stop per SIGTERM / ^C. Kein DNS-01, HTTP/3, Game-TCP-/UDP-Proxy in diesem Release.

## 6. Zertifikatsüberwachung und Tests

`cert-health` braucht keinen Netzwerkzugriff. Geprüft werden Certbot-Zertifikate im persistenten `letsencrypt/config/live/`, fehlende Dateien zu vorhandenen Renewal-Konfigurationen und der Status der Verlängerungsprüfung. Ein leerer Zertifikatsbestand ist beim ersten Start zulässig. Selbst verwaltete Zertifikate außerhalb dieses Verzeichnisses und der extern ausgelieferte TLS-Stand sind separat zu prüfen.

Ein nicht lesbares Zertifikat, höchstens 14 Tage Restlaufzeit, ein fehlgeschlagenes `renew`, ein ausstehender Reload oder eine über 26 Stunden alte erfolgreiche Prüfung erzeugen einen Fehler. Ohne bisherige Erfolgsmeldung gilt eine Stunde Anlaufzeit. `renew-test` aktualisiert die Zeitmarke nicht. `renew` läuft unter einer Sperre und versucht einen zuvor fehlgeschlagenen Reload erneut. Bei Alarm Logs prüfen, fehlerhafte VHosts korrigieren, `check`, `renew` und `cert-health` ausführen.

Der Docker-Healthcheck läuft alle 30 Minuten. Nach zwei Fehlprüfungen meldet Docker `unhealthy`. Auf der Node liefert `docker inspect -f '{{.State.Health.Status}}' <ID>` den Zustand. Der Check versendet keine Nachrichten und startet den Proxy nicht selbst neu. Für aktive Meldungen den Status in die eigene Überwachung aufnehmen.

`bash tests/validate.sh` prüft Skripte und Egg, lokale Testzertifikate sowie die Verlängerungslogik mit simuliertem Certbot und NGINX. CI testet im Docker-Container 80/443 und 18080/18443 mit HTTP, TLS, ACME-Webroot, Redirect, Headern, kurzem Testzertifikat und ungültigem Reload. Wings-Netzwerk und echte Let's-Encrypt-Verlängerungen sind separat zu prüfen.

## Automatische Wartung

- Der Workflow `build-image.yml` baut bei Push auf `main`, täglich um 04:47 UTC und auf manuellen Aufruf. Pull Requests nach `main` führen Tests und Scan ohne Veröffentlichung aus. Nur Läufe auf `main` außerhalb eines Pull Requests veröffentlichen das geprüfte Image. Eindeutige Tags sind `build-<Run-ID>-<Versuch>`. Für einen festen Stand den Digest sichern. Wings wird nicht automatisch neu gestartet.
- APT, Buildx, Image-Build, Scanner-Downloads und Push erhalten Wiederholungsversuche. Fehlgeschlagene Container-Tests verhindern die Veröffentlichung. Trivy prüft das erzeugte Image als TAR ohne Docker-Socket. HIGH- und CRITICAL-Funde erscheinen als Warnung im Build und mit Paketdetails im Log. Sie blockieren keine neuen Debian-Patches. Ein technisch fehlgeschlagener Scan verhindert den Push. Den Trivy-Pin in `scripts/scan.sh` separat überprüfen.
- Dependabot prüft Actions und Dockerfile wöchentlich. Vorschläge vor dem Merge testen. Debian bleibt im Zweig 13.
- `maintenance.yml` prüft täglich um 16:41 UTC für **beide** öffentlichen Repos, ob innerhalb von 48 Stunden ein geplanter Build auf `main` erfolgreich war. Der separate Job schlägt bei Überfälligkeit oder Abfragefehlern fehl. Benachrichtigungen für fehlgeschlagene GitHub Actions im eigenen Konto prüfen. Bei deaktivierten Zeitplänen in beiden Repos bleibt auch die Gegenprüfung aus.
- Unabhängige Kontrolle auf einem anderen Rechner mit Python 3.9 oder neuer und Internetzugang per `python3 scripts/maintenance.py` aus dem Checkout. Exitcode 1 als Alarm in die eigene Überwachung einbinden. Beispiel für einen bereits überwachten Cron-Host, Pfad anpassen und Alarmzustellung testen.

```cron
17 19 * * * /usr/bin/python3 /opt/Pterodactyl_NGINX-Proxy/scripts/maintenance.py
```

GitHub kann [geplante Workflows nach 60 Tagen ohne Aktivität deaktivieren](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows). Bei Alarm die Actions-Seite prüfen und deaktivierte Workflows wieder einschalten. Ein manueller Lauf kann ein Image kurzfristig erneuern. Die Überfälligkeitsprüfung wartet bewusst auf einen erfolgreichen Zeitplanlauf.

# Fernzugriff

[English](REMOTE_ACCESS.md)

## Netzwerk und Server

- Apache und TVHeadend laufen im Beispiel auf demselben Linux-Host. `tv.example.com` und die Zertifikatspfade anpassen.
- **DNS und Firewall** – AAAA für IPv6, optional A für IPv4 oder CNAME auf einen DynDNS-Namen. TCP 8443 für Apache freigeben (alternativ 443, Portangaben entsprechend anpassen). Die TVHeadend-Ports 9981 und 9982 bleiben intern.
- **TLS** – Vertrauenswürdiges Zertifikat für den öffentlichen Hostnamen automatisch erneuern. [HTTP-01](https://letsencrypt.org/docs/challenge-types/) benötigt zusätzlich TCP 80.
- **TVHeadend-Konto** – Separates Konto mit Passwort und Digest anlegen. Zugriff auf die Apache-Quelladresse `127.0.0.2/32` begrenzen. Nur **Weboberfläche** und **Streaming → Basic** erlauben, auch in überlappenden Zugriffsregeln.
- **Streamingprofil** – HTTP-Profil für das Konto freigeben. Standard in Tunerfenster ist `h264-nvenc`. Das Profil setzt einen Server mit NVENC voraus. H.264/AAC-Bitrate an den Upload anpassen. MPEG-TS unterstützt lokales Timeshift, Matroska nur Live-TV.
- **Apache** – `ssl`, `headers`, `proxy`, `proxy_http` und `rewrite` aktivieren. `Listen 8443` setzen. Im [VirtualHost](#apache) die Platzhalter durch Profil-IDs ersetzen (`key` aus `/api/profile/list` für das Fernkonto). Bei einem Profil reicht dessen ID. Vor dem Neuladen `apachectl configtest` ausführen.

## Tunerfenster

1. Unter **Einstellungen → Server → Zugriff** die Option **Intern bevorzugen, extern ausweichen** wählen. Im Abschnitt **Interne Adresse** die Heimnetzadresse und die lokalen Zugangsdaten eintragen (Beispieladresse `http://tvheadend.home.arpa:9981`).
2. Unter **Externe Adresse** `https://tv.example.com:8443`, Fernkonto und Passwort eintragen. **Digest** und das freigegebene Profil wählen. Speichern.
3. Im Heimnetz einen Sender starten. Auf einen Mobilfunk-Hotspot wechseln und die externe Wiedergabe sowie den EPG prüfen. Zurück im Heimnetz muss derselbe Sender wieder über die interne Adresse laufen.

Ohne gültige Anmeldung muss der EPG-Zugriff scheitern. Ungültige Streamtickets sowie Admin- und Aufnahmepfade müssen gesperrt sein.

Bei rein externem Zugriff **Nur extern** wählen und den Abschnitt **Externe Adresse** ausfüllen.

## Adaptive Bitrate mit HLS (optional)

- Auf dem Linux-Host werden Python ab Version 3.8, FFmpeg mit `h264_nvenc` und ein NVIDIA-Treiber benötigt. Die GPU muss neben dem TVHeadend-Profil für die Automatik vier H.264-Encoder gleichzeitig betreiben können. Eine feste Stufe braucht einen Encoder. Für HD im TVHeadend-Videocodec die Höhe auf 0 (Eingangsauflösung) stellen und die Zielbitrate passend zur Quelle wählen.
- [gateway.py](../server/hls/gateway.py) und [apache-hls.conf](../server/hls/apache-hls.conf) nach `/usr/local/lib/tunerfenster-hls/` kopieren. Die [systemd-Unit](../server/hls/tunerfenster-hls.service) unter `/etc/systemd/system/` installieren. In `/etc/tunerfenster-hls.conf` die Zeile `TVH_PROFILE_ID=PROFIL_UUID` mit der UUID des freigegebenen NVENC-Profils eintragen.
- Im HTTPS-VirtualHost direkt nach `RewriteEngine On` die Direktiven `Define TVH_HLS_PROFILE PROFIL_UUID` und `Include /usr/local/lib/tunerfenster-hls/apache-hls.conf` ergänzen. Für beide Einstellungen dieselbe UUID verwenden.
- `systemctl daemon-reload` und `systemctl enable --now tunerfenster-hls` ausführen. Nach erfolgreichem `apachectl configtest` Apache neu laden. Port 18781 bleibt auf Loopback. Das Zugriffslog darf keine Query-Strings mit Streamtickets oder Sitzungsschlüsseln enthalten.
- In Tunerfenster unter **Externe Adresse → Streamingprofil** die Voreinstellung **Standard (h264-nvenc)** wählen. Unter **HLS-Bildqualität** wechselt **Automatisch** je nach Bandbreite zwischen 240p, 360p, 576p und der Quellauflösung. Eine feste Stufe bleibt auf der gewählten Höhe, höchstens auf der Eingangsauflösung. Das Gateway codiert H.264 mit 25 Bildern pro Sekunde. HLS überträgt die erste Tonspur in Stereo und unterstützt in Tunerfenster nur Live-TV. Ein ausdrücklich gewähltes TVHeadend-Profil nutzt weiterhin den direkten Stream.

Zur Kontrolle einen Sender von außerhalb des Heimnetzes starten. In der Streamstatistik zeigt **HLS-Segment** die Auflösung des zuletzt abgerufenen Segments. Im Apache-Zugriffslog stehen erfolgreiche Abrufe von `/hls/q0-*.ts`, `/hls/q1-*.ts`, `/hls/q2-*.ts` und `/hls/q3-*.ts` für die Stufen 240p, 360p, 576p und Quellauflösung. Sinkt der Durchsatz, sollte der Player eine kleinere Stufe abrufen. Erholt sich die Verbindung, sollte er wieder hochschalten.

## Apache

```apache
Define TVH_REMOTE_PROFILES "(?:PROFILE_ID_1|PROFILE_ID_2)"
<VirtualHost *:8443>
    ServerName tv.example.com
    SSLEngine on
    SSLCertificateFile /etc/letsencrypt/live/tv.example.com/fullchain.pem
    SSLCertificateKeyFile /etc/letsencrypt/live/tv.example.com/privkey.pem

    CustomLog /var/log/apache2/tvheadend-access.log "%a %t \"%m %U %H\" %>s %B"
    Header always set Cache-Control "private, no-store"
    ProxyRequests Off
    ProxyPreserveHost On
    ProxyAddHeaders Off
    ProxySourceAddress 127.0.0.2
    ProxyTimeout 45
    ProxyPassReverse / http://127.0.0.1:9981/
    RequestHeader unset Forwarded
    RequestHeader unset X-Forwarded-For
    RequestHeader unset X-Forwarded-Host
    RequestHeader set X-Forwarded-Proto https

    RewriteEngine On
    RewriteCond %{REQUEST_METHOD} !^(GET|HEAD)$
    RewriteRule ^ - [F,END]

    RewriteRule "^(/api/(?:channel/grid|channeltag/list|epg/events/(?:grid|load|alternative)|profile/list|serverinfo)|/imagecache/[0-9]+)$" "http://127.0.0.1:9981$1" [P,END]

    RewriteCond %{QUERY_STRING} "^profile=${TVH_REMOTE_PROFILES}$"
    RewriteRule "^(/play/ticket/stream/channel/[0-9a-f]{32})$" "http://127.0.0.1:9981$1" [P,END]

    RewriteCond %{QUERY_STRING} "^ticket=[A-Za-z0-9_-]+&profile=${TVH_REMOTE_PROFILES}&weight=1$"
    RewriteRule "^(/stream/channel/[0-9a-f]{32})$" "http://127.0.0.1:9981$1" [P,END]

    RewriteRule ^ - [F,END]
</VirtualHost>
Undefine TVH_REMOTE_PROFILES
```

[TVHeadend-Dokumentation zum Reverse Proxy](https://docs.tvheadend.org/documentation/https-access-via-reverse-proxy) ·
[Apache-Dokumentation zu mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html)

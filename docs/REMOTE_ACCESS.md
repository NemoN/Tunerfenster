# Remote access / Fernzugriff

[English](#english) · [Deutsch](#deutsch)

## English

Tunerfenster can play live TV and show the programme guide over HTTPS. This
example uses Apache on the same Linux host as TVHeadend. Replace
`tv.example.com` and the certificate paths with your own values.

### DNS and TVHeadend

1. Point a DNS name at the public address of your reverse proxy. Publish an
   AAAA record for IPv6 and an A record if you also support IPv4. A CNAME to a
   dynamic DNS name works too. Allow incoming TCP traffic to the Apache HTTPS
   port through your router. Use port 8443 as shown here, or 443 if available.
   Keep TVHeadend’s HTTP (9981) and HTSP (9982) ports private.
2. Obtain a trusted certificate for the public name and set up automatic
   renewal. If you use Let’s Encrypt with HTTP-01, its validation endpoint
   must be reachable on TCP port 80. [Let’s Encrypt challenge types](https://letsencrypt.org/docs/challenge-types/)
3. Create a dedicated TVHeadend account with **Web interface** and
   **Streaming → Basic** permissions. Leave administrator, DVR and HTSP
   permissions off. Set the allowed source to `127.0.0.2/32` to match
   Apache’s outgoing address in this example. Check that other access entries
   grant no additional permissions from that address. Choose Digest
   authentication in TVHeadend and Tunerfenster.
4. Allow the account to use one or more HTTP transcoding profiles. Choose
   H.264 and AAC at a bitrate your home upload can sustain. If your server
   supports NVIDIA encoding, you can name that profile `h264-nvenc`.
   Tunerfenster selects this name by default for remote access. Select another
   authorised profile in the app if you use a different name. The local
   timeshift timeline requires MPEG-TS. A Matroska profile plays live without
   the local timeshift timeline.

### Tunerfenster settings

1. Open **Settings → Server** and enter the normal internal TVHeadend address,
   for example `http://tvheadend.home.arpa:9981`.
2. Turn on **Add an external address**. Enter the HTTPS address, for example
   `https://tv.example.com:8443`, and the dedicated account’s username,
   password and streaming profile.
3. Save and try a channel in TV or EPG. When Tunerfenster cannot reach the
   internal address, it starts the same channel through the external address.
   It prefers the internal address again as soon as it becomes reachable.
   An authentication error is shown in the app.

To use only a public address, enter it as the server address and turn on
**Remote access**.

## Deutsch

Tunerfenster kann Live-TV und den Programmführer über HTTPS laden. In diesem
Beispiel laufen Apache und TVHeadend auf demselben Linux-Rechner. Ersetze
`tv.example.com` und die Zertifikatspfade durch deine eigenen Werte.

### DNS und TVHeadend

1. Lege einen DNS-Namen für die öffentliche Adresse deines Reverse Proxys an.
   Verwende einen AAAA-Eintrag für IPv6 und bei Bedarf einen A-Eintrag für
   IPv4. Ein CNAME auf einen DynDNS-Namen funktioniert ebenfalls. Gib am
   Router den HTTPS-Port von Apache für TCP frei. Das Beispiel nutzt 8443.
   Wenn 443 verfügbar ist, kannst du diesen Port nehmen. Die TVHeadend-Ports
   für HTTP (9981) und HTSP (9982) bleiben intern.
2. Richte ein vertrauenswürdiges Zertifikat für den öffentlichen Namen ein
   und lass es automatisch erneuern. Wenn du HTTP-01 von Let’s Encrypt nutzt,
   muss die Prüfstelle den HTTP-Endpunkt über TCP-Port 80 erreichen.
   [Let’s Encrypt zur Zertifikatsprüfung](https://letsencrypt.org/docs/challenge-types/)
3. Lege ein separates TVHeadend-Konto mit **Weboberfläche** und
   **Streaming → Basic** an. Lass Admin-, Aufnahme- und HTSP-Rechte aus.
   Beschränke das Konto auf `127.0.0.2/32`. Das ist im Beispiel die
   Quelladresse von Apache. Prüfe, dass andere Regeln für diese Adresse
   keine zusätzlichen Rechte vergeben. Wähle in TVHeadend und Tunerfenster
   **Digest**.
4. Erlaube dem Konto ein oder mehrere HTTP-Transcodingprofile. Wähle H.264
   und AAC mit einer Bitrate, die dein Upload schafft. Unterstützt der
   Server NVIDIA-Encoding, kannst du das Profil `h264-nvenc` nennen.
   Tunerfenster verwendet diesen Namen als Voreinstellung. Wenn dein
   Profil anders heißt, wähle es in der App aus. Für lokales Timeshift
   braucht Tunerfenster MPEG-TS. Mit Matroska läuft das Livebild ohne lokale
   Timeshift-Zeitleiste.

### Tunerfenster einstellen

1. Öffne **Einstellungen → Server** und trage die normale interne
   TVHeadend-Adresse ein, zum Beispiel `http://tvheadend.home.arpa:9981`.
2. Schalte **Externe Adresse hinterlegen** ein. Trage die HTTPS-Adresse ein,
   zum Beispiel `https://tv.example.com:8443`, sowie Benutzernamen,
   Passwort und Streamingprofil für das Fernkonto.
3. Speichere und starte einen Sender unter **TV** oder **EPG**. Wenn
   Tunerfenster die interne Adresse nicht erreicht, startet es denselben
   Sender über die externe Adresse. Sobald die interne Adresse erreichbar ist,
   hat sie wieder Vorrang. Einen Anmeldefehler zeigt die App an.

Für eine Verbindung mit nur einer öffentlichen Adresse trägst du diese als
Serveradresse ein und schaltest **Fernzugriff** ein.

## Apache example / Apache-Beispiel

Enable `ssl`, `headers`, `proxy`, `proxy_http` and `rewrite`. Set the
HTTPS port in Apache’s listen configuration. Replace `PROFILE_ID_1` and
`PROFILE_ID_2` with the profile IDs returned as `key` by TVHeadend’s
`/api/profile/list` endpoint when logged in as the remote account. For one
profile, remove the second alternative from the pattern. Check the
configuration with `apachectl configtest` before reloading Apache.

Aktiviere `ssl`, `headers`, `proxy`, `proxy_http` und `rewrite`. Trage
den HTTPS-Port in der Apache-Listen-Konfiguration ein. Ersetze
`PROFILE_ID_1` und `PROFILE_ID_2` durch die Profil-IDs, die
`/api/profile/list` für das Fernkonto als `key` zurückgibt. Bei nur einem
Profil streichst du die zweite Alternative aus dem Muster. Prüfe die
Konfiguration mit `apachectl configtest`, bevor du Apache neu lädst.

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

The proxy preserves the public host and sends `X-Forwarded-Proto: https` so
TVHeadend puts the public HTTPS address in its playback URLs. The access log
omits the query string, which contains the playback ticket. Test from another
network. Live TV and the guide should work with the remote account. Requests
with missing or incorrect credentials, invalid tickets, or for administrative
and recording paths should fail.

Apache reicht den öffentlichen Host und `X-Forwarded-Proto: https` weiter.
Dadurch verwendet TVHeadend die öffentliche HTTPS-Adresse in den
Wiedergabe-URLs. Das Zugriffsprotokoll lässt den Query-String mit dem
Wiedergabeticket weg. Teste aus einem anderen Netz. Live-TV und Programmführer
sollen mit dem Fernkonto funktionieren. Fehlende oder falsche Zugangsdaten,
ungültige Tickets und Aufrufe von Admin- oder Aufnahmepfaden müssen abgewiesen
werden.

[TVHeadend reverse proxy documentation](https://docs.tvheadend.org/documentation/https-access-via-reverse-proxy) ·
[Apache mod_proxy documentation](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html)

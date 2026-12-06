# Remote access

[Deutsch](REMOTE_ACCESS.de.md)

## Network and server

- The example runs Apache and TVHeadend on the same Linux host. Replace `tv.example.com` and the certificate paths.
- **DNS and firewall** – Publish an AAAA record for IPv6, optionally an A record for IPv4, or a CNAME to a dynamic DNS name. Allow TCP 8443 to Apache (or use 443 throughout). Keep TVHeadend ports 9981 and 9982 private.
- **TLS** – Use a trusted certificate for the public hostname and enable automatic renewal. [HTTP-01](https://letsencrypt.org/docs/challenge-types/) also requires TCP 80.
- **TVHeadend account** – Create a separate account with a password and Digest authentication. Restrict it to Apache’s source address, `127.0.0.2/32`. Grant only **Web interface** and **Streaming → Basic** across all matching access rules.
- **Streaming profile** – Allow the account to use an HTTP profile. Tunerfenster defaults to `h264-nvenc`, which requires NVENC on the server. Size the H.264/AAC bitrate for your upload bandwidth. MPEG-TS supports local timeshift. Matroska supports live playback only.
- **Apache** – Enable `ssl`, `headers`, `proxy`, `proxy_http` and `rewrite`. Set `Listen 8443`. In the [VirtualHost](#apache), replace the placeholders with profile IDs (the `key` values from `/api/profile/list` for the remote account). For a single profile, use its ID alone. Run `apachectl configtest` before reloading.

## Tunerfenster settings

1. Open **Settings → Server**. Enter the internal URL, e.g. `http://tvheadend.home.arpa:9981`.
2. Enable **Add an external address**. Enter `https://tv.example.com:8443` and the remote account’s credentials. Select **Digest** and the allowed profile. Save.
3. Play a channel on the home network. Switch to a mobile hotspot and check playback and the EPG. Reconnect to the home network and verify that the same channel switches back to the internal address.

Verify that EPG access requires valid credentials and that invalid stream tickets, admin paths and DVR paths are rejected.

For external-only access, enter the HTTPS URL as the server address and enable **Remote access**.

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

[TVHeadend reverse proxy documentation](https://docs.tvheadend.org/documentation/https-access-via-reverse-proxy) ·
[Apache mod_proxy documentation](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html)

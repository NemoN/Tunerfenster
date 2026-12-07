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

1. Under **Settings → Server → Access**, select **Prefer internal, fall back to external**. Under **Internal address**, enter the local credentials and LAN URL, e.g. `http://tvheadend.home.arpa:9981`.
2. Under **External address**, enter `https://tv.example.com:8443` and the remote account’s credentials. Select **Digest** and the allowed profile. Save.
3. Play a channel on the home network. Switch to a mobile hotspot and check playback and the EPG. Reconnect to the home network and verify that the same channel switches back to the internal address.

Verify that EPG access requires valid credentials and that invalid stream tickets, admin paths and DVR paths are rejected.

For external-only access, select **External only** and fill in **External address**.

## Adaptive bitrate with HLS (optional)

- The Linux host needs Python 3.8 or later, FFmpeg with `h264_nvenc` and an NVIDIA driver. The GPU must support four simultaneous H.264 encoders for automatic quality, or one for fixed quality, in addition to the TVHeadend profile. For HD, set the TVHeadend video codec height to 0 (input resolution) and allow enough bitrate for the source.
- Copy [gateway.py](../server/hls/gateway.py) and [apache-hls.conf](../server/hls/apache-hls.conf) to `/usr/local/lib/tunerfenster-hls/`. Install the [systemd unit](../server/hls/tunerfenster-hls.service) in `/etc/systemd/system/`. In `/etc/tunerfenster-hls.conf`, set `TVH_PROFILE_ID=PROFILE_UUID` to the UUID of the allowed NVENC profile.
- In the HTTPS VirtualHost, add `Define TVH_HLS_PROFILE PROFILE_UUID` and `Include /usr/local/lib/tunerfenster-hls/apache-hls.conf` immediately after `RewriteEngine On`. Use the same UUID in both configurations.
- Run `systemctl daemon-reload` and `systemctl enable --now tunerfenster-hls`. Reload Apache after `apachectl configtest` succeeds. Keep port 18781 on loopback. Omit query strings from access logs because they contain stream tickets or session keys.
- Under **External address → Streaming profile**, choose **Default (h264-nvenc)**. Under **HLS picture quality**, choose **Automatic** to switch between 240p, 360p, 576p and the source resolution as bandwidth allows. A fixed setting keeps that quality up to the input resolution. The gateway encodes H.264 at 25 fps. HLS carries the first audio track in stereo and supports live playback only in Tunerfenster. Selecting a TVHeadend profile explicitly uses the direct stream.

Start a channel from another network. In Tunerfenster’s stream statistics, **HLS segment** shows the resolution of the most recently requested segment. In the Apache access log, successful requests for `/hls/q0-*.ts`, `/hls/q1-*.ts`, `/hls/q2-*.ts` and `/hls/q3-*.ts` identify the 240p, 360p, 576p and source renditions respectively. On a slower connection, the player should request a lower rendition and switch back up when throughput recovers.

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

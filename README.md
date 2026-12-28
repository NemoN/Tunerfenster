# Tunerfenster

<a href="https://www.buymeacoffee.com/NemoN"><img src="https://img.shields.io/badge/Buy%20me%20a%20coffee-343a40?style=for-the-badge&logo=buymeacoffee&logoColor=FFDD00"></a> <a href="https://paypal.me/nemon317"><img src="https://img.shields.io/badge/PayPal-343a40?style=for-the-badge&logo=paypal&logoColor=009CDE"></a>

[English](README.md) · [Deutsch](README.de.md)

<img src="docs/icon.png" width="96" height="96" alt="Tunerfenster icon">

Tunerfenster is a native macOS app for TVHeadend. See which tuners are in use
in Mosaic, watch live TV, schedule recordings in the programme guide (EPG),
and play recordings from your server or Mac.

## Download

Requires macOS 14 or later. VLC is included.

Download the signed installer from the [latest release](https://github.com/NemoN/Tunerfenster/releases/latest).
Choose the `arm64` DMG for Apple Silicon or the `x86_64` DMG for Intel Macs.

[All releases and SHA-256 checksums](https://github.com/NemoN/Tunerfenster/releases)

1. Open the DMG and drag **Tunerfenster** into **Applications**.
2. Start the app and open **Tunerfenster → Settings → Server**.
3. Enter your TVHeadend URL, username and password, then click **Save**.

Updates keep your settings. The app starts muted.

For live TV and the programme guide away from home, add an external HTTPS
address to your server settings. Tunerfenster tries the internal address first
and switches automatically when connectivity changes. With the optional HLS gateway,
**Default (h264-nvenc)** adjusts live video to the available bandwidth, up to the source resolution. You can also choose a fixed HLS quality. See the
[remote access setup](docs/REMOTE_ACCESS.md) for TVHeadend and Apache.

On first launch, **Set up TVHeadend** helps you choose a server and sign in.
You can reopen the assistant under **Settings → Server**. **Test connection**
checks the channel list and guide. On your home network it also checks HTSP
sign-in and access to recording profiles. It does not start a recording.
Apply the details and click **Save** in settings.

## Screenshots

Tunerfenster 3.0.0 with fictional channels, programmes and recordings.

| View | Light mode | Dark mode |
| --- | --- | --- |
| Mosaic | [![Mosaic, light mode](docs/screenshots/3.0.0/mosaic-light.png)](docs/screenshots/3.0.0/mosaic-light.png) | [![Mosaic, dark mode](docs/screenshots/3.0.0/mosaic-dark.png)](docs/screenshots/3.0.0/mosaic-dark.png) |
| Live TV | [![Live TV, light mode](docs/screenshots/3.0.0/tv-light.png)](docs/screenshots/3.0.0/tv-light.png) | [![Live TV, dark mode](docs/screenshots/3.0.0/tv-dark.png)](docs/screenshots/3.0.0/tv-dark.png) |
| Programme guide | [![Programme guide, light mode](docs/screenshots/3.0.0/epg-light.png)](docs/screenshots/3.0.0/epg-light.png) | [![Programme guide, dark mode](docs/screenshots/3.0.0/epg-dark.png)](docs/screenshots/3.0.0/epg-dark.png) |
| Recordings | [![Recordings, light mode](docs/screenshots/3.0.0/recordings-light.png)](docs/screenshots/3.0.0/recordings-light.png) | [![Recordings, dark mode](docs/screenshots/3.0.0/recordings-dark.png)](docs/screenshots/3.0.0/recordings-dark.png) |

## Features

### Live TV

You can save multiple TVHeadend servers in Settings. Mosaic groups tuners by
server. The server menu at the top right selects the server for TV and EPG.
Recordings has its own filter and starts with **All servers**.

Press **⌘N** to open a separate TV window. If a TV window is playing a
channel, the new window starts on the same channel. Otherwise, choose one
from the list. You can also right-click a channel and choose **Open in New Window**.

In Mosaic, right-click a tile to move its video to a separate window. The
preview returns to the tile when you change channels in that window or close
it. Click the TV icon in the menu bar to bring an open window to the front.

Each additional window starts muted and has its own channel, volume and
timeshift controls. Press **M** to toggle sound. To hear several windows at
once, turn off **Play audio in only one window at a time** in
**Settings → General**. Each stream needs an available server connection.

TV mode plays only the selected tuner in the main window. The programme
details show what’s on now, how much time is left and what’s on next.
The channel logo comes from TVHeadend, including setups that use SRP picons.
A red dot in a mosaic tile or in the TV player controls marks an active
recording on that input.

The TV icon in the macOS menu bar shows active recordings, what's on each
channel and how many minutes are left. If you have several servers, the entries
are grouped by server. Click a channel to play it in the TV window, or
**Option-click** to open it in the mini player. **Recently watched** lists
the last six channels for each server and user. The same history appears in
the built-in and docked TV channel lists.

Open **Sort channels** to sort the whole list by **Channel number** or
**Channel name**. When you sort by number, channels without a number come
last. Tunerfenster remembers your choice for each server and user on this Mac.

**Frequently watched** puts up to six channels at the top of the list,
ranked by visits in the past 30 days. Each time you stay on a channel for
at least 15 minutes counts as one visit.

Turn on **Show only logos in the TV channel list** for larger logos. Hover
over a logo to see the picture quality (SD, HD, FHD or UHD). When the list
includes channel names, the quality appears on the logo. Tunerfenster shows
the quality only when TVHeadend reports the same quality level for all
services on that channel.

Follow mode shows channels already running on the server. Idle tuners and EPG
scans have their own labels. To choose a channel yourself, open the selector
for a tile. It opens at the current channel; double-click a row or click
**Switch channel** to tune it. **Follow all** clears the manual assignments.

The tile stays in place when TVHeadend picks another tuner. If the mapping is
unambiguous, the headers swap to show the actual tuners. A following tile does
not repeat a manual stream from the same input.

In TV mode, **Channel list** opens the same search as **Choose channel**.
You can find channels without logos here too. Double-click a result to tune in.

In TV mode, press pause to hold the picture and press it again to keep watching.
**Back 30 seconds** replays the last half minute. **Jump to live** takes you to
the current broadcast.

In the TV window or full screen, click **LIVE** or the time behind live to
see how far back you can rewind. If the buffer still holds the start of the
programme, you can choose **Jump to programme start**. With the Mac buffer,
you can also check disk usage and save the buffered programme. In the mini
player, the rewind button opens the timeline and buffer details.

In live TV, type a channel number such as **123**. The channel changes one
second after the last digit. Press **Return** to switch immediately or **Esc**
to cancel. This also works in full screen and in the mini player. Press **0**
on its own to switch straight back to the last channel you watched.
Tunerfenster remembers them for each server and user. In the guide, select an
upcoming programme and click **Remind me**. macOS notifies you five minutes
before it starts, or straight away if it starts sooner. **Watch now** opens
the channel in the TV window.

Under **Settings → Server → Streaming profile**, choose a profile for live TV,
mosaic and guide previews. **Automatic** uses HTSP in TV mode when available.
The timeline requires MPEG-TS for HTTP streams.

Turn on **Preload the next channel** under **Settings → General → Channel
switching** to switch channels faster in the main TV window. Once the current
channel is playing, Tunerfenster opens the next channel in the list in the
background. When you switch to it, the player uses that stream. Preloading is
off by default. It uses extra bandwidth and may need another tuner. Leaving
TV mode stops the extra stream.

The arrow keys stay in the selected channel group and wrap around at either
end. Each extra TV window has its own group. In the main window, preloading
follows the same group. With three or more tuners you can also preload the
previous channel if a compatible tuner is free. This can use two extra streams.

Open the calendar in programme details, in full screen or in a separate TV
window to browse the **channel schedule**. You can also right-click a channel
and choose **Show channel schedule** without interrupting playback. Pick a
start date to see seven days of start times, images and summaries, where
available. The button next to the channel name switches to compact rows
without images. Click a programme to set a reminder or schedule a recording.
When watching behind live TV, the highlight follows your playback position.

If video or audio output stalls during playback for about twelve seconds,
Tunerfenster tries to restore playback up to three times in three minutes.
Repeated HTSP failures can trigger a switch to HTTP if the profile allows it.
Starting a new stream can discard the timeshift buffer. VLC statistics show
the number of restarts and the last reason.

If TVHeadend reports a weak signal or no available tuner, the player shows
the reason. If all tuners are busy, you can turn off preloading to stop
the extra stream.

Under **Settings → General → Timeshift**, choose where Tunerfenster buffers live TV.

- **Off** plays the channel live and hides the timeshift bar.
- **Server only** uses TVHeadend’s HTSP buffer. With on-demand timeshift, the buffer starts when you first pause. If the server buffer is unavailable, the channel keeps playing live.
- **This Mac only** buffers the stream on your Mac.
- **Prefer server, fall back to Mac** is the default. Your Mac takes over if the server buffer is unavailable.

In **This Mac only** and **Prefer server, fall back to Mac** modes, you can choose how much time and disk space the Mac buffer can use. The defaults are 30 minutes and 512 MiB. When either limit is reached, your Mac discards the oldest data. New limits take effect the next time you tune in.

These settings apply to all servers. Changing channels or switching modes discards the previous buffer.

Move the pointer over the thin timeshift bar to see the time, how far behind
live you’d be and a preview frame if available. Drag the slider to a scene
and release it to jump there. Previews use the current stream without taking
up another tuner.

With a local buffer, Tunerfenster reads the frame from the buffered video.
With a server buffer, the app keeps a selection of frames from the incoming
HTSP stream in memory. If your Mac hasn’t received that part of the programme
or the frame is no longer available, you’ll still see both times.

Expand **Server buffer** to see the active server’s timeshift configuration. Your TVHeadend account needs admin access to read the duration, combined size and RAM limits.

Click **Open Mini Player** beside the full-screen button to keep the current
channel above your other windows. Drag the title bar to move the player or
drag an edge to resize it. The title bar also has a mute button and a
**Return to TV window** button. The channel keeps playing when you switch back.

The two sidebar buttons beside it open the channel sidebar on the left or right.
Click the same button again to close it. In the sidebar, you can filter by group
or favourites and click a channel to tune in. The channel number appears before
the name. In both the built-in and docked lists, press **⌘F** to search by name
or by the first digits of a channel number. To dock the sidebar outside the
window, enable **Dock the TV channel list outside the window** in **Settings → General**.
You can then also click the dots on the left and right edges of the window to
open or close the sidebar.

The info button shows programme and reception details beside the picture or
in a popover in narrow windows. Expand the reception panel for signal readings.
Click the tuner name for technical details or the bar chart on the video for
VLC’s stream statistics. Click the number of tuners in use in the status bar
to see their channels and frequencies. The footer totals the reported data
rates and continuity errors (CC).

In the TV programme guide, **Record** starts a recording on TVHeadend. Your
account needs recording permission and an active recording profile. The EPG
end time plus the profile's extra recording time determines when it stops.
The guide also shows existing recordings. The red button pulses while
recording; **Stop recording** ends it and keeps the file recorded so far.
The elapsed recording time appears next to the stop button as hours:minutes:seconds.

### Programme guide and recording schedule

The guide, recording options and auto timer editor show how much recording
space the server has left. Under **Planned**, you can see the value for each
selected server. Individual DVR profiles may use a different drive.

Open **EPG** and filter by channel, group, favourites or programme title.
**Now** jumps to the current time. **20:15** jumps to that evening on the selected
day. Select an upcoming programme to schedule a recording. If it is already
scheduled, choose **Cancel recording** to remove it from the schedule.
Programme images from TVHeadend appear in the guide, live TV and recording details.

When you switch to TV, Mosaic or Recordings and come back, the guide
restores the day, time range and selected programme. Tunerfenster remembers
your position on each server until you quit. After ten minutes or more in
the background, the app refreshes the guide and returns to **Now**. When
you change days, the same channel stays in view if it has listings that day.

Tunerfenster caches the listings it receives for today on this Mac.
You can scroll back after restarting the app even if TVHeadend has removed
earlier programmes. The next time the app loads a new day, it clears the
previous day’s cache.

Select a programme in the grid and press **Space** to preview it, or click the
eye icon in the programme details. Press **Esc** or **Space** to close the
preview. The button next to the zoom controls switches to compact rows so you
can see more channels at once. Programme subtitles still appear in the details.

**Already recorded** lists matching episodes from the same server, including
episodes you’ve downloaded. Click an episode to play it or pick up where you
left off. If the season and episode numbers or the episode title match a
recording, you’ll see a warning. You can still schedule the recording.

Open **Other airings** in the programme details to see when and on which channel
the same programme will air again. Click **Record** next to the airing you want.
These times come from TVHeadend’s programme guide.

When TVHeadend is recording the current programme, choose **Watch recording from the start** in the live TV or guide details. The same action appears for matching search results (⌘K). Choose **Watch live** or press Return on a channel or current programme in search to tune in live.

To open a search result in the mini-player, select a channel or a programme that’s on now, then click **Watch in mini-player** or press **⌥↩**.

Press **⌘K** to see how many channels, programmes and recordings match
your search. Click a category to narrow the results. A **+** beside the count
means you can load more results. Try **Tatort WDR** to find Tatort on WDR.
A channel name alone does not match every programme on that channel.

You can limit programmes to today, tomorrow or the next seven days.
Sort results by relevance, air time or title. Matching episodes show whether
they’re already recorded or scheduled.

Create an auto timer from the programme details to start with its title and
channel. If a rule matches, you can edit or delete it there, even before
TVHeadend schedules the recording. Choose a channel or channel group, weekdays
and a start-time window. You can find channels by name or number. Under
**Recording options**, choose the DVR profile, pre-roll, post-roll and which
episodes to record. You can also filter for repeats or premieres and include
episode titles and descriptions in the search. As you edit, the EPG preview shows matches for the
next 14 days using the time zone in **Settings → Server**.

In TV and recording playback, the waveform button selects an audio track and
the captions button selects subtitles. The app remembers each choice for that
channel or recording.

Choose your preferred audio language under **Settings → General → Audio tracks**.
If there’s no matching track, the player uses the default one. A track you
select manually takes priority. Choose **Use global setting** in the audio
menu to follow your language preference again.

Under **Settings → General → Subtitles**, choose a language to turn on matching subtitles automatically. If there is no matching track, subtitles stay off. Choosing a track or **Off** in the player overrides the setting for that channel or recording. Choose **Use global setting** in the subtitle menu to follow the language preference again.

On live channels with teletext, **TXT** opens page 100. Type a three-digit page
number or follow one of the colour buttons. The half-filled square shows or
hides the TV picture behind the text. **Esc** closes teletext and restores your
previous subtitle selection.

### Recordings

Under **Settings → Recordings → Recording notifications**, choose whether
to receive alerts when a recording starts, finishes or fails. Click an alert
to open the recording in your library. You can also get warnings about possible
conflicts in the next hour. Clicking a warning opens the recording schedule.
Keep the app running and connected to your recording server to receive alerts.

Under **Planned**, click the calendar beside the free disk space to see one
day or seven days. The forecast includes padding and checks the available
services for each channel. Recordings on the same transponder can share
a tuner. If two recordings clash, you can select another airing. Once
you confirm, Tunerfenster books the new airing and waits for the server
to confirm it before cancelling the original timer. The storage estimate
uses the bitrate of earlier recordings on the same channel, or your chosen
bitrate if there are no comparable recordings.

Under **Settings → Recordings**, set padding for all servers or override
it for one server. Choose a recording profile for each server and turn on
alerts for possible clashes in the next hour. During playback of an ongoing
recording, press **⌘L** to return to live TV. The time behind live uses
the reported recording start and playback position. You can also switch to
live TV automatically when playback ends.

Under **Planned**, select a recording to change its start or end time or cancel
it. If an auto timer scheduled it, you can open the rule from here. Under
**Auto timers**, select a rule to edit or delete it or open a recording it
has scheduled. **Failed** lists unsuccessful recordings.

The list shows completed and ongoing recordings from TVHeadend. Search by
title, channel or folder name. Under **Filter**, choose **Continue watching**
for recordings with a saved position. **On this Mac** shows available downloads
and can be combined with **Continue watching** or **Unwatched**. **Watched** shows recordings you have already seen.
Click a recording to read its programme
information. Double-click it, choose **Play recording** or press **⌘P** to play
from the saved position with audio. The player has pause, seeking and mute
controls. Selecting another recording stops playback and shows its information
without starting it. Switching to Recordings stops live streams in the main window
and keeps your channel assignments. Separate TV windows keep playing.

Drag the playhead to find a scene. A preview frame above it shows the scene and its time. Release the playhead to seek there. This also works in full screen.

Comskip commercial markers appear as orange sections on the timeline, in the
window and in full screen. You can turn on automatic skipping in Settings.
Each break is skipped once per playback; seeking back lets you watch it.
The recording file is unchanged.

To download a completed recording, use **Download recording** in its context
menu. Local copies appear in the recording list, including when the server is
offline. Use the context menu to play or delete a local copy. Files are stored
in `~/Movies/Tunerfenster`. Deleting a local copy moves it to the Trash.

TVHeadend reads Comskip `.txt` and EDL `.edl` files beside the recording. Tunerfenster
fetches these markers through HTSP using your existing credentials. HTSP normally
uses port 9982 on the TVHeadend server; change the host or port under
**Settings → Recordings → Commercial markers** if needed. Comskip must already be configured
on the server. Markers are checked when you select a recording. Missing markers
or an HTSP error do not prevent playback.

Drag the divider beside the player to change the list width. Drag the divider
above the programme information to give the text more space and make the video
smaller. The app saves both divider positions and the expanded folders.

#### Folders, titles and sorting

Switch between **Folders** and **Series** above the list. **Series** shows
groups with at least two recordings from the same server. If only one episode
matches a search, it still appears under its series. You can find standalone
recordings in **Folders**. Numbered episodes follow season and episode order.
Episodes without a number keep
their place by air date. When playback ends, you can start the next unwatched
episode. To play it automatically in Series view, turn on the option in
**Settings → Recordings**. You have five seconds to cancel.

Click the info button next to a series name to open the **Series overview**.
Choose a season or start the next unwatched episode. You can also see
scheduled recordings and airings in the next 14 days, record an episode
or edit its auto timer. **Series overview** is also available from a
scheduled recording.

When TVHeadend provides season and episode numbers, Tunerfenster flags
possible gaps up to the highest recorded episode in each season. An
unnumbered recording may account for a gap.

Server folders appear as expandable groups with recording counts and
subfolders. Recordings in the storage root or alone in a folder appear directly
in the list. Hover over a recording to see its path. **Refresh (⌘R)** picks up
recordings moved on the server. Use the sort menu beside the recording count
to order the list by name, date or duration.

#### Viewing status and deletion

An empty circle before the title means unwatched, a half-filled circle means
partly watched, and an eye means watched. Hover over the symbol to see the
resume time. A filled red dot after the title marks a recording still in
progress. A warning symbol there marks errors or an unavailable file; hover
for details. Use Play in the player or context menu to start playback.

Playback resumes from the saved position. **Play from beginning** in the player
or context menu starts over. If VLC cannot determine the file duration, the
player uses TVHeadend's approximate duration and marks it **≈**.

The app syncs progress with TVHeadend every ten seconds, when paused, after
seeking, when changing recordings or modes, and on quit. Failed updates stay
saved locally for that server and account and are retried. At 90% or playback
end, a completed recording is marked watched and its resume position is
cleared. Existing watched marks are kept.

The context menu has **Mark as watched** and **Mark as unwatched**. Both clear
the resume position and sync the chosen status with TVHeadend. If playback is
paused, that choice stays until you continue watching. Watched status and
resume points belong to the server entry, so other clients can read or change
them too.

To delete a completed recording, choose **Delete recording** from the **…** menu or the context menu. The
confirmation names the recording. Confirming permanently deletes its file and
entry from TVHeadend. Stop a running recording before deleting it.

### Reception history

Open **Settings → Reception** or **Mode → Reception history** to see signal
strength, signal-to-noise ratio, bitrate, continuity errors and tuner usage.
Choose a server, tuner and time range. **Export CSV** saves readings for all
tuners on that server within the selected period.

While running on your home network, Tunerfenster samples at most once every
30 seconds and keeps 30 days of readings on this Mac. After the first day,
it keeps one reading per tuner per half hour, giving priority to readings
with errors. Two consecutive readings of
0 Mbit/s on a busy tuner indicate a possible outage. Turn on notifications
under **Reception**.

Compare the signal-to-noise ratio of two tuners in the same chart. Open
**Server diagnostics** to see the TVHeadend version, clients, bitrates,
free space and errors by transponder. If the server omits its uptime, the
oldest active connection gives a lower bound. You can export the readings
as JSON without server addresses or usernames.

### Picture, sound and timeshift

Click the sliders in the player to adjust **Picture and sound** for all
channels or just the current one. Automatic deinterlacing leaves progressive
video unchanged. You can also select Off, Bob, Yadif or Yadif 2×. Stream
statistics show the video format, filter and time to first picture.
You can also adjust the aspect ratio, crop and audio delay. Turning on
subtitles disables cropping. Changes to hardware or software decoding
take effect the next time playback starts. The charts track video and
audio losses for this player. CPU and memory figures
cover the entire app. The long-term test collects up to 24 hours of readings
for CSV export. Switching channels or stopping playback ends the test.

Set the network buffer for new streams under **General**. Preloading pauses
when most tuners are busy. After a disconnect, Tunerfenster tries to resume
at the same position in the buffer. If the local buffer still contains the
start of the programme, click the save icon beside **Programme start** to
save the available portion as a TS file.

### Controls and preferences

Under **General**, choose your start view, accent colour, text size and logo
size. You can hide quality labels and reopen extra TV windows at launch with
their channels, groups, sizes and positions. Restored windows start muted.

In **Settings → General**, choose a **List style** for live TV, recordings,
series and search. **Automatic** uses smaller rows in short windows and
narrow lists. **Compact** hides programme images in lists. **Detailed**
shows images when available. Choose **Card** or **Full width** for the
**Title picture**.

- **⌥⌘A** fits the window to the video. **⌥⌘I** toggles programme details.
- **⌘↑ / ⌘↓** change channels. **⌘← / ⌘→** skip ten seconds.
- **⌥⌘M** toggles mute. **⌘.** stops playback.
- **⌘+ / ⌘−** zoom the main window. **⌘0** resets it to 100%.

Enlarging a live tile turns on its audio; returning to Mosaic mutes it. You
can mute it manually or press **M**. If every stream in Mosaic is muted,
**M** unmutes the first active one.

- **⌘1** opens Mosaic, **⌘2** TV, **⌘3** EPG and **⌘4** Recordings.
- **↑ / ↓** switch to the previous or next channel in the player. Reverse
  the keys under **Settings → General → Channel switching**. The on-screen
  buttons and list navigation stay the same.
- **⌥⌘P** switches between the main TV window and the mini player.
- **⌘L** returns to live TV while watching with timeshift.
- **⌘P**: start the selected recording, or pause/resume during playback.
- Press **Space** to pause or resume a recording or live TV with timeshift
  active. Press **←** or **→** to jump back or forward ten seconds, even
  while paused.
- When watching a recording or using live timeshift, you can use the media
  controls on your Mac or headphones while you work in another app.
  **Play/Pause** pauses or resumes playback. **Previous** and **Next** skip
  back or forward ten seconds.
- **M**: mute or unmute.
- Double-click the video to enter or leave full screen. **Esc** or **⌃⌘F**
  also leaves full screen. In the enlarged live view, a second **Esc** returns
  to Mosaic.

Move the mouse in full screen to show the controls. The left side shows
what’s playing. Audio, subtitles and picture settings are on the right.
For recordings and live TV with timeshift enabled, drag the playhead on the
thin timeline above the controls to seek. The controls hide after three
seconds of inactivity and stay visible while you drag.

The app saves manual channels, viewing mode and the selected TV tuner for each
server and account, including across temporary outages. Choose English,
German, French, Dutch, Spanish or Italian for menus, settings and status
messages. Choose **Follow system**, **Light** or **Dark** from the **…** menu
at the top right.

Under **General → Manage channels**, create favourites groups, drag channels
into place or hide them. The duplicates filter compares names without quality
labels. You can enter numbers such as 12.1 and 12.2 directly. Under **General**,
save mosaics with channel assignments and column counts or customise keyboard
shortcuts. Right-click any extra TV window to turn it into a mini-player.

Under **macOS and sync**, enable Spotlight search and pick a channel for the
**Now and next** widget. The app refreshes the widget schedule while running.
Shortcuts offers actions for watching a channel, searching and opening the
guide. To sync preferences, create a file in iCloud Drive on one Mac and
select it on the other. Set up your servers on each Mac. Use the same
server address and username on both Macs to match local groups, mosaics
and channel preferences. The file excludes addresses and sign-in details.
If both Macs have changes, export your local copy before selecting the
shared file again.

The title bar shows the installed version. Set the status refresh interval
from 1 to 60 seconds under **Settings → Reception** or **… → Refresh interval**. The app
saves it automatically. Playback uses VLCKit 3.7.4 / libVLC 3.0.24, with separate
builds for Apple Silicon and Intel.

## Software updates

While running, Tunerfenster checks GitHub once a day for a newer stable release.
When an update is available, **View update** shows the download for your Mac.
Apple Silicon is detected even when the Intel app runs under Rosetta.

Use **Tunerfenster → Check for Updates…** to check manually. You can turn off
automatic checks in Settings or the Software Updates window.

For releases with a signed update feed, **Install update…** opens the installer.
Sparkle downloads and verifies the update, then replaces and restarts the app
when you confirm. Your settings are kept.

The installed version line shows the architecture of the running app. If an
Intel build runs under Rosetta, the window explains that the update will install
the native Apple Silicon build. Update checks send no TVHeadend address,
credentials or tuner information to GitHub.

## How it works

Tunerfenster reads TVHeadend's status, service, channel and EPG APIs and opens
HTTP streams with low priority and short-lived playback tickets. In Follow
mode, a stream stops when the external viewer leaves the channel. TV mode
stops the other streams in the main window. When you change a recording or an auto timer,
Tunerfenster saves the change on the server that owns it.

TVHeadend chooses the physical tuner. A manual channel selection sets the
service for a tile; the HTTP API cannot reserve a specific hardware input for
that stream.

LOW/HIGH is calculated from the reported frequency. The threshold defaults to
11700 MHz and can be changed in Settings. It does not measure the DiSEqC or
22 kHz switching state.

## Server access and privacy

For an internal connection, your TVHeadend account needs streaming permission and access to the status and
catalog APIs. Depending on the server setup, service streams may also need
**Advanced streaming** permission and status queries may need administrator
access. Tunerfenster supports Digest, Basic and connections without
authentication.

Remote access uses a separate account with live streaming and programme guide
permissions. See the [remote access setup](docs/REMOTE_ACCESS.md).

Recording also needs TVHeadend's **Video Recorder → Basic** permission.
TVHeadend stores the recordings and keeps recording if you change channels or
quit Tunerfenster.

Passwords are stored in macOS Keychain. Saved channel and viewing preferences
contain service IDs and tuner names, with no passwords or playback tickets.
Enter your connection details in the app; an MCP server is not required.

In **Settings → Server**, choose **Find on LAN** to see TVHeadend servers advertised over Bonjour. Select a server to use its address. **Test connection** checks whether the account can read the channel list. You can test the internal and external addresses separately before saving.

## Build from source

Build with Xcode or Command Line Tools that include the macOS 26 SDK or later.
Version 3.5.0 was built with Xcode 27.3.
The DMG scripts require the macOS 27 `diskutil image` commands.

```bash
git clone https://github.com/NemoN/Tunerfenster.git
cd Tunerfenster
chmod +x ./*.sh scripts/*.sh
./build-app.sh --no-bootstrap
open dist/Tunerfenster.app
```

The build downloads the pinned official VideoLAN framework, checks its SHA-256
checksum and bundles the code for the selected CPU architecture. Build outputs
and the download cache are ignored by Git.

Local builds use ad-hoc signing unless you pin a certificate. Using the same
certificate keeps Keychain access across rebuilds; see the
[local signing setup](docs/BUILDING.md#local-build).

[Building, testing and notarized releases](docs/BUILDING.md) covers architecture
selection, Developer ID signing and the commands to reproduce a release.

## Third-party software

No license has been chosen for Tunerfenster's source code. Third-party
components retain their own licenses.

VLCKit / libVLC is provided by VideoLAN and its contributors under LGPL 2.1 or
later. The app includes the license, source references and instructions for
replacing the framework. See [third-party notices](Resources/ThirdPartyNotices.txt).
Tunerfenster loads the framework dynamically, so a compatible modified build
can replace it for local use.

Sparkle handles in-app updates. Its license and bundled third-party notices
are included in Sparkle-LICENSE.txt in the app.

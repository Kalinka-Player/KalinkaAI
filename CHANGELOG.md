# Changelog

Curated, user-facing notes per release. Add a `## <version>` section (matching
the `pubspec.yaml` semver, no build suffix) before tagging — the release
pipeline pulls the matching section into the GitHub Release body.

Do not hard-wrap the notes: GitHub renders a newline inside a release body as
a line break, so a wrapped sentence arrives broken. One line per bullet or
paragraph, however long; blank lines separate paragraphs.

To put something in front of users once they have the release, add one `> [!IMPORTANT]` callout to its section: the app shows it as a banner on Home. A link at its end is where the banner leads. See KalinkaPlayer's RELEASING.md, "Announce something in the app".

## 0.35.0

Each output has its own audio conversion, network shares are listed beside your drives, long lists open anywhere at once, and AcoustID connects in two taps. Works with server 5.19.0 or later. Audio conversion, shares, AcoustID, release notes and the letter index need server 5.28.0.

### Added
- Audio conversion, under Audio output, sets how the server converts tracks for each output: Automatic, Enabled or Disabled, with the format, sample rate and how DSD becomes PCM. A step of the signal path opens the setting behind it.
- Drives & shares lists the SMB and NFS shares on your network beside your drives. Open one as a guest or with an account, add a folder of it to My Library, and eject it when you are done.
- AcoustID connects from My Library's settings with a button. The page shows the link and code to approve, and says when the account is connected.
- Release notes are under Settings, General, Software updates, readable without internet access. A release that needs something from you says so on Home.
- Signal path and stream details have a Copy button in Now Playing.
- Help & Support can prepare a bug report with details of what was playing. You review it before it opens on GitHub.
- The built-in display shows the next track and albums from your library on standby.
- A plugin that needs attention is marked in the Settings list and on the Home gear.

### Changed
- Now Playing, the queue and the mini player show the format the output is sent, with a mark when the server converted it. The signal path tells what the audio is from what was done to it.
- The signal path of a browser shows the rate and bit depth it decodes and any resampling it does.
- Long lists and folders keep their full length from the start and load only around where you are. Every letter of the index works at once.
- The browser player reads about 30 seconds ahead, plays converted tracks without a gap, and leaves DSD to the server, which needs server 5.28.0.
- Updates are announced by a dot on the Home gear, and app downloads are in General beside the streamer's updates. Every part of an update is named.
- Artists without albums show how many tracks they have.
- Covers are decoded at the size they are shown, so large ones no longer push each other out of memory.

### Fixed
- Seeking keeps the signal path steady while the next part of the track loads.
- When the server skips tracks it cannot play, the app shows the reason once, and for DSD says which setting to change.
- Progress on a plugin's settings page, such as the MusicBrainz download, updates while the page is open.
- Copying a report works in the browser on a streamer's own address.
- Library scans no longer show a stage as finished while more work can still arrive.

## 0.34.1

This patch fixes text on the streamer's built-in display. It works with server 5.19.0 or later.

### Fixed
- Chinese characters, Japanese kanji and kana, and Korean Hangul now appear correctly in track titles, artist and album names, library lists and file paths. Previously, the display showed empty boxes in their place.

## 0.34.0

A streamer can be set up with a fixed IP address, tracks, albums and playlists get a menu that also says where a file is, and an unplugged DAC shows as disconnected. Works with server 5.19.0 or later. File locations need server 5.27.0, the disconnected output needs server 5.27.0 with renderer 0.23.0, and a fixed address during setup needs supervisor 0.12.0.

### Added
- Setup can give the streamer a fixed IP address, for a network without DHCP. Bluetooth setup, the Wi-Fi form on the setup hotspot and the Network step of first-run setup all offer Automatic, still the default, or Fixed address. The Network step lists each connection that is up, Ethernet and Wi-Fi apart, and a join that fails keeps what was typed, so the address can be corrected (supervisor 0.12.0).
- A ⋮ menu ends every track, album, playlist and collection row, and sits beside an album's or playlist's name on a grid card: Play now, Play next and Add to queue; Go to album, Go to artist, Open folder and Copy file path; the favourite and Add to collection. It opens as a popup on a wide window and a sheet on a phone.
- A track that is a file on the server shows where it is, from its menu and in Stream details, with Copy path and Open folder (server 5.27.0).
- An output whose sound card is unplugged or switched off reads "disconnected" in the output picker, with the playbar icon crossed and its volume disabled. It stays selectable, and its settings say so too (server 5.27.0 and renderer 0.23.0).
- The browser player plays consecutive tracks without a gap, the tracks of a CUE sheet included, and plays Musepack, AAC in MP4 and ALAC. Audio output has its DSD conversion settings: rate, filter and level.

### Changed
- Streamer > Expert settings always opens the server's settings. An output's are under Audio output, as All output settings.
- Settings keeps crimson for state: chevrons, dropdown arrows and Overview icons are neutral, like the rest of the app.
- The alphabet index lies over the list and shows only while the list scrolls or keys move focus, so the list no longer reflows as a window is resized. Its letter bubble sits above the thumb.
- Library rows are tidier: the menu button ends at the row's edge, Play shows on album, playlist and collection rows only where there is room, and while items are being picked every row a tap would pick carries an empty circle that turns into a check.
- Keyboard focus frames show only after a key is used, not after a mouse click.
- The streamer's display keeps its controls in the same place across artwork, spectrum and analogue meters, with Home and Exit Fullscreen first.

### Fixed
- A name search hides its match counts when one source fails, instead of showing incomplete ones, and keeps the other sources' results.
- Arrow keys and a TV remote move through Expert settings again.
- On the streamer's display, Unmute works after a volume change made just before muting.
- The menus on This display are laid out like the other Settings dropdowns.
- The speaker test plays in a browser that opened the player under another host name than the one the server gives.

## 0.33.1

This patch fixes the browser player. It works with server 5.19.0 or later.

### Fixed
- The player could open to a blank grey page after an update when the browser mixed cached files with new ones. Each build now loads its own files together. If you already have a blank page, reload the tab once.

## 0.33.0

Settings are rebuilt around search and a sidebar, tracks show their format before they play, catalogs preview their shelves, and the browser player plays DSD. Works with server 5.19.0 or later. The format badges need server 5.26.0; a fixed IP address and renaming the streamer need supervisor 0.11.0.

### Added
- A track row carries a badge with its format before it plays: HI-RES, CD, DSD or a lossy track's codec. Tap it for the details. A row whose source states no format stays bare, so a bare row means unknown, never CD quality (server 5.26.0).
- Settings > Streamer > Network lists each connection the streamer has up with its address to copy, then Ethernet and Wi-Fi. IP configuration sets a fixed IPv4 address or hands the interface back to the router, and the app follows the streamer to its new address (supervisor 0.11.0).
- Setup's Network step can rename the streamer, its service name and host name. On the setup hotspot it says before Connect where to go next, and in a browser it finds the streamer again on your network once it has joined (supervisor 0.11.0).
- Catalogs preview their shelves as they open, as covers or short track lists, and each shelf can choose its own layout and preview size, which the app remembers. My Library's Recently added and Favourites offer the same sizes.
- The browser player plays DSD, and tells the server which formats it decodes, so server 5.26.0 skips a track it can't play with the reason shown and sends a DASH stream as MP4.
- Now Playing has its own display settings on every device, searchable in Settings: date formats for playback and standby, a reset to the device clock, and dimming or blanking on tablets and in the browser.
- My Library's folders get the letter index from 15 subfolders, and among a folder's long run of tracks the scroll thumb comes back.
- The Kalinka wordmark wears a Santa hat for the holidays.

### Changed
- Settings are rebuilt: an overview, a sidebar on wide screens and breadcrumbs on smaller ones, search that opens the control it found, and one audio workspace whose signal path links to its settings. Keyboard and TV-remote focus moves through the sidebar.
- On a phone, Settings search fits between the system bars and the keyboard, and Back from a plugin's information returns to the row or field you came from.
- A new playback error shows in a popup on the player for five seconds, with the right reason after a skip, stop or retry, and reconnecting no longer brings an old one back. The streamer's standby screen shows the reason too.
- The web UI runs on WebAssembly by default. Use WebAssembly, under Diagnostics in Settings, switches it off, and anyone who had switched it off gets it on once.
- The streamer's display runs only while its screen is on and follows the TV's power over HDMI-CEC, so a display started while the TV slept no longer stays at 1024×768.

### Fixed
- Setup keeps the output it showed: after the restart that ends setup, playback stays on that output instead of whichever reconnected first. A browser output is left on automatic, so closing the tab doesn't leave nothing playing.
- Pinned albums' captions stay aligned when names mix scripts such as Chinese and Latin.

## 0.32.0

The streamer's display can show VU meters and a spectrum in place of the cover, and My Library's long lists get a letter index. Works with server 5.19.0 or later. The meters need server 5.25.0 and renderer 0.21.0.

### Added
- On the streamer's display, Now Playing can show meters in place of the cover: Classic and Night VU pairs, three deck dials (Silver, Amber and Green), an LED peak ladder, and a 31-band spectrum, over the cover's blurred colours. A tap on the cover or the meters, or the meters button beside the output pill, steps to the next style and from the last back to the cover. A TV remote reaches the button, and Display settings has a matching Now Playing shows setting. The meters need server 5.25.0 and renderer 0.21.0.
- My Library's Albums, Artists, Tracks and Playlists get a letter index once they hold 30 items. Tap or drag it to jump to a letter, or with a TV remote move Right into it, Up and Down between letters, and Left or OK back into the list. On a phone it lies over the list's edge and shows while the list scrolls. List view heads each letter, and Grid runs on through the letters without gaps.

### Changed
- Bottom sheets rise in 220 ms and slide away in 160 ms on an eased curve, instead of sliding at one speed, and a sheet let go mid-drag carries on from where it was.
- A list with a letter index has no scrollbar of its own.

## 0.31.1

Every settings switch is the same size, and the streamer display's own settings appear only on that display. Works with server 5.19.0 or later.

### Changed
- Every settings switch is the same size: Speaker configuration's Subwoofer, Room EQ's switches and the Import REW dialog now match the rest, and a switch that can't change at the moment is dimmed.
- Time format, Pixel shift and On-screen keyboard appear only on the streamer's own display, no longer on phones, tablets, desktops or in the browser, where they never applied.
- The page opened from Speaker configuration is titled Speaker configuration.

### Fixed
- On a narrow screen, Direct output's switch stays at the end of its label's line instead of dropping to a line of its own, and Output limits' chips wrap below its label.

## 0.31.0

Renderer settings gain a speaker setup with an optional subwoofer, and the app says when it, the streamer or a plugin has an update. Works with server 5.19.0 or later. The speaker setup needs renderer 0.19.0, which reports the device's outputs; the library's organizing stage shows with server 5.23.0.

### Added
- Renderer settings have a Speaker setup: match each speaker to a numbered output of the audio device, and on a device with three or more outputs add a subwoofer, which takes the bass below its crossover frequency (renderer 0.19.0).
- The app says when an update is ready: a crimson icon beside the connection indicator, opening Settings, when the streamer or a plugin has one, and on Android and desktop a notice when the app itself has one, which stays offered in the server menu once dismissed.
- The app finds the streamer again after it moves to another address, such as from cable to Wi-Fi or to a new address from the router, without Change server.

### Changed
- A library scan's organizing, which fills in what file names say and groups tracks into albums with covers, shows as Organizing albums & covers instead of as preparing smart search (server 5.23.0).
- Toasts are larger, appear at once, and sit above the queue's bar.
- On the Pi display, a held remote arrow repeats, faster the longer it is held, a held OK long-presses, and the remote reaches Customise Home's preview picker.
- Search results keep NAME MATCHES at one height on every tab, with the Grid/List toggle centred, and stay still when Playlists switches between grid and list; Home and Customise Home have tidier spacing.

### Fixed
- Back on Home no longer closes the app, and with it the media notification, while music plays: the app goes to the background, on Android 16 and later too.
- A media notification that vanished in the background comes back when playback starts or you return to the app.

## 0.30.0

Each step of the signal path says whether it keeps every bit, and the bit-perfect badge stays on a track that is only zero-padded or passed exactly through room correction's float stage. Works with server 5.19.0 or later. The marks need server 5.22.0 and renderer 0.18.0; with an older server or renderer every step reads Altered, and the badge behaves as before. Upgrade to this release with renderer 0.18.0: that renderer describes a path for every track, and 0.29.0 hides the badge whenever there is one.

### Added
- Each step of the signal path, in the stream info and in renderer settings' playback chain, is marked with a grey 1:1 when it keeps every bit or a light-blue ≈ Altered when it changes the samples (server 5.22.0, renderer 0.18.0).
- The path shows each change of form the renderer reports: the float round trip through room correction, back to integer, zero-padding into a wider container, repacking, mono copied to both speakers, and the software volume, whose mark follows the slider.

### Changed
- The bit-perfect badge is withheld only when a step alters the samples, no longer whenever there is a signal path.
- The stream info dialog says Altered instead of Processed.
- Room EQ shows as off, and does not open, while the renderer's Direct output is on.

## 0.29.0

Works with server 5.19.0 or later. Favourites, the thumb-down, Keep playing and similar tracks in the queue need a server speaking REST API 0.27; Room EQ's headroom modes, signed gain and FIR plotting need REST API 0.26, and importing a REW profile needs REST API 0.25 — against an older server none of these show, as before.

### Added
- Tracks, albums, artists and playlists can be marked a favourite wherever they are listed, with a heart at the end of each page's title; a source that cannot change a favourite says why in the error toast.
- Now Playing's title carries a thumb-down beside the favourite heart: turning a track down skips it and steers the queue away from it for the session.
- The queue menu can add tracks like the one playing, from its own source, and Keep playing carries the queue on with similar tracks once it reaches the end, offered from the queue menu and as a message with a button where the queue runs out.
- Browse filters can filter by decade where a source offers it.
- Renderer settings gained a Room EQ editor, with a responsive layout and its own place in renderer settings navigation: first- and second-order pass filters, headroom modes and signed gain, rate-matched FIR response plots, and the Core's own reason when it rejects a setting. Room correction integrates live into renderer settings and Now Playing.
- Bluetooth setup asks for a Wi-Fi region, taken from the platform locale where none was chosen yet, and keeps it per streamer.

### Changed
- Advertised stereo expansion applies live from the renderer rather than being set in renderer settings.
- The server upgrade indicator unpacks a box instead of spinning an icon.
- The Streamer tab's toggles share one size, and its dropdowns match the rest of settings' text.
- Renderer settings stay open with the miniplayer reachable alongside them.
- An artist page's Pin moves into the top bar once the header it sits under has scrolled away.
- Now Playing steps its title down beside the cover in short landscape panes, and holds the thumb-down and heart at the title's edges.

### Fixed
- Wide catalog cards keep their 300dp minimum width in the web build as well.
- The library activity's details close once Home is covered by another pane.
- The Wi-Fi panel keeps the region it opened with once it has scanned, instead of resetting it.

## 0.28.0

A TV remote drives the Raspberry Pi display, Now Playing shows the signal path down to the renderer's DSP, AI search suggests playlists, and Web Radio stations play one at a time. Works with server 5.19.0 or later. The DSP steps and clipping in the signal path need server 5.20.0 and renderer 0.16.0, and playing a single station needs server 5.20.0; against an older server, the signal path shows the formats it is given and a station listing plays like any other listing.

### Added
- On a Raspberry Pi display, an HDMI-CEC TV remote can navigate Kalinka and control playback. Arrow keys move between the navigation rail, main pane and Now Playing or Queue. Down at the end of a pane enters the mini-player, and Up returns. Back follows browsing history and focuses the rail at the root of a destination. Rewind and Fast Forward seek five seconds per tap and accelerate when held.
- Tapping the source and format line in Now Playing opens the signal path: the track's source, its decoded format, native DSD, DSD over PCM or DSD to PCM conversion, software attenuation and the output, with the stream details and a copy action. With renderer 0.16.0 and server 5.20.0 it lists each step the renderer's DSP takes, such as DSD to PCM with its rates and filter, and the latency they add, and counts in red the samples a track clipped.
- AI search shows the playlists a service suggests, not only tracks. A service that suggests playlists, as the Qobuz plugin does from 5.6.0 for a mood or description, gets a card under Inspired by your request that counts and names them; opening it lists them on a Playlists shelf, and the Playlists tab shows them too.
- Time format offers a 12- or 24-hour clock for the screen in use. A streamer's display showed 12-hour time whatever its time zone; until a choice is made, the device's own preference stands.
- A list in a dialog, popup or bottom sheet that holds more than fits shows a page button at its edge, which moves one page with a tap, a click, the keyboard or a remote.
- Choosing the Wi-Fi region in the streamer's network settings, the setup wizard, hotspot setup and Bluetooth setup opens one searchable list, current country first, searchable by name or two-letter code.

### Changed
- In a Web Radio listing, choosing a station plays that station alone instead of queueing every station after it. Add to queue is unchanged.
- The amber Discard / APPLY bar at the foot of settings is gone. While changes are staged, Revert and Apply sit at the top of every settings page, ahead of its other controls, and are named where there is room. Leaving Settings or an output's settings with changes staged lists them and asks whether to apply or discard them; an output's settings used to drop them without asking.
- The display settings sit on the Streamer tab under This display, in place of a page of their own.
- Under the Artists, Albums and Playlists tabs, a service's AI suggestions keep their placeholder while it is still searching, and its Retry if it failed, as under Tracks: what kinds it suggests is only known once it answers. An empty list of name matches is no longer shown beside suggestions as if nothing matched.
- Keyboard navigation moves by area: Tab and Shift+Tab go between the rail, toolbar, main content, playback bar and Now Playing or Queue, and arrows move within one. An album card takes one arrow press, Enter opens it and Shift+Enter plays it. Focus outlines show only while navigating by keyboard or remote.
- On a TV, the Pi display's Home and Now Playing scale for the screen's physical size, track details are grouped title first, and a 4K screen changes covers with a lighter transition that keeps playback smooth.
- Missing catalog artwork shows the catalogue icon on the same banner shapes the server draws, in place of a question mark.
- Folder and catalog headers use the toolbar's space, and a searchable folder's actions keep their labels and place as the title scrolls away. The wide tablet Now Playing puts the output picker in its header and gives the playback controls the full width.
- Browsing, scrolling albums and opening Settings do less work and run smoother.

### Fixed
- The Pi display's on-screen keyboard stays open while typing with a remote, shows each press, and keeps the field being edited above it.
- A Pi display left in the setup wizard closes it once setup is finished from a phone, and the remote's focus stays in the wizard while it is open.
- Key presses on the Pi display no longer reach the Linux login console behind it.
- Output settings stay open until Apply finishes, and say so if the output went away meanwhile.
- The first-run walkthrough points at Home's search, not the heading above it.
- The Pi display no longer offers the streamer dashboard link, which it cannot open.

## 0.27.0

Home's pinned catalogs previewed at the size they are given, update badges on Settings' tabs, plugins updated all at once, and search results in each streaming service's own order. Works with server 5.19.0 or later; plugin install queuing and the search order it also enables need a server speaking REST API 0.23 — against an older server, plugins update one at a time as before and search results fall back to ordering by name match.

### Added
- Home's pinned catalogs show previews sized to fit the space they're given, with per-pin layout controls in Customise Home.
- Settings' Plugins and Streamer tabs carry a badge counting the updates waiting on each.
- Settings gained an on-screen keyboard switch, under This device, for touch displays that need one; it is saved on that device only and takes effect immediately.
- Plugins can be updated all at once with one tap. Where the server speaks API 0.23, installs and updates queue behind each other instead of each needing its own request.

### Changed
- Search results keep each streaming service's own order, with artists, albums, playlists and tracks taking turns instead of every artist coming first, and several services taking turns as well. A server speaking REST 0.23 puts this order on each result; against an older server, results are ordered by how closely their names match, as before.
- Settings is the only settings screen. The server menu, the rail and Home's music sources always offer it, whatever the server's Plugin catalog preview setting says, and the older Server settings screen is gone. Where the server has its plugin catalog turned off, or is too old to list it, Settings still opens with the installed plugins and the Streamer tab, and says why the catalog is missing.
- A device that the old Now-playing display switch kept on the full-screen display now opens the app as usual at start. Five taps on the display's logo no longer do anything; the player's Now-playing display button still opens it, and the server's own screen is unchanged.
- Catalog top bars stay transparent while scrolling instead of turning opaque.
- The setup wizard's source list draws a source's own declared icon, with live artwork from the server where available, matching how Home draws it.
- The first-run tip card no longer sits over the control it is pointing at.
- Desktop artwork and Home's scrolling are smoother.
- Settings' help popups show a field's own optional-setting note where the schema has one.

### Fixed
- Streamer goes straight to offline when the device is powered off, instead of sitting on a stale status first.
- A plugin install or update kept behind a proxy's 5xx response keeps following the server's progress instead of stalling, and any row left by an error frees up rather than staying stuck.
- Home's pins no longer flash between layouts while loading, and keep their actions in place once previews settle.
- Settings' help popup keeps focus and caption spacing correct when a section has no help of its own.

## 0.26.0

Bluetooth and AirPlay receivers paired and managed from Connect, a Drives & shares screen, scheduled power-off, and the stream's own encoded codec shown everywhere playback is. Receivers need a server that reports them, plugin installs run in place without a restart on a server speaking REST 0.22, and scheduled power-off needs a supervisor that offers it; against an older server, Connect shows no receivers, a plugin install falls back to the restart it asked for before, and Streamer offers no power-off schedule, all as before.

### Added
- Connect pairs and manages Bluetooth receivers and AirPlay inputs: Pair, Disconnect and Forget on each device, a shared receiver sheet with live settings and device audio access, and an AirPlay receiver's password revealed directly from its row. A receiver's row holds its place while an action is pending, and the pairing countdown keeps ticking between server updates.
- A Drives & shares row, under Streamer → Storage, replaces the Mounts list where the server reports its storage devices: the streamer's own storage, USB drives, saved network shares and shares found on the network, each with Unmount or Eject where mounted. Add network share takes a server and a folder and offers the shares the server already knows; unmounting asks first and says whether the device returns after a restart.
- A plugin install, update or removal the server can carry out without restarting follows the server's own progress: the row's button greys and fills in from the left through "Installing…" or "Updating…", a failure turns it amber for a retry, and leaving the Plugins page and coming back picks the operation up where the server left it. A plugin field read once at startup, such as AI search's packages, turns its page's Apply into Apply & restart; the rest of the page still applies as saved.
- Streamer offers scheduled power-off alongside the one-shot timer, with an adaptive countdown on the control and on the server sheet.
- Playback views show the stream's own encoded codec — AAC, FLAC and so on — ahead of the container's MIME type, in Now Playing, the mini player, the queue and the kiosk's stream info.
- The setup hotspot's activation page ships inside the web build in the app's own look — the bundle's fonts, the app's palette, a dark canvas with the Kalinka mark pulsing until the first frame — instead of the supervisor's unstyled page.
- Streamer gained local kiosk idle controls and screen blanking.

### Changed
- Search results carry a redesigned layout and keep their browsing state — filters, scroll position, expanded sections — across a visit.
- The miniplayer's layout on wide screens spaces its controls more evenly.
- Tablet album pages keep their actions visible while scrolling, and every page that fades content under the top bar now shares one fading behaviour.
- Dialogs, navigation controls and filters follow one adaptive standard across Settings, Customise Home, the player screen and provisioning.
- The Network panel draws its fields and hints in the app's own text colours instead of Material's defaults.
- Home and Settings navigation were polished, and Now Playing's typography was refined; artist and album links there and on the album page drop their underline for a plain chevron line.
- A staged Music sources change applies live, without restarting the server, when the server says the change costs nothing — including a change to a collection, which the live check had been missing.
- Collage covers for a mixed catalogue now choose distinct art instead of repeating; the capped results search field is centred and left-aligned again.

### Fixed
- Updating the streamer's software asks for the release the server offers at that moment, not the one listed when Settings opened, so a release that came out in between no longer stops the update with "Requested version … is not the available update …". The upgrade screen says when a newer release is being installed, and the confirmation lists it if the server's answer arrives while it is open. When there is nothing left to install, as after another device ran the update first, it says the server is already up to date rather than failing. A request the server turns down shows the server's reason, with Retry when asking again can help, as while renderers upgrade first or when the server did not answer. A demo server, or a streamer that cannot update itself, shows its reason with Close alone.
- An update that brings only a new web player, renderer or supervisor, while the server stays on its version or runs a build newer than the latest release, stays on Updating packages until the server reports every part current, instead of saying it is done after a few seconds and then offering the same update again. It needs no newer server; on one older than 5.14.0, which does not name the web player, the wait lasts until the server offers no update at all.
- A power-off status timer no longer keeps running, or throws, after its provider is disposed — closing a page or switching servers while a countdown was live used to leave a timer ticking against a gone provider.

## 0.25.0

The server's drives to browse and play, a track's own cover, and artists and albums one tap from Now Playing. Drives, the folder picker and a track's own cover need server 5.17.0; against an older server there is no Drives or folder picker and every track shows its album's cover, as before.

### Added
- Drives appears in the rail and on Home while the server has a USB drive, a network share or a disk mounted, with a badge counting them and one row per drive drawn as a flash drive, a share or a hard drive. Its folders browse and play like any other, read from the files, and a page reads the drive again each time it is shown, after Back or when the app comes back to the front, so files copied to a drive appear.
- A drive's folder offers Add to library beside Play all, which adds it to My Library; once it is there the pill reads ✓ In library and offers to take it out, asking first. The top of a removable drive offers Eject. Where the row has no room, as on a phone, both fold into one ⋯ pill.
- A drive plugged in is announced with Open, and pulling one out closes the pages that were on it. Drive pages keep their place in a long folder as other drives come and go.
- A music folder's path in Settings opens a picker that walks the server's folders and drives, a page at a time.
- The queue, Up Next, Now Playing, the mini player, the kiosk and track rows in search results and collections show a track's own cover where it differs from its album's, such as a compilation of singles or a disc with its own sleeve, with the album's cover filling any size the track's own lacks. Album grids and headers keep the album's cover.
- Now Playing's artist and album names open their pages in browsing, without changing playback, where the source names them. On a phone this closes the player sheet.
- Tracks already played can be swiped right in the queue to play next.

### Changed
- Back, Up and the crumbs on a folder page climb the folder path: Back and Up go to the enclosing folder, a crumb goes back to the folder it names, and only Back from the top folder leaves the page. Until now a crumb or Up opened the folder as a new visit, so Back returned to the deep folder. This holds for My Library, Drives and every source with folders.
- Tracks already played can be swiped left in the queue to remove them, as upcoming ones can.
- Notifications line up on the right, within one width, whichever pane they are in. The "server is unavailable" card sits with them at the same width rather than spanning the pane, and wraps a long server name instead of cutting it off.
- The mini player's controls are spaced evenly at every width, measured between what they draw rather than between their touch areas.
- The Create collection card stays card-sized on a wide pane.

### Fixed
- The Now Playing header shows the sample rate again. The format beside "Now playing" was cut to a third of the row however much room the label left.

## 0.24.0

Music sources shown by their own logos, the album's year on its page, and a rail that folds behind More instead of scrolling. Logos and years need server 5.16.0; against an older server each source keeps its icon and no year is shown, as before.

### Added
- Music sources show their own logo where the app names them: the attribution mark in list rows, the queue, tiles and now playing, Home's sources, the rail, catalog tiles, a plugin's settings, setup's music sources and the plugin catalog. With server 5.16.0, Jamendo and UPnP have one, as do Qobuz 5.4.0, TIDAL 0.5.0, Spotify 0.3.0 and Roon 0.3.0, out alongside. A source without one keeps its icon.
- An album page leads its summary with the album's year, as in "1969 · 17 tracks · 47 min", in its header and in the wide layout's side column. It comes from the album the page was opened from, or else from its tracks, so a page opened from a track or from now playing shows it too. With server 5.16.0, My Library, Jamendo and Qobuz 5.4.0 send the year, so album rows and now playing show it as well.

### Changed
- Home lists each music source with its icon beside its name.
- A source's attribution mark shows its logo or icon on its own, in the text colour, rather than inside a coloured pill. A source with neither keeps its initial in a pill.
- On a window too short for the whole rail, everything but Home now folds behind More, from the bottom up: Power off, Change server and Restart, then Configuration, then Collections and the sources from the last up, then Results. The rail no longer scrolls, and More's shelf runs on in more rows where the window is too narrow for one.

### Fixed
- More on the rail closes the phone's player sheet, which covered its shelf, as every other rail item does.
- Sources that arrive after the rail first appears count when it works out what fits.

## 0.23.0

Filters on a folder, the settings of an output that refuses to play one tap away, and setup that the stored server no longer interrupts. My Library's folders offer a search and genres with server 5.15.0; against an older server a folder offers no filters, as before.

### Added
- A folder page shows the filters applied to it as chips under its actions, as a catalog does, and the bar's search is hinted with the folder shown. While filters narrow a folder, Play all and Enqueue stay in place but disabled, since the server queues the folder whole, and their tooltip says to clear the filters. The shelves at the top of My Library narrow by the same filters, and one that cannot honour them leaves.
- When an output refuses to take playback, such as one set to Card mixer volume on a sound card without a mixer, the failed switch's toast has a Settings action that opens that output's settings. Until now only the current output had a settings gear, so a refusing output's settings were out of reach until playback stopped.

### Changed
- Setup, the server list, the Network step and the time zone setting call the device a streamer, as Settings already do. The server list's button reads Set up a streamer, setup's messages and the Bluetooth permission prompt on iOS and macOS no longer say box, and a streamer that announces no name is listed as Kalinka streamer.
- While the server picker is open, from Change server, the server sheet or the reconnecting card's scan, the app stops reconnecting to the stored server, so Set up a streamer and its Bluetooth steps are no longer interrupted when that server finishes starting and asks to be set up. Cancel, Back or going elsewhere reconnects to it straight away, and a server that comes back or is picked while the picker is open is checked for setup once it closes.

### Fixed
- When a different streamer answers at the same address, a folder no longer comes back with the previous streamer's rows.
- A check for whether the server needs setup no longer opens setup over the server picker, and a server picked while one is running is still checked.
- Closing the server picker on an offline server no longer brings back a reconnecting card that was dismissed.
- A double tap on a toast's action runs it once.

## 0.22.1

Folders that reopen where they were left, a fast scroller on long lists, pull to reload on every browsing page, and Home's pins kept per streamer. It needs no newer server than 0.22.0; a server older than 4.0.0 keeps its pins under its address, as before.

### Added
- Pulling down at the top of any catalog, folder, album, playlist, collection or artist page reloads it, as on Home. The rows stay up until the new listing lands, and a reload that fails leaves the page as it was and says "Could not reload". A collection being edited and search results don't reload, since a pull would drop the edit or run the search again.
- On Android, long folders, catalog listings, albums, playlists, collections, artist pages and search results get a fast scroller while they scroll. Where the listing says how long it is, the thumb spans all of it and loads up to where it is dragged. On folders, a bubble beside it shows the initial of the folder at the top.

### Changed
- Going up a folder, or back into one already opened, returns to where it was left, with the rows it had loaded and without asking the server again. The 32 folders left most recently are kept until the server changes.
- Opening a folder is now a step of its own, so Back goes up the way the folders were walked rather than leaving the page.
- Home's pins, catalog filters and folder places are kept per streamer rather than per address. Two streamers reached by the same name no longer share one set of pins, and a streamer reached by its IP address shows its own. What was kept so far goes to the streamer last seen at that address. Until a streamer says who it is, Home shows a spinner where its pins go.
- A folder page's title slides under the bar as the page scrolls, rather than vanishing at the first pixel, and Pin moves to the bar once the title is out of sight.

### Fixed
- The library's periodic check no longer shows "Updating library" on Home, or "Finding music…" under an empty queue, when it finds nothing new.
- A listing from a source that returns fewer rows per request than asked for no longer stops loading early.
- With reduced motion, Home's backdrop follows its top when the first pin or collection lifts it.

## 0.22.0

Plugin settings laid out as labelled cards, the library's progress on Home stage by stage, and the browser player in the update banner. My Library's new settings order and the browser player in the banner need server 5.14.0; against an older server the settings keep their old order and the banner is as before.

### Added
- While the library updates, Home shows an Updating library line under the prompts and sources. It opens a Library activity card listing every stage the server reports, Finding music, Adding artwork & details and Preparing smart search, each with its percentage and bar while it works and a tick once done.
- The update banner lists a new browser player as Web player with its old and new versions, as it does the renderer and the supervisor. An update of the browser player alone used to show "Software updates available" with nothing under it.

### Changed
- A plugin's settings page gives each section, collection and group of fields a card of its own under a label, with nothing folded away. A section's own switch leads its card and dims the rest while off, and a status reads as a line under the setting it describes. With server 5.14.0, My Library puts AI search and the enricher right after its sources, and the AcoustID key is no longer three foldouts deep.
- A collection, such as My Library's sources, lists its entries as rows with the status the server reports for each, and has an add button per kind. The sheet opens as that kind and no longer asks for it again.
- The pin hint on Home has its icon beside its words, and its Customise Home button is brighter.

### Fixed
- With Change server or the player sheet open, the mini-player no longer shows through the rail's border.

## 0.21.2

Fixes for changing the sound card and for the Wi-Fi list in setup. It needs no newer server or supervisor than 0.21.0; supervisor 0.6.1, out alongside it, makes the Pi's HDMI and headphone outputs play after they are chosen.

### Fixed
- A sound card change calls the device the streamer, as the Streamer settings do, or the output on a Pi that only plays: the screen shown while it restarts reads Restarting the streamer or Restarting the output, and its messages no longer say the Pi or the box. Names of the Pi's own outputs, such as Raspberry Pi HDMI, stay.
- While a sound card change restarts the streamer or output, the app holds only until it answers again: the phone's mini-player and the rail are back then, and the change finishes in the background. One that comes back without its new card is given about half a minute for it rather than five minutes.
- When the streamer or output is not back in time, the output's settings offer Keep waiting and Continue, as setup does, and still offer them when the page is opened again. Continue keeps what the app knew of the sound card, and the output's settings stay open while a card is being set up.
- When HDMI or the headphone socket does not come up, the app says to choose another card rather than to check that a HAT sits on its pins.
- An error while setting a card up or waiting for the restart shows in a toast, and no longer leaves setup's Sound step stuck.
- In setup's Wi-Fi list, each network's signal icon matches its Strong, Good or Weak label.

## 0.21.1

A redone multi-select bar, a media notification that stays up while music plays, and fixes for the rail, Home and search. It needs no newer server or supervisor than 0.21.0.

### Changed
- The multi-select bar has labelled pill buttons: Play all, Enqueue, Play next and Add to collection. On a phone it docks under the page and its actions scroll sideways. On tablets and desktop it is a card over the page's bottom right, and Play next and Add to collection fold behind a chevron when it runs short of room.
- On a window too short for all of the rail's server controls, those that don't fit among Restart, Change server and Power off go behind a More item that unfolds to the rail's right. Power off's icon is berry.
- Home's card rails size their cards to the window: about two and a half show across a phone, and they grow on wider windows, so cards are larger everywhere. Customise Home at the foot of the pins is brighter.
- Catalog card titles are set in sans, and the line under a table's column titles is the same hairline as the rows' separators.
- On Android the app draws edge to edge, behind transparent system bars.
- In the phone player's sheet, the queue's mini-player spans the window as Home's does.

### Fixed
- The media notification shows whenever the app is connected and a track is loaded. It often did not appear, or vanished mid-playback, on Android 16 and later. It hides when the connection drops or the queue is cleared.
- A sound card change that restarts the box shows the Restarting the Pi screen until the box is back, and on the server's own box the app reconnects by itself. While the server or box restarts or a plugin updates, the phone hides its mini-player and the rail takes no input.
- The search field stays on one line: a single typed character no longer grows it, Enter always searches, a pasted line break becomes a space, and the keyboard shows Go.
- With the rail showing, Home no longer scrolls as if something were pinned when nothing is.

## 0.21.0

Browsing is rebuilt for tablets and desktop, with a navigation rail, the player on the right and a page of its own for every album, artist, catalog and collection. Home leads to your music sources and the catalogs you pin, and the streamer's time zone can be set from the app. Home's music sources need server 5.12.0, and an older server lists none. Catalog art in its own shape and folder track numbers from tags need server 5.13.0. The time zone needs supervisor 0.6.0.

### Added
- Pinned catalogs on Home. Pin any catalog from its page, with its filters and the preview you choose: Cards, Artwork, List or Compact. Pins are kept per server, and Customise Home reorders and removes them. Home lists the sources that offer catalogs under MUSIC SOURCES, with a gear that opens Configuration's Music sources.
- Smart prompts under Home's search entry: tiles that each run their words as a search.
- Artists have a page of their own, with a tab for each kind of relation they have.
- Time zone in the streamer's settings. The row shows the box's zone and opens a searchable picker with this device's zone first. Setup's Network step offers this phone's or computer's zone when the box is on another, so a new box no longer runs on UTC until someone notices.
- A Network page in Configuration's Streamer tab, to move a box set up over Ethernet onto Wi-Fi, or to change networks without running setup again.
- Folder pages number their tracks: by their tags when every track has one, otherwise by position.

### Changed
- On tablets and desktop a navigation rail leads to Home, search results, each source and Collections, and each keeps its own history: going back to one returns to where you left it, and Back on its first page goes Home. The player sits in a pane on the right with Up Next under its controls. While the queue shows, its bar runs the width of the window with a seekable slider and, as room allows, the output, source, format and volume. A phone turned wide enough gets the rail too.
- Every row opens its item's page instead of unrolling in place. Wider than a phone, an album's cover sits beside its tracks, which Play all and Enqueue head. On a phone the cover stays put while the page scrolls over it.
- Wide listings name their columns over the first row, and album, artist, source and format move out of each row's second line into those columns. Album and artist catalogs show as artwork grids, with a Grid/List choice remembered for each.
- A catalog card is a fixed 3:1 card with its name on the art, so it no longer jumps when the art loads, and rows lead with a square thumbnail. Art that does not match its card is shown whole over a soft fill of itself instead of cropped. A catalog with no art yet gets one drawn from its name, in a colour that stays the same across sources.
- Search results: VIEW ALL opens a block as its own page, sources are pills above the matches and stay chosen between searches, and Filters keeps kind and genre.
- Settings and renderer settings apply from a Discard / Apply bar at the bottom. The Advanced page is gone: the Expert switch sits in the Streamer tab's top bar and stays on across launches.
- The output switch is a speaker icon under the player's controls.
- Recently added and Recently favourited leave Home. Pin the recently added catalog to keep it there.

### Fixed
- While the server is away, Now Playing and the on-device display dim and take no input, as the mini-player already did. The position holds instead of running past the end of the track, and an open output panel or volume popup closes. With no server connected, the player closes.
- An album page no longer crashes partway through a scroll, and an album opened again starts at its top.
- An output playing at fixed full volume shows its volume greyed at full instead of a slider that does nothing.
- A setting still being typed is kept when you press Apply, and the keyboard's Done keeps it too.
- Resizing the window no longer flashes cards back to their placeholders, and Home comes back where you left it.

## 0.20.1

Fixes for search and Home. Works with server 5.10.0; with server 5.11.0, search follows each source's AI search setting.

### Fixed
- With AI search switched off on every source, search shows a plain name search: a search icon, a "SEARCH" card and an "Artist, album or track…" hint, without the mood styling it kept in part before. Turning AI search off or on takes effect after the server restarts, without relaunching the app.
- A plugin installed, enabled or removed from the plugin catalog, such as TIDAL, shows in search and its source filter straight away.
- Album pages of a plugin that leaves out unset flags list their tracks instead of coming up empty.
- Recently added on Home shows the new server's albums and artwork after switching servers.

## 0.20.0

The app opens on Home, the queue moves into the player, an album gets its own page, and a streamer that is not on your network yet can be set up through its Wi-Fi hotspot. The setup wizard's Network step needs supervisor 0.5.0, the inactivity power-off timer needs server 5.10.0 and supervisor 0.5.0, and Rescan library needs server 5.10.0. Against older ones the timer and Rescan library stay hidden, and the Network step says it cannot reach network setup and lets you move on.

### Added
- Network setup for a streamer. Set up a box offers Bluetooth or the streamer's temporary Wi-Fi hotspot, with illustrated steps and a Copy password button for the hotspot. The setup wizard gains a Network step: it shows the current Wi-Fi name or Ethernet connection, finds nearby networks for the country you choose, and joins another network on the spot, showing its progress and where it is joining. Setup carries on across a page reload in the browser player.
- Power off in the server menu, after a confirmation, when the streamer supports power control.
- A Power-off timer under the streamer's power controls: the streamer powers off once playback has stayed paused or stopped for the minutes you set.
- Rescan library in My Library and Recently added checks for new files now instead of waiting for the next scan, shows when the last check finished, and updates the page when the new one completes.
- Recently added on Home: what last arrived in your library, as a row of tiles. A track plays, an album or artist opens, and VIEW ALL opens the whole list.
- An album has its own page: the cover full width with its title, artist, track count and length, Play all and Enqueue, and every track numbered as on the album, with disc headings for multi-disc albums.

### Changed
- The app opens on Home instead of the queue. The search field on Home opens search, Home has your sources and collections, and the floating search button is gone.
- The queue lives in the player: PLAYING and QUEUE tabs at its top switch between the track and the queue, and the mini-player below the queue goes back to the track. The queue's menu saves it as a collection, clears it, and its shuffle switch now works.
- Search's AI suggestions refresh as the day goes on, and stay out of the way when no source offers smart search.
- The playing-row bars and the play buttons on collections are grey.
- The settings title bar reaches under the status bar, Configuration's tabs are as wide as their labels, and Server settings drops its restart toolbar; Restart lives in Configuration's Streamer tab.

### Fixed
- After choosing a sound card from an output's settings, the page shows the card the renderer now plays through instead of the old device "(not detected)", and keeps edits you had not applied yet.

## 0.19.1

This release needs no server update.

### Changed
- Configuration's Streamer tab shows everything on one page instead of behind Maintenance and System details: the server's name, address, version and supervisor status, then software updates and automatic updates, then Restart Kalinka, the dashboard and the streamer's restart and power controls, then Download server logs and Advanced settings. The pencil beside the name renames the server, and the app's saved server picks up a new name without reconnecting.
- Software updates name each part that will change, such as "Renderer: 0.8.0 → 0.9.0", and show a renderer or supervisor update even when the server itself is current. The update confirmation lists the same parts.
- Settings pages share one title bar with Back, the page name and the connection dot, without a second large heading. A plugin's About opens from a button in its title bar.
- Plugin statuses show as text with an icon instead of a boxed tag, and a plugin in error is marked in red.

## 0.19.0

Configuration replaces Server settings as the one place to add, set up, update and remove plugins and to look after the streamer, and a Raspberry Pi's DAC HAT can be set up from the app. Configuration's plugin operations, the sound card picker and the greyed-out progress bar need server 5.9.0 and supervisor 0.4.0; against older ones the app looks and behaves as before in those places.

### Added
- Configuration, in the server menu in place of Server settings. Music sources and HiFi control list the plugins your server has and then those it can add; a row opens the plugin's own page with its on/off switch, its settings, About, Update and Uninstall. Add, Update and Uninstall run on the server, which restarts to carry them out: the app follows the restart with the plugin named, then reports how it went on the plugin's row, in the server's words. Each list starts with the installed plugins that have a newer release, with Update right on the row. Streamer edits the server's own settings and leads to Maintenance: restart, system details, server logs, advanced settings and the streamer's restart and power controls. Edits made anywhere in Configuration are applied together from one bar, which names a setting that fails validation and leads to it; leaving with changes not applied asks first.
- Sound card for a Raspberry Pi streamer. Settings › General › Streamer gains a Sound card row on a Pi whose supervisor can set its card up. It names the DAC the Pi found and whether it plays, and opens a picker: the cards detected on the Pi first, then every other by maker, the Pi's own outputs and no HAT. Applying asks first, since the Pi may restart; the app then follows the Pi back and points its output at the new card. An output's own settings show the same row for the Pi it runs on, including a Pi that runs only a renderer. The setup wizard's speaker test becomes a Sound step that shows the card first, applies the output's playback device on the spot, and carries on at the same step after a restart, even when the app was closed in the meantime.

### Changed
- The progress bar is grey, without a thumb, while the source playing cannot be seeked, such as an AirPlay stream, and ignores taps and drags. The streamer's display does the same.
- Play now replaces the queue in one request. A play the server refuses, past the queue limit or on the demo server, leaves your queue as it was instead of empty. Playing a track from a search section starts on that track even when the server leaves out tracks it cannot resolve, and the toast counts the tracks actually queued.
- "Box" is now "streamer" throughout the app.
- The settings switch that kept this device on the now-playing display at every start is gone; the Now-playing display button still opens it.
- Dialogs taller than the screen scroll, and the pending-changes bar wraps its buttons on narrow screens and at large text sizes.

### Fixed
- Stream details no longer show the previous track's codec after an external source such as Roon takes over, and they open for an external source playing with an empty queue.
- A replacement whose tracks the server could not resolve shows the server's own message instead of a raw error.

## 0.18.0

This release needs no server update. Folder browsing, the box controls and the full-queue message come alive with the next server and supervisor releases; until then the app looks and behaves as before in those places.

### Added
- Browse My Library by folder. A folder catalog opens as a file browser: one folder at a time under a breadcrumb trail, its subfolders and then its tracks. Play all or enqueue a whole folder, go up a level with the up button, or hold folders to add them to a selection. The last folder you visited is remembered per server.
- Restart or power off the box from General settings, and open the box dashboard in your browser. The BOX section only appears when the box runs a supervisor that belongs to the connected server.

### Changed
- Haptics are kept for drags, long-presses, swipe commits and a finished restart or upgrade; ordinary taps and buttons no longer buzz. On Android they now follow the phone's own touch-feedback setting.
- Android's media notification no longer buzzes or chimes on track changes.
- The tour's tip card stays in the middle of the screen, and the control it explains is marked with a pulsing spotlight.
- A box's display says "Preparing…" while it waits for the server, and keeps retrying until the server answers instead of giving up after 30 seconds.
- Applying settings that install packages waits for the install to finish instead of reporting a failed restart.
- When a server refuses an add because the queue is full, the toast shows the server's own message.

### Fixed
- Swiping a track, album, artist or playlist row no longer makes its artwork flicker, and a second swipe started before the first settles is no longer lost.
- Swiping the mini-player to the next or previous track no longer leaves it showing the wrong track, with swipes disabled, when the queue changed or the server did not answer.
- Discarding settings changes now also resets the field you are typing in.
- An icon-only pill is now as tall as the labelled pills beside it.

## 0.17.1

### Fixed
- Restore Google Play availability on devices without Bluetooth or location hardware. These features are optional; the permissions used by Bluetooth box setup no longer make them requirements for installing the app.

## 0.17.0

You can set up a new Kalinka box over Bluetooth, and the now-playing display on a box's screen has a new look. This release needs no server update.

### Added
- "Set up a box" on the server list finds a nearby Kalinka box over Bluetooth, lets you pick its Wi-Fi network and enter the password, then connects to the box as usual. If Bluetooth drops partway, the app reconnects without sending the password again. The box needs the new Kalinka supervisor, which comes with the next Kalinka Player images. The browser web UI does not offer it. On Android, the app asks for permission to find nearby devices.
- A read-only plugin catalog. With "Plugin catalog preview" turned on in the server's settings, Plugins in the server menu lists the plugins available for Kalinka, with details and whether each works with your server. Plugins cannot be installed from it yet.

### Changed
- The now-playing display on a box's screen is redesigned. On a landscape screen the cover stands beside the track, with the output and the time at the top and the controls and progress below; a portrait screen stacks them, and a small or near-square screen lets the cover fill it. The background is the cover, blurred. Tapping the output opens the volume and the other outputs.
- On a tablet, the server's management panels open over the queue.

## 0.16.0

You can now try Kalinka without a server of your own, on a public demo server. This release needs no server update.

### Added
- A "Try demo server" button, on the no-server screen and under the server list, connects to a public read-only demo. You can search Jamendo's catalogue, queue tracks and play them. Playback is simulated, so nothing is heard, and everyone trying the demo shares one queue. Settings can be looked at but not saved. The browser web UI does not offer it.
- A server address entered by hand can start with `https://`, for a server behind a reverse proxy that serves HTTPS.

### Changed
- Settings that cannot be changed show their value as plain text beside the label instead of in a card.

### Fixed
- The browser web UI, when served over HTTPS (for example behind a reverse proxy), now reaches its server over HTTPS and secure WebSockets. Before, it used plain HTTP and could not connect.

## 0.15.2

### Fixed
- Android's media notification and output chip now go away when the connection to the server drops, instead of staying up with controls that no longer work. They do not come back on their own when the connection returns; reopen the app or retry the connection to bring them back.

## 0.15.1

### Fixed
- Android's output chip no longer shows "This phone" when the app starts, reconnects or stops playing through a renderer; the media session reaches Android only once it is attached to the renderer.

## 0.15.0

Android's output switcher and the volume keys now drive Kalinka's renderers, and search and catalog filters are remembered. This release needs no server update.

### Added
- Kalinka's renderers appear in Android's output switcher: the media notification's output chip names the renderer that is playing, switches between renderers, and sets its volume.
- With the app open, the phone's volume keys set the renderer's volume and show a compact volume bar. Volume is offered only while something is playing, buffering or paused on the renderer; otherwise the keys go back to Android.
- Filters are remembered. The results filter (kind, type, genres, sources and order) carries over to the next search, and each catalog page reopens under its own filter.
- When filters leave a listing empty, it says so and offers Reset filters.

### Fixed
- The volume slider follows your finger as you drag, and no longer jumps back to an in-between level after you let go.
- The seek bar stays where you dropped it until the renderer reaches the new position, instead of snapping back on the next update.
- A saved filter for a source that is logged out or offline is kept until the source returns, and a search no longer comes up empty because a saved filter asks for something none of the chosen sources can provide.

## 0.14.0

The now-playing display can run on a screen attached to the server itself, such as a Raspberry Pi's touchscreen; switching it on needs Kalinka server 5.4.0. Everything else works against any server.

### Added
- A now-playing display for a screen attached to a Raspberry Pi server (arm64): the same cover, track and progress bar with touch controls, drawn straight to the screen with no desktop. Install it with `curl -fsSL https://kalinkaplayer.com/install.sh | sudo KALINKA_DISPLAY=1 bash`, then turn it on in Settings › EXPERT › Now-playing display on this machine, where you can also rotate it for a screen mounted on its side or upside down. It starts at boot while the setting is on and comes back if it ever stops. The Pi needs to boot to the console rather than a desktop.

### Fixed
- Spotify tracks show their cover art in the mini player and the queue instead of a placeholder.
- On the now-playing display, the gaps above and below the cover now match.

## 0.12.0

Showing playback from another app needs Kalinka server 5.2.0; against an older server the app works as before.

### Added
- Playback started from another app on Kalinka's output, such as a track chosen in the Qobuz app with Qobuz Connect, shows in the mini player and on the now-playing screen: its track, artwork and position, with its source's badge. Pause, seek, next and previous go to that app, which follows along. Playing from your queue takes the output back, and switching the output takes that playback along.
- While another app controls playback, the now-playing screen says so and leaves out shuffle and repeat, which that app keeps for itself. The queue screen says that app manages the playback queue, and lists your Kalinka queue as saved and not playing, with a Play queue button to take the output back.
- On Android, Kalinka's media notification steps aside while another app plays on Kalinka's output, so that app's notification and the volume keys control it.

## 0.11.0

Works with Kalinka server 5.0.0 or newer. Network shares, suggestions and checks while editing settings, downloading the server's logs and source icons need server 5.1.0; against an older server the app keeps the music-folders list it had before.

### Added
- Music sources as cards. My Library's settings list each source as a card, and each opens a sheet of its own: a folder on the server, or a network share on a NAS or another computer, signed in to with an account or as a guest. ADD, KEEP CHANGES and REMOVE say what happens to it, and closing the sheet leaves the source as it was.
- While you fill a source in, the server suggests the drives attached to it and the SMB servers it can see on the network, and what it finds wrong appears under the field it is about.
- The setup wizard asks for music sources instead of music folders. A source the server refuses reads NEEDS SETUP, and Start listening stays off until it is put right. Turning a source off takes back what was typed for it.
- Settings the server can suggest values for get a browse button, and every change is checked as you make it: red means the server will refuse to save it, amber is a warning it will save anyway. Apply stays off while anything is refused, and checks everything once more before the server restarts.
- A saved password shows as set without the server sending it: a mask stands in for it, typing starts a new one, and clearing it removes the saved one on save.
- Download the server's recent logs from Settings → General → Support, to attach to a bug report: the last hour, day or week, with the renderer's logs from the same machine if you want them. The app says how big the file is, how long it stays available and what the server left out, then saves or shares it.
- Sources draw their own icon on their badges and tiles, and it grows with the text size.

### Changed
- Your own library is called My Library throughout: in setup, on the empty modules page and on the indexing card.
- A staged setting is marked by its amber tint alone, without a pill that pushed the row around.
- A folder you type is committed when you leave the field or press Enter, rather than on every keystroke.

### Fixed
- Resizing the window across the phone and tablet layouts with Settings open no longer crashes, and no longer reloads the settings, which used to drop staged changes, reset the tab and close anything open.

## 0.10.0

Requires Kalinka server 5.0.0 or newer: the app has retired the merged search endpoint the old server offered, and asks each source on its own instead.

### Added
- Your own collections, kept by the server. The Discover root leads with YOUR COLLECTIONS — the first few as rows, with VIEW ALL into the rest — and offers to make the first one when there are none. A collection unrolls in place like an album, and plays or enqueues as a whole.
- Save the queue as it stands into a collection, from the queue's own overflow. A multi-select can go to one too, as can an album or a single track.
- Adding to a collection asks the question outright: APPEND or REPLACE, with a Keep duplicates switch, and a replace onto a collection that holds something confirms by name first.
- Edit collections in place. Drag rows by the handle to reorder, mark rows to go, and nothing is written until Done — which names what it would remove before removing it. Rename and delete live behind each row's overflow.
- Search results are laid out per source. Every source is asked for its name matches and its recommendations separately and each answer appears as it lands, so a slow source no longer holds up the page and a failed one says so and can be retried on its own.
- Matches from every source merge into one MATCHES BY NAME list, ranked by the server, with a row of source pills to read them one source at a time.
- A refine card narrows what search loaded — by result kind, type, source, genre and A-Z — and its search field starts a new search.
- Catalogs can be narrowed. The title bar's filter button unfolds into a card of the facets that source actually declared, with removable chips above the rows so a filtered list never reads as unfiltered.
- A catalog made of shelves shows one row per kind, each arriving on its own, with VIEW ALL opening that kind in full.
- The playing track is marked with three bars beside its duration — moving while it plays, still while it is paused. Reduced motion stops them.
- A renderer's settings page now shows its host and version, and greys out values that cannot be edited.
- When the server declines to play a track it now says why — "Music folder /mnt/nas is not available", rather than the generic warning.
- The indexer status card shows the audio-analysis stage on its own.

### Changed
- Your own library is named and lettered like every other source, instead of being the unmarked default under three different hardcoded names.
- The Inspired block reads in its own voice: the name in the display face over a quiet eyebrow, a neutral wash behind the heading, and a tally on each source so three rows read as a preview of twenty.
- A shelf that cannot honour an active filter is left off the page rather than shown unfiltered beneath a filter chip.
- Search asks a source only for what it can answer, so a source with no recommendations of its own no longer holds an empty block open.
- Every list of rows now draws dividers, and the hairline starts where the row's words start so the artwork reads as one column.
- Placeholders take the shape of the rows they stand in for, so a list no longer shifts when its rows land.
- Every clickable control now shows the hand cursor on desktop and web, and sheet rows answer the pointer with a lift.
- Counts read "1 album" rather than "1 albums", and an unrolled container counts the whole collection rather than the page on screen.

### Fixed
- A multi-select no longer outlives the listing it was gathered from and acts on rows that are no longer on screen.
- Selecting a track no longer nudges its artwork sideways.
- An artist's subtitle trails off at the end of the row instead of running past it on a narrow screen.
- The crimson bloom behind Discover no longer ends in a visible line.
- A collection saved from the queue shows its tracks immediately instead of staying empty until the page is reopened, and its cover appears once the server has composed it.
- The collections invitation stays one row down to phone widths instead of growing tall enough to push the catalogs off screen.

## 0.7.0

### Changed
- The output list now follows the server live: outputs joining or leaving the network appear and disappear immediately, even while the picker sheet is open, so the picker's refresh button is gone. Against an older server the list still loads on connect and when the picker opens, exactly as before.
- When no output is available the cast icon stays on screen with a crossed badge and the picker says so outright, instead of the switcher silently disappearing while playback fails.

## 0.6.1

### Added
- The web player now runs the same first-run setup wizard as the app, minus the server-discovery step the browser doesn't need.

### Changed
- A server on several networks now shows up once in discovery, under its own name instead of once per network interface, and the app connects over the fastest reachable route. Older servers list exactly as before.
- Playback through the browser output now rides out brief connection drops and server address changes: the server picks its session back up when it returns, and playback left without a server stops on its own after a minute instead of running unattended.

### Fixed
- Skipping tracks quickly in the browser no longer marks the interrupted track as failed.
- The guided tour no longer starts in the web player.
- The "This browser" output no longer disappears while the setup wizard is running.
- Setup wizard steps share the same half-width column on tablets instead of each picking its own width.

## 0.6.0

### Added
- Choose where the music plays. The cast icon in the mini player and in Now Playing lists the outputs on your network — a machine wired to your DAC, another room, this device — and moves playback to the one you pick. Each output has its own settings behind a gear, applied without a restart.
- Play through the browser. Open the web player and it offers itself as an output, listed as "This browser".
- Test the sound from the output's own settings, and from the setup wizard, without restarting anything.
- Hand volume and power to an amplifier or receiver, per output, so the hardware you actually listen through takes the volume commands.
- Rescan for servers from the discovery screen instead of restarting the app when one doesn't show up.

Outputs appear once the server supports them; against an older server the app behaves exactly as it did before.

### Changed
- First-run setup is rebuilt around outputs and asks less: the questions come from the server, so each source and device asks only for what it needs. The server-name step is gone.
- The phone Now Playing header puts minimise on the left and the output on the right, and the output reads as one control — icon, state and name.
- The guided tour now runs on tablets too, and points out the output switcher.
- A search that never answers now gives up after ten seconds and says so, instead of spinning.

### Fixed
- An intermittent crash on startup and when reconnecting.
- The restart progress screen no longer stretches across a wide window.

## 0.5.2

### Added
- Retry a track that failed to play: the play button now sends play again
  instead of turning into a dead warning icon.
- Tracks the player couldn't play stay marked in the queue for the rest of the
  session, and the now-playing header says so — the mark clears once the track
  plays.

### Changed
- Every confirmation dialog now shares one presentation: bottom-anchored, and
  on tablets it stays inside the panel it belongs to and follows window
  resizes.

### Fixed
- Server discovery on Windows: a virtual network adapter refusing to join the
  multicast group aborted the whole scan, so the app jumped straight to manual
  address entry.
- The server update banner now re-checks after connecting to a different
  server instead of describing the one connected first.
- The playback error dialog now goes away when the error does — for example
  when another client skips the failing track.

## 0.5.1

### Changed
- Find Music: the search entry now stands out on the Discover screen, and the
  suggestion overlay reads more clearly — icons on every row and less prompt
  text while you type.
- Android now ships a single universal APK instead of per-ABI builds.

### Fixed
- Crash when clearing the playback queue.
- Duplicate entries when scanning for servers on the local network.

## 0.5.0

### Added
- Find Music: hybrid browse/search replacing the tabbed flow — explore source
  catalogs through art-backed category pages with breadcrumb navigation and
  infinite scrolling, or ask the AI and return to your results at any time.
- Redesigned AI search entry with an animated overlay, curated history and
  suggestion slots.
- Server updates from the app: an update banner in Settings → Server with a
  confirm dialog and install progress overlay.
- Windows x64 desktop build with an Inno Setup installer.
- Permanent latest-download links: every release also publishes version-less
  alias assets.

### Changed
- Catalog cards redesigned as 3:1 banners with framed art and source
  attribution.
- Faster catalog browsing: banner blur pre-baked, flatter banner heights on
  wide screens, brighter loading shimmer.
- Initial setup wizard now only runs when the server requests it.
- Haptic feedback disabled on desktop and web.
- Upgraded to Flutter 3.44 and Riverpod 3.4.

### Fixed
- Now-playing highlight for singles and loose tracks in the artist expansion.
- Spurious connection banner while browsing Find Music; catalog cards refresh
  once per session.

## 0.3.0

### Added
- AI-first Discover screen replacing the old top-bar search.
- Source attribution across the app: AI sections tinted by their source badge
  colour, and a "My Files" badge on local now-playing tracks.
- AI search on by default, with curated query history in the suggestion slots
  and expanded completion stubs (moods, genres, instruments).

### Changed
- Polished search result rows, Discover cards, the mini-player and navigation.
- Settings field descriptions now render inline markdown (links, italic, bold).
- Tablet: bottom sheets anchor to their panel and the discovery overlay
  survives window resizes.

### Fixed
- Mini-player play/pause button no longer dead; reuses the shared transport button.
- Now-playing prev/next disabled at the queue ends.
- Long full-width button labels truncate with an ellipsis.
- Loading shimmer matches the AI results layout.

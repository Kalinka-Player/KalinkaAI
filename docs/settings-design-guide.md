# Kalinka settings design guide

Settings use one fixed page title, a restrained dark header and directly accessible controls. This specification covers Settings, plugin settings and About, the expert settings list, change review, Download server logs and Output settings. All dimensions are Flutter logical pixels (dp); text sizes are before the system text scaler.

## Direction and rationale

Keep the current title in the fixed top bar so the first setting is visible immediately. Use the available browsing pane to decide whether navigation and the signal path fit beside the editor. Leave the app rail, player and queue in their usual positions.

Group related settings under a heading on one quiet surface. Preserve the hierarchy reported by the server or renderer, including unfamiliar fields. Offer shortcuts to existing controls without removing them from their original groups.

This direction applies UI/UX Pro Max's minimal, functional layout guidance and its priorities for contrast, native controls, consistent spacing, keyboard focus, touch targets, safe areas and text scaling. Local searches covered dark music-player settings, accessible configuration, navigation consistency and Flutter text scaling. Marketing layouts, suggested replacement fonts and palettes do not fit this established utility interface; retain Kalinka's bundled fonts and semantic palette.

This is the settings specification. The branded player/search bars and editorial music-browsing headings serve different purposes. `PageBanner` remains available for those browsing pages. Existing confirmation dialogs and bottom sheets retain their modal typography; they do not repeat an underlying page title within the same surface.

## Page structure and navigation

1. Place Back at the top left. The wide layout has a **Settings** heading over the sidebar and a page title over the content in the same bar. In the compact layout, put the parent menu between Back and Search and the page title immediately below the menu. Show only the connection dot at every width. Keep the server name in the accessible label and in General.
2. Optional secondary toolbar for page-specific controls, then the connection notice.
3. Open **Overview** from Settings. Use grouped tiles with icons. Source-specific shortcuts open **Music sources** directly. The output gear opens the chosen renderer.
4. Independently scrolling content, ending with 32dp breathing room. The host reserves space for the mini-player; content must not render underneath it.
5. Show **Revert** and **Apply** in the top bar while changes are staged. Keep `PendingChangesScope` above nested editors so changes remain accessible across settings sections. Move actions to a second line when space is tight.

   Both are round 40dp faces in 48dp targets, like Back. Revert is neutral (`surfaceElevated`, `borderDefault`, `textPrimary` undo glyph). Apply is amber like the staged rows: `statusPendingSurface` laid over `surfaceBase`, a 45% `statusPending` edge and a `statusPendingLight` glyph; while applying, a spinner takes the glyph's place and the label stays, so the bar does not reflow. Apply's glyph is always a check: beside undo, a restart arrow reads as reload, so what applying costs is said in the tooltip and the leave dialog instead. Each is named (14dp sans, 600) only while the title still fits on its line beside them; otherwise the title keeps the room and they show glyphs only. Tooltips and accessible names give the count and cost: *Apply 2 changes, restarts Kalinka*. When an issue blocks applying, Apply becomes **Review** (error glyph) and opens Check your changes; while applying both are inert. Whether they are named is judged on the wider of Apply and Review, so a change of state never flips it. Each first leaves the field being typed in, so its text is staged and the keyboard closes. In a field, the keyboard's Done keeps the value and closes the keyboard, and a number is staged as soon as it is one inside its bounds.

   Leaving Settings or a renderer's page with changes staged — Back, system Back, another rail destination, Settings opened over a renderer's page, or another output's gear in the picker — asks **Apply your changes?** in a `KalinkaDialog` with an amber `warning_amber` tile (`statusPending` tint, `statusPendingLight` glyph). It says what applying costs, lists up to six changes (an amber dot, then *where · setting*, e.g. *Qobuz · Email*; a collection's entries make one row) and then *and N more*, and offers **Discard** (neutral) and **Apply** (primary). Dismissing it stays on the page with the changes kept. Apply that the server holds back opens Check your changes instead of leaving; a renderer that refuses a value keeps its page open to say so.

Use sentence case for titles such as **Download server logs** and **Check your changes**. Plugin pages include the plugin name. **Audio output** shows the current renderer picker above its controls. On its subpages, show the renderer icon, name and connection status in a compact read-only row below the title. Omit the chevron and keep this row out of keyboard navigation. Users can switch renderers on **Audio output**, where the available subpages reflect the selected renderer.

Keep setting descriptions short, with requirements and special values beside the control. Optional `help_details` appears behind an info button beside the setting label. Use `SettingsHelpButton` in regular, expert and setup views, including read-only fields. It opens the shared dialog with the setting name, detailed text and a Close button. Keyboard dismissal returns focus to the info button; pointer dismissal leaves it idle. Hover and press brighten the icon without a filled background or ripple. Keyboard focus uses a 2dp primary outline. Missing or blank details show no button.

Wrap text, numeric and password entries in `AppKeyboardTextEntry` and sliders in `AppKeyboardSlider`, including in dialogs and setup forms. Enter starts text editing. Enter or Space starts slider adjustment. Until then, arrow keys move focus past either control. Escape returns to navigation and preserves normal staging and validation. Enter also finishes slider adjustment. Show a neutral focus outline and a short keyboard hint during keyboard navigation. Pointer editing and intentional autofocus stay direct. [Keyboard navigation](browsing-design-guide.md#keyboard-navigation)

Omit section descriptions that repeat the heading or visible controls. When a section needs a caption, place it 4dp below the heading and leave 10dp before the card, matching collection captions.

Sidebar, menu, Overview, list row and signal path selections change the content of the existing pane immediately. Keep the sidebar mounted and highlight the selected subpage. Reserve overlays for dialogs, change review and operations that block navigation.

With the sidebar visible, Back leaves Settings. In compact mode Back returns from a subpage to its parent at the previous scroll position, then to Overview and out of Settings. A direct shortcut from the player returns there until the user chooses another section. Apply the same rules to system Back and the top left button, including checks for unapplied edits. Keep the header outside the content scroll.

Renderer settings opens on a dashboard for the selected output. Keep the renderer picker above the settings column. Show the renderer name and connection status, with the backend, device, host and version available on hover or long press of the icon. Align the compact **Rename** button to the right edge of the settings cards when the name is writable. Give the picker highlight 12dp of padding around both the selector and Rename. Rename opens a centered Kalinka dialog with an edit icon, a persistent field label and a rounded input prefilled with the current name. Saving writes the name on its own and leaves other edits pending. Show the playback chain for the current, connected output. While stopped, show the idle source and configured output. During playback, show the reported signal stages. When both columns fit, align the vertical signal path with Device & speakers under the renderer picker. Both columns share one scroll area. Keep the scrollbar at the far right of the pane. Apply horizontal padding to the content inside the scroll view. Pin the path at the top of the viewport until the bottom of the settings reaches its lower edge. A path taller than the viewport scrolls with the settings so all stages remain reachable. In compact panes an expandable summary above the settings opens the path. Inset the diagram 16dp on both sides and turn at alternating edges. At enlarged text sizes use a single vertical path if two stages cannot fit side by side. Stage details wrap in full and assistive technology follows the signal from source to output. Give interactive stages a focus or hover treatment. Activation reveals the matching setting, including Room EQ and the crossover in Speaker configuration. An expert-only setting opens with its path already filtered. Source, decoded stream and dither are informational. Use sentence-case section headings. Group the reported controls under Device & speakers, Sound processing, DSD and Volume. Keep additional connected-device controls in their own group when present. Align the dashboard, Room EQ and Speaker configuration to the same page gutters and reserve enough space for enlarged text. In editable renderer rows, divide the content width equally between the title and description on the left and the field on the right. Stack them at full width in narrow panes, except a switch, which stays at the end of its label's line. Display-only rows use the full width. Present read-only format limits as output capabilities: an **Output limits** caption on its own line, with the capability chips wrapping on the lines below it. Keep renderer-specific sections accessible through their own editors. The speaker test targets the displayed renderer and requires pending changes to be applied or discarded first. **Audio output** places **Speaker configuration** between the output limits and Direct output. **Volume** groups the volume mode, ReplayGain, session start volume ceiling and the **Volume and power** amplifier or receiver mapping. Speaker configuration uses the Room EQ card headings on all layouts. The Channel mapping card routes the full-range left and right speakers independently. The Subwoofer switch shares a card with the crossover frequency. With the switch off, the subwoofer assignment reads **Disabled** and the frequency controls are dimmed. The subwoofer requires at least three PCM outputs. The output-count picker follows the device’s reported widths. An output with parametric EQ or a REW FIR filter exposes **Room EQ**, which includes the FIR profile selector when supported. Wide panes place the Headroom, FIR filter and EQ preset cards in one column to the right of the response graph. On compact screens they follow the band editor in the same order. The preset card stacks the picker, a crimson **Save preset** button and a neutral **Import REW** button with room between each control. Place **Bypass DSP** at the right of the first row inside Room EQ, above the graph and processing controls. Keep it out of the navigation bar. On compact screens the row scrolls with the controls. The switch bypasses FIR, PEQ and headroom adjustment together while retaining each setting. **Enable PEQ** stays at the top right of the graph and scrolls with it. Place switches to the right of their labels. The PEQ curve is crimson when active and gray when bypassed or disabled. Draw its numbered handles in white with crimson outlines. The **Automatic** and **Manual** Headroom chips use the text-only genre filter pill style. A bright outline marks the single selected mode. The Automatic explanation uses the 13dp settings caption. Automatic reserves headroom for FIR peaks and EQ boosts when the renderer supports independent headroom. Manual reveals **Gain** in dB with the limits reported by the renderer. Negative gain increases headroom. Positive gain uses it. Show the PEQ or bypass status above the choices. Align Room EQ card headings with the centre of a 48dp control, with 16dp side insets and 12dp below the content. Subdivide the horizontal dB grid between its five labeled lines according to plot height and retain the subtle response fill. During updates, a thin progress line overlays the bottom edge of the Room EQ header so the controls stay in place. The **FIR Convolution** selector carries its description behind its info button. On outputs that support import, **Import impulse WAV** accepts one file per sample rate and selects the named preset. The preset picker shows its available rates. On renderers with rate matching, explain how a supplied WAV overrides the converted filter for its rate. Show the reported FIR response as a dashed trace at the labeled preview rate. Distinguish the channels when their responses differ. The **Parametric bands** card sits below the graph. Tall, wide panes show each band’s shape icon, frequency, gain and Q. Phones and short panes use single-line chips with the band number, frequency and gain. Highlight the selected band number in crimson. Pair the response-shape icon with its name in the Add band menu and type selector. Low-pass and high-pass filters show their slope. Both orders have a cutoff frequency, with adjustable Q for 12 dB/octave. Their graph handles move horizontally. On a band card, hovering the icon shows its name. Follow graph selections in the strip and outline the selection in white. Place a plain **+** icon button at the end of the strip. Use a neutral highlight on hover and a highlight with a white outline on keyboard focus. Use the same **+** at the end of the chip row on compact layouts. The selected band’s settings share a card below the strip. Stack the three parameter sliders vertically on mobile. Frequency and Q use logarithmic scales and gain uses a linear scale. Dragging previews a change and releasing applies it. Put the parameter label on the left and the live value and 18dp pencil on the right of the same line. Let the value wrap at large text sizes. Tapping the heading opens precise entry when editable. Keep the range limits below each track. Double-tapping empty graph space adds a peak band. Graph details explain the preview rate, which defaults to 48 kHz before the renderer supplies a response. Presets apply to the EQ bands. Changing the preset, EQ switch or headroom setting writes directly to the renderer. Room EQ and Speaker configuration replace the dashboard in place. Releasing a graph handle or completing a band edit updates the current EQ on the renderer. **Save preset** stores a named copy for reuse.

![Speaker configuration on a stereo output with the two main speaker assignments available and the subwoofer disabled](images/speaker-configuration.png)

**Import REW** opens a centered Kalinka form for Generic EQ text exports. The file row identifies the channels it serves and shows the chosen filename. **Separate channel files** reveals individual left and right rows. The first file supplies an editable preset name. File and name errors appear beside their fields. The crimson **Import** action becomes available when the name and required files are ready. The form names the output that will select the preset.

Renderer settings opens with focus on the toolbar scope. Its controls stay
unhighlighted until navigation begins. The first arrow highlights Back, and
Tab enters the renderer controls. Covered Streamer controls leave keyboard
traversal until the renderer panel closes.

Use the shared `KalinkaBackButton`: a 40dp outlined circle in a 48dp target, matching filter controls, with neutral hover/press and a primary keyboard focus ring. This also applies to browsing, search and setup; the album view retains its separate treatment. See [Back buttons](../PALETTE.md#back-buttons) for exact states.

The player rail remains available beside Settings on wide windows. Use the remaining pane width after accounting for the queue or Now Playing. Show the settings sidebar when at least 642dp wide and 540dp high, with room for text at the current scale. Keep the active item in view. Below that threshold, move the same choices into the breadcrumb menu. The phone server menu still opens Settings. Preserve the current editor, staged changes and focus through resizes.

Use the same ordered destinations for the sidebar, compact menu and Overview tiles. Give each setting one primary location. Show an update indicator next to the relevant section. Mark the selected item visually and expose its selection to assistive technology.

Show indented links under the active section only. For example, Audio output lists Speaker configuration and Room EQ when the renderer supports them. Highlight the active child and keep it in view. On wide screens the parent breadcrumb opens its main page. On compact screens Back opens the parent. Tapping the stacked heading opens a scrollable Settings sheet with the same groups and a check beside the active page.

Overview tiles show the hand cursor on hover. Overview uses two equal columns. For odd counts, give the first tile the full width and pair the rest. With all five Streamer destinations available, General sits above two pairs. Four tiles form two pairs. Match the height of each pair to its taller tile. Stack the icon above the text inside narrow tiles. Below 310dp of usable width at normal text size, or the equivalent at larger text sizes, use a single column.

When an update is available, show the crimson system update icon beside the connection indicator at every width. Give the icon its own 48dp target that opens Settings directly. The connection indicator still opens the server menu. Describe streamer updates, plugin updates or both in the shortcut’s tooltip and accessible name.

Place a crimson update dot just above the upper-right corner of **Settings** on Home, in the navigation rail and in the server menu. Anchor it to the gear in the icon-only rail. On phones, put the badged Settings entry first in the scrollable source strip. Keep the label, accessible update description and keyboard focus treatment on each Settings entry.

On Android, Linux desktop, Windows and macOS, a newer controller app has its own notice at the top of Home. The web UI and the flutter-pi display receive their software through the streamer and show only streamer and plugin updates, including in preview mode. Show the available version when known and give the update action and dismiss button separate touch targets. Dismissal applies to that release on that device. Keep the action beside the installed app version in the server menu. Playback and browsing remain available throughout.

About is a labelled icon button in a plugin's title bar. Revert and Apply come before it while changes are staged. Install and Uninstall belong beside the plugin status in the scrolling introduction. Keep Expert settings at the end of the navigation list, including when editing a renderer.

## Colours and surfaces

Read these values from `KalinkaColors`, never duplicate hex literals in a screen.

| Role | Token | Value |
| --- | --- | --- |
| Page canvas | `background` | `#080808` |
| Fixed settings header | `surfaceBase` | `#0E0E0E` |
| Cards | `surfaceRaised` | `#151513` |
| Dialogs, popovers and bottom sheets (Connect reference) | `surfaceDialog` | `#151513` |
| Inputs | `surfaceInput` | `#171715` |
| Unselected pills / raised controls | `surfaceElevated` | `#1C1C1A` |
| Header-button hover / press | `surfaceOverlay` | `#222220` |
| Titles, values, Back, focus outline | `textPrimary` | `#FAF5F0` |
| Descriptions, captions, sidebar categories | `textSecondary` | `#A3A3A3` |
| Low-emphasis supporting text | `textMuted` | `#858585` |
| Card and row divider | `borderSubtle` | `#11FFFFFF` (white, 6.67% opacity) |
| Input borders | `borderDefault` | `#323235` |
| Switch track when on (thumb `textPrimary`) | `accent` | `#C2394B` |
| Switch when off: thumb `textSecondary` on a `surfaceElevated` track edged in `borderDefault`; disabled, either state at reduced opacity, the thumb still visible | `textSecondary` | `#A3A3A3` |
| Online dot | `statusOnline` | `#3D8A58` |
| Connecting/reconnecting dot | `statusPending` | `#C8943A` |
| Offline dot | `statusOffline` | `#858585` |
| Plugin error text and icon | `statusError` | `#E86A6A` |
| Online badge text on tinted fill | `statusOnlineLight` | `#5FB07E` |
| Pending badge text on tinted fill | `statusPendingLight` | `#E8B86A` |

Use the opaque page background in the header. Leave the bottom of the header and the space between settings and the signal path clear. Only the selected sidebar destination has a crimson left edge. Give each settings group one raised surface with inset row dividers. Expandable sections use a trailing crimson chevron. When open, lift the surface and draw a narrow crimson indicator over the left edge. Keep the text in place when either this indicator or the amber pending-change indicator appears.

Dialogs and bottom sheets share Connect's neutral `surfaceDialog` background, including plugin editors, option pickers and confirmations. Keep Material surface tint transparent. Their X uses the shared `OverlayCloseButton`: the filter dialog's 34dp outlined circle, 18dp primary icon and 48dp target. Hover/press use a neutral fill and brighter ring; keyboard focus uses a primary ring. See [dialog and sheet chrome](../PALETTE.md#dialogs-and-bottom-sheets) for the exact states. Preserve the kiosk output panel's dedicated controls.

Sheets remain bottom sheets on phones. On desktop/tablet windows they become centered dialogs without a beak, with a 60% black scrim behind them. All dialogs opened from settings, including Drives & Shares’ **+** form, center in the **whole window**, as do confirmations and notices. Cap settings dialogs at the shared settings content width, `kKalinkaContentMaxWidth` (560dp), using `dialogMaxWidth` for adaptive editors and pickers. Compact forms and confirmations retain their narrower 460dp cap. Only output selector, Filters and Connect use beaked dialogs, with no background dimming. Use the whole window's usable dimensions (width at least 720dp and greater than the 640dp sheet cap, height at least 480dp), even for a narrow settings or player pane. Short landscape phones keep sheets and their dimmed background. Use the shared helpers so positioning avoids screen edges and keyboards, outside tap/Escape dismiss, and staged edits survive crossing the breakpoint. References to sheets below describe their content and phone presentation; their wide presentation defaults to a centered, dimmed dialog.

Measured sRGB contrast: primary/secondary text on the header is **17.82:1 / 7.65:1**; on cards it is **16.88:1 / 7.25:1**. Muted text on a card is **4.95:1**. Keep normal text at least 4.5:1 and meaningful icons at least 3:1. Do not use the base green as small text on cards (4.33:1); use the brighter status text token on its intended tinted surface. Recheck the composed colour when introducing any tint or opacity.

## Typography

Use the bundled IBM Plex families. System text scaling is respected, not clamped. Where a line height is not specified below, preserve the font's natural metrics and let the row grow.

| Element | Family | Size / weight | Line height / tracking |
| --- | --- | --- | --- |
| Wide page title | Playfair Display | 23–30 / 500 | 1.25 line height |
| Wide Settings heading | Playfair Display | 23–26 / 500 | 1.2 line height |
| Compact parent menu | IBM Plex Sans | 16 / 400 | One line |
| Compact page title | Playfair Display | 20–24 / 500 | 1.25 line height |
| Page introduction | IBM Plex Sans | 14 / 400 | 21dp |
| Setting label or action | IBM Plex Sans | 16 / 500 | Natural; −0.1dp tracking |
| Help, caption and metadata | IBM Plex Sans | 13 / 500 | Natural; no added tracking |
| Inline plugin status | IBM Plex Sans | 13 / 500 | 18.2dp; sentence case; no added tracking |
| Main pane section heading | IBM Plex Sans | 21 / 600 | 1.3 line height, −0.35dp tracking |
| Sidebar destination | IBM Plex Sans | 15 / 400 | 500 when selected |
| Server name in identity card | Playfair Display | 24 / 500 | Natural; no added tracking |
| Server address | IBM Plex Sans | 16 / 400 | Natural; inherited −0.1dp tracking |

Use the bundled fonts through `KalinkaFonts`. Use `KalinkaTextStyles.settingsHeading` for section titles in the main pane. Use sentence case and preserve the spelling of names and acronyms supplied by plugins. Sidebar and compact menu categories keep the uppercase `sectionHeaderMuted` style. Use `trayRowLabel` and `trayRowSublabel` for controls.

## Geometry and spacing

**Customise Home** follows the same fixed header, typography and page gutters. With no pins, it shows one-tap pinning instructions and source tiles. With pins, its introduction explains drag reorder and tapping a name to change it on Home, then notes that search, collections and sources stay in place. Use `settingsDescription`, 20dp vertical padding and a full-width `borderSubtle` separator. Rows contain the editable Home name, source/filter metadata, preview preference, drag handle and round 48dp preview/unpin buttons. Preview content stays on Home. The anchored picker offers Automatic / Small preview / Large preview / Shortcut only with geometric illustrations, a crimson outline and checkmark on the current choice, immediate saving and the existing three-second idle dismissal. It uses four columns when they fit, two on narrower panes, and one at large text sizes. Tapping a name opens a centered optional-name editor; an empty name restores the original. Unpin uses a centered Cancel / Unpin confirmation. All dialogs use the whole window and dimmed backdrop. See [Customise Home](../PALETTE.md#customise-home) and [adaptive Home previews](home-catalogs.md).

| Element | Specification |
| --- | --- |
| Settings header | Share the catalogue toolbar height, 52dp at normal text size. Keep Back in the first row when actions wrap. |
| Header padding | Place the Back target 6dp from the left and 2dp from the top inside the safe area at normal text size. Leave 12dp before compact breadcrumbs. Wide content titles align to the settings gutter. |
| Back/action target | At least 48 × 48dp; icon 22dp |
| Back-to-title gap | 8dp |
| Title-to-optional-action gap | 8dp |
| Revert / Apply | 40dp faces in 48dp targets; icon 18dp; named: 12dp before the icon, 6dp icon/label gap, 16dp after, 8dp between |
| Space before connection dot | 12dp |
| Connection dot | 8 × 8dp, centred in the same 42 × 48dp space as My Library. Keep Search directly before it. |
| Back shape / focus | 40dp circle; 2dp primary-colour focus outline |
| Other header button corners / focus | Radius 8dp; 2dp primary-colour focus outline |
| Page gutter | 23dp on both sides of the settings pane, matching the distance from the outside of the connection dot to the edge of the pane |
| Secondary toolbar | Page gutter horizontally; 8dp vertically; 12dp between items, 8dp between wrapped runs |
| Scrolling introduction | Page gutter horizontally; 20dp above and below |
| Status/actions-to-description | 12dp |
| Status/detail wrap | 8dp horizontal, 4dp vertical |
| Section heading inset | Page gutter; 20dp above, 10dp below |
| Source/device catalog grouping | First group 24dp below header; later groups 36dp above; 8dp below label |
| Settings group | Radius 11dp, inset dividers, 12dp bottom margin |
| Standard setting row | 16dp horizontal, 12dp vertical padding; flexible height |
| Vertical field control | 10dp below its label/help block |
| Switch | `SettingsToggle`, 42 × 24dp, everywhere settings draw one, Room EQ, Speaker configuration and dialogs included; at the end of its label's line |
| Download server logs | Centered dialog with 24dp padding and a 460dp width cap |
| End of scrolling content | 32dp |

The compact header keeps a 48dp Back target at a fixed 6dp inset. Leave 12dp before the breadcrumb on both top-level pages and subpages. Body sections align to the page gutter.

Size each section using the **actual pane width**. Read the gutter below `ConfigurationAppearance`. Keep Back, Search and the connection dot on the first row even when the title wraps. Place other actions before Search or on the next line when space runs out.

Standalone panels such as Customise Home retain a 20dp phone gutter and a 25dp tablet gutter, increasing on wide panels to centre the content at a maximum of 560dp (`kKalinkaContentMaxWidth`). Setup screens including server discovery, Bluetooth and hotspot setup share one centred 600dp column with 20dp sides.

## Plugin identity, status and description

In **Music sources** and **HiFi control**, give each group one raised surface with inset dividers. Centre the artwork beside the name, description and live details. Right-align publisher and maturity tags, status and actions. Put the status immediately before the crimson chevron on installed rows. Available plugins end in a neutral **+ Install** button. Tapping the rest of the row still opens About. When space is tight, wrap the badges and actions below the description and keep them aligned to the right.

On Settings and About pages, keep the single fixed page title. Start the scrolling introduction with the plugin's status and live summary, followed by its description after 12dp. About's compatibility information follows the description. Install/Uninstall stays alongside the status where space permits and moves below it on narrow layouts. Enabled and other controls follow the introduction, separate from the read-only live state.

Use sentence-case **Ready**, **Warning**, **Error**, **Disabled**, and operation labels as unboxed text, with a 16dp icon and a 6dp icon/text gap. Ready uses a check icon and `statusOnlineLight`; Warning uses a warning icon and `statusPendingLight`; Error uses an error icon and `statusError`; inactive states use `textSecondary`. The text and icon communicate state without relying on colour. Publisher tags remain visually distinct from operating status.

Keep a backend message with its status. An Error/Warning with an explanation gets 12dp padding, a 2dp left rule in the status colour and a 7% status-colour background; place the message 8dp below the status line using 14dp/21dp primary text. Preserve backend wording and inline formatting. Show this message once, including when the plugin has no editable settings; do not repeat it in the fields card. A return to Ready removes the obsolete error. Plugin pages expose a contextual status label to assistive technology; errors and operations can announce updates without moving focus.

## Plugin settings

A plugin's settings follow its introduction and controls as labelled cards, with nothing folded away. Each collection, each section and each run of fields opened by a heading takes a card under a section label, the collection's help as a caption under its label; fields before any of these share an unlabelled first card. The server sets the order: a collection follows the field it is placed after, a section comes before the field it is placed before. A section with a switch of its own starts its card with that switch, and its other rows dim while it is off. A nested section uses the same heading style. Omit its heading when it only groups other sections. A status field reads as a line under the help of the setting before it, never as a row of its own.

A collection lists one row per entry: a 36dp icon tile, where the entry points, and its kind beneath. A row opens the entry in a sheet. The status the server reports for the collection follows the rows, and the card ends with one compact neutral button per kind of entry (**Folder on the server**, **Network share**), or a single **Add** where there is one kind; a long label is cut at large text rather than overflowing. A button opens the sheet for that kind, titled with it and describing it, so the sheet never asks for the kind again. The form's first group has no heading, as the sheet's title already introduces it.

Temporarily hide the **Choose a folder on the server** button in all settings, regardless of server capabilities, while server folder browsing is broken. Keep manual path entry and server-provided suggestions available. Retain the folder picker implementation for later repair.

## Settings destinations

Listening follows the music from its source through the queue to the output and amplifier. Streamer covers the connected machine, its peripherals, software, diagnostics and power controls.

| Group | Page | Contents and availability |
| --- | --- | --- |
| Listening | Music sources | Library and streaming plugins, with links to installed sources |
| Listening | Playback queue | Keep playing and other controls supplied in `base_config.queue`. Omit when empty |
| Listening | Audio output | Renderer picker, signal path, speakers, Room EQ and output controls when supported |
| Listening | HiFi control | Amplifier and receiver plugins, with links to installed controls |
| Streamer | General | Streamer details, time zone, additional server sections, local display preferences when available, software updates and diagnostics |
| Streamer | Network | Ethernet and Wi-Fi connections, automatic or fixed IP addresses where supported, saved networks, Wi-Fi region and streamer names |
| Streamer | Drives & shares | Storage preferences followed by the live drive and share list. Show whichever the server supports |
| Streamer | Power & restart | Restart Kalinka, then hardware restart, shutdown and inactivity timer when offered by Supervisor |
| Streamer | Expert settings | Search the active target's full list of fields |

Keep staged changes across sections. Route future server groups to General and preserve their help, nested groups and collections. The display's local preferences are independent of the server's expert screen settings, including screen rotation.

**Drives & shares** places `base_config.storage` controls such as **Mount USB drives automatically** and **Show drives as a source** above the devices. Keep any collections that an older server supplies. Only start discovery and device polling with a supported live listing. When mounting is available, keep **Add network share** as the last row under **Found on your network**, including during a scan and when no shares are found.

**Expert settings** is the last navigation entry. Inside Audio output it targets that renderer. Elsewhere it targets the streamer. Opening it leaves the normal controls and pending edits intact. There is no persistent mode switch.

Use the same searchable field list for both targets. In wide panes, put the name, selectable path and help on the left. Leave 28–44dp between the columns. Reserve about 40% of the remaining width for the control, with switches aligned to the right edge. Stack inputs below the path in compact panes and keep switches beside their labels. Paths and values appear in place as each row scrolls into view. Keep the pending-change indicator on staged rows. Top-bar Search (Ctrl/Cmd+K) finds ordinary pages, section headings, plugin names, collections and control labels. Show the location under each result and open the owning page or nested editor. Once the layout settles, scroll the matching control into view and briefly outline it. Wait for the EQ preset to load before positioning the selected card. Keep **Expert settings** as a destination. Search for raw paths and expert-only fields inside that editor. Never index configured values. When adding custom controls outside the schema, include their titles and availability rules in the Settings index.

## General and Network

Display the streamer name prominently in the details card. Place the compact **Rename** button inside the card, aligned with the top of the streamer name and inset 16dp from the right. Keep the full row below available for the server address. At large text sizes the action can wrap to its own line. **Done** in the name editor stages the change. Cancel and Back discard the draft. Apply follows the existing settings flow. Fields marked `applies_live` save without restarting Core; mixed changes still use the restart flow. Renaming the streamer can interrupt AirPlay receivers that inherit its name, as the server-provided help explains. Settings reads refresh the connected server's saved label without changing its address or reconnecting.

The address has 16dp side padding, a 4dp label/value gap and 20dp bottom padding. The metadata area has 16dp padding, 8dp between details and 16dp between label/value columns. At less than `280 × textScaler.scale(1)` available width, each detail stacks its label above its value with a 4dp gap. Do not truncate an address or status.

In **General**, show **Software updates** when version information or automatic update settings are available. Put the system update indicator on General in the sidebar, menu and Overview. **Diagnostics** includes the log export, the Supervisor dashboard link where a browser is available, and the WebAssembly setting on web.

**Download server logs** opens a dialog over General. Offer the last hour, 24 hours (default) or seven days. Show **Include local renderer logs** only when the server can supply them. Put the toggle on the right, off by default, and let the whole row switch it. Explain what the archive may contain and when it expires. Keep progress, cancellation, download, sharing where supported and discard in that dialog. Closing it leaves a running export available when reopened.

**Network** appears only for a box with a supervisor. It opens a **Network** page built around the box’s interfaces, with no description under the title. A box still on its setup hotspot gets the setup panel instead, nearby networks and all.

The first card shows one row per active connection, Ethernet first. Each row has a 30dp Wi-Fi or Ethernet icon, the network’s name (or **Ethernet**) a size up and semibold, a status-online dot with **Connected**, and the interface and IP address with a copy button. A box whose supervisor cannot list its interfaces shows the one connection its status names. The **Local address** row shows the `.local` name, a copy button and the same **Rename** action as General when supported. After renaming, refresh General and keep any staged edits.

Settings search lists **IP configuration** separately for each interface shown on the page. Searching for **static IP** or **DHCP** and choosing a result scrolls to and highlights that row. Opening search must leave Wi-Fi scans and address changes to the user. Keep IP addresses, network names and other current values out of the index.

**Ethernet** has a **Connection** row (**Connected** or **Not connected**; the address is in the first card) and an **IP configuration** row. **Wi-Fi** has the **Enable Wi-Fi** switch, then, while Wi-Fi is on, **Network** (the network it is on, opening the picker), **IP configuration**, **Wi-Fi region** with its explanation under the country, and **Saved networks** with their count. Rows carry no leading icons. The switch turns Wi-Fi off only when the app reaches the box over Ethernet, after a dialog saying who loses it; otherwise it is disabled with **To switch it off, reach the streamer over Ethernet.** under it. The **Wi-Fi region** row opens the same searchable country picker in Settings and setup. It uses the time zone picker’s centered dialog on wide screens and bottom sheet on phones. Search accepts country names and two-letter codes.

Nearby networks show only in the picker sheet, **CHOOSE A WI-FI NETWORK**, which only the **Network** row opens. It looks for networks as it opens and has a refresh button beside its close button. While it looks, a 2dp progress line runs under the header, and the networks the last look found stay listed and open to choose, as the box forgets them when a new look starts; **Connect** waits for the look to finish. The network in use comes first with a status-online check, then saved networks, then the rest by signal, each named once. A row shows signal bars and a lock for a secured network; a network type the box cannot join is dimmed with no chevron. **Join another network…** ends the list. Choosing a network asks for its password under **JOIN A WI-FI NETWORK**, the network’s name as the summary, and the sheet then follows the join to its end. **SAVED NETWORKS** lists what the box joins by itself, each with **Forget** behind a confirmation, except the one in use.

**IP configuration** opens a sheet titled for the interface (**WI-FI IP CONFIGURATION**) with **Automatic** and **Fixed address** pills. Fixed address shows the IP address, a subnet mask picker, the gateway and two DNS servers, filled from what the interface holds now. The hint under the form says what a missing gateway or DNS server costs, or that the streamer goes back to its current settings when the app cannot reach it at the new address. Ethernet with no cable opens too: its settings are saved at once and used when a cable is connected, which a toast confirms. Apply closes the sheet once the box takes the change; a refusal stays in the sheet under the form. While a change is under way its row reads **Moving to …** and no row opens; the outcome arrives as a toast. Wi-Fi’s row reads **Join a network first** until it is on one. IP configuration appears only for a box whose supervisor can change its addresses.

**This display** appears in General on supported screens. Introduce the card with “These preferences apply only to this screen.” Changes save immediately on that client. Show the section on a kiosk launch (`KALINKA_KIOSK`, `displayPreferencesAvailableProvider`), including flutter-pi. Outside kiosk mode use the platform clock and keyboard and disable pixel shift. The local flutter-pi screen also omits the external dashboard link from Diagnostics.

On the streamer's enabled display or an explicit kiosk launch, show two dropdowns first. **Return to now playing** offers 15 s, 30 s, 1 min and 2 min, and defaults to 30 s. **Blank screen after** offers Off, 5 min, 10 min, 15 min and 30 min, and defaults to 5 min. Place each dropdown beside its label and help. Use the anchored neutral Bluetooth menu style. Store seconds, with 0 for Off. Show backlight capability beside the blanking setting. Blanking applies while paused or stopped. Touch, keyboard input or resumed playback wakes the display and consumes the waking input.

![This display's settings on a 1024 × 600 local kiosk](images/display-settings.png)

Display the supervisor status exactly as the backend returns it; do not parse a version or infer health from “Installed”. Package updates show the components the backend identifies as changed. Sound-card controls belong in Output settings. Device automation belongs in the expert list.

**Time format** follows the timeouts, or comes first without them. It offers
**12hr** and **24hr** as two connected segments (`SettingsEnumPills`), each as
wide as the longer label, beside the label and help. Below
`300 × textScaler.scale(1)` of row width they move under the label, still at
that width. The platform's preference is selected until one is chosen;
flutter-pi reports none, so a streamer's display starts on 12-hour whatever its
time zone. Save the choice to this device's SharedPreferences
(`Kalinka.display.use24HourClock`) and apply it to every time the app shows,
the Now Playing clock included, as `MediaQuery.alwaysUse24HourFormat`.

**Now Playing shows** follows Time format, on servers that send levels
(`meterStylesProvider`). It is a dropdown beside its label and help: **Cover**,
then each meter style the server can feed (**Spectrum** only where it sends the
spectrum). Save the choice to this device's SharedPreferences
(`Kalinka.display.meters`), with Cover saved as no preference. The display
changes it as well: a tap on the cover or the meters, or the meters button
beside the output pill, moves to the next style. Because the display itself
offers that, the choice is the one exception to the rule above: it applies to
Now Playing wherever this device opens it, kiosk launch or not.

**Pixel shift** is on by default. It moves the Now Playing
foreground a few pixels once a minute. Switching it off returns the foreground
to its original position immediately and saves the preference for this device.

Default **On-screen keyboard** on for Kalinka's
Flutter Pi launcher (`localDisplayKioskProvider`), and off on other kiosk
launches. Use that default only when no preference is saved; an explicit on or
off always wins. Off a kiosk launch the keyboard is always off.
Save immediately
to this device's SharedPreferences (`Kalinka.client.onScreenKeyboard`), independent
of server connections, display capability and staged server settings. Switching it
off restores platform input. Keyboard labels, previews and pickers use Kalinka's
existing IBM Plex Sans; do not bundle additional keyboard fonts.
The keyboard uses neutral Kalinka surfaces and labels;
the setting's enabled switch carries the crimson fill. Float the keyboard over
the whole app Navigator, centered at the bottom, with no full-width strip behind
it. Keep the catalogue and rail painted and interactive beside it. Settings
pages, sheets and dialogs reserve the keyboard inset once so the active field
and its contents stay visible while editing.
Keep the whole panel within 37% of the window height (260dp at most),
including the bottom safe area. Derive its width from the available key height
and the standard four-row, ten-column letter layout, allowing character keys up
to twice as wide as they are tall. Include the 4dp column gaps and toolbar in
that width; cap it at the available window width and 900dp. Center the panel and
its surface together so
there are no empty side bands. At 1024×600 the English layout is 900×222, with
48dp-tall letter keys and 378dp above it. Use clearly visible 6dp gaps between
rows. Keep Hide in a 52dp side column in landscape and in a 48dp toolbar above
the keys in portrait. The grid has one action key matching the field, such as
Done, Search or Next. Numeric and multiline layouts use the toolbar for that
action so the number keys and line break remain available. Preserve keypad
state on rotation. Use 24dp IBM Plex Sans character labels. A warm-white outline
marks the remote target. Activating a key briefly brightens its face.
Use the neutral sheet surface with rounded top corners. Slide up in 180ms and
down in 140ms without a backdrop or dismiss barrier. First let the phone or
tablet mini-player slide out; restore it only once the keyboard has closed.
This applies to catalogue text filters as well as main search and settings.
Skip both transitions with reduced motion, and do not wait for a bar that is
already hidden. Keep the catalogue and its results interactive above the keys.
Keep the field's focus while tapping keys or opening accent/language menus;
preserve the active field, draft and selection when resizing moves a catalogue
search between its toolbar and narrow-screen row. Resizing must not reopen a
keyboard the user has dismissed. Preserve formatters,
password masking, selection and field submit actions. Provide Hide and an explicit
Done/Search/Next action even on numeric layouts. Touches count as local kiosk
activity, and the blanking host covers both the app and keyboard.

Long-press accents use compact horizontal rows of at least 48dp character buttons,
wrapping on narrow screens without a scrollbar. Keep uppercase alternatives and
the field's selection intact. Outside tap or Escape dismisses the choices without
inserting a character; Escape leaves the keyboard open while a picker is showing.

Place an outlined globe key immediately beside Space. A tap opens a language
grid with all 16 layouts: four columns on smaller panes and five when the picker
is at least 800dp wide. Keep at least 48dp targets and 8dp gaps. Mark the current
layout with a check and neutral outline. The picker can extend above the keyboard
without enlarging it or dimming the app; retain field focus and selection. It
reflows when the window resizes. Use full language names normally, and short
language codes on narrow panes where names would break across lines. Large text
can reduce the column count to keep the codes readable; full names remain in
tooltips and accessibility labels. Never use a scrolling list. A
selection applies immediately; X, outside tap or Escape cancels it. Holding
Space remains an alternative way to open the same grid.

## Responsive layout and interaction

- Page titles use up to two lines. In compact layouts, show the immediate parent with the menu chevron above the serif title, such as **Audio output** above **Room EQ**. Truncate long names and expose the full trail in the tooltip.
- `SettingsPageIntro` stacks status and action below 320dp of **content width**, or when 14dp text scales above 18.2dp (1.3×). Otherwise status expands beside the action. Descriptions always use the full intro width.
- Reserve space for Back, Search and the connection dot. Right-align controls and use the second line for pending actions when necessary.
- Use native `IconButton`/`TextButton` for header/toolbar actions, with a visible keyboard focus outline. Keep visual bounds stable on focus, hover and press. Button tooltips name the action; decorative icons are excluded from semantics.
- Mark the page title as a semantic header. Give the connection dot a readable status tooltip and an accessible label containing the current server name and status. Colour alone is insufficient. The dot is not a button.
- Keep destructive confirmation and pending-change behaviour intact. Layout changes must not initiate a restart, update, download or power-off.
- Respect safe areas and the host's mini-player allocation. Lists scroll within the remaining height. Avoid placing fixed elements over the list.
- Only the outer Settings panel uses `kSlideInPanelDuration` (320ms, cubic 0.4/0/0.2/1). Skip the slide when the system disables animations or the user switches to Settings from the rail or Customise Home. Section and subpage changes have no slide animation.

## Implementation and verification

Use `SettingsWorkspace`, `SettingsPane`, `SettingsTopBar` and `SettingsPageIntro` across editors. `ConfigurationAppearance` supplies shared gutters and section spacing. The common `SlideInPanel` owns Back and transitions.

For changes to this system, check 375dp phone, narrow 320dp, landscape and tablet-panel layouts; normal, 2× and large system text; reduced motion; long plugin/device names; connected and disconnected states; keyboard Back and About; and pending edits on return. Verify the logs options/prepare/save flow and renderer Expert settings still work. Review actual rendered screens with bundled fonts in addition to widget assertions. These checks validate the changed settings surfaces; they are not a claim of an app-wide accessibility audit.

Reference: [UI/UX Pro Max skill](../../../.codex/skills/ui-ux-pro-max/SKILL.md), especially its `references/pro-rules.md` and accessibility, interaction and typography priorities. The repository tokens and shared widgets are the implementation source of truth; update this document with them when the design changes.


## Receiver connections

Mobile **Connect** belongs in the existing music-source strip. Wide layouts
show one **Connect** button with the same icon in the sidebar, opening a compact
anchored popup with the same content as Home's Connect. Collections follows the
last music source, then a subtle divider and Connect, without a CONNECT section
heading. Keep the Connect button even with only one enabled receiver.
Show installed, enabled receivers only, independently of
catalog availability. There is no dedicated Bluetooth header action, large
Home connection row, or duplicated renderer picker. Enable/disable stays in
plugin Settings.

The sidebar popup has a small pointer toward the centre of its Connect button,
drawn as part of the same neutral surface and border. Keep the popup within the
screen and move the pointer along its edge when height requires shifting it.
Reveal it from the button outward over 180ms with an ease-out curve and subtle
fade, matching More's shelf; clip the reveal so the content never compresses or
reflows. Closing takes 120ms and can be interrupted by reopening. Reduced motion
shows and hides it immediately. Preserve outside-tap and Escape dismissal and
return keyboard focus to Connect after keyboard dismissal. Pointer dismissal
clears its focus. Connect's grey highlight follows the popup's open state only;
hover and restored keyboard focus do not fill it, and keyboard focus uses a
separate outline.

The compact sheet shows actual receiver names and sessions. Bluetooth renders
**Bluetooth · Pair new**, followed by a separate Paired devices group; no expansion or
separate audio-permission switch. Pair new uses the shared compact primary
`KalinkaButton`, with its berry fill and pill shape. Pair opens the backend's two-minute Just Works
window. The sender may show its normal pairing prompt, but Kalinka needs no
comparison code or second approval. The backend countdown appears beside Bluetooth while pairing is open. A compact
Stop pairing action sits beside it. The countdown uses a monotonic deadline per
window and ticks at each second boundary between backend updates. Delayed
snapshots do not extend the window or restart the tick phase. Closing the sheet
leaves pairing running.
Successful pairing grants audio access automatically. Device rows show an icon, name and Paired/Connected status, with a green dot
for connected audio. Each row has a vertical ellipsis menu with **Disconnect** for an
audio session and **Forget** for the bond. Use a generic device icon until the
server supplies a device type. Forget requires confirmation: it removes shared setup
pairing too, keeps Wi-Fi configuration and requires re-pairing. Leave 16dp before
the paired-device label and 8dp before its rows. Align a custom receiver name
under the receiver title, keeping it separate from the devices. Device names
wrap at large text sizes.
Use `KalinkaDialog` and shared buttons: centered in the whole window with a dimmed background at every width. Cancel is neutral and gets
initial keyboard focus. Forget uses the berry action style. Keep the message
short: "Removes the Bluetooth pairing. Pair again to reconnect."

Separate the panel introduction from the first receiver by 20dp, and put 20dp
on either side of the divider between receivers. Receiver failures, failed
actions and inventory errors use the shared `FailureNote`, with an error icon,
readable wrapped text and live-region semantics, 12dp below the related controls.
Show the backend error once instead of repeating a generic unavailable line.
Keep any reported paired devices visible and respect the backend's action
availability even when the module reports an error. An unavailable backend can
return an empty peer list without deleting its bonds: show **No paired devices**
in `textMuted` only when the receiver is ready and inventory is available.
Hide that empty-state message during errors, startup and shutdown. AirPlay's
password status is shown only while its receiver state is available and ready.

The generic app-wide approval host remains available for controllers which
actually publish a pending request. It preserves supplied comparison codes,
explicit decisions and backend cancellation/expiry, including when the panel
is closed. The current Just Works controller publishes no such requests.
Commands are never automatically replayed after a timeout.

AirPlay is one row with its icon, title and password status. Without a password,
show **No password required**. When reveal is allowed, show **Password required -
click to reveal** with a downward chevron. Tapping the row reveals the password
in large monospace text directly below it. Tapping again hides it. Do not add
instructions or a separate Show password button. Keep custom receiver names
visible. Unavailable receivers must not offer a reveal action.
Password application uses the existing secret setting; its help warns that
applying it restarts AirPlay and ends its session. Revealed text is discarded
and pending reveals are invalidated as soon as closing starts, including when
the exit animation is interrupted by reopening. Also discard it on
backgrounding, lost availability or removal of the password. These
surfaces reuse the existing theme, text styles and responsive spacing.

Receiver operations use a spinner in the existing control bounds. AirPlay replaces
its password chevron while fetching. Bluetooth replaces the affected device's
ellipsis during Disconnect or Forget. Pairing uses the Pair new or Stop pairing
control's space. Loading indicators must not add a row or change the panel size.

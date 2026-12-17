# Kalinka browsing and navigation design guide

Kalinka uses one browsing model across phones, tablets and desktops. Opening an item shows its page, explicit playback actions control the queue, and Back restores the previous visit. Larger screens use a bounded player panel and adapt the browsing content through artwork grids, metadata columns and multiple compact items per row.

This is the implementation specification for the agreed redesign. The interaction rules and page responsibilities below are the target behavior. Dimensions marked as starting values need validation in rendered Flutter layouts before becoming shared tokens. The [implementation status](#implementation-status) section records what has landed.

Use [PALETTE.md](../PALETTE.md) for colours, typography and Home controls, [the settings guide](settings-design-guide.md) for Settings and Customise Home, and [the Home catalog contract](home-catalogs.md) for capabilities, pins and persistence. This guide supersedes the earlier prototype's navigation and fixed split-layout assumptions. Existing pin formats, source capabilities and settings behavior remain applicable.

## Design decisions

1. Give browsing the growing share of a large window; keep the player at a useful bounded width. Preserve the expanded-player experience for focused listening.
2. Open sources, catalogs, folders, albums, artists, playlists and collections through consistent page navigation. Remove inline expansion of albums and playlists from listings.
3. Use layouts appropriate to the content. Album catalogs benefit from artwork grids; wide lists need useful metadata columns or several compact items across a row.
4. Keep name matching and smart recommendations together in Search. Keep the type tabs, anchored Genre and Source popups, and removable applied-filter chips.
5. Keep Home's order: search, collections, music sources, pinned catalogs. Home contains previews; catalog pages contain complete listings.
6. Preserve provider identity, declared capabilities, backend order and complete playback contexts. Add shared backend metadata when necessary; never introduce plugin-name rules in the UI.

## Visual references

The wide concepts illustrate the bounded player, Home shelves, aligned search metadata and source recommendation groups. Their music, counts and artwork are illustrative. The written behavior and repository tokens govern implementation; do not reproduce accidental details, duplicated status indicators or unsupported metadata from generated images.

![Wide Home concept with a compact player, one collection, source tiles and six album covers](mocks/browse-navigation/previews/wide-home-concept.png)

![Wide Search concept with aligned metadata and two recommendation groups beside a compact player](mocks/browse-navigation/previews/wide-search-concept.png)

The [interactive navigation prototype](mocks/browse-navigation/index.html) demonstrates routes, filtering and playback contexts. Its older equal-width panels and some simplified controls are not the final responsive design. The album catalog grid, compact list grid and wide entity pages still need rendered review during implementation.

## Interaction rules

| Element | Primary activation | Separate actions |
| --- | --- | --- |
| Source, catalog or folder | Open its listing page when browsable | Declared filtering and catalog pinning where applicable |
| Album, artist, provider playlist or user collection | Artwork, title, row and right chevron open the same detail page | Play, Play next, Enqueue and editing where supported |
| Track | Start playback with the context defined below | Overflow exposes queue actions and supported album or artist links |
| Home preview | Open its item directly, or its saved catalog through the catalog action | Preserve the selected preview format and saved filters |
| View all | Open the complete listing as a normal navigation destination | Preserve source, query, filters, order and result snapshot |
| Grid or List control | Change presentation on the current page | Preserve filtering, order and the visible item anchor |

A catalog's own `preview_config` says how it shows once opened, not how the listing it sits in draws it. A catalog whose preview type is `folder` opens as a folder page, but only a folder's own listing (a folder page, or a pinned folder's preview) draws it as a folder row; anywhere else, such as My Library inside its source's root, it is drawn like any other catalog.

Opening content never starts, stops or replaces playback. Play buttons remain separately reachable on touch screens and with a keyboard; they must not require hover. Queue actions do not navigate. Track rows do not have navigation chevrons.

A downward disclosure arrow is appropriate for optional information such as a longer description, not for opening an album's tracks inside a result row. Selection mode is explicit: its toolbar explains the mode, row activation selects, and Done or Cancel exits it. Retain existing collection-edit guards and confirmation behavior.

Use `canBrowse`, `canAdd` and `canEdit` through shared action resolution. An item that is unavailable or lacks an action must not display an enabled affordance for it. Existing collection ownership metadata determines collection identity; editability alone does not distinguish collections from provider playlists.

## Navigation and state

Each destination the rail lists — Home, Search results, each music source and Collections — owns a history stack of its own, kept as it was left while another is shown. The player remains independent of these stacks.

```mermaid
flowchart LR
    Home --> Source
    Source --> Catalog
    Catalog --> Album
    Home --> Search
    Search --> Album
    Search --> Collection
    Home --> Collection
    Album --> Artist
    Artist --> AnotherAlbum[Another album]
```

The diagram shows entry paths, not a fixed breadcrumb hierarchy. A page opens in the destination it was opened from, whatever its source: an album opened from Search belongs to Search and returns to it; an album opened from a Home pin belongs to Home. The rail marks the destination, not the shown page's source. Choosing another destination on the rail shows it as it was left, scroll and filters included; choosing the one shown does nothing. Without the rail there is nothing to switch between: opening a source from Home starts it at its own page, and Search results reopen at the results themselves. The stacks underneath are the same, so resizing across the rail's threshold keeps the shown page. Artist links stay with the returned source identity. Folder breadcrumbs represent actual ancestors. Do not display a fabricated `HOME > current page` path for every destination.

Each visit retains the typed item and exact ID, source identity, applicable query and filters, selected artist tab, Grid/List preference, selected recommendation source, loaded pages or result snapshot, and scroll/focus anchor. Use an item or occurrence ID plus its offset so resizing a grid can restore the same item even when the column count changes.

Back first dismisses the top overlay. With no overlay, it exits a transient selection mode or follows the existing edit guard, then returns to the previous page in the same destination. At the first page of Search results, a source or Collections it goes to Home as Home was left; at Home's top it leaves the app. Filter cancellation discards staged edits. Toolbar Back, system Back, browser Back where supported and platform gestures must follow the same rules.

Filtering, recommendation source tabs, artist tabs and presentation switches do not add history entries. Opening a complete listing or another entity does. A new search replaces Search results' whole stack; the destination it was started from keeps its own, and dropping the search returns there. Phone/tablet transitions must preserve the stack and playback.

### State lifetimes

| State | Lifetime and boundary |
| --- | --- |
| Applied search filter combination | Keep existing device preferences; remember selections without saving the previous query as a filter |
| Search query, results and applied filters for a visit | Retain with that visit; later preference changes do not rewrite older history entries |
| Recommendation source tab | Temporary state of the track-list visit; switching never adds history |
| Catalog filters | Preserve the existing category-specific scope and server separation |
| Grid/List choice | Remember per compatible listing family; scope catalog overrides by server and stable catalog ID if introduced |
| Home pins | Preserve existing per-server storage, preview formats, filters and user ordering |
| Queue and playback | Independent of browsing layout, filters, routes and view preference |

## Keyboard navigation

Tab moves from the navigation rail to the top bar, main content, playback bar
and Now Playing/Queue in that order. Shift+Tab reverses the order. Both wrap
and skip areas that are absent, disabled or empty. Returning
to an area restores its last available focused control. Fixed and scrolling
parts of a page header share the toolbar stop, including Pin, Rescan library,
filters and page actions. The next Tab enters the listing or shelves.

Left and Right move along a row and cross between the navigation rail, main
content and Now Playing/Queue at its edges. Home carousels scroll through their cards
before focus can cross either edge. Up and Down follow the pane vertically.
Down from the last control in the rail, main pane or right pane reaches the
visible mini-player, and Up returns to the control the user left. Lists and
shelves scroll to reveal the focused item, including newly built rows in long
lists. Queue rows remain above the playback bar. Enter or Space activates the focused control. Queue rows, the server chip
and the playback artwork are keyboard controls with neutral focus outlines.
Each artwork grid card has one arrow stop. Enter or Space opens the card.
Shift+Enter plays a playable card. In selection mode, activation toggles selection.

Arrow keys navigate past text fields and sliders without starting an edit.
Enter starts text editing. Escape finishes editing and restores the field's
navigation target, keeping the field's normal staging/validation behavior.
While typing, arrows, spaces and submission keys retain their normal meaning.
Alt+Arrow moves focus through the shell while editing.

Enter or Space starts slider adjustment. Left/Right then changes its value,
and Enter or Escape returns to navigation. Up/Down or Tab can also leave an
adjusting slider. These rules apply to settings, output popups and kiosk sliders
as well as the player. A neutral focus outline and keyboard hint identify each
field or slider during keyboard navigation. Clicking or tapping a field hides
the keyboard outline and hint while typing. Mouse/touch editing, autofocus
and explicit field focus requests remain direct. When the on-screen keyboard
is enabled, entering edit mode opens it. On the Pi, arrows then move across the
on-screen keys and OK types the highlighted key. The keyboard's Go or Done
finishes the input. Back keeps the draft and highlights the field again.
In Home search, another Back closes the search overlay.

In the kiosk, Tab reaches the output selector. Enter or Space opens the picker.
Down and Up move through Close, adjustable volume and available outputs, as
do Tab and Shift+Tab. On the slider, OK starts adjustment, Left/Right changes
the volume, and OK or Back finishes adjustment.
Choosing an output or closing the picker returns focus to the selector.

On the Raspberry Pi display, enable HDMI-CEC on the TV and select the Pi's HDMI
input (Anynet+ on Samsung). The `kalinka-kiosk` package supplies the service
and remote keymap. Linux delivers the button presses through its input device.
If another application already uses the adapter’s logical address, the kiosk
leaves it in place. To switch from that application, stop it and restart
`kalinka-kiosk-cec.service` while the kiosk is running.

Linux reports only the press and release of a remote or keyboard button on the
Pi display, so the display repeats a held arrow itself wherever arrows act:
browsing, menus, the on-screen keyboard and an adjusting slider. After 400 ms
it steps every 200 ms for four steps, then each step comes a fifth sooner, up
to twenty a second. Releasing the button stops it at once, and pressing another
button ends it. Holding the button that wakes the display only wakes it.

In My Library’s alphabetical Albums, Artists, Tracks and Playlists listings, 30 or more items get a right-hand index in both Grid and List. A My Library folder gets one sooner, once it holds 15 or more subfolders (about two screens of its rows on a TV), which the server lists by name: the index names the subfolders and ends with a note for the folder’s own tracks, which follow them in file-name order rather than by title. A folder runs on through its letters under its own Folders and Tracks headings, without one for each letter. Among 30 or more of a folder’s tracks, where the index has nothing to jump to, the list’s thumb or scrollbar comes back; on a phone, where the two would overlap, the index steps aside there until the list moves back up into the folders or the index is in use. A thumb or scrollbar held up into the folders stays until let go, and where lists have neither, as on iOS, the index stays throughout. List heads each letter with a plain initial and spacing. Grid runs on through the letters without headings, since a heading would leave each letter's last row short; the index jumps to the row holding a letter's first item. The index takes the place of the list's scrollbar and fast-scroll thumb: two controls for the same jump would sit side by side. On a phone (shortest side under 600dp) it takes no width: it lies over the list's right edge as a 24dp strip of 12dp initials on a `surfaceElevated` backing at 90%, 4dp in from the edge, with a 36dp touch width. It fades in while the list scrolls, stays while a finger or a remote is on it, and fades out 1.5 seconds after, ignoring touches while hidden. Elsewhere it is always there, in a 48dp strip of 14dp initials. At rest the initials are all one size, with the list's current initial in `textPrimary` and the rest in `textSecondary`; the current one always keeps a place of its own when the strip groups the others. Move Right past the last control in a row to focus the index, on a phone too. Up and Down enlarge the selected initial to 24dp inside a 2dp `textPrimary` outline and scroll to its section; on small screens the two letters on either side also enlarge. Left or OK focuses the letter's first item. A tap or continuous vertical drag in the index jumps to the letter under the pointer, and a mouse enlarges it as a remote does. A finger covers the letter it is on, so touch enlarges nothing: a 56dp bubble beside the finger names the letter instead, as the fast-scroll thumb's does. Past either end of the alphabet it waits beside the first or last initial, and it goes when the finger lifts. An ellipsis means more initials may be available on later pages. Focusing the index loads those pages, in a folder only as far as its tracks. [Phone index preview, scrubbing to M](images/library-alphabet-index.png)

Choose Home on the now-playing display to browse with the same arrows.
Back in the main pane follows browsing history one level at a time. At the
root of Home, a rail source, Results or Settings opened from the rail, Back
focuses the rail and leaves the destination open. Editors and dialogs handle Back
first. Home restores the last available browsing control. In the
server menu, arrows move between actions and Back returns to the server button.

On the Pi display, holding a remote's OK does what a long press does on touch:
on a result row, card or collection it selects, whichever of its controls has
focus, and on a search suggestion it puts the text in the field to edit. A
row's ring fills, or a card takes its pressed tint, while OK is held, and the
long press comes at 450 ms. TVs usually send a held OK as a single press
without repeating it, and the kernel then ends it at 550 ms, so the hold must
count before that; a quick tap takes 75–300 ms. On these controls a shorter
press acts on release, on the control it went down on, and moving focus
mid-hold abandons it. On every other control OK still acts as soon as it is
pressed, and away from the Pi display OK always acts on press.

Opening a rail destination, activating the browsing toolbar's Back button, or
choosing Show results in a filter returns focus to main content. Cancel returns
to the toolbar. Opening an album or a nested Settings page keeps focus in the
main pane. Closing a Settings page returns to its opening control when available.
In the main pane, Up at the top can reach the page header and
tabs. A tab keeps focus when selected, and Down enters its content. Activating
a queue or mini-player control keeps focus in its area. Dedicated media buttons
control playback from anywhere on the display. Rewind and Fast Forward seek
five seconds per tap. A held button steps every 400 ms, five seconds for the
first three steps, ten for the next three, then thirty until release or the
track boundary. Changing tracks ends a held seek. The kiosk answers the TV's
source-selection and power-status requests while it is running. If the TV
sends Volume Up/Down to Kalinka, each press or repeat changes the active
output by one volume step. When the TV routes volume to its own speakers or
its HDMI receiver, use the output selector to adjust Kalinka. The TV gets
receiver volume reports from the HDMI audio system.

Dialogs, menus with their own focus scope, the first-run walkthrough and the
search composer retain local Tab traversal until dismissed. The player sheet
and server picker keep an exposed navigation rail in the Tab cycle. The
server picker also keeps the queue bar reachable when visible.

`AppKeyboardNavigation` owns the shell traversal, and `AppKeyboardRegion`
declares each area's boundary. These wrappers do not alter layout or control
styling. `AppKeyboardTextEntry` and `AppKeyboardSlider` provide the same explicit
editing behavior outside the shell, where Tab retains standard local traversal.

## Responsive application layout

All measurements are Flutter logical pixels. A screenshot's physical resolution does not determine its layout mode. Use the window constraints for the shell and the actual available pane width, text scale and content for its children.

### Shell and player

Panes at least 720dp wide (increasing with text size) use the compact treatment in [PALETTE.md](../PALETTE.md#catalog-page-headers): title and toolbar share one row on catalog indexes, with description and count below the title inside the toolbar; catalog panes from 600dp also use this treatment when their title and icon controls fit. Artwork grids fit five columns at 1024×600, and the player groups metadata, progress and full-width playback controls beside its cover, with the output selector in the header just before fullscreen. The measured Up Next preview follows the whole group. Use actual pane width rather than window height or screen resolution. Enlarged text increases the required width; the player also measures whether its artwork and controls fit vertically before choosing this layout.

| Available space | Target behavior |
| --- | --- |
| Below 720dp wide or 480dp tall (a phone on its side), or above 1.5× text | Existing Home, Back and server-menu navigation above the mini-player, without a drawer; the full player opens from the bar |
| From 720dp, without room for two usable panes | An 88dp navigation rail, browsing and the mini-player; the player opens as a sheet beside the rail, which stays in view and closes the sheet when used |
| Room for browsing and player | The same rail and browsing stack, with a bounded persistent player at right |

On a layout with a rail, arrow or Tab navigation reserves a 64dp icon column. Focusing the rail opens its labels over the browsing pane, including while using More. In both keyboard widths, reserve room for Settings and the available server actions. Put excess browse shortcuts behind More. A scheduled power-off shows the remaining minutes beside the power symbol or directly below it in the icon column. Home, results and album grids keep their width during those focus moves. A tap or mouse click restores the responsive rail when the gesture finishes. Text entry and media shortcuts leave its presentation alone.

The whole shell keeps clear of side insets, such as a phone's camera cutout when it is turned, with the canvas colour filling them. The player takes 30% of the window width, bounded to 432–440dp. Split only at or above 900dp when at least 520dp remains for browsing after the rail, player and 1dp divider (so from 1041dp at standard text size, and a 1024 window keeps the mini-player); increase that minimum with system text scaling. The 900dp boundary still controls the existing page gutters. At intermediate widths and large text sizes, use the mini-player, whose minimum 72dp height grows to accommodate both metadata lines. Its controls respond to the available width and text size.

Keep Home and Results at the top of the rail, followed by the available music sources, with Settings anchored at the bottom when supported, followed by Restart, Change server and Power off (Restart and Power off only where the streamer offers them; Change server not on web). Power off's icon is berry. In the responsive pointer layout, on a window too short for all of it, as many items as fit stand, from the top, and the rest go behind a **More** (⋯) item at its foot: Power off, Change server and Restart first, then Settings, then Collections and the sources from the bottom up, then Results; Home always stands. More's shelf unfolds to the rail's right, level with it, holding them as rail items side by side, in more rows where the window is too narrow for one; picking one, or a tap anywhere else, folds it again. More is marked as the current destination while the one shown is behind it, and opening it closes the phone's player sheet, which would cover the shelf, as any other item on the rail does. Change server is marked as the current destination while the server picker shows, and any other destination cancels the picker on the way. Rail icons are 24dp with visible 12dp labels under them; a music source's icon is drawn in that source's colour, as its badges are, and goes muted with the label when the source cannot be browsed. From a 1280dp window the rail widens to 200dp, growing with text up to 1.3× (narrow beyond that), and sets each icon beside its full name in 16dp. Phones retain source tiles on Home and Settings in the existing server menu. Items are plain rectangles spanning the rail edge to edge. The selected destination has a 2dp crimson rule down the rail's right edge, as tall as the item, and selected semantics; keyboard focus uses a distinct primary-colour outline. Targets are at least 48dp. Home source tiles remain useful shortcuts to the same routes, not separate filters. Preserve the browse visit, scroll state, playback and pending-edit guards when navigating or resizing. Settings and Customise Home occupy the browsing pane, and sheets and dialogs respect its rail inset. Settings opened from the rail, or from Customise Home, is switched to in place like any destination, without the slide-in, and leaves in place too.

Results returns to the last search without submitting it again, preserving its query and filters even when disconnected. Until a search has run, the destination is disabled with an explanatory tooltip. Opening the search composer does not select Results; the current page remains selected until a query is submitted. The query appears in the rail destination's tooltip, replacing the former Home return-to-results banner. Without a rail, a 48dp **Back to search results** icon action appears in Home's header once a search exists; do not introduce a hamburger menu or drawer. New searches start from Home's search entry. Use **Settings** in both compact and wide rails, including tooltips and accessibility labels.

Keep artwork proportional and bounded by available height as well as width. Align the Now Playing content to the top, leaving 32dp below the header, and keep the cover, track identity and controls together. Where the pane is wide enough to set the cover beside the details, only 8dp are left, so the height-bound cover grows, and the title grows with the width beside it (in step from 260dp, up to 1.6×), while the artist stops at 20dp and the album at 18dp, as far as the cover's height holds them with the output beneath. Apply these caps before system text scaling; the stream line keeps its size. In the phone header, Minimise stays on the left and the fullscreen action stays on the right at every width and text size, including when the Playing/Queue tabs move to their own row. Queue options occupy the same right-hand slot in Queue view. A pane too short for that, such as a phone on its side, moves the controls beside the cover and steps the group down (smaller text, fewer lines, last no cover) instead of scaling it; PALETTE.md sets out the steps. Preserve output selection, volume, transport, Playing/Queue access and playback errors.

Now Playing links an artist or album only when its entity ID belongs to an enabled source that declares the `catalogs` capability. Receiver metadata from Bluetooth, AirPlay or another source without a catalogue stays plain text, with no chevron, tap action or link semantics. Keep its typography and colour. Check the metadata entity’s source, so external playback can still link to a real catalogue when it provides one.

The title carries two marks where the track takes them: **Not like this**, an outlined thumb-down, where the server takes a dislike, and a heart where the track's own source keeps favourites (`favorites`), in `textSecondary`, outlined and filled once marked, never in the accent; neither while a plugin plays exclusively. Each is a 20dp glyph in a 48dp target, its top level with the title's top, so a two-line title carries them on its first line. They hold the details' edges however long the title is. Centred, the thumb-down stands at the left edge and the heart at the right, each in a slot of one width kept while either shows, so the title holds the centre between them with only one of them. Beside the cover, where the details are flush left, both stand at the right edge, thumb-down first, and the title stays flush with the artist and album. A tap on the heart shows the change at once and takes it back with an error toast where the server does not make it, a refusal in the server's own words. Both are inert while the server is away and while their last tap is answered. The heart is the one browsing draws on rows, covers and page headers (see [Lists and grids](#lists-and-grids)): one toggle, read from one list of favourites per source.

After the controls, show **UP NEXT** and the total number of upcoming tracks only when the remaining viewport can accommodate the heading and at least one complete preview row. Fit one to five rows, using the actual measured content height and system text size; never shrink the artwork or push controls offscreen to make room for the preview. At the end of the queue the heading stays, over **Queue is empty** as the queue's own Up Next shows it; with an empty queue or a plugin's exclusive playback there is no section. On the phone's sheet, where the cover leaves no room, Up Next follows the controls below the fold with up to five rows; a downward drag from the top of the content hands over to the sheet, so swiping down still closes it. Show the next occurrences after the current index in the server-reported queue order, excluding the current and previous tracks. The heading opens the full queue. Each row shows small artwork, title, artist and duration, and plays that existing queue occurrence without replacing the queue. Where the queue would show its Album column — the same width threshold, scaled with text size — the rows show it too, and a TRACK / ARTIST · ALBUM · TIME legend under the heading names the columns, aligned with the rows as in the queue. Keep the preview neutral, keyboard-operable and readable with image fallbacks; disable playback actions while disconnected or for unavailable tracks. Hide it for an empty/finished queue and while a plugin controls playback exclusively.

Where the queue has run out — its last track playing or played out — while the server's **Keep playing** is off, no repeat carries the queue on and a source of one of its tracks can continue (`continuation`), both Up Nexts put an offer in place of **Queue is empty**, with nothing shaped like a track: a short centred message in the muted style **Queue is empty** uses, *No more tracks in the queue. Continue with something similar?*, wrapped onto more lines where narrow and never cut short, and under it one compact accent pill, **Turn on Keep playing** (`ActionPillButton`'s outline treatment), whose highlight stays within its own shape; the rest of the block takes no taps. The pill turns the setting on; the server queues tracks like these and plays on. Until the server answers, the pill holds a spinner in place of its label at the same width and takes no taps, in both places at once, and it is inert while the server is away; a toast over the player then says **Keep playing added N tracks**, or **No tracks to recommend** where no source had any. The block takes its natural height: under Now Playing the preview shows only where the whole block fits beneath the heading, while **Queue is empty** keeps a row's height, and at the largest text in the narrowest pane the pill scales down rather than overflow. With Keep playing on, a server without the setting or no source that can continue, the line stays **Queue is empty**. Queue options carry the setting as a **Keep playing** switch after **Add similar tracks**, drawn as Shuffle's and absent on a server without it; turned on at the queue's end it says what came in the same words, and elsewhere it switches silently.

Every overlay must use the actual owning pane bounds. Audit existing half-window positioning when changing the split, including settings, renderer settings, discovery, search filters, pin sheets, dialogs and toasts. Settings and Customise Home continue to occupy the browsing pane on tablets and desktops. Playback remains usable beside nonmodal management pages.

### Content sizing starting values

| Element | Starting point for rendered review |
| --- | --- |
| Album catalog artwork | Approximately 180–220dp square; add columns as space grows |
| Home Cards shelf artwork | Approximately 150–180dp square; preserve its horizontal preview behavior |
| Compact list item | Enough width for artwork, readable title/metadata and actions; initially test around 360–440dp |
| Two recommendation groups | Each needs around 400dp plus a 24–32dp gutter; test against the browsing content width after outer gutters |
| Wide list metadata | Add columns only when title, metadata and action minimum widths all fit; otherwise combine secondary details below the title |
| Album detail side layout | Cover/metadata beside tracks only when both remain readable; otherwise stack the identity header above tracks |

Increase card height for wrapping and text scaling rather than shrinking type. At very large widths, add useful grid columns, then bound remaining content widths when needed. A lone collection or short source name does not need to stretch across the pane.

## Lists and grids

In dialogs, popups and bottom sheets, put a small Material chevron in the list’s edge padding wherever more content is available. On an overflowing list, two 16dp strips keep the page size stable as the user scrolls. Vertical lists use the top and bottom edges. Horizontal lists use the physical left and right edges, including in right-to-left layouts. Lists that fit use their full space.

Click, tap or activate a focused chevron to move one visible page. The chevron dims during scrolling and has a neutral keyboard focus outline. Arrow keys still move between options. When a focused chevron reaches the end, move focus to the first or last visible option.

[Tablet ALSA output selector with more devices below](images/alsa-output-scroll.png)

List presentation supports two distinct ways to use width. Select the treatment by the kind of content and its ordering requirements, not by plugin name.

Use the same neutral highlight for list items in pinned Home previews and catalog pages: a flat, subtle white overlay across the entire row, including its artwork and actions, with no frame, outline or extension into the gutters. Show it immediately on hover or keyboard focus, and strengthen it while pressed. Keep the hand cursor, existing padding and selected/playing marks. Highlight feedback must not intercept taps, swipes, long presses or trailing actions. Disabled rows stay unhighlighted. With a mouse, on desktop and web, a Ctrl- or ⌘-click does what a long press does (selects a track or container, or puts a suggestion in the field to edit), claimed as the button goes down, so a plain click opens or plays at once with no double-click timeout to wait out; the row's own buttons keep their clicks. A track row wide enough for its Album column (576dp, scaled with text size) ends with a grey round + after its time, the row play button's size (its room kept while it hides, so times stay under TIME), which adds the track to the end of the queue: it turns to a muted check at once and takes no more clicks while Enqueue would show Added (3 seconds), reverting straight away if the add fails. It hides during selection, like the play button.

A track whose own source keeps favourites (`favorites`) carries a heart after its time, on playlist, album and catalog pages and in search results alike: a bare 20dp glyph with no circle, outlined in `textMuted` at rest and `textPrimary` under the pointer, filled in `textPrimary` once marked, and never in the accent (see PALETTE.md, *Fill or outline*). On a wide row it stands before the +, in the +'s 44dp square, 8dp after the time and 16dp before the +'s own square, so a click meant for one never lands on the other. A narrow row has no +, and the heart ends it in a 48dp target. Its whole square takes the tap, a Ctrl-click included, and none of it plays the row. Its room is kept per listing, not per row: a listing in which no track can be marked gives up no width and looks as it did, and in a listing of mixed sources a row that cannot be marked keeps an empty slot, so the times stay in one column under TIME. Where rows show columns, the trailing gutter widens by that room for every row of the listing, so the time is never squeezed. A tap shows the change at once and takes it back with an error toast where the server does not make it, in the server's own words where it says why. The heart takes no tap until its source's favourites are first known, nor while its last tap is answered. It hides during selection as the + does, its room kept, and the row offers **Add to favourites** or **Remove from favourites** among its accessibility actions. Each source's favourites are asked for on their own, so one that cannot answer costs only its own hearts, and a change made anywhere through the server shows without a reload.

On Android, whose lists have no scrollbar to drag, every browsing list at least four screens long has a fast scroller: catalog listings, albums, playlists, collections, artists' releases and tracks, folders, and search results. It is a 48dp thumb at the trailing edge in `textMuted` (`textSecondary` while held), showing while the list scrolls and fading 1.5s after it stops. Where the listing says how long it is, the thumb spans all of it, loaded or not; dragged past what has loaded, it loads up to where it is in one request, and the list follows. Rows passed on the way do not load their artwork. A collection being edited, and a catalog's overview of shelves, have none.

### Metadata columns within one row

Use this for ranked mixed search results, track listings, full recommendation lists and the queue. Examples of useful column sets are:

- Mixed results: title and entity type, artist or owner where applicable, source, track count or duration, actions.
- Tracks: position, title, artist, album when relevant, source when mixed, duration, actions.
- Albums in an information-focused list: title, artist, year, track count or duration, source when mixed, actions.

Keep one visual and semantic order from top to bottom. Column labels describe what the data means; mixed counts and durations belong under a neutral label such as Details. Omit unavailable values and avoid columns that are empty throughout the listing. A metadata column is not automatically a new sorting control.

On narrow panes, fold secondary fields into the title area in a stable priority order. Keep the identity and primary actions readable. Do not force horizontal scrolling for an ordinary track list or spread a title and its main action across an excessive empty gap.

A track's format is the last of those fields, shown as a badge (`TrackFormatBadge`) where its source states one before playback. The badge says the format's grade in one word: `HI-RES` for lossless above 16 bits or above 48 kHz, `CD` for lossless at 16 bits and up to 48 kHz, `DSD`, and a lossy track's codec (`MP3`, `AAC`, `OPUS`; Vorbis reads `OGG`, here and in Now Playing). A depth above 16 bits with no rate is still `HI-RES`, and so is a lossless codec above 48 kHz with no depth. Any other lossless track of unknown resolution is marked by its codec (`FLAC`), never by a guessed grade, and a track whose source says nothing has no badge and keeps no room for one: a bare row means unknown, not CD quality. It follows the title on the title's line, 8dp after it; a long title gives way to it. The line under the title stays the source mark's and the artist's, and the row gains no height. It is on screen as long as its listing and marks no decision, so it has no hue: 10dp mono capitals in a 4dp-rounded `borderDefault` frame, told apart by brightness. `HI-RES` and `DSD` take a `textPrimary` word on a `surfaceElevated` fill, `CD` and a lossless codec `textSecondary` with no fill, and a lossy codec `textMuted`. A tap on the badge opens **Audio format** (`showTrackFormatDetails`): the grade's name, a sentence on what it means for the sound, and the codec, bit depth and sampling rate the source gives. It is a sheet on a phone and a 360dp dialog pointing at the badge on a wide window. The badge is too small to aim a finger at inside a row whose own tap plays the track, so its row lends it a touch target 48dp tall and 8dp past each side (`TrackFormatBadgeReach`); the row's other controls keep their own touches, a long press stays the row's, and while rows are being selected a tap on the badge selects its row. Under a pointer the figures (`FLAC 24/96`, `DSD64`) also come up as a tooltip, and they are what a screen reader says. Rows under 320dp, scaled with the text size, keep the line for the title. The widest rows add the figures after the source in the Source column, in the row's mono figures at 11dp in `textMuted`. An album whose loaded tracks would all carry the same badge says it once, at the end of its summary line, and its rows stay as they were: the figures where the tracks share them, else the grade. Where the grades differ, each row says its own. In the queue it follows the title of every row but the playing one, whose live format is in the heading over it; a played row's badge dims with its words.

### Multiple compact list items per row

List is always a table: album, artist, playlist, collection and category indexes keep one row per line with aligned columns, whatever the pane's width. Only Grid sets items across, as cover cards, and tracks in a grid as rows across its columns, since a track has no card.

```text
Compact entity list on a wide pane

[art] Album A   Artist A   Play  >    [art] Album B   Artist B   Play  >
[art] Album C   Artist C   Play  >    [art] Album D   Artist D   Play  >
```

Read left to right, then top to bottom, preserving the supplied item order. Keyboard and screen-reader traversal follow that same order. Use equal column widths and align items in each row to its tallest content. Avoid masonry, independent column scrolling and stretching the last lone item to full width. Collapse to one column when names, actions or text scaling need the space.

Ranked mixed search results and ordered track sequences use metadata columns instead of this compact-item arrangement. Independent recommendation source groups may sit side by side, but each group keeps its own ordered list and complete playback context.

### Presentation defaults and preferences

| Listing | Default | Alternative |
| --- | --- | --- |
| Homogeneous album or artist catalog | Artwork grid, framed as a Home card rail: covers 22dp apart, frames abutting, and the whole card outlined under the pointer, held or focused; Play shows on the cover while the card is lit, and always without a mouse; an album's or a playlist's heart, where its source keeps favourites, stands in the cover's other bottom corner, opposite Play, in the same 32dp grey circle, and comes and goes with it | List; adapt between compact items across rows and metadata rows according to the shared template |
| Playlist or collection index | Compact entity items | Artwork grid when artwork and the listing support it |
| Source categories and folders | Compact navigable items | Declared catalog layout where applicable |
| Mixed catalog or name matches | Mixed typed rows | Add metadata columns with space; do not regroup or reorder implicitly |
| Tracks, playlist contents, collection contents, full recommendations | Ordered rows | Add metadata columns with space |

Expose a compact, labelled Grid/List control only where both presentations are useful. Draw it as one 40dp stadium pill in the chrome of Play all and Enqueue, give each choice a 48dp target, and distinguish the selected choice with a neutral raised inner pill, outline and brighter icon. Keep the user's explicit choice when resizing; the chosen view adapts internally. Store presentation independently of filters and Home preview preferences. An album catalog opening as a grid must not convert its pinned Home Cards rail into a grid.

Catalog category cards are 3:1 cards with the catalog's name on the art, as Home's Artwork draws them (see PALETTE.md, *Catalog art*). The `aspect_ratio` of its large image decides how its art sits: art of the card's 3:1 shape covers it, any other shape sits whole on the right of a card drawn from the catalog's title and description. The parent preview's `aspect_ratio` describes its children and never shapes a card, since one listing may mix kinds. A catalog with no art, or while its art loads, shows the drawn card. Rows lead with the catalog's square thumbnail. Allow at least 220dp of card width per category column before text scaling when the viewport permits, using preview metadata or the loaded item types to identify category listings. Album and playlist cards take the shape their shelf's `preview.aspect_ratio` declares, square by default; artist portraits stay round. Each cover's own `aspect_ratio` only says how it fits its card: matching, it covers it; otherwise it sits inside whole over a soft, darkened fill of itself, never cropped. A shelf declaring wide covers takes the category column widths. Suppress repeated badges and the Source column inside catalogs whose loaded items all share the source named by the header. Keep attribution for mixed-source listings and outside that catalog context.

## Home

Keep the sequence Search → Music sources → Your collections → Pinned catalogs. Where the left rail shows, Home drops the line of sources (gear included) and Your collections: the rail lists the sources, Collections and Settings instead. An empty Home (no pins and no collections, a collections list still loading counting as none) shows no banner. The question, the search entry, its suggestions when there are any and the line of sources (shown then even where the left rail shows) sit centred in the pane, a soft crimson background bloom behind the search entry, followed by a pin glyph, **Pin any catalog or saved search to see it here.** in `textSecondary`, and a neutral **Customise Home** text button with the tune icon. Once the first pin or collection arrives, the hint goes and the whole block, bloom included, glides to the top (450ms, ease in-out; at once under reduced motion) to make room for the sections. Centring leaves out the mini-player's slot while it slides away under the search, so its coming back moves nothing. Home doesn't promote collections for now: Your collections shows only once there is at least one (nothing while the list loads), with no invitation to make the first. Future contextual suggestions are outside the reorderable pin list and are not introduced by this redesign.

- Search retains **What shall we play?**, the entry field and the applicable source-support note. Keep no introductory paragraph. Centre the heading, field, note and prompts, bound the search field to a readable width on a wide pane, and keep the Home-only crimson artwork balanced around a quiet centre for search.
- Collections use compact items with actions beside their content. Multiple collections may fill several columns; one collection stays compact. Show **View All** only when the total exceeds the displayed items.
- Home’s sources are one line of names at 16dp, each preceded by its 20dp attribution icon with an 8dp gap, ending with a gear and **Settings** label, centred while it fits and otherwise scrolling sideways with faded edges like the prompts; a name lights under the pointer and opens its source, folding the hero away first. Customise Home keeps the source tiles: they show the declared icon, name and right chevron, with no description. Use equal dimensions and wrapping; the tiles share the whole width, in as few and as evenly filled rows as fit, a lone source spanning it. Limit width-driven enlargement of their text, icons and padding to 10%; system text scaling remains independent and labels wrap. The **Settings** button opens Settings → Music sources through the existing capability check.
- Bound the search entry and its composer to 575dp, centred, with 40dp prompts under it. Keep search, sources, collections and pins in that order.
- Give the pins no group heading. After the last, right-aligned, show a muted **Want Home to look different?** and a neutral **Customise Home** text button, only when pins exist. Each pinned heading starts with its source's tile instead of a pin, and its **View All** is a small neutral link. With no pins, Home shows no customisation banner; only an empty Home carries the pin hint.
- Preserve user pin order and all four formats. Cards stays a horizontal rail, running out to the pane's edges and fading (up to 32dp) at either edge with more to scroll that way, as the suggestions and sources lines do; Artwork uses the pinned item's own artwork and caption; List shows up to five items; Compact uses source-tinted tiles. Adjacent Compact pins may share a row without changing order. Do not pair unrelated full pinned sections merely to fill a wide row.

Retain the detailed pinning and customisation behavior in [home-catalogs.md](home-catalogs.md) and [PALETTE.md](../PALETTE.md#home-catalog-headings), including artwork proportions, text treatment, source attribution, separators and confirmation. Home preview selection and catalog Grid/List selection serve different purposes.

## Search

### One query and two responses

The overview puts Home’s search entry directly in the top bar, showing the submitted query in the same font and treatment, without a standalone Search title. It stays left-aligned within the available top-bar title area, with its horizontal width capped at the same shared 575dp maximum as Home, shrinking to the available space on narrow screens. Its visible pill is 40dp high, matching the filter icon beside it, inside a 48dp touch target including the clear action. Tapping it opens the existing search overlay with that query; its cross opens the overlay with an empty draft. Editing, clearing or dismissing a draft leaves the results unchanged until submission. Use the same keyboard and dismissal behavior as Home. Below it, keep **ALL · ARTISTS · ALBUMS · PLAYLISTS · TRACKS** available, even when a type has no matches. Tabs use the same uppercase mono section-label style as PLAYING / QUEUE, including the source tabs on a track-list page. Share the PLAYING / QUEUE tab button across the player, Settings and search: 8dp horizontal and 12dp vertical padding, 8dp gaps, 48dp minimum targets, 6dp rounded hover corners, and a 2dp berry underline inside the horizontal padding, 4dp above the bottom. Hover uses `surfaceInput`, keyboard focus uses `surfaceOverlay`, and there is no divider below the strip. Align each strip’s first visible label or source badge with the content gutter, including the inspired track list. The 8dp highlight padding extends outside that gutter; do not align the highlight’s outer edge to the content. Keep the full highlight visible in the horizontal scroll viewport. Keep the active tab visible on selection and resize. Centre applied filter chips vertically between the tabs and results with 12dp above and 13dp below.

At 900dp of content width (scaled with system text), place **NAME MATCHES** on the left at roughly 55% and **Inspired by your request** on the right at 45%. Keep one scrolling viewport. Name matches combine the selected sources using the existing relevance ranking; show each item's type and the normal source badge. Wide Source columns pair that badge with the source name once, as the mini-player does. Narrow panes stack four name matches and **View All** above the inspired cards when both sections have content. A section that is empty leaves the other first and full-width; a name-only listing shows its complete lazy-built list. For **Artists**, **Albums** and **Playlists**, put the catalogue Grid/List switch at the far right of the NAME MATCHES heading, using its single-button form below 600dp of pane width (scaled with text). Albums and Artists default to grid; Playlists defaults to list. Remember each tab’s explicit view independently on the device, across queries and visits, without changing filters, relevance order or navigation history. All and Tracks always use lists and offer no switch. Reuse the catalogue artwork cards, adaptive column sizing and loading placeholders, including round artist portraits. Keep the switch available while loading and when a typed tab has no matches. Preserve the leading visible item by ID and its offset within the viewport when grid width or text scale changes; discard the anchor when the query, filters or result ordering changes.

Request 20 recommendation tracks per enabled source declaring smart-search support (currently My Library and Jamendo). Show the inspired section under **All** and **Tracks** only, applying the same Genre and Source selections as name matches. Each source with matching tracks gets one tappable card: large cover collage, a 20sp sans source name with its cached 20dp source badge, actual count and chevron. Adapt the four-cover collage to its own pane: below 600dp (scaled with text) use a compact 2×2 square, at most 180dp overall, including phones and the column beside name matches. Wider panes use a 4×1 strip, each cover at most 120dp high. Keep source details beside the artwork, moving them below only when narrow space or enlarged text needs it. Loading cards share the same responsive geometry and text metrics, with the shared shimmer pulse and reduced-motion behavior, so the artwork and card height stay stable as results arrive. Choose the first four distinct artwork paths from the already-returned tracks, without extra lookups or changing track order. If fewer than four covers are available, repeat those covers; if none are available, reuse the normal per-track artwork fallbacks. Preview up to three distinct performers from the source’s already-returned, filtered tracks, in backend order, using album artist when the performer is missing. Trim and deduplicate names without extra requests; omit unknown names. Beside a 2×2 collage show an 8dp-indented bullet list; with a 4×1 collage use a single middle-dot-separated line. Use 15sp sans text in the secondary colour for performers and ellipsis for long names, and match the source badge, title and artist placeholders in the shimmer to that layout. Scale names and badges with the listener’s text size. Cards carry no individual track names or playback actions. Keep Kalinka's display heading, leading sparkle and neutral wash rather than copying the mock's styling.

Opening a source card creates one dedicated track-list visit with that source selected. The top bar shows Back and the submitted query as a read-only title; editing stays on the overview. When both sources have tracks, show source-name tabs, each led by its compact source badge, without counts in their labels. With one source, use its name and badge as a label. Above the selected source’s rows, show the shared **TRACKS · count** section heading with its trailing divider; use the actual track count and update it when switching sources. Keep badges visible for these source selectors, using the source’s small artwork or normal fallback. Reuse the shared icon cache synchronously across screen changes: already loaded logos paint on the first frame. Reserve the declared artwork’s space while initially loading; use a fallback only for missing or failed artwork, rather than flashing a different mark while the logo decodes. Switching tabs displays the existing filtered snapshot in backend order without another request or history entry. **Play all**, **Add to queue** and normal individual-track actions act on the selected source's complete list. Opening a card never changes playback. One Back restores the overview's submitted query, filters, type and scroll position, regardless of source switches.

### Search filters

Put the catalogue filter icon immediately to the right of the overview’s search entry, on phones and tablets. It opens the same anchored popup as catalogue screens, with only **Genre** and **Source** sections; the type tabs stay on the overview. Omit separate facet buttons. The icon’s count includes only applied genres and sources; Reset clears those facets while retaining the query and selected type tab. Source options exclude folder roots that declare neither text filtering nor smart search, including Drives. Source logos and fallback icons use the same primary foreground as their labels in the picker. Reuse the staged filter form and neutral overlay card, with **Show results**, Cancel and Reset. Cancel, Escape, outside dismissal and Back discard staged edits. No bottom-sheet menus. A decade is asked for in the query itself ("70s prog rock"), which smart search reads, not with a control here. Selected options inside the popup use primary text and a primary outline; unselected options use dim text and a dim outline. Only All genres is highlighted when there is no genre restriction, matching All sources. Crimson is reserved for the action button; applied chips and filter triggers remain neutral receipts. On wider windows, the popup has a beak pointing to Filters and leaves the background undimmed, following the shared dialog rules in PALETTE.md. Removing a chip changes that facet only; **Clear filters** retains the query and selected type tab.

A filter belongs to its search: returning to that visit restores it, while a new query starts a new search. The type selection stays active when no results of that type exist. Retain desired selections while requests are pending so late answers can satisfy them. Genre vocabulary and combination semantics use the existing filter contract. Name matches have no separate source shortcuts; the Source filter applies to both sections.

Catalog filtering retains its own declared-facet workflow: the inline or unrolled search narrows the catalog on Enter, and Filters edits its supported facets. Every values field a source declares is a section of its own in that popover, under the label the source gives it: Genre, and Decade on My Library's albums, artists, tracks, library and recently added. Its values keep the source's order (decades oldest first, not by count) after an **All** choice that lifts it. Decade is such a facet, with no widget of its own. Each applied value is a chip, and a shelf that does not declare a field in use leaves the page. Search-result controls do not change catalog controls or catalog pinning.

### Multiple sources and collections

Design for two or three music sources without introducing a separate browsing tree for each result group. In mixed results, show readable source names with icons. On a dedicated source-owned entity page, show attribution once in its identity area and avoid unnecessary repetition on every child.

Identical names from different sources remain distinct items with exact returned IDs. Opening an artist link or playing a release preserves its source. Cross-provider merging or substitution requires reliable backend identity and edition matching; it is outside this redesign.

Collections are user-owned ordered mixes. Their search origin is the built-in collection source, not the first contained track's source. Opening a collection always shows the full mix; search-origin or genre filters must not trim its contents. Show actual track origins inside the collection. Use the existing collection ownership resolver and shared metadata; request a shared discriminator if a generic result cannot identify ownership reliably.

### Loading and ranking

Preserve successful responses when another source fails. Recommendations can appear independently of name matching. Use cached source-root metadata when deciding which sources can search; root catalogue discovery must never delay dispatching the independent search requests. Keep the merged name list stable as sources settle; preserve the current merge policy until a separately tested replacement exists. Use per-source Retry and matching placeholders, retain empty-state filter controls, and reject late responses from older queries.

Ranking quality is a separate workstream. Review representative real queries against their exact returned results before changing order or making stronger relevance promises. Layout changes must not invent scores, infer intent or imply that recommendation quality has improved.

## Catalog and entity pages

### Source and catalog

Use the provider's declared categories, subcatalogs and filters. A homogeneous album catalog defaults to an artwork grid; a generic mixed or unknown catalog retains a usable listing. Infer presentation from shared item types, declared sections and preview metadata, never localized category names.

A mixed discovery page can return its named shelves when opened. In Grid, preview browsable child catalogs with a `discovery` or `library` role and a `carousel` preview as they scroll into view. Give each shelf the full pane width. If a child cannot apply the active filters, keep its link and skip its preview. Place consecutive links side by side in the regular catalog grid, wrapping as needed. Keep them navigable without fetching their contents. List shows the same catalogs as compact links.

Respect the requested preview count. Show up to five tracks as rows and use a horizontal rail for covers or mixed items, preserving the source's order. Size standard covers to fit two and a half across on phones. In wider panes, follow the album grid's density and leave part of the next cover visible to suggest scrolling.

Playable track catalogs with square artwork, such as mixes and radio stations, use cover cards in previews and grids. Opening a cover goes straight to that catalog's track listing. A shelf of mixes can preview its covers without fetching the tracks in each mix.

On square cover shelves, the control beside **View All** offers **Automatic**, **Small preview** and **Large preview**. This includes shelves declared up front, such as Albums and Artists in **My Library → Recently added**. Track rows keep their list layout. Remember the choice per server and shelf ID, independently of Home pins. Small shows a compact, scrollable row. Large uses Home's collage on wide panes and larger swipeable covers on narrow panes. Align the first cover with the heading at the 16dp gutter and keep 22dp between covers.

A new shelf starts in Automatic, which chooses between those same two layouts. Follow a declared card size. With no size hint, use Small unless a wide collage can show every previewed mix and the compact row would need scrolling. Keep **View All** available on browsable discovery and library shelves so the full catalog and its actions remain reachable.

Show catalog title, optional description, source attribution, applicable filter controls and Pin when eligible. A paginated listing continues scrolling without an extra View all step. On a sectioned catalog overview, a truncated section's **View All** opens its actual declared catalog and applicable filters. Hide the action when the complete section is already shown.

Use a shared collapsing header for every catalog and playlist page. Place Pin immediately beside the Playfair title, with attribution 4dp below; a playlist, which is not pinned, ends the title's line with its heart where its source keeps favourites, at the right gutter, drawn as Pin is and joining the bar as Pin does, as the bar's last control before the connection dot. The identity starts directly under the top navigation; a searchable folder starts its actions at the right of the expanded identity, moving them into the transparent toolbar on collapse. The divider sits 12dp below whatever ends lowest. Separate this grouped header from the listing with a 1dp neutral divider aligned to the 16dp content gutters, without another toolbar below it. Keep only supported controls. **Filters** is the bar's on every catalog page as on results, a round glyph pill badged with how many are on, from the page's first frame. Search is the bar's too, however far it has scrolled, so a search reloading the list never moves it: the field itself sits in the bar while it fits beside the identity and other controls, at most 360dp (260dp beside a compact catalog title) and 40% of the pane. Otherwise the bar holds a round search button (a dot while a search is applied) that unrolls a focused field under the bar, right-aligned, capped at 360dp and within 16dp side gutters, and puts it away on Enter, a scroll, Back or the button. Either searches on Enter, not as it is typed, and its clear button resets at once. Where no field shows the search, it is a chip of its own, first among the applied filter chips. Grid/List is the bar's as well, last before the server chip from the page's first frame, so switching never moves it; it folds to one button that switches to the other view where the pane is under 600dp. The bar reads Back, the title, Pin, Search, Filters, Grid/List (set 12dp further apart, as it only changes how the listing is shown) and the server chip; only the title and Pin join it on scroll, ahead of the rest, so nothing else moves. Nothing stays pinned under the bar but the divider; folder actions belong to the toolbar as described below. The identity scrolls with the page and slides under the bar; once the title has passed out of sight, it appears beside Back in the standard uppercase mono top-bar font with Pin. Scrolling back to the top returns them to the expanded header. While the large identity is expanded, omit the small top-bar title. Preserve applied filters and collapsed state when navigating Back. Folder pages keep their trail in the bar; searchable folders hand their actions to the bar as the identity scrolls away, while Drives keeps its fixed toolbar actions. A playlist, and a catalog that declares `can_add`, carries Play all and Enqueue under its identity; the server queues a catalog whole, so while a filter, search, sort or chosen kind narrows its listing they stay in place, disabled, with a tooltip to clear the filters.

During collapse, transfer the title and Pin before the title reaches the viewport edge. Let source attribution follow it up without overlapping the filters. The top bar and status inset stay transparent at every scroll position, including while search is open. Extend every catalog scroll viewport behind them and use the shared quadratic content opacity mask: fully opaque at the toolbar's bottom, transparent at the top of the screen. Keep the catalog art and toolbar controls outside the mask, with initial clearance and keyboard reveal space inside the scroll. Folder actions move outside the content mask when they enter the toolbar; no surface fills in behind the folder header on scroll. Decide control wrapping from width and text size rather than scroll position. Pin stays with the identity until it joins the bar. Check intermediate scroll offsets in both directions, including catalogs with only Pin and enlarged text.

An opened playlist or collection shows its complete ordered track listing directly, fetched and built in chunks as it scrolls. Ignore preview sections on these detail pages and do not add a **View All** step. Playing a row still queues the full playlist by its ID and starts at that occurrence, including tracks not yet loaded. Album and artist detail layouts retain their own identity headers.

### Album

From 528dp of pane width, place album identity and playback controls in a fixed header above the artwork and tracks. Use the Playfair album title with a second line containing the linked artist, source, known year, server-reported track count and complete duration. Keep Back at the left, and crimson **Play all**, neutral **Enqueue** and the connection dot at the right. Align these controls with the catalogue toolbar: share its 6dp side and 2dp vertical insets, scaled control-row height and 8dp gap after Back. Album metadata sits below that row and never shifts the controls down; the connection dot retains the same right inset. Measure both action labels at the current text size and retain both labels when they fit alongside a readable title; otherwise switch both to icon buttons together, with tooltips and accessible names. Compact actions use a 40dp circular face and centered 20dp icon inside a 48dp square touch target, independent of text size. Both actions stay reachable while the tracks scroll. Where the album's source keeps favourites, its heart follows Enqueue: a neutral 20dp glyph in a 48dp target, outlined and filled once marked, counted with the fixed controls when the title's room is measured. Details fit under the title where possible; otherwise move them to a full-width row below the controls, aligned with the title, and wrap artist, source and extent as needed. Never hide details in a horizontal scroller. When the measured header would leave too little space for a readable track row, place the wrapping details at the start of the track listing so they remain reachable. Decide from the actual header height and remaining viewport, including enlarged text; restore the details to the header when they fit again. Preserve system text scaling.

Below the header, maximize the square cover within both the available height and the space left beside a readable track column. Reserve 552dp for tracks, increasing with text size and capped at 69% of the pane on narrower layouts. Give the artwork 16dp horizontal and 12dp vertical gutters. The cover grows until it meets the lower gutter or the track-column boundary; retain its aspect ratio and keep it fixed while the list scrolls. Start the tracks beside the top of the cover, retaining disc headings but omitting the redundant TRACKS heading. Extend the track viewport behind the entire transparent header and system inset. Use Home’s shared quadratic opacity mask, with its extent matching the measured header height, so tracks fade as they scroll beneath the bar. Reserve that height plus 12dp inside the listing for initial placement and keyboard reveal. Keep artwork and header controls outside the mask; header growth from wrapped metadata updates the cover’s available height too. Compact track rows have a 52dp minimum height and grow with content. Resizing between phone and wide layouts preserves loaded tracks and pagination.

Below 528dp, retain the existing phone layout: the cover behind the shaded album identity, its title's line ended at the right gutter by the album's heart where its source keeps favourites, followed by Play all, Enqueue and the complete ordered tracks in one scrolling page. The phone toolbar and artwork retain their existing scrolling and shade behavior. Optional album information stays on this page.

Missing metadata must produce a compact useful header, not empty labels or an unnecessarily large banner. Artist navigation requires a returned stable relationship. Additional credits, label, booklet, edition and release-quality information depend on shared optional metadata, not title parsing or the current player's signal data.

### Artist

Show portrait or fallback, name, source and known album count. Pin stands beside the name, and the artist's heart, where the source keeps favourites, ends the name's line at the right gutter; Grid/List ends the line below, beside the source, so the two never meet however the name wraps. Each joins the top bar once it has scrolled under it and returns on scrolling back: Pin and the heart first, the heart last before the connection dot, then Grid/List, coming in left of Pin so neither moves. Where Pin and the heart would leave the name under 120dp (scaled with text size), Pin goes under the name instead, its glyph at the name's edge; the heart stays on the name's line. Albums is the initial complete paginated relation when available. Offer Tracks when declared; About requires actual biography data. If only one relation exists, show it directly without an empty tab set. Preserve other provider-declared relations through their returned labels until shared typed relations are available.

Artist tabs switch content without adding history entries. Albums and Tracks use their appropriate complete views, replacing the current pattern of two short lists that both require View all.

### Playlist and collection

Show cover or collection mosaic, title, description, owner when known, count and duration, then the full ordered tracks. Keep provider playlists distinct from user collections and expose editing only when supported. A collection's source summary may describe the mix; each track retains its actual origin.

Use metadata columns at wide sizes and compact rows at narrow sizes. Preserve duplicates as distinct occurrences and provide existing editing, selection and reorder controls. Browsing into an entity must not lose pending collection edits.

### Folder

A folder page's way back is its folder path, in My Library, Drives and every source alike. Opening a folder goes one level down; Back and Up one folder go to the folder enclosing the one shown, and a crumb to the folder it names, leaving the folders below it behind. Nothing is stacked, so Back from there goes on up, and only Back from the page's top leaves the page. A folder walked down from comes back as the visit it was; a folder the page reopened on, with nothing walked above it, moves up in place, as if it had been walked to. The trail preserves the real path and sits in the top bar after Back, in place of the page's title, its last crumb the folder shown; declared actions stay. A folder walked back into, up the trail or down again, opens where it was left with what it had loaded, for the 32 folders left last on the server. Keep subfolders and tracks understandable using the provider's ordering contract.

Folder actions use the top row beside the trail when the source has no search or filters and the measured action labels fit with a readable trail, Back, Pin and connection status. This lets Drives use the spare toolbar space. My Library's searchable folders start differently: align their labelled actions right beside the expanded title. Where they do not fit beside it, set them below it across the pane, Play all and Enqueue at its start and Up one folder at its end. Below the title, they rise with the page as the identity scrolls away until they rest 8dp under the bar, then the toolbar holds them there just as they were, labels and alignment unchanged, in a transparent row of its own; the listing fades out beneath that row as beneath the bar, and does not move when the toolbar takes them over. Beside the title, as the identity scrolls away, transfer those same controls into the top bar, aligned right just before Search, Filters and connection status, where the measured labelled controls fit there with a readable breadcrumb. Give the breadcrumb area a 300dp target, scaled with text size, allowing one 8dp spacing step of flexibility when the controls almost fit. Keep Search expanded while its field fits beside that title area and the folder actions currently in the toolbar. As actions enter the bar, fold Search into its magnifying-glass button if needed; tapping it opens the bounded field below the toolbar. Keep the current folder name free to use the remaining breadcrumb width; ancestor crumbs retain their 160dp cap. Preserve search drafts, selection and focus when resizing moves the field. Where the bar has no room for them as they are, never fold them to icons: hold them under the bar as those from below the title are, in the same transparent row (16dp side and 8dp vertical padding). The identity fades over the first half of the collapse, and in the second the actions spread across the pane as they rise, Play all and Enqueue to its start while Up one folder keeps its end, so the toolbar takes them over laid out as they would be below the title. Scrolling back to the top restores the actions beside the title. Keep storage actions in their existing More menu when they cannot fit, and Up one folder at the trailing end. Toolbar controls remain outside the scrolling-content mask; extend the fade, initial clearance, keyboard reveal obstruction and fast-scroller inset to the bottom of the full toolbar. Resizing preserves the listing's position and pending action state.

The fast scroller's thumb keeps below the full folder toolbar, as does the alphabet index that takes its place in a My Library folder of 15 or more subfolders, except among a long run of the folder’s tracks. Held over subfolders, which list by name, a 56dp `surfaceOverlay` bubble beside it shows the initial of the folder at the top; tracks, listed by file name, get none, and nor does any other listing, whose order is not known to be by name. Rows above a folder reopened far down do not load their artwork. Folder layouts remain catalogs for pin eligibility where the shared model declares that relationship.

A folder page filters as its source declares, like any catalog: the bar's search (hinted with the folder shown's name) and **Filters** narrow the folder shown and every folder walked into under it, the applied chips sit under the folder's actions, and the page's own shelves at its top narrow by the same filter, one that cannot honour it leaving. Play all and Enqueue queue a folder whole, so while a filter narrows it they stay in place, disabled, with the tooltip to clear the filters. What a filter keeps is the source's to say: the local library keeps the tracks it matches by title, artist, album or path within their music source, and the subfolders holding any, each still described whole.

### Drives

Drives (source `drives`, API 0.21) is the server's own source for every volume it has mounted: USB drives, NFS shares and extra disks. It is temporary music, played from its files without indexing; My Library is the permanent collection. It is a source like any other in Home's line and the rail, sorted by name, and it is there only while a drive is mounted, as it declares catalogs only then. In the rail it carries a hard-drive icon (`hard_drive_outlined`) and, on it, a neutral badge with the count the server gives the source (`count` in the modules list), here the drives. With one drive mounted it opens straight on that drive's folders; with several, on one folder row per drive, each drawn as what it is: a USB flash drive, a network share, a disk. Its pages are folder pages: tags and covers come from the files, file names stand in for missing titles, and nothing is searched or filtered. Where a row has no art it draws the icon the server names for it (`BrowseItem.icon`): a note for a track, a filled folder for a folder, never made-up album art. Its pages are `live` (`Catalog.live`): each is listed again, behind the rows it had, when it is shown again and when the app comes back to the front, so files copied to a drive appear. They are `on_storage` (`Catalog.on_storage`): unplugging a drive closes every source with pages on storage, a drive plugged in where another was lists its own folders, and only such pages carry the drive's own icons. The app never checks for Drives by name.

A drive's folder carries a neutral **Add to library** pill after Play all and Enqueue, led by the library's own source tile, so it reads as My Library's and not as Add to collection, whose glyph it no longer shares. Once the folder is a library source it reads **✓ In library**, and tapping it offers to take the folder out; a folder held through one above it shows the same pill disabled, as the folder to take out is that one. The top of a removable drive adds an **Eject** icon pill, which closes the Drives pages and says the drive can be unplugged. Where the row has no room for them, as on a phone, they fold into one **⋯** pill that offers both in a sheet, so the actions keep one line. Adding and taking out confirm in a dialog, the decision surface where its button is filled, saying the drive must stay connected or that the files stay where they are and, where the library needs it, that the server restarts. A drive plugged in while the app is open is announced in a toast with the summary the server gives the volume, "SANDISK connected · USB drive · 31 GB", with **Open**, which opens the source whose root is on storage.

## Playback contexts

| Action origin | Required playback context |
| --- | --- |
| Album Play or a track within an album | Complete ordered album; a track selection starts at that track |
| Playlist or collection Play or track | Complete ordered container, including source identities and duplicate occurrence identity |
| Recommendation preview or full recommendation list | That source's complete returned filtered snapshot, up to 20 tracks; start at the chosen track |
| Isolated track in mixed search results | That track; do not treat adjacent albums and artists as a playable queue |
| Queue row | Existing queue occurrence; do not rebuild the queue |

Play replaces the playback context, Play next inserts after the current occurrence, and Enqueue appends. Use container IDs when the backend can expand the intended complete context correctly. A loaded preview or first page must never be mistaken for the whole container.

For starting a particular track in a paginated container, resolve the complete ordered context and stable occurrence before changing playback, or add a shared backend operation that accepts container/filter plus start occurrence atomically. Keep pending and failure feedback visible. Never apply an index from a partial page to a differently expanded queue.

Search filters do not alter the contents of an album or collection after opening it. Preview playback, however, must respect the actual recommendation snapshot and any explicit supported filtering that produced it. Different source groups never merge automatically into one recommendation queue.

## Backend and model boundaries

| Requirement | App work | Shared contract work when needed |
| --- | --- | --- |
| Richer entity pages | Carry the full typed `BrowseItem` into the route and refresh through `getMetadata(id)`; retain already supplied album/artist/playlist fields | Optional credits, release details, biography and release-format metadata |
| Artist relations | Render typed, declared relations and retain generic unknown sections | Stable relation descriptors if the current response cannot distinguish albums, tracks or other relations reliably |
| Collection identity | Use existing built-in ownership metadata and resolver | Explicit shared ownership/entity discriminator if generic results remain ambiguous |
| Correct playback start | Preserve complete context and occurrence IDs | Atomic context/start operation or explicit occurrence identity if the current API cannot guarantee it |
| Source and catalog layout | Use shared capabilities, item types, declared filters and sections | Provider fixes to expose missing metadata or declarations through the SDK |

Home tiles continue to require the explicit `catalogs` capability. `ai_search` is independent; ordinary name search is not gated by either Home catalog availability or smart suggestions. Keep the shipped SDK 3.14 capability and REST API 0.18 pagination contract from [home-catalogs.md](home-catalogs.md), without adding an API-version UI gate. Read all root pages through the shared helper and use returned IDs verbatim.

Catalog audio quality and actual output quality are different data. Display format or resolution only when the relevant release, track or playback response supplies it. Do not derive lossless, hi-res or bit-perfect claims from provider names, filenames or unrelated playback state.

## Visual and accessibility rules

Use existing semantic colour and typography tokens. Playfair Display identifies editorial and entity titles; IBM Plex Sans carries names and metadata; uppercase IBM Plex Mono identifies sections. Preserve the palette's fill-or-outline rule and neutral applied-filter chips. Use source colours through shared module metadata only.

Keep 32dp between major Home sections and 12dp between headings and their content. Validate comparable rhythm on entity pages. Do not add card shadows. Align metadata and actions deliberately; empty space is acceptable when additional content would not help a decision.

All actions have readable labels or tooltips, native selected/disabled semantics and targets of at least 48dp. Keep visible keyboard focus, stable hit areas, semantic row/column relationships and predictable traversal. Artwork beside a readable item name is decorative; standalone meaningful images need accessible identification.

Respect text scaling without clamping. Reflow controls and columns before truncating essential identity. Honor reduced motion and safe areas. Preserve title and artwork space during loading; reuse Home shimmers and matching list/grid skeletons. Unknown totals are not zero, and loaded subtotals are not complete counts.

## Implementation sequence

Each stage produces a reviewable change and passes its relevant acceptance journeys before the next behavior migration.

| Stage | Deliverable | Completion evidence |
| --- | --- | --- |
| 1. Validate the responsive compositions | Render wide album grid, compact list grid, metadata list and album detail alongside Home/Search; tune shared width tokens | Phone, narrow tablet, wide desktop and large-text review; no clipped actions |
| 2. Preserve complete visits | Introduce typed destinations and visit state through the existing search-session boundary | Search/catalog/entity/artist/Back restores metadata, filters, snapshot, focus and item anchor |
| 3. Unify open and play | Route every browsable row/card through one open action; remove inline container expansion after equivalent navigation exists | Same entity opens identically from Home, search and catalogs; explicit Play does not navigate |
| 4. Adapt the shell and listings | Bound the player, audit overlay anchors, add responsive grids, compact items and metadata columns | Resizing preserves playback and the current visit; Grid/List persists independently of pins |
| 5. Build entity templates | Album, artist, playlist, collection and folder pages with real available metadata | Complete relations and ordered tracks; missing metadata and unsupported actions behave correctly |
| 6. Integrate Home and Search | Preserve Home order and pin behavior, existing filtering and local source selection; adapt recommendation groups | Two and three source cases, source failures, saved combinations and mixed collections verified |
| 7. Verify playback and retire legacy state | Audit complete-context commands, pagination and duplicate occurrences; remove unused expansion paths | Queue assertions, paginated start-track tests, no obsolete behavior exceptions or stale documentation |

Correct playback context is a gate for migrating any Play action in stages 3–6; stage 7 is the final audit, not permission to defer correctness. Backend contract additions can proceed separately, with unavailable optional information omitted until supported.

### Code entry points

- [music_player_screen.dart](../lib/screens/music_player_screen.dart): shell split, player hosting, management overlays and pane bounds.
- [search_session_provider.dart](../lib/providers/search_session_provider.dart): query/filter preferences, local source, catalog metadata, expanded sections and history migration.
- [search_session_view.dart](../lib/widgets/search/search_session_view.dart): browsing chrome, page hosting and search overlay anchors.
- [ResultsView](../lib/widgets/search/results_view.dart), [NameMatchesBlock](../lib/widgets/search/name_matches_block.dart) and [InspiredBlock](../lib/widgets/search/inspired_block.dart): preserve the two response sections and their different source-selection scopes.
- [BrowseNavigationScope](../lib/widgets/search_cards/browse_navigation_scope.dart): `openBrowsable` is the one open action for every row and card.
- [browse_detail_provider.dart](../lib/providers/browse_detail_provider.dart): audit page completeness; its bounded fetch cannot serve as proof that a container is fully loaded.
- [data_model.dart](../lib/data_model/data_model.dart) and [browse_filters.dart](../lib/data_model/browse_filters.dart): typed metadata, capabilities, filters and shared contract extensions.

There is no requirement to replace the router package or rewrite unrelated settings. Preserve uncommitted work and migrate one coherent behavior at a time.

## Acceptance journeys

| Journey | Pass condition |
| --- | --- |
| Home pin → album → artist → another album → Back repeatedly | Each visit restores its own content and position; final Back returns to the originating Home preview |
| Search → album → Back | Query, global filters, local source shortcut, full results snapshot and focused item are restored |
| Filtered album catalog → Grid/List → resize → album → Back | Filters and item order are unchanged; the same visible item is recovered and the saved presentation remains selected |
| Wide compact entity list → keyboard traversal | Reading/focus order is left to right, then top to bottom; every action remains reachable |
| Pick Qobuz in the name matches' pills, then search again | Qobuz is picked again where it found anything, else All |
| Select Qobuz under name matches | Only name matches narrow; other successful recommendation groups remain visible and saved global filters are unchanged |
| Change staged filters, then Cancel, Escape or Back | Results and preferences remain unchanged; only the overlay closes |
| Open a complete name-match or recommendation list | It has a proper Back destination; opening it does not overwrite saved global filters |
| Two/three sources, one slow or failing, one without smart suggestions | Successful results persist, order is stable, retry is local and unsupported recommendation groups are absent |
| Play a track from a three-item recommendation preview | The queue contains that source's complete returned snapshot, starting at the selected track |
| Play from page two of an album or playlist | Earlier pages are included in the correct ordered context; duplicate occurrences select correctly |
| Open and play a collection found through Search | The complete mix and order remain intact, with correct per-track source attribution |
| Disable a source or remove a catalog | Saved pins survive; unavailable content has clear state and no false enabled action |
| Empty, partial and complete Home data | No empty pinned heading; collection View all appears only when needed; placeholders match the eventual layout |
| Resize with a filter, pin picker or settings panel open | Overlay remains within the correct pane; Back closes the uppermost surface; playback remains intact |
| Sparse album and artist metadata | No empty About tab, invented quality badge or unrelated provider-specific fallback; available tracks and relations remain usable |

Run `flutter analyze` and targeted navigation, filter, paging, Home and playback tests for the changed code. Include `browse_root_test.dart`, `catalog_sources_test.dart`, `pinned_catalogs_test.dart` and `catalog_home_ui_test.dart` when those surfaces are affected. Validate 320/375dp phones, landscape, the existing tablet boundary, 1440/1920dp desktops, normal and enlarged text, reduced motion, keyboard use, long names and image failures. High-density physical pixels alone are not a separate breakpoint.

## Decisions to validate before implementation completes

- Final player width range, minimum usable pane widths, card sizes and thresholds for compact items or recommendation columns.
- The exact information/compact treatment of List on each homogeneous catalog family; keep the Grid/List control simple and test with realistic names and metadata.
- Which artist relations, collection ownership fields and playback occurrence guarantees need shared backend additions.
- Search ranking and recommendation relevance, evaluated separately with real queries; this does not block a consistent navigation model.

Do not reopen the agreed basics through these tuning decisions: combined Search, saved filter combinations, source-specific recommendations, Home ordering, capability-driven behavior and consistent page navigation remain the design foundation.

## Implementation status

Landed:

- Shell: the player pane sits at the window's right, bounded by `kalinkaPlayerPaneWidth` (30% of the window, 432–440dp), with an 88dp navigation rail (200dp from a 1280dp window, icons beside names) and a browsing pane of at least 480dp, increased with text scaling; toasts and Customise Home follow the same split, and phone sheets open over their owning pane. Wide windows use dialogs: settings and confirmations center in the whole window with a dimmed background; output selector, Filters and Connect point to their controls without dimming. A phone sheet is at most 640dp wide, centred on its pane. Home has no header artwork for now: a subtle crimson radial bloom surrounds the search entry and its prompts, fading out before the bar and the pane's sides; a catalog page's art backdrop fades out over its last 165dp before the player's pane rather than ending at the divider. The resting search entry is centred and at most 575dp wide, and the overlay rises out of it at its width, remeasuring when the window changes. While smart search answers, the server's curated prompts (not the static stand-ins or the experimental pick) sit under the note on which sources answer as 40dp rounded tiles sized to their words, on one line across the pane, centred while they fit and otherwise scrolling sideways right out to its edges (a mouse can drag it), each side fading over 32dp in proportion to what is left to scroll that way, so a line that seems to end on a whole prompt still shows it goes on, a prompt longer than the pane shortened with an ellipsis, each marked by a crimson icon for what it asks for (focus, a drive, sleep, a party…) or else the time of day it was offered for; a tap runs that prompt as a search, word for word. Card rails space their cards' art 22dp apart, size normal cards so about two and a half show across a window of up to 480dp (large cards 1.3125 times that), grow them at half the proportional width increase above 480dp, capped at 1.768 times their size there, and outline the whole card under the pointer, held or focused; each card's frame takes half the space around it, so two outlines side by side meet exactly. The expanded-player mode was dropped: the Now playing display covers focused listening. Both panes share one top bar: browsing's half leads with the wordmark and ends with the connection chip, and the player's half has its view tabs centred and the kiosk entry (or the queue's menu) at its edge, all on one centre line; the divider between the panes starts below the bar and fades in. Where enlarged text leaves the tabs no room between the ends, they take a row of their own. In the wide Now Playing arrangement, where artwork and playback controls fit side by side, the output switch sits in the header immediately before fullscreen as a neutral framed device-name pill, keeping Playing / Queue centred. Its playback row spans the seek bar's width, with a 68dp play/pause button centred, previous and next symmetrically beside it and shuffle/repeat at the ends. In smaller phone sheets and docked panes the output stays with the body, under transport in stacked layouts and below the details beside the cover in near-square layouts; volume stays in the output's own controls and on hardware keys. Wherever a mini-player shows it spans the window from edge to edge, under the rail too: the queue's on a wide window, and the single pane's beside the rail, and the queue's in the player's sheet, which sits exactly where Home's does. The rail, browsing and the server picker end above it, the rail's foot following it as it slides away under a search and back; what covers the mini-player (settings, a renderer's settings, the server picker, the player's sheet) has the rail come down over the rest of it. As the bar widens it adds, from 480dp, previous and next beside a larger play, spaced apart and set off from the output, which replace its sideways swipe; from 600dp shuffle and repeat outside them; then the output by name (720dp), a seekable slider centred between the track and the extras in place of its top line (1000dp), the source (1250dp), album, year and stream format (1550dp) and volume (1750dp). Each information column joins left of the one before with the listings' hairline between, and volume stays shown but greyed while the output's volume is fixed or nothing plays.
- History: every page, complete listing and search is a visit in `SearchSessionState.previousVisits`. Each folder walked into is a visit, and Back, Up one folder and a crumb go up the folder path, unwinding those visits rather than stacking new ones; Back restores the visit's page, filters, folder, query, results snapshot, local source shortcut and artist tab. The latest six visits stay built offstage, so their loaded rows and scroll survive. A search replaced while still loading is asked again on return. The title bar names the page instead of a `HOME ›` path.
- Open and play: every row opens its page through `openBrowsable`; inline expansion, `rowExpansionProvider` and the focus-on-arrival shortcut are gone. Album, playlist and collection rows carry a separate Play. Tracks on album, playlist and collection pages queue the whole container by id and play from their place in it.
- Collections: each collection has its own page with Play all, Enqueue, Edit and its menu. Editing runs there; Back while editing follows the discard guard and stays on the page. The listing keeps New.
- Listings: every catalog listing that is not of tracks offers Grid/List, opening as its catalog's `preview_config` says (`image` and `carousel` as a grid, anything else as rows) until a choice is made for it; the choice is kept per browse item id on the device (`listingPresentationProvider`, the 200 most recent). A shelf's View all is its section's listing, under the section's id and preview; an artist's releases are kept under the artist. While a listing loads it shimmers in the shape it will take: what its catalog's `content_type` declares, else what its first item was when it last loaded; until either is known, a grid waits on a spinner rather than guess (rows shimmer as rows whatever they hold). The same goes for a shelf, and for an artist page until it knows whether it lists releases or tracks. A grid likewise sets its columns by the declared kind or the first item, never by the rest of the listing. A catalog made of sections previews each by what it holds, whatever layout its source suggests: albums, artists and playlists as a sideways Cards rail, the same as a pinned Cards preview, of at least 12 cards (more where the source asks), built only as they scroll into view, and tracks as a list of at most five under the section heading's **View All**; a section that does not say what it holds is judged by its first item. A flat listing that mixes kinds stays one list, so the source's order is kept. A grid sets anything but tracks as artwork cards. A track in a grid stays a row at its list size, inside the cards' frame inset, so it keeps their gutters and the room between them; a grid holding tracks sets its columns 68% wider (235dp minimum, about 370dp wanted, scaled with text size) so the rows' titles have room. A catalog of tracks is rows only. List is always a table, one row per line, for every kind of listing, the collections index and an artist's releases included. Wide rows move metadata into aligned columns (`RowColumns`). Track-only lists show Album from 576dp of row width, Artist from 1000dp and Source from 1200dp where relevant. Give Album at least 200dp of cell width. Narrow catalog layouts hide it, keeping just the artist below the title; mixed search results retain their inline metadata. Other listings retain Details from 600dp, Artist from 800dp and Source from 1000dp. Scale the thresholds with system text size. Shared column widths, 16dp gaps and a fixed trailing gutter align headings with cells without vertical rules; retain subtle horizontal row separators. A list of rows of more than one kind, such as the merged name matches, is not a table: no column titles, and each row says what it is on its own second line, as on a phone, since one column would otherwise hold an album under one row and nothing under the next. Catalog track lists omit the redundant Track type label. Use the performer, then the album artist, then Unknown artist when metadata is missing. A listing in which no row has details — albums from a source that sends no year, size or genre — keeps no Details column, its rows and header alike. Likewise a listing in which no row names an artist — playlists, artists, folders — keeps no Artist column, and its Details take that column's room. Rows keep their type label (Album, Artist, Playlist) on the second line when their details move to a column. The trailing gutter holds a 16dp gap before a row's play button and chevron, so a Details cell never runs into them. Over the first row a header names the columns while any show — Title, Artist, Album, Source and Time for a listing of tracks alone, Name and Details where kinds mix. A folder names them under each group's heading, in that group's terms. A track's format follows its title as a badge of its grade (`TrackFormatBadge`: `HI-RES`, `CD`, `DSD` or a lossy codec) that opens an explanation with its figures when tapped, adds its figures after the source on the widest rows, and is said once in an album's summary where its tracks share it. It reads the optional `mime_type`, `audio_codec`, `sample_rate` and `bits_per_sample` of a track; no source sends them yet, and the local files index already holds them.
- Entity pages: albums put their identity and actions in the top bar from 528dp of pane width, with the largest fitting square cover beside a readable track column, with a linked artist where the album names one by id, and the source said once. Artists have a portrait header, fetched by id when the page was opened without one, with the releases' Grid/List at its far end, its pill ending level with the portrait (one switching button under 600dp), and an Albums or Tracks tab row below only when they hold both. Opening an album or artist page that is already in the history returns to that visit, so cross-links cannot grow Back without end.
- Home and Search: Home's top is centred and symmetric (a crimson ellipse behind the search entry in both smart and plain search), the search entry is bounded to 575dp with 40dp prompts under it, a line of source names follows, and opening one folds the hero away before the page opens down from the bar; collections, shown only once there is one, go across a wide pane, and recommendation groups sit two across when both fit.
- Favourites: where a source lists `favorites`, its tracks, albums, artists and playlists can be marked. Track rows carry a heart after the time (before the + on a wide row, at the row's end on a narrow one), album and playlist covers one in the corner opposite Play, and album, artist and playlist pages one ending the title's line, or after Enqueue in a wide album's bar; Now Playing keeps its own beside the title. All are one toggle over one set of favourite ids per source (`favoritesProvider`), read with `/favorite/ids?sources=` on connect and kept current by the queue socket's `favorite_changed`. A change shows at once; one the server does not make is taken back, the source's favourites read again, and the reason told in the server's words where it gives them.
- Reload: Home, a catalog's shelves and every catalog, folder, album, playlist, collection and artist page reload when pulled down at their top (`PullToRefresh`), even when shorter than the screen, keeping what they show until the new answer lands. A listing reloads from its first chunk, the rest following as it scrolls; a reload that fails leaves the page as it was and says *Could not reload*. An artist page also asks again whether it holds releases, tracks or both. A collection being edited and search results do not reload: a pull would drop the edit or run the search again.

Still open:

- Restoring the visible item in catalogue grids when their column count changes on resize. Search results grids now preserve the item ID and relative offset; catalogue listings still keep only the scroll offset.
- A heart on album, artist and playlist rows in List; they carry one on their covers and page headers only.
- Playlist or collection mosaics in the page header, and a composer column, which the track model does not carry yet.
- Resolving a complete ordered context for artist tracks and filtered container listings, which still queue the loaded rows.

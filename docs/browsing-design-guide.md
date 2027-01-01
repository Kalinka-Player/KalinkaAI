# Browsing and playback

Keep browsing independent of playback. A listener can start an album, open another source,
change its filters and return to the album without changing the queue.

## Choose the change point

| Task | Start here | Regression test |
| --- | --- | --- |
| Shell, rail, player or Back | [MusicPlayerScreen](../lib/screens/music_player_screen.dart) and [shell navigation](../lib/widgets/shell_navigation.dart) | [Shell navigation](../test/shell_navigation_test.dart) |
| Search, destination history or filters | [SearchSessionNotifier](../lib/providers/search_session_provider.dart) | [Search session](../test/search_session_test.dart) |
| Mounting visits, scroll position or toolbar | [SearchSessionView](../lib/widgets/search/search_session_view.dart) | [Visit restoration](../test/search_session_view_mount_test.dart) |
| Listing, entity page or paging | [CatalogPageView](../lib/widgets/search/catalog_page_view.dart) and [browse details](../lib/providers/browse_detail_provider.dart) | [Catalog sections](../test/catalog_sections_test.dart) |
| Pinning, source visibility or preview layout | [Home catalogs](home-catalogs.md) | [Adaptive Home](../test/adaptive_home_test.dart) |
| Settings or output configuration | [Settings guide](settings-design-guide.md) | [Renderer settings](../test/renderer_settings_test.dart) |

## Navigation and state

1. Check `canBrowse`, `canAdd` and `canEdit` independently. Use
   [openBrowsable](../lib/widgets/search_cards/browse_navigation_scope.dart) for rows, cards and
   metadata links. It respects the local navigation scope. Preserve the exact server ID, including
   its source. Matching names or artwork do not establish identity.
2. Open an entity or **View all** as a visit. Keep source and destination histories separate.
   Preserve the query, filters, results, selected tab, folder path and scroll position on Back.
   Use `visitId` when two visits to the same catalog need independent state.
3. Change a tab or listing layout within the current visit. Going up a folder or choosing a
   breadcrumb unwinds the path. Avoid pushing a second copy of a parent folder.
4. Let the active editor or overlay handle Back first. When editing a collection, resolve
   unsaved changes before leaving the page. Keep offstage visits out of keyboard traversal.

History holds up to 40 prior visits. The view retains a smaller set of six mounted visits.
Support restoration after eviction. A newer query, refresh or server change must invalidate
late responses from the previous request.

## Shell and player

Use `kalinkaNavigationRailWidth`, `kalinkaPlayerPaneWidth` and `kalinkaSplitLayout` from
[app_theme.dart](../lib/theme/app_theme.dart). Measure content against its pane after the rail
and player take their space. Account for text scaling. A 1024 × 600 kiosk normally has one
content pane. A wide window can keep Now Playing or Queue on the right.

- Keep playback controls usable while browsing. Reserve the mini-player's height once. Check
  the last row above the bottom safe area and with the keyboard open.
- Use [shared toolbar metrics](../lib/widgets/search/browse_toolbar_metrics.dart) for Back,
  Search and connection status. Keep actions reachable as a title wraps or a header collapses.
  Preserve the [catalog header](../lib/widgets/search/catalog_sliver_header.dart) handoff of
  artwork, title and Pin without duplicating focus targets.
- Keep a single vertical scroll owner per page. Build long lists lazily. Balance short lists
  down each column in reading order. Preserve item identity, selection and focus across resizes.
- Reuse [shared controls and colours](../PALETTE.md). Expose an action on touch and keyboard
  even when the desktop version reveals it on hover.
- In [Now Playing](../lib/widgets/now_playing_content.dart), check the artwork, output selector,
  transport and queue preview together. Short landscape panes can put controls beside the cover.
  Keep the output selector accessible when the header runs out of space.
- On [kiosk standby](../lib/widgets/kiosk/kiosk_standby.dart), **Play queue** and the remote's
  Play key start the [previewed track](../lib/providers/kiosk_standby_provider.dart). A fresh
  or finished queue starts at the beginning. **Resume** retries a failed track.
  **From your library** uses My Library's **Albums you may like** preview when available.
  Selecting a cover replaces the queue with the full album and plays it from the start.
- The [output picker](../lib/widgets/renderer_switcher.dart) separates playback, configuration
  and upgrades. Opening another renderer's settings must leave the playing renderer unchanged.

## Release announcements

[AnnouncementBanner](../lib/widgets/announcement_banner.dart) shows Home what an installed release
needs the listener to know. Its words come from a `> [!IMPORTANT]` callout in that release's notes,
through the server's `GET /server/release_notes` (API 0.32), so a new one needs no app change. See
[how to write one](https://github.com/Kalinka-Player/KalinkaPlayer/blob/main/RELEASING.md#announce-something-in-the-app).

- [announcementProvider](../lib/providers/announcement_provider.dart) picks the earliest installed
  release not closed on this device. Following the link closes it too; the text stays in Settings ›
  General › Release notes. A device counts what a streamer has installed when the two first meet as
  seen, and the app's own releases only when it is new itself.
- A link opens an `https` page or `kalinka:settings/<page>[/<module>]`, where `<page>` is a
  [SettingsDestination](../lib/data_model/settings_destination.dart) other than `output`. Renaming a
  destination breaks links in published notes. Anything else, or a page this streamer does not have,
  opens the release notes on the release announced.
- Close the banner only once its link has opened, so a failure leaves it to try again.
- Hide it on the demo server and while disconnected.

Run `flutter test test/announcement_test.dart test/release_notes_test.dart`.

## Search and filters

[ResultsView](../lib/widgets/search/results_view.dart) combines **Name matches** and
**Inspired by your request** in one viewport. A wide results pane places them side by side
at 900 logical pixels scaled for text. Keep independent loading, error and retry state per
source and response type. Retain successful results when another source fails.

- A submitted query starts with fresh filters. Revisiting Results restores the existing query
  and its choices. Preserve the desired type and filters while slower responses arrive.
- The results filter edits Genre and Source. Reset clears those facets while keeping the query
  and type. Catalog filters come from the catalog schema and apply to that listing. Opening an
  album or collection from filtered results still shows its complete contents.
- Request up to 20 recommendations per enabled `ai_search` source. Show them under All and
  Tracks. Open a source's recommendation list as one visit. Switching recommendation sources
  changes that visit. Preserve the returned order and the filtered snapshot for playback.
- Keep names from different sources distinct. A collection belongs to its collection source,
  regardless of the source of its first track.

## Catalog and entity pages

| Page | Preserve |
| --- | --- |
| Catalog | **View all** follows the section's ID and supported filters. [Grid/List](../lib/providers/listing_presentation_provider.dart) is a per-listing device preference, independent of the Home preview. Use the declared default until the user chooses. Tracks use rows. A listing whose total is known is its full length at once: still placeholders, as tall as the cards or rows, hold the places of items to come, and what is in sight loads wherever the list is taken, not all there is up to it. The first request is sized to the pane, and the same placeholders fill the pane until it lands. About a page either side of what is built stays in memory; the rest is reduced to its ID, name and type, and fetched again when scrolled back to. Do not shimmer them. An indexed listing has all its letters from the start where the server gives their positions (`GET /browse/{id}/index`, API 0.32). A My Library folder does too: its letters are its subfolders' alone, and its own tracks follow as one run, headed and numbered from where the server says they start. Without them it loads in order and keeps all it has loaded: the places follow the last loaded letter, where the index stays until their own letters arrive. |
| Album | Use the [album layout](../lib/widgets/search/album_pane_layout.dart) for cover, actions and tracks. Keep linked artist metadata accessible and omit missing fields. |
| Artist | Offer the available releases and tracks. Keep tab state on Back. Pin opens the artist again. |
| Playlist or collection | Preserve order and duplicate occurrences. Offer selection, reordering and editing only where supported. |
| Folder | Keep the [folder trail](../lib/widgets/search/folder_trail.dart), actions and fast scroller clear of one another. Filter within the current folder. A folder walked back into opens where it was left, with what it had loaded, however far down. Where the source says what a folder holds (`Catalog.contents`, API 0.33), its row does too: **Folders**, then the badges its own tracks would carry, most common first. A wide row sets them under **TYPE**, in the column tracks give their artist; a narrower one on its second line. Tracks deeper down do not count, and a source that says nothing, such as Drives & shares, keeps its plain rows. |
| Drives & shares | Group mounted volumes under **Drives** and **Network shares**. Place the eject icon before the chevron and highlight the full row behind both. Show the icon on the row and at the volume root when the streamer allows eject or unmount. When the streamer offers `storage.smb`, place SMB and NFS discovery under **Available on your network**, with Refresh in its heading and **Connect manually** last. Ask for guest or account access on SMB. Open NFS exports directly. Keep credentials out of navigation and saved app state. [Add to library](../lib/widgets/search/drive_folder_actions.dart) keeps SMB access on the streamer or offers **Mount after restart** for NFS. |

Use the [alphabet index](../lib/widgets/alphabetical_list.dart) for eligible My Library listings
in both layouts. Its thresholds are 30 items for alphabetical listings and 15 subfolders for
folders. Preserve the server's ordering and the offset below the sticky header.

The [index rail](../lib/widgets/alphabet_index_rail.dart) takes ordered entries with stable IDs, an active index and callbacks for selection and focus transfer. Keep measured anchors in `AlphabeticalList` and page requests in `InfiniteListView`. Only reaching the loaded boundary or choosing the ellipsis requests more groups. On a densely packed index, drag farther left to step through groups precisely. Arrow keys or a remote step one group at a time.

The index behaves the same on every platform and window size. It takes no width: it lies over the list's right edge, hidden at rest. Its letters leave a lane at the very edge where the list's own thumb or scrollbar stays in reach. The index comes out while the list scrolls and fades 1.5 seconds after it stops, unless it is pressed, enlarged or keyboard focused. A mouse moving over it keeps it out; a resting one doesn't. Taking the thumb or scrollbar sends it away. It also stays out while focus frames show and focus is in the list. A wheel or trackpad over it scrolls the list, as anywhere else. In a folder's long run of tracks, from 30, the thumb or scrollbar serves alone. A screen reader keeps it shown.

Hovering only highlights a group. A click, drag or key enlarges the selected group's label and, less, its two neighbours either side. The labels grow in place, so the strip keeps its width and no group moves under the pointer. They shrink 2 seconds after the last use, keeping focus and the selected group. While a finger is held on the strip, a bubble names the group under it, above the finger and to its left where a thumb doesn't cover it, and never above the strip's top.

Gate hearts on `favorites`. A change must update the same item in listings, entity pages and
Now Playing. Keep favourites and their pending state scoped to the source.

Tracks, albums and playlists carry a [⋮ menu](../lib/widgets/search_cards/item_menu.dart): last in a row, and beside the name on a grid card. It is a popup menu under the ⋮, right edges aligned, where `kalinkaUsesPopovers` holds, and a bottom sheet otherwise, in three groups split by dividers: Play now, Play next and Add to queue; Go to album, Go to artist, Open folder and Show file path, which opens the File popup Now Playing uses; then the favourite and Add to collection. Offer only what the item supports: album and artist links whose source has catalogues, a file only where the track has a `filePath`, and never the album or folder page the row is already on. In a list the ⋮ ends at the tile's right edge. An album, playlist or collection row adds a play button once the row is wide enough for a track's Album column; a narrower one leaves playing to the menu. Play now on a track row plays as tapping the row does. While items are being picked, a track row drops the controls after its time and their room, and the TIME heading moves with it. Everything a tap would pick then carries a [selection mark](../lib/widgets/search_cards/selection_mark.dart) on its cover, or in place of its number on an album page: an empty circle, then a check.

In Now Playing, **Copy** in the [Signal path dialog](../lib/widgets/stream_info_dialog.dart)
includes every stage, DSP reading and stream detail, even when **Stream details** is collapsed.
Hide **Copy** in kiosk mode and on the streamer's built-in display.

Now Playing shows the playing track's file as the **File** row of Stream details in its Signal path, asking the server for the path when the queued copy has none. The row opens the [file popup](../lib/widgets/track_file_sheet.dart), which copies the path and opens `folderId` as a visit.

On pull-to-refresh, retain visible content until the replacement succeeds. Restart paging at
the first chunk. A failed refresh leaves the previous page usable. Exclude search results and
collections being edited from the catalog refresh gesture.

## Playback context

**Play** replaces the context. **Play next** inserts after the current occurrence. **Enqueue**
appends. Resolve the context before mutating the queue, including when only one page has loaded.

| Origin | What plays |
| --- | --- |
| Album, playlist or collection | Complete ordered container from the chosen occurrence. Use the container ID when the server can expand it correctly. |
| Catalog with `playIndividually` or an isolated name match | The chosen track or station. Preserve this flag across navigation and pin serialization. |
| Recommendation | The selected source's filtered track snapshot starting at the chosen track. |
| Queue row | That occurrence in the existing queue. |

## Keyboard navigation

Use [app keyboard navigation](../lib/widgets/keyboard/app_keyboard_navigation.dart). Tab cycles
through the app rail, Settings sidebar, toolbar, content, playback bar and Now Playing or Queue.
Skip unavailable areas.
Shift+Tab reverses the order. Restore each area's last valid focus.

- Arrows move between controls and reveal the focused item. Traverse a carousel before leaving it.
  Keep one stop per artwork card. Enter or Space opens it, Shift+Enter plays a playable card,
  Shift+F10 or the menu key opens its ⋮ menu, and selection mode toggles selection.
- Enter starts text editing. Enter or Space starts slider adjustment. Keep arrow navigation until
  editing starts. Back or Escape exits adjustment and preserves the draft. Return focus to the
  caller when a menu closes.
- On a kiosk, test with directional keys, OK and Back. Keep remote repeats separate from
  single activation. Check [remote long presses](../test/remote_long_press_test.dart).

## Verify

```sh
flutter test test/search_session_test.dart test/search_session_view_mount_test.dart test/results_view_test.dart
flutter test test/alphabet_index_rail_test.dart test/alphabetical_list_test.dart test/infinite_list_view_test.dart
flutter test test/catalog_playback_test.dart test/folder_history_test.dart test/collections_edit_test.dart
flutter test test/shell_navigation_test.dart test/shell_keyboard_navigation_test.dart
flutter test test/now_playing_layout_test.dart test/now_playing_navigation_test.dart test/renderer_switcher_test.dart
flutter test test/kiosk_test.dart
```

Check narrow portrait, short landscape, kiosk and split layouts. Repeat with enlarged text
and reduced motion. Exercise a result → album → artist → Back journey during playback.
Check that scrolling, focus, filters and the queue survive.

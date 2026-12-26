# Changing Settings

Start with the [server workspace](../lib/screens/plugin_catalog_screen.dart) or the
[renderer workspace](../lib/screens/renderer_settings_screen.dart). Check which device owns
the value, when the edit takes effect and which capability exposes it.

## Place a setting

Use [SettingsDestination](../lib/data_model/settings_destination.dart) for labels, order and
grouping. Match the [workspace availability checks](../lib/widgets/settings_navigation.dart)
in Overview, navigation and search. A standalone renderer exposes only Audio output and
its available subpages.

| Destination | What belongs here |
| --- | --- |
| Music sources and HiFi control | Source and control plugins respectively. Separate installed entries from available installs. |
| Playback queue | Queue behaviour when `base_config.queue` has fields. |
| Audio output | The output being edited, its device, speaker routing, sound processing and volume. Keep All output settings last in the subpages and below Speaker test. It lists every setting for the selected output, including the ones on the main page, with a search by label or key name. |
| This display | Local Now Playing appearance, clock, date format and idle behaviour. |
| General | Streamer details, time zone, updates, diagnostics and remaining server sections. |
| Network | Requires both a Supervisor API and box status. Gate host name, Wi-Fi and per-interface IP controls independently. |
| Drives & shares | Storage settings and any available live drive and share list. |
| Power & restart | Server restart plus device restart, shutdown and inactivity timer where Supervisor supports them. |
| Expert settings | Last entry under Streamer. Always use the server schema, including when opened from Audio output. |
| Help & Support | Report a problem, local log export, documentation and known issues. The server menu also offers reporting when disconnected. |

For schema changes, check [server grouping](../lib/data_model/configuration_sections.dart),
[renderer grouping](../lib/providers/renderer_dashboard_sections.dart) and the
[settings renderer](../lib/widgets/settings_renderer.dart). Preserve unfamiliar supported
sections. Give each control one owner so plugin enable switches and status views appear once.

## Navigation and layout

- Use [SettingsWorkspace](../lib/widgets/settings_navigation.dart) and the
  [shared top bar](../lib/widgets/settings_top_bar.dart). Measure the available pane at the
  current text scale. Align Back, Search and the connection dot with the
  [catalog toolbar](../lib/widgets/search/browse_toolbar_metrics.dart).
- Wide layouts show Settings above the sidebar and the page title above the content.
  Replace the content in place. Show indented children only for the active parent.
  At the left edge of a row, Left moves to the nearest visible sidebar item, then to
  the app rail. Right moves back through the same panes. Keep the selected item's
  curved crimson marker visible independently of the keyboard focus outline.
  Back exits the workspace after any pending edits are resolved. When plugin information
  is open, Back or the Close button returns focus to the editor's information button
  or the catalog row. Keep drafts intact and mask any revealed password.
- Compact layouts put the parent menu above a small sans-serif title. Use the plugin name
  alone for its editor. Open the same navigation in a bottom sheet. Back returns to the
  parent, then Overview for menu entry. Preserve the return path when a caller opens a
  destination directly.
- Overview uses pairs of tiles where space permits. For an odd count, make the first tile
  full width. Stack tiles on narrow panes. Give the whole tile a pointer cursor and keyboard focus.
- Use [shared controls](../lib/widgets/settings_controls/) and the [palette](../PALETTE.md).
  Put a sentence-case heading above each group. Share one surface and inset dividers across
  related rows. Align trailing status, values and actions to the same edge. Let long labels wrap.

## Edit and apply

1. Route schema fields through [settings bindings](../lib/providers/settings_binding.dart).
   Check the [server](../lib/providers/settings_provider.dart) or
   [renderer](../lib/providers/renderer_settings_provider.dart) provider before adding local state.
   Keep [display preferences](../lib/providers/display_settings_provider.dart) on the controller.
   Offer **This display** under Listening on every controller. Changes apply immediately.
   Show the on-screen keyboard switch only on a [kiosk launch](../lib/providers/kiosk_provider.dart)
   and the return and backlight timers only on the streamer's own display. Other clients
   can dim or go black while full-screen Now Playing is idle. Offer meters only when supported.
2. Preserve drafts, focus and validation across navigation and resizing. Mark pending rows with
   an amber edge and tint without moving the content. Keep Revert, Apply and conflict review
   reachable. If they cannot fit beside the title, align the change count and actions
   with the content below the toolbar. Keep About and Search in their usual positions.
   On exit, allow the user to resolve changes or stay. Retain rejected edits.
3. Use [keyboard navigation](../lib/widgets/keyboard/app_keyboard_navigation.dart) for text
   entry and sliders. Verify focus returns to the initiating control after dismissal.
4. Keep [expert fields](../lib/widgets/expert_field_list.dart) lazy. On wide rows reserve about
   40% for the value with a clear gap from the description. Stack on narrow screens. Avoid entry
   animations, per-row work on hover and rebuilding unrelated editors during typing.

## Make a setting searchable

- Add the visible title, parent context and useful aliases in the
  [search provider](../lib/providers/settings_search_provider.dart). Include section headings.
  Index **Expert settings** and **All output settings** separately when the selected
  output exposes fields. Keep raw paths in each editor's own filter and values out of search.
- Size the [search sheet](../lib/widgets/settings_search.dart) within the space left
  by the system bars and keyboard. Keep the field above the results when space permits.
  If the keyboard leaves too little room for one result, scroll both together.
- Bind a stable anchor to the exact [rendered target](../lib/widgets/settings_search_anchor.dart).
  For example, each **IP configuration** result uses `iface.addressAnchor` and the interface
  label. Searching for `DHCP` must reveal the selected interface even when two are connected.
- Wait for the target and preceding controls to finish layout. Scroll the owning pane and
  highlight once without activating the control. Use `SettingsSearchAnchor.heading` for a
  padded highlight around unframed text. Use `SettingsSearchResult.roomEqCard` for Room EQ
  cards whose titles also match a nested field.

## Device-specific checks

- **Audio conversion.** Show the `core.transcoder` section only on its own subpage, opened
  from Sound processing above Room EQ. Keep it out of All output settings, and shut while
  Direct output is on. Grey out a field whose `active_when` is not met, going by staged
  edits, and keep its (i) usable.
- **Audio output.** Keep the choice of output in the
  [dashboard](../lib/widgets/renderer_settings_dashboard.dart). It only picks the output to
  [edit](../lib/widgets/output_settings_dropdown.dart), from a plain dropdown that never looks
  like the player's output menu. Open the page and switch outputs without a transition.
  Playback moves from the output menu in the player. Say whether an output is active, inactive
  or disconnected. Subpages show the renderer read-only because available pages vary. Start the
  [signal path](../lib/widgets/playback_chain_diagram.dart) level with Device & speakers. Share
  the page scroll, pin the path to the top edge and release it at the end of the settings. Let
  one taller than the pane scroll to its nearer end before it pins. Fold it inline on narrow
  screens. A step with a setting leads to it and outlines it briefly, on Audio conversion for
  what the server did.
- **Room EQ.** Keep Bypass DSP in the [page body](../lib/screens/room_eq_screen.dart).
  Distinguish live adjustments from unsaved presets. Check that
  [speaker routing](../lib/widgets/speaker_routing.dart) respects the available output channels.
- **Plugins.** Keep status and actions right-aligned in the
  [catalog row](../lib/widgets/plugin_catalog_entry.dart). Show publisher and maturity
  badges beside the name only in wide layouts. Keep these details in About on all
  screen sizes. Preserve compatibility checks and restart requirements when changing
  [plugin settings](../lib/screens/plugin_settings_screen.dart).
  While in view, that page keeps its live status lines current: every five seconds while
  they change, then less and less often until it stops. Each read has the server contact
  every music folder and share.
- **Network and storage.** Rename the streamer inside its [details card](../lib/screens/server_configuration_screen.dart).
  The [network host name](../lib/widgets/network/network_settings.dart) is separate. Keep
  [IP edits](../lib/widgets/network/address_editor.dart) scoped to one interface. Leave manual
  share entry last in [network discovery](../lib/screens/drives_and_shares_screen.dart), even
  with no results.
- **Diagnostics.** The [log dialog](../lib/widgets/log_export_dialog.dart) selects the time range
  and offers local renderer logs when supported. Closing the dialog must leave a running export intact.
- **Release notes.** The [dialog](../lib/widgets/release_notes_dialog.dart) under Software updates shows the
  streamer's own copy of the latest notes, so it works offline and on the built-in display. Hide the row
  when the server has none. Show links as plain text on the built-in display, which has no browser.
- **Reporting.** On phones, show the [report form](../lib/widgets/problem_report_form.dart)
  and review in the main pane. Use one text field and put category and time under Report
  details. Back from review restores the draft. A report from an error returns to its caller.
  Wider windows use the dialog. Keep the review, clipboard text and
  GitHub query in sync with the [draft](../lib/data_model/problem_report.dart). Use known values
  for diagnostics. Keep raw errors, file paths, addresses and log archives out of public drafts.
  Both repositories use `.github/ISSUE_TEMPLATE/bug_report.yml`. Keep the `what-happened` and
  `kalinka-server-version` field IDs in both forms and `app-version` in KalinkaAI. The forms
  on the default branches need these IDs before releasing the client.
- **Receivers.** In the [receiver panel](../lib/widgets/receiver_panel.dart), distinguish
  unavailable inventory from an empty one. Respect backend action flags. Never replay a timed-out
  command. Clear revealed passwords and invalidate pending reveals on close, backgrounding or
  loss of availability.

## Verify

Run the relevant group from the repository root.

```sh
flutter test test/plugin_catalog_ui_test.dart test/settings_top_bar_test.dart test/settings_index_test.dart
flutter test test/settings_interaction_test.dart test/settings_keyboard_test.dart test/settings_secret_test.dart
flutter test test/renderer_settings_test.dart test/room_eq_test.dart test/expert_settings_screen_test.dart
flutter test test/network_settings_test.dart test/drives_and_shares_screen_test.dart test/log_export_screen_test.dart test/release_notes_test.dart test/receiver_controls_test.dart
flutter test test/problem_report_test.dart test/playback_error_dismiss_test.dart test/playback_failure_provider_test.dart test/shell_navigation_test.dart
flutter test --platform chrome test/problem_report_test.dart
```

Check phone, 1024 × 600 kiosk and wide panes. Test Back from both entry paths, search jumps,
keyboard focus, unsaved edits and a renderer with fewer capabilities. For current screenshots,
run the widget fixtures with `FLUTTER_ROOT` set to your Flutter SDK and an empty output directory.

```sh
captures=$(mktemp -d)
KALINKA_REVIEW_DIR="$captures" flutter test test/plugin_catalog_ui_test.dart --plain-name 'settings destinations follow capabilities'
printf '%s\n' "$captures"
```

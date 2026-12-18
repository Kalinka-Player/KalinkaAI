# Home catalogs and pins

Use this guide when a source is missing, a pin opens the wrong listing or a preview changes on resize.
For navigation and playback, see the [browsing guide](browsing-design-guide.md).

## Trace a missing source

1. Check the input module in `/server/modules`. It must be enabled and declare `catalogs`.
   The plugin declares `ModuleCapability.CATALOGS` through `InputModule.capabilities()`.
   `ai_search` is independent. An older server with no capability list supplies no catalog tiles.
2. Check the roots returned by `GET /browse`. [browseAllRoots](../lib/providers/browse_root.dart)
   requests 100 items at a time. Advance by the number received. Stop on an empty page or at
   `total`. A short page can have a successor.
3. [catalogSourcesProvider](../lib/providers/catalog_sources_provider.dart) matches the source
   in each root ID to the module name. It keeps the first browsable root per eligible module and
   sorts by display title. Preserve the full server ID. Built-in Drives can qualify.
4. Check the [Home source list](../lib/widgets/home/home_source_list.dart). Receiver controls
   use **Connect**. Avoid probing individual plugins or inferring support from a display name.

Example of the fields used to match a source to a root such as `kalinka:example:catalog:releases`.

```json
{"name":"example","title":"Example Music","enabled":true,"capabilities":["catalogs"]}
```

Plugins supply the subcatalog tree, sections, filter definitions and labels. **View all** opens
the selected section's ID with the filters it supports. Fetch choices from the catalog's filter
values endpoint. Keep plugin-specific taxonomies out of the client.

## Preserve a pin

[PinnedCatalog](../lib/providers/pinned_catalogs_provider.dart) stores a snapshot of the page,
filters, value labels, optional Home name and preview choice. Order comes from the saved list.

- Scope pins to the device and `serverStorageKeyProvider`. A missing key means the server
  identity is still resolving. Keep pins when a source disappears or is disabled.
- Identity is the page ID plus the normalized filter selection. Two filter sets can pin the same
  page. Reordering selections, renaming a pin and changing layout must preserve identity.
- Allow catalogs, including folders, and artists. Direct album and playlist pages have no pin action.
  A tap saves **Automatic**. [Customise Home](../lib/screens/customise_home_screen.dart) edits the
  name, preview and order, and confirms removal. Clearing the name restores the original heading.
- Open the saved destination with its supported filters from the heading or shortcut. A Home name
  changes only the preview. If a catalog vanishes, surface the failure and retain the saved pin.
- Keep the version 3 migration. Legacy compact pins become shortcuts. Other legacy layouts become
  Automatic. Skip corrupt entries individually and serialize writes.

## Choose a preview

| Choice | Behaviour |
| --- | --- |
| Automatic | Respect the source hint. `none` gives a shortcut and a large card hint allows a collage. |
| Small preview | Show content even when the hint is `none`. Use equal covers for album and playlist listings. |
| Large preview | Prefer a lead cover and smaller neighbours where they fit. Fall back to equal covers or ordered rows. |
| Shortcut only | Open the saved destination without fetching a content preview. |

[Folder recognition](../lib/providers/home_pin_content_provider.dart) uses the complete, unfiltered
local folder and canonical album metadata. Require one known album and an exact match of unique
track IDs. Missing totals, extra files, subfolders, duplicates or incomplete pages keep the
folder as rows. Bound verification to 200 children and three additional pages per listing.

Group only adjacent verified folders of the same card size. Each card still opens its own folder,
even if two folders match one album. An artist shows album children when available, otherwise
playable tracks. Preserve source order for mixed children.

## Keep layout independent of fetching

- [Pinned sections](../lib/widgets/home/pinned_catalogs_section.dart) plan for the available pane.
  Wide packing starts at 800 logical pixels scaled for text. Keep phone rails lazy. Wide sections
  wrap or share space. Preserve reading and focus order across columns.
- Share one listing request across layout candidates. Size it in 8, 16, 32 or 64 item buckets.
  Count displayable children. Cache folder verification by unfiltered folder ID and revision.
  [Release unused subscriptions](../lib/providers/home_preview_cache.dart) and invalidate both
  listings and recognition on refresh.
- [Plan sections](../lib/widgets/home/planned_home_sections.dart) after data settles. Coalesce
  resizes, ignore stale results and fall back to a stacked layout on failure. Hover, playback
  and artwork decoding must leave the plan intact. While waiting, preserve scroll extent and
  exclude hidden controls from focus and actions.

## Verify

```sh
flutter test test/browse_root_test.dart test/catalog_sources_test.dart test/pinned_catalogs_test.dart
flutter test test/home_pin_content_test.dart test/home_preview_cache_test.dart
flutter test test/home_section_planner_test.dart test/adaptive_home_test.dart
```

For a layout change, pin two filtered views of one catalog. Rename and reorder them, resize the
pane, then open each and go Back. Check the destination, filters, focus and scroll position.

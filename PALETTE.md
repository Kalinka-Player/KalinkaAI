# Kalinka UI tokens

Use [app_theme.dart](lib/theme/app_theme.dart) for colour values, type styles and common
dimensions. Reuse the component that owns the interaction. Change a shared token only when
the change should apply to every consumer.

## Fill or outline

Choose the treatment by the control's role. A filled **Play all** and a neutral **Enqueue**
can sit beside each other. A filter retains a neutral appearance even when selected.

| Role | Treatment |
| --- | --- |
| Primary action, enabled switch or selected settings segment | Crimson `accent` fill and `textPrimary` content. Each independent track group may have its own primary action. |
| Current selection in an accent pill | `accentSubtle` over `background`, `accentBorder` edge, `accentTint` label. Use the component's blended fill over artwork. |
| Current track or selected Settings destination | Subtle tint with a persistent marker. Keep animated playback bars neutral. |
| Secondary action, applied filter or favourite | Neutral surfaces and icons. Distinguish favourite states by heart shape. |
| Chevron, disclosure arrow, breadcrumb separator, destination or row icon | `textSecondary`, or `textMuted` in sheets. Crimson marks state and actions, never where a row leads. |
| Update available | On Home, overlay an 8dp `statusPending` dot with a thin surface outline on the Settings gear. Inside Settings, mark affected destinations and Software updates. Keep playback and browsing toolbars clear. |
| Release announcement | A neutral `surfaceElevated` card under Home's top bar with the tour's [crimson pulse](lib/widgets/accent_pulse.dart) around it. It pulses four times, then keeps a still edge. Its one action is an `accent` button. |
| Plugin warning or error | The plugin page's status icon in `statusPendingLight` or `statusError`. Inside Settings, place it beside the plugin's name, or beside Music sources or HiFi control while folded. On Home, overlay a filled version on the Settings gear unless an update is available. Use the same browsing and playback limits as the update dot. |
| Filter choices | `surfaceElevated` with `textPrimary` outline and label when selected, `borderDefault` and `textSecondary` otherwise. Reserve crimson for the action. |
| Pending edit | Amber marker and tint. Reserve the marker's space or paint it over the row so the content stays aligned. |
| Keyboard focus | A 2dp `textPrimary` outline, independent of selection and hover. |

Use [KalinkaButton](lib/widgets/kalinka_button.dart) for standard actions.
[ActionPillButton](lib/widgets/search_cards/action_pill_button.dart) distinguishes
`primary` from `accent`. Give a busy action a stable width and block duplicate submission.

## Surfaces and text

| Use | KalinkaColors |
| --- | --- |
| Page and persistent bars | `background`, `surfaceBase` |
| Grouped rows and inputs | `surfaceRaised`, `surfaceInput` |
| Secondary controls and hover | `surfaceElevated`, `surfaceOverlay` |
| Dialog, popover or sheet | `surfaceDialog` with transparent Material surface tint |
| Inset divider and control edge | `borderSubtle`, `borderDefault` |
| Label, description, low-priority hint | `textPrimary`, `textSecondary`, `textMuted` |
| Connection and operation state | `statusOnline`, `statusPending`, `statusOffline`, `statusError` |
| Destructive and confirm actions | `actionDelete`, `actionConfirm` |

Pair status colour with text, an icon or a semantic label. Use `signalAltered` for changed
audio processing. Keep `gold` for existing warm highlights such as the progress gradient.

Choose a `KalinkaTextStyles` role before constructing a style with `KalinkaFonts`.
Use IBM Plex Sans for controls and body text, IBM Plex Mono for paths and technical figures,
and Playfair Display for display titles. Keep section headings in sentence case on Settings
pages. Reserve uppercase labels for navigation groups and other established small labels.

On the integrated display, `KalinkaFonts` names the Noto CJK fallbacks installed by
`kalinka-kiosk`. Keep these fallbacks when styling track credits, library names and paths.
Flutter-pi cannot choose a system font automatically for a missing character.

## Shared controls

- Use [KalinkaBackButton](lib/widgets/kalinka_back_button.dart) for navigation and
  `OverlayCloseButton` for dismissal. Standard pills and round toolbar buttons have a 40dp
  face inside a 48dp target. Keep the artwork-specific Back treatment on phone album pages.
- Use [showKalinkaDialog](lib/widgets/kalinka_dialog.dart) for confirmations and
  [showKalinkaBottomSheet](lib/widgets/kalinka_bottom_sheet.dart) for adaptive editors and
  pickers. Let the shared surface handle safe areas, keyboard insets and scroll limits.
- Keep anchored pickers attached to their caller. The output selector, **Connect** and
  **Filters** use a pointer on wide layouts. Outside taps dismiss them without activating
  controls behind them. Keep settings forms and destructive confirmations centred on wide screens.
- Give unframed highlights padding on all sides. Paint hover, focus and selection without
  shifting content. Ensure long labels wrap and icons have names for screen readers.

For layout and interaction see [browsing](docs/browsing-design-guide.md) and
[Settings](docs/settings-design-guide.md). Run the tests for the shared controls you change.

```sh
flutter test test/kalinka_button_test.dart test/tap_highlight_test.dart
flutter test test/kalinka_dialog_test.dart test/kalinka_popover_test.dart
```

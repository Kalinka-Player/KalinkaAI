# Working on Kalinka

Use the guide for the code you are changing. Each links to the implementation and focused tests.

| Task | Guide |
| --- | --- |
| Style any Flutter UI | [Palette and shared controls](PALETTE.md). Follow the [crimson fill-or-outline rule](PALETTE.md#fill-or-outline). |
| Change a Settings screen, field or search result | [Settings](docs/settings-design-guide.md) |
| Change navigation, search, catalog pages or playback actions | [Browsing and playback](docs/browsing-design-guide.md) |
| Change Home pins, previews or layout | [Home catalogs](docs/home-catalogs.md) |
| Change Android playback routes, notifications or hardware volume | [Android output switcher](docs/android-output-switcher.md) |
| Make a companion change in KalinkaPlayer | Read the server checkout’s `AGENTS.md` first. For API changes, follow its `RELEASING.md`. The SDK and REST API versions may each change at most once between app releases. |

Run the relevant tests from the repository root. For UI changes, check the affected pane
with touch, pointer and keyboard. Use [Flutter captures](docs/settings-design-guide.md#verify)
to review Settings. Keep temporary captures outside the repository. The
[archived prototypes](docs/mocks/README.md) explore earlier designs.

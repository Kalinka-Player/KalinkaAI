# Archived interaction prototypes

These browser demos use sample data. For the Flutter app, follow the
[browsing](../browsing-design-guide.md) and [Settings](../settings-design-guide.md) guides.

Serve the repository root so the demos can load the bundled fonts and JavaScript modules.

```sh
python3 -m http.server 8767 --bind 127.0.0.1
```

Append a path below to `http://127.0.0.1:8767`.

| Path | Interaction to try |
| --- | --- |
| `/docs/mocks/browse-navigation/?screen=album` | Open an artist and go Back. Compare Phone, Tablet and Large text. |
| `/docs/mocks/browse-navigation/?screen=search` | Filter results and open a catalog. Filters persist in browser storage. |
| `/docs/mocks/plugin-catalog/?layout=inline#catalog` | Expand plugin details and simulate an install on the same page. |
| `/docs/mocks/plugin-catalog/?layout=pages#catalog` | Compare the separate details page. Use More states to simulate failures. |

Stop the server with Ctrl+C.

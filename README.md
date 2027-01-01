# gopher-mcp

An MCP server in V for agents to search, browse and read gopher holes over
**RFC 1436**, **Gopher+**, **CSO phone books** and **gophers:// (TLS)**.

Built on V's native `vlib/mcp` (JSON-RPC 2.0, stdio and Streamable HTTP).

## Build

Use the V compiler whose tree contains `vlib/mcp` (here `C:\Users\MR\Projects\v`):

```powershell
$env:TMPDIR = 'C:\Users\MR\AppData\Local\Temp\opencode\gopher-mcp'
$env:VJOBS  = '4'
& 'C:\Users\MR\Projects\v\vnew.exe' -o gopher-mcp.exe src
```

Run as an MCP stdio server (the default):

```powershell
.\gopher-mcp.exe
```

Or over Streamable HTTP (endpoint `/mcp`):

```powershell
.\gopher-mcp.exe --http 127.0.0.1:8090
```

Register in an MCP host (e.g. OpenCode):

```json
"mcp": {
  "gopher": {
    "type": "local",
    "command": ["C:\\Users\\MR\\Projects\\gopher-mcp\\gopher-mcp.exe"]
  }
}
```

Local/test holes require an explicit opt-in (see Security):

```json
"command": ["C:\\Users\\MR\\Projects\\gopher-mcp\\gopher-mcp.exe", "--allow-private"]
```

## Tools

| Tool | Purpose | Key arguments |
| --- | --- | --- |
| `gopher_fetch` | Universal `gopher://` / `gophers://` dispatcher | `url`, `format` (`text`/`json`), `max_bytes`, `max_items`, `encoding`, `strip_dot_terminator`, `gopher_plus`, `fetch_view`, `view` |
| `gopher_browse` | Read a directory menu | `host`, `port` (70), `selector`, `max_items`, `format` |
| `gopher_read` | Read a text or binary file | `host`, `port`, `selector`, `scheme`, `encoding`, `max_bytes`, `strip_dot_terminator`, `format` |
| `gopher_search` | Type-7 search / type-2 CSO query | `host`, `port`, `selector`, `query`, `item_type` (7 or 2), `max_items`, `format` |
| `gopher_cso` | Dedicated CSO phone-book query (structured entries) | `host`, `port` (default 70), `query`, `format` |
| `gopher_find` | Bounded BFS crawl matching titles, URLs and optionally file bodies | `url`, `pattern` (substring, `* glob` or PCRE regex), `max_depth`, `max_nodes`, `same_host`, `include_content`, `regex`, `format` |
| `gopher_info` | Gopher+ item description and optional view content | `url`, `view`, `fetch_view`, `format` |
| `gopher_types` | Reference of item types, protocol support and current limits | none |

Also exposes a `gopher://{host}/{+selector}` resource template (`resources/read`)
and `explore-hole` / `find-in-hole` prompts.

Every menu item is returned with a canonical `gopher://` URL so an agent can
feed it straight back into `gopher_fetch` or `gopher_find`. `gopher_read` and
`gopher_browse` send `selector` verbatim per RFC 1436 (some servers include a
type character in their selectors), so prefer `gopher_fetch` with the exact
`gopher://` URL when following a menu link.

## Protocol coverage

- **RFC 1436 wire:** `<selector>\r\n`, `<selector>\t<query>\r\n` for search,
  dot-terminated menus, dot-unstuffing (`..` → `.`), CRLF/LF tolerance,
  missing host/port inherited from the serving hole, percent-encoded selectors.
- **All item types:** `0` text, `1` directory, `+` redundant server, `7` search,
  `3` error, `h` HTML, `i` informational menu text (Bucktooth extension), `2` CSO
  phone book, `4`/`5`/`6`/`9`/`g`/`I`/`M` binary (base64 + MIME metadata),
  `8`/`T` telnet/TN3270 (link only, never dialed), unknown types returned as base64.
- **Gopher+:** `<selector>\t$\t<view>\r\n`, status line (`+`/`-`/`!`), structured
  `+VIEW:`, `+INFO:`, `+ADMIN:`, `+AUTH:` blocks, automatic RFC 1436 fallback on
  `!`, and `fetch_view` to retrieve a chosen view's content by index, selector or label.
- **CSO phone book (type 2):** both Bucktooth `buphd` (`query <terms>`,
  `fields`, `status`, `siteinfo`, `help`; `-200:` data lines + `200:Ok.` status)
  and classic `ph` (`field=value`, blank-line-separated entries).
- **gophers://:** TLS with certificate validation against the OS trust store or
  a custom CA bundle (`--tls-ca`); `--allow-insecure-tls` is available for local
  testing only.
- **Text bodies:** read until EOF; a trailing `.\r\n` line (sent by many real
  servers such as Bucktooth) is stripped by default — pass
  `strip_dot_terminator: false` for strict RFC 1436 behavior. Encodings `utf8`,
  `latin1`, `cp1252`, `cp437`, `base64` (UTF-8 falls back to cp1252 on invalid
  sequences). Binary MIME is detected from magic bytes (PNG, GIF, JPEG, PDF,
  ZIP, gzip, bzip2, XZ, ELF, PE, OGG, WAV, MP3, MP4, plain text) with the
  item type as fallback.

## Security and limits

By default the server **denies private/loopback/link-local targets** (SSRF
protection). It resolves hostnames and validates every returned IP before
dialing, then dials the validated IP to avoid DNS rebinding.

| Flag / env | Default | Meaning |
| --- | --- | --- |
| `--allow-private` / `GOPHER_MCP_ALLOW_PRIVATE=1` | off | permit loopback/private targets |
| `--allow-host host[:port]` / `GOPHER_MCP_ALLOW_HOSTS` | none | allow a specific host (repeatable) |
| `--connect-timeout-ms`, `--read-timeout-ms` | 5000, 10000 | socket deadlines |
| `--max-bytes` | 262144 | body byte cap |
| `--max-items` | 500 | menu/Gopher+ line cap |
| `--max-depth`, `--max-nodes` | 3, 100 | crawl bounds |
| `--tls-ca <path>` / `GOPHER_MCP_TLS_CA` | OS store | PEM CA bundle for `gophers://` |
| `--allow-insecure-tls` / `GOPHER_MCP_TLS_INSECURE=1` | off | disable TLS verification (testing only) |
| `--http <addr>` | stdio | Streamable HTTP transport |

Selectors/queries containing CR, LF, TAB or NUL are rejected, and terminal
(`8`/`T`) links are never dialed.

## CLI

The same binary supports direct commands for debugging:

```powershell
.\gopher-mcp.exe --allow-private browse gopher://127.0.0.1:70/1
.\gopher-mcp.exe --allow-private read gopher://127.0.0.1:70/0readme.txt utf8
.\gopher-mcp.exe --allow-private search 'gopher://gopher.floodgap.com/7/v2/vs' 'keywords'
.\gopher-mcp.exe --allow-private find 'gopher://gopher.floodgap.com/1' '*.txt'
.\gopher-mcp.exe --allow-private info gopher://127.0.0.1:70/1plus
.\gopher-mcp.exe --allow-private cso gopher.floodgap.com:105 'kaiser'
```

## Tests

Unit tests, an in-process mock gopher server (`src/testsupport/mock.v`,
with test certificates in `testcerts/`), and stdio + HTTP MCP JSON-RPC
end-to-end tests:

```powershell
& 'C:\Users\MR\Projects\v\vnew.exe' -o gopher-mcp.exe src
& 'C:\Users\MR\Projects\v\vnew.exe' -silent test src
```

CI runs build, `v fmt -verify`, and the full test suite on push/PR.

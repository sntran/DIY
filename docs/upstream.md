# The issues of Web and of BEAM.com

The app uses two projects of the same owner: the library
[Web](https://github.com/sntran/web) (`mix.exs`) and
[BEAM.com](https://github.com/sntran/BEAM.com) (`scripts/beam-com.sh`).
This file has the issues that the app found in them, and what the app
does until a fix is there. After a fix, take the row away, and take the
workaround out of the app.

The versions: Web `53af43f` (branch `feat/web-standards-conformance`),
and BEAM.com `dca31ba` (branch `main`).

## Web

| # | Issue | In the app | A fix in Web |
|---|---|---|---|
| W1 | A test cannot answer a request of `Web.fetch/2` with no network: there is no setting and no guide for it. | `DIY.Fetch` calls the function of the setting `:fetch`, and `DIY.Network` (`test/support/network.ex`) gives each host a handler. | A public version of `DIY.Network`: a test gives a handler (`Request` to `Response`), and a process finds the handler of its test through `$callers`. |
| W2 | The library adds near 1.2 MB to `edge.com` (19.3 MB to 20.5 MB). Its files are 2.8 MB, and `idna` has 748 KB more: `idna_data` is 385 KB and `idna_mapping` is 261 KB. | None. | Smaller tables for IDNA. The tables of the old encodings (`Web.Encoding.Indexes`, 196 KB) and of brotli (`Web.Internal.Brotli.Dictionary`, 176 KB) could be packages that an app chooses. |
| W3 | `castore` is always a package of the app (its file has 200 KB), also when the system has certificates. BEAM.com says not to add it. | None: Web uses the certificates of the system first. | Make `castore` optional, as `plug` is. |
| W4 | After `Plug.Parsers`, the body of the request of a handler is empty: `Request.json/1` says "unexpected end of JSON". The guide tells it, but a new Phoenix app has `Plug.Parsers` with `:json` in its endpoint, so each handler of JSON fails at first. | The endpoint parses only forms, not JSON. | Name the cause in the error, and tell in the guide to take `:json` out of the endpoint. |
| W5 | A handler reads a body with no limit of its size: `max_body_size` is `:infinity`. `Plug.Parsers` stops at 8 MB. A person can fill the memory of the VM (128 MB in a Durable Object). | `config :web, max_body_size: 8_000_000`. | A limit for the handlers by default, and a limit for one request. The setting now holds for all the answers of `fetch` too. |
| W6 | There is no public function that waits for a promise and gives its result with no exit (`Web.Promise.wait/1` is private). | `Promise.then(&{:ok, &1}, &{:error, &1})`, then `await/1`. | Make `wait/1` public, with a different name if necessary. |
| W7 | The listener of a signal is `EventTarget.add_event_listener(signal, …)`, but `EventSource` and `Performance` have a function of their own. `AbortSignal.add_event_listener/3` does not exist. | `EventTarget`. | The same function in each module that is an event target. |
| W8 | In a scope of the router with an alias (`scope "/", DIYWeb`), `get "/x", Web, Handler` is `DIYWeb.Web`. | A scope with no alias. | One line in the guide "Handlers". |
| W9 | The groups of `URLPattern` stay percent-encoded, as the Standard says, and the router of Phoenix gives decoded parameters. `Web.decode_uri_component/1` raises for a bad text such as `%zz`. The router also accepts `/x//y` and `/x/y/`, which the pattern refuses: then `exec` gives `nil`. | `URI.decode/1`, and a 404 or a 400 for `nil`. | Tell it in the guide "Handlers", with an example that decodes a group. |

## BEAM.com

| # | Issue | In the app | A fix in BEAM.com |
|---|---|---|---|
| B1 | `main` has no package on npm: the newest is `0.1.0-rc.8`. | `scripts/edge-com.sh` builds an empty program with `--target wasm32`, and takes the directory `cloudflare` of its output. | A command that writes only the runtime, or a package of each merge to `main`. |
| B2 | The file `edge` of the releases changes at each merge, so its SHA-256 is not fixed. The kept builds have other choices of the packages than the default. | `scripts/beam-com.sh` uses a kept build with no `bcrypt_elixir`. | Keep the build with the default choices too. |
| B3 | The tag `latest` of npm is `0.1.0-rc.3`, and `next` is `0.1.0-rc.8`: `npm install beam.com` gives an old one. | None. | Move `latest` at each release. |
| B4 | The guides (`docs/LIBRARIES.md`, `docs/WORKERS.md`) do not name Web. It works with no change: `fetch`, the handlers, `SubtleCrypto` and the compression streams, also in a Worker. | None. | Add it to the list of the libraries. |
| B5 | A browser that goes away without a close frame of its WebSocket gives one line "Uncaught Error: Network connection lost" in the log of `wrangler dev` (10 of 10 lost clients). No socket stays open: the runtime gets the event `close` with the code 1006. A listener for `error` in the runtime does not stop the line. | None: the line does no harm. | One line about it in `docs/WORKERS.md`, so that a person does not look for a fault. |

No issue stops the app.

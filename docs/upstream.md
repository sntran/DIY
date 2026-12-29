# The issues of Web and of BEAM.com

The app uses two projects of the same owner: the library
[Web](https://github.com/sntran/web) (`mix.exs`) and
[BEAM.com](https://github.com/sntran/BEAM.com) (`package.json`).
This file has the issues that the app found in them, and what the app
does until a fix is there. After a fix, take the row away, and take the
workaround out of the app.

The versions: Web 0.5.0 (Hex), and BEAM.com 0.1.0-rc.9 (npm).

## Web

| # | Issue | In the app | A fix in Web |
|---|---|---|---|
| W2 | The tables of the old encodings (`Web.Encoding.Indexes`, 150 KB in `edge.com`) and of brotli (`Web.Internal.Brotli.Dictionary`, 96 KB) are always in the library, also for an app that does not need them. | None. | Packages that an app chooses. |

## BEAM.com

| # | Issue | In the app | A fix in BEAM.com |
|---|---|---|---|
| B3 | The tag `latest` of npm is `0.1.0-rc.3`, and `next` is `0.1.0-rc.9`: `npm install beam.com` gives an old one. | `package.json` names the exact version. | Move `latest` at each release. |
| B4 | The guides (`docs/LIBRARIES.md`, `docs/WORKERS.md`) do not name Web. It works with no change: `fetch`, the handlers, `SubtleCrypto` and the compression streams, also in a Worker. | None. | Add it to the list of the libraries. |
| B5 | A browser that goes away without a close frame of its WebSocket gives one line "Uncaught Error: Network connection lost" in the log of `wrangler dev` (10 of 10 lost clients). No socket stays open: the runtime gets the event `close` with the code 1006. A listener for `error` in the runtime does not stop the line. | None: the line does no harm. | One line about it in `docs/WORKERS.md`, so that a person does not look for a fault. |

No issue stops the app.

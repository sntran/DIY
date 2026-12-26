# The issues of Web and of BEAM.com

The app uses two projects of the same owner: the library
[Web](https://github.com/sntran/web) (`mix.exs`) and
[BEAM.com](https://github.com/sntran/BEAM.com) (`scripts/beam-com.sh`).
This file has the issues that the app found in them, and what the app
does until a fix is there. After a fix, take the row away, and take the
workaround out of the app.

The versions: Web `8588c53` (branch `feat/web-standards-conformance`),
and BEAM.com `dca31ba` (branch `main`).

## Web

| # | Issue | In the app | A fix in Web |
|---|---|---|---|
| W2 | The tables of the old encodings (`Web.Encoding.Indexes`, 149 KB in `edge.com`) and of brotli (`Web.Internal.Brotli.Dictionary`, 95 KB) are always in the library, also for an app that does not need them. | None. | Packages that an app chooses. |

## BEAM.com

| # | Issue | In the app | A fix in BEAM.com |
|---|---|---|---|
| B1 | `main` has no package on npm: the newest is `0.1.0-rc.8`. | `scripts/edge-com.sh` builds an empty program with `--target wasm32`, and takes the directory `cloudflare` of its output. | A command that writes only the runtime, or a package of each merge to `main`. |
| B2 | The file `edge` of the releases changes at each merge, so its SHA-256 is not fixed. The kept builds have other choices of the packages than the default. | `scripts/beam-com.sh` uses a kept build with no `bcrypt_elixir`. | Keep the build with the default choices too. |
| B3 | The tag `latest` of npm is `0.1.0-rc.3`, and `next` is `0.1.0-rc.8`: `npm install beam.com` gives an old one. | None. | Move `latest` at each release. |
| B4 | The guides (`docs/LIBRARIES.md`, `docs/WORKERS.md`) do not name Web. It works with no change: `fetch`, the handlers, `SubtleCrypto` and the compression streams, also in a Worker. | None. | Add it to the list of the libraries. |
| B5 | A browser that goes away without a close frame of its WebSocket gives one line "Uncaught Error: Network connection lost" in the log of `wrangler dev` (10 of 10 lost clients). No socket stays open: the runtime gets the event `close` with the code 1006. A listener for `error` in the runtime does not stop the line. | None: the line does no harm. | One line about it in `docs/WORKERS.md`, so that a person does not look for a fault. |
| B6 | The VM cannot use a binding of the Worker with `fetch`: a binding is only a port (`/env/NAME`). So each email needs a program of `sendmail.js` for the binding `EMAIL`. | `DIY.Mailer` writes the email to the port `/env/SENDMAIL`. `Web.fetch/2` sends it only where the port does not exist. | A host for each binding, for example `http://EMAIL.env/`: the request goes to `fetch` of the binding, or to a function of the Worker. Then the mailer is one `fetch`. |

No issue stops the app.

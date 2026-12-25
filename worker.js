// The entry of the app on Cloudflare Workers: edge.com, the release of the
// app for the WebAssembly runtime of beam.com, with that runtime. "npm run
// build" (scripts/edge-com.sh) writes the two from one beam.com.
import app from './edge.com' with { type: 'bytes' };
import { serve, Beam as Runtime } from './runtime/cloudflare/index.js';
// The NIF libraries in WebAssembly of edge.com (the NIF of DIY.Picture):
// scripts/edge-com.sh writes nifs.js with "beam.com --nif-modules".
import nifs from './nifs.js';
import { port } from './sendmail.js';
// The relay of a home hub: its own Durable Object, with no VM.
import { route } from './relay.js';
export { HubRelay } from './relay.js';

// One Durable Object (the binding BEAM of wrangler.jsonc) runs one VM for
// all the requests: the pages, and the LiveView of each open page.
//
// The env of the VM has one more port, /env/SENDMAIL: an object with
// port(), which sends the emails of the accounts with the binding EMAIL
// (sendmail.js). It is not a binding of wrangler.jsonc, so it needs no
// other Worker, no other object and no migration.
export class Beam extends Runtime {
  constructor(ctx, env) {
    super(ctx, { ...env, SENDMAIL: { port: (stdin, opts) => port(stdin, opts, env) } });
  }
}

const beam = serve(app, { nifs });

export default {
  fetch(request, env, ctx) {
    return route(request, env) ?? beam.fetch(request, env, ctx);
  },
};

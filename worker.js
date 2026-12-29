// The entry of the app on Cloudflare Workers: edge.com, the release of the
// app for the WebAssembly runtime of beam.com, with that runtime. "npm run
// build" (scripts/edge-com.sh) writes edge.com with the beam.com of the npm
// package that has the runtime.
import { env } from 'cloudflare:workers';
import app from './edge.com' with { type: 'bytes' };
import { serve, Beam } from 'beam.com';
// The NIF libraries in WebAssembly of edge.com (the NIF of DIY.Picture):
// scripts/edge-com.sh writes nifs.js with "beam.com --nif-modules".
import nifs from './nifs.js';
import { withEmail } from './sendmail.js';
// The relay of a home hub: its own Durable Object, with no VM.
import { route } from './relay.js';
export { HubRelay } from './relay.js';

// One Durable Object (the binding BEAM of wrangler.jsonc) runs one VM for
// all the requests: the pages, and the LiveView of each open page.
export { Beam };

// The VM sends its HTTP requests with the global fetch() of the Worker. Here
// the URL SENDMAIL_URL is the binding EMAIL, so DIY.Mailer uses only fetch().
globalThis.fetch = withEmail(globalThis.fetch, env);

const beam = serve(app, { nifs });

export default {
  fetch(request, env, ctx) {
    return route(request, env) ?? beam.fetch(request, env, ctx);
  },
};

// The outgoing email of the VM in the Worker. DIY.Mailer sends each email
// with fetch() to the URL SENDMAIL_URL, as to the REST API of Cloudflare
// Email Service.

// Gives a fetch() that sends the emails of SENDMAIL_URL with the binding
// EMAIL. Each other request goes to `fetch`, with no change. Only code of the
// Worker and its VM can call it, so an email needs no token.
export function withEmail(fetch, env) {
  const url = URL.parse(env.SENDMAIL_URL)?.href;
  return (input, init) =>
    (input.url ?? String(input)) === url ? sendmail(new Request(input, init), env) : fetch(input, init);
}

// Sends the email of a request with the binding EMAIL, and answers as the
// REST API.
async function sendmail(request, env) {
  try {
    // The binding has { email, name } where the REST API has { address, name }.
    const { from, ...email } = await request.json();
    const result = await env.EMAIL.send({ ...email, from: { email: from.address, name: from.name } });
    return Response.json({ success: true, errors: [], messages: [], result });
  } catch (e) {
    const status = e.code === 'E_RATE_LIMIT_EXCEEDED' ? 429 : 502;
    const errors = [{ code: e.code ?? status, message: e.message }];
    return Response.json({ success: false, errors, messages: [], result: null }, { status });
  }
}

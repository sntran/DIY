// The outgoing email of the VM in the Worker: the port /env/SENDMAIL
// (BEAM.com, "Ports to bindings"). The object Beam of worker.js puts SENDMAIL
// in the env of the VM. The VM opens /env/SENDMAIL, and gives the JSON of one
// email in the form of the REST API of Cloudflare Email Service, with its
// length as the argument. This code sends it with the binding EMAIL, and
// gives the JSON of the REST API. Only the VM can open a port, so the port
// needs no token, no route and no TLS. It is the same file as sendmail.js of
// mkfifo.com.

// The port of the VM (BEAM.com, "Ports to bindings"): stdin has the JSON of
// one email, and argv is [LENGTH]. The VM cannot end the input of a port
// and still read its result, so the port reads LENGTH bytes. The result is
// the JSON of the REST API, with a status.
export function port(stdin, { argv }, env) {
  return new ReadableStream({
    async start(c) {
      const result = await deliver(await read(stdin, Number(argv[0])), env);
      c.enqueue(new TextEncoder().encode(JSON.stringify(result)));
      c.close();
    },
  });
}

// The JSON of one email goes to the binding EMAIL. The result is the JSON
// of the REST API, with a status.
async function deliver(bytes, env) {
  let email;
  try {
    email = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return failure(400, 'The body is not JSON.');
  }
  try {
    const result = await env.EMAIL.send(message(email));
    return { success: true, errors: [], messages: [], result, status: 200 };
  } catch (e) {
    return failure(e.code === 'E_RATE_LIMIT_EXCEEDED' ? 429 : 502, e.message, e.code);
  }
}

// The first LENGTH bytes of a stream.
async function read(stream, length) {
  const bytes = new Uint8Array(Number.isSafeInteger(length) && length > 0 ? length : 0);
  let n = 0;
  const reader = stream.getReader();
  while (n < bytes.length) {
    const { value, done } = await reader.read();
    if (done) break;
    const part = value.subarray(0, bytes.length - n);
    bytes.set(part, n);
    n += part.length;
  }
  reader.releaseLock();
  return bytes.subarray(0, n);
}

const failure = (status, message, code = status) =>
  ({ success: false, errors: [{ code, message }], messages: [], result: null, status });

// The JSON of the REST API in the form of the binding: an address is
// { email, name } in place of { address, name }, and reply_to is replyTo.
function message(email) {
  const fields = {
    from: address(email.from),
    to: [].concat(email.to ?? []).map(address),
    cc: email.cc && [].concat(email.cc).map(address),
    bcc: email.bcc && [].concat(email.bcc).map(address),
    replyTo: email.reply_to && address(email.reply_to),
    subject: email.subject,
    text: email.text,
    html: email.html,
    headers: email.headers,
  };
  return Object.fromEntries(Object.entries(fields).filter(([, value]) => value !== undefined));
}

function address(value) {
  return typeof value === 'string' ? value : { email: value.address, name: value.name };
}

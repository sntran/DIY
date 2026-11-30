// The tests of sendmail.js (node --test, see package.json).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { port } from '../../sendmail.js';

// A fake binding EMAIL: it keeps each message, or throws `error`.
function fakeEnv(error) {
  const sent = [];
  return {
    sent,
    EMAIL: {
      async send(message) {
        if (error) throw error;
        sent.push(message);
        return { messageId: `<${sent.length}@mkfifo.com>` };
      },
    },
  };
}

// The input of a port: the bytes in parts, and no end (the VM keeps the
// input of the port open while it reads the result).
function stdin(...parts) {
  return new ReadableStream({
    start(c) {
      for (const part of parts) c.enqueue(new TextEncoder().encode(part));
    },
  });
}

async function result(stream) {
  return JSON.parse(await new Response(stream).text());
}

// The port with the JSON of one email (or a text), and its length.
function send(body, env) {
  const json = typeof body === 'string' ? body : JSON.stringify(body);
  return result(port(stdin(json), { argv: [String(new TextEncoder().encode(json).length)] }, env));
}

const email = {
  from: { address: 'noreply@mkfifo.com', name: 'mkfifo.com' },
  to: [{ address: 'me@example.com', name: 'Me' }, 'jo@example.com'],
  reply_to: { address: 'jo@example.com' },
  subject: 'Ticket',
  text: 'Movie: Dune',
};

test('sends the email with the binding, in the form of the binding', async () => {
  const env = fakeEnv();
  assert.deepEqual(await send(email, env), {
    success: true,
    errors: [],
    messages: [],
    result: { messageId: '<1@mkfifo.com>' },
    status: 200,
  });
  assert.deepEqual(env.sent, [
    {
      from: { email: 'noreply@mkfifo.com', name: 'mkfifo.com' },
      to: [{ email: 'me@example.com', name: 'Me' }, 'jo@example.com'],
      replyTo: { email: 'jo@example.com', name: undefined },
      subject: 'Ticket',
      text: 'Movie: Dune',
    },
  ]);
});

test('keeps cc, bcc, html and headers, and makes one address a list', async () => {
  const env = fakeEnv();
  await send(
    {
      from: 'a@mkfifo.com',
      to: 'b@example.com',
      cc: 'c@example.com',
      bcc: [{ address: 'd@example.com', name: 'D' }],
      html: '<p>Hi</p>',
      headers: { 'X-Test': '1' },
    },
    env,
  );
  assert.deepEqual(env.sent, [
    {
      from: 'a@mkfifo.com',
      to: ['b@example.com'],
      cc: ['c@example.com'],
      bcc: [{ email: 'd@example.com', name: 'D' }],
      html: '<p>Hi</p>',
      headers: { 'X-Test': '1' },
    },
  ]);
});

test('gives an empty list for an email with no To', async () => {
  const env = fakeEnv();
  await send({ from: 'a@mkfifo.com', subject: 'x' }, env);
  assert.deepEqual(env.sent[0].to, []);
});

test('refuses a body that is not JSON', async () => {
  const env = fakeEnv();
  assert.deepEqual(await send('not JSON', env), {
    success: false,
    errors: [{ code: 400, message: 'The body is not JSON.' }],
    messages: [],
    result: null,
    status: 400,
  });
  assert.equal(env.sent.length, 0);
});

test('gives 429 for the rate limit of the binding', async () => {
  const failure = Object.assign(new Error('Too many emails.'), { code: 'E_RATE_LIMIT_EXCEEDED' });
  assert.deepEqual(await send(email, fakeEnv(failure)), {
    success: false,
    errors: [{ code: 'E_RATE_LIMIT_EXCEEDED', message: 'Too many emails.' }],
    messages: [],
    result: null,
    status: 429,
  });
});

test('gives 502 for a different error of the binding, with its code or the status', async () => {
  const unverified = Object.assign(new Error('Not verified.'), { code: 'E_SENDER_NOT_VERIFIED' });
  let out = await send(email, fakeEnv(unverified));
  assert.equal(out.status, 502);
  assert.deepEqual(out.errors, [{ code: 'E_SENDER_NOT_VERIFIED', message: 'Not verified.' }]);

  out = await send(email, fakeEnv(new Error('Down.')));
  assert.equal(out.status, 502);
  assert.deepEqual(out.errors, [{ code: 502, message: 'Down.' }]);
});

test('reads LENGTH bytes in parts, and not the bytes after them', async () => {
  const env = fakeEnv();
  const json = JSON.stringify(email);
  const out = port(stdin(json.slice(0, 10), json.slice(10) + 'more'), { argv: [String(json.length)] }, env);
  assert.equal((await result(out)).status, 200);
  assert.equal(env.sent.length, 1);
  assert.equal(env.sent[0].subject, 'Ticket');
});

test('needs no token: only the VM can open a port', async () => {
  const env = fakeEnv();
  assert.equal(Object.hasOwn(env, 'SENDMAIL_TOKEN'), false);
  assert.equal((await send(email, env)).status, 200);
  assert.equal(env.sent.length, 1);
});

test('stops at the end of its input, and reads nothing for a bad length', async () => {
  const short = new ReadableStream({
    start(c) {
      c.enqueue(new TextEncoder().encode('{"to":'));
      c.close();
    },
  });
  assert.equal((await result(port(short, { argv: ['100'] }, fakeEnv()))).status, 400);
  for (const length of ['', '-1', 'x', undefined]) {
    const env = fakeEnv();
    assert.equal((await result(port(stdin('{}'), { argv: [length] }, env))).status, 400, `length ${length}`);
    assert.equal(env.sent.length, 0);
  }
});

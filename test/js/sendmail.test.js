// The tests of sendmail.js (node --test, see package.json).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fc from 'fast-check';
import { withEmail } from '../../sendmail.js';

const SENDMAIL_URL = 'http://mail.internal/send';

// A fake env with the binding EMAIL: it keeps each message, or throws `error`.
function fakeEnv(error) {
  const sent = [];
  return {
    sent,
    SENDMAIL_URL,
    EMAIL: {
      async send(message) {
        if (error) throw error;
        sent.push(message);
        return { messageId: `<${sent.length}@mkfifo.com>` };
      },
    },
  };
}

// The network, where no email must go.
const network = () => assert.fail('The email went to the network.');

// The request of DIY.Mailer with the JSON of one email (or a text).
function send(body, env) {
  const json = typeof body === 'string' ? body : JSON.stringify(body);
  return withEmail(network, env)(SENDMAIL_URL, { method: 'POST', body: json });
}

const email = {
  from: { address: 'noreply@mkfifo.com', name: 'Small Steps Home' },
  to: ['me@example.com'],
  subject: 'Sign in',
  text: 'Open this link.',
};

test('sends the email with the binding, and answers as the REST API', async () => {
  const env = fakeEnv();
  const response = await send(email, env);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    success: true,
    errors: [],
    messages: [],
    result: { messageId: '<1@mkfifo.com>' },
  });
  assert.deepEqual(env.sent, [{ ...email, from: { email: 'noreply@mkfifo.com', name: 'Small Steps Home' } }]);
});

test('changes only the form of the sender, for each email', async () => {
  const text = fc.string({ unit: 'grapheme' });
  const emails = fc.record({
    from: fc.record({ address: text, name: text }),
    to: fc.array(text),
    subject: text,
    text,
  });
  await fc.assert(
    fc.asyncProperty(emails, async (email) => {
      const env = fakeEnv();
      assert.equal((await send(email, env)).status, 200);
      const { from, ...rest } = email;
      assert.deepEqual(env.sent, [{ ...rest, from: { email: from.address, name: from.name } }]);
    }),
  );
});

test('knows its URL as a text, a URL and a Request, and in a different spelling', async () => {
  const init = { method: 'POST', body: JSON.stringify(email) };
  const env = { ...fakeEnv(), SENDMAIL_URL: 'HTTP://Mail.Internal:80' };
  const fetch = withEmail(network, env);
  const url = 'http://mail.internal/';
  for (const [input, options] of [[url, init], [new URL(url), init], [new Request(url, init)]]) {
    assert.equal((await fetch(input, options)).status, 200);
  }
  assert.equal(env.sent.length, 3);
});

test('gives each other request to the network, with no change', () => {
  const answer = new Response();
  const env = fakeEnv();
  fc.assert(
    fc.property(fc.webUrl(), fc.constantFrom(SENDMAIL_URL, undefined, '', 'no URL'), (url, own) => {
      const calls = [];
      const fetch = withEmail((...args) => (calls.push(args), answer), { ...env, SENDMAIL_URL: own });
      const init = { method: 'POST', body: 'text' };
      for (const input of [url, new URL(url), new Request(url)]) {
        assert.equal(fetch(input, init), answer);
        const [[seen, options]] = calls.splice(0);
        assert.equal(seen, input);
        assert.equal(options, init);
      }
    }),
  );
  assert.equal(env.sent.length, 0);
});

test('gives 429 for the rate limit of the binding', async () => {
  const error = Object.assign(new Error('Too many emails.'), { code: 'E_RATE_LIMIT_EXCEEDED' });
  const response = await send(email, fakeEnv(error));
  assert.equal(response.status, 429);
  assert.deepEqual(await response.json(), {
    success: false,
    errors: [{ code: 'E_RATE_LIMIT_EXCEEDED', message: 'Too many emails.' }],
    messages: [],
    result: null,
  });
});

test('gives 502 for a different error, with its code or the status', async () => {
  const unverified = Object.assign(new Error('Not verified.'), { code: 'E_SENDER_NOT_VERIFIED' });
  let response = await send(email, fakeEnv(unverified));
  assert.equal(response.status, 502);
  assert.deepEqual((await response.json()).errors, [{ code: 'E_SENDER_NOT_VERIFIED', message: 'Not verified.' }]);

  response = await send(email, fakeEnv(new Error('Down.')));
  assert.equal(response.status, 502);
  assert.deepEqual((await response.json()).errors, [{ code: 502, message: 'Down.' }]);
});

test('sends nothing for a body that is not an email', async () => {
  for (const body of ['not JSON', 'null', '{}']) {
    const env = fakeEnv();
    assert.equal((await send(body, env)).status, 502, body);
    assert.equal(env.sent.length, 0);
  }
});

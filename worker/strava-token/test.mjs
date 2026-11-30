// node worker/strava-token/test.mjs
import assert from 'node:assert/strict';
import { handle } from './src/index.js';

const env = { STRAVA_CLIENT_ID: '42', STRAVA_CLIENT_SECRET: 's3cret' };
const post = (path, body) =>
  new Request(`https://w.example${path}`, { method: 'POST', body: JSON.stringify(body) });

let sent;
const strava = async (url, init) => {
  sent = { url, form: Object.fromEntries(init.body) };
  return new Response('{"access_token":"a"}', { status: 200 });
};

let r = await handle(post('/token', { code: 'abcdef1234' }), env, strava);
assert.equal(r.status, 200);
assert.deepEqual(sent.form, { client_id: '42', client_secret: 's3cret', grant_type: 'authorization_code', code: 'abcdef1234' });

r = await handle(post('/refresh', { refresh_token: 'rrrrrrrrrr' }), env, strava);
assert.equal(sent.form.grant_type, 'refresh_token');

sent = null;
for (const [req, status] of [
  [post('/token', { code: 'x&grant_type=password' }), 400], // no smuggling extra fields
  [post('/token', {}), 400],
  [post('/other', { code: 'abcdef1234' }), 404],
  [new Request('https://w.example/token'), 405],
]) {
  assert.equal((await handle(req, env, strava)).status, status);
}
assert.equal(sent, null); // none of those reached Strava
assert.equal((await handle(post('/token', { code: 'abcdef1234' }), {}, strava)).status, 500);
console.log('worker ok');

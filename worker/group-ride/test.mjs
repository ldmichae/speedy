// node worker/group-ride/test.mjs
import assert from 'node:assert/strict';
import { handle, Room } from './src/index.js';

// The worker only lets well-formed WebSocket joins through to a room.
const ws = (path) => new Request(`https://w.example${path}`, { headers: { upgrade: 'websocket' } });
let reached = null;
const env = { ROOMS: { idFromName: (n) => n, get: (id) => ({ fetch: async () => ((reached = id), new Response('ok')) }) } };
for (const [req, status] of [
  [ws('/room/abc'), 400],
  [ws('/room/ABC12../x'), 400],
  [ws('/elsewhere'), 404],
  [new Request('https://w.example/room/K7QX2P'), 426],
]) {
  assert.equal((await handle(req, env)).status, status);
}
assert.equal(reached, null);
await handle(ws('/room/K7QX2P?host'), env);
assert.equal(reached, 'K7QX2P');

// A room: fake storage and sockets.
const storage = () => {
  const m = new Map();
  return { get: async (k) => m.get(k), put: async (k, v) => m.set(k, v), deleteAll: async () => m.clear() };
};
const sock = (id, host = false) => ({
  got: [],
  send(t) { this.got.push(JSON.parse(t)); },
  close() {},
  deserializeAttachment: () => ({ id, host }),
});

// Only a host may open a room, of 2 to 8; only a joiner may enter one with a
// route, and only while there is room.
const empty = new Room({ storage: storage(), getWebSockets: () => [] });
assert.equal((await empty.fetch(ws('/room/K7QX2P'))).status, 404);
for (const max of ['', '1', '9', '2.5', 'x']) {
  assert.equal((await empty.fetch(ws(`/room/K7QX2P?host&max=${max}`))).status, 400);
}
const s = storage();
await s.put('route', '{}');
await s.put('max', 3);
const taken = new Room({ storage: s, getWebSockets: () => [] });
assert.equal((await taken.fetch(ws('/room/K7QX2P?host&max=4'))).status, 409);
const full = new Room({ storage: s, getWebSockets: () => Array(3) });
assert.equal((await full.fetch(ws('/room/K7QX2P'))).status, 403);

const [h, b, c] = [sock('h', true), sock('b'), sock('c')];
let open = [h, b, c];
const st = storage();
const room = new Room({ storage: st, getWebSockets: () => open });

// The host sets the route once; a joiner cannot.
await room.webSocketMessage(b, '{"route":{"name":"Fake"}}');
assert.equal(await st.get('route'), undefined);
await room.webSocketMessage(h, '{"route":{"name":"Loop","path":[[0,0],[1,1]]}}');
await room.webSocketMessage(h, '{"route":{"name":"Other"}}');
assert.equal(JSON.parse(await st.get('route')).name, 'Loop');
assert.deepEqual(b.got, []); // routes are not relayed

// Only the host starts the ride, once, and everyone hears it.
await room.webSocketMessage(b, '{"start":true}');
assert.equal(await st.get('started'), undefined);
await room.webSocketMessage(h, '{"start":true}');
await room.webSocketMessage(h, '{"start":true}');
for (const x of [h, b, c]) assert.deepEqual(x.got, [{ start: true }]);
for (const x of [h, b, c]) x.got.length = 0;

// Updates go to the others only, stamped with the sender's id.
await room.webSocketMessage(b, JSON.stringify({ n: 'Ann', m: 120, id: 'c' })); // cannot pose as c
assert.deepEqual(c.got, [{ n: 'Ann', m: 120, id: 'b' }]);
assert.deepEqual(h.got, c.got);
assert.deepEqual(b.got, []);
for (const junk of ['nope', '[1]', 'null', 'x'.repeat(600), '{"route":1}']) await room.webSocketMessage(b, junk);
assert.equal(c.got.length, 1);

// Leaving is announced; the last one out deletes the route.
await room.webSocketClose(b);
assert.deepEqual(c.got[1], { id: 'b', left: true });
assert.ok(await st.get('route'));
open = [h];
await room.webSocketClose(h);
assert.equal(await st.get('route'), undefined);
console.log('group-ride ok');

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
  return {
    get: async (k) => m.get(k),
    put: async (k, v) => m.set(k, v),
    deleteAll: async () => m.clear(),
    setAlarm: async (at) => m.set('alarm', at),
  };
};
const sock = (id, host = false, heard = Date.now()) => ({
  got: [],
  closed: false,
  att: { id, host, heard },
  send(t) { this.got.push(JSON.parse(t)); },
  close() { this.closed = true; },
  deserializeAttachment() { return this.att; },
  serializeAttachment(a) { this.att = a; },
});

// Lets a room accept a socket in node, which has no WebSocketPair (and no
// status 101): returns the new socket's attachment, or the refusal status.
const enter = async (room, path) => {
  let att = null;
  globalThis.WebSocketPair = function () { return [{}, { serializeAttachment: (a) => (att = a), send() {} }]; };
  room.state.acceptWebSocket = () => {};
  try {
    return (await room.fetch(ws(path))).status;
  } catch (e) {
    if (!(e instanceof RangeError)) throw e; // the 101
    return att;
  }
};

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
const full = new Room({ storage: s, getWebSockets: () => [sock('a'), sock('b'), sock('c')] });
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

// Leaving is announced; the group outlives the last one out for a while, in
// case they come back, and is deleted only if nobody did.
await room.webSocketClose(b);
assert.deepEqual(c.got[1], { id: 'b', left: true });
assert.equal(await st.get('alarm'), undefined);
open = [h];
await room.webSocketClose(h);
assert.ok(await st.get('route'));
assert.ok((await st.get('alarm')) > Date.now() + 60_000);
open = [c];
await room.alarm();
assert.ok(await st.get('route')); // someone is back
open = [];
await room.alarm();
assert.equal(await st.get('route'), undefined);

// The host's key makes them host again on rejoining; nobody else's does.
const ks = storage();
const keyed = new Room({ storage: ks, getWebSockets: () => [] });
const key = 'K'.repeat(16);
assert.equal((await enter(keyed, `/room/K7QX2P?host&max=2&key=${key}`)).host, true);
await ks.put('route', '{}');
assert.equal((await enter(keyed, `/room/K7QX2P?key=${key}`)).host, true);
assert.equal((await enter(keyed, `/room/K7QX2P?key=${'X'.repeat(16)}`)).host, false);
assert.equal((await enter(keyed, '/room/K7QX2P')).host, false);
assert.equal(await enter(keyed, '/room/K7QX2P?key=short'), 400);

// A rider gone silent (their network lost) is closed and leaves, so the
// place they held is free for them to come back to.
const alive = sock('a'), dead = sock('d', false, Date.now() - 20_000);
let pair = [alive, dead];
const two = new Room({ storage: ks, getWebSockets: () => pair });
const back = await enter(two, '/room/K7QX2P');
assert.equal(back.host, false);
assert.ok(dead.closed);
assert.deepEqual(alive.got, [{ id: 'd', left: true }]);
pair = [alive, sock('e')];
assert.equal(await enter(two, '/room/K7QX2P'), 403); // still full of live riders

// A rider's last-heard time is kept up as they talk.
const quiet = sock('q', false, Date.now() - 12_000);
await new Room({ storage: storage(), getWebSockets: () => [quiet] }).webSocketMessage(quiet, '{"n":"Q"}');
assert.ok(Date.now() - quiet.att.heard < 1000);
console.log('group-ride ok');

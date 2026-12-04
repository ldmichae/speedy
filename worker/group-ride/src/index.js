// Group rides for the app. One Durable Object per group code holds the
// group's route and size, and relays each rider's updates to the others.
//
//   GET /room/CODE?host&max=N&key=K (WebSocket)  start a group of N riders
//        (2-8): your first message is {"route": {...}}, the route everyone
//        rides. Later, {"start": true} starts the ride for everyone. K is a
//        secret of your choosing (optional) that makes you host again.
//   GET /room/CODE[?key=K] (WebSocket)  join one, as its host again with
//        the host's K. The room sends {"route": {...}, "max": N,
//        "started": bool} first.
//
// Then every rider sends small updates ({"n": name, ...}) about once a
// second; the room passes them on stamped with the sender's "id", says
// {"id", "left": true} when one leaves, and sends {"start": true} (no id)
// to everyone when the host starts.
//
// The code is the only key, so anyone who has it can join; the app makes it
// 6 characters from 32 (~1e9). Nothing outlives the group for long: the
// route is deleted GRACE_MS after the last rider leaves, which leaves time
// to come back after a dropped connection or a redeploy.

const MAX_RIDERS = 8;
const MAX_UPDATE = 512;
const MAX_ROUTE = 1_000_000; // a long route with heights is a few hundred KB
const MAX_KEY = 64;
const GRACE_MS = 10 * 60_000;
// Riders send an update about once a second; this long silent, a connection
// is dead even if the socket has not closed (a lost network closes late).
const SILENT_MS = 15_000;
const HEARD_EVERY_MS = 5_000; // how often a rider's last-heard time is saved

const json = (status, body) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });

export function handle(request, env) {
  const { pathname } = new URL(request.url);
  const code = pathname.startsWith('/room/') ? pathname.slice(6) : null;
  if (code === null) return json(404, { error: 'not_found' });
  if (!/^[A-Z0-9]{6}$/.test(code)) return json(400, { error: 'invalid_code' });
  if (request.headers.get('upgrade') !== 'websocket') return json(426, { error: 'websocket_only' });
  return env.ROOMS.get(env.ROOMS.idFromName(code)).fetch(request);
}

const object = (text) => {
  try {
    const v = JSON.parse(text);
    return v !== null && typeof v === 'object' && !Array.isArray(v) ? v : null;
  } catch {
    return null;
  }
};

export class Room {
  constructor(state) {
    this.state = state;
  }

  async fetch(request) {
    const q = new URL(request.url).searchParams;
    const create = q.has('host');
    const key = q.get('key');
    if (key !== null && (key.length < 16 || key.length > MAX_KEY)) return json(400, { error: 'invalid_key' });
    const storage = this.state.storage;
    const route = await storage.get('route');
    if (create && (route || (await storage.get('max')))) return json(409, { error: 'code_taken' });
    if (!create && !route) return json(404, { error: 'no_such_group' });
    const max = create ? Number(q.get('max')) : await storage.get('max');
    if (!Number.isInteger(max) || max < 2 || max > MAX_RIDERS) return json(400, { error: 'invalid_max' });
    if (this.#live().length >= max) return json(403, { error: 'group_full' });
    if (create) {
      await storage.put('max', max);
      if (key) await storage.put('hostKey', key);
    }
    const host = create || (key !== null && key === (await storage.get('hostKey')));

    const [client, server] = Object.values(new WebSocketPair());
    this.state.acceptWebSocket(server);
    server.serializeAttachment({ id: crypto.randomUUID().slice(0, 8), host, heard: Date.now() });
    if (route) {
      const started = (await storage.get('started')) === true;
      server.send(`{"route":${route},"max":${max},"started":${started}}`);
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, msg) {
    if (typeof msg !== 'string') return;
    const me = ws.deserializeAttachment();
    const now = Date.now();
    if (!me.heard || now - me.heard >= HEARD_EVERY_MS) ws.serializeAttachment({ ...me, heard: now });
    const storage = this.state.storage;
    if (me.host && msg.startsWith('{"route"')) {
      // Set once, by whoever started the group; sent to each rider who joins.
      const body = msg.length <= MAX_ROUTE ? object(msg) : null;
      if (body?.route && typeof body.route === 'object' && !(await storage.get('route'))) {
        await storage.put('route', JSON.stringify(body.route));
      }
      return;
    }
    const body = msg.length <= MAX_UPDATE ? object(msg) : null;
    if (!body) return;
    if (body.start === true) {
      if (me.host && (await storage.get('route')) && !(await storage.get('started'))) {
        await storage.put('started', true);
        this.#send(null, { start: true }); // the host counts down too
      }
      return;
    }
    if ('route' in body || 'start' in body) return;
    // Stamped with the server's id, so nobody can speak as someone else.
    this.#send(ws, { ...body, id: me.id });
  }

  async webSocketClose(ws) {
    this.#gone(ws);
    // The last one out: keep the group a while, in case they come back.
    if (this.#live().every((p) => p === ws)) {
      await this.state.storage.setAlarm(Date.now() + GRACE_MS);
    }
  }

  webSocketError(ws) {
    return this.webSocketClose(ws);
  }

  async alarm() {
    if (this.#live().length === 0) await this.state.storage.deleteAll();
  }

  // Tells the others [ws] left, and closes it.
  #gone(ws) {
    this.#send(ws, { id: ws.deserializeAttachment().id, left: true });
    try {
      ws.close(1001, 'gone');
    } catch {} // already closed
  }

  // The riders still here, after closing any gone silent: a rider back
  // after losing their network must not find their old self taking a place.
  #live() {
    const now = Date.now();
    const [live, silent] = [[], []];
    for (const ws of this.state.getWebSockets()) {
      (now - ws.deserializeAttachment().heard > SILENT_MS ? silent : live).push(ws);
    }
    for (const ws of silent) this.#gone(ws);
    return live;
  }

  // To every rider but [from] (everyone, if null).
  #send(from, body) {
    const text = JSON.stringify(body);
    for (const peer of this.state.getWebSockets()) {
      if (peer === from) continue;
      try {
        peer.send(text);
      } catch {} // a socket on its way out
    }
  }
}

export default { fetch: (request, env) => handle(request, env) };

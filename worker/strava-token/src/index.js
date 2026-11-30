// Strava token exchange for the app. Strava needs the client secret to turn a
// sign-in code into tokens and to refresh them, and a secret shipped inside
// the app can be pulled out of it, so it lives here instead. Only these two
// grants are forwarded; everything else (uploads, routes) goes from the app
// straight to Strava with the rider's own access token.
//
//   POST /token    {"code": "..."}           -> Strava's token response
//   POST /refresh  {"refresh_token": "..."}  -> Strava's token response
//
// Secrets: STRAVA_CLIENT_ID, STRAVA_CLIENT_SECRET (wrangler secret put).

const STRAVA_TOKEN = 'https://www.strava.com/oauth/token';
const MAX_BODY = 4096;

const json = (status, body) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });

// Codes and tokens are short hex/alphanumeric strings; refuse anything else.
const valid = (v) => typeof v === 'string' && /^[A-Za-z0-9._-]{8,512}$/.test(v);

export async function handle(request, env, fetcher = fetch) {
  const { pathname } = new URL(request.url);
  if (request.method !== 'POST') return json(405, { error: 'method_not_allowed' });
  const grant = { '/token': ['authorization_code', 'code'], '/refresh': ['refresh_token', 'refresh_token'] }[pathname];
  if (!grant) return json(404, { error: 'not_found' });
  if (!env.STRAVA_CLIENT_ID || !env.STRAVA_CLIENT_SECRET) return json(500, { error: 'not_configured' });

  const text = await request.text();
  if (text.length > MAX_BODY) return json(413, { error: 'too_large' });
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return json(400, { error: 'invalid_json' });
  }
  const [grantType, field] = grant;
  if (!valid(body?.[field])) return json(400, { error: `invalid_${field}` });

  const res = await fetcher(STRAVA_TOKEN, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      client_id: env.STRAVA_CLIENT_ID,
      client_secret: env.STRAVA_CLIENT_SECRET,
      grant_type: grantType,
      [field]: body[field],
    }),
  });
  // Pass Strava's answer through (tokens, expiry, athlete; or its error).
  return new Response(await res.text(), {
    status: res.status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });
}

export default { fetch: (request, env) => handle(request, env) };

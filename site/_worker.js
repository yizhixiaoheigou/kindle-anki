// Runs at Cloudflare for the two addresses in _routes.json and counts: which file,
// which day, how often. Nothing about who asked is stored. The files themselves are
// served without it, and if counting fails, the answer is the same.
// packaging/website/ has the table, scripts/site-counts.py shows the numbers.
const FILE = /^[\w.-]{1,80}\.(zip|apk|html|ankiaddon)$/;

async function count(env, what) {
  try {
    const day = new Date(Date.now() + 8 * 3600 * 1000).toISOString().slice(0, 10); // in China
    await env.COUNTS.prepare(
      "INSERT INTO counts (day, what, times) VALUES (?1, ?2, 1) ON CONFLICT (day, what) DO UPDATE SET times = times + 1"
    ).bind(day, what).run();
  } catch (problem) {
    console.error("not counted", problem);
  }
}

// The page tells that a download button was tapped.
async function tapped(request, env, context, url) {
  if (request.method !== "POST" || request.headers.get("Origin") !== url.origin) return new Response(null, { status: 404 });
  const name = (await request.text()).slice(0, 100);
  if (!FILE.test(name)) return new Response(null, { status: 400 });
  const file = await env.ASSETS.fetch(new Request(`${url.origin}/download/${name}`, { method: "HEAD" }));
  if (file.status >= 400) return new Response(null, { status: 400 });
  context.waitUntil(count(env, name));
  return new Response(null, { status: 204 });
}

export default {
  async fetch(request, env, context) {
    context.passThroughOnException();
    const url = new URL(request.url);
    if (url.pathname === "/count") return tapped(request, env, context, url);
    const answer = await env.ASSETS.fetch(request);
    // A Kindle looks for an update; not a search engine, and not our own checks.
    if (request.method === "GET" && url.pathname === "/download/update.json" && answer.ok
        && /KOReader/.test(request.headers.get("User-Agent") || "")) {
      context.waitUntil(count(env, "update check"));
    }
    return answer;
  },
};

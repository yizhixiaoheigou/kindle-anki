// site/_worker.js with a pretended Cloudflare: what is counted, and that a
// broken counter changes no answer. Prints ALL OK.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const source = readFileSync(new URL("../../site/_worker.js", import.meta.url), "utf8");
const worker = (await import("data:text/javascript;base64," + Buffer.from(source).toString("base64"))).default;
const HOME = "https://site.example";
console.error = () => {};

async function ask(path, { broken, ...options } = {}) {
  const counted = [], waiting = [];
  const env = {
    ASSETS: { fetch: async (request) => {
      const name = new URL(request.url).pathname;
      const there = ["/download/update.json", "/download/a-v1.0.zip"].includes(name);
      return new Response(there && request.method === "GET" ? "file" : null, { status: there ? 200 : name.endsWith(".html") ? 308 : 404 });
    } },
    COUNTS: broken ? undefined : { prepare: () => ({ bind: (day, what) => ({ run: async () => counted.push([day, what]) }) }) },
  };
  const context = { passThroughOnException() {}, waitUntil: (work) => waiting.push(work) };
  const answer = await worker.fetch(new Request(HOME + path, options), env, context);
  await Promise.all(waiting);
  return { status: answer.status, text: await answer.text(), counted };
}
const tap = (body, origin = HOME, more = {}) => ask("/count", { method: "POST", body, headers: { Origin: origin }, ...more });
const kindle = { headers: { "User-Agent": "KOReader/2026.07.1 (linux; arm)" } };

let result = await ask("/download/update.json", kindle);
assert.equal(result.text, "file");
assert.equal(result.counted.length, 1);
assert.match(result.counted[0][0], /^\d{4}-\d\d-\d\d$/);
assert.equal(result.counted[0][1], "update check");
assert.deepEqual(await ask("/download/update.json"), { status: 200, text: "file", counted: [] }, "only Kindles");
assert.deepEqual(await ask("/download/update.json", { ...kindle, broken: true }), { status: 200, text: "file", counted: [] });

result = await tap("a-v1.0.zip");
assert.equal(result.status, 204);
assert.equal(result.counted[0][1], "a-v1.0.zip");
assert.equal((await tap("b-v1.0.html")).counted.length, 1, "Pages moves .html files");
assert.equal((await tap("a-v1.0.zip", HOME, { broken: true })).status, 204);
for (const name of ["", "none-v1.0.zip", "../a-v1.0.zip", "update.json", "x".repeat(500) + ".zip"]) {
  assert.deepEqual(await tap(name), { status: 400, text: "", counted: [] }, name);
}
assert.equal((await tap("a-v1.0.zip", "https://elsewhere.example")).counted.length, 0);
assert.equal((await ask("/count")).status, 404);
console.log("ALL OK");

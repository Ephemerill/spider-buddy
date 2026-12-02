// Stands between Report a Bug and Discord, so the webhook's address never
// ships in the app. The app posts its report here exactly as it would to
// Discord (multipart: payload_json + files[n]); this checks it over, slows
// down anyone sending too many, and passes a cleaned-up copy on to the
// webhook, which only this Worker knows (the DISCORD_WEBHOOK secret).

const MOST_FILES = 10;
const MOST_BYTES = 10_000_000; // Discord's limit on a server that isn't boosted.

export default {
  async fetch(request, env) {
    if (request.method !== "POST") return reply(405, "Reports are POSTed.");

    // One sender can't flood it, and nor can everyone at once (Discord
    // itself allows a webhook about 30 messages a minute). An IPv6 sender is
    // counted by its /64, since one host can use any address within it.
    const ip = senderKey(request.headers.get("CF-Connecting-IP") ?? "unknown");
    if (!(await env.PER_SENDER.limit({ key: ip })).success) {
      return reply(429, "Too many reports just now.");
    }

    // A real upload always says its size; refuse one that doesn't.
    const length = Number(request.headers.get("Content-Length"));
    if (!request.headers.has("Content-Length") || !Number.isFinite(length)) return reply(411, "Not a report.");
    if (length > MOST_BYTES + 200_000) return reply(413, "Too big.");
    if (!(request.headers.get("Content-Type") ?? "").startsWith("multipart/form-data")) {
      return reply(400, "Not a report.");
    }

    let form, payload;
    try {
      form = await request.formData();
      payload = JSON.parse(form.get("payload_json"));
    } catch {
      return reply(400, "Not a report.");
    }
    if (!payload || typeof payload !== "object") return reply(400, "Not a report.");

    // Only what the app sends, rebuilt: its embed (or a follow-up's line of
    // text), under the app's name, never pinging anyone.
    const clean = {
      username: "Spider Buddy",
      allowed_mentions: { parse: [] },
    };
    if (Array.isArray(payload.embeds) && payload.embeds[0] && typeof payload.embeds[0] === "object") {
      clean.embeds = [cleanEmbed(payload.embeds[0])];
    }
    // (A follow-up's line is always this one, from BugReport.swift.)
    const more = /^More attachments for the report above \(\d+ of \d+\)\.$/;
    if (typeof payload.content === "string" && more.test(payload.content)) clean.content = payload.content;
    if (!clean.embeds && !clean.content) return reply(400, "Not a report.");

    // Only a well-formed report spends the shared allowance.
    if (!(await env.OVERALL.limit({ key: "all" })).success) {
      return reply(429, "Too many reports just now.");
    }

    const out = new FormData();
    out.append("payload_json", JSON.stringify(clean));
    let files = 0, bytes = 0;
    for (const [key, value] of form) {
      if (!/^files\[\d+\]$/.test(key) || typeof value === "string") continue;
      const type = value.type ?? "";
      if (!type.startsWith("image/") && !type.startsWith("video/")) continue;
      files += 1;
      bytes += value.size;
      if (files > MOST_FILES || bytes > MOST_BYTES) return reply(413, "Too big.");
      out.append(`files[${files - 1}]`, value, value.name);
    }

    let discord;
    try {
      discord = await fetch(`${env.DISCORD_WEBHOOK}?wait=true`, { method: "POST", body: out });
    } catch {
      return reply(502, "Discord didn't take it.");
    }
    if (discord.ok) return reply(200, "Sent.");
    // Discord's own say, minus anything that might give the webhook away.
    const status = discord.status === 429 || discord.status === 413 ? discord.status : 502;
    return reply(status, "Discord didn't take it.");
  },
};

function reply(status, message) {
  return Response.json({ message }, { status });
}

// An IPv4 address as it is; an IPv6 one cut to its first 64 bits.
function senderKey(ip) {
  if (!ip.includes(":")) return ip;
  let [head, tail] = ip.split("::");
  const front = head ? head.split(":") : [];
  const back = tail === undefined ? [] : tail ? tail.split(":") : [];
  const groups = tail === undefined ? front : [...front, ...Array(Math.max(0, 8 - front.length - back.length)).fill("0"), ...back];
  return groups.slice(0, 4).map((g) => g.toLowerCase().replace(/^0+(?=.)/, "")).join(":") + "::/64";
}

// The embed's text only, cut to Discord's limits; no links or pictures; the
// author's name only. Fields are capped at 25 and the whole at 6000 characters.
function cleanEmbed(e) {
  const text = (v, n) => (typeof v === "string" ? v.slice(0, n) : undefined);
  const out = {};
  let total = 0;
  const take = (key, v, n) => {
    const t = text(v, n);
    if (t === undefined || total + t.length > 6000) return undefined;
    total += t.length;
    out[key] = t;
    return t;
  };
  if (e.title) take("title", e.title, 256);
  if (e.description) take("description", e.description, 4096);
  const ts = text(e.timestamp, 40);
  if (ts && !Number.isNaN(Date.parse(ts))) out.timestamp = ts;
  if (Number.isInteger(e.color) && e.color >= 0 && e.color <= 0xffffff) out.color = e.color;
  const footer = e.footer && typeof e.footer === "object" ? text(e.footer.text, 2048) : undefined;
  if (footer && total + footer.length <= 6000) {
    total += footer.length;
    out.footer = { text: footer };
  }
  // The reporter's name only, never the author's link or icon.
  const author = e.author && typeof e.author === "object" ? text(e.author.name, 256) : undefined;
  if (author && total + author.length <= 6000) {
    total += author.length;
    out.author = { name: author };
  }
  if (Array.isArray(e.fields)) {
    const fields = [];
    for (const f of e.fields.slice(0, 25)) {
      if (!f || typeof f !== "object") continue;
      const name = text(f.name, 256), value = text(f.value, 1024);
      if (!name || !value || total + name.length + value.length > 6000) continue;
      total += name.length + value.length;
      fields.push({ name, value, inline: f.inline === true });
    }
    if (fields.length) out.fields = fields;
  }
  return out;
}

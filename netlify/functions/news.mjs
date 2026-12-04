import { XMLParser } from "fast-xml-parser";

const feeds = [
  {label: "台灣公共事務", source: "自由時報", url: "https://news.ltn.com.tw/rss/politics.xml"},
  {label: "國際消息", source: "自由時報", url: "https://news.ltn.com.tw/rss/world.xml"}
];
const parser = new XMLParser({ignoreAttributes: true, parseTagValue: false});
const limitBytes = 512 * 1024;
const recentWindow = 36 * 60 * 60 * 1000;

async function readFeed(feed, now) {
  const response = await fetch(feed.url, {
    signal: AbortSignal.timeout(6000),
    redirect: "error",
    headers: {accept: "application/rss+xml, application/xml, text/xml"}
  });
  if (!response.ok || !response.body) throw Error("Source unavailable");

  const stream = response.body.getReader();
  const decoder = new TextDecoder();
  let size = 0;
  let xml = "";
  try {
    for (;;) {
      const {value, done} = await stream.read();
      if (done) break;
      size += value.byteLength;
      if (size > limitBytes) throw Error("Feed too large");
      xml += decoder.decode(value, {stream: true});
    }
    xml += decoder.decode();
  } finally {
    await stream.cancel().catch(() => {});
  }
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) throw Error("Unsupported feed");
  const channel = parser.parse(xml)?.rss?.channel;
  if (!channel || typeof channel !== "object") throw Error("Invalid feed");

  const items = Array.isArray(channel.item) ? channel.item : channel.item ? [channel.item] : [];
  const entries = new Map();
  for (const item of items) {
    if (typeof item?.title !== "string" || typeof item.link !== "string") continue;
    const title = item.title.trim();
    const timestamp = Date.parse(item.pubDate);
    if (!title || title.length > 300 || !Number.isFinite(timestamp)
        || timestamp < now - recentWindow || timestamp > now + 5 * 60 * 1000) continue;
    let url;
    try {
      url = new URL(item.link);
    } catch {
      continue;
    }
    if (url.protocol !== "https:" || url.hostname !== "news.ltn.com.tw"
        || url.username || url.password || url.port
        || !url.pathname.startsWith("/news/")) continue;
    url.search = "";
    url.hash = "";
    entries.set(url.href, {title, url: url.href, publishedAt: new Date(timestamp).toISOString()});
  }
  return [...entries.values()].sort((a,b) => b.publishedAt.localeCompare(a.publishedAt)).slice(0,8);
}

export default async function handler(request) {
  if (request.method !== "GET") {
    return new Response(null, {status: 405, headers: {Allow: "GET"}});
  }
  if (new URL(request.url).search) {
    return new Response(null, {status: 400, headers: {"Cache-Control": "no-store"}});
  }

  const now = Date.now();
  const results = await Promise.allSettled(feeds.map(feed => readFeed(feed, now)));
  const sections = feeds.map(({label, source}, index) => ({
    label,
    source,
    available: results[index].status === "fulfilled",
    items: results[index].status === "fulfilled" ? results[index].value : []
  }));
  const healthy = sections.every(section => section.available);
  const any = sections.some(section => section.available);
  return Response.json({sections}, {
    status: any ? 200 : 503,
    headers: {
      "Cache-Control": "no-store",
      "Netlify-CDN-Cache-Control": healthy
        ? "public, durable, s-maxage=900, stale-while-revalidate=3600, stale-if-error=3600"
        : any ? "public, s-maxage=120" : "no-store",
      "X-Content-Type-Options": "nosniff"
    }
  });
}

import { collectNews, useDailyFallback } from "../lib/news-feed.mjs";

export default async function handler(request) {
  if (request.method !== "GET") {
    return new Response(null, {status: 405, headers: {Allow: "GET"}});
  }
  if (new URL(request.url).search) {
    return new Response(null, {status: 400, headers: {"Cache-Control": "no-store"}});
  }

  const now = Date.now();
  const live = await collectNews(now);
  const healthy = live.every(section => section.available);
  const sections = await useDailyFallback(live,now);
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

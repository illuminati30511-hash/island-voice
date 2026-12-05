const officialChannels = new Set(["UCx-xxxQjzd-NfHqrgIPWTMQ", "UCBVkoTHzszNtJsG7fWaHbsg"]);

export default async function legislatureLive(request) {
  if (request.method !== "GET") return new Response(null, {status:405, headers:{Allow:"GET"}});
  const respond = (event, ttl=60) => Response.json({event}, {
    headers:{"Cache-Control":"public, max-age=" + ttl + ", s-maxage=" + ttl}
  });
  const now = Date.now();
  let configured;
  try {
    configured = JSON.parse(Netlify.env.get("LEGISLATURE_LIVE_EVENTS") || "[]");
  } catch {
    return respond(null);
  }
  if (!Array.isArray(configured)) return respond(null);
  const events = configured.slice(0, 10).filter(event =>
    event && typeof event.title === "string" && event.title.trim() &&
    /^[\w-]{11}$/.test(event.videoId || "") &&
    Date.parse(event.endsAt) > now && Date.parse(event.startsAt) < Date.parse(event.endsAt)
  );
  if (!events.length) return respond(null, 300);

  const key = Netlify.env.get("LEGISLATURE_YOUTUBE_API_KEY");
  let videos = new Map();
  if (key) {
    try {
      const url = new URL("https://www.googleapis.com/youtube/v3/videos");
      url.search = new URLSearchParams({
        part:"snippet,status,liveStreamingDetails", id:events.map(event=>event.videoId).join(",")
      });
      const result = await fetch(url, {
        headers:{"X-Goog-Api-Key":key}, signal:AbortSignal.timeout(4500)
      });
      if (result.ok) {
        const {items} = await result.json();
        videos = new Map(items.map(item=>[item.id,item]));
      }
    } catch {
      // Keep serving the time and official link when status cannot be confirmed.
    }
  }

  const active = events.flatMap(event => {
    const video = videos.get(event.videoId);
    const live = video?.liveStreamingDetails;
    if (video && !officialChannels.has(video.snippet?.channelId)) return [];
    if (live?.actualEndTime) return [];
    const startsAt = live?.scheduledStartTime || event.startsAt;
    const status = live?.actualStartTime && video.snippet.liveBroadcastContent === "live"
      ? video.status?.embeddable && video.status?.privacyStatus === "public" ? "live" : "external"
      : Date.parse(startsAt) > now ? "scheduled" : "waiting";
    return [{
      title:event.title.trim().slice(0,160), videoId:event.videoId,
      startsAt, endsAt:event.endsAt, status
    }];
  });
  const rank = {live:0, external:0, waiting:1, scheduled:2};
  active.sort((a,b)=>rank[a.status]-rank[b.status] || Date.parse(a.startsAt)-Date.parse(b.startsAt));
  return respond(active[0] || null, 30);
}

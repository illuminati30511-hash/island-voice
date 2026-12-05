const archive = "https://www.nasa.gov/?post_type=image-article";
const recent = 14 * 86400000;
const sources = [
  {url:"https://www.nasa.gov/image-article/artemis-iii-crew-inspects-orion/",image:"https://www.nasa.gov/wp-content/uploads/2026/12/ksc-20261117-ph-kls01-0048orig.jpg?resize=1536,1025",date:"2026-12-04",caption:"阿提米絲三號乘員透過獵戶座太空船的窗板開口合影。",credit:"NASA/Kim Shiflett"},
  {url:"https://www.nasa.gov/image-article/approach-above-africa/",image:"https://www.nasa.gov/wp-content/uploads/2026/12/iss075e0279522orig.jpg?resize=1536,1152",date:"2026-12-02",caption:"進步 97 號貨運太空船在阿爾及利亞上空接近國際太空站。",credit:"NASA"}
];
const entities = {amp:"&",quot:'"',apos:"'",lt:"<",gt:">",nbsp:" "};
const tidy = value => (value || "").replace(/&(#39|amp|quot|apos|lt|gt|nbsp);/gi,(_,key)=>key==="#39"?"'":entities[key.toLowerCase()]).replace(/\s+/g," ").trim();

async function html(url) {
  const response = await fetch(url,{redirect:"error",signal:AbortSignal.timeout(4200)});
  if (!response.ok || !response.body) throw Error("NASA source unavailable");
  const reader = response.body.getReader(), decoder = new TextDecoder();
  let body = "", size = 0;
  try {
    while (true) {
      const {value,done}=await reader.read();
      if (done) return body+decoder.decode();
      size += value.byteLength;
      if (size > 2_000_000) throw Error("NASA response too large");
      body += decoder.decode(value,{stream:true});
    }
  } finally { await reader.cancel().catch(()=>{}); }
}

export function readArticle(body,url,now) {
  const date=body.match(/<meta\b[^>]*\bname=["']parsely-pub-date["'][^>]*\bcontent=["']([^"']+)["']/i)?.[1];
  const time=Date.parse(date);
  if (!Number.isFinite(time) || time < now-recent || time > now+300000) return null;
  for (const [,figure,creditRaw] of body.matchAll(/<figure\b[^>]*>([\s\S]*?)<\/figure>\s*<figcaption\b[^>]*>\s*<div\b[^>]*class=["'][^"']*\bhds-credits\b[^"']*["'][^>]*>([^<]+)<\/div>/gi)) {
    const credit=tidy(creditRaw);
    if (!/^NASA(?:\/[A-Z][a-z]+(?:[ .'-]+[A-Z][a-z]+){1,4})?$/.test(credit)) continue;
    const src=figure.match(/href=["'](https:\/\/www\.nasa\.gov\/wp-content\/uploads\/[0-9/]+\/[A-Za-z0-9_.-]+\.(?:jpe?g|png))["']/i)?.[1];
    const caption=tidy(figure.match(/\balt=(["'])(.*?)\1/i)?.[2]);
    if (!src || !caption || caption.length>400) continue;
    return {url,image:src+"?w=1280",date:date.slice(0,10),caption,credit};
  }
  return null;
}

export default async function handler(request) {
  if (request.method!=="GET") return new Response(null,{status:405,headers:{Allow:"GET"}});
  if (new URL(request.url).search) return new Response(null,{status:400});
  const now=Date.now(), photos=new Map();
  try {
    const listing=await html(archive);
    const urls=[...new Set([...listing.matchAll(/href=["'](https:\/\/www\.nasa\.gov\/image-article\/[a-z0-9-]+\/)["']/gi)].map(match=>match[1]))].slice(0,7);
    const articles=await Promise.allSettled(urls.map(async url=>readArticle(await html(url),url,now)));
    for (const article of articles) if (article.status==="fulfilled" && article.value) photos.set(article.value.url,article.value);
  } catch {}
  if (photos.size<2) {
    for (const photo of sources) if (Date.parse(photo.date)>=now-recent && !photos.has(photo.url)) photos.set(photo.url,photo);
  }
  return Response.json({photos:[...photos.values()].sort((a,b)=>b.date.localeCompare(a.date)).slice(0,8)},{headers:{
    "Cache-Control":"no-store",
    "Netlify-CDN-Cache-Control":photos.size>=2?"public, durable, s-maxage=1800, stale-while-revalidate=3600":"public, s-maxage=180",
    "X-Content-Type-Options":"nosniff"
  }});
}

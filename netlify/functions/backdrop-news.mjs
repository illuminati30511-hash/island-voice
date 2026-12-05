const sources = [
  {url:"https://www.nasa.gov/image-article/artemis-iii-crew-inspects-orion/",image:"https://www.nasa.gov/wp-content/uploads/2026/12/ksc-20261117-ph-kls01-0048orig.jpg?resize=1536,1025",date:"2026-12-04",caption:"阿提米絲三號乘員透過獵戶座太空船的窗板開口合影。",credit:"NASA/Kim Shiflett"},
  {url:"https://www.nasa.gov/image-article/approach-above-africa/",image:"https://www.nasa.gov/wp-content/uploads/2026/12/iss075e0279522orig.jpg?resize=1536,1152",date:"2026-12-02",caption:"進步 97 號貨運太空船在阿爾及利亞上空接近國際太空站。",credit:"NASA"}
];
export default function handler(request) {
  if (request.method!=="GET") return new Response(null,{status:405,headers:{Allow:"GET"}});
  if (new URL(request.url).search) return new Response(null,{status:400});
  return Response.json({photos:sources},{headers:{"Cache-Control":"public, max-age=1800","X-Content-Type-Options":"nosniff"}});
}

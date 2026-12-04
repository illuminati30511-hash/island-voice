import { collectNews, saveDailyNews } from "../lib/news-feed.mjs";

export const config = {schedule:"0 0 * * *"};

export default async function refreshDailyNews() {
  const sections = await collectNews(Date.now());
  if (!sections.some(section => section.available)) {
    throw Error("All news sources failed; last snapshot retained.");
  }
  await saveDailyNews(sections);
  return new Response(null,{status:204});
}

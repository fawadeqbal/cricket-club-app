/**
 * What every number on the Marketing site page means — written once, shown
 * on hover. The counting itself lives in the database
 * (supabase/migrations/20270102000000_site_analytics.sql); keep these
 * sentences in step with it.
 */
export const DEFINITIONS = {
  visitors: "Different browsers. One person on a phone and a laptop counts twice; so does a Facebook or WhatsApp in-app browser.",
  visits:
    "One browser on the site, ending after 30 minutes with nothing happening. Your own visits don't count once you've pressed “Ignore my visits”. Bots and link previews are dropped.",
  engaged: "Visits that read 2+ pages, stayed 10+ seconds, or pressed Download.",
  clicked: "Visits that pressed any Download or Google Play button on the site.",
  downloaded: "Visits where the Android download started (the download page) or Google Play opened.",
  newClubs: "Every new club made in the app in the same period, from the site or not. The app can't tell which visit a club came from.",
} as const;

export type DefinitionKey = keyof typeof DEFINITIONS;

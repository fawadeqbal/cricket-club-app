/** The "See all" lists of the Marketing site page (/marketing/all?list=…). */
export const LISTS = {
  channels: { title: "All channels", description: "Every place visitors came from, most downloads first." },
  campaigns: { title: "All campaigns", description: "Every tagged link (?utm_campaign=…) people used." },
  pages: { title: "All landing pages", description: "The first page of each visit, most visited first." },
  buttons: { title: "All buttons", description: "Every Download and Google Play button pressed, with the downloads it got." },
  countries: { title: "All countries and cities", description: "Where visitors are, with their regions." },
} as const;
export type ListKind = keyof typeof LISTS;

/** The public website the panel is served under (…/admin/), for links to public pages. */
export function publicUrl(path: string) {
  const base =
    process.env.NEXT_PUBLIC_SITE_URL ||
    (typeof window !== "undefined" ? `${window.location.origin}${(process.env.NEXT_PUBLIC_BASE_PATH ?? "").replace(/\/admin\/?$/, "")}/` : "/");
  return `${base.replace(/\/?$/, "/")}${path}`;
}

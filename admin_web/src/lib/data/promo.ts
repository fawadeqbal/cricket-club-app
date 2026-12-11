/** One line for the audit log: what a promo code gives. */
export function promoSummary(p: { kind: string; value: number; appliesTo: string; maxUses: number | null; active: boolean }) {
  const what = p.kind === "percent" ? `${p.value}% off` : p.kind === "amount" ? `PKR ${p.value} off` : `${p.value} days free`;
  return [
    what,
    p.appliesTo === "both" ? "" : p.appliesTo === "year" ? "yearly only" : "monthly only",
    p.maxUses ? `${p.maxUses} uses` : "",
    p.active ? "" : "off",
  ]
    .filter(Boolean)
    .join(" · ");
}

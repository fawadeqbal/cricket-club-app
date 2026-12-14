import {
  Banknote,
  Building2,
  CalendarDays,
  CircleUser,
  CreditCard,
  Download,
  FileClock,
  Gift,
  Globe,
  Layers,
  LayoutDashboard,
  LifeBuoy,
  Megaphone,
  Plug,
  Radio,
  Receipt,
  Settings,
  ShieldCheck,
  Shirt,
  TicketPercent,
  Trophy,
  UserRound,
  Users,
  Video,
  Wallet,
  type LucideIcon,
} from "lucide-react";

export interface NavItem {
  href: string;
  label: string;
  icon: LucideIcon;
  /** Key into the sidebar's badge counts. */
  badge?: "paymentsToCheck" | "liveNow" | "supportToAnswer";
  /** Also active for these path prefixes. */
  match?: string[];
}

export interface NavGroup {
  label: string;
  items: NavItem[];
}

/**
 * The menu, as data. A new screen = one entry here + its route; the sidebar
 * and the command palette pick it up automatically.
 */
export const NAV: NavGroup[] = [
  {
    label: "Overview",
    items: [
      { href: "/", label: "Dashboard", icon: LayoutDashboard },
      { href: "/live", label: "Live now", icon: Radio, badge: "liveNow" },
      { href: "/support", label: "Support", icon: LifeBuoy, badge: "supportToAnswer" },
      { href: "/marketing", label: "Marketing site", icon: Globe },
    ],
  },
  {
    label: "Clubs",
    items: [
      { href: "/clubs", label: "Clubs", icon: Building2, match: ["/club"] },
      { href: "/users", label: "Users", icon: CircleUser },
      { href: "/members", label: "Members", icon: Users },
      { href: "/players", label: "Players", icon: UserRound },
      { href: "/teams", label: "Teams", icon: Shirt },
    ],
  },
  {
    label: "Cricket",
    items: [
      { href: "/matches", label: "Matches", icon: CalendarDays },
      { href: "/tournaments", label: "Tournaments", icon: Trophy },
      { href: "/streams", label: "Streams and cameras", icon: Video },
    ],
  },
  {
    label: "Money",
    items: [
      { href: "/payments", label: "Payments", icon: CreditCard, badge: "paymentsToCheck" },
      { href: "/billing", label: "Billing history", icon: Receipt },
      { href: "/plans", label: "Plans and prices", icon: Layers },
      { href: "/promo-codes", label: "Promo codes", icon: TicketPercent },
      { href: "/referrals", label: "Invite rewards", icon: Gift },
      { href: "/pay-accounts", label: "Payment accounts", icon: Banknote },
      { href: "/club-money", label: "Club fees and funds", icon: Wallet },
    ],
  },
  {
    label: "Operations",
    items: [
      { href: "/announcements", label: "Announcements", icon: Megaphone },
      { href: "/website", label: "Website and download", icon: Download },
      { href: "/integrations", label: "Integrations", icon: Plug },
      { href: "/settings", label: "Settings", icon: Settings },
    ],
  },
  {
    label: "Team",
    items: [
      { href: "/admins", label: "Admins", icon: ShieldCheck },
      { href: "/audit", label: "Audit log", icon: FileClock },
    ],
  },
];

export function isActive(pathname: string, item: NavItem): boolean {
  const p = pathname.replace(/\/$/, "") || "/";
  if (item.href === "/") return p === "/";
  if (p === item.href) return true;
  return p.startsWith(`${item.href}/`) || (item.match ?? []).some((m) => p === m || p.startsWith(`${m}/`));
}

import { cn } from "@/lib/utils";

const BASE = process.env.NEXT_PUBLIC_BASE_PATH ?? "";

/** The Cricket Club Manager app icon: bat and ball on club green. */
export function AppLogo({ className }: { className?: string }) {
  // eslint-disable-next-line @next/next/no-img-element -- static export, tiny icon
  return <img src={`${BASE}/logo.png`} alt="" className={cn("size-7 shrink-0 rounded-[22%]", className)} />;
}

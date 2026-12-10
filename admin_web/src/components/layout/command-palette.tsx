"use client";

import { Command } from "cmdk";
import { Building2, CornerDownLeft, User } from "lucide-react";
import { Dialog as D } from "radix-ui";
import { useRouter } from "next/navigation";
import * as React from "react";

import { useDebounced } from "@/hooks/use-url-state";
import { useClubs } from "@/lib/data/api";
import { NAV } from "@/lib/nav";

/** ⌘K: jump to any screen, or find a club by name, owner, city or invite code. */
export function CommandPalette({ open, onOpenChange }: { open: boolean; onOpenChange: (o: boolean) => void }) {
  const router = useRouter();
  const [q, setQ] = React.useState("");
  const term = useDebounced(q.trim(), 200);
  const clubs = useClubs({ q: term, access: [], city: "", status: "" });
  const found = term.length >= 2 ? (clubs.data ?? []).slice(0, 6) : [];

  const go = (href: string) => {
    onOpenChange(false);
    setQ("");
    router.push(href);
  };

  const pages = NAV.flatMap((g) => g.items.map((i) => ({ ...i, group: g.label })));
  const heading = "[&_[cmdk-group-heading]]:px-2 [&_[cmdk-group-heading]]:py-1.5 [&_[cmdk-group-heading]]:text-xs [&_[cmdk-group-heading]]:text-muted";

  return (
    <D.Root open={open} onOpenChange={onOpenChange}>
      <D.Portal>
        <D.Overlay className="fixed inset-0 z-50 bg-black/40 backdrop-blur-[2px]" />
        <D.Content className="fixed top-[15vh] left-1/2 z-50 w-[calc(100vw-2rem)] max-w-lg -translate-x-1/2 overflow-hidden rounded-xl border border-line bg-surface shadow-pop animate-in">
          <D.Title className="sr-only">Search</D.Title>
          <D.Description className="sr-only">Find a club or go to a page</D.Description>
          <Command shouldFilter={false} label="Search" className="flex flex-col">
            <Command.Input value={q} onValueChange={setQ} autoFocus placeholder="Search clubs by name, owner, city, invite code… or type a page" className="h-12 border-b border-line bg-transparent px-4 text-sm text-text outline-none placeholder:text-muted" />
            <Command.List className="max-h-[50vh] overflow-y-auto p-2">
              <Command.Empty className="px-3 py-6 text-center text-sm text-muted">{clubs.isFetching ? "Searching…" : "No matches"}</Command.Empty>
              {found.length > 0 && (
                <Command.Group heading="Clubs" className={heading}>
                  {found.map((c) => (
                    <Command.Item key={c.id} value={`club-${c.id}`} onSelect={() => go(`/club?id=${c.id}`)} className="flex cursor-pointer items-center gap-2.5 rounded-lg px-2 py-1.5 data-[selected=true]:bg-surface-2">
                      <span className="flex size-7 items-center justify-center rounded-lg bg-primary-soft text-primary">
                        <Building2 className="size-3.5" />
                      </span>
                      <span className="min-w-0">
                        <span className="block truncate text-sm font-medium text-text">{c.name}</span>
                        <span className="block truncate text-xs text-muted">
                          {c.city} · {c.ownerName}
                        </span>
                      </span>
                      <CornerDownLeft className="ml-auto size-3.5 text-muted" />
                    </Command.Item>
                  ))}
                </Command.Group>
              )}
              <Command.Group heading="Pages" className={heading}>
                {pages
                  .filter((p) => !q || p.label.toLowerCase().includes(q.toLowerCase()) || p.group.toLowerCase().includes(q.toLowerCase()))
                  .map((p) => (
                    <Command.Item key={p.href} value={`page-${p.href}`} onSelect={() => go(p.href)} className="flex cursor-pointer items-center gap-2.5 rounded-lg px-2 py-2 text-sm text-text data-[selected=true]:bg-surface-2">
                      <p.icon className="size-4 text-muted" />
                      {p.label}
                      <span className="ml-auto text-xs text-muted">{p.group}</span>
                    </Command.Item>
                  ))}
                <Command.Item value="page-account" onSelect={() => go("/account")} className="flex cursor-pointer items-center gap-2.5 rounded-lg px-2 py-2 text-sm text-text data-[selected=true]:bg-surface-2">
                  <User className="size-4 text-muted" />
                  Your account
                </Command.Item>
              </Command.Group>
            </Command.List>
          </Command>
        </D.Content>
      </D.Portal>
    </D.Root>
  );
}

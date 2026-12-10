"use client";

import { Trash2 } from "lucide-react";
import * as React from "react";

import { useConfirm } from "@/components/common/confirm";
import { ClubSelect, FormSheet, Row } from "@/components/common/form-sheet";
import { Button } from "@/components/ui/button";
import { Field } from "@/components/ui/field";
import { Input, NativeSelect } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useCan } from "@/lib/auth";
import type { MemberInput } from "@/lib/data/backend";
import { backend, keys } from "@/lib/data/api";
import type { Member } from "@/lib/data/types";

import { DevicesCard } from "./devices-card";

export const ROLES = ["owner", "admin", "treasurer", "scorer", "member", "supporter"] as const;
export const roleLabel = (r: string) => r[0].toUpperCase() + r.slice(1);

type Props = { member: Member | "new" | null; onClose: () => void; clubId?: string };

/** Add or edit one member. Keyed by the member so it opens with fresh values. */
export function MemberSheet({ member, ...rest }: Props) {
  if (!member) return null;
  return <MemberForm key={member === "new" ? "new" : member.id} member={member} {...rest} />;
}

function MemberForm({ member, onClose, clubId }: Omit<Props, "member"> & { member: Member | "new" }) {
  const existing = member !== "new" ? member : null;
  const [v, setV] = React.useState<MemberInput>(() =>
    existing
      ? {
          id: existing.id,
          clubId: existing.clubId,
          name: existing.name,
          phone: existing.phone,
          role: existing.role,
          status: existing.status,
          monthlyFee: existing.monthlyFee,
        }
      : { clubId: clubId ?? "", name: "", phone: "", role: "member", status: "active", monthlyFee: 1000 },
  );
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.members, ["club"], keys.clubs, keys.audit];
  const save = useAction((m: MemberInput) => backend().saveMember(m), { success: "Member saved", invalidate: inv });
  const del = useAction((id: string) => backend().deleteMember(id), { success: "Member removed", invalidate: inv });
  const set = (p: Partial<MemberInput>) => setV((cur) => ({ ...cur, ...p }));
  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? existing.name : "Add a member"}
      description={
        existing ? `${existing.clubName}${existing.hasAccount ? " · signed up in the app" : ""}` : "They can join the app later with the club's invite code."
      }
      pending={save.isPending}
      readOnly={!can("clubs")}
      onSubmit={() => save.mutateAsync(v)}
      after={existing?.userId && can("clubs") && <DevicesCard userId={existing.userId} name={existing.name} />}
      danger={
        existing && (
          <Button
            variant="danger-ghost"
            onClick={async () => {
              if (
                await confirm({
                  title: `Remove ${existing.name}?`,
                  description: "Their payments stay in the club's records. To keep them on the roster but hide them, set them to inactive instead.",
                  tone: "danger",
                  confirmLabel: "Remove",
                  action: () => del.mutateAsync(existing.id),
                })
              )
                onClose();
            }}
          >
            <Trash2 /> Remove
          </Button>
        )
      }
    >
      <ClubSelect value={v.clubId} onChange={(clubId) => set({ clubId })} disabled={!!existing || !!clubId} />
      <Field label="Name">
        <Input required minLength={2} value={v.name} onChange={(e) => set({ name: e.target.value })} />
      </Field>
      <Field label="Phone" optional>
        <Input inputMode="tel" value={v.phone} onChange={(e) => set({ phone: e.target.value })} placeholder="0300 1234567" />
      </Field>
      <Row>
        <Field label="Role">
          <NativeSelect value={v.role} onChange={(e) => set({ role: e.target.value as MemberInput["role"] })}>
            {ROLES.map((r) => (
              <option key={r} value={r}>
                {roleLabel(r)}
              </option>
            ))}
          </NativeSelect>
        </Field>
        <Field label="Status">
          <NativeSelect value={v.status} onChange={(e) => set({ status: e.target.value as MemberInput["status"] })}>
            <option value="active">Active</option>
            <option value="inactive">Inactive</option>
          </NativeSelect>
        </Field>
      </Row>
      <Field label="Monthly fee (PKR)">
        <Input type="number" min={0} step={50} required value={v.monthlyFee} onChange={(e) => set({ monthlyFee: Number(e.target.value) })} />
      </Field>
    </FormSheet>
  );
}

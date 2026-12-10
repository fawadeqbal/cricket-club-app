"use client";

import { ExternalLink } from "lucide-react";
import * as React from "react";

import { Time } from "@/components/common/bits";
import { ErrorState, PageHeader } from "@/components/common/page";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardFooter, CardHeader } from "@/components/ui/card";
import { Skeleton } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useCan } from "@/lib/auth";
import { backend, keys, useSite } from "@/lib/data/api";
import type { SiteSettings } from "@/lib/data/types";
import { publicUrl } from "@/lib/site";

type Form = Omit<SiteSettings, "updatedAt">;
const httpsOk = (v: string) => !v || /^https:\/\/\S+$/.test(v.trim());
const toForm = (s: SiteSettings): Form => ({ apkUrl: s.apkUrl, playUrl: s.playUrl, appVersion: s.appVersion, apkSize: s.apkSize });

/** The download link every "Get the app" button on the website and public pages uses. */
export function WebsitePage() {
  const q = useSite();
  return (
    <div className="space-y-5">
      <PageHeader
        title="Website and download"
        description="Every Download button on the website, the /download short link and the “Get the app” buttons on public match pages use these."
        actions={
          <Button size="sm" asChild>
            <a href={publicUrl("")} target="_blank" rel="noreferrer">
              <ExternalLink /> Open the website
            </a>
          </Button>
        }
      />
      {q.error ? (
        <ErrorState error={q.error} onRetry={() => void q.refetch()} />
      ) : !q.data ? (
        <Skeleton className="h-80 max-w-2xl rounded-xl" />
      ) : (
        // Keyed by the saved values: a save (or a change elsewhere) starts a fresh draft.
        <DownloadForm key={JSON.stringify(q.data)} saved={q.data} />
      )}
    </div>
  );
}

function DownloadForm({ saved }: { saved: SiteSettings }) {
  const [v, setV] = React.useState<Form>(() => toForm(saved));
  const can = useCan();
  const ro = !can("settings");
  const save = useAction((x: Form) => backend().saveSiteSettings(x), { success: "Website settings saved", invalidate: [keys.site, keys.audit] });
  const set = (p: Partial<Form>) => setV((cur) => ({ ...cur, ...p }));
  const dirty = JSON.stringify(v) !== JSON.stringify(toForm(saved));
  const bad = !httpsOk(v.apkUrl) || !v.apkUrl.trim() || !httpsOk(v.playUrl);

  return (
    <Card className="max-w-2xl">
      <CardHeader
        title="App download"
        description={
          saved.updatedAt ? (
            <>
              Last changed <Time iso={saved.updatedAt} />
            </>
          ) : undefined
        }
      />
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (!bad) save.mutate({ apkUrl: v.apkUrl.trim(), playUrl: v.playUrl.trim(), appVersion: v.appVersion.trim(), apkSize: v.apkSize.trim() });
        }}
      >
        <CardBody className="space-y-4">
          <Field
            label="APK download link"
            hint="Must start with https://. GitHub's latest-release link always gives the newest APK."
            error={!httpsOk(v.apkUrl) || !v.apkUrl.trim() ? "Use a full https:// link" : undefined}
          >
            <Input disabled={ro} required value={v.apkUrl} onChange={(e) => set({ apkUrl: e.target.value })} className="font-mono text-xs" />
          </Field>
          <Field
            label="Google Play link"
            optional
            hint="When set, the website shows a Google Play button too."
            error={!httpsOk(v.playUrl) ? "Use a full https:// link" : undefined}
          >
            <Input
              disabled={ro}
              value={v.playUrl}
              onChange={(e) => set({ playUrl: e.target.value })}
              placeholder="https://play.google.com/store/apps/details?id=…"
              className="font-mono text-xs"
            />
          </Field>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Version shown" optional hint="Blank shows the latest GitHub release.">
              <Input disabled={ro} value={v.appVersion} onChange={(e) => set({ appVersion: e.target.value })} placeholder="1.0.2" />
            </Field>
            <Field label="Download size shown" optional>
              <Input disabled={ro} value={v.apkSize} onChange={(e) => set({ apkSize: e.target.value })} placeholder="60 MB" />
            </Field>
          </div>
        </CardBody>
        {!ro ? (
          <CardFooter>
            <Button disabled={!dirty} onClick={() => setV(toForm(saved))}>
              Undo
            </Button>
            <Button type="submit" variant="primary" disabled={!dirty || bad} loading={save.isPending}>
              Save
            </Button>
          </CardFooter>
        ) : (
          <CardFooter className="justify-start text-xs text-muted">Only an owner can change these.</CardFooter>
        )}
      </form>
    </Card>
  );
}

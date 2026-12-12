"use client";

import { AlertTriangle, ArrowRight, CreditCard, LifeBuoy, Radio, Timer, TrendingUp } from "lucide-react";
import Link from "next/link";
import * as React from "react";

import { ShareBars, TimeSeriesChart } from "@/components/charts/time-series";
import { ClubCell, Time } from "@/components/common/bits";
import { DaysSwitch, Delta, KpiCard, trend } from "@/components/common/kpi";
import { ErrorState, PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable } from "@/components/data-table/data-table";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { useDashboard, usePayments } from "@/lib/data/api";
import { format } from "@/lib/format";
import { cn } from "@/lib/utils";

/** Is the service healthy? Five numbers against the period before, what needs someone, and the trend. */
export function DashboardPage() {
  const [days, setDays] = React.useState(7);
  const q = useDashboard(days);
  const payments = usePayments();
  const r = q.data;
  if (q.error) return <ErrorState error={q.error} onRetry={() => void q.refetch()} />;
  const c = r?.current;
  const p = r?.previous;
  const vs = days === 1 ? "yesterday" : `previous ${days} days`;

  const attention = r
    ? [
        r.queues.paymentsToCheck && {
          key: "pay",
          icon: CreditCard,
          text: `${format.count(r.queues.paymentsToCheck, "payment")} to check`,
          href: "/payments?status=pending",
          tone: "warn",
        },
        r.queues.supportToAnswer && {
          key: "support",
          icon: LifeBuoy,
          text: `${format.count(r.queues.supportToAnswer, "support ticket")} to answer`,
          href: "/support",
          tone: "warn",
        },
        r.queues.liveNow && { key: "live", icon: Radio, text: `${format.count(r.queues.liveNow, "match", "matches")} live now`, href: "/live", tone: "bad" },
        r.queues.trialsEndingSoon && {
          key: "trial",
          icon: Timer,
          text: `${format.count(r.queues.trialsEndingSoon, "trial")} ending in 3 days`,
          href: "/clubs?access=TRIAL",
          tone: "warn",
        },
        r.queues.proExpiringSoon && {
          key: "pro",
          icon: TrendingUp,
          text: `${format.count(r.queues.proExpiringSoon, "Pro club")} renewing this week`,
          href: "/clubs?access=PRO,EXPIRED",
          tone: "warn",
        },
      ].filter(Boolean)
    : [];

  return (
    <div className="space-y-5">
      <PageHeader
        title="Dashboard"
        description={
          r ? (
            <>
              How are the clubs doing? {days === 1 ? "Today" : `Last ${days} days`} against the {vs} · updated <Time iso={r.generatedAt} />
            </>
          ) : (
            "How are the clubs doing? Five numbers, what needs you, and the trend."
          )
        }
        actions={<DaysSwitch value={days} onChange={setDays} />}
      />

      {attention.length ? (
        <div role="alert" className="rounded-xl border border-warn/40 bg-warn-soft/40 p-3">
          <p className="mb-2 flex items-center gap-1.5 text-sm font-semibold text-text">
            <AlertTriangle className="size-4 text-warn" aria-hidden /> Needs someone
          </p>
          <ul className="flex flex-wrap gap-2">
            {attention.map(
              (a) =>
                a && (
                  <li key={a.key}>
                    <Link
                      href={a.href}
                      className={cn(
                        "inline-flex items-center gap-1.5 rounded-lg border bg-surface px-2.5 py-1.5 text-xs font-medium hover:border-line-strong",
                        a.tone === "bad" ? "border-bad/40 text-bad" : "border-line text-text",
                      )}
                    >
                      <a.icon className="size-3.5" aria-hidden /> {a.text} <ArrowRight className="size-3" aria-hidden />
                    </Link>
                  </li>
                ),
            )}
          </ul>
        </div>
      ) : null}

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-3 xl:grid-cols-5">
        <KpiCard
          label="Active clubs per day"
          help="Clubs that scored, added money or changed members on a day, averaged."
          loading={q.isLoading}
          value={format.number(c?.activeClubs)}
          sub={r && `of ${format.count(r.clubs.total, "club")}`}
          status={c && p ? trend(c.activeClubs, p.activeClubs) : null}
          delta={c && p && <Delta cur={c.activeClubs} prev={p.activeClubs} label={vs} />}
        />
        <KpiCard
          label="Matches scored"
          loading={q.isLoading}
          value={format.number(c?.matches)}
          sub="ball by ball in the app"
          status={c && p ? trend(c.matches, p.matches) : null}
          delta={c && p && <Delta cur={c.matches} prev={p.matches} label={vs} />}
        />
        <KpiCard
          label="New clubs"
          loading={q.isLoading}
          value={format.number(c?.newClubs)}
          sub="signed up and made a club"
          status={c && p ? trend(c.newClubs, p.newClubs) : null}
          delta={c && p && <Delta cur={c.newClubs} prev={p.newClubs} label={vs} />}
        />
        <KpiCard
          label="Paying clubs"
          loading={q.isLoading}
          value={format.number(r?.clubs.pro)}
          sub={r && `${format.pkr(r.mrr)} a month · ${r.clubs.trial} on trial`}
          status="good"
        />
        <KpiCard
          label="Revenue"
          loading={q.isLoading}
          value={format.pkr(c?.revenue)}
          sub="approved Pro payments"
          status={c && p ? trend(c.revenue, p.revenue) : null}
          delta={c && p && <Delta cur={c.revenue} prev={p.revenue} label={vs} />}
        />
      </div>

      <div className="grid gap-5 lg:grid-cols-2">
        <Card>
          <CardHeader
            title="Matches scored per day"
            actions={
              <Link href="/matches" className="text-xs font-medium text-primary hover:underline">
                All matches →
              </Link>
            }
          />
          <CardBody>
            <TimeSeriesChart kind="bar" data={r?.daily} loading={q.isLoading} height={180} series={[{ key: "matches", label: "Matches", color: 1 }]} />
          </CardBody>
        </Card>
        <Card>
          <CardHeader title="Active clubs per day" />
          <CardBody>
            <TimeSeriesChart data={r?.daily} loading={q.isLoading} height={180} series={[{ key: "activeClubs", label: "Active clubs", color: 2 }]} />
          </CardBody>
        </Card>
        <Card>
          <CardHeader
            title="Revenue per day"
            actions={
              <Link href="/billing" className="text-xs font-medium text-primary hover:underline">
                Billing history →
              </Link>
            }
          />
          <CardBody>
            <TimeSeriesChart
              kind="bar"
              data={r?.daily}
              loading={q.isLoading}
              height={180}
              valueFormat={(n) => format.pkr(n)}
              tickFormat={(n) => format.compact(n)}
              series={[{ key: "revenue", label: "Revenue", color: 3 }]}
            />
          </CardBody>
        </Card>
        <Card>
          <CardHeader title="Clubs by plan and city" description={r && `${format.count(r.clubs.total, "club")} · ${r.clubs.suspended} suspended`} />
          <CardBody className="grid gap-6 sm:grid-cols-2">
            <ShareBars
              valueFormat={format.number}
              items={
                r
                  ? [
                      { label: "Pro", value: r.clubs.pro },
                      { label: "Trial", value: r.clubs.trial },
                      { label: "Free", value: r.clubs.free },
                    ]
                  : []
              }
            />
            <ShareBars valueFormat={format.number} items={r?.topCities ?? []} />
          </CardBody>
        </Card>
      </div>

      <Card>
        <CardHeader
          title="Latest payments"
          description="Sent from the app with a receipt photo."
          actions={
            <Link href="/payments" className="text-xs font-medium text-primary hover:underline">
              All payments →
            </Link>
          }
        />
        <DataTable
          className="rounded-t-none border-0 shadow-none"
          rows={(payments.data ?? []).slice(0, 5)}
          loading={payments.isLoading}
          getRowId={(x) => x.id}
          columns={[
            { id: "club", header: "Club", cell: (x) => <ClubCell club={{ id: x.clubId, name: x.clubName }} sub={`${x.payerName} · ${x.method}`} /> },
            { id: "amount", header: "Amount", align: "right", cell: (x) => <span className="font-medium tabular">{format.pkr(x.amount)}</span> },
            { id: "period", header: "For", className: "hidden sm:table-cell", cell: (x) => (x.period === "year" ? "1 year" : "1 month") },
            { id: "status", header: "Status", cell: (x) => <StatusBadge status={x.status} /> },
            { id: "at", header: "Sent", className: "hidden md:table-cell", cell: (x) => <Time iso={x.createdAt} className="text-muted" /> },
          ]}
        />
      </Card>
    </div>
  );
}

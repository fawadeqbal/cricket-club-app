# Cricket admin (Vibe design system)

The new back office for Cricket Club Manager, built on the same design system as the Vibe admin panel: the same tokens (surface, line, muted, primary, trust, money, bad), sidebar + top bar shell, ⌘K command palette, `DataTable` with filter chips and bulk bar, KPI cards with ▲▼ against the period before, right-hand detail sheets and one confirm dialog for every "are you sure". Primary colour is the app's club green; everything else matches Vibe, in light and dark.

Next.js 16 static export, served from GitHub Pages at `/admin/` and talking to Supabase from the browser (row-level security and the `admin_*` functions check that the signer-in is a platform admin). Until Supabase is wired in it runs on sample data (`src/lib/data/demo.ts`).

```bash
npm install
npm run dev            # http://localhost:3001
npm run build          # static site in out/
```

Status: design preview. Built so far: Dashboard, Clubs, Club page, Payments (with the receipt sheet), Matches. The rest of the menu is next.

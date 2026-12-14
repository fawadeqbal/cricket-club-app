-- Rows a fresh database needs, the same ones the Supabase migrations inserted.
-- On a database imported from Supabase they already exist and nothing changes.
INSERT INTO "plans" ("id", "name", "price_month_pkr", "price_year_pkr", "max_members", "max_matches_month",
  "max_active_tournaments", "max_tournament_teams", "exports", "fund_goals", "auto_reminders",
  "live_stream", "player_stats", "brackets", "grace_days")
VALUES
  ('free', 'Free', 0, 0, 25, 4, 1, 8, false, false, false, false, false, false, 0),
  ('pro', 'Pro', 999, 9999, NULL, NULL, NULL, NULL, true, true, true, true, true, true, 3)
ON CONFLICT ("id") DO NOTHING;
--> statement-breakpoint
INSERT INTO "categories" ("club_id", "name", "direction")
SELECT NULL, v.name, v.direction FROM (VALUES
  ('Monthly fee', 'in'), ('Match fee', 'in'), ('Donation', 'in'), ('Sponsorship', 'in'),
  ('Entry fee', 'in'), ('Other income', 'in'), ('Weekly fee', 'in'), ('Admission fee', 'in'),
  ('Ground rent', 'out'), ('Balls and equipment', 'out'), ('Kits', 'out'), ('Ground improvement', 'out'),
  ('Travel', 'out'), ('Food', 'out'), ('Tournament fees', 'out'), ('Other', 'out')
) AS v(name, direction)
WHERE NOT EXISTS (SELECT 1 FROM "categories" c WHERE c."club_id" IS NULL AND c."name" = v.name);
--> statement-breakpoint
INSERT INTO "app_settings" ("id") VALUES (1) ON CONFLICT ("id") DO NOTHING;
--> statement-breakpoint
INSERT INTO "fb_private"."config" ("id") VALUES (1) ON CONFLICT ("id") DO NOTHING;
--> statement-breakpoint
INSERT INTO "notify_private"."config" ("id") VALUES (1) ON CONFLICT ("id") DO NOTHING;
--> statement-breakpoint
INSERT INTO "relay_private"."config" ("id") VALUES (1) ON CONFLICT ("id") DO NOTHING;

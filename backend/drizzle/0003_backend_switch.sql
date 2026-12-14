ALTER TABLE "app_settings" ADD COLUMN "backend" text DEFAULT 'supabase' NOT NULL;--> statement-breakpoint
ALTER TABLE "app_settings" ADD COLUMN "api_url" text DEFAULT '' NOT NULL;--> statement-breakpoint
ALTER TABLE "app_settings" ADD CONSTRAINT "app_settings_backend_check" CHECK (backend = ANY (ARRAY['supabase'::text, 'moving'::text, 'api'::text]));--> statement-breakpoint
ALTER TABLE "app_settings" ADD CONSTRAINT "app_settings_api_url_check" CHECK ((api_url = ''::text) OR (api_url ~ '^https?://[^/]+'::text));
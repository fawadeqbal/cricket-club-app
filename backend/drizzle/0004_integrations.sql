CREATE SCHEMA "integrations_private";
--> statement-breakpoint
CREATE TABLE "integrations_private"."settings" (
	"key" text PRIMARY KEY NOT NULL,
	"value" text NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_by" uuid,
	CONSTRAINT "settings_key_check" CHECK (key = ANY (ARRAY['email'::text, 'push'::text, 'facebook'::text]))
);
--> statement-breakpoint
ALTER TABLE "integrations_private"."settings" ADD CONSTRAINT "settings_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id") ON DELETE set null ON UPDATE no action;
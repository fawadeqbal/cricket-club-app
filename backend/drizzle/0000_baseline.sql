CREATE SCHEMA "auth";
--> statement-breakpoint
CREATE SCHEMA "fb_private";
--> statement-breakpoint
CREATE SCHEMA "notify_private";
--> statement-breakpoint
CREATE SCHEMA "relay_private";
--> statement-breakpoint
CREATE TABLE "account_events" (
	"id" bigint PRIMARY KEY GENERATED ALWAYS AS IDENTITY (sequence name "account_events_id_seq" INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 START WITH 1 CACHE 1),
	"user_id" uuid NOT NULL,
	"kind" text NOT NULL,
	"session_id" uuid,
	"device_key" text DEFAULT '' NOT NULL,
	"device_name" text DEFAULT '' NOT NULL,
	"platform" text DEFAULT '' NOT NULL,
	"method" text,
	"ip" "inet",
	"is_new_device" boolean DEFAULT false NOT NULL,
	"times" integer DEFAULT 1 NOT NULL,
	"by_device" text,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "account_events_kind_check" CHECK (kind = ANY (ARRAY['signed_in'::text, 'signed_out'::text, 'signed_out_remote'::text, 'not_me'::text, 'code_sent'::text, 'wrong_code'::text]))
);
--> statement-breakpoint
CREATE TABLE "account_sessions" (
	"session_id" uuid PRIMARY KEY NOT NULL,
	"user_id" uuid NOT NULL,
	"device_key" text DEFAULT '' NOT NULL,
	"device_name" text DEFAULT '' NOT NULL,
	"platform" text DEFAULT '' NOT NULL,
	"os" text DEFAULT '' NOT NULL,
	"app_version" text DEFAULT '' NOT NULL,
	"method" text DEFAULT 'email' NOT NULL,
	"ip" "inet",
	"is_new_device" boolean DEFAULT false NOT NULL,
	"reviewed_at" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"last_seen_at" timestamp with time zone DEFAULT now() NOT NULL,
	"ended_at" timestamp with time zone,
	"ended_by" text
);
--> statement-breakpoint
CREATE TABLE "auth"."sessions" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"user_id" uuid NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"refreshed_at" timestamp with time zone,
	"not_after" timestamp with time zone,
	"user_agent" text,
	"ip" "inet"
);
--> statement-breakpoint
CREATE TABLE "ip_places" (
	"ip" "inet" PRIMARY KEY NOT NULL,
	"city" text DEFAULT '' NOT NULL,
	"region" text DEFAULT '' NOT NULL,
	"country" text DEFAULT '' NOT NULL,
	"country_code" text DEFAULT '' NOT NULL,
	"network" text DEFAULT '' NOT NULL,
	"looked_up_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "auth"."one_time_codes" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"email" varchar(255) NOT NULL,
	"code_hash" text NOT NULL,
	"attempts" integer DEFAULT 0 NOT NULL,
	"expires_at" timestamp with time zone NOT NULL,
	"consumed_at" timestamp with time zone,
	"ip" "inet",
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "profiles" (
	"id" uuid PRIMARY KEY NOT NULL,
	"name" text DEFAULT '' NOT NULL,
	"phone" text,
	"language" text DEFAULT 'en' NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "profiles_language_check" CHECK (language = ANY (ARRAY['en'::text, 'ur'::text]))
);
--> statement-breakpoint
CREATE TABLE "auth"."refresh_tokens" (
	"id" bigint PRIMARY KEY GENERATED ALWAYS AS IDENTITY (sequence name "auth"."refresh_tokens_id_seq" INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 START WITH 1 CACHE 1),
	"session_id" uuid NOT NULL,
	"token_hash" text NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"used_at" timestamp with time zone
);
--> statement-breakpoint
CREATE TABLE "auth"."users" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"email" varchar(255),
	"phone" text,
	"password_hash" text,
	"email_confirmed_at" timestamp with time zone,
	"raw_user_meta_data" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"raw_app_meta_data" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"banned_until" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"last_sign_in_at" timestamp with time zone,
	CONSTRAINT "users_phone_key" UNIQUE("phone")
);
--> statement-breakpoint
CREATE TABLE "audit_log" (
	"id" bigserial PRIMARY KEY NOT NULL,
	"club_id" uuid,
	"table_name" text NOT NULL,
	"row_id" uuid,
	"action" text NOT NULL,
	"before" jsonb,
	"after" jsonb,
	"actor" uuid,
	"at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "categories" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid,
	"name" text NOT NULL,
	"direction" text NOT NULL,
	CONSTRAINT "categories_direction_check" CHECK (direction = ANY (ARRAY['in'::text, 'out'::text]))
);
--> statement-breakpoint
CREATE TABLE "club_members" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"profile_id" uuid,
	"name" text NOT NULL,
	"phone" text DEFAULT '' NOT NULL,
	"role" text DEFAULT 'member' NOT NULL,
	"status" text DEFAULT 'active' NOT NULL,
	"monthly_fee" integer DEFAULT 1000 NOT NULL,
	"joined_on" date DEFAULT CURRENT_DATE NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"fee_period" text DEFAULT 'monthly' NOT NULL,
	"fee_plans" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"admission_fee" integer DEFAULT 0 NOT NULL,
	"admission_waived" boolean DEFAULT false NOT NULL,
	CONSTRAINT "club_members_club_id_profile_id_key" UNIQUE("club_id","profile_id"),
	CONSTRAINT "club_members_admission_fee_check" CHECK (admission_fee >= 0),
	CONSTRAINT "club_members_fee_period_check" CHECK (fee_period = ANY (ARRAY['monthly'::text, 'weekly'::text, 'none'::text])),
	CONSTRAINT "club_members_fee_plans_check" CHECK (jsonb_typeof(fee_plans) = 'array'::text),
	CONSTRAINT "club_members_monthly_fee_check" CHECK (monthly_fee >= 0),
	CONSTRAINT "club_members_role_check" CHECK (role = ANY (ARRAY['owner'::text, 'admin'::text, 'treasurer'::text, 'scorer'::text, 'member'::text, 'supporter'::text])),
	CONSTRAINT "club_members_status_check" CHECK (status = ANY (ARRAY['active'::text, 'inactive'::text]))
);
--> statement-breakpoint
CREATE TABLE "clubs" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"name" text NOT NULL,
	"city" text DEFAULT '' NOT NULL,
	"logo_url" text,
	"plan" text DEFAULT 'free' NOT NULL,
	"plan_expires_at" timestamp with time zone,
	"trial_ends_at" timestamp with time zone,
	"invite_code" text NOT NULL,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"status" text DEFAULT 'active' NOT NULL,
	"suspended_reason" text,
	"notes" text DEFAULT '' NOT NULL,
	"admission_fee_pkr" integer DEFAULT 0 NOT NULL,
	"default_fee_period" text DEFAULT 'monthly' NOT NULL,
	"monthly_fee_pkr" integer DEFAULT 1000 NOT NULL,
	"weekly_fee_pkr" integer DEFAULT 0 NOT NULL,
	"trial_started_at" timestamp with time zone,
	"referral_code" text,
	"referred_by" uuid,
	CONSTRAINT "clubs_invite_code_key" UNIQUE("invite_code"),
	CONSTRAINT "clubs_referral_code_key" UNIQUE("referral_code"),
	CONSTRAINT "clubs_admission_fee_pkr_check" CHECK (admission_fee_pkr >= 0),
	CONSTRAINT "clubs_default_fee_period_check" CHECK (default_fee_period = ANY (ARRAY['monthly'::text, 'weekly'::text])),
	CONSTRAINT "clubs_monthly_fee_pkr_check" CHECK (monthly_fee_pkr >= 0),
	CONSTRAINT "clubs_name_check" CHECK ((length(name) >= 2) AND (length(name) <= 80)),
	CONSTRAINT "clubs_plan_check" CHECK (plan = ANY (ARRAY['free'::text, 'pro'::text])),
	CONSTRAINT "clubs_status_check" CHECK (status = ANY (ARRAY['active'::text, 'suspended'::text])),
	CONSTRAINT "clubs_weekly_fee_pkr_check" CHECK (weekly_fee_pkr >= 0)
);
--> statement-breakpoint
CREATE TABLE "dues" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"member_id" uuid NOT NULL,
	"period" date NOT NULL,
	"amount_pkr" integer NOT NULL,
	"status" text DEFAULT 'pending' NOT NULL,
	CONSTRAINT "dues_member_id_period_key" UNIQUE("member_id","period"),
	CONSTRAINT "dues_amount_pkr_check" CHECK (amount_pkr >= 0),
	CONSTRAINT "dues_status_check" CHECK (status = ANY (ARRAY['pending'::text, 'paid'::text, 'waived'::text]))
);
--> statement-breakpoint
CREATE TABLE "fee_plans" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"type" text NOT NULL,
	"amount_pkr" integer NOT NULL,
	CONSTRAINT "fee_plans_amount_pkr_check" CHECK (amount_pkr >= 0),
	CONSTRAINT "fee_plans_type_check" CHECK (type = ANY (ARRAY['monthly'::text, 'per_match'::text]))
);
--> statement-breakpoint
CREATE TABLE "fund_goals" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"title" text NOT NULL,
	"target_pkr" integer NOT NULL,
	"deadline" date,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "fund_goals_target_pkr_check" CHECK (target_pkr > 0)
);
--> statement-breakpoint
CREATE TABLE "supporters" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"name" text NOT NULL,
	"phone" text,
	"type" text DEFAULT 'donor' NOT NULL,
	CONSTRAINT "supporters_type_check" CHECK (type = ANY (ARRAY['donor'::text, 'sponsor'::text]))
);
--> statement-breakpoint
CREATE TABLE "transactions" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"direction" text NOT NULL,
	"amount_pkr" integer NOT NULL,
	"date" date DEFAULT CURRENT_DATE NOT NULL,
	"category" text NOT NULL,
	"member_id" uuid,
	"supporter_id" uuid,
	"party_type" text DEFAULT 'other' NOT NULL,
	"party_name" text DEFAULT '' NOT NULL,
	"fund_goal_id" uuid,
	"method" text DEFAULT 'Cash' NOT NULL,
	"note" text DEFAULT '' NOT NULL,
	"receipt_path" text,
	"status" text DEFAULT 'active' NOT NULL,
	"void_reason" text,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "transactions_amount_pkr_check" CHECK (amount_pkr > 0),
	CONSTRAINT "transactions_direction_check" CHECK (direction = ANY (ARRAY['in'::text, 'out'::text])),
	CONSTRAINT "transactions_party_type_check" CHECK (party_type = ANY (ARRAY['member'::text, 'donor'::text, 'sponsor'::text, 'vendor'::text, 'team'::text, 'other'::text])),
	CONSTRAINT "transactions_status_check" CHECK (status = ANY (ARRAY['active'::text, 'void'::text]))
);
--> statement-breakpoint
CREATE TABLE "availability" (
	"match_id" uuid NOT NULL,
	"member_id" uuid NOT NULL,
	"answer" text NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "availability_pkey" PRIMARY KEY("match_id","member_id"),
	CONSTRAINT "availability_answer_check" CHECK (answer = ANY (ARRAY['yes'::text, 'no'::text, 'maybe'::text]))
);
--> statement-breakpoint
CREATE TABLE "ball_events" (
	"id" uuid PRIMARY KEY NOT NULL,
	"match_id" uuid NOT NULL,
	"innings_no" smallint NOT NULL,
	"seq" integer NOT NULL,
	"payload" jsonb NOT NULL,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "ball_events_match_id_innings_no_seq_key" UNIQUE("match_id","innings_no","seq"),
	CONSTRAINT "ball_events_innings_no_check" CHECK ((innings_no >= 0) AND (innings_no <= 19)),
	CONSTRAINT "ball_events_seq_check" CHECK (seq >= 0)
);
--> statement-breakpoint
CREATE TABLE "matches" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"tournament_id" uuid,
	"fixture_id" uuid,
	"kind" text DEFAULT 'match' NOT NULL,
	"team_a" text NOT NULL,
	"team_b" text NOT NULL,
	"format" text DEFAULT 'T20' NOT NULL,
	"overs" integer DEFAULT 20 NOT NULL,
	"balls_per_over" integer DEFAULT 6 NOT NULL,
	"ball_type" text DEFAULT 'tape' NOT NULL,
	"venue" text DEFAULT '' NOT NULL,
	"starts_at" timestamp with time zone DEFAULT now() NOT NULL,
	"status" text DEFAULT 'upcoming' NOT NULL,
	"squad_a" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"squad_b" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"toss_winner" text,
	"toss_decision" text,
	"batting_first" text,
	"free_hit" boolean DEFAULT true NOT NULL,
	"last_man_bats" boolean DEFAULT false NOT NULL,
	"result" text DEFAULT '' NOT NULL,
	"is_public" boolean DEFAULT true NOT NULL,
	"scored_by_us" boolean DEFAULT true NOT NULL,
	"scorer_id" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"team_a_id" uuid,
	"team_b_id" uuid,
	"captain_a" text,
	"keeper_a" text,
	"captain_b" text,
	"keeper_b" text,
	"awards" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"xi_size_a" smallint,
	"xi_size_b" smallint,
	"public_card" jsonb,
	"public_hide" text[] DEFAULT '{}' NOT NULL,
	"short_id" text GENERATED ALWAYS AS ("left"(replace((id)::text, '-'::text, ''::text), 8)) STORED,
	"manual_score" jsonb,
	"details" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"fan_notes" jsonb,
	CONSTRAINT "matches_kind_check" CHECK (kind = ANY (ARRAY['match'::text, 'practice'::text])),
	CONSTRAINT "matches_status_check" CHECK (status = ANY (ARRAY['upcoming'::text, 'live'::text, 'completed'::text]))
);
--> statement-breakpoint
CREATE TABLE "players" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"team_id" uuid,
	"name" text NOT NULL,
	"role" text DEFAULT '' NOT NULL,
	"member_id" uuid,
	"phone" text,
	"status" text DEFAULT 'active' NOT NULL,
	"merged_into" uuid,
	"merged_at" timestamp with time zone,
	"added_in_match" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "players_name_check" CHECK ((length(name) >= 1) AND (length(name) <= 60)),
	CONSTRAINT "players_role_check" CHECK (role = ANY (ARRAY[''::text, 'batter'::text, 'bowler'::text, 'allrounder'::text, 'keeper'::text])),
	CONSTRAINT "players_status_check" CHECK (status = ANY (ARRAY['active'::text, 'inactive'::text, 'merged'::text]))
);
--> statement-breakpoint
CREATE TABLE "teams" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"name" text NOT NULL,
	"short_name" text DEFAULT '' NOT NULL,
	"color" bigint DEFAULT '4279208012' NOT NULL,
	"is_own" boolean DEFAULT false NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "teams_name_check" CHECK ((length(name) >= 1) AND (length(name) <= 60))
);
--> statement-breakpoint
CREATE TABLE "fixtures" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"tournament_id" uuid NOT NULL,
	"team_a" uuid,
	"team_b" uuid,
	"starts_at" timestamp with time zone NOT NULL,
	"ground" text DEFAULT '' NOT NULL,
	"stage" text DEFAULT 'group' NOT NULL,
	"group_name" text DEFAULT '' NOT NULL,
	"status" text DEFAULT 'scheduled' NOT NULL,
	"a_runs" integer DEFAULT 0 NOT NULL,
	"a_wkts" integer DEFAULT 0 NOT NULL,
	"a_balls" integer DEFAULT 0 NOT NULL,
	"a_all_out" boolean DEFAULT false NOT NULL,
	"b_runs" integer DEFAULT 0 NOT NULL,
	"b_wkts" integer DEFAULT 0 NOT NULL,
	"b_balls" integer DEFAULT 0 NOT NULL,
	"b_all_out" boolean DEFAULT false NOT NULL,
	"winner" text,
	"match_id" uuid,
	"src_a" text DEFAULT '' NOT NULL,
	"src_b" text DEFAULT '' NOT NULL,
	"round" text DEFAULT '' NOT NULL,
	"no_date" boolean DEFAULT false NOT NULL,
	CONSTRAINT "fixtures_stage_check3" CHECK (stage = ANY (ARRAY['group'::text, 'super'::text, 'r32'::text, 'r16'::text, 'quarter'::text, 'semi'::text, 'final'::text, 'ko'::text])),
	CONSTRAINT "fixtures_status_check" CHECK (status = ANY (ARRAY['scheduled'::text, 'live'::text, 'done'::text]))
);
--> statement-breakpoint
CREATE TABLE "tournament_teams" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"tournament_id" uuid NOT NULL,
	"name" text NOT NULL,
	"group_name" text DEFAULT 'A' NOT NULL,
	"entry_paid" boolean DEFAULT false NOT NULL
);
--> statement-breakpoint
CREATE TABLE "tournaments" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"name" text NOT NULL,
	"format" text DEFAULT 'groups_knockout' NOT NULL,
	"overs" integer DEFAULT 20 NOT NULL,
	"ball_type" text DEFAULT 'tape' NOT NULL,
	"start_date" date DEFAULT CURRENT_DATE NOT NULL,
	"organiser" boolean DEFAULT true NOT NULL,
	"organiser_name" text DEFAULT '' NOT NULL,
	"entry_fee_pkr" integer DEFAULT 0 NOT NULL,
	"is_public" boolean DEFAULT false NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"awards" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"awards_published" boolean DEFAULT false NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"public_card" jsonb,
	"short_id" text GENERATED ALWAYS AS ("left"(replace((id)::text, '-'::text, ''::text), 8)) STORED,
	"group_count" smallint DEFAULT 2 NOT NULL,
	"qualify" smallint DEFAULT 2 NOT NULL,
	"open" boolean DEFAULT false NOT NULL,
	CONSTRAINT "tournaments_format_check2" CHECK (format = ANY (ARRAY['league'::text, 'double_league'::text, 'groups_knockout'::text, 'knockout'::text, 'double_knockout'::text, 'ipl'::text, 'super'::text, 'custom'::text]))
);
--> statement-breakpoint
CREATE TABLE "billing_events" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"kind" text NOT NULL,
	"amount_pkr" integer DEFAULT 0 NOT NULL,
	"note" text DEFAULT '' NOT NULL,
	"actor" uuid,
	"at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "billing_events_kind_check" CHECK (kind = ANY (ARRAY['payment'::text, 'refund'::text, 'manual_grant'::text, 'trial_extended'::text, 'plan_changed'::text, 'trial_started'::text, 'payment_rejected'::text, 'payment_sent'::text, 'promo_days'::text, 'referral_reward'::text]))
);
--> statement-breakpoint
CREATE TABLE "code_attempts" (
	"id" bigserial PRIMARY KEY NOT NULL,
	"user_id" uuid NOT NULL,
	"club_id" uuid,
	"code" text DEFAULT '' NOT NULL,
	"at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "payment_requests" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"period" text NOT NULL,
	"amount_pkr" integer NOT NULL,
	"method" text DEFAULT '' NOT NULL,
	"payer_name" text NOT NULL,
	"payer_number" text DEFAULT '' NOT NULL,
	"receipt_path" text NOT NULL,
	"status" text DEFAULT 'pending' NOT NULL,
	"reject_reason" text DEFAULT '' NOT NULL,
	"pro_until" timestamp with time zone,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"decided_by" uuid,
	"decided_at" timestamp with time zone,
	"list_price_pkr" integer,
	"discount_pkr" integer DEFAULT 0 NOT NULL,
	"code" text DEFAULT '' NOT NULL,
	"promo_id" uuid,
	"referrer_club_id" uuid,
	"review_notes" text[] DEFAULT '{}' NOT NULL,
	CONSTRAINT "payment_requests_amount_pkr_check" CHECK (amount_pkr >= 0),
	CONSTRAINT "payment_requests_discount_pkr_check" CHECK (discount_pkr >= 0),
	CONSTRAINT "payment_requests_payer_name_check" CHECK ((length(TRIM(BOTH FROM payer_name)) >= 2) AND (length(TRIM(BOTH FROM payer_name)) <= 80)),
	CONSTRAINT "payment_requests_period_check" CHECK (period = ANY (ARRAY['month'::text, 'year'::text])),
	CONSTRAINT "payment_requests_status_check" CHECK (status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text]))
);
--> statement-breakpoint
CREATE TABLE "plans" (
	"id" text PRIMARY KEY NOT NULL,
	"name" text NOT NULL,
	"price_month_pkr" integer DEFAULT 0 NOT NULL,
	"price_year_pkr" integer DEFAULT 0 NOT NULL,
	"max_members" integer,
	"max_matches_month" integer,
	"max_active_tournaments" integer,
	"max_tournament_teams" integer,
	"exports" boolean DEFAULT false NOT NULL,
	"fund_goals" boolean DEFAULT false NOT NULL,
	"auto_reminders" boolean DEFAULT false NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"trial_days" integer DEFAULT 7 NOT NULL,
	"live_stream" boolean DEFAULT false NOT NULL,
	"player_stats" boolean DEFAULT false NOT NULL,
	"brackets" boolean DEFAULT false NOT NULL,
	"grace_days" integer DEFAULT 3 NOT NULL,
	CONSTRAINT "plans_grace_days_check" CHECK ((grace_days >= 0) AND (grace_days <= 14)),
	CONSTRAINT "plans_trial_days_check" CHECK ((trial_days >= 0) AND (trial_days <= 90))
);
--> statement-breakpoint
CREATE TABLE "promo_codes" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"code" text NOT NULL,
	"kind" text NOT NULL,
	"value" integer NOT NULL,
	"applies_to" text DEFAULT 'both' NOT NULL,
	"first_payment_only" boolean DEFAULT false NOT NULL,
	"max_uses" integer,
	"expires_at" timestamp with time zone,
	"active" boolean DEFAULT true NOT NULL,
	"note" text DEFAULT '' NOT NULL,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "promo_codes_code_key" UNIQUE("code"),
	CONSTRAINT "promo_codes_applies_to_check" CHECK (applies_to = ANY (ARRAY['month'::text, 'year'::text, 'both'::text])),
	CONSTRAINT "promo_codes_check" CHECK ((kind <> 'percent'::text) OR ((value >= 1) AND (value <= 90))),
	CONSTRAINT "promo_codes_check1" CHECK ((kind <> 'days'::text) OR (value <= 366)),
	CONSTRAINT "promo_codes_code_check" CHECK (code ~ '^[A-Z0-9]{3,20}$'::text),
	CONSTRAINT "promo_codes_kind_check" CHECK (kind = ANY (ARRAY['percent'::text, 'amount'::text, 'days'::text])),
	CONSTRAINT "promo_codes_max_uses_check" CHECK ((max_uses IS NULL) OR (max_uses > 0)),
	CONSTRAINT "promo_codes_note_check" CHECK (length(note) <= 200),
	CONSTRAINT "promo_codes_value_check" CHECK (value > 0)
);
--> statement-breakpoint
CREATE TABLE "promo_redemptions" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"promo_id" uuid NOT NULL,
	"club_id" uuid NOT NULL,
	"days" integer NOT NULL,
	"pro_until" timestamp with time zone NOT NULL,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "promo_redemptions_promo_id_club_id_key" UNIQUE("promo_id","club_id")
);
--> statement-breakpoint
CREATE TABLE "referral_rewards" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"referrer_club_id" uuid NOT NULL,
	"referred_club_id" uuid NOT NULL,
	"payment_id" uuid,
	"days" integer NOT NULL,
	"pro_until" timestamp with time zone NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "referral_rewards_referred_club_id_key" UNIQUE("referred_club_id")
);
--> statement-breakpoint
CREATE TABLE "subscriptions" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"store" text NOT NULL,
	"product_id" text NOT NULL,
	"purchase_token" text,
	"status" text NOT NULL,
	"expires_at" timestamp with time zone,
	CONSTRAINT "subscriptions_store_check" CHECK (store = ANY (ARRAY['google_play'::text, 'app_store'::text, 'web'::text]))
);
--> statement-breakpoint
CREATE TABLE "admin_actions" (
	"id" bigserial PRIMARY KEY NOT NULL,
	"actor" uuid,
	"action" text NOT NULL,
	"target_type" text DEFAULT '' NOT NULL,
	"target_id" text DEFAULT '' NOT NULL,
	"target_name" text DEFAULT '' NOT NULL,
	"summary" text DEFAULT '' NOT NULL,
	"at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "admin_actions_action_check" CHECK ((length(action) >= 3) AND (length(action) <= 60)),
	CONSTRAINT "admin_actions_summary_check" CHECK (length(summary) <= 500)
);
--> statement-breakpoint
CREATE TABLE "announcements" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"title" text NOT NULL,
	"body" text NOT NULL,
	"audience" text DEFAULT 'all' NOT NULL,
	"published" boolean DEFAULT false NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"kind" text DEFAULT 'news' NOT NULL,
	"action" text DEFAULT '' NOT NULL,
	"url" text DEFAULT '' NOT NULL,
	"promo_code" text DEFAULT '' NOT NULL,
	"owners_only" boolean DEFAULT false NOT NULL,
	"sent_count" integer,
	"sent_at" timestamp with time zone,
	CONSTRAINT "announcements_action_check" CHECK ((action = ANY (ARRAY[''::text, 'pro'::text, 'invite'::text, 'url'::text])) AND ((action <> 'url'::text) OR (url ~ '^https://[^s]+$'::text))),
	CONSTRAINT "announcements_audience_check" CHECK (audience = ANY (ARRAY['all'::text, 'free'::text, 'trial'::text, 'pro'::text])),
	CONSTRAINT "announcements_kind_check" CHECK (kind = ANY (ARRAY['news'::text, 'offer'::text])),
	CONSTRAINT "announcements_promo_code_check" CHECK (promo_code ~ '^[A-Za-z0-9_-]{0,24}$'::text)
);
--> statement-breakpoint
CREATE TABLE "app_settings" (
	"id" integer PRIMARY KEY DEFAULT 1 NOT NULL,
	"apk_url" text DEFAULT 'https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk' NOT NULL,
	"play_url" text DEFAULT '' NOT NULL,
	"app_version" text DEFAULT '' NOT NULL,
	"apk_size" text DEFAULT '' NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_by" uuid,
	"pay_methods" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"pay_note" text DEFAULT '' NOT NULL,
	"pay_whatsapp" text DEFAULT '' NOT NULL,
	"referrals_on" boolean DEFAULT true NOT NULL,
	"referral_reward_days" integer DEFAULT 30 NOT NULL,
	"referral_discount_pct" integer DEFAULT 10 NOT NULL,
	"referral_max_per_year" integer DEFAULT 12 NOT NULL,
	CONSTRAINT "app_settings_apk_url_check" CHECK (apk_url ~ '^https://'::text),
	CONSTRAINT "app_settings_id_check" CHECK (id = 1),
	CONSTRAINT "app_settings_pay_methods_check" CHECK (jsonb_typeof(pay_methods) = 'array'::text),
	CONSTRAINT "app_settings_play_url_check" CHECK ((play_url = ''::text) OR (play_url ~ '^https://'::text)),
	CONSTRAINT "app_settings_referral_discount_pct_check" CHECK ((referral_discount_pct >= 0) AND (referral_discount_pct <= 90)),
	CONSTRAINT "app_settings_referral_max_per_year_check" CHECK ((referral_max_per_year >= 0) AND (referral_max_per_year <= 100)),
	CONSTRAINT "app_settings_referral_reward_days_check" CHECK ((referral_reward_days >= 0) AND (referral_reward_days <= 365))
);
--> statement-breakpoint
CREATE TABLE "platform_admins" (
	"user_id" uuid PRIMARY KEY NOT NULL,
	"role" text DEFAULT 'support' NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "platform_admins_role_check" CHECK (role = ANY (ARRAY['owner'::text, 'billing'::text, 'support'::text]))
);
--> statement-breakpoint
CREATE TABLE "camera_devices" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"link_id" uuid NOT NULL,
	"club_id" uuid NOT NULL,
	"key_hash" text NOT NULL,
	"name" text DEFAULT '' NOT NULL,
	"code" text NOT NULL,
	"via" text NOT NULL,
	"status" text DEFAULT 'waiting' NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"decided_at" timestamp with time zone,
	"decided_by" uuid,
	"decided_name" text,
	"last_seen_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "camera_devices_link_id_key_hash_key" UNIQUE("link_id","key_hash"),
	CONSTRAINT "camera_devices_status_check" CHECK (status = ANY (ARRAY['waiting'::text, 'allowed'::text, 'denied'::text, 'removed'::text])),
	CONSTRAINT "camera_devices_via_check" CHECK (via = ANY (ARRAY['link'::text, 'qr'::text, 'phone'::text]))
);
--> statement-breakpoint
CREATE TABLE "club_live" (
	"club_id" uuid PRIMARY KEY NOT NULL,
	"destination_id" uuid,
	"auto_start" boolean DEFAULT true NOT NULL,
	"show_strip" boolean DEFAULT true NOT NULL,
	"show_popups" boolean DEFAULT true NOT NULL,
	"end_after_result" boolean DEFAULT true NOT NULL,
	"camera_token" text NOT NULL,
	"camera" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"camera_seen_at" timestamp with time zone,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"extra_destinations" uuid[] DEFAULT '{}' NOT NULL,
	"website_only" boolean DEFAULT false NOT NULL,
	CONSTRAINT "club_live_camera_token_key" UNIQUE("camera_token"),
	CONSTRAINT "club_live_extra_max" CHECK (cardinality(extra_destinations) <= 2)
);
--> statement-breakpoint
CREATE TABLE "live_cameras" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"club_id" uuid NOT NULL,
	"match_id" text NOT NULL,
	"destination_id" uuid,
	"token" text NOT NULL,
	"title" text DEFAULT '' NOT NULL,
	"subtitle" text DEFAULT '' NOT NULL,
	"overlay" jsonb,
	"overlay_seq" integer DEFAULT 0 NOT NULL,
	"show_strip" boolean DEFAULT true NOT NULL,
	"show_popups" boolean DEFAULT true NOT NULL,
	"state" text DEFAULT 'waiting' NOT NULL,
	"camera" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"camera_seen_at" timestamp with time zone,
	"relay" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"live_since" timestamp with time zone,
	"stop_requested" boolean DEFAULT false NOT NULL,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"ended_at" timestamp with time zone,
	"auto" boolean DEFAULT false NOT NULL,
	"end_at" timestamp with time zone,
	"fans" jsonb,
	"background" text DEFAULT 'auto' NOT NULL,
	"on_air_at" timestamp with time zone,
	"studio" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"director" text,
	"director_user" uuid,
	"director_name" text,
	"director_seen_at" timestamp with time zone,
	"director_log" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"note" text DEFAULT '' NOT NULL,
	"secure" boolean DEFAULT false NOT NULL,
	"approval" boolean DEFAULT true NOT NULL,
	"join_until" timestamp with time zone,
	"pair_code" text,
	"pair_until" timestamp with time zone,
	"extra_destinations" uuid[] DEFAULT '{}' NOT NULL,
	"post" jsonb,
	"lives" jsonb,
	"retry_at" timestamp with time zone,
	"drone_key" text NOT NULL,
	"drone_show" text DEFAULT 'off' NOT NULL,
	"drone_until" timestamp with time zone,
	"drone_cut_at" timestamp with time zone,
	CONSTRAINT "live_cameras_token_key" UNIQUE("token"),
	CONSTRAINT "live_cameras_background_check" CHECK (background = ANY (ARRAY['auto'::text, 'camera'::text, 'score'::text])),
	CONSTRAINT "live_cameras_drone_show_check" CHECK (drone_show = ANY (ARRAY['off'::text, 'full'::text, 'corner'::text])),
	CONSTRAINT "live_cameras_extra_max" CHECK (cardinality(extra_destinations) <= 2),
	CONSTRAINT "live_cameras_match_id_check" CHECK (length(match_id) <= 64),
	CONSTRAINT "live_cameras_note_check" CHECK (char_length(note) <= 80),
	CONSTRAINT "live_cameras_state_check" CHECK (state = ANY (ARRAY['waiting'::text, 'live'::text, 'reconnecting'::text, 'ended'::text])),
	CONSTRAINT "live_cameras_subtitle_check" CHECK (length(subtitle) <= 160),
	CONSTRAINT "live_cameras_title_check" CHECK (length(title) <= 120)
);
--> statement-breakpoint
CREATE TABLE "live_destinations" (
	"id" uuid PRIMARY KEY NOT NULL,
	"club_id" uuid NOT NULL,
	"name" text DEFAULT '' NOT NULL,
	"kind" text DEFAULT 'page' NOT NULL,
	"stream_key" text NOT NULL,
	"created_by" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"fb_page_id" text,
	"audience" text DEFAULT 'public' NOT NULL,
	"fb_account_id" text,
	"fb_account_name" text,
	"followers" integer,
	"live_check" jsonb,
	"cap" text,
	CONSTRAINT "live_destinations_audience_check" CHECK (audience = ANY (ARRAY['public'::text, 'friends'::text, 'only_me'::text])),
	CONSTRAINT "live_destinations_kind_check" CHECK (kind = ANY (ARRAY['page'::text, 'profile'::text, 'group'::text])),
	CONSTRAINT "live_destinations_name_check" CHECK (length(name) <= 80),
	CONSTRAINT "live_destinations_stream_key_check" CHECK ((length(stream_key) <= 500) AND ((fb_page_id IS NOT NULL) OR (length(stream_key) >= 1)))
);
--> statement-breakpoint
CREATE TABLE "relay_private"."config" (
	"id" integer PRIMARY KEY DEFAULT 1 NOT NULL,
	"url" text DEFAULT '' NOT NULL,
	"secret_hash" text DEFAULT '' NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	"studio" boolean DEFAULT false NOT NULL,
	"studio_seen_at" timestamp with time zone,
	"studio_alerted_at" timestamp with time zone,
	"accounts_seen_at" timestamp with time zone,
	CONSTRAINT "config_id_check" CHECK (id = 1)
);
--> statement-breakpoint
CREATE TABLE "fb_private"."choices" (
	"id" text PRIMARY KEY NOT NULL,
	"club_id" uuid NOT NULL,
	"user_id" uuid,
	"account_id" text NOT NULL,
	"account_name" text DEFAULT '' NOT NULL,
	"items" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"state" text
);
--> statement-breakpoint
CREATE TABLE "fb_private"."config" (
	"id" integer PRIMARY KEY DEFAULT 1 NOT NULL,
	"graph" text DEFAULT 'https://graph.facebook.com/v26.0' NOT NULL,
	"usage" jsonb,
	"usage_at" timestamp with time zone,
	"busy_until" timestamp with time zone,
	CONSTRAINT "config_id_check" CHECK (id = 1)
);
--> statement-breakpoint
CREATE TABLE "fb_private"."extra_lives" (
	"camera_id" uuid NOT NULL,
	"destination_id" uuid,
	"page_id" text NOT NULL,
	"live_id" text,
	"stream_url" text,
	"permalink" text,
	"comment_id" text,
	"created_at" timestamp with time zone,
	"checked_at" timestamp with time zone,
	"ended_at" timestamp with time zone,
	"error" text,
	"error_at" timestamp with time zone,
	"error_kind" text,
	"busy_count" integer DEFAULT 0 NOT NULL,
	CONSTRAINT "extra_lives_pkey" PRIMARY KEY("camera_id","page_id")
);
--> statement-breakpoint
CREATE TABLE "fb_private"."fan_reads" (
	"camera_id" uuid PRIMARY KEY NOT NULL,
	"at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "fb_private"."jobs" (
	"id" bigserial PRIMARY KEY NOT NULL,
	"key" text,
	"club_id" uuid NOT NULL,
	"page_id" text NOT NULL,
	"method" text NOT NULL,
	"path" text NOT NULL,
	"params" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"after" text,
	"ctx" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"state" text DEFAULT 'queued' NOT NULL,
	"attempts" integer DEFAULT 0 NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"claimed_at" timestamp with time zone,
	"done_at" timestamp with time zone,
	"status" integer,
	"body" jsonb,
	"note" text,
	CONSTRAINT "jobs_after_check" CHECK (after ~ '^[a-z_]+$'::text),
	CONSTRAINT "jobs_method_check" CHECK (method = ANY (ARRAY['GET'::text, 'POST'::text])),
	CONSTRAINT "jobs_state_check" CHECK (state = ANY (ARRAY['queued'::text, 'running'::text, 'done'::text]))
);
--> statement-breakpoint
CREATE TABLE "fb_private"."live_comments" (
	"camera_id" uuid NOT NULL,
	"id" text NOT NULL,
	"name" text DEFAULT '' NOT NULL,
	"from_id" text,
	"message" text DEFAULT '' NOT NULL,
	"at" timestamp with time zone,
	"liked" boolean DEFAULT false NOT NULL,
	"hidden" boolean DEFAULT false NOT NULL,
	"mine" boolean DEFAULT false NOT NULL,
	"parent" text,
	"like_count" integer DEFAULT 0 NOT NULL,
	"page_id" text,
	CONSTRAINT "live_comments_pkey" PRIMARY KEY("camera_id","id")
);
--> statement-breakpoint
CREATE TABLE "fb_private"."lives" (
	"camera_id" uuid PRIMARY KEY NOT NULL,
	"page_id" text,
	"live_id" text,
	"stream_url" text,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"ended_at" timestamp with time zone,
	"error" text,
	"error_at" timestamp with time zone,
	"permalink" text,
	"comment_id" text,
	"checked_at" timestamp with time zone,
	"busy_count" integer DEFAULT 0 NOT NULL
);
--> statement-breakpoint
CREATE TABLE "fb_private"."oauth_states" (
	"state" text PRIMARY KEY NOT NULL,
	"club_id" uuid NOT NULL,
	"user_id" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"kind" text DEFAULT 'page' NOT NULL
);
--> statement-breakpoint
CREATE TABLE "fb_private"."pages" (
	"club_id" uuid NOT NULL,
	"page_id" text NOT NULL,
	"token" text NOT NULL,
	"connected_by" text,
	"connected_at" timestamp with time zone DEFAULT now() NOT NULL,
	"kind" text DEFAULT 'page' NOT NULL,
	"expires_at" timestamp with time zone,
	CONSTRAINT "pages_pkey" PRIMARY KEY("club_id","page_id")
);
--> statement-breakpoint
CREATE TABLE "fb_private"."phone_lives" (
	"live_id" text PRIMARY KEY NOT NULL,
	"club_id" uuid NOT NULL,
	"destination_id" uuid,
	"page_id" text NOT NULL,
	"match_id" uuid,
	"user_id" uuid,
	"stream_url" text,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"seen_at" timestamp with time zone,
	"ended_at" timestamp with time zone,
	"note" text,
	"overlay" jsonb,
	"mode" text DEFAULT 'auto' NOT NULL,
	"stand_in_at" timestamp with time zone,
	"stand_in_state" text,
	"away" boolean DEFAULT false NOT NULL,
	"hands_over" boolean DEFAULT false NOT NULL,
	CONSTRAINT "phone_lives_mode_check" CHECK (mode = ANY (ARRAY['auto'::text, 'score'::text]))
);
--> statement-breakpoint
CREATE TABLE "notification_prefs" (
	"user_id" uuid PRIMARY KEY NOT NULL,
	"muted" text[] DEFAULT '{}' NOT NULL,
	"quiet" boolean DEFAULT true NOT NULL,
	"quiet_from" smallint DEFAULT 23 NOT NULL,
	"quiet_to" smallint DEFAULT 7 NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "notification_prefs_quiet_from_check" CHECK ((quiet_from >= 0) AND (quiet_from <= 23)),
	CONSTRAINT "notification_prefs_quiet_to_check" CHECK ((quiet_to >= 0) AND (quiet_to <= 23))
);
--> statement-breakpoint
CREATE TABLE "notifications" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"user_id" uuid NOT NULL,
	"club_id" uuid,
	"kind" text NOT NULL,
	"title" text NOT NULL,
	"body" text DEFAULT '' NOT NULL,
	"link" text DEFAULT '' NOT NULL,
	"data" jsonb DEFAULT '{}'::jsonb NOT NULL,
	"read_at" timestamp with time zone,
	"pushed_at" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "notify_private"."config" (
	"id" integer PRIMARY KEY DEFAULT 1 NOT NULL,
	"push_url" text DEFAULT '' NOT NULL,
	"push_secret" text DEFAULT '' NOT NULL,
	"vapid_public" text DEFAULT '' NOT NULL,
	"vapid_private" text DEFAULT '' NOT NULL,
	CONSTRAINT "config_id_check" CHECK (id = 1)
);
--> statement-breakpoint
CREATE TABLE "notify_private"."live_sent" (
	"match_id" uuid PRIMARY KEY NOT NULL,
	"at" timestamp with time zone DEFAULT now() NOT NULL,
	"pending" boolean DEFAULT false NOT NULL,
	"card" jsonb
);
--> statement-breakpoint
CREATE TABLE "notify_private"."match_follows" (
	"match_id" uuid NOT NULL,
	"token" text NOT NULL,
	"platform" text NOT NULL,
	"user_id" uuid,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "match_follows_pkey" PRIMARY KEY("match_id","token"),
	CONSTRAINT "match_follows_platform_check" CHECK (platform = ANY (ARRAY['android'::text, 'web'::text]))
);
--> statement-breakpoint
CREATE TABLE "notify_private"."sent" (
	"key" text PRIMARY KEY NOT NULL,
	"at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "push_tokens" (
	"token" text PRIMARY KEY NOT NULL,
	"user_id" uuid NOT NULL,
	"platform" text DEFAULT 'android' NOT NULL,
	"device" text DEFAULT '' NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "site_events" (
	"id" bigserial PRIMARY KEY NOT NULL,
	"visit_id" text NOT NULL,
	"at" timestamp with time zone DEFAULT now() NOT NULL,
	"kind" text NOT NULL,
	"path" text NOT NULL,
	"button" text,
	"target" text,
	CONSTRAINT "site_events_kind_check" CHECK (kind = ANY (ARRAY['view'::text, 'click'::text]))
);
--> statement-breakpoint
CREATE TABLE "site_visits" (
	"id" text PRIMARY KEY NOT NULL,
	"visitor_id" text NOT NULL,
	"started_at" timestamp with time zone DEFAULT now() NOT NULL,
	"last_at" timestamp with time zone DEFAULT now() NOT NULL,
	"landing_path" text NOT NULL,
	"referrer_host" text,
	"source" text DEFAULT 'direct' NOT NULL,
	"medium" text DEFAULT 'direct' NOT NULL,
	"campaign" text,
	"country" text,
	"region" text,
	"city" text,
	"device" text DEFAULT 'computer' NOT NULL,
	"os" text DEFAULT 'Other' NOT NULL,
	"browser" text DEFAULT 'Other' NOT NULL,
	"lang" text,
	"pages" integer DEFAULT 1 NOT NULL,
	"clicks" integer DEFAULT 0 NOT NULL,
	"downloads" integer DEFAULT 0 NOT NULL,
	"last_button" text,
	"seconds" integer DEFAULT 0 NOT NULL,
	CONSTRAINT "site_visits_device_check" CHECK (device = ANY (ARRAY['phone'::text, 'tablet'::text, 'computer'::text])),
	CONSTRAINT "site_visits_id_check" CHECK (id ~ '^v_[a-z0-9]{8,40}$'::text),
	CONSTRAINT "site_visits_visitor_id_check" CHECK (visitor_id ~ '^u_[a-z0-9]{8,40}$'::text)
);
--> statement-breakpoint
CREATE TABLE "support_messages" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"ticket_id" uuid NOT NULL,
	"author_id" uuid,
	"from_admin" boolean DEFAULT false NOT NULL,
	"kind" text DEFAULT 'message' NOT NULL,
	"body" text DEFAULT '' NOT NULL,
	"files" jsonb DEFAULT '[]'::jsonb NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "support_messages_body_check" CHECK (length(body) <= 5000),
	CONSTRAINT "support_messages_files_check" CHECK (jsonb_typeof(files) = 'array'::text),
	CONSTRAINT "support_messages_kind_check" CHECK (kind = ANY (ARRAY['message'::text, 'event'::text]))
);
--> statement-breakpoint
CREATE TABLE "support_tickets" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"number" bigint GENERATED ALWAYS AS IDENTITY (sequence name "support_tickets_number_seq" INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807 START WITH 1 CACHE 1),
	"user_id" uuid,
	"club_id" uuid,
	"source" text DEFAULT 'app' NOT NULL,
	"name" text DEFAULT '' NOT NULL,
	"email" text DEFAULT '' NOT NULL,
	"phone" text DEFAULT '' NOT NULL,
	"subject" text NOT NULL,
	"category" text DEFAULT 'general' NOT NULL,
	"status" text DEFAULT 'open' NOT NULL,
	"priority" text DEFAULT 'normal' NOT NULL,
	"web_token_hash" text,
	"origin_hash" text,
	"file_key" uuid DEFAULT gen_random_uuid() NOT NULL,
	"last_message_at" timestamp with time zone DEFAULT now() NOT NULL,
	"last_from" text DEFAULT 'user' NOT NULL,
	"user_unread" integer DEFAULT 0 NOT NULL,
	"admin_unread" integer DEFAULT 0 NOT NULL,
	"resolved_at" timestamp with time zone,
	"closed_at" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	"updated_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "support_tickets_number_key" UNIQUE("number"),
	CONSTRAINT "support_tickets_web_token_hash_key" UNIQUE("web_token_hash"),
	CONSTRAINT "support_tickets_file_key_key" UNIQUE("file_key"),
	CONSTRAINT "support_tickets_category_check" CHECK (category = ANY (ARRAY['general'::text, 'account'::text, 'billing'::text, 'scoring'::text, 'live'::text, 'bug'::text, 'other'::text])),
	CONSTRAINT "support_tickets_last_from_check" CHECK (last_from = ANY (ARRAY['user'::text, 'admin'::text])),
	CONSTRAINT "support_tickets_priority_check" CHECK (priority = ANY (ARRAY['low'::text, 'normal'::text, 'high'::text, 'urgent'::text])),
	CONSTRAINT "support_tickets_source_check" CHECK (source = ANY (ARRAY['app'::text, 'website'::text])),
	CONSTRAINT "support_tickets_status_check" CHECK (status = ANY (ARRAY['open'::text, 'in_progress'::text, 'waiting_on_user'::text, 'resolved'::text, 'closed'::text])),
	CONSTRAINT "support_tickets_subject_check" CHECK ((length(subject) >= 1) AND (length(subject) <= 140))
);
--> statement-breakpoint
ALTER TABLE "account_events" ADD CONSTRAINT "account_events_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "account_sessions" ADD CONSTRAINT "account_sessions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "auth"."sessions" ADD CONSTRAINT "sessions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "profiles" ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "auth"."refresh_tokens" ADD CONSTRAINT "refresh_tokens_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "auth"."sessions"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "categories" ADD CONSTRAINT "categories_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "club_members" ADD CONSTRAINT "club_members_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "club_members" ADD CONSTRAINT "club_members_profile_id_fkey" FOREIGN KEY ("profile_id") REFERENCES "auth"."users"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "clubs" ADD CONSTRAINT "clubs_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "clubs" ADD CONSTRAINT "clubs_referred_by_fkey" FOREIGN KEY ("referred_by") REFERENCES "public"."clubs"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "dues" ADD CONSTRAINT "dues_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "dues" ADD CONSTRAINT "dues_member_id_fkey" FOREIGN KEY ("member_id") REFERENCES "public"."club_members"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fee_plans" ADD CONSTRAINT "fee_plans_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fund_goals" ADD CONSTRAINT "fund_goals_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "supporters" ADD CONSTRAINT "supporters_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "transactions" ADD CONSTRAINT "transactions_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "transactions" ADD CONSTRAINT "transactions_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "transactions" ADD CONSTRAINT "transactions_fund_goal_id_fkey" FOREIGN KEY ("fund_goal_id") REFERENCES "public"."fund_goals"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "transactions" ADD CONSTRAINT "transactions_member_id_fkey" FOREIGN KEY ("member_id") REFERENCES "public"."club_members"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "transactions" ADD CONSTRAINT "transactions_supporter_id_fkey" FOREIGN KEY ("supporter_id") REFERENCES "public"."supporters"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "availability" ADD CONSTRAINT "availability_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."matches"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "availability" ADD CONSTRAINT "availability_member_id_fkey" FOREIGN KEY ("member_id") REFERENCES "public"."club_members"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "ball_events" ADD CONSTRAINT "ball_events_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "ball_events" ADD CONSTRAINT "ball_events_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."matches"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "matches" ADD CONSTRAINT "matches_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "matches" ADD CONSTRAINT "matches_fixture_id_fkey" FOREIGN KEY ("fixture_id") REFERENCES "public"."fixtures"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "matches" ADD CONSTRAINT "matches_scorer_id_fkey" FOREIGN KEY ("scorer_id") REFERENCES "auth"."users"("id") ON DELETE no action ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "matches" ADD CONSTRAINT "matches_tournament_id_fkey" FOREIGN KEY ("tournament_id") REFERENCES "public"."tournaments"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "players" ADD CONSTRAINT "players_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "players" ADD CONSTRAINT "players_member_id_fkey" FOREIGN KEY ("member_id") REFERENCES "public"."club_members"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "players" ADD CONSTRAINT "players_merged_into_fkey" FOREIGN KEY ("merged_into") REFERENCES "public"."players"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "players" ADD CONSTRAINT "players_team_id_fkey" FOREIGN KEY ("team_id") REFERENCES "public"."teams"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "teams" ADD CONSTRAINT "teams_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fixtures" ADD CONSTRAINT "fixtures_match_fk" FOREIGN KEY ("match_id") REFERENCES "public"."matches"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fixtures" ADD CONSTRAINT "fixtures_team_a_fkey" FOREIGN KEY ("team_a") REFERENCES "public"."tournament_teams"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fixtures" ADD CONSTRAINT "fixtures_team_b_fkey" FOREIGN KEY ("team_b") REFERENCES "public"."tournament_teams"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fixtures" ADD CONSTRAINT "fixtures_tournament_id_fkey" FOREIGN KEY ("tournament_id") REFERENCES "public"."tournaments"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "tournament_teams" ADD CONSTRAINT "tournament_teams_tournament_id_fkey" FOREIGN KEY ("tournament_id") REFERENCES "public"."tournaments"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "tournaments" ADD CONSTRAINT "tournaments_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "billing_events" ADD CONSTRAINT "billing_events_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "payment_requests" ADD CONSTRAINT "payment_requests_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "payment_requests" ADD CONSTRAINT "payment_requests_promo_id_fkey" FOREIGN KEY ("promo_id") REFERENCES "public"."promo_codes"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "payment_requests" ADD CONSTRAINT "payment_requests_referrer_club_id_fkey" FOREIGN KEY ("referrer_club_id") REFERENCES "public"."clubs"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "promo_redemptions" ADD CONSTRAINT "promo_redemptions_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "promo_redemptions" ADD CONSTRAINT "promo_redemptions_promo_id_fkey" FOREIGN KEY ("promo_id") REFERENCES "public"."promo_codes"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "referral_rewards" ADD CONSTRAINT "referral_rewards_payment_id_fkey" FOREIGN KEY ("payment_id") REFERENCES "public"."payment_requests"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "referral_rewards" ADD CONSTRAINT "referral_rewards_referred_club_id_fkey" FOREIGN KEY ("referred_club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "referral_rewards" ADD CONSTRAINT "referral_rewards_referrer_club_id_fkey" FOREIGN KEY ("referrer_club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "subscriptions" ADD CONSTRAINT "subscriptions_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "admin_actions" ADD CONSTRAINT "admin_actions_actor_fkey" FOREIGN KEY ("actor") REFERENCES "auth"."users"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "platform_admins" ADD CONSTRAINT "platform_admins_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "camera_devices" ADD CONSTRAINT "camera_devices_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "camera_devices" ADD CONSTRAINT "camera_devices_link_id_fkey" FOREIGN KEY ("link_id") REFERENCES "public"."live_cameras"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "club_live" ADD CONSTRAINT "club_live_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "club_live" ADD CONSTRAINT "club_live_destination_id_fkey" FOREIGN KEY ("destination_id") REFERENCES "public"."live_destinations"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "live_cameras" ADD CONSTRAINT "live_cameras_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "live_cameras" ADD CONSTRAINT "live_cameras_destination_id_fkey" FOREIGN KEY ("destination_id") REFERENCES "public"."live_destinations"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "live_destinations" ADD CONSTRAINT "live_destinations_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."choices" ADD CONSTRAINT "choices_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."extra_lives" ADD CONSTRAINT "extra_lives_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."live_cameras"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."fan_reads" ADD CONSTRAINT "fan_reads_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."live_cameras"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."live_comments" ADD CONSTRAINT "live_comments_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."live_cameras"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."lives" ADD CONSTRAINT "lives_camera_id_fkey" FOREIGN KEY ("camera_id") REFERENCES "public"."live_cameras"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."oauth_states" ADD CONSTRAINT "oauth_states_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."pages" ADD CONSTRAINT "pages_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "fb_private"."phone_lives" ADD CONSTRAINT "phone_lives_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "notification_prefs" ADD CONSTRAINT "notification_prefs_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "notifications" ADD CONSTRAINT "notifications_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "notifications" ADD CONSTRAINT "notifications_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "notify_private"."live_sent" ADD CONSTRAINT "live_sent_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."matches"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "notify_private"."match_follows" ADD CONSTRAINT "match_follows_match_id_fkey" FOREIGN KEY ("match_id") REFERENCES "public"."matches"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "notify_private"."match_follows" ADD CONSTRAINT "match_follows_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "push_tokens" ADD CONSTRAINT "push_tokens_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "site_events" ADD CONSTRAINT "site_events_visit_id_fkey" FOREIGN KEY ("visit_id") REFERENCES "public"."site_visits"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "support_messages" ADD CONSTRAINT "support_messages_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "auth"."users"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "support_messages" ADD CONSTRAINT "support_messages_ticket_id_fkey" FOREIGN KEY ("ticket_id") REFERENCES "public"."support_tickets"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "support_tickets" ADD CONSTRAINT "support_tickets_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "support_tickets" ADD CONSTRAINT "support_tickets_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "account_events_user_idx" ON "account_events" USING btree ("user_id","created_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "account_sessions_user_idx" ON "account_sessions" USING btree ("user_id","last_seen_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "sessions_user_idx" ON "auth"."sessions" USING btree ("user_id");--> statement-breakpoint
CREATE INDEX "one_time_codes_email_idx" ON "auth"."one_time_codes" USING btree ("email","created_at" DESC NULLS LAST);--> statement-breakpoint
CREATE UNIQUE INDEX "refresh_tokens_hash_key" ON "auth"."refresh_tokens" USING btree ("token_hash");--> statement-breakpoint
CREATE INDEX "refresh_tokens_session_idx" ON "auth"."refresh_tokens" USING btree ("session_id");--> statement-breakpoint
CREATE UNIQUE INDEX "users_email_key" ON "auth"."users" USING btree ("email");--> statement-breakpoint
CREATE INDEX "club_members_profile_id_idx" ON "club_members" USING btree ("profile_id");--> statement-breakpoint
CREATE INDEX "transactions_club_id_date_idx" ON "transactions" USING btree ("club_id","date" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "matches_club_id_starts_at_idx" ON "matches" USING btree ("club_id","starts_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "matches_short_id_idx" ON "matches" USING btree ("short_id");--> statement-breakpoint
CREATE INDEX "players_club_id_idx" ON "players" USING btree ("club_id");--> statement-breakpoint
CREATE INDEX "players_team_id_idx" ON "players" USING btree ("team_id");--> statement-breakpoint
CREATE INDEX "teams_club_id_idx" ON "teams" USING btree ("club_id");--> statement-breakpoint
CREATE INDEX "tournaments_short_id_idx" ON "tournaments" USING btree ("short_id");--> statement-breakpoint
CREATE INDEX "code_attempts_user_at" ON "code_attempts" USING btree ("user_id","at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "payment_requests_club_idx" ON "payment_requests" USING btree ("club_id","created_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "payment_requests_pending_idx" ON "payment_requests" USING btree ("status") WHERE (status = 'pending'::text);--> statement-breakpoint
CREATE INDEX "admin_actions_at" ON "admin_actions" USING btree ("at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "camera_devices_link" ON "camera_devices" USING btree ("link_id","status");--> statement-breakpoint
CREATE UNIQUE INDEX "live_cameras_drone_key" ON "live_cameras" USING btree ("drone_key");--> statement-breakpoint
CREATE INDEX "live_cameras_match" ON "live_cameras" USING btree ("club_id","match_id","created_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "live_destinations_club" ON "live_destinations" USING btree ("club_id","created_at");--> statement-breakpoint
CREATE UNIQUE INDEX "live_destinations_fb_page" ON "live_destinations" USING btree ("club_id","fb_page_id") WHERE (fb_page_id IS NOT NULL);--> statement-breakpoint
CREATE INDEX "choices_state_idx" ON "fb_private"."choices" USING btree ("state");--> statement-breakpoint
CREATE INDEX "jobs_done_at" ON "fb_private"."jobs" USING btree ("done_at") WHERE (state = 'done'::text);--> statement-breakpoint
CREATE UNIQUE INDEX "jobs_key_open" ON "fb_private"."jobs" USING btree ("key") WHERE ((state <> 'done'::text) AND (key IS NOT NULL));--> statement-breakpoint
CREATE INDEX "jobs_open" ON "fb_private"."jobs" USING btree ("id") WHERE (state <> 'done'::text);--> statement-breakpoint
CREATE INDEX "live_comments_at" ON "fb_private"."live_comments" USING btree ("camera_id","at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "phone_lives_open" ON "fb_private"."phone_lives" USING btree ("club_id","match_id") WHERE (ended_at IS NULL);--> statement-breakpoint
CREATE INDEX "notifications_unread_idx" ON "notifications" USING btree ("user_id") WHERE (read_at IS NULL);--> statement-breakpoint
CREATE INDEX "notifications_user_idx" ON "notifications" USING btree ("user_id","created_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "live_sent_pending_idx" ON "notify_private"."live_sent" USING btree ("at") WHERE pending;--> statement-breakpoint
CREATE INDEX "match_follows_token_idx" ON "notify_private"."match_follows" USING btree ("token");--> statement-breakpoint
CREATE INDEX "push_tokens_user_idx" ON "push_tokens" USING btree ("user_id");--> statement-breakpoint
CREATE INDEX "site_events_at" ON "site_events" USING btree ("at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "site_events_visit" ON "site_events" USING btree ("visit_id");--> statement-breakpoint
CREATE INDEX "site_visits_last" ON "site_visits" USING btree ("last_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "site_visits_started" ON "site_visits" USING btree ("started_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "site_visits_visitor" ON "site_visits" USING btree ("visitor_id","started_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "support_messages_ticket_idx" ON "support_messages" USING btree ("ticket_id","created_at");--> statement-breakpoint
CREATE INDEX "support_tickets_email_idx" ON "support_tickets" USING btree (lower(email),created_at);--> statement-breakpoint
CREATE INDEX "support_tickets_origin_idx" ON "support_tickets" USING btree ("origin_hash","created_at");--> statement-breakpoint
CREATE INDEX "support_tickets_status_idx" ON "support_tickets" USING btree ("status","last_message_at" DESC NULLS FIRST);--> statement-breakpoint
CREATE INDEX "support_tickets_user_idx" ON "support_tickets" USING btree ("user_id","last_message_at" DESC NULLS FIRST);
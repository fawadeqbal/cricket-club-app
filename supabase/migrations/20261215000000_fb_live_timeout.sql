-- Fix: "Couldn't get the Facebook address (HTTP Error 500)".
--
-- Starting a live on a profile now makes two calls to Facebook (create the
-- live, then set who can watch). The relay calls relay_target as the anon
-- role, which Supabase stops after 3 seconds, so the call was cut off.
-- A function's own statement_timeout is applied by the API, so these get
-- more time. Nothing else changes.

alter function public.relay_target(text, text) set statement_timeout = '20s';
alter function public.relay_report(text, text, text, text) set statement_timeout = '15s';
alter function public.fb_stream_url(uuid, text, text) set statement_timeout = '20s';

notify pgrst, 'reload schema';

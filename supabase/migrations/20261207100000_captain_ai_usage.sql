-- Applied to the fillsign project, where the captain-* AI functions run.
-- captain: one row per AI request (write-up, live help, answer) from the
-- Captain meeting-notes apps, so the captain-* edge functions can rate-limit
-- per caller. Service role only: RLS on, no policies.
create table if not exists public.captain_ai_usage (
  id bigint generated always as identity primary key,
  caller text not null,
  created_at timestamptz not null default now()
);

create index if not exists captain_ai_usage_caller_time
  on public.captain_ai_usage (caller, created_at desc);

alter table public.captain_ai_usage enable row level security;

revoke all on public.captain_ai_usage from anon, authenticated;

comment on table public.captain_ai_usage is
  'captain: per-caller counter for AI write-ups, live help and answers (rate limiting). caller is a prefix plus an IP; no content is stored. Service role only, via the captain-* edge functions; no client policies.';

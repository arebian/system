-- THE SYSTEM 2.0: persistent Proof of Growth reviews.
-- Historical review snapshots are append-preserving: one submitted review per
-- player/week. AI feedback is advisory and never awards progression.

create table if not exists public.player_growth_reviews (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  week_start date not null,
  week_end date not null,
  self_assessment jsonb not null default '{}'::jsonb
    check (jsonb_typeof(self_assessment) = 'object'),
  evidence_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(evidence_snapshot) = 'object'),
  mentor_feedback jsonb not null default '{}'::jsonb
    check (jsonb_typeof(mentor_feedback) = 'object'),
  status text not null default 'REVIEWED'
    check (status in ('SUBMITTED','REVIEWED')),
  model text,
  created_at timestamptz not null default now(),
  constraint player_growth_reviews_week_range_check
    check (week_end = week_start + 6),
  constraint player_growth_reviews_week_unique unique (user_id, week_start)
);

create index if not exists player_growth_reviews_user_week_idx
  on public.player_growth_reviews(user_id, week_start desc);

alter table public.player_growth_reviews enable row level security;
revoke all on public.player_growth_reviews from anon, authenticated;
grant select on public.player_growth_reviews to authenticated;
grant all on public.player_growth_reviews to service_role;

drop policy if exists player_growth_reviews_select_own on public.player_growth_reviews;
create policy player_growth_reviews_select_own
  on public.player_growth_reviews
  for select to authenticated
  using ((select auth.uid()) = user_id);

create or replace function public.system_growth_review_context_v1(
  p_week_start date default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_week_start date := p_week_start;
  v_week_end date;
  v_start timestamptz;
  v_end timestamptz;
  v_timezone text := 'UTC';
  v_today date;
  v_current_week_start date;
  v_result jsonb;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if date_trunc('week', v_week_start::timestamp)::date <> v_week_start then
    raise exception 'GROWTH_WEEK_MUST_START_ON_MONDAY';
  end if;

  v_week_end := v_week_start + 6;
  select pr.timezone into v_timezone
  from public.player_routines pr
  where pr.user_id = v_user
    and exists (select 1 from pg_timezone_names tz where tz.name = pr.timezone);
  v_timezone := coalesce(nullif(v_timezone, ''), 'UTC');
  v_today := (now() at time zone v_timezone)::date;
  v_current_week_start := date_trunc('week', v_today::timestamp)::date;
  v_week_start := coalesce(v_week_start, v_current_week_start);
  if v_week_start <> v_current_week_start then
    raise exception 'GROWTH_REVIEW_CURRENT_WEEK_ONLY';
  end if;
  v_start := v_week_start::timestamp at time zone v_timezone;
  v_end := (v_week_end + 1)::timestamp at time zone v_timezone;

  select jsonb_build_object(
    'week_start', v_week_start,
    'week_end', v_week_end,
    'quests_assigned', (
      select count(*) from public.user_quests
      where user_id = v_user and assigned_for between v_week_start and v_week_end
    ),
    'quests_completed', (
      select count(*) from public.user_quests
      where user_id = v_user and assigned_for between v_week_start and v_week_end
        and status = 'COMPLETED'
    ),
    'quests_failed', (
      select count(*) from public.user_quests
      where user_id = v_user and assigned_for between v_week_start and v_week_end
        and status = 'FAILED'
    ),
    'objectives_completed', (
      select count(*) from public.user_quest_objectives
      where user_id = v_user and completed_at >= v_start and completed_at < v_end
    ),
    'learning_sessions', (
      select count(*) from public.learning_records
      where user_id = v_user and created_at >= v_start and created_at < v_end
    ),
    'learning_minutes', (
      select coalesce(sum(duration_minutes),0) from public.learning_records
      where user_id = v_user and created_at >= v_start and created_at < v_end
    ),
    'skill_attempts', (
      select count(*) from public.skill_attempts
      where user_id = v_user and created_at >= v_start and created_at < v_end
    ),
    'performance_entries', (
      select count(*) from public.performance_logs
      where user_id = v_user and recorded_at >= v_start and recorded_at < v_end
    ),
    'journey_events', (
      select count(*) from public.journey_events
      where user_id = v_user and occurred_at >= v_start and occurred_at < v_end
    )
  ) into v_result;

  return v_result;
end;
$function$;

revoke all on function public.system_growth_review_context_v1(date) from public, anon;
grant execute on function public.system_growth_review_context_v1(date) to authenticated;

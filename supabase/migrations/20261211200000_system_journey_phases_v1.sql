-- THE SYSTEM 2.0: evidence-based journey phases.
-- Phase transitions require server-recorded progress and repeated player reflection.
-- This is separate from E-S rank, XP, cement and class progression.

create table if not exists public.player_journey_phases (
  user_id uuid primary key references auth.users(id) on delete cascade,
  phase text not null default 'REBUILD'
    check (phase in ('REBUILD','DEVELOP','MASTER')),
  phase_started_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.player_journey_phase_history (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  previous_phase text not null check (previous_phase in ('REBUILD','DEVELOP')),
  new_phase text not null check (new_phase in ('DEVELOP','MASTER')),
  evidence_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(evidence_snapshot) = 'object'),
  created_at timestamptz not null default now(),
  constraint player_journey_phase_history_unique_transition unique (user_id,new_phase)
);

alter table public.player_journey_phases enable row level security;
alter table public.player_journey_phase_history enable row level security;

revoke all on public.player_journey_phases from anon, authenticated;
revoke all on public.player_journey_phase_history from anon, authenticated;
grant select on public.player_journey_phase_history to authenticated;
grant all on public.player_journey_phases to service_role;
grant all on public.player_journey_phase_history to service_role;

drop policy if exists player_journey_phase_history_select_own on public.player_journey_phase_history;
create policy player_journey_phase_history_select_own
  on public.player_journey_phase_history
  for select to authenticated
  using ((select auth.uid()) = user_id);

create index if not exists player_journey_phase_history_user_created_idx
  on public.player_journey_phase_history(user_id,created_at desc);

create or replace function public.system_journey_phase_context_v1()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_profile_data jsonb := '{}'::jsonb;
  v_profile_created_at timestamptz;
  v_phase text := 'REBUILD';
  v_next_phase text;
  v_phase_started_at timestamptz;
  v_days_in_phase integer := 0;
  v_window_days integer := 28;
  v_window_start date;
  v_window_start_ts timestamptz;
  v_timezone text := 'UTC';
  v_today date;
  v_assigned_quests integer := 0;
  v_completed_quests integer := 0;
  v_completed_objectives integer := 0;
  v_active_pillars integer := 0;
  v_growth_reviews integer := 0;
  v_intermediate_domains integer := 0;
  v_completion_rate numeric := 0;
  v_eligible boolean := false;
  v_domain text;
  v_band text;
  v_phase_profile jsonb;
  v_missing jsonb := '[]'::jsonb;
  v_requirements jsonb := '{}'::jsonb;
  v_history jsonb := '[]'::jsonb;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;

  select coalesce(profile_data,'{}'::jsonb), created_at
  into v_profile_data, v_profile_created_at
  from public.profiles
  where id = v_user;
  if not found then raise exception 'PROFILE_NOT_READY'; end if;

  select phase, phase_started_at
  into v_phase, v_phase_started_at
  from public.player_journey_phases
  where user_id = v_user;

  select coalesce(nullif(timezone,''),'UTC') into v_timezone
  from public.player_routines where user_id = v_user;
  v_timezone := coalesce(nullif(v_timezone,''),'UTC');

  v_phase := coalesce(v_phase, 'REBUILD');
  v_phase_started_at := coalesce(v_phase_started_at, v_profile_created_at, now());
  v_window_days := case when v_phase = 'REBUILD' then 28 else 90 end;
  v_today := (now() at time zone v_timezone)::date;
  v_window_start := v_today - (v_window_days - 1);
  v_window_start_ts := v_window_start::timestamp at time zone v_timezone;
  v_days_in_phase := greatest(0, floor(extract(epoch from (now() - v_phase_started_at)) / 86400)::integer);

  select count(*)::integer,
         count(*) filter (where status = 'COMPLETED')::integer
  into v_assigned_quests, v_completed_quests
  from public.user_quests
  where user_id = v_user
    and assigned_for >= v_window_start
    and assigned_for <= v_today;

  if v_assigned_quests > 0 then
    v_completion_rate := round((v_completed_quests::numeric / v_assigned_quests::numeric) * 100, 1);
  end if;

  select count(*)::integer
  into v_completed_objectives
  from public.user_quest_objectives
  where user_id = v_user
    and status = 'COMPLETED'
    and completed_at >= v_window_start_ts;

  select count(distinct pillar)::integer
  into v_active_pillars
  from public.user_quest_objectives
  where user_id = v_user
    and status = 'COMPLETED'
    and completed_at >= v_window_start_ts;

  select count(*)::integer
  into v_growth_reviews
  from public.player_growth_reviews
  where user_id = v_user
    and week_start >= v_window_start
    and week_start <= v_today;

  -- Temporary recovery constraints affect today's training prescription, not
  -- long-term journey eligibility. Evaluate persistent capability without them.
  v_phase_profile := v_profile_data - 'recoveryStatus';
  foreach v_domain in array array['PHYSICAL','DISCIPLINE','LEARNING','RESILIENCE','SOCIAL','INDEPENDENCE','CHARACTER'] loop
    v_phase_profile := v_phase_profile #- array['capabilityProfiles',v_domain,'recovery_status'];
    v_band := system_private.player_capability_band(v_phase_profile, v_domain);
    if system_private.capability_band_rank(v_band) >= 3 then
      v_intermediate_domains := v_intermediate_domains + 1;
    end if;
  end loop;

  if v_phase = 'REBUILD' then
    v_next_phase := 'DEVELOP';
    v_requirements := jsonb_build_object(
      'minimum_days_in_phase', 21,
      'completed_objectives', 24,
      'completed_quests', 8,
      'completion_rate_percent', 60,
      'growth_reviews', 2,
      'active_pillars', 2
    );
    v_eligible := v_days_in_phase >= 21
      and v_completed_objectives >= 24
      and v_completed_quests >= 8
      and v_completion_rate >= 60
      and v_growth_reviews >= 2
      and v_active_pillars >= 2;

    if v_days_in_phase < 21 then
      v_missing := v_missing || jsonb_build_array('Spend at least 21 days building your REBUILD foundation (' || v_days_in_phase || '/21 days).');
    end if;
    if v_completed_objectives < 24 then
      v_missing := v_missing || jsonb_build_array('Complete at least 24 approved objectives in the last 28 days (' || v_completed_objectives || '/24).');
    end if;
    if v_completed_quests < 8 then
      v_missing := v_missing || jsonb_build_array('Complete at least 8 daily parent quests in the last 28 days (' || v_completed_quests || '/8).');
    end if;
    if v_completion_rate < 60 then
      v_missing := v_missing || jsonb_build_array('Maintain at least 60% parent-quest completion in the last 28 days (' || v_completion_rate || '%).');
    end if;
    if v_growth_reviews < 2 then
      v_missing := v_missing || jsonb_build_array('Submit at least 2 weekly Proof of Growth reviews (' || v_growth_reviews || '/2).');
    end if;
    if v_active_pillars < 2 then
      v_missing := v_missing || jsonb_build_array('Build approved evidence in at least 2 pillars (' || v_active_pillars || '/2).');
    end if;
  elsif v_phase = 'DEVELOP' then
    v_next_phase := 'MASTER';
    v_requirements := jsonb_build_object(
      'minimum_days_in_phase', 60,
      'completed_objectives', 90,
      'completed_quests', 30,
      'completion_rate_percent', 75,
      'growth_reviews', 6,
      'active_pillars', 3,
      'intermediate_capability_domains', 2
    );
    v_eligible := v_days_in_phase >= 60
      and v_completed_objectives >= 90
      and v_completed_quests >= 30
      and v_completion_rate >= 75
      and v_growth_reviews >= 6
      and v_active_pillars >= 3
      and v_intermediate_domains >= 2;

    if v_days_in_phase < 60 then
      v_missing := v_missing || jsonb_build_array('Spend at least 60 days in DEVELOP (' || v_days_in_phase || '/60 days).');
    end if;
    if v_completed_objectives < 90 then
      v_missing := v_missing || jsonb_build_array('Complete at least 90 approved objectives in the last 90 days (' || v_completed_objectives || '/90).');
    end if;
    if v_completed_quests < 30 then
      v_missing := v_missing || jsonb_build_array('Complete at least 30 daily parent quests in the last 90 days (' || v_completed_quests || '/30).');
    end if;
    if v_completion_rate < 75 then
      v_missing := v_missing || jsonb_build_array('Maintain at least 75% parent-quest completion in the last 90 days (' || v_completion_rate || '%).');
    end if;
    if v_growth_reviews < 6 then
      v_missing := v_missing || jsonb_build_array('Submit at least 6 weekly Proof of Growth reviews (' || v_growth_reviews || '/6).');
    end if;
    if v_active_pillars < 3 then
      v_missing := v_missing || jsonb_build_array('Build approved evidence in all 3 active daily pillars (' || v_active_pillars || '/3).');
    end if;
    if v_intermediate_domains < 2 then
      v_missing := v_missing || jsonb_build_array('Reach INTERMEDIATE capability in at least 2 domains (' || v_intermediate_domains || '/2).');
    end if;
  else
    v_next_phase := null;
    v_eligible := false;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'previous_phase', h.previous_phase,
    'new_phase', h.new_phase,
    'created_at', h.created_at
  ) order by h.created_at desc), '[]'::jsonb)
  into v_history
  from (
    select previous_phase, new_phase, created_at
    from public.player_journey_phase_history
    where user_id = v_user
    order by created_at desc
    limit 5
  ) h;

  return jsonb_build_object(
    'current_phase', v_phase,
    'next_phase', v_next_phase,
    'eligible', v_eligible,
    'days_in_phase', v_days_in_phase,
    'window_days', v_window_days,
    'requirements', v_requirements,
    'missing_requirements', v_missing,
    'evidence', jsonb_build_object(
      'completed_objectives', v_completed_objectives,
      'completed_quests', v_completed_quests,
      'assigned_quests', v_assigned_quests,
      'completion_rate_percent', v_completion_rate,
      'active_pillars', v_active_pillars,
      'growth_reviews', v_growth_reviews,
      'intermediate_capability_domains', v_intermediate_domains
    ),
    'history', v_history
  );
end;
$function$;

create or replace function public.system_advance_journey_phase_v1(
  p_target_phase text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_profile_created_at timestamptz;
  v_context jsonb;
  v_current_phase text;
  v_next_phase text;
  v_target_phase text := upper(coalesce(p_target_phase, ''));
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if v_target_phase not in ('DEVELOP','MASTER') then
    raise exception 'JOURNEY_PHASE_TRANSITION_INVALID';
  end if;

  select created_at into v_profile_created_at
  from public.profiles where id = v_user;
  if not found then raise exception 'PROFILE_NOT_READY'; end if;

  insert into public.player_journey_phases(user_id,phase,phase_started_at,updated_at)
  values (v_user,'REBUILD',coalesce(v_profile_created_at,now()),now())
  on conflict (user_id) do nothing;

  perform 1 from public.player_journey_phases
  where user_id = v_user
  for update;

  v_context := public.system_journey_phase_context_v1();
  v_current_phase := v_context->>'current_phase';
  v_next_phase := v_context->>'next_phase';

  if v_target_phase <> v_next_phase then
    raise exception 'JOURNEY_PHASE_TRANSITION_INVALID';
  end if;
  if coalesce((v_context->>'eligible')::boolean,false) is not true then
    raise exception 'JOURNEY_PHASE_REQUIREMENTS_NOT_MET';
  end if;

  update public.player_journey_phases
  set phase = v_target_phase,
      phase_started_at = now(),
      updated_at = now()
  where user_id = v_user;

  insert into public.player_journey_phase_history(
    user_id,previous_phase,new_phase,evidence_snapshot
  ) values (
    v_user,v_current_phase,v_target_phase,coalesce(v_context->'evidence','{}'::jsonb)
  );

  return jsonb_build_object(
    'status','ADVANCED',
    'previous_phase',v_current_phase,
    'current_phase',v_target_phase,
    'context',public.system_journey_phase_context_v1()
  );
end;
$function$;

revoke all on function public.system_journey_phase_context_v1() from public, anon;
revoke all on function public.system_advance_journey_phase_v1(text) from public, anon;
grant execute on function public.system_journey_phase_context_v1() to authenticated;
grant execute on function public.system_advance_journey_phase_v1(text) to authenticated;

-- THE SYSTEM 2.0: capability-based physical progression.
-- Additive catalogue metadata and server-side validation. Player rank remains
-- an account progression value and is not used as a proxy for exercise ability.

create or replace function system_private.player_capability_readiness(
  p_profile_data jsonb,
  p_domain text
)
returns integer
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_domain text := upper(coalesce(p_domain, ''));
  v_user uuid := auth.uid();
  v_raw_score text;
  v_score numeric;
  v_experience text;
  v_activity text;
  v_completion numeric;
  v_streak numeric;
  v_records integer := 0;
  v_mastered integer := 0;
  v_assigned integer := 0;
  v_completed integer := 0;
  v_pillar text;
begin
  v_raw_score := coalesce(
    p_profile_data #>> array['capabilityProfiles', v_domain, 'readiness_score'],
    p_profile_data #>> array['capabilities', v_domain, 'readiness_score']
  );
  if coalesce(v_raw_score, '') ~ '^-?[0-9]+(\.[0-9]+)?$' then
    return greatest(0, least(100, round(v_raw_score::numeric)::integer));
  end if;

  if v_domain = 'PHYSICAL' then
    v_experience := upper(coalesce(p_profile_data #>> '{foundationScan,experience}', 'NEW'));
    v_activity := upper(coalesce(p_profile_data #>> '{foundationScan,activityLevel}', 'LOW'));
    return least(100,
      (case v_experience
        when 'NEW' then 20
        when 'RETURNING' then 42
        when 'REGULAR' then 63
        when 'EXPERIENCED' then 76
        else 20
      end) +
      (case v_activity
        when 'MODERATE' then 2
        when 'ACTIVE' then 5
        when 'VERY_ACTIVE' then 7
        else 0
      end)
    );
  elsif v_domain = 'DISCIPLINE' then
    if v_user is not null then
      select count(*)::integer,
             count(*) filter (where status = 'COMPLETED')::integer
      into v_assigned, v_completed
      from public.user_quests
      where user_id = v_user
        and assigned_for >= current_date - 27
        and assigned_for <= current_date;
    end if;
    if v_assigned > 0 then
      v_completion := (v_completed::numeric / v_assigned::numeric) * 100;
    else
      v_raw_score := coalesce(p_profile_data->>'recentCompletionRate', p_profile_data->>'completionRate', '');
      v_completion := case when v_raw_score ~ '^-?[0-9]+(\.[0-9]+)?$' then v_raw_score::numeric else 25 end;
    end if;
    if v_user is not null then
      select coalesce(streak, 0)::numeric into v_streak
      from public.profiles where id = v_user;
    end if;
    if v_streak is null then
      v_raw_score := coalesce(p_profile_data->>'streak', '');
      v_streak := case when v_raw_score ~ '^-?[0-9]+(\.[0-9]+)?$' then v_raw_score::numeric else 0 end;
    end if;
    v_score := greatest(0, least(100, v_completion * 0.9 + greatest(0, least(10, v_streak))));
    return round(v_score)::integer;
  elsif v_domain = 'LEARNING' then
    if v_user is not null then
      select count(*)::integer into v_records
      from public.learning_records
      where user_id = v_user and created_at >= now() - interval '28 days';
      select count(*)::integer into v_mastered
      from public.user_skills
      where user_id = v_user and status = 'MASTERED';
    else
      v_records := case when jsonb_typeof(p_profile_data->'masteryLogs') = 'array'
        then jsonb_array_length(p_profile_data->'masteryLogs') else 0 end;
      select count(*)::integer into v_mastered
      from jsonb_array_elements(
        case when jsonb_typeof(p_profile_data->'userSkills') = 'array'
          then p_profile_data->'userSkills' else '[]'::jsonb end
      ) as skills(skill)
      where upper(coalesce(skill->>'status', '')) = 'MASTERED';
    end if;
    return least(100, 25 + least(35, v_records * 5) + least(40, v_mastered * 10));
  else
    v_pillar := case v_domain
      when 'RESILIENCE' then 'MENTAL'
      when 'INDEPENDENCE' then 'WEALTH'
      when 'CHARACTER' then 'SPIRITUAL'
      else v_domain
    end;
    if v_user is not null then
      select count(*)::integer into v_records
      from public.user_quest_objectives
      where user_id = v_user
        and pillar = v_pillar
        and status = 'COMPLETED'
        and completed_at >= now() - interval '28 days';
    end if;
    v_records := greatest(v_records,
      case when jsonb_typeof(p_profile_data #> array['capabilityEvidence', v_domain]) = 'array'
        then jsonb_array_length(p_profile_data #> array['capabilityEvidence', v_domain]) else 0 end
    );
    return least(100, 20 + least(60, v_records * 8));
  end if;
end;
$function$;

create or replace function system_private.player_capability_band(
  p_profile_data jsonb,
  p_domain text
)
returns text
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_domain text := upper(coalesce(p_domain, ''));
  v_band text;
  v_experience text;
  v_recovery text;
  v_score integer;
begin
  v_band := upper(coalesce(
    nullif(p_profile_data #>> array['capabilityProfiles', v_domain, 'band'], ''),
    nullif(p_profile_data #>> array['capabilities', v_domain, 'band'], '')
  ));

  if coalesce(v_band, '') not in ('BEGINNER','NOVICE','INTERMEDIATE','ADVANCED','EXPERT') then
    if v_domain = 'PHYSICAL' then
      v_experience := upper(coalesce(p_profile_data #>> '{foundationScan,experience}', 'NEW'));
      v_band := case v_experience
        when 'NEW' then 'BEGINNER'
        when 'RETURNING' then 'NOVICE'
        when 'REGULAR' then 'INTERMEDIATE'
        when 'EXPERIENCED' then 'ADVANCED'
        else 'BEGINNER'
      end;
    else
      v_score := system_private.player_capability_readiness(p_profile_data, v_domain);
      v_band := case
        when v_score >= 85 then 'EXPERT'
        when v_score >= 68 then 'ADVANCED'
        when v_score >= 48 then 'INTERMEDIATE'
        when v_score >= 32 then 'NOVICE'
        else 'BEGINNER'
      end;
    end if;
  end if;

  -- A current recovery check-in can lower today's physical prescription by
  -- one band; the persistent capability record itself is not downgraded.
  v_recovery := upper(coalesce(
    nullif(p_profile_data #>> array['capabilityProfiles', v_domain, 'recovery_status'], ''),
    nullif(p_profile_data->>'recoveryStatus', '')
  ));
  if v_domain = 'PHYSICAL' and v_recovery in ('LOW','POOR','NEEDS_REST') then
    v_band := case v_band
      when 'EXPERT' then 'ADVANCED'
      when 'ADVANCED' then 'INTERMEDIATE'
      when 'INTERMEDIATE' then 'NOVICE'
      when 'NOVICE' then 'BEGINNER'
      else 'BEGINNER'
    end;
  end if;

  return v_band;
end;
$function$;

create or replace function system_private.player_equipment(
  p_profile_data jsonb
)
returns text
language sql
immutable
set search_path = ''
as $function$
  select upper(coalesce(
    nullif(p_profile_data #>> '{capabilityProfiles,PHYSICAL,equipment}', ''),
    nullif(p_profile_data #>> '{foundationScan,equipment}', ''),
    'BODYWEIGHT'
  ));
$function$;

create or replace function system_private.capability_band_rank(p_band text)
returns integer
language sql
immutable
set search_path = ''
as $function$
  select case upper(coalesce(p_band, 'BEGINNER'))
    when 'BEGINNER' then 1
    when 'NOVICE' then 2
    when 'INTERMEDIATE' then 3
    when 'ADVANCED' then 4
    when 'EXPERT' then 5
    else 1
  end;
$function$;

revoke all on function system_private.player_capability_band(jsonb,text) from public, anon, authenticated;
revoke all on function system_private.player_capability_readiness(jsonb,text) from public, anon, authenticated;
revoke all on function system_private.player_equipment(jsonb) from public, anon, authenticated;
revoke all on function system_private.capability_band_rank(text) from public, anon, authenticated;

-- Tag the existing physical catalogue with domain-specific prerequisites.
-- min_level is intentionally set to 1 for these physical entries: capability
-- band, readiness and equipment now determine suitability, not E-S rank.
update public.quest_task_library
set min_level = 1,
    metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object(
      'capability_domain','PHYSICAL',
      'minimum_capability_band','BEGINNER',
      'maximum_capability_band','NOVICE',
      'minimum_readiness_score',0,
      'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM','OUTDOOR')
    ),
    updated_at = now()
where code in ('PHYSICAL_MOVE','PHYSICAL_BRISK_WALK','PHYSICAL_MOBILITY_FLOW');

update public.quest_task_library
set min_level = 1,
    metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object(
      'capability_domain','PHYSICAL',
      'minimum_capability_band','NOVICE',
      'maximum_capability_band','INTERMEDIATE',
      'minimum_readiness_score',32,
      'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM','OUTDOOR')
    ),
    updated_at = now()
where code = 'PHYSICAL_BODYWEIGHT_BASE';

update public.quest_task_library
set min_level = 1,
    metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object(
      'capability_domain','PHYSICAL',
      'minimum_capability_band','INTERMEDIATE',
      'maximum_capability_band','ADVANCED',
      'minimum_readiness_score',48,
      'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM')
    ),
    updated_at = now()
where code = 'PHYSICAL_STRENGTH';

update public.quest_task_library
set min_level = 1,
    metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object(
      'capability_domain','PHYSICAL',
      'minimum_capability_band','INTERMEDIATE',
      'maximum_capability_band','ADVANCED',
      'minimum_readiness_score',48,
      'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM','OUTDOOR')
    ),
    updated_at = now()
where code = 'PHYSICAL_ENDURANCE';

insert into public.quest_task_library
  (code,title,objective,pillar,difficulty,duration_minutes,min_level,xp_reward,proof_type,safety_notes,metadata)
values
(
  'PHYSICAL_STRENGTH_ADVANCED',
  'PROGRESSIVE STRENGTH SESSION',
  'Complete your established strength programme: 3–4 working sets of 6–10 controlled repetitions across 2–4 familiar movements, at a challenging but technically clean effort with about two good repetitions left in reserve. Record movements, sets, repetitions and load. Do not test a one-repetition maximum or train through pain.',
  'PHYSICAL','HARD',35,1,30,'METRIC',
  'Only use movements and equipment you already know how to perform safely. Stop if you experience pain, dizziness or unusual symptoms. Do not attempt maximal lifts.',
  jsonb_build_object('capability_domain','PHYSICAL','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM'),'progression_type','CONTROLLED_VOLUME')
),
(
  'PHYSICAL_CONDITIONING_ADVANCED',
  'CONTROLLED INTERVAL SESSION',
  'Complete a familiar conditioning session: 5–6 rounds of one minute of brisk work followed by two minutes of easy recovery, using a low-impact activity you already tolerate. Record rounds and perceived effort. Keep the hard intervals controlled; this is not an all-out test.',
  'PHYSICAL','HARD',25,1,30,'METRIC',
  'Use a familiar low-impact modality. Keep the effort controlled and stop if you feel pain, dizziness or unusual shortness of breath.',
  jsonb_build_object('capability_domain','PHYSICAL','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'equipment_required',jsonb_build_array('BODYWEIGHT','GYM','OUTDOOR'),'progression_type','CONTROLLED_INTERVALS')
),
(
  'PHYSICAL_EXPERT_PROGRAMME',
  'PROGRAMMED PERFORMANCE SESSION',
  'Follow the relevant session in your established training programme. Record the planned and completed work, including exercises, sets, repetitions, load or distance, and perceived effort. Stay within the programme; do not add unplanned volume or attempt maximal lifts.',
  'PHYSICAL','ELITE',40,1,35,'METRIC',
  'Requires an established training programme and appropriate equipment. Follow your existing recovery plan and do not train through pain or illness.',
  jsonb_build_object('capability_domain','PHYSICAL','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM','OUTDOOR'),'progression_type','PROGRAMMED_PERFORMANCE')
)
on conflict (code) do update set
  title = excluded.title,
  objective = excluded.objective,
  pillar = excluded.pillar,
  difficulty = excluded.difficulty,
  duration_minutes = excluded.duration_minutes,
  min_level = excluded.min_level,
  xp_reward = excluded.xp_reward,
  proof_type = excluded.proof_type,
  safety_notes = excluded.safety_notes,
  metadata = coalesce(public.quest_task_library.metadata, '{}'::jsonb) || excluded.metadata,
  updated_at = now();

-- Server-side enforcement mirrors the client selector. A modified client cannot
-- submit an advanced task unless the player's capability profile meets it.
create or replace function public.system_propose_quest_objectives(
  p_user_quest_id uuid,
  p_task_ids uuid[],
  p_reasons text[] default '{}'::text[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_parent public.user_quests;
  v_task public.quest_task_library;
  v_id uuid;
  v_count integer := 0;
  v_accepted_count integer := 0;
  v_completed_count integer := 0;
  v_result jsonb := '[]'::jsonb;
  v_profile_data jsonb := '{}'::jsonb;
  v_domain text;
  v_player_band text;
  v_minimum_band text;
  v_maximum_band text;
  v_player_readiness integer;
  v_minimum_readiness integer;
  v_equipment text;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if coalesce(array_length(p_task_ids,1),0) < 1 or array_length(p_task_ids,1) > 3 then
    raise exception 'OBJECTIVE_COUNT_MUST_BE_1_TO_3';
  end if;
  if (select count(distinct x) from unnest(p_task_ids) x) <> array_length(p_task_ids,1) then
    raise exception 'DUPLICATE_OBJECTIVE';
  end if;

  select * into v_parent from public.user_quests
  where id=p_user_quest_id and user_id=v_user for update;
  if not found then raise exception 'QUEST_NOT_FOUND'; end if;
  if v_parent.status not in ('ASSIGNED','ACCEPTED') then raise exception 'QUEST_NOT_OPEN'; end if;

  select coalesce(profile_data,'{}'::jsonb) into v_profile_data
  from public.profiles where id=v_user;

  select
    count(*) filter (where status='ACCEPTED'),
    count(*) filter (where status='COMPLETED')
  into v_accepted_count,v_completed_count
  from public.user_quest_objectives
  where user_quest_id=p_user_quest_id and user_id=v_user;

  if v_completed_count > 0 or v_accepted_count >= 3 then
    raise exception 'OBJECTIVES_ALREADY_STARTED';
  end if;
  if array_length(p_task_ids,1) <> 3-v_accepted_count then
    raise exception 'OBJECTIVE_COUNT_MUST_FILL_OPEN_SLOTS';
  end if;
  if exists (
    select 1 from public.user_quest_objectives
    where user_quest_id=p_user_quest_id and user_id=v_user and task_id=any(p_task_ids)
  ) then raise exception 'TASK_ALREADY_USED_FOR_PARENT'; end if;

  delete from public.user_quest_objectives
  where user_quest_id=p_user_quest_id and user_id=v_user and status='PROPOSED';

  foreach v_id in array p_task_ids loop
    select * into v_task from public.quest_task_library
    where id=v_id and active=true and min_level <= (
      select level from public.profiles where id=v_user
    );
    if not found then raise exception 'TASK_NOT_AVAILABLE'; end if;

    v_domain := upper(coalesce(v_task.metadata->>'capability_domain', v_task.pillar, 'DISCIPLINE'));
    v_domain := case v_domain
      when 'INTELLECT' then 'LEARNING'
      when 'MENTAL' then 'RESILIENCE'
      when 'WEALTH' then 'INDEPENDENCE'
      when 'SPIRITUAL' then 'CHARACTER'
      else v_domain
    end;
    v_player_band := system_private.player_capability_band(v_profile_data, v_domain);
    v_minimum_band := upper(coalesce(v_task.metadata->>'minimum_capability_band','BEGINNER'));
    v_maximum_band := upper(coalesce(v_task.metadata->>'maximum_capability_band','EXPERT'));
    if system_private.capability_band_rank(v_player_band) < system_private.capability_band_rank(v_minimum_band)
       or system_private.capability_band_rank(v_player_band) > system_private.capability_band_rank(v_maximum_band) then
      raise exception 'TASK_CAPABILITY_REQUIREMENT_NOT_MET';
    end if;

    v_player_readiness := system_private.player_capability_readiness(v_profile_data, v_domain);
    v_minimum_readiness := greatest(0, least(100, coalesce(nullif(v_task.metadata->>'minimum_readiness_score','')::integer,0)));
    if v_player_readiness < v_minimum_readiness then
      raise exception 'TASK_READINESS_REQUIREMENT_NOT_MET';
    end if;

    v_equipment := system_private.player_equipment(v_profile_data);
    if jsonb_typeof(v_task.metadata->'equipment_required') = 'array'
       and jsonb_array_length(v_task.metadata->'equipment_required') > 0
       and not exists (
         select 1
         from jsonb_array_elements_text(v_task.metadata->'equipment_required') as required(value)
         where upper(required.value) = v_equipment
       ) then
      raise exception 'TASK_EQUIPMENT_NOT_AVAILABLE';
    end if;

    insert into public.user_quest_objectives(
      user_id,user_quest_id,task_id,title_snapshot,objective_snapshot,pillar,
      difficulty,duration_minutes,xp_reward,proof_type,status,recommendation_reason,metadata
    ) values (
      v_user,p_user_quest_id,v_task.id,v_task.title,v_task.objective,v_task.pillar,
      v_task.difficulty,v_task.duration_minutes,v_task.xp_reward,v_task.proof_type,
      'PROPOSED',coalesce(p_reasons[v_count+1],'Recommended for your current capability and development needs.'),
      jsonb_build_object(
        'capability_domain',v_domain,
        'capability_band_at_assignment',v_player_band,
        'readiness_score_at_assignment',v_player_readiness,
        'player_rank_at_assignment',(select level from public.profiles where id=v_user),
        'equipment_at_assignment',v_equipment
      )
    ) returning id into v_id;
    v_count := v_count + 1;
  end loop;

  select coalesce(jsonb_agg(to_jsonb(o) order by o.created_at,o.id),'[]'::jsonb)
  into v_result from public.user_quest_objectives o
  where o.user_quest_id=p_user_quest_id and o.user_id=v_user and o.status<>'REJECTED';

  return jsonb_build_object('status','PROPOSED','objectives',v_result);
end;
$function$;

revoke all on function public.system_propose_quest_objectives(uuid,uuid[],text[]) from public, anon;
grant execute on function public.system_propose_quest_objectives(uuid,uuid[],text[]) to authenticated;


-- Return the same server-derived capability context used by assignment so the
-- client can explain and rank recommendations without trusting browser data.
create or replace function public.system_capability_context_v1()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_profile_data jsonb := '{}'::jsonb;
  v_domain text;
  v_band text;
  v_recovery text;
  v_equipment text;
  v_score integer;
  v_result jsonb := '{}'::jsonb;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;

  select coalesce(profile_data, '{}'::jsonb) into v_profile_data
  from public.profiles where id = v_user;
  if not found then raise exception 'PROFILE_NOT_READY'; end if;

  foreach v_domain in array array['PHYSICAL','DISCIPLINE','LEARNING','RESILIENCE','SOCIAL','INDEPENDENCE','CHARACTER'] loop
    v_band := upper(coalesce(
      nullif(v_profile_data #>> array['capabilityProfiles', v_domain, 'band'], ''),
      nullif(v_profile_data #>> array['capabilities', v_domain, 'band'], '')
    ));
    if v_band not in ('BEGINNER','NOVICE','INTERMEDIATE','ADVANCED','EXPERT') then
      v_band := null;
    end if;

    v_score := system_private.player_capability_readiness(v_profile_data, v_domain);
    v_recovery := upper(coalesce(
      nullif(v_profile_data #>> array['capabilityProfiles', v_domain, 'recovery_status'], ''),
      nullif(v_profile_data->>'recoveryStatus', '')
    ));
    v_equipment := case when v_domain = 'PHYSICAL'
      then system_private.player_equipment(v_profile_data) else null end;

    v_result := v_result || jsonb_build_object(
      v_domain,
      jsonb_build_object(
        'band', v_band,
        'readiness_score', v_score,
        'recovery_status', v_recovery,
        'equipment', v_equipment,
        'source', case when v_domain = 'PHYSICAL' then 'FOUNDATION_SCAN' else 'SERVER_ACTIVITY' end,
        'confidence', case
          when v_domain = 'PHYSICAL' and nullif(v_profile_data #>> '{foundationScan,experience}', '') is not null then 'SELF_REPORTED'
          when v_score > 25 then 'INFERRED'
          else 'LOW'
        end
      )
    );
  end loop;

  return v_result;
end;
$function$;

revoke all on function public.system_capability_context_v1() from public, anon;
grant execute on function public.system_capability_context_v1() to authenticated;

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
  v_advanced_physical_records integer := 0;
  v_assigned integer := 0;
  v_completed integer := 0;
  v_pillar text;
begin
  -- Readiness is derived from server-owned activity and Foundation Scan data.

  if v_domain = 'PHYSICAL' then
    v_experience := upper(coalesce(p_profile_data #>> '{foundationScan,experience}', 'NEW'));
    v_activity := upper(coalesce(p_profile_data #>> '{foundationScan,activityLevel}', 'LOW'));
    if v_user is not null then
      select count(*)::integer into v_advanced_physical_records
      from public.user_quest_objectives
      where user_id = v_user
        and pillar = 'PHYSICAL'
        and status = 'COMPLETED'
        and completed_at >= now() - interval '90 days'
        and upper(coalesce(metadata->>'capability_band_at_assignment','')) in ('ADVANCED','EXPERT');
    end if;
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
      end) + least(17, v_advanced_physical_records * 3)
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
      v_completion := 25;
    end if;
    if v_user is not null then
      select coalesce(streak, 0)::numeric into v_streak
      from public.profiles where id = v_user;
    end if;
    v_streak := coalesce(v_streak, 0);
    v_score := greatest(0, least(100, v_completion * 0.9 + greatest(0, least(10, v_streak))));
    return round(v_score)::integer;
  elsif v_domain = 'LEARNING' then
    if v_user is not null then
      select count(*)::integer,
             count(*) filter (where status = 'MASTERED')::integer
      into v_records, v_mastered
      from public.user_skills
      where user_id = v_user;
    else
      v_records := 0;
      v_mastered := 0;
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
    return least(100, 20 + least(80, v_records * 10));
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
  v_activity text;
  v_recovery text;
  v_score integer;
  v_advanced_physical_records integer := 0;
begin
  -- Capability bands are inferred server-side; client-supplied overrides are ignored.
  v_band := null;

  if coalesce(v_band, '') not in ('BEGINNER','NOVICE','INTERMEDIATE','ADVANCED','EXPERT') then
    if v_domain = 'PHYSICAL' then
      v_experience := upper(coalesce(p_profile_data #>> '{foundationScan,experience}', 'NEW'));
      v_activity := upper(coalesce(p_profile_data #>> '{foundationScan,activityLevel}', 'LOW'));
      if auth.uid() is not null then
        select count(*)::integer into v_advanced_physical_records
        from public.user_quest_objectives
        where user_id = auth.uid()
          and pillar = 'PHYSICAL'
          and status = 'COMPLETED'
          and completed_at >= now() - interval '90 days'
          and upper(coalesce(metadata->>'capability_band_at_assignment','')) in ('ADVANCED','EXPERT');
      end if;
      v_band := case
        when v_experience = 'EXPERIENCED'
          and v_activity in ('ACTIVE','VERY_ACTIVE')
          and v_advanced_physical_records >= 6 then 'EXPERT'
        when v_experience = 'NEW' then 'BEGINNER'
        when v_experience = 'RETURNING' then 'NOVICE'
        when v_experience = 'REGULAR' then 'INTERMEDIATE'
        when v_experience = 'EXPERIENCED' then 'ADVANCED'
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
  metadata = coalesce(quest_task_library.metadata, '{}'::jsonb) || excluded.metadata,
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
    -- Return the persistent base band. The client applies today's recovery
    -- constraint once for recommendations; assignment applies it once server-side.
    v_band := system_private.player_capability_band(
      v_profile_data - 'recoveryStatus' #- array['capabilityProfiles', v_domain, 'recovery_status'],
      v_domain
    );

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


-- Extend capability metadata to every existing identity pillar. These task
-- gates replace player-rank gates: capability and evidence decide suitability.
update public.quest_task_library
set min_level = 1,
    metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object(
      'capability_domain', case pillar
        when 'INTELLECT' then 'LEARNING'
        when 'MENTAL' then 'RESILIENCE'
        when 'WEALTH' then 'INDEPENDENCE'
        when 'SPIRITUAL' then 'CHARACTER'
        else pillar
      end,
      'minimum_capability_band', case difficulty
        when 'EASY' then 'BEGINNER'
        when 'NORMAL' then 'NOVICE'
        when 'HARD' then 'ADVANCED'
        else 'EXPERT'
      end,
      'maximum_capability_band', case difficulty
        when 'EASY' then 'NOVICE'
        when 'NORMAL' then 'INTERMEDIATE'
        when 'HARD' then 'ADVANCED'
        else 'EXPERT'
      end,
      'minimum_readiness_score', case difficulty
        when 'EASY' then 0
        when 'NORMAL' then 32
        when 'HARD' then 68
        else 85
      end
    ),
    updated_at = now()
where pillar in ('DISCIPLINE','INTELLECT','MENTAL','SOCIAL','SPIRITUAL','WEALTH');

-- Normal work remains a useful supporting tier for advanced players, while
-- the recommendation ranker prefers the three HARD tasks once capability
-- reaches ADVANCED.
update public.quest_task_library
set metadata = metadata || jsonb_build_object('maximum_capability_band','ADVANCED'),
    updated_at = now()
where pillar in ('DISCIPLINE','INTELLECT','MENTAL','SOCIAL','SPIRITUAL','WEALTH')
  and difficulty = 'NORMAL';

-- Advanced and expert work is available at E-rank when domain capability,
-- readiness and evidence support it. Rank remains a separate progression path.
insert into public.quest_task_library
  (code,title,objective,pillar,difficulty,duration_minutes,min_level,xp_reward,proof_type,safety_notes,metadata)
values
(
  'DISCIPLINE_SYSTEM_AUDIT_ADVANCED',
  'AUDIT YOUR EXECUTION SYSTEM',
  'Review the last 14 days of commitments. Identify the three most repeated execution failures, find their triggers, redesign one daily process, and run that process for the next three days. Record the original pattern, the change and the observed result.',
  'DISCIPLINE','HARD',35,1,30,'METRIC',
  'Use a realistic workload. Do not add commitments that compromise sleep, safety or existing responsibilities.',
  jsonb_build_object('capability_domain','DISCIPLINE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','PROCESS_IMPROVEMENT')
),
(
  'DISCIPLINE_EXECUTION_SYSTEM_EXPERT',
  'BUILD A REPEATABLE EXECUTION SYSTEM',
  'Design a weekly execution system for one meaningful responsibility. Define the outcome, milestones, daily start trigger, review point and fallback for disruptions. Run the first review and record what the evidence says should change.',
  'DISCIPLINE','ELITE',45,1,35,'METRIC',
  'Keep the system small enough to sustain alongside existing responsibilities.',
  jsonb_build_object('capability_domain','DISCIPLINE','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'progression_type','SYSTEM_DESIGN')
),
(
  'INTELLECT_APPLIED_SYNTHESIS_ADVANCED',
  'SYNTHESIZE AND APPLY THREE IDEAS',
  'Study three credible sources on one useful question. Compare their claims, identify what agrees and conflicts, write a concise synthesis, and apply one conclusion to a real task or decision. Record the sources and the outcome.',
  'INTELLECT','HARD',40,1,30,'METRIC',
  'Distinguish evidence from opinion and record source links or titles.',
  jsonb_build_object('capability_domain','LEARNING','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','APPLIED_SYNTHESIS')
),
(
  'INTELLECT_RESEARCH_PROJECT_EXPERT',
  'COMPLETE A SMALL RESEARCH PROJECT',
  'Define one answerable question, compare at least four credible sources, test one important claim where practical, and produce a short evidence-based brief with conclusions, limitations and one real-world application. Record the finished brief.',
  'INTELLECT','ELITE',60,1,35,'METRIC',
  'Do not present unverified claims as facts. Clearly label uncertainty and source limitations.',
  jsonb_build_object('capability_domain','LEARNING','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'progression_type','RESEARCH_SYNTHESIS')
),
(
  'MENTAL_RESILIENCE_PROTOCOL_ADVANCED',
  'PRACTISE A RESILIENCE RESPONSE',
  'Choose one manageable, non-dangerous challenge you have been postponing. Define the next useful action, a calm response to the most likely obstacle, and a recovery step afterward. Complete the action and record what happened.',
  'MENTAL','HARD',30,1,30,'METRIC',
  'Choose a safe, proportionate challenge. Do not use this task to confront unsafe people or situations.',
  jsonb_build_object('capability_domain','RESILIENCE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','RESILIENCE_PRACTICE')
),
(
  'MENTAL_ADAPTIVE_RESPONSE_EXPERT',
  'DESIGN AND TEST AN ADAPTIVE RESPONSE',
  'Review a recurring but manageable setback. Map the trigger, your usual response, the consequence and a better response. Test the revised response in a safe real situation, then record the result and the next adjustment.',
  'MENTAL','ELITE',45,1,35,'METRIC',
  'This is a practical reflection exercise, not mental-health treatment. Seek qualified support for persistent distress or unsafe situations.',
  jsonb_build_object('capability_domain','RESILIENCE','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'progression_type','ADAPTIVE_RESPONSE')
),
(
  'SOCIAL_DIFFICULT_CONVERSATION_ADVANCED',
  'PREPARE AND HOLD A CLEAR CONVERSATION',
  'Prepare one respectful conversation that requires clarity or a boundary. Write the outcome you want, the facts you need to communicate, the perspective of the other person and one question you will ask. Have the conversation if it is safe and appropriate, then record what you learned.',
  'SOCIAL','HARD',35,1,30,'METRIC',
  'Do not initiate a conversation that could place you or another person at risk. Choose a safer channel or seek support when needed.',
  jsonb_build_object('capability_domain','SOCIAL','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','COMMUNICATION_MASTERY')
),
(
  'SOCIAL_FACILITATION_EXPERT',
  'FACILITATE A SHARED DECISION',
  'Help a small group reach a clear decision on a real, appropriate topic. Invite each perspective, summarize areas of agreement and disagreement, clarify the decision criteria, and record the agreed next action and owner.',
  'SOCIAL','ELITE',45,1,35,'METRIC',
  'Respect consent and authority. Do not present yourself as the decision-maker when that responsibility belongs to someone else.',
  jsonb_build_object('capability_domain','SOCIAL','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'progression_type','GROUP_FACILITATION')
),
(
  'WEALTH_OFFER_VALIDATION_ADVANCED',
  'TEST A REAL-WORLD OFFER',
  'Choose one product or service offer you can legitimately provide. State the customer problem, the promised outcome, the price or terms, and one clear way to collect feedback. Show the offer to a relevant person and record their response and the next improvement.',
  'WEALTH','HARD',40,1,30,'METRIC',
  'Be honest about what you can deliver. Do not promise financial returns or spend money you cannot afford to lose.',
  jsonb_build_object('capability_domain','INDEPENDENCE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','OFFER_VALIDATION')
),
(
  'WEALTH_REVENUE_SYSTEM_EXPERT',
  'BUILD A MEASURABLE VALUE SYSTEM',
  'Map one legitimate value-creation process from customer need to delivery and feedback. Define the inputs, steps, cost, outcome and one quality measure. Run a small test and record actual results, constraints and the next experiment.',
  'WEALTH','ELITE',60,1,35,'METRIC',
  'Use only affordable, reversible tests. This task does not recommend investments, borrowing or speculative financial activity.',
  jsonb_build_object('capability_domain','INDEPENDENCE','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'progression_type','VALUE_SYSTEM')
),
(
  'SPIRITUAL_VALUES_IN_ACTION_ADVANCED',
  'PUT A CORE VALUE INTO ACTION',
  'Choose one value that matters to you. Define a specific action that expresses it, complete the action in a way that respects other people, and reflect on the difference between your intention and what you actually did.',
  'SPIRITUAL','HARD',30,1,30,'NOTE',
  'The task is personal and non-prescriptive. Choose values and actions freely; no belief or affiliation is required.',
  jsonb_build_object('capability_domain','CHARACTER','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','VALUES_IN_ACTION')
),
(
  'SPIRITUAL_SERVICE_PROJECT_EXPERT',
  'COMPLETE A PRACTICAL SERVICE PROJECT',
  'Identify a genuine need in a community or shared environment. Agree on a useful contribution, plan the smallest safe action, complete it with appropriate permission, and record the outcome and what you would improve.',
  'SPIRITUAL','ELITE',60,1,35,'METRIC',
  'Respect consent, privacy, safety and local rules. Do not publish personal details belonging to another person without permission.',
  jsonb_build_object('capability_domain','CHARACTER','minimum_capability_band','EXPERT','maximum_capability_band','EXPERT','minimum_readiness_score',85,'progression_type','SERVICE_PROJECT')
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


-- Keep at least three suitable tasks available at every capability tier so a
-- daily quest can always fill its three objective slots without falling back
-- to beginner work for an advanced player.
insert into public.quest_task_library
  (code,title,objective,pillar,difficulty,duration_minutes,min_level,xp_reward,proof_type,safety_notes,metadata)
values
(
  'DISCIPLINE_TWO_MINUTE_START_BEGINNER',
  'START WITH TWO MINUTES',
  'Choose one useful task you have been avoiding. Define the smallest meaningful first action and work on it for two focused minutes. Record what you started and the next step.',
  'DISCIPLINE','EASY',5,1,10,'NOTE',null,
  jsonb_build_object('capability_domain','DISCIPLINE','minimum_capability_band','BEGINNER','maximum_capability_band','NOVICE','minimum_readiness_score',0,'progression_type','STARTER_ACTION')
),
(
  'INTELLECT_ONE_CONCEPT_BEGINNER',
  'LEARN ONE SMALL CONCEPT',
  'Choose one unfamiliar but useful concept. Read a short explanation, write the idea in your own words and give one example of where it applies.',
  'INTELLECT','EASY',10,1,10,'NOTE',null,
  jsonb_build_object('capability_domain','LEARNING','minimum_capability_band','BEGINNER','maximum_capability_band','NOVICE','minimum_readiness_score',0,'progression_type','FOUNDATION_LEARNING')
),
(
  'INTELLECT_ACTIVE_RECALL_BEGINNER',
  'RECALL THREE KEY POINTS',
  'Read or watch one short learning resource. Close it and write three important points from memory, then reopen it and correct anything you missed.',
  'INTELLECT','EASY',10,1,10,'NOTE',null,
  jsonb_build_object('capability_domain','LEARNING','minimum_capability_band','BEGINNER','maximum_capability_band','NOVICE','minimum_readiness_score',0,'progression_type','ACTIVE_RECALL')
),
(
  'SOCIAL_THOUGHTFUL_CHECK_IN_BEGINNER',
  'MAKE A THOUGHTFUL CONNECTION',
  'Reach out to one person with a genuine check-in or specific appreciation. Give them room to respond and record what you did, without sharing private details.',
  'SOCIAL','EASY',5,1,10,'NOTE',
  'Respect their time, privacy and boundaries.',
  jsonb_build_object('capability_domain','SOCIAL','minimum_capability_band','BEGINNER','maximum_capability_band','NOVICE','minimum_readiness_score',0,'progression_type','CONNECTION')
),
(
  'WEALTH_TRACK_ONE_TRANSACTION_BEGINNER',
  'RECORD ONE MONEY MOVEMENT',
  'Record one real income or expense item, assign it a clear category and write one sentence about what it tells you. Do not make a purchase or investment for this task.',
  'WEALTH','EASY',5,1,10,'METRIC',null,
  jsonb_build_object('capability_domain','INDEPENDENCE','minimum_capability_band','BEGINNER','maximum_capability_band','NOVICE','minimum_readiness_score',0,'progression_type','BASIC_AWARENESS')
),
(
  'MENTAL_FOCUS_BLOCK_NORMAL',
  'COMPLETE A FOCUSED WORK BLOCK',
  'Choose one useful task, remove one predictable distraction and work on it for 15 minutes. Record the planned outcome, what you completed and what interrupted your focus.',
  'MENTAL','NORMAL',20,1,18,'METRIC',null,
  jsonb_build_object('capability_domain','RESILIENCE','minimum_capability_band','NOVICE','maximum_capability_band','ADVANCED','minimum_readiness_score',32,'progression_type','FOCUS_PRACTICE')
),
(
  'DISCIPLINE_PRIORITY_REDESIGN_ADVANCED',
  'REDESIGN YOUR PRIORITIES',
  'List the five most important commitments in your current week. Compare importance, urgency and available time, remove or renegotiate one low-value commitment where appropriate, then schedule the highest-value action.',
  'DISCIPLINE','HARD',35,1,30,'METRIC',
  'Do not abandon essential responsibilities. Communicate changes to people affected.',
  jsonb_build_object('capability_domain','DISCIPLINE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','PRIORITY_DESIGN')
),
(
  'DISCIPLINE_DISRUPTION_PLAN_ADVANCED',
  'BUILD A DISRUPTION PLAN',
  'Choose one important routine that is often interrupted. Identify its most likely disruption, define a smaller fallback version and decide exactly when to resume the full routine. Test the fallback once and record the result.',
  'DISCIPLINE','HARD',30,1,30,'METRIC',null,
  jsonb_build_object('capability_domain','DISCIPLINE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','CONTINGENCY_DESIGN')
),
(
  'INTELLECT_CONCEPT_COMPARISON_ADVANCED',
  'COMPARE TWO MODELS',
  'Choose two credible explanations or models for the same problem. Compare their assumptions, strengths and limitations, then decide which is more useful for one real application and explain why.',
  'INTELLECT','HARD',35,1,30,'METRIC',
  'Use credible sources and distinguish evidence from personal preference.',
  jsonb_build_object('capability_domain','LEARNING','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','CRITICAL_COMPARISON')
),
(
  'INTELLECT_TEACH_BACK_ADVANCED',
  'TEACH BACK WHAT YOU LEARNED',
  'Explain one useful concept to another person or create a short teaching note. Use an original example, invite one question and correct any gap exposed by the explanation.',
  'INTELLECT','HARD',30,1,30,'METRIC',null,
  jsonb_build_object('capability_domain','LEARNING','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','TEACH_BACK')
),
(
  'MENTAL_ADAPTIVE_PLANNING_ADVANCED',
  'PLAN FOR THE OBSTACLE',
  'Choose one safe, meaningful task. Identify the most likely obstacle, write an if-then response and a realistic fallback, then complete the task or run the fallback. Record which plan worked.',
  'MENTAL','HARD',30,1,30,'METRIC',
  'Choose a proportionate challenge and avoid unsafe or extreme situations.',
  jsonb_build_object('capability_domain','RESILIENCE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','ADAPTIVE_PLANNING')
),
(
  'MENTAL_ATTENTION_CONTROL_ADVANCED',
  'DESIGN YOUR ATTENTION ENVIRONMENT',
  'Identify the three most common distractions during one important activity. Change the environment to reduce them, complete a 30-minute focused block and record the difference.',
  'MENTAL','HARD',35,1,30,'METRIC',null,
  jsonb_build_object('capability_domain','RESILIENCE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','ATTENTION_CONTROL')
),
(
  'SOCIAL_ACTIVE_LISTENING_ADVANCED',
  'PRACTISE STRUCTURED LISTENING',
  'Have a respectful conversation in which you ask open questions, summarize the point they made before responding and check that you understood correctly. Record what changed in your understanding.',
  'SOCIAL','HARD',30,1,30,'NOTE',
  'Respect consent and do not pressure anyone to discuss a private subject.',
  jsonb_build_object('capability_domain','SOCIAL','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','ACTIVE_LISTENING')
),
(
  'SOCIAL_COLLABORATION_PLAN_ADVANCED',
  'ALIGN A SHARED ACTION',
  'Work with another person on a small shared outcome. Agree on the result, the responsibility of each participant, a check-in point and how you will handle a change. Record the agreed plan and outcome.',
  'SOCIAL','HARD',35,1,30,'METRIC',
  'Make responsibilities voluntary, clear and appropriate to the role of each participant.',
  jsonb_build_object('capability_domain','SOCIAL','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','COLLABORATION')
),
(
  'WEALTH_COST_STRUCTURE_ADVANCED',
  'AUDIT A REAL COST STRUCTURE',
  'Choose one small product, service or personal project. List its direct costs, time inputs and delivery steps, then identify one realistic improvement that protects quality. Record the numbers and the proposed test.',
  'WEALTH','HARD',35,1,30,'METRIC',
  'Use actual figures where available. Do not borrow or spend money to complete this task.',
  jsonb_build_object('capability_domain','INDEPENDENCE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','COST_ANALYSIS')
),
(
  'WEALTH_CUSTOMER_FEEDBACK_ADVANCED',
  'TURN FEEDBACK INTO AN IMPROVEMENT',
  'Collect specific feedback from one relevant customer or user of a product or service you provide. Separate the observation from your assumption, choose one improvement and define how you will measure its effect.',
  'WEALTH','HARD',35,1,30,'METRIC',
  'Ask permission before collecting or recording feedback. Do not disclose private customer information.',
  jsonb_build_object('capability_domain','INDEPENDENCE','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','CUSTOMER_FEEDBACK')
),
(
  'SPIRITUAL_SERVICE_REVIEW_ADVANCED',
  'REVIEW THE IMPACT OF SERVICE',
  'Complete one practical act of service with appropriate permission. Ask what was useful, reflect on the actual impact and identify one improvement for the next time.',
  'SPIRITUAL','HARD',30,1,30,'NOTE',
  'Respect consent, privacy and the needs of the people involved.',
  jsonb_build_object('capability_domain','CHARACTER','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','SERVICE_REVIEW')
),
(
  'SPIRITUAL_INTEGRITY_CHECK_ADVANCED',
  'CHECK ALIGNMENT BETWEEN WORDS AND ACTIONS',
  'Choose one commitment or value that matters to you. Compare what you said you would do with what you actually did, acknowledge any gap without excuses and make one concrete correction.',
  'SPIRITUAL','HARD',30,1,30,'NOTE',null,
  jsonb_build_object('capability_domain','CHARACTER','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'progression_type','INTEGRITY_REVIEW')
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
  metadata = coalesce(quest_task_library.metadata, '{}'::jsonb) || excluded.metadata,
  updated_at = now();


insert into public.quest_task_library
  (code,title,objective,pillar,difficulty,duration_minutes,min_level,xp_reward,proof_type,safety_notes,metadata)
values
(
  'PHYSICAL_MOVEMENT_CONTROL_ADVANCED',
  'MOVEMENT CONTROL SESSION',
  'Select three familiar movements from your established programme. Include a unilateral movement only if you already perform it safely. Complete 3 controlled sets of 6–8 repetitions at a moderate load, record the work and note one technique improvement. Do not test maximum strength.',
  'PHYSICAL','HARD',30,1,30,'METRIC',
  'Use only familiar movements and loads. Stop if you experience pain, dizziness or unusual symptoms; do not train to failure.',
  jsonb_build_object('capability_domain','PHYSICAL','minimum_capability_band','ADVANCED','maximum_capability_band','EXPERT','minimum_readiness_score',68,'equipment_required',jsonb_build_array('BODYWEIGHT','HOME','GYM'),'progression_type','MOVEMENT_CONTROL')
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
  metadata = coalesce(quest_task_library.metadata, '{}'::jsonb) || excluded.metadata,
  updated_at = now();


-- Capability evidence is authoritative server data. Authenticated profile
-- initialization must not let a client inject bands, readiness or fake logs.
create or replace function public.system_guard_profile_capability_data()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if coalesce(auth.jwt()->>'role', '') <> 'service_role' then
    new.profile_data := coalesce(new.profile_data, '{}'::jsonb)
      - array[
        'capabilityProfiles',
        'capabilities',
        'capabilityEvidence',
        'recentCompletionRate',
        'completionRate',
        'masteryLogs',
        'userSkills'
      ]::text[];
  end if;
  return new;
end;
$function$;

revoke all on function public.system_guard_profile_capability_data() from public, anon;
grant execute on function public.system_guard_profile_capability_data() to authenticated, service_role;

drop trigger if exists profiles_guard_server_capability_data on public.profiles;
create trigger profiles_guard_server_capability_data
  before insert or update of profile_data on public.profiles
  for each row execute function public.system_guard_profile_capability_data();

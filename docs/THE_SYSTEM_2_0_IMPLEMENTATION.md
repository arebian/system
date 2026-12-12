# THE SYSTEM 2.0 — Implementation Notes

## Approved direction

- Mentor Protocol: firm, direct, constructive and never humiliating.
- Growth measurement: weekly self-assessment plus practical evidence.
- Difficulty: fully adaptive.
- Product journey: REBUILD → DEVELOP → MASTER.
- Preserve the existing THE SYSTEM identity, five classes, XP, cement, ranks, identity cooldown, pillars and exactly three daily parent quests.

## Capability-based difficulty

Player rank and domain capability are separate concepts.

A player's E–S rank represents overall in-app progression. It must not be used as a shortcut for exercise readiness or skill competence.

Physical capability is initially calibrated from the existing Foundation Scan experience and activity answers:

| Foundation Scan experience | Initial physical capability |
|---|---|
| NEW | BEGINNER |
| RETURNING | NOVICE |
| REGULAR | INTERMEDIATE |
| EXPERIENCED | ADVANCED |

Physical EXPERT is earned only after an experienced, active player completes at least six advanced physical objectives in the previous 90 days. This evidence is recorded by the server at assignment and completion; it is not a client-editable override. EXPERT is never granted by player rank.

Each task can define:
- capability domain;
- minimum and maximum capability band;
- minimum readiness score;
- required equipment;
- safety notes and progression type.

The client filters and ranks recommendations using these requirements. The server repeats the checks before accepting task IDs, so changing the browser request cannot bypass capability gates.

Physical task catalogue tiers:
- BEGINNER: comfortable movement, mobility and walking.
- NOVICE: introductory bodyweight foundation.
- INTERMEDIATE: familiar strength and endurance sessions.
- ADVANCED: controlled progressive strength and interval sessions.
- EXPERT: programmed performance work for an established training plan.

All physical tiers remain available at player level 1 when the capability profile meets the requirement. This deliberately allows an experienced E-rank player to receive advanced work.

Recovery is a separate, current check-in. It must never be inferred from the game's RECOVERY attribute. A low/poor/needs-rest check-in lowers today's effective physical prescription by one capability band without deleting the player's long-term capability.

## First implementation slice

- Added pure capability-calibration and task-compatibility helpers.
- Updated objective recommendations to use domain capability, equipment and readiness rather than rank-based difficulty alone.
- Loaded task metadata into the client.
- Preserved capability and recovery data through profile normalization.
- Added assignment-time capability snapshots and visible recommendation reasoning.
- Added a migration that tags existing physical tasks, adds advanced/expert catalogue entries and enforces capability gates server-side.
- Added unit tests for equal-rank beginner/experienced players, equipment, readiness and recovery.

## Release safety

The migration is staged in source control only. It must not be applied to the live Supabase project until the branch has passed tests and the release is approved.

No existing user XP, cement, level, class, identity, quest history or pillar progress is reset or rewritten.


## Proof of Growth and Mentor Protocol

The Growth Report is a new destination within the existing catalogue navigation.

Each week:
- The server returns aggregate counts from existing quest, objective, learning, skill, performance and journey records.
- The player submits a short reflection: accomplishments, avoided work, obstacles, improvement and next focus.
- The firm mentor reviews the reflection alongside the server snapshot.
- The review stores the reflection, evidence snapshot and bounded mentor feedback as a historical record.
- Previous reviews remain available for comparison.

Mentor feedback includes:
- A concise assessment.
- Evidence-supported strengths.
- Gaps to address.
- Up to three practical next-week priorities.
- A REDUCE / MAINTAIN / INCREASE difficulty recommendation for each priority.
- Explicit caveats when recorded evidence is incomplete.

The mentor cannot award XP, levels, ranks, attributes, cement or achievements. One review is stored per player/week. AI feedback is advisory; official progression remains server-authoritative.

The review table is owner-readable under RLS. Writes are performed by the authenticated Edge Function using its service role after verifying the requesting user. The live database migration remains staged and is not applied by this branch.


## Expanded capability adaptation

Capability is now calibrated per domain using the same server-derived context that is returned to the client for recommendation explanations.

- PHYSICAL: Foundation Scan experience, activity level, equipment and current recovery check-in.
- DISCIPLINE: recent server-recorded parent-quest completion and current streak.
- LEARNING: server-recorded skill progression and mastery.
- RESILIENCE, SOCIAL, INDEPENDENCE and CHARACTER: approved objective evidence in the corresponding identity pillar.
- Client-supplied capability bands, readiness scores and evidence arrays are stripped from profile writes. Current bands are derived from server-owned activity and Foundation Scan data; any future manual calibration must be server-side and evidence-validated.
- Recovery constraints affect today's physical assignment only. They do not lower long-term capability or journey phase eligibility.
- Client recommendations and server acceptance use the same readiness scores, domain mapping and band thresholds.

Every existing task in the seven-pillar catalogue now carries a capability domain, minimum/maximum capability band and readiness requirement. Player level is not used as a substitute for domain capability. Advanced and expert catalogue work is available at level 1 when the player's evidence supports it. Each of the seven pillars has at least three compatible tasks at every capability band, so a three-objective daily mission does not have to fall back to beginner work for an advanced player.

Additional advanced/expert tasks cover discipline systems, applied learning, resilience practice, communication, value creation and service. They remain gated by capability, readiness and the existing proof-review path.

## Rebuild → Develop → Master

Journey phase is independent of E–S rank, XP, class, cement and achievements. A phase changes only after the player reviews the evidence and explicitly chooses to advance. The server rechecks all requirements at the moment of transition.

**REBUILD → DEVELOP** requires, in the last 28 days:
- At least 21 days in REBUILD.
- 24 approved objectives and 8 completed parent quests.
- At least 60% parent-quest completion.
- 2 weekly Proof of Growth reviews.
- Approved evidence in at least 2 pillars.

**DEVELOP → MASTER** requires, in the last 90 days:
- At least 60 days in DEVELOP.
- 90 approved objectives and 30 completed parent quests.
- At least 75% parent-quest completion.
- 6 weekly Proof of Growth reviews.
- Approved evidence in all 3 active daily pillars.
- At least 2 capability domains at INTERMEDIATE or above.

The phase service uses the player's configured timezone, records every transition and does not award progression currency or change the player's rank. Temporary recovery status does not block long-term phase eligibility.

## Verification

- Unit tests cover capability calibration, task filtering and Growth Mentor response validation.
- The production build is required on every branch update.
- The Supabase integration workflow starts a fresh local stack, applies the full migration history, starts the local Edge Functions and runs authenticated integration tests.
- Integration coverage compares two level-1 players with different Foundation Scan capability, checks server/client capability context, verifies Growth Report access and rejects premature phase advancement.
- Production migrations and Edge Function deployment remain a separate, explicitly approved release step.


## Local development

The Vite development server is locked to port **5175** with strict-port behavior. Supabase local Auth redirects use the same port.

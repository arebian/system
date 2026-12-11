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

A future capability profile can override this baseline using domain-specific practical assessments. EXPERT requires an explicit capability record; it is not granted by player rank.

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

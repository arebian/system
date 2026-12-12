import test from "node:test";
import assert from "node:assert/strict";
import { importStandaloneModule } from "./module-loader.mjs";

const core = await importStandaloneModule("../src/systemCapabilityCore.js");
const objectives = await importStandaloneModule("../src/systemQuestObjectivesCore.js");
const NOW = Date.parse("2026-12-11T12:00:00.000Z");

test("E-rank beginners and experienced players receive different physical capability bands", () => {
  const beginner = {
    level: 1,
    foundationScan: { experience: "NEW", activityLevel: "LOW", equipment: "BODYWEIGHT" },
  };
  const experienced = {
    level: 1,
    foundationScan: { experience: "EXPERIENCED", activityLevel: "VERY_ACTIVE", equipment: "GYM" },
  };

  assert.equal(core.deriveCapabilityProfile(beginner, "PHYSICAL", NOW).band, "BEGINNER");
  assert.equal(core.deriveCapabilityProfile(experienced, "PHYSICAL", NOW).band, "ADVANCED");
});

test("Physical recommendations are filtered and ranked by capability, not player level", () => {
  const tasks = [
    {
      id: "beginner", code: "MOVE_FOUNDATION", title: "FOUNDATION MOVEMENT",
      pillar: "PHYSICAL", difficulty: "EASY", min_level: 1, proof_type: "HONOR",
      metadata: { capability_domain: "PHYSICAL", minimum_capability_band: "BEGINNER", maximum_capability_band: "NOVICE" },
    },
    {
      id: "advanced", code: "PROGRESSIVE_STRENGTH", title: "PROGRESSIVE STRENGTH",
      pillar: "PHYSICAL", difficulty: "HARD", min_level: 1, proof_type: "METRIC",
      metadata: { capability_domain: "PHYSICAL", minimum_capability_band: "ADVANCED", maximum_capability_band: "EXPERT", minimum_readiness_score: 68, equipment_required: ["GYM"] },
    },
  ];
  const identity = { primary: "DISCIPLINE", secondary: [] };
  const beginner = { level: 1, foundationScan: { experience: "NEW", activityLevel: "LOW", equipment: "BODYWEIGHT" } };
  const experienced = { level: 1, foundationScan: { experience: "EXPERIENCED", activityLevel: "VERY_ACTIVE", equipment: "GYM" } };

  const beginnerPicks = objectives.recommendQuestObjectives(tasks, identity, beginner, 3, "PHYSICAL", NOW);
  const experiencedPicks = objectives.recommendQuestObjectives(tasks, identity, experienced, 3, "PHYSICAL", NOW);

  assert.deepEqual(beginnerPicks.map(task => task.id), ["beginner"]);
  assert.deepEqual(experiencedPicks.map(task => task.id), ["advanced"]);
  assert.match(experiencedPicks[0].recommendationReason, /advanced physical capability/i);
});

test("Physical recovery constrains today's effective capability band", () => {
  const profile = {
    foundationScan: { experience: "EXPERIENCED", activityLevel: "ACTIVE", equipment: "GYM" },
    workoutLog: [{ date: new Date(NOW - 2 * 3600000).toISOString() }],
    recoveryStatus: "POOR",
  };
  const result = core.deriveCapabilityProfile(profile, "PHYSICAL", NOW);
  assert.equal(result.baseBand, "ADVANCED");
  assert.equal(result.band, "INTERMEDIATE");
  assert.equal(result.recoveryConstrained, true);
});

test("Equipment and readiness requirements prevent unsuitable task recommendations", () => {
  const task = {
    pillar: "PHYSICAL",
    metadata: {
      capability_domain: "PHYSICAL",
      minimum_capability_band: "ADVANCED",
      minimum_readiness_score: 70,
      equipment_required: ["GYM"],
    },
  };
  const experiencedBodyweight = {
    foundationScan: { experience: "EXPERIENCED", activityLevel: "ACTIVE", equipment: "BODYWEIGHT" },
  };
  const experiencedGym = {
    foundationScan: { experience: "EXPERIENCED", activityLevel: "ACTIVE", equipment: "GYM" },
  };

  assert.equal(core.isTaskCompatibleWithCapability(task, experiencedBodyweight, NOW), false);
  assert.equal(core.isTaskCompatibleWithCapability(task, experiencedGym, NOW), true);
});


test("server-derived evidence calibrates every non-physical domain independently of player rank", () => {
  const profile = {
    level: 1,
    capabilityProfiles: {
      DISCIPLINE: { readiness_score: 74, source: "SERVER_ACTIVITY", confidence: "INFERRED" },
      LEARNING: { readiness_score: 52, source: "SERVER_ACTIVITY", confidence: "INFERRED" },
      RESILIENCE: { readiness_score: 34, source: "SERVER_ACTIVITY", confidence: "INFERRED" },
      SOCIAL: { readiness_score: 90, source: "SERVER_ACTIVITY", confidence: "INFERRED" },
      INDEPENDENCE: { readiness_score: 68, source: "SERVER_ACTIVITY", confidence: "INFERRED" },
      CHARACTER: { readiness_score: 20, source: "SERVER_ACTIVITY", confidence: "LOW" },
    },
  };

  assert.equal(core.deriveCapabilityProfile(profile, "DISCIPLINE", NOW).band, "ADVANCED");
  assert.equal(core.deriveCapabilityProfile(profile, "LEARNING", NOW).band, "INTERMEDIATE");
  assert.equal(core.deriveCapabilityProfile(profile, "RESILIENCE", NOW).band, "NOVICE");
  assert.equal(core.deriveCapabilityProfile(profile, "SOCIAL", NOW).band, "EXPERT");
  assert.equal(core.deriveCapabilityProfile(profile, "INDEPENDENCE", NOW).band, "ADVANCED");
  assert.equal(core.deriveCapabilityProfile(profile, "CHARACTER", NOW).band, "BEGINNER");
  assert.equal(core.deriveCapabilityProfile(profile, "DISCIPLINE", NOW).source, "SERVER_ACTIVITY");
});

test("invalid stored capability overrides fall back to evidence instead of forcing BEGINNER", () => {
  const profile = {
    level: 1,
    capabilityProfiles: {
      DISCIPLINE: { band: "UNRANKED", readiness_score: 72 },
    },
  };
  assert.equal(core.deriveCapabilityProfile(profile, "DISCIPLINE", NOW).band, "ADVANCED");
});


test("server-calibrated physical EXPERT capability remains independent of E-rank", () => {
  const profile = {
    level: 1,
    foundationScan: { experience: "EXPERIENCED", activityLevel: "VERY_ACTIVE", equipment: "GYM" },
    capabilityProfiles: { PHYSICAL: { band: "EXPERT", readiness_score: 100, source: "SERVER_ACTIVITY" } },
  };
  const expertTask = {
    id: "expert", pillar: "PHYSICAL", difficulty: "ELITE", min_level: 1, proof_type: "METRIC",
    metadata: { capability_domain: "PHYSICAL", minimum_capability_band: "EXPERT", maximum_capability_band: "EXPERT", minimum_readiness_score: 85, equipment_required: ["GYM"] },
  };
  assert.equal(core.deriveCapabilityProfile(profile, "PHYSICAL", NOW).band, "EXPERT");
  assert.equal(core.isTaskCompatibleWithCapability(expertTask, profile, NOW), true);
});


test("seven-pillar practical evidence can reach EXPERT without player-rank shortcuts", () => {
  const profile = {
    level: 1,
    capabilityEvidence: {
      RESILIENCE: Array.from({ length: 7 }, (_, index) => ({ id: index + 1 })),
      SOCIAL: Array.from({ length: 7 }, (_, index) => ({ id: index + 1 })),
      INDEPENDENCE: Array.from({ length: 7 }, (_, index) => ({ id: index + 1 })),
      CHARACTER: Array.from({ length: 7 }, (_, index) => ({ id: index + 1 })),
    },
  };
  for (const domain of ["RESILIENCE", "SOCIAL", "INDEPENDENCE", "CHARACTER"]) {
    assert.equal(core.deriveCapabilityProfile(profile, domain, NOW).band, "EXPERT", domain + " should reach EXPERT from sufficient practical evidence");
  }
});

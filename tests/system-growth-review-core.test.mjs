import test from "node:test";
import assert from "node:assert/strict";
import { importStandaloneModule } from "./module-loader.mjs";

const core = await importStandaloneModule("../supabase/functions/_shared/growthReviewCore.js");

test("Growth reflection is trimmed and bounded before it reaches the mentor", () => {
  const value = core.normalizeGrowthReflection({
    accomplishments: "  Completed three planned sessions  ",
    avoided: "x".repeat(2000),
    obstacle: null,
    improvement: "Learned to plan earlier",
    next_focus: "Build a repeatable morning routine",
  });
  assert.equal(value.accomplishments, "Completed three planned sessions");
  assert.equal(value.avoided.length, 1200);
  assert.equal(value.obstacle, "");
  assert.equal(value.improvement, "Learned to plan earlier");
});

test("Mentor feedback is bounded and only accepts supported difficulty adjustments", () => {
  const feedback = core.guardGrowthMentorFeedback({
    summary: "A direct weekly assessment.",
    strengths: ["Kept commitments", "Recorded learning", "Third strength", "Ignore this"],
    gaps: ["Avoided a difficult conversation"],
    next_week_priorities: [
      { title: "Consistency", action: "Complete two planned sessions", reason: "Build a repeatable base", difficulty_adjustment: "INCREASE" },
      { title: "Recovery", action: "Keep one lighter day", reason: "Protect recovery", difficulty_adjustment: "UNSAFE_VALUE" },
    ],
    mentor_message: "Be honest about the gap and complete the next manageable action.",
    evidence_caveats: ["Quest counts do not prove character."],
  });
  assert.equal(feedback.strengths.length, 3);
  assert.equal(feedback.next_week_priorities.length, 2);
  assert.equal(feedback.next_week_priorities[1].difficulty_adjustment, "MAINTAIN");
  assert.equal(feedback.evidence_caveats[0], "Quest counts do not prove character.");
});

test("Mentor feedback rejects missing summary or mentor message", () => {
  assert.throws(
    () => core.guardGrowthMentorFeedback({ summary: "", mentor_message: "" }),
    /GROWTH_REVIEW_RESPONSE_INVALID/,
  );
});

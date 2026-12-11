/* =========================================================
   THE SYSTEM 2.0 — PROOF OF GROWTH REVIEW CONTRACT
   Pure validation shared by the mentor action and unit tests.
   ========================================================= */

export const GROWTH_MENTOR_INSTRUCTIONS = `You are THE SYSTEM's firm, constructive Warrior Kid-style mentor.
Review the player's weekly reflection alongside the server-generated activity evidence.
Be direct, specific and respectful. Challenge avoidance without humiliation, shame or insults.
Separate self-reported claims from recorded activity. Never invent evidence or imply that a database count proves character, confidence or effort.
Identify at most three genuine strengths and three actionable gaps.
Recommend up to three realistic next-week priorities. Difficulty adjustment must be one of REDUCE, MAINTAIN or INCREASE and must be proportionate to the evidence.
If evidence is limited, say so and avoid strong conclusions.
Do not award XP, levels, ranks, attributes, cement or achievements. Do not change the player's identity.
Return only the requested JSON.`;

export const GROWTH_MENTOR_SCHEMA = {
  type: "object",
  additionalProperties: false,
  properties: {
    summary: { type: "string" },
    strengths: { type: "array", items: { type: "string" } },
    gaps: { type: "array", items: { type: "string" } },
    next_week_priorities: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        properties: {
          title: { type: "string" },
          action: { type: "string" },
          reason: { type: "string" },
          difficulty_adjustment: { type: "string", enum: ["REDUCE", "MAINTAIN", "INCREASE"] },
        },
        required: ["title", "action", "reason", "difficulty_adjustment"],
      },
    },
    mentor_message: { type: "string" },
    evidence_caveats: { type: "array", items: { type: "string" } },
  },
  required: ["summary", "strengths", "gaps", "next_week_priorities", "mentor_message", "evidence_caveats"],
};

function cleanText(value, limit) {
  return String(value ?? "").trim().slice(0, limit);
}

export function normalizeGrowthReflection(input = {}) {
  return {
    accomplishments: cleanText(input.accomplishments, 1600),
    avoided: cleanText(input.avoided, 1200),
    obstacle: cleanText(input.obstacle, 1200),
    improvement: cleanText(input.improvement, 1200),
    next_focus: cleanText(input.next_focus, 1200),
  };
}

export function guardGrowthMentorFeedback(parsed) {
  if (!parsed || typeof parsed !== "object") throw new Error("GROWTH_REVIEW_RESPONSE_INVALID");
  const list = (value, max) => (Array.isArray(value) ? value : [])
    .slice(0, max)
    .map(item => cleanText(item, 500))
    .filter(Boolean);

  const priorities = (Array.isArray(parsed.next_week_priorities) ? parsed.next_week_priorities : [])
    .slice(0, 3)
    .map(item => ({
      title: cleanText(item?.title, 120),
      action: cleanText(item?.action, 500),
      reason: cleanText(item?.reason, 400),
      difficulty_adjustment: ["REDUCE", "MAINTAIN", "INCREASE"].includes(String(item?.difficulty_adjustment || "").toUpperCase())
        ? String(item.difficulty_adjustment).toUpperCase()
        : "MAINTAIN",
    }))
    .filter(item => item.title && item.action);

  const feedback = {
    summary: cleanText(parsed.summary, 900),
    strengths: list(parsed.strengths, 3),
    gaps: list(parsed.gaps, 3),
    next_week_priorities: priorities,
    mentor_message: cleanText(parsed.mentor_message, 1200),
    evidence_caveats: list(parsed.evidence_caveats, 5),
  };

  if (!feedback.summary || !feedback.mentor_message) {
    throw new Error("GROWTH_REVIEW_RESPONSE_INVALID");
  }
  return feedback;
}

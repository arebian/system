import { supabase } from "./supabaseClient.js";

const messages = {
  REVIEW_UNAVAILABLE: "Quest review is temporarily unavailable. Your proof is still here; please retry.",
  REVIEW_RESPONSE_INVALID: "The review could not be completed. Please retry without changing your proof.",
  REVIEW_RATE_LIMITED: "You have reached the hourly review limit. Your proof is preserved; try again later.",
  REVIEW_ATTACHMENT_INVALID: "That attachment could not be verified. Select your original file and retry.",
  REVIEW_IMAGE_FORMAT_UNSUPPORTED: "Photo review supports JPG, PNG and WebP images. Please select one of those formats.",
  QUEST_SERVER_ACTIVITY_REQUIRED: "This quest needs its server-verified timer or GPS activity. A written explanation cannot replace that requirement.",
  OBJECTIVE_TIMER_REQUIRED: "Start and complete the objective timer before submitting this proof.",
  OBJECTIVE_TIMER_NOT_VERIFIED: "The System could not verify a completed timer for this objective.",
  OBJECTIVE_TIMER_DURATION_NOT_MET: "The server-verified timer did not reach the required duration.",
  WEEKLY_PLAN_EXPIRED: "This plan has expired. Adjust your situation to prepare a fresh one.",
  ACTIVE_BOSS_EXISTS: "An active boss already exists. Refresh its status to continue that mission.",
  WEEKLY_COOLDOWN: "Your next weekly boss opens seven days after the previous assignment.",
  RAID_KEY_REQUIRED: "Earn the Raid Entry Key at Level 5 with a three-day daily streak.",
  WEEKLY_RECIPE_ADAPTATION_REQUIRED: "This recipe needs an ingredient adaptation. The current recipe cannot be assigned with those restrictions. Clear this only if it does not apply, or choose the outfit boss.",
  WEEKLY_FREEZER_REQUIRED: "This full-week lunch batch needs a freezer for the later portions. Choose a different boss if a freezer is unavailable.",
  WEEKLY_FREEZER_OR_PANTRY_REQUIRED: "A full week of wet breakfasts needs freezer space. Choose the ready-to-eat pantry option or a different boss.",
  GROWTH_MENTOR_UNAVAILABLE: "The mentor service is temporarily unavailable. Your reflection is still on this screen; retry when available.",
  GROWTH_REVIEW_RESPONSE_INVALID: "The mentor response could not be validated. No review was saved; please retry.",
  GROWTH_WEEK_INVALID: "The selected review week is invalid. Refresh the Growth Report and retry.",
  GROWTH_WEEK_MUST_START_ON_MONDAY: "Growth reviews must use a Monday start date. Refresh the report and retry.",
  GROWTH_REFLECTION_INCOMPLETE: "Add what you accomplished and what you want to focus on next week before submitting.",
  GROWTH_HISTORY_UNAVAILABLE: "Your Growth Report history is temporarily unavailable. Please retry.",
  GROWTH_SAVE_FAILED: "Your review could not be saved. Your reflection has not been recorded; please retry.",

};

export async function livingSystemAction(action, payload = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 35000);
  try {
    const result = await supabase.functions.invoke("system-api", { body: { action, payload }, signal: controller.signal });
    let data = result.data;
    if (result.error) {
      try { data = await result.error.context?.json(); } catch { /* Preserve the public fallback. */ }
      if (!data?.error) throw new Error("The System could not connect. Your input has been preserved; please retry.");
    }
    if (data?.error) {
      const code = String(data.error);
      const error = new Error(messages[code] || (code === "UNKNOWN_ACTION" || code === "BACKEND_UPDATE_REQUIRED"
        ? "This feature needs its backend update before it can be used." : "The System could not complete that action. Please refresh its status and retry."));
      error.code = code;
      throw error;
    }
    return data?.data;
  } finally { clearTimeout(timer); }
}

export async function reviewQuestOnBackend({ title, assignedFor, proof }) {
  return livingSystemAction("review_quest", { title, assigned_for: assignedFor, proof });
}

export async function reviewQuestObjectiveOnBackend({ objectiveId, evidence, timerSessionId = null, imagePath = null }) {
  return livingSystemAction("review_quest_objective", {
    objective_id: objectiveId,
    timer_session_id: timerSessionId,
    proof: {
      type: "RESULT",
      detail: String(evidence || "").trim().slice(0, 5000),
      note: String(evidence || "").trim().slice(0, 1000),
      imagePath: String(imagePath || ""),
    },
  });
}

export async function fetchGrowthReviewHistory() {
  return livingSystemAction("growth_review_history");
}

export async function submitGrowthReviewOnBackend({ weekStart, reflection }) {
  return livingSystemAction("submit_growth_review", {
    week_start: weekStart,
    reflection,
  });
}

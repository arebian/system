import {
  capabilityDifficultyTarget,
  capabilityRecommendationReason,
  capabilityDomainForPillar,
  isTaskCompatibleWithCapability,
} from "./systemCapabilityCore.js";

const PILLARS = ["DISCIPLINE","PHYSICAL","INTELLECT","WEALTH","SOCIAL","MENTAL","SPIRITUAL"];
const DIFFICULTY_RANK = { EASY: 1, NORMAL: 2, HARD: 3, ELITE: 4 };

export function recommendQuestObjectives(tasks = [], identity = {}, profile = {}, limit = 3, targetPillar = null, now = Date.now()) {
  const primary = String(identity?.primary || "DISCIPLINE").toUpperCase();
  const secondary = Array.isArray(identity?.secondary)
    ? identity.secondary.map(value => String(value).toUpperCase())
    : [];
  const preferred = [...new Set(["PHYSICAL", "INTELLECT", primary, ...secondary, ...PILLARS])];

  const log = Array.isArray(profile?.questLog) ? profile.questLog : [];
  const recent = log.filter(item => {
    const date = new Date(item?.date || item?.verifiedAt || item?.completedAt || 0).getTime();
    return Number.isFinite(date) && now - date <= 7 * 86400000;
  });

  // Player level remains a catalogue/unlock constraint, never a proxy for
  // physical or domain-specific ability. Capability bands are evaluated per task.
  const playerLevel = Math.max(1, Number(profile?.level) || 1);
  const candidates = (tasks || []).filter(task =>
    task?.id &&
    task?.active !== false &&
    Number(task.min_level || 1) <= playerLevel &&
    ["HONOR","NOTE","TIMER","PHOTO","METRIC"].includes(String(task.proof_type || "HONOR").toUpperCase()) &&
    DIFFICULTY_RANK[String(task.difficulty).toUpperCase()] &&
    isTaskCompatibleWithCapability(task, profile, now)
  );

  const targetRankForTask = task => capabilityDifficultyTarget(
    profile,
    capabilityDomainForPillar(task?.metadata?.capability_domain || task?.pillar),
    now,
  );
  const sortByAdaptiveDifficulty = (a, b) => {
    const targetA = targetRankForTask(a);
    const targetB = targetRankForTask(b);
    const difficultyA = DIFFICULTY_RANK[String(a.difficulty).toUpperCase()];
    const difficultyB = DIFFICULTY_RANK[String(b.difficulty).toUpperCase()];
    const distance = Math.abs(difficultyA - targetA) - Math.abs(difficultyB - targetB);
    return distance || Number(a.duration_minutes || 0) - Number(b.duration_minutes || 0);
  };
  const wasCompletedRecently = task => recent.some(done =>
    String(done?.code || done?.library_code || done?.name || done?.title || "").toUpperCase() ===
      String(task.code || task.title).toUpperCase()
  );

  if (targetPillar) {
    const pillar = String(targetPillar).toUpperCase();
    if (!PILLARS.includes(pillar)) return [];
    const matches = candidates
      .filter(task => String(task.pillar).toUpperCase() === pillar)
      .sort((a, b) =>
        Number(wasCompletedRecently(a)) - Number(wasCompletedRecently(b)) ||
        sortByAdaptiveDifficulty(a, b)
      );
    return matches.slice(0, Math.max(0, limit)).map((task, index) => ({
      ...task,
      recommendationReason: capabilityRecommendationReason(task, profile, now) +
        (pillar === primary ? " Aligned with your primary identity pillar." : ` Mission ${index + 1} contributes to the ${pillar} pillar.`),
    }));
  }

  const chosen = [];
  const usedPillars = new Set();
  for (const pillar of preferred) {
    if (chosen.length >= limit) break;
    if (usedPillars.has(pillar)) continue;
    const matches = candidates
      .filter(task => String(task.pillar).toUpperCase() === pillar)
      .sort((a, b) =>
        Number(wasCompletedRecently(a)) - Number(wasCompletedRecently(b)) ||
        sortByAdaptiveDifficulty(a, b)
      );
    const task = matches[0];
    if (!task) continue;
    chosen.push({
      ...task,
      recommendationReason: capabilityRecommendationReason(task, profile, now) +
        (pillar === primary ? " Aligned with your primary identity pillar." : " Supports balanced development across your identity pillars."),
    });
    usedPillars.add(pillar);
  }

  return chosen;
}

export function objectiveProposalSummary(objectives = []) {
  const list = Array.isArray(objectives) ? objectives : [];
  return {
    total: list.length,
    accepted: list.filter(item => item.status === "ACCEPTED").length,
    proposed: list.filter(item => item.status === "PROPOSED").length,
    completed: list.filter(item => item.status === "COMPLETED").length,
    allAccepted: list.length > 0 && list.every(item => item.status === "ACCEPTED" || item.status === "COMPLETED"),
  };
}

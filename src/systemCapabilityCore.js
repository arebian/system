/* =========================================================
   THE SYSTEM 2.0 — PLAYER CAPABILITY ENGINE
   Capability is measured independently from account rank and XP.
   ========================================================= */

export const CAPABILITY_BANDS = ["BEGINNER", "NOVICE", "INTERMEDIATE", "ADVANCED", "EXPERT"];
export const CAPABILITY_DOMAINS = ["PHYSICAL", "DISCIPLINE", "LEARNING", "RESILIENCE", "SOCIAL", "INDEPENDENCE", "CHARACTER"];
const BAND_RANK = Object.fromEntries(CAPABILITY_BANDS.map((band, index) => [band, index + 1]));
const EXPERIENCE_SCORE = { NEW: 20, RETURNING: 42, REGULAR: 63, EXPERIENCED: 76 };
const EXPERIENCE_BAND = { NEW: "BEGINNER", RETURNING: "NOVICE", REGULAR: "INTERMEDIATE", EXPERIENCED: "ADVANCED" };
const ACTIVITY_BONUS = { LOW: 0, MODERATE: 2, ACTIVE: 5, VERY_ACTIVE: 7 };
const PILLAR_DOMAIN = {
  PHYSICAL: "PHYSICAL",
  DISCIPLINE: "DISCIPLINE",
  INTELLECT: "LEARNING",
  MENTAL: "RESILIENCE",
  SOCIAL: "SOCIAL",
  WEALTH: "INDEPENDENCE",
  SPIRITUAL: "CHARACTER",
};

function normalized(value) {
  return String(value ?? "").trim().toUpperCase();
}

function clamp(value, min = 0, max = 100) {
  const number = Number(value);
  return Number.isFinite(number) ? Math.min(max, Math.max(min, number)) : min;
}

export function capabilityDomainForPillar(pillar) {
  return PILLAR_DOMAIN[normalized(pillar)] || normalized(pillar) || "DISCIPLINE";
}

export function normalizeCapabilityBand(value, fallback = "BEGINNER") {
  const band = normalized(value);
  return Object.hasOwn(BAND_RANK, band) ? band : fallback;
}

function recentWorkoutCount(profile = {}, now = Date.now(), windowDays = 28) {
  const entries = Array.isArray(profile.workoutLog) ? profile.workoutLog : [];
  const cutoff = Number(now) - windowDays * 86400000;
  return entries.filter((entry) => {
    const timestamp = new Date(entry?.date || entry?.completedAt || entry?.created_at || 0).getTime();
    return Number.isFinite(timestamp) && timestamp >= cutoff && timestamp <= Number(now);
  }).length;
}

function inferredReadiness(profile = {}, domain, now) {
  const foundation = profile.foundationScan || {};
  if (domain === "PHYSICAL") {
    const experience = normalized(foundation.experience);
    const activity = normalized(foundation.activityLevel);
    const score = clamp((EXPERIENCE_SCORE[experience] ?? 20) + (ACTIVITY_BONUS[activity] ?? 0));
    return { score, source: experience ? "FOUNDATION_SCAN" : "SAFE_DEFAULT", confidence: experience ? "SELF_REPORTED" : "LOW" };
  }

  if (domain === "DISCIPLINE") {
    const completion = clamp(profile.recentCompletionRate ?? profile.completionRate ?? 25);
    const streakBonus = Math.min(10, Math.max(0, Number(profile.streak) || 0));
    return { score: clamp(completion * 0.9 + streakBonus), source: "ACTIVITY_HISTORY", confidence: profile.questLog?.length ? "INFERRED" : "LOW" };
  }

  if (domain === "LEARNING") {
    const records = Array.isArray(profile.masteryLogs) ? profile.masteryLogs.length : 0;
    const skills = Array.isArray(profile.userSkills) ? profile.userSkills : [];
    const mastered = skills.filter((item) => normalized(item?.status) === "MASTERED").length;
    return { score: clamp(25 + Math.min(35, records * 5) + Math.min(40, mastered * 10)), source: "MASTERY_HISTORY", confidence: records || mastered ? "INFERRED" : "LOW" };
  }

  const records = Array.isArray(profile.capabilityEvidence?.[domain]) ? profile.capabilityEvidence[domain].length : 0;
  return { score: clamp(20 + Math.min(80, records * 10)), source: records ? "PRACTICAL_EVIDENCE" : "SAFE_DEFAULT", confidence: records ? "INFERRED" : "LOW" };
}

function scoreToBand(score) {
  if (score >= 85) return "EXPERT";
  if (score >= 68) return "ADVANCED";
  if (score >= 48) return "INTERMEDIATE";
  if (score >= 32) return "NOVICE";
  return "BEGINNER";
}

export function deriveCapabilityProfile(profile = {}, domain = "PHYSICAL", now = Date.now()) {
  const key = normalized(domain);
  const stored = profile.capabilityProfiles?.[key] || profile.capabilities?.[key] || null;
  const inferred = inferredReadiness(profile, key, now);
  const storedScore = stored?.readiness_score ?? stored?.readinessScore;
  const readinessScore = Math.round(storedScore == null ? inferred.score : clamp(storedScore));
  const candidateBand = stored?.band || stored?.capability_band;
  const explicitBand = CAPABILITY_BANDS.includes(normalized(candidateBand)) ? normalized(candidateBand) : null;
  const physicalExperience = normalized(profile.foundationScan?.experience);
  const inferredBand = key === "PHYSICAL"
    ? (EXPERIENCE_BAND[physicalExperience] || "BEGINNER")
    : scoreToBand(readinessScore);
  const baseBand = explicitBand
    ? normalizeCapabilityBand(explicitBand)
    : inferredBand;

  // Recovery is a separate signal, not the game's RECOVERY attribute.
  // Only an explicit current recovery check-in may reduce today's prescription.
  const recoveryStatus = normalized(stored?.recovery_status || profile.recoveryStatus);
  const recoveryConstrained = key === "PHYSICAL" &&
    ["LOW", "POOR", "NEEDS_REST"].includes(recoveryStatus);

  const baseRank = BAND_RANK[baseBand] || 1;
  const effectiveRank = recoveryConstrained ? Math.max(1, baseRank - 1) : baseRank;
  const band = CAPABILITY_BANDS[effectiveRank - 1];

  return {
    domain: key,
    band,
    baseBand,
    rank: effectiveRank,
    readinessScore,
    source: stored?.source || (explicitBand ? "PLAYER_CAPABILITY_PROFILE" : inferred.source),
    confidence: stored?.confidence || inferred.confidence,
    recoveryConstrained,
    recoveryStatus: recoveryStatus || "NOT_REPORTED",
    equipment: normalized(stored?.equipment || foundationEquipment(profile)),
  };
}

function foundationEquipment(profile = {}) {
  return profile.foundationScan?.equipment || "BODYWEIGHT";
}

export function isTaskCompatibleWithCapability(task = {}, profile = {}, now = Date.now()) {
  const domain = normalized(task.metadata?.capability_domain || capabilityDomainForPillar(task.pillar));
  const capability = deriveCapabilityProfile(profile, domain, now);
  const minimumBand = normalizeCapabilityBand(task.metadata?.minimum_capability_band, "BEGINNER");
  const maximumBand = normalizeCapabilityBand(task.metadata?.maximum_capability_band, "EXPERT");
  const minimumReadiness = clamp(task.metadata?.minimum_readiness_score ?? 0);
  const requiredEquipment = Array.isArray(task.metadata?.equipment_required)
    ? task.metadata.equipment_required.map(normalized)
    : [];

  if (capability.rank < (BAND_RANK[minimumBand] || 1)) return false;
  if (capability.rank > (BAND_RANK[maximumBand] || 5)) return false;
  if (capability.readinessScore < minimumReadiness) return false;
  if (requiredEquipment.length && !requiredEquipment.includes(capability.equipment)) return false;
  return true;
}

export function capabilityRecommendationReason(task = {}, profile = {}, now = Date.now()) {
  const domain = normalized(task.metadata?.capability_domain || capabilityDomainForPillar(task.pillar));
  const capability = deriveCapabilityProfile(profile, domain, now);
  const band = capability.band.toLowerCase();
  const recovery = capability.recoveryConstrained ? " Recovery is limiting today's physical intensity." : "";
  return `Matched to your ${band} ${domain.toLowerCase()} capability, independently of your player rank.${recovery}`;
}

export function capabilityDifficultyTarget(profile = {}, domain = "PHYSICAL", now = Date.now()) {
  return deriveCapabilityProfile(profile, domain, now).rank;
}

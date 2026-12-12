import React, { useCallback, useEffect, useMemo, useState } from "react";
import { fetchGrowthReviewContext, fetchJourneyPhaseContext, advanceJourneyPhase } from "./systemCloud.js";
import { fetchGrowthReviewHistory, submitGrowthReviewOnBackend } from "./systemLivingApi.js";
import "./styles/growth-report.css";

function localMondayKey(value = new Date()) {
  const date = new Date(value.getFullYear(), value.getMonth(), value.getDate());
  const offset = (date.getDay() + 6) % 7;
  date.setDate(date.getDate() - offset);
  return [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0"),
  ].join("-");
}

function formatDate(value) {
  if (!value) return "—";
  return new Date(value + "T12:00:00").toLocaleDateString(undefined, {
    day: "numeric", month: "short", year: "numeric",
  });
}

function EvidenceMetric({ label, value, detail }) {
  const displayValue = typeof value === "number" ? value.toLocaleString() : String(value ?? "0");
  return (
    <article className="growth-evidence-metric">
      <small>{label}</small>
      <strong>{displayValue}</strong>
      {detail && <span>{detail}</span>}
    </article>
  );
}

function FeedbackList({ title, items, empty }) {
  return (
    <section className="growth-feedback-section">
      <h4>{title}</h4>
      {Array.isArray(items) && items.length ? (
        <ul>{items.map((item, index) => <li key={index}>{item}</li>)}</ul>
      ) : <p className="growth-muted">{empty}</p>}
    </section>
  );
}

export default function GrowthReport() {
  const weekStart = useMemo(() => localMondayKey(), []);
  const [context, setContext] = useState(null);
  const [activeWeekStart, setActiveWeekStart] = useState(weekStart);
  const [phaseContext, setPhaseContext] = useState(null);
  const [phaseBusy, setPhaseBusy] = useState(false);
  const [phaseMessage, setPhaseMessage] = useState("");
  const [history, setHistory] = useState([]);
  const [review, setReview] = useState(null);
  const [reflection, setReflection] = useState({
    accomplishments: "",
    avoided: "",
    obstacle: "",
    improvement: "",
    next_focus: "",
  });
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  const load = useCallback(async () => {
    setLoading(true);
    setMessage("");
    try {
      const [evidence, rows, phase] = await Promise.all([
        fetchGrowthReviewContext(),
        fetchGrowthReviewHistory(),
        fetchJourneyPhaseContext(),
      ]);
      const saved = Array.isArray(rows) ? rows : [];
      const serverWeekStart = evidence?.week_start || weekStart;
      setActiveWeekStart(serverWeekStart);
      setContext(evidence);
      setPhaseContext(phase);
      setHistory(saved);
      setReview(saved.find(item => item.week_start === serverWeekStart) || null);
    } catch (error) {
      setMessage(error?.message || "GROWTH_REPORT_UNAVAILABLE");
    } finally {
      setLoading(false);
    }
  }, [weekStart]);

  useEffect(() => { void load(); }, [load]);

  const advancePhase = async () => {
    if (phaseBusy || !phaseContext?.eligible || !phaseContext?.next_phase) return;
    setPhaseBusy(true);
    setPhaseMessage("");
    try {
      const result = await advanceJourneyPhase(phaseContext.next_phase);
      const refreshed = result?.context || await fetchJourneyPhaseContext();
      setPhaseContext(refreshed);
      setPhaseMessage("Phase advanced. The next stage begins now; your rank, class and existing progress remain unchanged.");
    } catch (error) {
      const code = String(error?.message || "");
      setPhaseMessage(code.includes("JOURNEY_PHASE_REQUIREMENTS_NOT_MET")
        ? "The server could not confirm every requirement. Refresh the evidence and review what remains."
        : error?.message || "JOURNEY_PHASE_ADVANCEMENT_FAILED");
      try { setPhaseContext(await fetchJourneyPhaseContext()); } catch { /* Keep the last confirmed phase context. */ }
    } finally {
      setPhaseBusy(false);
    }
  };

  const updateReflection = (key, value) => {
    setReflection(current => ({ ...current, [key]: value }));
  };

  const submit = async event => {
    event.preventDefault();
    if (busy || review) return;
    if (reflection.accomplishments.trim().length < 12 || reflection.next_focus.trim().length < 8) {
      setMessage("Record at least one accomplishment and one priority for next week.");
      return;
    }
    setBusy(true);
    setMessage("");
    try {
      const saved = await submitGrowthReviewOnBackend({ weekStart: activeWeekStart, reflection });
      setReview(saved || null);
      setHistory(current => [saved, ...current.filter(item => item.week_start !== weekStart)]);
      setMessage("Weekly review saved. Read the mentor assessment and choose your next actions.");
    } catch (error) {
      setMessage(error?.message || "GROWTH_REVIEW_FAILED");
    } finally {
      setBusy(false);
    }
  };

  const feedback = review?.mentor_feedback || {};
  const evidence = review?.evidence_snapshot || context || {};

  return (
    <main className="growth-report-page">
      <header className="growth-report-header">
        <div>
          <small>THE SYSTEM 2.0 // PROOF OF GROWTH</small>
          <h1>GROWTH REPORT</h1>
          <p>Measure what changed outside the application. Rank is not a measure of every capability.</p>
        </div>
        <div className="growth-report-week">
          <span>REVIEW PERIOD</span>
          <strong>{formatDate(evidence.week_start || activeWeekStart)}</strong>
          <small>TO {formatDate(evidence.week_end)}</small>
        </div>
      </header>

      {loading ? (
        <div className="growth-report-state">SYNCHRONIZING YOUR RECORDED ACTIVITY…</div>
      ) : (
        <>
          <section className="growth-evidence-panel">
            <div className="growth-panel-heading">
              <div><small>01 // RECORDED ACTIVITY</small><h3>WEEKLY EVIDENCE</h3></div>
              <span>SERVER-RECORDED COUNTS</span>
            </div>
            <div className="growth-evidence-grid">
              <EvidenceMetric label="QUESTS COMPLETED" value={evidence.quests_completed} detail={`${evidence.quests_assigned || 0} assigned`} />
              <EvidenceMetric label="OBJECTIVES" value={evidence.objectives_completed} detail="approved completions" />
              <EvidenceMetric label="LEARNING" value={evidence.learning_sessions} detail={`${evidence.learning_minutes || 0} minutes recorded`} />
              <EvidenceMetric label="SKILL ATTEMPTS" value={evidence.skill_attempts} detail="recorded attempts" />
              <EvidenceMetric label="PERFORMANCE" value={evidence.performance_entries} detail="logged metrics" />
              <EvidenceMetric label="JOURNEY EVENTS" value={evidence.journey_events} detail="recorded milestones" />
            </div>
            <p className="growth-evidence-note">These counts describe recorded activity. They do not independently prove effort, character, confidence or the quality of every action.</p>
          </section>

          {phaseContext ? (
          <section className="growth-phase-panel">
            <div className="growth-panel-heading">
              <div><small>02 // THE LONG-TERM JOURNEY</small><h3>REBUILD → DEVELOP → MASTER</h3></div>
              <span>{phaseContext?.current_phase || "REBUILD"} PHASE</span>
            </div>
            <div className="growth-phase-track">
              {["REBUILD", "DEVELOP", "MASTER"].map((phase, index) => {
                const order = { REBUILD: 0, DEVELOP: 1, MASTER: 2 };
                const current = order[phaseContext?.current_phase || "REBUILD"] ?? 0;
                return (
                  <div key={phase} className={index < current ? "is-complete" : index === current ? "is-current" : ""}>
                    <span>0{index + 1}</span>
                    <strong>{phase}</strong>
                  </div>
                );
              })}
            </div>
            <p className="growth-phase-description">
              {phaseContext?.current_phase === "MASTER"
                ? "You have reached MASTER. The standard now is to sustain your habits, keep collecting evidence and continue refining your capabilities."
                : phaseContext?.current_phase === "DEVELOP"
                  ? "You have rebuilt consistency. DEVELOP is about stronger skills, wider responsibility and repeatable real-world results."
                  : "REBUILD is the foundation. Establish reliable routines, complete the work you commit to and prove consistency outside the app."}
            </p>
            <div className="growth-phase-metrics">
              <EvidenceMetric label="APPROVED OBJECTIVES" value={phaseContext?.evidence?.completed_objectives} detail={phaseContext?.window_days === 90 ? "last 90 days" : "last 28 days"} />
              <EvidenceMetric label="COMPLETED QUESTS" value={phaseContext?.evidence?.completed_quests} detail={(phaseContext?.evidence?.assigned_quests || 0) + " assigned"} />
              <EvidenceMetric label="COMPLETION RATE" value={(phaseContext?.evidence?.completion_rate_percent || 0) + "%"} detail="parent quests" />
              <EvidenceMetric label="GROWTH REVIEWS" value={phaseContext?.evidence?.growth_reviews} detail="player reflection records" />
              <EvidenceMetric label="ACTIVE PILLARS" value={phaseContext?.evidence?.active_pillars} detail="with approved evidence" />
              <EvidenceMetric label="INTERMEDIATE DOMAINS" value={phaseContext?.evidence?.intermediate_capability_domains} detail="capability, not player rank" />
            </div>
            {phaseContext?.current_phase !== "MASTER" && (
              <div className="growth-phase-gate">
                {phaseContext?.eligible ? (
                  <>
                    <p>Requirements met. Review the evidence, then choose to advance. This changes your journey phase only; it does not award XP or change your rank.</p>
                    <button type="button" disabled={phaseBusy} onClick={advancePhase}>
                      {phaseBusy ? "VERIFYING PHASE…" : "ADVANCE TO " + phaseContext.next_phase}
                    </button>
                  </>
                ) : (
                  <>
                    <strong>THE NEXT PHASE IS EARNED, NOT AUTOMATIC.</strong>
                    <p>{phaseContext?.next_phase ? "To reach " + phaseContext.next_phase + ", complete the remaining evidence requirements:" : "Journey phase information is loading."}</p>
                    <ul>
                      {(phaseContext?.missing_requirements || []).map((item, index) => <li key={index}>{item}</li>)}
                    </ul>
                  </>
                )}
              </div>
            )}
            {Array.isArray(phaseContext?.history) && phaseContext.history.length > 0 && (
              <div className="growth-phase-history">
                <small>PHASE HISTORY</small>
                {phaseContext.history.map((item, index) => (
                  <p key={index}>{item.previous_phase} → {item.new_phase} · {new Date(item.created_at).toLocaleDateString()}</p>
                ))}
              </div>
            )}
            {phaseMessage && <p className="growth-phase-message" role="status">{phaseMessage}</p>}
          </section>
          ) : (
            <div className="growth-report-state">JOURNEY PHASE STATUS IS NOT AVAILABLE. REFRESH THE REPORT TO RETRY.</div>
          )}

          {review ? (
            <section className="growth-mentor-panel">
              <div className="growth-panel-heading">
                <div><small>03 // MENTOR PROTOCOL</small><h3>WEEKLY ASSESSMENT</h3></div>
                <span className="growth-reviewed-status">REVIEWED</span>
              </div>
              <p className="growth-mentor-summary">{feedback.summary || "Your weekly review has been recorded."}</p>
              <div className="growth-mentor-message">
                <small>THE SYSTEM // DIRECT FEEDBACK</small>
                <p>{feedback.mentor_message || "Review your evidence and choose one practical improvement for next week."}</p>
              </div>
              <div className="growth-feedback-grid">
                <FeedbackList title="STRENGTHS" items={feedback.strengths} empty="Keep collecting evidence of what is working." />
                <FeedbackList title="GAPS TO ADDRESS" items={feedback.gaps} empty="No clear gap was identified from the available evidence." />
              </div>
              <section className="growth-priorities">
                <h4>NEXT WEEK'S PRIORITIES</h4>
                {Array.isArray(feedback.next_week_priorities) && feedback.next_week_priorities.length ? (
                  <div className="growth-priority-list">
                    {feedback.next_week_priorities.map((item, index) => (
                      <article key={index}>
                        <div><small>PRIORITY 0{index + 1}</small><span>{item.difficulty_adjustment || "MAINTAIN"}</span></div>
                        <strong>{item.title}</strong>
                        <p>{item.action}</p>
                        <small>{item.reason}</small>
                      </article>
                    ))}
                  </div>
                ) : <p className="growth-muted">Use the reflection above to choose one manageable next action.</p>}
              </section>
              {Array.isArray(feedback.evidence_caveats) && feedback.evidence_caveats.length > 0 && (
                <FeedbackList title="EVIDENCE LIMITATIONS" items={feedback.evidence_caveats} empty="" />
              )}
              <div className="growth-submitted-reflection">
                <small>YOUR REFLECTION // SAVED</small>
                <p><strong>Accomplished:</strong> {review.self_assessment?.accomplishments}</p>
                <p><strong>Avoided:</strong> {review.self_assessment?.avoided || "Not recorded."}</p>
                <p><strong>Obstacle:</strong> {review.self_assessment?.obstacle || "Not recorded."}</p>
                <p><strong>Improvement:</strong> {review.self_assessment?.improvement || "Not recorded."}</p>
                <p><strong>Next focus:</strong> {review.self_assessment?.next_focus}</p>
              </div>
            </section>
          ) : (
            <section className="growth-reflection-panel">
              <div className="growth-panel-heading">
                <div><small>03 // PLAYER ASSESSMENT</small><h3>THE WEEKLY REALITY CHECK</h3></div>
                <span>5–7 MINUTES</span>
              </div>
              <p className="growth-reflection-intro">Be honest, not impressive. The mentor compares your reflection with recorded activity and recommends practical next steps.</p>
              <form onSubmit={submit} className="growth-reflection-form">
                <label>
                  <span>WHAT DID YOU ACTUALLY ACCOMPLISH? *</span>
                  <textarea value={reflection.accomplishments} onChange={event => updateReflection("accomplishments", event.target.value)} maxLength={1600} rows={3} placeholder="Name specific actions, results or commitments you completed." required />
                </label>
                <label>
                  <span>WHAT DID YOU AVOID OR LEAVE UNFINISHED?</span>
                  <textarea value={reflection.avoided} onChange={event => updateReflection("avoided", event.target.value)} maxLength={1200} rows={2} placeholder="Be direct about what did not happen." />
                </label>
                <label>
                  <span>WHAT GOT IN THE WAY?</span>
                  <textarea value={reflection.obstacle} onChange={event => updateReflection("obstacle", event.target.value)} maxLength={1200} rows={2} placeholder="Time, energy, uncertainty, planning, recovery or something else." />
                </label>
                <label>
                  <span>WHERE DID YOU NOTICE REAL IMPROVEMENT?</span>
                  <textarea value={reflection.improvement} onChange={event => updateReflection("improvement", event.target.value)} maxLength={1200} rows={2} placeholder="Describe a behaviour or ability that changed." />
                </label>
                <label>
                  <span>WHAT IS YOUR MOST IMPORTANT FOCUS NEXT WEEK? *</span>
                  <textarea value={reflection.next_focus} onChange={event => updateReflection("next_focus", event.target.value)} maxLength={1200} rows={2} placeholder="Choose one practical priority you can act on." required />
                </label>
                <button type="submit" disabled={busy}>
                  {busy ? "THE MENTOR IS REVIEWING…" : "SUBMIT WEEKLY REVIEW"}
                </button>
              </form>
            </section>
          )}

          {history.length > 1 && (
            <section className="growth-history-panel">
              <div className="growth-panel-heading"><div><small>04 // LONG-TERM RECORD</small><h3>PREVIOUS REVIEWS</h3></div></div>
              <div className="growth-history-list">
                {history.filter(item => item.week_start !== activeWeekStart).slice(0, 6).map(item => (
                  <article key={item.id}>
                    <span>{formatDate(item.week_start)}</span>
                    <strong>{item.mentor_feedback?.summary || "Weekly review saved"}</strong>
                    <small>{item.evidence_snapshot?.quests_completed || 0} quests · {item.evidence_snapshot?.objectives_completed || 0} objectives</small>
                  </article>
                ))}
              </div>
            </section>
          )}
        </>
      )}
      {message && <div className="growth-report-message" role="status">{message}</div>}
    </main>
  );
}

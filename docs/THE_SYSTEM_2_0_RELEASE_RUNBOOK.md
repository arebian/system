# THE SYSTEM 2.0 — Release Runbook

This runbook is for the controlled release of the implementation in PR #10. The branch is not production until the pull request is merged and the database/function/frontend rollout is completed.

## Local development

Use the local Supabase stack so the preview cannot accidentally connect to the live project. From the existing repository clone:

```bash
git fetch origin
git checkout system-v2/real-world-adaptive-growth
git pull --ff-only
npm ci
supabase start
supabase migration up --local
eval "$(supabase status -o env)"
export VITE_SUPABASE_URL="$API_URL"
export VITE_SUPABASE_PUBLISHABLE_KEY="$ANON_KEY"
cat > supabase/.env.local <<EOF
OPENAI_API_KEY=${OPENAI_API_KEY:-integration-test-placeholder}
OPENAI_MODEL=${OPENAI_MODEL:-gpt-5.6-terra}
EOF
supabase functions serve --env-file supabase/.env.local > /tmp/the-system-edge-functions.log 2>&1 &
EDGE_PID=$!
trap 'kill "$EDGE_PID" 2>/dev/null || true' EXIT
npm run dev
```

Vite is locked to **http://localhost:5175** and will fail rather than silently switching ports. The preview uses a local database and local test account; it does not read or modify live player data. The AI Mentor needs a valid `OPENAI_API_KEY`; without one, the rest of the app can be inspected but AI review requests will not complete.

## Verification

Run the checks locally when the required Supabase Docker stack is available:

```bash
npm test
npm run build
npm run test:supabase:integration
```

The pull request also runs:
- Unit tests and production build.
- A fresh local Supabase stack with the complete migration history.
- Local Edge Function serving and authenticated integration tests.

## Production rollout — approval required

Do not run these steps until the owner explicitly approves merging and production deployment.

1. Merge PR #10 into `design/system-navigation-and-pillars`.
2. Apply the pending Supabase migrations in timestamp order:
   - `20261211190000_player_capability_adaptation_v1.sql`
   - `20261211193000_proof_of_growth_reviews_v1.sql`
   - `20261211200000_system_journey_phases_v1.sql`
   - `20261212100000_guarantee_daily_physical_quest_v1.sql`
3. Deploy the updated `system-api` Edge Function.
4. Deploy the frontend through the repository's existing hosting pipeline.
5. Verify:
   - Authenticated bootstrap returns server-derived capability profiles.
   - Two level-1 test profiles with different Foundation Scan experience receive different physical task tiers.
   - Growth Report evidence, history and mentor review work.
   - REBUILD phase advancement is blocked without evidence and succeeds only when every server-side requirement is met.
   - Existing E–S rank, XP, cement, class, identity cooldown and exactly-three-daily-quest behavior remain intact.

## Safety boundaries

- The migrations have not been applied to production.
- The Edge Function has not been deployed from this branch.
- The pull request has not been merged.
- The Growth Mentor is advisory. It cannot award XP, cement, ranks, attributes or achievements.
- Journey phase changes require a player-confirmed action and server-side evidence validation.

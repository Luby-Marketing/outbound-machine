# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repository is

This is **not** a buildable application. It is the working directory for the **Luby Outbound Machine** — a
multichannel cold-outreach engine (email via Resend + LinkedIn via Unipile) that **lives entirely inside a
Supabase project**: `nearsmart` / `pbvjsixlqnuzcnqahbxu` (us-east-2). Postgres schema + plpgsql RPCs +
`pg_cron` + Deno Edge Functions. There is no UI (`v2/implementacoes/README.md` describes a Next.js UI that
was never built).

The repo holds four things:
1. **Documentation & architecture** (`v2/`) — the design record and operating runbooks.
2. **Copies of what was deployed** (`v2/implementacoes/**/*.sql`, `**/edge-functions/*.ts`) — snapshots, not a
   deploy pipeline.
3. **A Claude Code plugin** (`plugins/outbound-campaigns/`) — the tool the marketing team uses to operate the
   engine in plain Portuguese, without writing SQL.
4. **The plan behind each feature** (`v2/implementacoes/<feature>/tasks/` + its `create_*`/`execute_*`
   prompts) — the PRD, tech spec and task breakdown that produced it, next to the code it specifies.

**The database is the source of truth, not this repo.** SQL files here record what was applied; the live
schema may have drifted. Verify against the database (`list_tables`, `execute_sql`) before trusting a `.sql`
file or a doc table.

Working language of all docs, skills, and user interaction is **pt-BR**.

## The one boundary that organizes everything: Máquina × Campanhas

| | 🏭 **A MÁQUINA** (the engine) | 🎯 **AS CAMPANHAS** |
|---|---|---|
| What | generic, reusable `ob_*` / `li_*` engine | one specific campaign running on top of it |
| Lives in | this repo (`v2/` + `v2/implementacoes/` + `plugins/outbound-campaigns/`) | **its own repo**, one per campaign |

Practical test: if the text mentions "os 6 candidatos", `offer_status`, or the Talent Pool's 3-touch cadence →
it is **campanha**. If it holds for any campaign → **máquina**. A new campaign gets a new
**separate repo** with its own RUNBOOK; never mix campaign config into engine docs.
(`v2/README.md` is the doc map.)

## Where to start reading

| Need | Read |
|---|---|
| Engine state, migrations, edge functions, crons, secrets | `v2/implementacoes/INDEX.md` — **the entry point** |
| Doc map / which folder a new doc belongs in | `v2/README.md` |
| **A feature's plan** (PRD, tech spec, tasks) and the prompts that write one | `v2/implementacoes/engajamento/` — `tasks/prd-*/` + `create_*.md`/`execute_*.md` (the model to copy) |
| Engine contract: object graph, table columns, **step-type contract**, gotchas | `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` |
| The exact SQL for each phase of creating/loading/launching a campaign | `.../motor-outbound-base/references/sql-receitas.md` |
| Copy variables per channel/mode, **language**, landing pages | `.../motor-outbound-base/references/copy-guia.md` |
| Bulk lead ingestion (the only sanctioned path) | `.../motor-outbound-base/references/ingestao-leads-endpoint.md` |
| **Every credential the engine needs — names and where they live** | `CREDENCIAIS.md` |
| **The live Talent Pool campaign — read before touching it** | **separate repo:** `Luby-Marketing/talent-pool` → `RUNBOOK-talent-pool-live.md` (locally: `C:/dev/Tasks/talent_pool`) |
| Engine health alerts / inbound webhook operations | `v2/implementacoes/fase2/ALERTAS-MOTOR-RUNBOOK.md`, `fase2/webhook-recebimento-RUNBOOK.md` |

⚠️ `v2/implementacoes/00{1..6}_*.sql`, `index.ts`, and `unipile-push-patch.ts` at the root of `implementacoes/`
are the **superseded original draft** (secrets in GUC, etc.). What actually shipped is under `fase1/`,
`fase2/`, `fase2d/`, `enriquecimento/`. Do not read the draft as current.

## Engine model (why the guardrails exist)

```
ob_campaigns (1)
 ├── ob_campaign_senders (N) → email_sender_id (email_senders) and/or linkedin_account_id (li_senders)
 ├── ob_sequences (1 active) → ob_steps (N)   # cadence; `content` jsonb keyed by step `type`
 └── ob_enrollments  ← ob_load_campaign(campaign_id, lead_ids[], dry_run)  over ob_leads
```

- **`ob_tick` is GLOBAL** — it sweeps every campaign's enrollments, so a new campaign needs **no cron of its
  own**. Signature: `ob_tick(p_dry_run, p_batch_size, p_skip_window, p_channels text[])`. The live crons are
  per-channel: `ob_tick_email` (`*/2 * * * 1-5`, even minutes, batch 200) and `ob_tick_linkedin`
  (**`1-59/2 * * * 1-5`**, odd minutes, batch 100). **They are on alternate minutes on purpose:** both pick the
  neutral steps (`wait`/`condition`/`end`), and in the same second they raced (see the `FOR UPDATE` lesson
  below) — never put them back on the same minute. Changing a global tick's cadence changes the **pacing of
  every campaign on that channel**: the per-account spacing of the engagement steps is counted **per
  execution**. Invites and messages are paced by a **time-based token bucket per account**
  (`ob_li_reserve_action`: `action_tokens_max` 2–3 and `action_refill_per_hour` 18 on every active account on
  2026-10-21), so the cadence changes how bursty they are, not the hourly rate. `li_senders.burst_per_tick` no
  longer paces `ob_tick` directly: it is that bucket's fallback when those two columns are null — and they have
  no default, so a newly added account runs on it (default 3 → 3 tokens, 18/h) until someone sets them — and it
  still caps, per run, the v1 likes routine `ob_eng_tick`. Never change a tick's cadence to make one campaign go
  faster.
  - ⚠️ **`ob_tick_linkedin` ran on `5,15,...,55` (every 10 min) until 2026-09-18 20:32 UTC, then on `*/2`, and
    since 2026-10-21 17:33 UTC on `1-59/2`** — the same 2-min period, moved to the odd minutes only to stop the
    race with `ob_tick_email` (no change in its run time, including at the `x9` minutes it now shares with
    `ob_eng_tick`). Measured over the real invites when it went to every 2 min: the **daily volume did not
    change** (52–57 before, 55 after — the daily caps are what bind), but the same volume now goes out in
    **62–72 min instead of 210–490**, and the largest 10-minute burst went from **5 to 13**. Accepted as the new
    normal on 2026-09-22 (Karime).
  - **What that implies for the engagement steps** (`linkedin_visit` / `react_post` / `comment_post`): their brake
    is the per-account spacing in `ob_li_reserve_engagement`, which is per **(account, action)** — and since
    `now()` is the transaction clock, one cron run gets at most one action per account per type. So the ceiling
    is `max(spacing, cron period)`: **visit 3 min → ~3.3× faster, like 5 min → 2× faster, comment 15 min →
    essentially unchanged** (its brake already exceeded the cron). Daily volume is unchanged in all three — the
    30/15/8 caps bind — but the **density** doubles, which is what matters for LinkedIn summing the account's
    likes from the v1 routine and the campaign (80 + 15 = 95/day, near the ~100 practical ceiling). The v1
    routine has its own cron (`9,19,...,59`), unchanged.
- **`draft` does NOT stop sending.** The tick only skips `paused/archived/completed`, and the loader creates
  enrollments `active` with `next_run_at=now()`. So always build a campaign **`paused`**, review, then activate.
  Loading leads into a non-paused campaign fires on the next tick.
- **`ob_leads` has no `campaign_id`** — it is a shared pool; membership is `ob_enrollments`. Batches are tagged
  with `variables._src=<batch-label>` only so the loader can select that lot.
- **Language must be explicit** per touch (`ob_steps.content.language`). Without it, LinkedIn falls back to the
  sender's market and **email falls back to a fixed `en-US`** — PT-BR email only goes out with
  `content.language='pt-BR'`.
- **Sender is pinned at enrollment.** Changing caps later works; changing sender does not (only future loads).
  Never set a sender `active=false` while it has enrollments.
- **`dispatched` in tick output counts LOOKUP, not sends.** LinkedIn send truth is `li_outbox.connection_sent_at` for
  **invites** and `li_outbox_steps.sent_at` (`status='sent'`) for **messages** — `unipile-push` only writes
  `connection_sent_at` on `invite`, so a message-only campaign (1st-degree connections) shows zero there.
- **LinkedIn invites with a personalized note are not supported** (`note_mode:"none"` only).
- Only these `ob_steps.type` values work: `email`, `wait`, `condition`, `linkedin_invite`, `linkedin_message`,
  `linkedin_inmail`, `end`, plus — **since 2026-09-17, and only behind the per-campaign key
  `ob_campaigns.li_engagement_steps`** — `linkedin_visit`, `linkedin_react_post` and `linkedin_comment_post`.
  `linkedin_reply_comment` is still **not implemented** and is silently skipped either way.
- **The engagement-step key is the whole guardrail.** It defaults to `false` on every campaign (so nothing
  changed for anything that already existed), and the trigger only lets it be turned **on** while the campaign
  is `paused`, has **zero enrollments**, and every `linkedin_comment_post` step carries `content.language` —
  hence the only order the database accepts: create paused → build the sequence with the language → turn the
  key on → load leads → review → activate. Turning it **off** on a live campaign does not stop those steps, it
  **skips** them and advances the enrollment; to actually stop, pause the campaign or zero
  `li_senders.daily_comment_cap`. Own daily caps per account, global across campaigns: visit 30, like 15,
  comment 8 — none of them consume invite, message or `daily_react_cap`, and LinkedIn sums the routine's likes
  with the campaign's (80 + 15 = 95/day, just under the ~100 practical ceiling).
  ⚠️ **A published comment is irreversible** — this Unipile instance has no delete/edit route; only the person
  who owns the commenting account can remove it by hand. The removal list is
  `ob_li_engagement_status(campaign_id) → comentarios_publicados`, and under LGPD it has to be acted on
  **before** the lead row is deleted.

## Working conventions

**Everything goes through the Supabase MCP** pointed at `pbvjsixlqnuzcnqahbxu`: `execute_sql` for reads and
data changes, `apply_migration` for schema, `deploy_edge_function` for edges. Never target another project.

**Always dry-run before mutating production.** `ob_tick(true, 50, false)`, `ob_load_campaign(..., true)`,
ingestion `process` with `dry_run:true`. Validation scripts: `v2/implementacoes/smoke-tests.md`.

**Secrets live in the Supabase Vault**, never in GUC and never in files:

```bash
select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET' limit 1;
```

`OB_PUSH_SECRET` → header `x-ob-secret` (email + ingestion edges). `LI_PUSH_SECRET` → `x-li-secret`
(LinkedIn, warm-up, alert edges). `imappw-<email>` → IMAP app passwords. `ingest_outbound_event` (the `outbound_events`
feed, `SECURITY DEFINER`) is executable only by `postgres`/`service_role` since 2026-11-12 19:08:41 UTC (migration
`20261112190841`, `motor/alertas_12_ob5_revoke_ingest.sql`; callers: `resend-webhook`, `unipile-push`, trigger
`li_webhook_raw_ingest`). `public`'s `pg_default_acl` grants `EXECUTE` to `anon`/`authenticated` on every new function, so
a `drop` + `create` of it reopens that — re-apply the revoke. All edge functions run
`verify_jwt=false` and fail closed on that header instead.

**Never inline lead CSVs.** Do not `Read` a leads file, do not generate `INSERT INTO ob_leads ... VALUES` row
by row, do not reason line by line about duplicates — that blows the message-size limit and does not scale.
Parse, validation, dedup and enrollment all run server-side in the `ob-ingest-leads` edge function (CSV only,
XLSX rejected, up to 60k rows). Orchestrate it: `create-upload` → `PUT` the file to the returned `upload_url`
→ `process` with `dry_run:true` → report the counters in Portuguese → explicit yes → `confirm`.

```bash
curl -s -X POST https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-ingest-leads -H "x-ob-secret: $SECRET" -H 'Content-Type: application/json' -d '{"action":"create-upload","campaign_id":"<ID>","channels":"both","batch_label":"acme-2026-08","filename":"leads.csv"}'
```

An offline validator/SQL generator exists as a fallback for small ad-hoc lots. It never touches the database —
it prints a validation report and writes SQL for review:

```bash
python plugins/outbound-campaigns/scripts/csv_to_ob_leads.py LEADS.csv --channels both --batch-label acme-2026-08 --out insert.sql
```

**Edge functions** are single-file Deno (`index.ts`) with no local build or test runner. Shared import pins are
in `v2/implementacoes/deno.json`. Deploy via MCP; when you change one, mirror the file back into the matching
`fase*/` folder so the snapshot stays honest.

## The `outbound-campaigns` plugin

The team-facing surface. `/campanha-nova`, `/campanha-leads`, `/campanha-status` (plus natural-language pt-BR
triggers) map to skills that load the shared base skill `motor-outbound-base` **first**, then execute.

```bash
claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"
```

Or install it properly — the marketplace manifest lives at `.claude-plugin/marketplace.json` **in the repo
root**, so the source is the repo itself, not the `plugins/` folder:
`/plugin marketplace add https://github.com/Luby-Marketing/outbound-machine` (or the path to a local clone)
then `/plugin install outbound-campaigns`. Updates arrive with `/plugin marketplace update`.

When editing the plugin, keep the sharing pattern intact: **common knowledge belongs in
`motor-outbound-base/references/`**, task skills stay thin and load the base. Do not duplicate the engine
contract into individual skills, and do not use relative paths between skills.

The skills' non-negotiable UX rule (`references/como-falar-com-usuario.md`): the user is **non-technical**.
Hide the machinery (SQL, tables, "dry-run", "enrollment") but **never hide business decisions** — language,
sending window, stop-on-reply, senders and caps, cadence timing are each surfaced with a proposed default and
an explicit question.

## Live systems — do not disturb casually

Both channels are in production against real prospects.

- **LinkedIn:** Talent Pool US (offer), ~1.5k enrollments, 8 sender accounts. It uses the Talent-only loader
  `ob_load_from_people` (coupled to `people.offer_status`) — **never** use that path for a new campaign; the
  generic path is CSV → `ob_leads` → `ob_load_campaign`.
- **Email:** live since 10/08, ~4.8k enrollments, ~29 active mailboxes, token-bucket pacing, inbound reply
  webhook (`email-inbound`; the IMAP poller `email-reply-check` is deployed but its cron is **off**),
  one-click unsubscribe and Discord health alerts running. The warm-up loop has **not sent since 2026-09-28**
  (its `warmup_tick` cron 36 was unscheduled on 2026-11-09 13:18 UTC — all 47 warm-up mailboxes have been
  `enabled=false` since 2026-09-28; re-create with `v2/implementacoes/motor/alertas_06c_rollback.sql`; its alert cron 37
  was removed on 2026-11-06).
- **Health alerts** (since 2026-11-06, `motor/tasks/prd-alertas-acionaveis/`): one pipeline, cron 38 → edge
  `ob-engine-alert` → two sources, `engine` (`ob_engine_alerts()`, 18 branches) and `email`
  (`ob_email_health_alerts()`: Resend-account bounce, per-campaign bounce by category, reply probe), plus the
  daily digest (cron 80) and the 10-min email hygiene (cron 127, dead-domain suppression). **Bounce never pauses
  a campaign any more** — the old `ob_bounce_guard*` crons are gone; a red alert is the request for a decision.
  Since 2026-12-21 18:20 UTC (task 13.0, `alertas_14`–`14e`) `engine` has branch **20) OPENROUTER**
  (`ob_openrouter_alerts()`: `openrouter_saldo` by days of spend with a US$ 5 floor, `openrouter_config:<code>` on the first
  config failure — no credit, key, model — and `openrouter_sonda_parada`), fed by `ob_ia_chamadas` (every OpenRouter call
  of the six engine edges, codes only, no lead text) and the hourly balance probe (cron 150 → edge `ob-ia-saldo` →
  `ob_ia_saldo`); since the same day an account-side failure **no longer sends the person to `error`** (K13.2: `gen-li-copy` does
  not count the attempt, `gen-email-copy` gives it back, 15-min brake) — the step waits and resumes when credit returns.
  ⚠️ `email_events` (what the bounce alerts read) is fed by an **external client** (`axios`,
  `rpc/ingest_email_event_v1`, Karime's own system), not by our `resend-webhook`; if it stops, the bounce alerts go
  blind **and** the hygiene (`ob_email_higiene_eventos_v2`) stops suppressing dead domains and alerting on spam
  complaints. Since 2026-11-09 (tasks 8.0/8.0b) that feeder has its own watchdog: the `email` key
  `email_events_parado` (🟡) compares event by event — it opens when ≥ 3 events our `resend-webhook` received
  (`outbound_events`, resend/email) in the last 24 h have gone more than 30 min without their twin in `email_events`
  (same key: `email_events.dedupe_key = 'resend:' || provider_event_id`), any day and hour, and stays open while one is
  still unpaired (limits in `ob_email_events_parado_limites()`). Our own webhook arriving late does not trip it.
  Since 2026-11-11 (task 10.0) our own `resend-webhook` has a watchdog too: the `email` key `resend_webhook_parado` (🟡)
  opens when ≥ 3 events the external feeder wrote to `email_events` in the last 24 h have gone more than 30 min without
  their twin in `outbound_events` (same `dedupe_key`; warm-up and `ops-alert` events, which `ingest_outbound_event`
  drops on purpose, don't count), **or** ≥ 3 emails the engine sent (`email_outbox.sent_at`) in that window have no
  event of ours at all (by `provider_message_id`) — the second half catches both pipes dying together. Limits in
  `ob_resend_webhook_parado_limites()` (3, 30 min, 24 h). Replay 03/06 → 11/11: it opens only on 24/07 (the
  `outbound_events` feed — then still n8n's worker — up to 8 h 27 min late) and 14/08 (4 events lost). If the whole
  webhook dies, the engine stops learning delivery/open/bounce: campaign status freezes, a hard bounce or complaint may
  no longer stop the cadence, and `email_events_parado` goes mute; if only its feed step fails (the ingest `rpc` error
  is discarded and the edge still answers 200 — Resend does not retry, replay from its dashboard), only
  `outbound_events` misses the event. The reverse — feed ok, `email_outbox` failing — is watched since 2026-11-12 14:22 UTC
  (task 11.0, K10.2): side (C) of the same key opens when ≥ 3 of our `delivered`/`bounced`/`complained` events of an
  engine e-mail in that window have no reflex in `email_outbox` (`delivered_at`, `bounced_at`, status
  `complained`/`replied`) after 30 min. Replay 03/06 → 12/11: 10 openings 24/08 → 30/09, all the send-side race (the event
  arrived before the engine wrote `sent_at`, so the webhook found no row), 0 openings since 01/10 — but the race is not
  gone: 18 `email.sent` still arrived before `sent_at` since 01/10 (up to 1.16 s; the fastest delivery 0.94 s after), so the
  margin is ~1 s. Since 2026-11-12 19:03 UTC (task 12.0, K11.1) `resend-webhook` **v31** waits for it: when the
  `email_outbox` select finds nothing, did not error, and the event carries the engine's mark (tag `enrollment_id`, which
  `email-push`/`email-push-batch` put on every send; Resend returns tags as an object), it retries after 1 s, 2.5 s and
  5 s cumulative — covering every early event since September (max 4.45 s; August's 10–68 s tail is left out, it would
  exceed Resend's ~15 s delivery timeout). Events without the mark (~31 `not_found`/day from other systems) never wait. A
  retry logs `resend-webhook passo=email_outbox_select_retry achado=sim|nao tentativa=… espera_ms=…` (svix-id and email_id
  only); `achado=nao` with side (C) open is the race beyond 5 s, without (C) it is almost always an e-mail whose
  enrollment was deleted (all 56 historical cases; runbook has the query that tells them apart). Since v32 (19:21:54 UTC,
  K11.3/OB4) a complaint on an engine e-mail makes the edge itself write `ob_suppression` (`reason='complaint'`,
  `origem='resend_webhook_reclamacao'`, on conflict do nothing) after calling the unchanged `ob_stop_on_complaint`, which
  only acts when it can still stop the enrollment; and since **v33** (19:56:03 UTC, K12.2 a) it also sets
  `ob_leads.unsubscribed=true`/`unsubscribed_at` on a lead not yet unsubscribed — suppression alone does not stop
  `ob_load_campaign` (reads only `do_not_contact`/`hard_bounced`/`unsubscribed`) nor `ob_tick`'s LinkedIn steps (check only
  `linkedin_url` suppression). Still open: another *active* enrollment of the same person with LinkedIn steps keeps going
  (`ob_tick` reads `unsubscribed` only on e-mail steps). Rollback files: `fase2/resend-webhook.v32.rollback.ts`,
  `…v30.rollback.ts`. Since task 11.0 (K10.3) the key
  closes 🟢 only when **everything** that went missing while it was open arrived; otherwise ⚪ with "N of M arrived" (capped
  at the first 7 days open: closing reads grow with open time and a `query_canceled` escapes `when others`). And
  `resend-webhook` v30 (K10.1) logs every ignored supabase-js `error` as `resend-webhook passo=<step> natureza=… codigo=…`
  (svix-id and Resend email_id only, still answering 200). Still unwatched: `ob_activities`/`ob_stop_*` failing with the
  `email_outbox` written (only that log line shows it).

Emergency stop for any campaign:

```bash
UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';
```

## Lessons encoded here (worth honoring in new code)

- **An empty `catch {}` plus a silent fallback turns a transient failure into a permanent wrong diagnosis.**
  Two separate IMAP-poller bugs were misdiagnosed for days because a Vault RPC error was reported as "secret
  missing" and a time-budget overrun was reported as "broken mailbox". Distinguish transient
  (`secret_lookup_failed`) from config (`secret_ausente`) in anything you write.
- **Timing tells you the nature of a failure:** ~1s = credentials (the server answered `NO`). 20s of silence =
  account/service disabled. Do not rotate a password when the symptom is silence.
- **Staggering cron minutes does NOT stagger the actual traffic.** Anything sent via `net.http_post` is
  enqueued by the cron but dispatched later by pg_net, which flushes its queue in bursts — measured ~2
  minutes after the tick that enqueued it, 17 calls in a single second. Two jobs on "different minutes"
  can still collide on a per-second API limit. Reason about when pg_net *drains*, not when the cron runs.
- **`SELECT … FOR UPDATE [SKIP LOCKED]` re-checks only the OUTER predicates on the row it locks.** If another
  transaction commits the row between the snapshot and the lock, Postgres locks the new version and re-evaluates
  the outer `WHERE`/`ON` (EvalPlanQual), but a subquery that cannot be flattened (window, `LIMIT`, `DISTINCT`)
  comes in as a snapshot copy — its filters are **not** re-checked. `ob_tick` kept all eligibility inside `q`, so
  with both ticks in the same second one processed a `wait` and the other sent the next touch at once: ~1,376
  emails before the end of their wait, 2026-09-21 → 2026-10-21. Fix: the outer `ON` compares the locked row with
  the selected one (`v2/implementacoes/motor/ob_tick_trava_confere_selecao.sql`). Do the same in any new
  `FOR UPDATE` over a subquery — staggering crons removes one writer, not webhooks or manual runs. And size such
  bugs by the effect (sent before `resumes_at`), not the symptom (sent within minutes): that heuristic found ~365,
  because the racing tick could also defer the send by hours.
- **supabase-js does not throw on PostgREST errors** — it returns `{data:null, error}`. Check `error`.
- Creating a Vault secret has no effect on its own; the row that names it (e.g.
  `ob_reply_mailboxes.imap_secret_name`) has to be repointed too.
- **In this repo the byte is the proof, so line endings are pinned to LF** (`.gitattributes`, 2026-10-14).
  Every mirror's md5 and every suite's `c_md5` pin was computed in LF — which is what git already stores
  (411 of 411 text files are `i/lf` in the index; the 13 binaries are PNG). Before the rule, a fresh Windows
  checkout with `core.autocrlf=true` wrote CRLF, and two proofs stopped reproducing: `031_…test.sql` no
  longer hashed to `1e56f85b…`, and the edge suite failed assertions 116/116b because the template literals
  in `index.ts` carried `
`. Worse, a migration applied from such a clone would put `
` in `prosrc`,
  changing `md5(prosrc)` and making the anchor-abort patches (#84/#111) **abort**. Production was measured
  clean when the rule went in: 0 CR in 497 applied migrations, 0 in the engine's 139 functions, and the live
  `ob-li-engage` at `da22f879` — byte-identical to the repo file.

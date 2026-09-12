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
  per-channel: `ob_tick_email` (`*/2 * * * 1-5`, batch 200) and `ob_tick_linkedin`
  (`5,15,...,55 * * * 1-5`, batch 100). Never speed up a global tick to accelerate email —
  `li_senders.burst_per_tick` is counted **per execution**, so that silently multiplies the live LinkedIn
  invite rate.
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
- **`dispatched` in tick output counts LOOKUP, not sends.** LinkedIn send truth is `li_outbox.connection_sent_at`.
- **LinkedIn invites with a personalized note are not supported** (`note_mode:"none"` only).
- Only these `ob_steps.type` values work: `email`, `wait`, `condition`, `linkedin_invite`, `linkedin_message`,
  `linkedin_inmail`, `end`. `linkedin_visit` / `react_post` / `comment_post` / `reply_comment` are **not
  implemented** and are silently skipped.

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
(LinkedIn, warm-up, alert edges). `imappw-<email>` → IMAP app passwords. All edge functions run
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
  one-click unsubscribe, warm-up loop and Discord health alerts running.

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
- **supabase-js does not throw on PostgREST errors** — it returns `{data:null, error}`. Check `error`.
- Creating a Vault secret has no effect on its own; the row that names it (e.g.
  `ob_reply_mailboxes.imap_secret_name`) has to be repointed too.

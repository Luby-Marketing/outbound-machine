# CLAUDE.md — `ob_eng_*` (Rotina de Engajamento no LinkedIn)

Guidance for Claude Code when working on **this feature folder**. The repo-wide rules are in the root
[`CLAUDE.md`](../../../CLAUDE.md); this file adds what is specific to the engagement routine.

## What this folder is

**One feature, end to end** — plan and implementation in the same place. The **Rotina de Engajamento no
LinkedIn (v1: curtir/reagir)**: a recurring routine that reacts to a lead's own LinkedIn posts to warm them
up before or during outbound.

Until **2026-09-11** the plan lived in a separate, ungitted folder (`C:/dev/Tasks/profile_engagement`) while
the code lived here. That split is over: that folder's whole contents — `tasks/`, the authoring prompts, this
file — moved in here unchanged, and the folder was deleted. Only **paths** were rewritten to relative ones;
the prose was left as written, so these files still read as the historical record they are — including the
passages describing the two-repo arrangement that no longer exists.

The design record and the work plan:

| Path | What it is |
|---|---|
| `tasks/prd-engajamento-linkedin/prd.md` | The **PRD** — RF-01…RF-17, scope, out-of-scope |
| `tasks/prd-engajamento-linkedin/techspec.md` | The **tech spec** — schema, RPCs, edges, sequencing |
| `tasks/prd-engajamento-linkedin/tasks.md` | Task index 1.0–10.0 + RF→task coverage map |
| `tasks/prd-engajamento-linkedin/N_task.md` | One file per task: requirements, subtasks, tests |
| `tasks/prd-engajamento-linkedin/*_task_review.md`, `qa_report.md`, `bugs.md` | Review artefacts, the QA of 2026-09-11 and the bugs it filed |
| [`tasks/prd-comentarios-linkedin/prd.md`](tasks/prd-comentarios-linkedin/prd.md) | Visitar, curtir e comentar as **campaign cadence steps** (RF-18…RF-45; new direction 2026-09-13, reverses the v1 "not a step type" decision) — **being built**: tasks 1.0–8.0 done (1.0–4.0 on 2026-09-16, 5.0, 6.0 and 7.0 on 2026-09-17, 8.0 on 2026-09-21; 4.0 was recalibrated with Karime's decisions 7–9, and on 2026-09-21 she reviewed the 6 remaining light-addition texts against their source posts and **accepted the level**, to be measured on the pilot — decision 13, which also records a known limit: **the validator does not check grammar**, so a text with a language slip publishes and the RF-42 preview is the net), still inert (the `li_engagement_steps` key is off everywhere, so the new `ob_tick` branch keeps skipping the steps with `linkedin_step_deferred`, and the only caller of the edge `ob-li-engage` is the 6.0 reply-watch cron, which finds no published comment to read). ⚠️ Task 5.0 **patched the live `ob_tick`** (`027`, now the last `ob_tick` patch: build the next one from it) and **changed `ob_campaign_health`** (`028`: `last_dispatch_at` also counts done visit/like/comment); contracts #143–#150. ⚠️ Task 6.0 **added a cron**, `ob_li_comment_watch` on `37 * * * *` (`030`), that reads the reply thread of each published comment through the edge action `watch` (v6) and posts ONE Discord notice per lead reply in the account's market channel, **ignoring the `li_engagement_steps` key** (turning the key off does not stop it); `ob_li_record_engagement` is now **v4** (`029` with its review: schedule on comment `done` plus eight watch transitions; the last check only ends on a proven read, `watch_read`); a lead with opt-out ends the watch and any pending notice (Karime's decision 12); a reply to a comment is never a campaign reply and its text is never stored; contracts #151–#157. Emergency stop: `select cron.unschedule('ob_li_comment_watch');`. ⚠️ Task 3.0 **changed a live v1 function**: `ob_eng_lead_suppression` now takes opt-out from `ob_lead_opt_out` (snapshot `022`, contracts #131–#133). Task 4.0 added the edge, the three comment prompts (`023`), the writer v2 + daily lock (`024`) and a screening-cache CHECK (`025`), contracts #134–#142 (#142: the cadence like step also runs the comment screen, and the judge lists unsupported claims before deciding); the prompt evaluation (five rounds) lives in `ob-li-engage.prompt-eval.json`. ⚠️ Task 7.0 added **`ob_li_engagement_status`** (`031`) — read-only status, report and activation-summary data, including the RF-41 manual-removal list (every `done` comment, no limit, with the account that actually commented, from the ledger) and the two PRD formulas; contracts #158–#162. **The edge is now v7** (published 2026-09-21): the `preview` action is written, tested (Node 182/182), mutated (79/79) and live. `index.ts` grew to 136.417 bytes and no longer fits in one `deploy_edge_function` call (#162), so it went out through `npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt`, which reads from disk — published = snapshot, checked byte for byte (md5 `2ddb879d…`). Its HTTP gates were checked in production: 401 wrong secret, 404 unknown campaign, 409 campaign with no comment step, the last two with zero external calls and no ledger residue. ⚠️ Task 8.0 **rewrote the live `ob_engine_alerts()`** from 14 to **18 conditions** (`032`, migration `ob_engine_alerts_li_engage_18_condicoes`): `li_engage_error`, `li_comment_uncertain`, `li_comment_watch` and `li_engage_sem_progresso`. It is an **anchor-abort patch** — the migration reads the live `prosrc`, checks its md5 (`b1671827…`), cuts the terminating `;` and appends, so the 14 earlier conditions stay byte-identical *by construction* and the migration aborts untouched if another front moved first; the reverse swap proves it. No new cron, edge or secret. Maintenance window 2 ran 15:07:08–15:21:31 UTC with both routines paused and re-activated with identical signatures; cron 38 then ran at 15:15 on the 18 conditions and returned the same open-alert set as before. **Its review then corrected conditions 15 and 18 the same day** (`033`, `b8a9f22c…` → `684c0890…`, applied outside a window because it only touches the detector and all four were inert): condition 18 fired the moment an enrollment *arrived* at a step (after a 3-day `wait` its last event is already old and no ledger row exists yet) and now measures **the campaign's ledger clock**; condition 15 was blind to refusals (`ob_li_lock_engagement_day` sets `reserved_count` to the full cap, so at most **one refusal event per account/action/day** exists and the ≥5 threshold was unreachable) and now opens on the **first** refusal, with the rate measured **per (account, action)**. **The living mirror is `../motor/ob_engine_alerts_campanha_parada.sql` (18 conditions, body md5 `684c0890…`) — build the 19th from it, by cutting the untouched branches out of the live body (#168).** Contracts #163–#168 |
| `create_prd.md`, `create_techspec.md`, `create_tasks.md`, `execute_task.md`, `execute_review.md`, `execute_qa.md`, `execute_bugfix.md` | The authoring/execution prompts that produced and drive the above |
| [`../../../.claude/agents/task-reviewer.md`](../../../.claude/agents/task-reviewer.md) | Review agent run at the end of each task. **Lives at the repo root**, not here — Claude Code only discovers agents in the project root's `.claude/` |
| [`./README.md`](README.md) | **The running record** — what exists in the database and the contracts each task established |
| [`./GO-LIVE.md`](GO-LIVE.md) | Go-live checklist, evidence, pilot plan, emergency stop — **for the v1 routine** |
| [`./GO-LIVE-comentarios-linkedin.md`](GO-LIVE-comentarios-linkedin.md) | The same, **for the cadence steps** (task 10.0). ⚠️ Its **§5.9** carries the one thing the pilot taught that nothing else had: **a `done` ledger row does not mean that campaign published**. When the RF-27 pre-check finds a comment the account had already made on that post, the edge writes `done` pointing at the existing `comment_id`, with `payload.achado_por` (**and nothing else — the row carries no `payload.posted`; that field exists only in the edge's HTTP response**), and swaps `comment_text` for what is actually live. Auditing RF-36 and the reply rate must therefore **exclude rows whose `payload.achado_por` is `'pre_conferencia'`** — on the pilot `leads_comentados` read 3 when only 2 were published. ⚠️ **Exclude by the VALUE, never by the key's presence** (contract **#187**, C1 of the 2026-10-01 review): the edge writes the same key in the opposite case, `achado_por = 'reconcile'`, where the POST **did** go out (the row had become `uncertain` after a timeout/5xx) and what reconcile found is **our own** comment — the proven pre-check, before the POST, had already said the account had no comment on that post. Testing the presence took that row out of the reply rate on both sides, labelled it "the campaign published nothing" in the RF-41 list, and left it **without the 14-day watch**, so RF-39/RF-40 silently stopped applying to exactly the comment whose send was uncertain. Fixed in `ob_li_engagement_status` (migration `ob_li_status_herdado_so_pre_conferencia`, snapshot **`038`**) and in the writer, now **v6** (migration `ob_li_record_engagement_herdado_so_pre_conferencia`, snapshot **`039`**); unknown values count as "the campaign published". ⚠️ **The 2026-09-25 QA (`tasks/prd-comentarios-linkedin/qa_report.md`, `bugs.md`) found five readers treating that row as a publication of this campaign, and three were fixed the same day:** `ob_li_engagement_status` no longer counts it in `taxa_de_resposta` and now returns `origem` per item of the RF-41 list (migration `ob_li_status_origem_pre_conferencia`, snapshot `036`), and `ob_li_record_engagement` is now **v5** — a `done` carrying `achado_por` **does not schedule the 14-day watch** (migration `ob_li_record_engagement_nao_acompanha_herdado`, snapshot `037`, contracts #184–#185). The edge side shipped the same day as **v8** (published by CLI, 138.010 bytes; published = snapshot byte for byte): `payload.texto_que_sairia` now keeps the text the campaign had written and approved, which the swap used to destroy. ⚠️ `comment_language` still describes the *step's* language by design, so on an inherited row it can disagree with `comment_text` — the pair `origem` + `texto_que_sairia` is what tells the story. What is still open is **BUG-12**: `achado_por` is now load-bearing for three readers but does not survive the payload's 2 KB truncation (it is not a stamp); unreachable today, guarded by `clip(…, 400)` and the Node suite's assertion 82b. The open follow-ups (P1–P5) are queued in `tasks/prd-comentarios-linkedin/tasks.md` § "Pendências abertas" |
| `./*.sql`, `./edge-functions/`, `./*.test.sql`, `./*.unit.test.mjs` | The implementation snapshots and their suites (001–016 for the v1 routine; 017–032 for the cadence steps, where `022` supersedes the `ob_eng_lead_suppression` body in `009`, `024` supersedes the `ob_li_record_engagement` body in `019`, `029` supersedes it again, `032` supersedes the detector in `012` and `033` supersedes conditions 15/18 of `032` — the detector's living mirror is `../motor/ob_engine_alerts_campanha_parada.sql`). ⚠️ **The SUITE `032_…test.sql` is superseded too, and is no longer a regression**: it pins the pre-review body `b8a9f22c…`, dead since 2026-09-21, so it scores **40/44** today and is right to. `033` is the live one (50/50 against `684c0890…`, same structural proofs plus the review's three); `032` stays as the historical record of what 8.0 shipped. ⚠️ `035_e2e_passos_engajamento.test.sql` (task 10.0, **50 assertions**) is the system E2E: it runs the **real `ob_tick`** ~25 times, so it contends with production rows (all undone by the rollback) and must not run alongside `026`, `027`, `009`, `010` or `014` |

**Partly built.** As of 2026-09-11 tasks 1.0–9.0 are done and live in the database: the four `ob_eng_*`
tables plus `ob_eng_events`/`ob_eng_post_candidates`, the `ob_eng_health` view, `ob_eng_record_action`,
the `ob-eng-scan-posts` edge, `ob_eng_load_targets`, `ob_eng_tick` + `ob_eng_lead_suppression` with
**cron jobid 59** on `9,19,29,39,49,59`, the seven operation RPCs of 7.0 (`ob_eng_create_routine`,
`_load_targets`, `_activate`, `_stop`, `_edit_routine`/`_accounts`/`_leads`, `_status`), and — since
8.0 — the alerts: three `eng_*` conditions in `ob_engine_alerts()` (now 13 in all) plus the lifecycle
one-shot track (`ob_eng_lifecycle_log`/`_notifiable`/`_claim`/`_unclaim`, `ob_alert_log.posted_at`,
edge `ob-engine-alert` **v7**), all riding the **existing** cron jobid 38 — 8.0 added no cron and no
edge. Since then 9.0 wrote the `/engajamento`
skill and 10.0 ran the system E2E (`014`, 45/45), re-ran every suite from its file and wrote
`GO-LIVE.md`. The plugin 0.4.0 is **published** (PR #5, and the review fixes in the follow-up PR); each
machine still has to update the plugin to see `/engajamento`. Task 10.0 is **done** (2026-09-11): the team ran the 18-step conversation with the published skill, the
probe edge was deleted, and the 3.0 test like **stays public by Karime's decision**. The QA of 2026-09-11 (`qa_report.md`) filed five low bugs (`bugs.md`); all five were fixed the
same day and merged into `outbound_machine` main by PR #8 (merge `fe39585`) (migration `ob_eng_alerts_v3_notifiable_hardening`,
plugin **0.4.1**, catalog-only suite `016`), and the fix surfaced **BUG-06** — a `paused` routine whose leads are all
`exhausted` cannot be re-activated after raising the per-lead cap — fixed the same day (migration
`ob_eng_cap_sweep_v1_bug06`, one function `ob_eng_targets_cap_sweep` now read by the tick, activate and edit) after
Karime had the pilot **paused at 05:48 UTC**, so that every suite 001–016 could run from its file (all green, file =
DB on 19 functions). What is still open is the **pilot's result**: the pilot was **`active` from 2026-09-11 04:35
UTC**, **`paused` from 05:48 to 06:33 UTC** (no reaction had gone out), and has been **`active` again since 06:33
UTC**, re-activated at Karime's request after a fresh dry-run confirmed the same summary (Rodrigo Gardin's account, 5 ICP3 leads, 3 days ending 2026-09-14 04:35 UTC, 1 like per lead, that
account's `daily_react_cap` lowered to 5). Karime activated it after re-confirming, because of the routine
described in the next paragraph. **Update 2026-09-11 17:10 UTC:** after the pilot's first day (2 likes, on posts
from March and June 2026), Karime asked for a **current-year lock** — only posts published since January 1 of the
current year, in the reacting account's time zone, are eligible (undated posts are not). One owner,
`ob_eng_post_min_posted_at(account)`, read by the tick's reaction batch and by `ob-eng-scan-posts` **v6** (migration
`ob_eng_ano_vigente_v1`, contract #122; merged into `outbound_machine` main by PR #9, merge `0d1b8d3`). The pilot was **paused at 17:10 UTC** to apply it and run suites 009–014 and
016 (all green); it was **re-activated at 17:53 UTC** at Karime's request, after a fresh dry-run (3 leads, cap 5). At 16:45 UTC the team deactivated both BR LinkedIn accounts
(Juliana Maruo, Daniel Schnaider), which blocks suite 015 (it needs an active BR account), and Rodrigo's own routine
was renamed `Engagement Networking - Rodrigo e Tiago - Set/26` (still `paused`).

**The engine is scheduled, running, and — since the pilot — live.** Confirmed on 2026-09-10: five consecutive
`succeeded` runs, 76-191 ms each, on minutes 39/49/59/09/19. Until 2026-09-11 04:35 UTC the tick did nothing,
because no routine was `active`. The pilot was `active` 04:35–05:48 and 06:33–17:10 UTC and is `active` again since 17:53 UTC (paused 17:10–17:53 to apply the current-year lock), and two other routines stay `paused`: the
`_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO` test like, and **one a real user made** — Rodrigo
Gardin created `Engagement Networking - Rodrigo - Set/26` through the published skill at 04:20 UTC, on
**the same account as the pilot**, with no leads yet. It stays `paused` by Karime's decision. The reaction cap
is per account and global across routines (#43), so if his routine is activated it shares the pilot's lowered
cap of 5. **While the pilot is `active`, suites 009–015 refuse to run** (#60). Activating a
routine is what starts real, public, irreversible reactions. That is the design (it *is* the
activation gesture): from the pilot's activation on, the cron running means public reactions can go out
inside that account's business window. The running record of what exists — and of
the contracts each task established — is `./README.md`,
**not** this file. Every figure quoted in this document carries the date it was checked — re-verify
rather than inherit.

Working language of the docs and of all user-facing output is **pt-BR**.

## Source of truth

**The database is the source of truth — not this repo, not the tech spec.**

The feature runs inside Supabase project `nearsmart` / `pbvjsixlqnuzcnqahbxu` (us-east-2). The `.md` files
here record intent at the time they were written; the live schema is what actually runs. **Verify before
trusting a doc** (`list_tables`, `execute_sql`, `list_edge_functions` via the Supabase MCP).

The tech spec has already drifted in four places — all verified against the live project on 2026-09-09. Trust
this table over `techspec.md`:

| `techspec.md` says | Reality |
|---|---|
| `ob-eng-scan-posts` "evolves" the edge `li-screen-post` | **`li-screen-post` is not deployed.** It exists only as a source snapshot at `../../../v2/implementacoes/mnt/user-data/outputs/outbound-machine/edge-functions/li-screen-post/index.ts`. Task 4.0 writes a **new** edge, using that file as a reference for the OpenRouter triage (`google/gemini-flash-1.5`) — there is nothing live to migrate. |
| Vault holds `UNIPILE_API_KEY`, `UNIPILE_DSN`, `OPENROUTER_API_KEY` | **It does not.** The engine's secrets in the Vault are `LI_PUSH_SECRET` and `OB_PUSH_SECRET` (plus the `imappw-*` IMAP passwords; a few unrelated secrets also live there). Unipile and OpenRouter credentials are **Edge Function secrets**, read with `Deno.env.get(...)` — see `CREDENCIAIS.md` §3, since edge secrets cannot be listed over MCP. |
| "Only `market='us'` accounts today" | **BR accounts exist**: `us` = 10 accounts (9 active), `br` = 3 (2 active). Do not warn the user that a BR routine must react on US hours without re-checking `li_senders`. |
| Schedule `ob_eng_tick` on minutes 3,13,23… | **Was taken** by `ob_drain_email` (jobid 42); `ob_tick_email` (jobid 34) is `*/2` and occupies every even minute. **Settled on 2026-09-10:** task 6.0 took the only clear offsets — `ob_eng_tick` is **jobid 59** on `9,19,29,39,49,59`, every day (not weekdays: the business window already blocks weekend reactions, but RF-13's expiry shouldn't wait until Monday). There are no free 10-minute slots left; a future job must share or re-plan. |

## Architecture: Supabase-native. Clean Architecture does **not** apply.

**Is Clean Architecture being used here? No — deliberately, and it must not be introduced.**

The feature is built from four layers that live *inside the platform*, not inside an application:

```
pg_cron  →  ob_eng_tick()            plpgsql: window + caps + who is due   ← business logic lives HERE
   ↓ pg_net
Edge Functions (Deno, single-file index.ts)
   ├── ob-eng-scan-posts   list the lead's posts → AI triage → record candidates
   └── unipile-push        action:'react'              → Unipile → LinkedIn
   ↓
ob_eng_actions (ledger)  →  ob_eng_status() / view ob_eng_health  →  skill /engajamento (pt-BR)
```

Business rules — pacing, caps, suppression, the business-hours window, when a routine ends — belong in
**plpgsql RPCs**. Edge functions are **thin adapters**: HTTP in, provider call out, write the result. The
skill is a **conversation script**, not an application layer.

**What NOT to do**, and why:

- **No entities / use-cases / repositories / ports-and-adapters layering.** The whole value of this subsystem
  is *reusing the engine's proven primitives* — `li_senders` caps, `ob_li_in_window`, `block_company`,
  `ob_is_suppressed`, `unipile-push`, the `ob_engine_alert` pipeline. That reuse **requires** coupling to the
  schema. An abstraction layer over the tables would duplicate the engine, not decouple it.
- **No ORM, no migration framework, no local build.** Schema changes go through `apply_migration`; edges are
  deployed with `deploy_edge_function`. Edge functions are single-file Deno with no local test runner.
- **Do not add a service/API tier.** The RPCs are the API. The skill calls them; no user ever sees them.
- **Do not re-implement what the engine already does.** If a cap, window, suppression check, or alert already
  exists in `ob_*` / `li_*`, call it.

The one architectural decision that *was* made deliberately: **the v1 routine** is a **dedicated subsystem**,
not a step type in the `ob_steps` cadence. Cadences walk each step once and finish; the routine's behavior is
recurring (react to new posts over N days, cap per lead, per-post idempotency).

⚠️ **That decision was about the routine, and `prd-comentarios-linkedin` reversed the part about the step
types** (2026-09-13). Since task 5.0 (2026-09-17) `linkedin_visit`, `linkedin_react_post` and
`linkedin_comment_post` **are implemented as cadence steps**, in a separate subsystem (`ob_li_*` + the edge
`ob-li-engage`), behind the per-campaign key `ob_campaigns.li_engagement_steps` — off everywhere until the
pilot of 10.0, so the engine still skips them today. **The v1 routine did not change**, and the two coexist:
the routine keeps reacting on its own cron and its own `daily_react_cap`, the steps have their own caps
(30/15/8) and their own ledger. `linkedin_reply_comment` remains unimplemented and silently skipped. The
step-type table in `contrato-motor.md` records which is which; so does the root `CLAUDE.md`.

## `ob_eng_*` conventions

Four tables, one ledger, one tick. None of them exist yet — task 2.0 creates them. What follows is the set of
**invariants**; the column-level definition belongs to `techspec.md` and then to the migration itself — do not
maintain a third copy here.

- **`ob_eng_routines`** — the routine: what reaction, for how long, over which market, with which per-lead
  caps, and whether AI triage is on. `status` is `paused|active|completed`.
- **`ob_eng_accounts`** — the N Unipile accounts assigned to the routine (bridge to `li_senders`).
- **`ob_eng_targets`** — one row per lead: `assigned_account_id` (**fixed while that account stays in the
  routine** — RF-06 wants one consistent account per lead; it is reassigned *only* when the account is removed
  from the routine, which redistributes its leads — RF-12), cached `provider_id`, counters, `next_poll_at`,
  `locked_at`.
- **`ob_eng_actions`** — **the ledger, and the heart of the subsystem.** One row per reaction, keyed
  `UNIQUE(target_id, post_id)`. It is simultaneously: the **status** source (RF-14), the **dedup/idempotency**
  guard, and — since undo left the v1 scope — **the only list of what has to be un-liked by hand**. Write
  `post_id` **atomically on reaction success**: a lost row is a public reaction nobody can ever find again.

Other conventions:

- **`daily_react_cap` must be a separate quota on `li_senders`** (default 80) — task 2.0 adds the column; it
  does not exist yet. Unipile caps reactions independently from invites/messages, so reacting must **never**
  consume `daily_invite_cap`, `daily_message_cap` or `weekly_invite_cap`, nor the token buckets that pace them
  (`action_tokens`, `read_tokens`).
- **`ob_eng_tick` is its own cron, staggered.** It does not ride `ob_tick`. The stagger is about *not
  multiplying the burst* against a live LinkedIn account — see the free-slot note above.
- **Statuses are not free text.** Routine: `paused|active|completed`. Target:
  `active|stopped|exhausted|no_profile|skipped`. Action: `reacted|undone|failed|screened_out` — **`undone` is
  reserved and unreachable in v1**: nothing may write it while the provider has no removal route (see below).
- **"No action" is not an error** (RF-15). Lead with no posts, profile not found, account unavailable → record
  it and move on. Never fail the routine.
- **Engagement events do NOT go in `ob_activities`** — task 3.0 settled this. `enrollment_id` and
  `campaign_id` are NOT NULL there, and a standalone routine (RF-02) has neither. They go in the dedicated
  append-only table **`ob_eng_events`** (`li_post_reacted`, `li_post_screened`, `li_react_failed`;
  `li_reaction_undone` is reserved and unused). Append-only is load-bearing: the ledger is rewritten on retry,
  so task 8.0's failure-rate alert can only come from here. Never `UPDATE` it. For reference, the **LinkedIn**
  types in `ob_activities` today are `li_invite_sent`, `li_message_sent`, `li_accept_reconciled`,
  `li_invite_withdrawn`, `li_withdraw_failed` (27 distinct types in all, mostly email and lifecycle).

## Non-negotiables (inherited from the engine)

- **Always dry-run before mutating production.** Every RPC that writes takes `p_dry_run`. Run it, report the
  counters in Portuguese, get an explicit "sim", then run for real. This is the engine's oldest rule.
- **Build `paused`, activate last.** In `ob_*`, `draft` does **not** stop sending — only `paused` does, and
  loading targets into a live routine fires on the next tick. The same discipline applies here: create
  `paused`, show the confirmation summary (RF-16), then activate.
- **Secrets live in the Vault or in Edge Function secrets — never in files, never in GUC.** The split is real:
  the **SQL side** reads `LI_PUSH_SECRET` from the Vault to *send* the `x-li-secret` header; the **edge** reads
  its own copy from `Deno.env` to *verify* it. Unipile and OpenRouter keys exist **only** as edge secrets.
  Every **engine** edge runs `verify_jwt=false` and fails closed on that header instead (other edges in this
  project, unrelated to outbound, do use JWT).
  ```sql
  select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET' limit 1;
  ```
- **Never inline lead CSVs.** Do not `Read` a leads file, do not generate row-by-row `INSERT`s, do not reason
  line by line about duplicates — it blows the message-size limit and does not scale. Parsing, validation and
  dedup run server-side in the `ob-ingest-leads` edge function.
- **UX: hide the machine, never hide a business decision.** The user is non-technical marketing staff. Hide
  SQL, tables, "dry-run", "ledger", "polling". Surface every business choice — reaction type, duration,
  accounts, window, caps, how many leads, which suppressions applied — each with a proposed default and an
  explicit question. This is `references/como-falar-com-usuario.md`, and it is not optional.
- **There is no undo, and a reaction is irreversible.** *(Scope change 2026-09-09: RF-11 is out of the v1 —
  eleven removal routes were tested against a live like and this Unipile instance has none; the shared v2 host
  that does rejects our key. See `prd.md` § "Fora do escopo".)* Consequences you must respect: **never** write
  `undone` or claim a reaction was removed; the AI triage is the **only** gate before a public, permanent act,
  so "react now, remove later" is not a fallback; stopping halts future actions and keeps history (RF-10), and
  the UI must say so rather than let the user infer a rollback; and a user asking to undo gets an honest "not
  available" **plus the list of liked posts** from the ledger, for manual removal. **LGPD:** manual removal has
  to happen *before* a lead is erased — after that the `post_id` is gone and the like stays public.
- **Everything targets `pbvjsixlqnuzcnqahbxu`.** Never another project.

## Where to start reading

| Need | Read |
|---|---|
| What the feature must do, and what is out of scope | `tasks/prd-engajamento-linkedin/prd.md` |
| Schema, RPC signatures, endpoints, build order | `tasks/prd-engajamento-linkedin/techspec.md` (**check the drift table above first**) |
| What to build next, and in what order | `tasks/prd-engajamento-linkedin/tasks.md` → `N_task.md` |
| **Engine contract: tables, columns, touch types, gotchas** | `../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` |
| The exact SQL patterns to mirror (load, window, logging) | `.../motor-outbound-base/references/sql-receitas.md` |
| **How to talk to the user — the pt-BR UX rule** | `.../motor-outbound-base/references/como-falar-com-usuario.md` |
| Company blocklist: the 6 reasons, matching levels, RPCs | `.../motor-outbound-base/references/bloqueio-empresas.md` |
| Discord alerts: the "caiu→voltou" pattern to extend | `../../../v2/implementacoes/fase2/ALERTAS-MOTOR-RUNBOOK.md` |
| Engine state: migrations, edges, crons, secrets | `../../../v2/implementacoes/INDEX.md` |
| Orchestration decisions (pg_cron/pg_net/Vault, ADR-003/005) | `../../../v2/ARQUITETURA-v2-unipile-canal-linkedin.md` |
| Every credential the engine needs | `../../../CREDENCIAIS.md` |

Files this feature **modified outside its own folder** — all done:
[`../fase2/unipile-push.index.ts`](../fase2/unipile-push.index.ts) (`react` — task 3.0) ·
[`../fase2/ob_engine_alerts.sql`](../fase2/ob_engine_alerts.sql) (the `eng_*` conditions landed in
[`012_ob_eng_alerts.sql`](012_ob_eng_alerts.sql), which carries the **whole** detector — it is one
`union all`, so there is no way to extend it without rewriting it; that file is now the live definition,
task 8.0) · [`../fase2/ob-engine-alert.index.ts`](../fase2/ob-engine-alert.index.ts) (lifecycle-event mode,
**v7**, task 8.0) · `../../../plugins/outbound-campaigns/` (the `/engajamento` skill and its command, 9.0).

⚠️ `../00{1..6}_*.sql` and the loose `index.ts` at the root of `implementacoes/` are the
**superseded original draft** (secrets in GUC). What shipped is under `fase1/`, `fase2/`, `fase2d/`,
`enriquecimento/` and here. Do not read the draft as current.

## How the two pieces relate

```
outbound-machine/  (this repo)                      Supabase nearsmart
──────────────────────────────────────────          (pbvjsixlqnuzcnqahbxu)
v2/implementacoes/engajamento/   ← this folder      ──────────────────────
  tasks/prd-*/   the PLAN — PRD · techspec · tasks  →  what actually runs
  create_*.md · execute_*.md   the prompts          →  tables · RPCs · crons
  *.sql · edge-functions/      the snapshots        →  edge functions · Vault
plugins/outbound-campaigns/   the team-facing skills   ★ SOURCE OF TRUTH
```

The repo plans and records; the database is where it actually lives. The plugin is loaded from the repo root
(`.claude-plugin/marketplace.json`), and its skills are installed on the team's machines —
`motor-outbound-base`, `criar-campanha-outbound`, `adicionar-leads-campanha`, `status-campanha-outbound`,
`bloqueio-empresas`, `engajamento`.

**Why the feature lives in this repo** (decided 2026-09-09 for the code, 2026-09-11 for the plan): the
engagement routine is generic, reusable engine capability — *máquina*, not *campanha*. The repo's golden rule
([`../../README.md`](../../README.md)) is that a **new repo is for a single running campaign**, not for engine
features; an engine feature's docs belong in the Máquina folders. Practically, the skill also *cannot* live
anywhere else: it has to sit beside the other plugin skills to load `motor-outbound-base`, and the plugin is
published from this repo root.

**Going forward, one folder per feature**: `v2/implementacoes/<feature>/` holds `tasks/prd-<feature>/` (PRD,
tech spec, task files) and the authoring prompts next to the migrations, edges and suites. The older
`fase1/ fase2/ fase2d/` folders are **chronological** — snapshots of what shipped when — and stay as they
are; [`../INDEX.md`](../INDEX.md) maps feature → files for those.

## Live systems — do not disturb casually

Both outbound channels run against real prospects **from the same accounts this feature will use**. A
reaction routine that misbehaves does not just fail — it can get a live sending account restricted.

Verified 2026-09-09 — re-check before relying on any number here.

- **LinkedIn:** ~1.8k active enrollments across four `active` campaigns — *IA Agêntica — Mão de Obra Infinita
  — BR* (1.184), *Partner Network US — ICP3 Tech Leaders* (501), *ICP5 M&A* (105), *Auto Lenders US* (2);
  135 invites in the last 7 days, the most recent today. `ob_tick_linkedin` runs every 10 minutes on weekdays.
  Note the biggest live LinkedIn campaign is **BR**, which is the same reason the "only `us` accounts" drift
  row above matters. **Talent Pool US is `paused`** (23 of 1.823 enrollments still active) — it is the engine's
  historical flagship and is named all over the older docs, but it is *not* what you can break today.
  `li_senders` accounts are shared: reacting competes for the same profile's reputation as inviting.
- **Email:** 12.062 active enrollments (19.939 total), 42 active mailboxes (+5 paused), warm-up loop and
  Discord health alerts running.
- **Alerts:** cron jobid 38 `ob_engine_alert` (`*/15`) drives `ob_engine_alert_reconcile()`. Task 8.0
  **extended** this pipeline and added **no** cron and **no** edge of its own (done 2026-09-10): the
  detector went from 10 to 13 conditions and the same edge gained a one-shot lifecycle mode. Note the
  same `ob_alert_log` table was written by **other** subsystems (`ob_bounce_watch`, `ob_bounce_guard`, until
  06/11/2026, when both were unscheduled) with `transition='fired'` — their rows are still there — anything that sweeps it must filter by `alert_key`, never by `transition`.

Reaction caps are deliberately conservative and sit close to the provider's practical ceiling. When in doubt,
lower the cap; never raise a cap or speed up a tick to make a test go faster.

Emergency stop for an engagement routine (once it exists):

```sql
-- uma rotina (o gesto normal — o tick não escreve NADA de rotina que não esteja `active`)
UPDATE ob_eng_routines SET status='paused' WHERE id='<ROUTINE_ID>';
-- o motor inteiro
SELECT cron.unschedule('ob_eng_tick');
```

Pausing is enough: every sweep in the tick is scoped to `status='active'`. But remember the pg_net
gotcha — calls already enqueued still drain after you pause; the last line of defence is the
`unipile-push` edge, which re-checks routine and target status before touching LinkedIn.

## Lessons encoded here

- **Verify the doc against the database before building on it.** Four of this tech spec's stated facts were
  already false when checked — including a "just evolve the existing edge" that pointed at an edge which was
  never deployed. The spec is intent; the database is fact. (Task 8.0 found a fifth, in the engine's own
  runbook: it documented 9 alert conditions and the live detector had 10 — `batch_stuck` shipped without
  the doc. Now 13, and the runbook says so.)
- **A green scoreboard does not prove the committed file runs.** Task 8.0 re-ran task 7.0's suite to check
  for regressions and it **did not compile**: a variable used in assertion 83 was never declared, so the
  block died on `42601` before the first assertion. The "93/93 PASS" recorded the day before was real — but
  for a text that differed from the file that got saved. Whoever runs the suite tomorrow runs the *file*,
  not the transcript. After any edit, run the file; for a large suite, a cheap static check (grep the used
  variables against the `declare` block) catches this in a second.
- **A feasibility premise in a PRD is a hypothesis until you call the API.** "Undo is viable: Unipile supports
  removing a reaction" was written as settled fact, survived the tech spec and four task files, and was
  **false** for the instance the engine actually uses. It cost RF-11, and it only surfaced because task 3.0
  ran a real round-trip instead of trusting the docs. **Test the premise that the whole requirement rests on
  first** — before the schema, the RPC and the skill are built on top of it. Provider docs describe the
  product, not your instance: v1 vs v2, dedicated host vs shared host, and which key authenticates where are
  all things only a live call can tell you.
- **Staggering cron minutes does not stagger the traffic.** `net.http_post` is enqueued by the cron and drained
  later by pg_net in bursts (measured ~2 min later, 17 calls in one second). Two jobs on "different minutes"
  can still collide on a per-second provider limit. Reason about when pg_net *drains*, not when the cron runs.
- **An empty `catch {}` plus a silent fallback turns a transient failure into a permanent wrong diagnosis.**
  Two IMAP-poller bugs were misdiagnosed for days this way. Distinguish transient from configuration errors in
  anything you write — `classifyLiError` in `unipile-push` is the pattern to reuse.
- **A robustness fix applied to one side of a symmetric pair is a leak, not a fix.** Task 5.0 correctly gave
  "has replied" three sources, because no single table covers it — and left "asked to stop" with one, the
  booleans on `ob_leads`. Six real people had an `unsubscribed` enrollment and a stop event while those
  booleans still read `false`; they would have received a public, permanent like. When you widen one
  detection because a single source proved incomplete, widen its counterpart in the same breath — and
  widen the *stricter* one first, since it is the one whose miss you cannot undo.
- **Publishing a skill is the moment real users arrive — not a later step.** Task 10.0 planned the pilot as
  the only routine on one account, with that account's cap lowered to 5. Twenty minutes after the plugin
  merged, the account's owner created his own routine on the same account through the skill. Any
  per-account setting you change for a test or a pilot (a cap, a market, `active`) now also governs routines
  you did not create. Before touching one, list every routine on that account.
- **supabase-js does not throw on PostgREST errors** — it returns `{data:null, error}`. Check `error`.
- **A suite the schema outgrew fails loudly — or passes for the wrong reason.** Task 10.0 re-ran every
  suite from its file: 2.0's had aborted since 4.0 added a `urn:li:` CHECK (and its `expect_fail 23514`
  assertions could have matched the wrong constraint), and 8.0's gave 59/60 because the review changed a
  detail text the suite still looked for. When you add a constraint or change user-visible text, re-run the
  older suites the same day.

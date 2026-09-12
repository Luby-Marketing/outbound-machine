# Tarefa 6.0: RPC `ob_eng_tick` (motor recorrente) + agendamento `pg_cron`

## Visão geral

Implementar a função plpgsql `ob_eng_tick(p_dry_run, p_batch_size, p_skip_window)` — o **motor recorrente** do subsistema — e agendá-la no `pg_cron` de forma **escalonada** para não colidir com `li_tick`/`ob_tick`. O tick varre rotinas **ativas dentro da janela comercial**, respeita **tetos por lead/dia e por conta**, dispara o **scan** (Tarefa 4.0) e a **reação** (Tarefa 3.0), atualiza `next_poll_at`, e **encerra a rotina ao atingir `ends_at`** (RF-05, RF-07, RF-08, RF-13, RF-15).

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — janela comercial por mercado (`ob_li_in_window`/`li_market_config`), pacing por conta, padrão de `tick`, gotcha do `pg_net` (drain em rajada).
- **`supabase-postgres-best-practices`** — plpgsql, locking (`locked_at`), `pg_cron`, `pg_net`.
- **`supabase`** — agendamento de cron e deploy.
- **`testing-boss`** — testes com relógio fixo, tetos e janela.
</skills>

<requirements>
- Assinatura conforme `techspec.md`: `ob_eng_tick(p_dry_run bool, p_batch_size int, p_skip_window bool) returns jsonb`.
- Selecionar apenas rotinas `active` **na janela comercial** do mercado (RF-08); off-hours = no-op (validação dentro da função, como no `li_tick`).
- Respeitar **teto por lead** (`max_per_lead`), **por lead/dia** (`max_per_lead_per_day`) e **teto diário por conta** (`li_senders.daily_react_cap`); ao atingir o teto, **adiar** via `next_poll_at` (RF-07).
- Orquestrar o laço **poll → scan (`ob-eng-scan-posts`) → react (`unipile-push`)** via `pg_net`, com **`locked_at` por target** (anti-concorrência) e **≤1 poll/lead/dia**.
- **Encerrar** rotina automaticamente quando `now() >= ends_at` → `status='completed'` (RF-13) e emitir o evento de ciclo de vida (consumido pela Tarefa 8.0).
- **RF-15:** no-ops (sem post, conta indisponível) não interrompem a rotina; registrar e seguir.
- Reaplicar supressão em runtime (defensivo) para leads que viraram bloqueado/opt-out após o load.
- **`pg_cron` escalonado** (ex.: minutos 3,13,23,…) — raciocinar sobre **quando o `pg_net` drena**, não sobre o minuto do cron (gotcha do motor).

</requirements>

## Subtarefas

- [x] 6.1 Implementar seleção de rotinas/targets devidos (janela + `next_poll_at` + tetos), com `locked_at`.
- [x] 6.2 Orquestrar poll→scan→react por `pg_net`, gravando no ledger via executor.
- [x] 6.3 Implementar contabilização de tetos (lead, lead/dia, conta) e o adiamento por `next_poll_at`.
- [x] 6.4 Implementar encerramento por `ends_at` + emissão do evento de ciclo de vida.
- [x] 6.5 Tratar no-ops (RF-15) e reforço de supressão em runtime.
- [x] 6.6 Agendar `pg_cron` escalonado; validar em dry-run que não soma burst com `li_tick`/`ob_tick`.
- [x] 6.7 Escrever e rodar os testes (relógio fixo).

## Detalhes de implementação

Ver `techspec.md` § "Visão dos componentes" (`ob_eng_tick`), § "Sequenciamento" (itens 4–5), § "Riscos conhecidos" (teto 80/dia, cron escalonado, idempotência/concorrência). Espelhar o padrão de janela/pacing do `li_tick`/`ob_tick`. **Não reproduzir a implementação.**

## Critérios de sucesso

- Fora da janela → tick é no-op (nenhuma reação disparada).
- Nunca excede `max_per_lead`, `max_per_lead_per_day` nem `daily_react_cap` por conta; ao bater o teto, adia (não perde o lead).
- `≤1 poll/lead/dia`; targets travados por `locked_at` não são processados em paralelo.
- Ao passar de `ends_at`, a rotina vira `completed` e emite o evento de encerramento.
- No-ops não interrompem a varredura das demais rotinas/leads (RF-15).
- Cron escalonado: em dry-run, o disparo do `pg_net` não coincide em rajada com os ticks do motor.

## Testes da tarefa

- [x] **Testes unitários** (SQL, relógio fixo) — respeito à janela; tetos por lead/lead-dia/conta; cálculo de `next_poll_at`; encerramento por `ends_at`; idempotência com `locked_at`.
- [x] **Testes de integração** — dry-run end-to-end com conta sandbox: rotina sintética → scan → triagem → reação simulada → ledger; validar tetos e janela com relógio fixo; 2 contas / ~5 leads (um sem posts, um bloqueado, um que respondeu).
- [x] **Testes E2E** — n/a isolado (compõe a 10.0).

## Arquivos relevantes

- RPC `ob_eng_tick` — **nova**; job `pg_cron` escalonado — **novo**.
- `techspec.md` § "Sequenciamento" / "Riscos conhecidos".
- `.../motor-outbound-base/references/contrato-motor.md` — janela/pacing; `ARQUITETURA-v2-unipile-canal-linkedin.md` — orquestração `pg_cron`/`pg_net` (ADR-003/005).
- Depende de: `ob-eng-scan-posts` (4.0), `unipile-push:react` (3.0), `ob_eng_targets` (2.0/5.0).

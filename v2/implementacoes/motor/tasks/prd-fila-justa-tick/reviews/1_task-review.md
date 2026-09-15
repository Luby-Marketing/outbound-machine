# Review: Tarefa 1.0 — Instrumentação de medição e baseline de paridade

**Revisor:** AI Code Reviewer (task-reviewer)
**Data:** 2026-09-14
**Feature:** `prd-fila-justa-tick` (motor `ob_*`, Supabase `nearsmart` / `pbvjsixlqnuzcnqahbxu`)
**Arquivo da tarefa:** `motor/tasks/prd-fila-justa-tick/1_task.md`
**Veredito:** ✅ **APROVADO COM RESSALVAS** (0 críticos · 0 major · 4 minor — todos de precisão documental, não-bloqueantes)

---

## Resumo

A Tarefa 1.0 entrega exatamente o que promete: um aparato de medição **100% read-only**, reexecutável e
honesto, com o baseline congelado que servirá de "prova standing" para as Etapas 1 (Tarefa 2.0) e 2 (Tarefa 3.0).
Foram anexados à `smoke-tests.md` 4 roteiros reutilizáveis (R1 composição da fila · R2 comparador dry-run · R3
ritmo por conta · R4 minutos até 1º envio + diagnóstico) e 3 testes (2 unitários + 1 integração), com os números
do baseline documentados.

**Reexecutei todo o aparato ao vivo (~11 min após a captura original)** e a âncora central do desperdício —
**14.232 matrículas não-enviáveis** — reproduziu **ao centavo**, total e por canal (email 8.746, linkedin 5.486).
O comparador dry-run reproduziu `derived_not_sendable` idêntico (email 134, linkedin 58), o pico de ritmo por
conta idêntico (16 convites/h), e as 3 checagens de integração deram `true`. **Nenhuma mutação em produção**:
`ob_tick(true,…)` foi auditado linha a linha e é comprovadamente read-only, e não há nenhuma migração nova.

As ressalvas são todas de **precisão de documentação** (conversão de fuso, completude de uma fórmula, natureza
deslizante de uma janela) e não comprometem a validade da prova. Como a Tarefa 2.0 vai **consumir este baseline**
para a comparação antes/depois, recomenda-se corrigi-las antes.

---

## Escopo revisado

| Arquivo | Natureza | Status |
|---|---|---|
| `v2/implementacoes/smoke-tests.md` | +185 linhas anexadas (seção "Fase Motor"); 0 remoções | ⚠️ 4 minor |
| `.../prd-fila-justa-tick/1_task.md` | subtarefas 1.1–1.6 + testes + 1.0 marcados `[x]` com resumo | ✅ OK |
| `.../prd-fila-justa-tick/tasks.md` | linha 1.0 marcada `[x]` | ✅ OK |
| Produção (`pbvjsixlqnuzcnqahbxu`) | nenhuma migração, nenhum objeto novo, nenhuma escrita | ✅ read-only |

Confirmado por `git diff`: `smoke-tests.md` = **+185/-0** (Fases 0/1/2 pré-existentes intactas). A pasta
`motor/` é nova (untracked) e contém o scaffold da feature. Os arquivos modificados em `engajamento/`
(`prd-comentarios-linkedin`) são de **outra feature** e estão fora do escopo desta review.

---

## Metodologia de validação (o que reexecutei)

Tudo via Supabase MCP em `pbvjsixlqnuzcnqahbxu`, apenas leitura e `ob_tick(true,…)`:

1. `pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])')` — auditoria de read-only.
2. R1 (composição da fila) + desdobramento por status da campanha.
3. R2 (comparador dry-run) para email (batch 200) e linkedin (batch 100).
4. As 3 checagens de integração (consistência cruzada com `ob_campaign_health` / `ob_sender_health`).
5. R3 (ritmo por conta, verdade = `connection_sent_at`).
6. Testes Unitários A e B (fixtures sintéticos in-SELECT).
7. `list_migrations` + relógio/fuso/isodow do servidor.

### Reprodução do baseline (baseline doc 16:22 UTC × reexecução 16:33 UTC)

| Métrica | Baseline (doc) | Reexecução | Veredito |
|---|---:|---:|---|
| Não-enviável **total** | 14.232 | **14.232** | idêntico ✓ |
| Não-enviável email | 8.746 | **8.746** | idêntico ✓ |
| Não-enviável linkedin | 5.486 | **5.486** | idêntico ✓ |
| Desdobramento paused/archived | 14.006 + 226 | **14.006 + 226** | idêntico ✓ |
| Enviável (due ativo) | 1.529 | 2.021 → 2.067 | drift do pool vivo (esperado/documentado) |
| % não-enviável total | 90.3% | 87.6% | mesma ordem de grandeza (≈ techspec ~89%) ✓ |
| R2 `derived_not_sendable` email | 134 | **134** | idêntico ✓ |
| R2 `derived_not_sendable` linkedin | 58 | **58** | idêntico ✓ |
| R3 pico convites/h (Daniel/Alon) | 16 / 16 | **16 / 16** | idêntico ✓ |
| Integração `chk_not_sendable_matches` | true | **true** (14.232=14.232) | ✓ |
| Integração `chk_sendable_eq_health_activedue` | true | **true** (2.067=2.067) | ✓ |
| Integração `chk_cap_flag_consistent` | true | **true** (Alon/Rodrigo `left_today=0`) | ✓ |
| Unitário A (4 buckets) | PASS | **PASS** | ✓ |
| Unitário B (3 casos) | PASS | **PASS** | ✓ |

> O numerador (desperdício absoluto = 14.232) é uma âncora estável porque campanhas pausadas/arquivadas não têm
> `next_run_at` reagendado pelo tick; o denominador drifta pelo lado enviável (crons reagendam ativos a cada
> 2–5 min). Isso é exatamente o comportamento esperado e está documentado.

---

## Problemas encontrados

### 🔴 Críticos

Nenhum.

### 🟡 Major

Nenhum.

### 🟢 Minor

**M1 — Conversão de fuso incorreta no cabeçalho do baseline.** `smoke-tests.md:311`
Diz `"2026-09-14 ~16:22 UTC (13h ET)"`. Verificado no servidor: `America/New_York` em 2026-09-14 está em
**EDT (UTC-4, DST ativo até 01/11/2026)**, logo 16:22 UTC = **12:22 ET**, não 13h. Confirmado: `now()` do
servidor deu `16:33 UTC → 12:33 ET`, offset `04:00:00`, `isodow=1` (segunda).
*Correção:* trocar `"13h ET"` por `"~12h ET"`. Não afeta números nem a validade da janela (12:22 ET, segunda,
dentro de 9–17h ET). Só a label está errada.

**M2 — Fórmula `derived_not_sendable` (R2) omite o contador `dispatched`.** `smoke-tests.md:365-370`
A fórmula é `processed − Σ(would_send, advanced, waiting, completed, skipped, skipped_cap, deferred_interval,
paused_sender, no_secret, out_of_window, errors)` — **não inclui `dispatched`**. É numericamente correta
**somente porque `dispatched ≡ 0` em dry-run** (verificado: `dispatched_dryrun = 0`; todo `v_dispatched := …`
no corpo do `ob_tick` fica **após** um `IF p_dry_run THEN v_would_send++; CONTINUE`). Um leitor que rodasse o
comparador com `p_dry_run=false` (o que não se deve) obteria `not_sendable` superestimado.
*Correção:* acrescentar uma linha ao comentário — *"válida só em dry-run, onde `dispatched=0`; na Tarefa 2.0
é substituída pelo `selected_not_sendable` nativo do JSON"* (o doc já sinaliza o segundo ponto; falta o primeiro).

**M3 — R3 usa janela deslizante de 7 dias, frágil para comparação antes/depois.** `smoke-tests.md:399-406,417`
A query filtra `connection_sent_at >= now() - interval '7 days'`. Na reexecução, `Tiago Lopes` foi de 16→18
convites (a janela absorveu envios reais ocorridos entre as capturas). Para a **trava de não-regressão** "antes ×
depois", uma janela `now()`-relativa não é snapshot congelado: envios legítimos entre as duas medições inflam
`invites_7d`/`per_day_avg` sem que exista regressão. O `peak_invites_in_one_hour` é robusto (16/16/14/12 estável).
*Correção:* na Tarefa 2.0/3.0, fixar a janela em **timestamps absolutos** (mesma faixa de horas antes/depois) ou
basear a trava no **pico horário**; anotar essa natureza no R3.

**M4 — Exemplo de drift subestima a magnitude real.** `smoke-tests.md:486`
O caveat de reprodutibilidade exemplifica `sendable_due 1.529→1.559`. A reexecução ~11 min depois deu **2.067**
(drift de +538, não +30). O lado enviável pode driftar **centenas** em minutos.
*Correção:* atualizar o exemplo para a ordem de grandeza real, para não passar falsa sensação de estabilidade do
lado enviável — relevante porque a Tarefa 2.0 vai comparar `processed`/`would_send` contra este baseline.

---

## ✅ Destaques positivos

1. **Read-only comprovado com rigor.** `ob_tick(true,…)` foi auditado linha a linha: **todo** `net.http_post` /
   `INSERT` / `UPDATE` está sob `IF NOT p_dry_run`, e nos ramos de envio há saída antecipada
   `IF p_dry_run THEN v_would_send++; CONTINUE` **antes** de qualquer mutação. As funções que consomem estado —
   `ob_email_reserve` (só após o early-return dry-run no ramo `queued`/`NOT found`) e `ob_li_reserve_action`
   (chamada como `IF NOT p_dry_run AND ob_li_reserve_action(…)`, com short-circuit) — são de fato
   **inalcançáveis em dry-run**. Confirmado ainda: `dispatched=0` em dry-run, zero migrações novas
   (última é `20260911171259`), e `git diff` = só documentação. A afirmação do R2 (`smoke-tests.md:354`) é precisa.

2. **R1 é fiel à seleção real do tick.** A query espelha a mesma cláusula do `FOR` vivo
   (`status IN ('active','waiting') AND next_run_at <= now()`, mesmo `LEFT JOIN ob_steps`), e o critério
   `sendable` é **exatamente** o guard interno `status IN ('paused','archived','completed')`. A medição do
   desperdício mede precisamente o que o tick descarta.

3. **Âncora de desperdício extremamente estável.** 14.232 idêntico entre a medição da techspec, o baseline e a
   reexecução — total e por canal. É uma prova robusta e verificável.

4. **Verdade de envio correta.** O R3 usa `li_outbox.connection_sent_at` (não o `dispatched` do tick, que conta
   LOOKUP) — aderente ao `contrato-motor.md`.

5. **Honestidade exemplar nos caveats.** Sem timestamp de ativação (verifiquei: `launched_at==enrolled_at` em
   todas as campanhas) → SLA de cold-start corretamente adiado para a Tarefa 5.0; desperdício por-batch (67%/58%)
   < por-pool (92%/90%) explicado pelo round-robin; gap lookup→convite marcado como **teto**; e a distinção
   "pós-correção o pool ainda mostra ~14k, mas o tick para de selecioná-los" está muito clara (`smoke-tests.md:314-318`).

6. **Não-regressão.** Fases 0/1/2 da `smoke-tests.md` intactas (0 remoções). Comparador desenhado para rodar
   idêntico antes/depois, com meta pós-correção bem definida (`selected_not_sendable`→0).

---

## Conformidade

| Critério | Status | Evidência |
|---|:--:|---|
| 100% read-only (nada mutado em produção) | ✅ | corpo do `ob_tick` auditado; `dispatched=0`; 0 migrações; diff só-doc |
| Projeto correto (`pbvjsixlqnuzcnqahbxu`) | ✅ | todas as queries no projeto certo |
| Sempre dry-run / sem `p_dry_run=false` | ✅ | só `SELECT` e `ob_tick(true,…)` |
| Sem segredos em arquivo | ✅ | só SQL; nomes de senders internos (não PII de prospect, não tokens) |
| Contrato dos tipos de step intacto | ✅ | nenhuma função de banco alterada |
| Loader da Talent Pool (`ob_load_from_people`) intacto | ✅ | nenhuma alteração |
| Roteiros + baseline documentados na `smoke-tests.md` | ✅ | seção "Fase Motor" completa |
| Testes (2 unit + 1 integração) executados e PASS | ✅ | reexecutados: todos PASS |

---

## Recomendações priorizadas

1. **(Antes da Tarefa 2.0 consumir o baseline)** Corrigir M1 (`13h ET`→`~12h ET`, `smoke-tests.md:311`).
2. **(Antes da Tarefa 2.0)** Anotar em M2 que `derived_not_sendable` só vale em dry-run (`dispatched=0`) e é
   substituída pelo `selected_not_sendable` nativo na Etapa 1.
3. **(Na aplicação da trava de ritmo, Tarefas 2.0/3.0)** Endereçar M3: fixar a janela do R3 em timestamps
   absolutos (ou usar o pico horário) para a comparação antes/depois.
4. **(Higiene documental)** Atualizar o exemplo de drift em M4 para a ordem de grandeza real (centenas/minutos).
5. **(Operacional, informativo)** Como o pool vivo drifta rápido no lado enviável, capturar o par antes/depois em
   segundos — ou ensaiar em **branch Supabase** (reforço já previsto na techspec) — é essencial para paridade de
   `processed`/`would_send` nas próximas etapas.

Nenhuma recomendação é bloqueante; todas fortalecem a "prova standing" antes de ela virar baseline de comparação.

---

## Veredito

✅ **APROVADO COM RESSALVAS.** A tarefa cumpre integralmente seus critérios de sucesso: aparato de medição
read-only (auditado, sem uma única mutação em produção), reexecutável e internamente consistente, com o baseline
capturado e a âncora de desperdício (14.232) reproduzida ao centavo. As 4 ressalvas são de precisão documental
(fuso, completude de fórmula, janela deslizante, exemplo de drift) e devem ser corrigidas antes de a Tarefa 2.0
usar este baseline para a comparação antes/depois — mas não invalidam a prova nem bloqueiam o avanço.

**Próximo passo:** aplicar as correções M1–M4 na `smoke-tests.md` (edições de texto, sem re-execução necessária) e
seguir para a Tarefa 2.0 (Etapa 1 — filtro de campanha enviável + contador `selected_not_sendable`).

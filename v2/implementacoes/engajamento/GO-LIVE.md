# Go-live — Rotina de Engajamento no LinkedIn (v1, curtir/reagir)

Tarefa 10.6. Estado conferido em **2026-09-11** contra o projeto `pbvjsixlqnuzcnqahbxu`. Todo número aqui
tem data. **Reconfira antes de usar**, com as consultas de cada seção.

> ⚠️ Ativar uma rotina é o gesto que começa a produzir **reações públicas e permanentes** a partir de
> perfis de pessoas reais que também mandam convite em campanha viva. Não existe desfazer (contrato #15).
> Tudo abaixo existe para que a primeira reação real aconteça pequena, observada e reversível **no ritmo**,
> já que no ato ela não é.

---

## 1. Checklist técnico, com a evidência de cada item

| # | Item | Estado em 2026-09-11 | Como a evidência foi obtida (e como reconferir) |
|---|---|---|---|
| 1 | `LI_PUSH_SECRET` do Vault = Edge Secret | ✅ | `ob-engine-alert` respondeu **99×200** em 24h ao cron jobid 38, que manda o header lido do Vault. Segredo divergente daria 401. Reconferir: `query_logs` em `function_edge_logs` da edge `977db1e1…`, agrupando por `response.status_code` |
| 2 | `UNIPILE_API_KEY` / `UNIPILE_DSN` (Edge Secrets) | ✅ | `unipile-push` com **181×200** em 24h e **69 `li_invite_sent`** em 48h no outbound ao vivo. Os segredos de edge são do projeto, então são os mesmos que a reação usa |
| 3 | `OPENROUTER_API_KEY` (Edge Secret) | ✅ indireto | Triagem real da `ob-eng-scan-posts` em 2026-09-10 (11×200). **A prova direta é a primeira varredura da piloto**: `llm_calls` > 0 e `llm_errors` = 0 no corpo da resposta (item 3.4) |
| 4 | `daily_react_cap` nas contas | ✅ coluna `NOT NULL default 80`; 80 em 12 contas e **5 na do Rodrigo** (piloto) | O valor por conta é decisão operacional. A suíte 001 (asserção 67) confere o default e o `NOT NULL` da coluna, não o valor de cada linha |
| 5 | Balde de leitura semeado nas contas ativas | ✅ | Nenhuma conta ativa com `read_tokens` nulo (suíte 015, R00). Conta nova precisa ser semeada (#61/#94) |
| 6 | Cron `ob_eng_tick` | ✅ | jobid **59**, `9,19,29,39,49,59 * * * *`, `succeeded` em todas as execuções conferidas |
| 7 | Cron de alertas | ✅ | jobid **38**, `*/15`, `succeeded` |
| 8 | Edges publicadas = arquivo | ✅ | `ob-engine-alert` **v7** (o número é o contador de deploys: contém as correções #92/#95 do review da 8.0, conferido trecho a trecho) · `unipile-push` v30 · `ob-eng-scan-posts` v5 |
| 9 | Funções do banco = arquivo | ✅ **18/18** | md5 do corpo normalizado (sem comentário, espaço colapsado) igual entre banco e o último `create or replace` dos arquivos `001…012` |
| 10 | Regressão de todas as suítes | ✅ | Ver README, "Rodar os testes da 10.0" — todas verdes com o **arquivo**, depois de duas correções de suíte (001 e 012) |
| 11 | Nenhuma rotina `active`, ledger intacto | ✅ antes da ativação | nenhuma rotina `active` (as reais, a piloto incluída, `paused`), 1 linha no ledger, 0 `undone`, 0 resíduo sintético. Critério de resíduo das suítes: nenhuma rotina, conta ou mercado de teste, e o número de rotinas reais igual ao do início |

```sql
-- reconferência rápida dos itens 4-7 e 11
select jsonb_build_object(
  'rotinas_ativas', (select count(*) from ob_eng_routines where status = 'active'),
  'ledger',         (select count(*) from ob_eng_actions),
  'undone',         (select count(*) from ob_eng_actions where status = 'undone' or undone_at is not null),
  'caps',           (select jsonb_agg(distinct daily_react_cap) from li_senders),
  'ativas_sem_balde', (select count(*) from li_senders where active and read_tokens is null),
  'cron', (select jsonb_agg(jsonb_build_object('jobid', jobid, 'schedule', schedule, 'active', active))
             from cron.job where jobid in (38, 59)));
```

---

## 2. O que ainda bloqueia o time de usar

**Todos fechados em 2026-09-11.** Resta só cada máquina atualizar o plugin para ver o `/engajamento`.

| # | Bloqueio | Por que importa | O que fazer |
|---|---|---|---|
| B1 | ~~O plugin 0.4.0 não está publicado.~~ **Publicado em 2026-09-11** (PR #5, merge `9007f9e` em `main`). Resta cada máquina atualizar: a instalação local ainda está no **0.3.0** | Sem a atualização, `/engajamento` não aparece para quem usa o plugin | Atualizar o marketplace `luby-outbound` e o plugin `outbound-campaigns` pelo `/plugin` em cada máquina |
| B2 | ~~O roteiro conversacional nunca foi feito por uma pessoa com a skill carregada.~~ **Feito em 2026-09-11** pelo time com a skill publicada: a conversa criou a rotina `Engagement Networking - Rodrigo - Set/26` (perfil Rodrigo Gardin) e parou antes do "sim" — a rotina segue `paused`, sem pessoas | — | — |
| B3 | ~~A edge `unipile-unreact-probe` continua publicada.~~ **Apagada em 2026-09-11** | — | — |
| B4 | A **curtida de teste viva** da 3.0 (perfil Karime Kumagai → post do Rodrigo Gardin) **fica no ar por decisão da Karime (2026-09-11)**. A rotina `_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO` segue `paused` e é o registro dela | — | Se um dia for removida: descurtir pelo perfil da Karime em `https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009/` e só então `ob_eng_stop('<id>', false, 'encerrar')`. **Não apague a rotina**: o ledger é o registro de que a curtida existiu. A suíte 015 (R18) usa essa curtida |

---

## 3. A piloto controlada

> **Ativada em 2026-09-11 às 04:35 UTC** — `Piloto engajamento - ICP3 US (Rodrigo)`, termina em 2026-09-14 04:35 UTC.
> Começou numa sexta: a janela útil é a de sexta, 9h–18h em Nova York. A rotina que o Rodrigo criou na mesma conta
> fica `paused` enquanto a piloto roda (o teto de 5 é por conta, #43).

### 3.1 Forma

A decisão é da Karime. A forma que o checklist da 10.0 pede é **"o menor teto possível e poucos leads"**:

| Decisão | Piloto | Por quê |
|---|---|---|
| Pessoas | **5**, de uma campanha LinkedIn viva do mercado da conta | pouco dano possível e dá para conferir uma a uma |
| Perfil | **1 conta**, do mesmo mercado das pessoas | sem `AVISO-MERCADO`; a janela é a da conta |
| Teto da conta | `daily_react_cap` **5** durante a piloto | o teto é global da conta (#43); 5 cobre as 5 pessoas e limita o estrago de um defeito |
| Reação | Curtir | a mais discreta |
| Duração | **3 dias** | um ciclo curto; estender é uma edição com resumo. ⚠️ Ativada numa **sexta**, 3 dias corridos dão **uma** janela útil (a janela é seg–sex): escolha feita para a piloto de 5 pessoas, sabendo disso |
| Por pessoa | **1** no total, **1** por dia | uma curtida por pessoa já prova a cadeia inteira |
| Publicações antigas | **1** | com 0 a piloto só reage a post **novo** e pode terminar sem nenhuma reação — sem provar nada. Desde 2026-09-11, **só do ano corrente** (trava de ano vigente, #122) |
| Filtro de IA | **ligado** | é a única barreira antes do ato público |

### 3.2 Passo a passo

Pela skill, ou pelas mesmas RPCs na mesma ordem — **nunca por `INSERT`/`UPDATE` à mão**. A única exceção é o
passo 0: baixar o teto da conta não tem RPC, e baixar é o gesto seguro.

```sql
-- 0) teto de piloto na conta escolhida (BAIXAR e seguro; anote o valor antigo)
update li_senders set daily_react_cap = 5 where unipile_account_id = '<CONTA>';

-- 1) criar (nasce parada)
select jsonb_pretty(ob_eng_create_routine(
  p_name := 'Piloto engajamento', p_market := '<us|br>', p_reaction_type := 'linkedin_like',
  p_duration_days := 3, p_accounts := array['<CONTA>'], p_max_per_lead := 1, p_max_per_lead_per_day := 1,
  p_screen_enabled := true, p_backfill_recent := 1, p_source_campaign_id := null,
  p_created_by := '<PESSOA RESPONSAVEL>', p_dry_run := false));

-- 2) carregar as 5 pessoas: simular, conferir, aplicar
select jsonb_pretty(ob_eng_load_targets('<ROTINA>'::uuid, array[<5 lead ids>]::uuid[], true));
select jsonb_pretty(ob_eng_load_targets('<ROTINA>'::uuid, array[<5 lead ids>]::uuid[], false));

-- 3) o resumo de seguranca (RF-16): mostrar INTEIRO e pedir o "sim"
select jsonb_pretty(ob_eng_activate('<ROTINA>'::uuid, true));

-- 4) so depois do "sim"
select jsonb_pretty(ob_eng_activate('<ROTINA>'::uuid, false));
```

⚠️ **As suítes 009, 010, 011, 012, 013, 014 e 015 recusam rodar com rotina `active`** (#60). Rode o que for
preciso **antes** de ativar, ou pause a piloto para rodar.

### 3.3 O que olhar no primeiro dia

A reação só sai com a janela **da conta** aberta: 9h–18h, seg–sex, no fuso do mercado da conta.

```sql
-- a) o tick esta andando e fazendo o que deveria
select start_time, status, return_message from cron.job_run_details
 where jobid = 59 order by start_time desc limit 6;

-- b) as chamadas as edges: status de cada disparo (pg_net guarda ~6h). ATENCAO: inclui o trafego
--    do outbound ao vivo. O que e da piloto e a resposta da unipile-push / ob-eng-scan-posts;
--    procure status fora de 200/201 e corpos com erro.
select r.id, r.status_code, left(r.content, 160) as corpo, r.created
  from net._http_response r order by r.created desc limit 20;

-- c) o que aconteceu, pelo registro (e a lista de remocao manual)
select jsonb_pretty(ob_eng_status('<ROTINA>'::uuid));

-- d) saude: falha, cobertura, teto usado
select coverage_pct, failure_pct, reactions_done, reactions_failed, posts_screened_out,
       leads_no_post, accounts_usage
  from ob_eng_health where routine_id = '<ROTINA>';

-- e) alertas abertos da rotina ou da conta
select * from ob_alert_state where alert_key like 'eng_%';
```

### 3.4 Critérios

**Para escalar** (tudo verdadeiro depois do primeiro dia útil com janela):
- nenhuma conta com aviso, restrição ou desconexão;
- `failure_pct` < 5 e nenhum `eng_error` aberto;
- toda linha `reacted` com `post_id` `urn:li:%`, `post_url` e uma conta que é (ou foi) da rotina (métrica 5.5);
- nenhuma reação fora da janela da conta nem acima do teto (métricas 5.3 e 5.4). A janela tem **15 min de
  tolerância no fim**: o tick pode decidir às 17:59 e o `pg_net` gravar a curtida minutos depois (#114);
- a primeira varredura com `llm_calls` > 0 e `llm_errors` = 0 no corpo da resposta (item 3 do checklist).

**Para parar na hora** (pausar — é o gesto seguro, e não pede confirmação):
- qualquer `eng_error` ou `eng_account_down`;
- qualquer reação em pessoa suprimida, em post reprovado ou fora da janela **além da tolerância** (métrica 5.4);
- qualquer aviso do LinkedIn no perfil.

**Depois da piloto**: devolver o `daily_react_cap` da conta ao valor anterior **só** se os critérios de
escala passaram, e registrar o resultado no README.

---

## 4. Parada de emergência

```sql
-- uma rotina (o gesto normal; registra o evento e devolve quantas reacoes ficam no ar)
select jsonb_pretty(ob_eng_stop('<ROTINA>'::uuid, false, 'pausar'));

-- se a funcao nao responder
update ob_eng_routines set status = 'paused' where id = '<ROTINA>';
-- ANOTE A HORA AGORA (select now();): o UPDATE nao grava evento de ciclo de vida, e so com
-- essa hora a metrica 5.6b consegue medir a parada efetiva.

-- o motor inteiro
select cron.unschedule('ob_eng_tick');
```

Chamadas que o `pg_net` já enfileirou ainda drenam nos minutos seguintes (#69). A última barreira é o
`unipile-push`, que reconfere rotina e alvo `active` antes de chamar o LinkedIn.

---

## 5. As métricas do PRD, medidas

Todas por rotina. `<ROTINA>` é o id. O fuso é **o da conta que reagiu** (#54).

```sql
-- 5.1 cobertura: >= 90% das pessoas com pelo menos 1 engajamento no fim da janela
select coverage_pct, coverage_reachable_pct from ob_eng_health where routine_id = '<ROTINA>';

-- 5.2 falha < 5% na rotina inteira (a META do PRD; o eng_error de 2h e outra coisa, #87)
select failure_pct from ob_eng_health where routine_id = '<ROTINA>';

-- 5.3 100% dentro do teto diario da conta (por dia, no fuso da conta; conta TODAS as rotinas)
-- ATENCAO: compara com o teto de HOJE. Rode ANTES de devolver o teto da conta ao valor normal,
-- ou troque s.daily_react_cap pelo teto que valia na piloto (5).
select a.unipile_account_id, (a.reacted_at at time zone mc.business_tz)::date as dia,
       count(*) as reacoes, s.daily_react_cap
  from ob_eng_actions a
  join li_senders s on s.unipile_account_id = a.unipile_account_id
  join li_market_config mc on mc.market = lower(s.market)
 where a.status = 'reacted'
 group by 1, 2, 4 having count(*) > s.daily_react_cap;          -- tem de voltar VAZIO

-- 5.4 100% dentro da janela comercial da conta, com 15 min de tolerancia NO FIM: o tick decide
--     com hora < hour_end (17:59) e o pg_net drena depois, entao a curtida pode ser gravada as
--     18:0x (#69, #114). O inicio nao tem tolerancia: antes de hour_start o tick nao dispara.
select a.id, a.reacted_at
  from ob_eng_actions a
  join li_senders s on s.unipile_account_id = a.unipile_account_id
  join li_market_config mc on mc.market = lower(s.market)
 where a.routine_id = '<ROTINA>' and a.status = 'reacted'
   and not ( (not mc.days_mon_fri
              or extract(dow from (a.reacted_at - interval '15 minutes') at time zone mc.business_tz) between 1 and 5)
         and extract(hour from a.reacted_at at time zone mc.business_tz) >= mc.hour_start
         and extract(hour from (a.reacted_at - interval '15 minutes') at time zone mc.business_tz) < mc.hour_end);  -- VAZIO

-- 5.5 100% das reacoes rastreadas: post_id, endereco e a conta que reagiu. A conta atribuida HOJE
--     pode ter mudado numa redistribuicao legitima (RF-12, #102); quem curtiu e a do ledger.
select count(*) filter (where a.status = 'reacted') as reacoes,
       count(*) filter (where a.status = 'reacted'
                          and (a.post_id not like 'urn:li:%' or a.post_url is null
                               or a.unipile_account_id is null)) as sem_rastro,
       count(*) filter (where a.status = 'reacted'
                          and a.unipile_account_id is distinct from t.assigned_account_id) as conta_mudou
  from ob_eng_actions a join ob_eng_targets t on t.id = a.target_id
 where a.routine_id = '<ROTINA>';          -- sem_rastro = 0; conta_mudou > 0 so apos editar as contas

-- 5.6 parada efetiva: nenhuma reacao depois de parar (tolerancia do pg_net: 15 min, #69)
-- (a) parada feita pela ob_eng_stop, que grava o evento. Confira ANTES que o evento existe:
--     sem ele esta consulta volta vazia sem ter visto pausa nenhuma.
--     select ts from ob_alert_log where alert_key in ('eng_lifecycle:paused:<ROTINA>','eng_lifecycle:stopped:<ROTINA>');
select a.id, a.reacted_at, l.ts as parou_em
  from ob_alert_log l
  join ob_eng_actions a on a.routine_id = split_part(l.alert_key, ':', 3)::uuid
 where l.alert_key in ('eng_lifecycle:paused:<ROTINA>', 'eng_lifecycle:stopped:<ROTINA>')
   and a.status = 'reacted' and a.reacted_at > l.ts + interval '15 minutes'
   and not exists (select 1 from ob_alert_log l2
                    where l2.alert_key = 'eng_lifecycle:activated:<ROTINA>' and l2.ts between l.ts and a.reacted_at);  -- VAZIO

-- (b) parada de EMERGENCIA pelo UPDATE direto (secao 4): nao grava evento; use a hora anotada
select a.id, a.reacted_at from ob_eng_actions a
 where a.routine_id = '<ROTINA>' and a.status = 'reacted'
   and a.reacted_at > timestamptz '<HORA DA PAUSA>' + interval '15 minutes';                   -- VAZIO
```

A "0 contas bloqueadas" do PRD não tem consulta: é observação do perfil no LinkedIn, e o
`eng_account_down` avisa a desconexão.

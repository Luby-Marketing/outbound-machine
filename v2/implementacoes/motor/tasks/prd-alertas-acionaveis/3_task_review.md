# Review: Task 3.0 - Fonte `email`: bounce da conta Resend e por categoria; fim do vigia e das travas

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 3_task.md
**Status**: APROVADO COM AJUSTES

## Resumo

A 3.0 está no ar e faz o que a tarefa pede. O detector `ob_email_health_alerts` mede a conta Resend e o bounce por
campanha, separando inválido de bloqueio. A histerese abre e sobe nos limites exatos da Karime e só desce ou fecha
abaixo de `limite − banda`. O vigia e as 4 travas saíram do agendamento na mesma migração, antes da limpeza do estado
do vigia. O que está no banco é o que está no repo, byte a byte. A suíte passa sobre os bytes do arquivo, os 29
mutantes morrem e as 8 rodadas reais desde 09:00 deram 200, com as 2 aberturas do ICP B e nenhuma repetição.

Nada da 3.0 está quebrado. Os ajustes:

- **Alto (A1), anterior à 3.0 mas dentro do que ela aposentou.** `ob_bounce_guard_since` é `SECURITY DEFINER`,
  **executável por `anon` e `authenticated`**, e pausa campanha ativa. Ficou sem nenhum chamador, então revogar não
  custa nada. É a única função `ob_*` do schema nessas condições.
- **Médio (M1, M2).**
  - A prova de que "a limpeza não postou nada" cita `posted_at` nulo. Essa prova é vazia: o v2 nunca grava
    `posted_at`, e as 2 aberturas das 09:00, que foram postadas, também estão com `posted_at` nulo. O fato é
    verdadeiro, e eu o provei por outro caminho.
  - Falta ao v2 um registro positivo de "postado". Por isso a consulta de volume do runbook, que vai medir a meta
    de 4 mensagens por dia útil na 7.0, conta hoje 12 mensagens que nunca foram ao canal.
- **Médio (M3).** O repo da Talent Pool ainda manda "re-armar o since do guard" (trava 62) ao retomar a campanha de
  e-mail.
- **Decisão da Karime (M4).** A campanha que as travas mais pararam, a Talent Pool US (email), nunca chega a 200
  envios em 7 dias. Desde o go-live, o máximo foi 166. Com a 3.0, ela fica sem medida por campanha.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = declarado | `md5(prosrc)` no `pg_proc` | `ob_email_bounce_limites` `47570cd3`, `ob_alert_nivel_banda` `5085b8a4`, `ob_email_envios_bounces` `a5b9c401`, `ob_alert_num_texto` `7ea85e8c`, `ob_email_health_alerts` `bae4211d`, `ob_alert_motivo` `e8b32cf4`, `ob_alert_reconcile_v2` `10357d91`: iguais. `ob_bounce_watch` `3c31f867`, `ob_bounce_guard` `6c175997`, `ob_bounce_guard_since` `c2e3276c`: intocados |
| Espelho = migrações | `statements[1]` de `20261106081735` e `20261106085017` × trechos do `.sql` (LF) | `0577184e…` (23.176) e `71bafa3a…` (9.722), iguais aos trechos 1 e 2. Cada migração tem 1 statement |
| Patch do reconcile mudou só a linha `[fonte email]` (ponto 6) | prova reversa: `md5(replace(prosrc_vivo, <bloco novo>, <linha da 2.0>))` | o bloco novo aparece 1 vez, e a troca reversa dá `f3ba30acb4d60cd6a94b39d5d63b17d9`, o corpo da 2.0. Nada mais mudou |
| Demais funções da 2.0 | md5 vivo × P01 de `alertas_02_reconcile_v2.test.sql` | `_aplicar` `f6338b6f`, `desfazer` `f40e0689`, `digest` `d4773d05`, status visto `58b50414`, claim `f86af2ae`, unclaim `9047a52d`, wrappers `7730e9fe`/`112b2518`, régua `cec5ad5c`, idade `eb90d2bc`: todos iguais ao esperado da 2.0. As migrações da 3.0 só recriam `ob_alert_motivo` e `ob_alert_reconcile_v2`; o resto é `comment on` |
| Atributos e grants (ponto 4) | `pg_proc.proacl`, `proconfig`, `prosecdef` | as 5 novas têm `{postgres=X, service_role=X}`. `search_path` fixo (`public` nas duas `SECURITY DEFINER` que leem tabela, `""` nas três puras). Wrapper `ob_alert_reconcile_email` com `statement_timeout=30s`. **Exceção fora da 3.0: A1** |
| Crons e limpeza | `cron.job`, `cron.job_run_details` | 48/49/51/52/62 ausentes; 38 e 80 ativos (cron 38 com `timeout_milliseconds := 60000`). Últimas execuções das 5: 08:05 (travas) e 08:10 (vigia). **Nenhuma depois de 08:50.** 0 linhas `ob_bounce_watch` em `ob_alert_state`; 12 `recover`/`encerrado` às 08:50:17 |
| Suíte | envelope `do $wrap$ … execute v_src … md5(v_src)` com o arquivo inteiro, numa janela permitida (10:47 UTC) | `[REVISOR ARQUIVO md5=950ed5a9ec94592c993fe8e30ad29f1f bytes=58765] PLACAR {"ok": true, "modo": "pos", "asserts": 65, "passaram": 65, "falhas": [], "ms": 10248}`. O md5 é o do meu `tr -d '\r' \| md5sum` |
| Mutantes | `query_logs` (`postgres_logs`, `MUTANTES a03`, `MUTANTE a03 {`) | dois lotes (09:38 e 09:50) com `suite_md5=950ed5a9…`, `vivos=0`, M0 65/65 nos dois. **29 avisos `"morto": true`, 0 `false`, 0 `erro`** |
| Rodadas reais | `net._http_response.content` e `edge_logs` | 08:45 → 10:45, 9 rodadas, todas 200. Às 09:00, `email.transitions_posted` = as 2 aberturas do ICP B; nas outras, 0 transições. Fonte `email`: 1,07 · **4,84** · 1,10 · 0,58 · 1,39 · 1,71 · 0,51 · 1,17 s. `engine` de 5,0 a 16,5 s |
| Estado agora | `ob_alert_state` | só as 2 chaves do ICP B, `warn`, `nivel_avisado=1`, `last_seen_at` 10:30 |
| Detector agora | `ob_email_health_alerts()` às 10:52 | ICP B: inválido 2,65% (18 de 680) e bloqueio 1,18% (8 de 680). Conta 2,86% (151 de 5.276). Sem Porte: inválido 1,75%, bloqueio 0,72% (4.011 envios). Mesmo quadro do ensaio |
| Reprodução de 30 dias (amostra) | `ob_email_health_alerts(t, estado)` em 6 instantes de 20–23/10 | 20/10 18:30 nada; **18:45 🟡 3,01%** (152 de 5.057); 21/10 18:15 🟡 3,48%; **18:30 🔴 3,52%**; 22/10 17:00 4,03%; 23/10 10:00 4,10%. Bate com o declarado |
| Bordas e permanência (ponto 3) | sonda própria em transação desfeita (fixture em 2032, `_aplicar` e `ob_alert_desfazer` de verdade) | ver *Respostas aos pontos*, ponto 3: 9 de 9 como esperado |
| LGPD | regex de endereço sobre `title`/`detail` das chaves `email` | 6 endereços, os 6 em `email_senders` (caixas da Luby), 0 de lead |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_03_fonte_email_bounce.sql` (espelho das 2 migrações) | ✅ OK | B2 (texto de borda) |
| `motor/alertas_03_fonte_email_bounce.test.sql` (65) | ⚠️ Problemas | M1 (R08 meio vazia), B4 |
| `motor/alertas_03_fonte_email_bounce.mutantes.sql` / `.py` (29) | ✅ OK | 0 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ⚠️ Problemas | M1 (linha 143), M2 (consulta de volume, 436–443), B3 (rollback do vigia, 225–226) |
| `v2/implementacoes/INDEX.md` | ✅ OK | 0 (registra a 3.0, o índice fora de migração e o desligamento) |
| `motor/tasks/prd-alertas-acionaveis/3_task.md` | ⚠️ Problemas | M1 (linha 219), M4 (linha 154 não diz a consequência) |
| Banco: `ob_bounce_guard_since` (não é da 3.0) | ❌ Segurança | A1 |
| Repo `talent_pool`: `CLAUDE.md`, `RUNBOOK-talent-pool-live.md` | ⚠️ Desatualizado | M3 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Nada da 3.0 quebra o envio, nada vaza dado de lead e o rollback está descrito.

### 🟠 Problemas Altos

**A1. `ob_bounce_guard_since` pausa campanha e é executável por `anon` e `authenticated`.** Banco,
`public.ob_bounce_guard_since(uuid, timestamptz, numeric, integer)`. É anterior à 3.0, mas a 3.0 decidiu deixá-la no
banco "intocada, sem agendamento".

A prova:
- `proacl` = `{=X/postgres, postgres=X, anon=X, authenticated=X, service_role=X}`;
- `prosecdef = true`;
- `has_function_privilege('anon', …, 'execute') = true`.

O corpo faz `UPDATE public.ob_campaigns SET status='paused'` quando a taxa desde `p_since` passa de
`p_threshold_pct` e a campanha está ativa. Os três parâmetros vêm de quem chama. Pelo padrão do Supabase, o schema
`public` sai como RPC do PostgREST. Então quem tiver a chave `anon` (que é pública por natureza) e o id de uma
campanha consegue pausar campanha viva de e-mail.

Também conferi:
- **é a única** função `ob_*` `SECURITY DEFINER` executável por `anon`;
- **nada a chama** desde 08:50: nenhum `cron.job` e nenhuma outra função citam `ob_bounce_guard`;
- `ob_bounce_guard` e `ob_bounce_watch` estão só com `service_role`.

Correção (custo zero: o único chamador legítimo era o cron 62, que rodava como `postgres`, e o rollback do runbook
também roda como `postgres`):

```sql
do $guarda$
begin
  if (select md5(prosrc) from pg_proc
       where oid = to_regprocedure('public.ob_bounce_guard_since(uuid,timestamptz,numeric,integer)'))
     is distinct from 'c2e3276c31cc775b848db2ea16f77eb6' then
    raise exception 'ob_bounce_guard_since mudou desde a review de 06/11; conferir antes';
  end if;
end $guarda$;
revoke all on function public.ob_bounce_guard_since(uuid, timestamptz, numeric, integer) from public, anon, authenticated;
grant execute on function public.ob_bounce_guard_since(uuid, timestamptz, numeric, integer) to service_role;
```

Junto, uma asserção na suíte (P02 estendida às 3 funções aposentadas). O md5 do corpo não muda, então a P07 segue
igual. **O executor pode aplicar.** Avisar a Karime: é mudança de segurança em produção, mas não muda nada do que
roda.

### 🟡 Problemas Médios

**M1. A prova de "a limpeza não postou nada" é `posted_at` nulo, e `posted_at` é nulo também no que foi postado.**
Onde:
- `3_task.md:219`;
- runbook linha 143 ("12 fechamentos `encerrado` com `posted_at` nulo");
- a R08 da suíte (`.test.sql:679-684`, `l.posted_at is not null` deve dar 0).

O reconcile v2 e a edge v18 nunca gravam `posted_at`. As linhas 9378 e 9379 (as 2 aberturas do ICP B às 09:00)
estão com `posted_at` nulo, e foram postadas: o corpo da resposta da edge em `net._http_response` (id 326116) traz
`"posted":2,"discord_status":204,"transitions_posted":[…bounce_bloqueio…, …bounce_invalido…]`. O próprio runbook
(linha 390) já diz que `posted_at` só significa algo para as linhas do disparo único. A parte `posted_at` da R08 é
sempre verdadeira e não pega nada.

O fato está certo. Provei por quatro caminhos que não dependem de `posted_at`:
1. a migração `alertas_03b` aborta se a limpeza devolver alguma transição com `notify` (`$limpa$`, `v_avisa > 0`).
   Ela commitou, então foram 0;
2. a limpeza foi SQL dentro da migração. O retorno não foi a ninguém, e a edge só chama `engine` e `email`
   (`FONTES` em `index.ts:157-160`);
3. o vigia, que postava sozinho, não rodou depois de 08:50: `cron.job_run_details`, última execução do 51 às 08:10;
4. a primeira rodada depois da limpeza (09:00) postou só as 2 chaves `email`, nenhuma `bounce_watch:*`.

Correção (executor):
- trocar a frase em `3_task.md` e no runbook por esses quatro fatos;
- na R08, tirar o `posted_at is not null` e deixar o que ela prova de verdade: ≥ 12 `recover`/`encerrado` com o motivo
  do vigia;
- se quiser uma asserção de "sem mensagem", ela é a `notify` do retorno, que a 2.0 já cobre.

**M2. O v2 não deixa registro positivo de "postado", e a consulta de volume do runbook conta mensagens que não
saíram.** Runbook, linhas 436–443 (*Mensagens por dia e família*, a régua da meta de 4 por dia útil que a 7.0 vai
usar).

A consulta filtra `transition in ('open','escalate','recover') and discord_recusou_em is null`, sem filtrar a
fonte. Hoje ela conta os **12 `recover` de `source='ob_bounce_watch'`** (06/11 08:50, `notify=false`, nunca foram ao
canal) como 12 mensagens do dia. Vai contar de novo na limpeza do warm-up (6.0), e conta qualquer transição de chave
`notify=false`.

E há um caso que nenhuma consulta resolve hoje. A edge cai, ou estoura o tempo, depois de o reconcile commitar e
antes do Discord responder. A transição fica no log, sem `discord_recusou_em` e sem mensagem no canal, e não se
distingue de uma postada. A única prova do que saiu é `transitions_posted` em `net._http_response`, que o pg_net
guarda por **6 h**.

Correção:
- **agora (executor, 1 linha):** acrescentar `and source in ('engine', 'email')` à consulta do runbook;
- **na 7.0 ou numa tarefa da edge (executor; o orquestrador escolhe a tarefa):** a edge marca o que o Discord
  aceitou, com uma RPC no molde do `ob_alert_desfazer`. Aí a régua de volume e a prova do M1 passam a ser
  `posted_at is not null`. A coluna já existe.

  ```sql
  -- chamada pela edge depois do 2xx, com transitions_posted
  update ob_alert_log l set posted_at = now()
   where l.id = (select max(x.id) from ob_alert_log x
                  where x.alert_key = r.alert_key and x.transition = r.transition
                    and x.posted_at is null and x.discord_recusou_em is null);
  ```

**M3. O repo da Talent Pool ainda trata a trava 62 como ativa e manda re-armá-la.**
- `C:/dev/Tasks/talent_pool/CLAUDE.md:36-37` ("guard re-armado com since = retomada"; "**Se pausar de novo […]
  re-arme o since do guard**");
- `:44-45` ("Bounce guard: jobid 62 roda `ob_bounce_guard_since` […] re-armar ao retomar");
- `RUNBOOK-talent-pool-live.md:35` ("`ob_bounce_guard_tp_email` (jobid 62 […] — re-armar o since ao retomar)").

O `CLAUDE.md` da raiz manda ler esse runbook antes de mexer na campanha. Quem seguir a instrução hoje recebe erro
(o job 62 não existe) ou, pior, recria a trava, que pausa sozinha, contra a decisão de 05/11.

Correção: uma nota datada nos dois arquivos, com três pontos:
- a trava 62 saiu em 06/11 (motor, tarefa 3.0);
- o bounce da campanha passou a ser aviso (`bounce_invalido:` / `bounce_bloqueio:47930768…`), sem pausa;
- não re-armar.

**O executor pode redigir.** O commit e o PR no outro repo são gesto da Karime.

**M4. Campanha de volume baixo fica sem medida de bounce por campanha. A Talent Pool US (email) é a principal.**
**Decisão da Karime.** `3_task.md:154` registra "3 envios em 7 dias (< 200)" sem dizer a consequência.

O que medi em `email_outbox` (só envios, sem endereço):
- desde o go-live (15/09), a campanha **nunca passou de 166 envios em 7 dias**;
- por semana: 109 · 48 · 112 · 37 · 157 · 50 · 3;
- o loader dela tem teto de 25 por dia.

É a campanha que a trava 62 pausou 3 vezes, com mínimo de 100 envios desde uma data (5,36% em 112 na última). Com o
mínimo de 200 em 7 dias, ela, e a "Talent Pool US — E-mail Giovanna" (92 envios na semana), **nunca** abre aviso por
campanha. O único aviso que a cobre é o da conta.

O executor seguiu a decisão de 05/11 ("7 dias, ≥ 200 envios"). O que falta é a Karime saber que é isso que a decisão
faz. Opções:
- (a) **aceitar**: a conta cobre o risco caro, e a 4.0 suprime o domínio morto;
- (b) para campanha abaixo de 200 envios em 7 dias, medir os **últimos 200 envios**, qualquer que seja a janela. É
  uma família a mais no mesmo detector;
- (c) baixar o mínimo só para inválido (ex.: 100), com a banda calibrada de novo.

Recomendo (a) agora e (b) se a Talent Pool voltar a crescer.

### 🟢 Problemas Minor

**B1. Custo: 1 de 8 rodadas acima de 2 s (critério `[~]`).** Risco real baixo. Ponto 5.

Os números:
- 4,84 s às 09:15, antes do índice;
- depois dele, 1,39 · 1,71 · 0,51 · 1,17 s;
- `pg_stat_statements`: 22 chamadas, média 573 ms, máximo 4,8 s.

Por que o risco é baixo:
- o wrapper tem 30 s próprios. O PostgREST aplica o `statement_timeout` da função, e isso foi provado na 2.0 com
  chamadas de 10–16 s;
- a fonte roda isolada, depois da `engine`. Se estourar, a rodada da fonte volta inteira e a seguinte reavalia: o
  aviso atrasa 15 min, nada se perde;
- o pg_net espera 60 s, e a edge somou ~18 s no pior caso;
- quem está perto de 30 s é a `engine` (16,5 s às 10:45), não a `email`.

Sobre a saída que o executor propôs (índice novo em `email_outbox (sent_at) include (…)` e outbox restrito a ± 1 dia):
- `email_outbox` já tem **13 índices**, com duplicatas: 3 sobre `message_id_header` e 2 sobre `resend_email_id`. Um
  14º pesa em toda escrita do envio;
- já existe `idx_email_outbox_sender_day (sender_id, sent_at) where sent_at is not null`. Uma leitura em faixa por
  caixa (`o.sender_id = any(<caixas>) and o.sent_at >= p_desde - interval '1 day' and o.sent_at < p_ate + interval '1 day'`)
  provavelmente dá a mesma leitura contígua **sem índice novo**. A confirmar com `EXPLAIN (analyze, buffers)` a frio;
- os ± 1 dia mudam a junção: um `email.sent` cujo outbox tenha `sent_at` nulo ou fora da faixa vira "fora do motor".
  Antes de trocar, provar paridade: mesmos envios por campanha nos 30 dias, função atual × nova.

Recomendação: não mexer agora; medir 2 semanas pelo `origin_time` (7.0). Se o p95 passar de 2 s, fazer a versão sem
índice novo, com a prova de paridade. Se a Karime aceitar "≤ 2 s no p95, sem falha por tempo", o critério fecha
assim.

**B2. Texto de borda da conta ("acima de").** `alertas_03_fonte_email_bounce.sql:342-347`. Na conta, que é estrita,
a ação **permanece** com taxa > 3,0% e volta para atenção **em** 3,00%. O aviso **permanece** com taxa > 2,5% e
fecha **em** 2,50%. O texto diz "Volta para atenção abaixo de 3%; fecha abaixo de 2,5%". Na borda exata, quem lê vê
"3,00%" em atenção depois de ler "abaixo de 3%". Nas famílias "a partir de", o texto está exato (conferido na sonda:
2,25% / 1,25%). Correção (executor): para `estrito`, "Volta para atenção em 3% ou menos; fecha em 2,5% ou menos".
Ou aceitar, já que o caso exato tem chance desprezível.

**B3. O rollback do vigia no runbook não avisa da enxurrada.** Runbook, linhas 225–226. O estado do vigia foi
limpo, e ele usa `last_seen_at` como trava de repetição. Reagendá-lo faz a primeira rodada postar **todas** as
campanhas ativas acima de 2% na vida inteira: pelo ensaio, 6 a 9 mensagens de uma vez. É o B5 da 2.0 ao contrário.
Correção (executor): uma linha de aviso junto do `cron.schedule`.

**B4. A suíte não cobre o desfazer de uma escalada recusada com a histerese.** A interação funciona (sonda,
ponto 3): escalada, depois `ob_alert_desfazer`, depois `warn/1`, depois escalada de novo com `notify` no ciclo
seguinte. Mas nenhuma asserção da 3.0 a fixa. Um mutante que fizesse o detector ler `nivel_avisado` em vez de
`severity` como "antes" provavelmente passaria: pela leitura das asserções, nenhuma tem uma chave em `warn/2` com a
taxa entre 2,25% e 3%. Não rodei esse mutante. Correção (executor): uma R09 com esses 4 passos e o mutante correspondente.

**B5. A suíte da 2.0 deixou de passar na P01, como esperado, e isso não está registrado.**
`alertas_02_reconcile_v2.test.sql:124-126` espera `ob_alert_motivo=b0b1276f…` e `ob_alert_reconcile_v2=f3ba30ac…`.
As próximas tarefas (4.0, 5.0, 6.0) vão mexer no mesmo reconcile e precisam de uma régua de regressão que rode.
Correção (executor):
- atualizar o esperado da P01 da 2.0 para `e8b32cf4…`/`10357d91…`;
- rodar a 2.0 uma vez para confirmar que as outras 126 seguem com a fonte `email` viva;
- ou anotar no runbook que, desde 06/11 08:50, a 3.0 é a suíte dessas duas funções.

**B6. Notas no presente sobre o vigia e as travas.** `engajamento/CLAUDE.md:293` e `engajamento/README.md:712/1243`
dizem que `ob_bounce_watch`/`ob_bounce_guard` "gravam" em `ob_alert_log`. As linhas antigas existem, mas ninguém mais
grava. Correção (executor, opcional): "(até 06/11/2026)".

## Respostas aos pontos do orquestrador

1. **Prova de "não postou nada"**:
   - a prova citada é vazia; a correta é a do M1;
   - sim, falta um registro de "postado" no v2 (M2);
   - a limpeza chamada em SQL não passa pela edge: é por isso que não postou. Mas isso se prova pela guarda da
     migração e pela lista `FONTES` da edge, não por `posted_at`.
2. **LGPD e caixas**:
   - aceitável, mas é decisão da Karime, porque a regra de privacidade é dela (ver *Decisões*);
   - o texto da tarefa ("domínio de caixa de envio […] pode aparecer") é mais estreito que o RF-09 ("as caixas de
     envio que mais contribuem");
   - o que conferi:
     - nenhum endereço de lead aparece: os 6 endereços dos textos vivos são caixas de `email_senders`;
     - 36 das 52 caixas têm o formato nome.sobrenome;
     - só o domínio não serve: são 6 domínios, 5 deles com várias caixas, e ele juntaria caixas boas e ruins;
     - o precedente no canal é parcial: o `sender_stuck` posta o **nome de exibição** da caixa
       (`ob_sender_health.sender`, sem `@` nas 52), e o endereço só vai na chave, que o embed não mostra;
     - uma saída do meio é a parte antes do `@` com o domínio abreviado, ou o `display_name`, que já é usado. Mas
       a parte antes do `@` também é nome de pessoa;
   - recomendação: manter o endereço e registrar no PRD ("Privacidade: … e caixa de envio da Luby podem aparecer").
3. **Texto e banda.** Sonda própria, transação desfeita, fixture inválido com 200 envios e `_aplicar` +
   `ob_alert_desfazer` de verdade:

   | Instante | Taxa | Resultado | Conforme |
   |---|---|---|---|
   | T0 | 2,00% | `open` `warn` (notify) | ✅ |
   | T0+15 | 3,00% | `escalate` `error` (notify), estado `error/2` | ✅ |
   | desfazer da escalada | — | `escaladas=1`, log marcado, estado `warn/1` | ✅ |
   | T0+15 de novo | 3,00% | **`escalate` `error` (notify) outra vez**: a escalada recusada sai no ciclo seguinte | ✅ |
   | T0+30 | 2,50% | fica `error/2`; detalhe "Volta para atenção abaixo de 2,25%; fecha abaixo de 1,25%." | ✅ |
   | T0+45 | 2,00% | `deescalate` sem mensagem, estado `warn/2`; detalhe "O aviso fecha abaixo de 1,25%." | ✅ |
   | +1 dia | 0 envios | `recover` ⚪ `encerrado`: "Menos de 200 envios nos últimos 7 dias (0): a taxa deixou de ser medida." | ✅ |
   | log | — | `open, escalate (marcada), escalate, deescalate, recover` | ✅ |

   - **campanha fora de `active`**: a R06 da suíte mostra ⚪ "A campanha foi pausada; …". O detector filtra pelo
     status e o motivo confere o mesmo status, no mesmo `now()`;
   - **estado limpo**: o único caminho fora de SQL manual é o `desfazer` de uma abertura recusada. Sem estado, o
     detector volta aos limites exatos. Na banda (entre `limite − banda` e o limite), a chave some sem mensagem; acima
     do limite, reabre com 🟡 novo. Os dois estão certos;
   - a única imprecisão de texto é a borda da conta (B2).
4. **Superfície de `p_abertos`/`p_status`**: sem risco.
   - Só `postgres` e `service_role` executam, e `service_role` já escreve `ob_alert_state` direto;
   - a função é `stable` e não escreve;
   - o reconcile a chama sempre com `now()` e os dois nulos (`10357d91`), então ninguém de fora injeta estado no
     reconcile real;
   - não há SQL dinâmico;
   - o furo de superfície que existe é o A1.
5. **Custo**: B1.
   - risco real baixo, com 30 s de teto e fonte isolada;
   - a proposta do executor deveria começar sem índice novo;
   - o critério de ≤ 2 s precisa ou da medição de 2 semanas ou de virar "p95".
6. **Patch do reconcile**: só a linha `[fonte email]` mudou (prova reversa). As outras 10 funções da 2.0 têm o md5
   que a suíte da 2.0 espera.
7. **Runbook e documentos**:
   - o runbook descreve o vigia e as travas como histórico, com agenda, comando e efeito de cada job, e os comandos
     de reagendar;
   - o `INDEX.md` marca 🗑️ FORA desde 06/11 08:50;
   - faltam: o repo da Talent Pool (M3), o aviso do rollback (B3) e duas notas no presente (B6).

## Decisões da Karime (separadas do que o executor faz sozinho)

| # | Decisão | Recomendação |
|---|---|---|
| K1 (M4) | Campanha abaixo de 200 envios em 7 dias (Talent Pool US email, Giovanna) fica sem aviso por campanha | (a) aceitar agora; (b) "últimos 200 envios" se a Talent Pool crescer |
| K2 (ponto 2) | Caixa de envio pelo endereço completo no Discord | manter o endereço e escrever a regra no PRD |
| K3 (ponto 5, opcional) | Critério de custo: ≤ 2 s em toda rodada ou ≤ 2 s no p95 sem falha por tempo | p95; reescrever a leitura do outbox só se as 2 semanas da 7.0 passarem de 2 s |
| K4 (critério herdado) | Sem Porte não abre (inválido 1,75%) porque a 1.0 passou o `5.4.31x` e o *hop count* para "outro" | manter a 1.0: o review dela mostrou que `5.4.31x` é entregue antes e depois |
| — | Commit/PR da nota no repo `talent_pool` (M3) | gesto dela |

## O que o executor corrige sozinho

1. **A1:** revogar `ob_bounce_guard_since` de `public`/`anon`/`authenticated`, com guarda de md5 e asserção. Avisar a
   Karime.
2. **M2 (agora):** `and source in ('engine', 'email')` na consulta de volume do runbook.
3. **M1:** trocar a prova por `posted_at` no `3_task.md:219`, no runbook (linha 143) e na R08.
4. **M3:** redigir a nota datada para `talent_pool/CLAUDE.md` e `RUNBOOK-talent-pool-live.md`.
5. **B3, B2, B6:** aviso no rollback do vigia, texto de borda da conta e notas no presente.
6. **B4, B5:** asserção e mutante do desfazer; P01 da suíte 2.0 atualizada (ou anotada como superada).
7. **M2 (depois, tarefa a escolher):** a edge passa a gravar `posted_at` no que o Discord aceitou.

## ✅ Destaques Positivos

- **Deploy em dois tempos, com o ensaio no meio.** As 5 funções subiram inertes às 08:17. O ensaio, a reprodução e a
  suíte no modo pré rodaram sobre elas, e só às 08:50 a fonte foi ligada. O modo pré da suíte executa o texto da
  segunda migração dentro da transação, crons incluídos, e volta tudo. É um ensaio sem gravar de verdade.
- **Ordem B5 respeitada e travada no código:**
  - `cron.unschedule` dos 5 antes da limpeza;
  - a própria migração aborta se sobrar estado do vigia, se a limpeza devolver `notify` ou se algum job continuar.
- **Histerese no lugar certo.** O detector, sem estado, lê só a própria fonte. Os limites ficam numa função única,
  que o detector, o motivo e a suíte leem. A banda foi escolhida por varredura (0 / 0,25 / 0,5 / 0,75 / 1,0) com
  meta pré-definida, e a banda de volume foi testada e descartada com motivo.
- **Patches âncora-aborta com md5 antes e depois**, e a prova reversa fecha: só a linha `[fonte email]` mudou.
- **Fechamento honesto:**
  - 🟢 só com a taxa medida agora abaixo do limite e 200+ envios;
  - "menos de 200 envios" e "campanha pausada" saem como ⚪;
  - o `else` do motivo é "sem prova de solução", nunca "resolvido".
- **Suíte e mutantes fortes:**
  - fixtures no futuro (2031), onde a conta medida é só da fixture;
  - a M11 confere a conta por contagem direta de `email_events`, sem a junção da função;
  - 29 mutantes, cada um morto pela asserção nomeada;
  - o B1 vivo da 1ª rodada levou à E03 afiada, que prova que a recusa vem da própria função;
  - os lotes contornam o corte de 120 s.
- **Mensagens no padrão do PRD:**
  - número e limite na primeira linha;
  - "O que fazer" diferente para inválido (lista) e bloqueio (conteúdo e reputação);
  - "O sistema não pausa nada sozinho";
  - nenhum jargão;
  - em qual taxa o aviso fecha.
- **Registro do que ficou fora de migração.** O índice `CONCURRENTLY` tem o motivo, o tamanho, a medida e o comando
  de desfazer, no espelho, no runbook e no `INDEX.md`.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (CLAUDE.md: MCP, dry-run, espelho honesto, sem `catch` vazio) | ✅ |
| SQL/Postgres (search_path fixo, grants mínimos, sem DROP, âncora-aborta, `materialized` onde precisa) | ⚠️ (A1, herdado) |
| REST/HTTP (RPC da edge, timeout próprio, supabase-js com `error` conferido) | ✅ |
| Logging/auditoria (`ob_alert_log` com motivo; registro do que foi postado) | ⚠️ (M1, M2) |
| Regra de linguagem com o usuário (pt-BR, sem jargão, ação explícita) | ✅ |
| LGPD (nenhum lead nos textos) | ✅ (caixa da Luby: K2) |
| Testes (suíte 65/65 sobre o arquivo, 29/29 mutantes, rodadas reais) | ✅ (B4, B5) |

## Recomendações

1. Revogar o `EXECUTE` de `anon`/`authenticated` em `ob_bounce_guard_since` hoje (A1).
2. Corrigir a régua de volume (`source in ('engine','email')`) antes de qualquer contagem da 7.0 (M2), e trocar a
   prova por `posted_at` nos documentos e na R08 (M1).
3. Pôr a nota da trava 62 no repo da Talent Pool (M3), antes de a próxima pausa da campanha fazer alguém re-armar a
   trava.
4. Levar K1 a K3 à Karime numa mensagem só: Talent Pool sem medida por campanha, caixa no Discord e critério de custo.
5. Gravar `posted_at` pela edge quando o Discord aceitar (M2, numa tarefa da edge ou na 7.0).
6. B2–B6 quando houver a próxima mexida nestes arquivos.

## Veredito

**APROVADO COM AJUSTES.** O que a 3.0 publicou está correto e conferido:
- o detector, a histerese, os motivos, a ligação ao reconcile, o desligamento e a limpeza;
- o espelho igual às migrações;
- a suíte 65/65 sobre os bytes do arquivo e 29 de 29 mutantes;
- 8 rodadas reais com a fonte ligada, de 09:00 a 10:45, sem repetição.

Nada precisa ser desfeito. Fazer antes de seguir para a 4.0:
- revogar o `EXECUTE` de `anon`/`authenticated` em `ob_bounce_guard_since` (A1);
- corrigir a consulta de volume (M2, parte 1);
- trocar a prova da limpeza (M1).

Fazer em seguida: a nota da Talent Pool (M3). As decisões K1–K3 não bloqueiam e vão para a Karime.

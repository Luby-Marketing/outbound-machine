# Review: Task 2.0 - Reconcile v2 e edge v18 (escalada, fechamento com motivo, disparo único e resumo diário)

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 2_task.md
**Status**: APROVADO COM AJUSTES

## Resumo

A tarefa entregou o reconcile v2 e a edge v18 sem `DROP` e sem tocar no que existia. O que está no ar é o que está
no repo, byte a byte: as 11 funções, as 2 migrações e a edge (plataforma 20). O rollback para a v17 foi testado em
produção, e os `function_edge_logs` mostram as versões 17 → 18 → 19 → 20.

Eu mesmo rodei:
- a suíte, pelos bytes do arquivo: **101/101**, md5 `50c1bc2a…`, zero resíduo;
- o harness da edge: **50/50**, e os mutantes: **17/17**;
- um ensaio v1 × v2 às 06:31: **0 × 0** transições e o mesmo estado.

Os 35 mutantes SQL estão no log do Postgres, todos mortos. Grants, `proconfig`, o segredo do cron vindo do Vault e a
LGPD estão corretos. A concorrência entre duas rodadas v2, e entre v1 e v2, não duplica transição.

Nada está quebrado em produção hoje. Os ajustes são de comportamento:

- **Alto (A1).** Sem histerese, o "sem repetição" do PRD (RF-08 e RF-30) não se cumpre quando a severidade oscila.
  A própria suíte trata a repetição como certa (R10). Hoje nenhuma chave do detector muda de nível, então isso só
  aparece a partir da 3.0. Precisa ser corrigido **antes** da 3.0.
- **Médio, com hora marcada (M1).** O primeiro resumo real sai **hoje às 12:00 UTC**. Pelo `ob_alert_digest(3)`
  das 06:20, ele terá 10 itens, e 9 são do vigia antigo: "Bounce 2.40% em Teste Wagner Signals · aberto há 65
  dias", de uma campanha que não envia desde 02/10. É o ruído que o PRD quer tirar do canal, e o vigia já repete
  esses itens duas vezes por dia.
- **Médio (M2 e M3).** Dois motivos de fechamento podem dizer algo falso:
  - "a fila terminou" quando, na verdade, a fila foi para `paused_sender`. Há um caso real com 205 pessoas
    paradas;
  - "🟢 Resolvido" em famílias cuja condição some porque a janela fechou ou porque ninguém tentou de novo
    (`webhook_silent:unipile`, `li_account_down`, `eng_error`…). Essa é uma lacuna da techspec, não um erro do
    executor.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = espelho (funções) | `md5(prosrc)` no ar × o texto entre `$fn$` do `.sql` (LF, sem CRLF) | 11 de 11 iguais. `ob_alert_motivo` `f467f65e…`, `_aplicar` `ddbd4db1…`, `ob_alert_reconcile_v2` `f3ba30ac…`, `ob_alert_digest` `6fd98711…` etc. |
| Publicado = espelho (migrações) | `supabase_migrations.schema_migrations.statements` × os trechos 1 e 2 do `.sql` | `20261106042832` `e21f34fa…` (34.180 chars) = trecho 1; `20261106051732` `9b631397…` (1.110) = trecho 2 |
| Atributos | `pg_proc` | Wrappers `{search_path=public, statement_timeout=30s}`, secdef. Réguas `immutable`, `search_path=""`, sem secdef. ACL das 11 funções: `{postgres=X/postgres,service_role=X/postgres}` |
| Funções do rollback | `md5(prosrc)` | `ob_alert_reconcile` `7f28879…`, `ob_engine_alert_reconcile` `d6d6b515…`, `ob_engine_alerts` `e3d4dba6…`, claim/unclaim/notifiable antigos: todos intactos |
| Edge | `get_edge_function` × `index.ts` | Versão 20, `verify_jwt=false`. Li os dois textos inteiros e não achei diferença; o MCP não dá md5, que vem da CLI do executor (`49607951…`). As respostas das rodadas (chaves `fontes`/`oneshot`, 137 bytes) são as da v18 |
| v17 de rollback | `diff` × `fase2/ob-engine-alert.index.ts` do `HEAD` (sem CRLF) | Idêntico (`90f1e08d…`). A plataforma 19 (05:15) respondeu no formato da v17 (`lifecycle`, 109 bytes, igual às 03:30–04:45 na 17) |
| Cron 80 | `cron.job` | `0 12 * * 1-5`, `postgres`, `{"mode":"digest"}`, `timeout_milliseconds := 60000`. O segredo vem de `vault.decrypted_secrets` na hora, nunca literal |
| Suíte | envelope `do $wrap$ … execute v_src … md5(v_src)` com o arquivo inteiro | `[REVISOR ARQUIVO md5=50c1bc2aa7e29ffc0315760eec116dee bytes=48939] PLACAR {"ok": true, "asserts": 101, "passaram": 101, "ms": 1999}` às 06:30 UTC. O md5 é o do `md5sum` do arquivo |
| Resíduo | contagem de fixtures (`a1e0a002-…`, `zzt_a02%`, `[TESTE a02]`) em 11 tabelas | 0 em todas; `ob_alert_state` com 14 linhas, como antes |
| Mutantes SQL | `query_logs` (`postgres_logs`, `MUTANTES suite_md5=50c1bc2a…`, 04:57:02) | 35 de 35 mortos, M0 101/101, cada um por asserção além da P01 |
| Harness e mutantes da edge | `node index.unit.test.mjs` e `node index.mutantes.mjs` (Node 24.19) | 50/50; 17/17 mortos |
| Equivalência v1 × v2 | um `do` com os dois reconciles `engine`, cada um numa subtransação desfeita (`P0099`) | `v1=[] v2=[]`; md5 do estado antes, depois do v1 e depois do v2 iguais (`f0c63299…`). 1.447 ms × 1.298 ms |
| Rodadas reais | `net._http_response` e `function_edge_logs` | 05:00, 05:30, 05:45, 06:00, 06:15 e 06:30 com 200, as duas fontes `ok` e 0 transições. Nenhuma linha em `ob_alert_log` desde 04:28 |
| Custo | `pg_stat_statements` | `ob_alert_reconcile_engine_v2`: 6 chamadas, média 8,6 s, máximo 16,2 s, na madrugada, no minuto cheio do cron. Isolado, 1,3 s. A v17 levava 9–15,8 s no mesmo horário, então não há regressão. Email 9 ms, claim 14 ms |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `motor/alertas_02_reconcile_v2.sql` (espelho das 2 migrações) | ⚠️ Problemas | A1, M1, M2, M3, B4, B5, B6 |
| `motor/alertas_02_reconcile_v2.test.sql` | ⚠️ Problemas | A1 (R10), B1, B2 |
| `motor/alertas_02_reconcile_v2.mutantes.sql` / `.py` | ✅ OK | 0 (T2 é fraco, ver B1) |
| `motor/edge-functions/ob-engine-alert/index.ts` (v18 publicada) | ⚠️ Problemas | A1 (o desfazer precisa acompanhar), B3, B4 |
| `motor/edge-functions/ob-engine-alert/index.v17.ts` | ✅ OK | 0 |
| `motor/edge-functions/ob-engine-alert/index.unit.test.mjs` / `index.mutantes.mjs` | ✅ OK | 0 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ⚠️ Problemas | B5 (ordem da limpeza do vigia) |
| `motor/tasks/prd-alertas-acionaveis/2_task.md` | ✅ OK | 0. Os números conferem com o que refiz |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Nada no ar está quebrado, nada vaza, e o rollback funciona.

### 🟠 Problemas Altos

**A1. Sem histerese, uma severidade que oscila gera "🔴 Piorou" a cada subida, e a suíte afirma isso como correto.**
`alertas_02_reconcile_v2.sql:475-507` (passo 4 do `_aplicar`) e `.test.sql:432-434` (R10 "subir de novo = nova
escalada").

A regra hoje: subir de nível emite `escalate` com `notify` da chave; descer só atualiza o estado; subir de novo
emite outro `escalate`. Com uma taxa que oscila no limite (warn → error → warn → error…), sai um "🔴 Piorou — …" a
cada duas rodadas, ou seja, a cada 30 minutos.

Isso contraria o PRD:
- RF-08: "gera nova mensagem só ao passar de amarelo para vermelho";
- RF-30: "nenhum alerta repete a mesma mensagem a cada rodada";
- a história de usuário: "apareça uma vez, escale se piorar e feche sozinho".

O executor declarou a pendência. Medi o alcance hoje: todos os 17 ramos do detector emitem severidade literal
fixa por chave (lido do `prosrc`, linhas 3–491), então **nada oscila agora**. A 3.0 traz limites de atenção e ação
sobre taxas de 7 dias recalculadas a cada 15 min, com denominador a partir de 200, e aí a oscilação é provável.
Pela mesma razão, a 3.0 também vai precisar de banda na abertura e no fechamento (atenção ↔ abaixo do limite gera
"🟡 Atenção" / "🟢 Resolvido" alternados).

Correção sugerida, antes de a 3.0 subir:

1. **Escalada só acima do que já foi avisado.** Uma régua no estado, anulável, que o v1 e o vigia ignoram:

   ```sql
   alter table public.ob_alert_state add column if not exists nivel_avisado integer;
   -- passo 3 (abertura): nivel_avisado = case when c.notify then ob_alert_severidade_nivel(c.severity) end
   -- passo 4 (mudança de nível):
   --   'notify' = s_notify and nivel(depois) > coalesce(s.nivel_avisado, nivel(antes))
   --   quando notifica: nivel_avisado = nivel(depois)
   --   subida que não passa do já avisado: transition 'reescalate' no log, fora do retorno (como o deescalate)
   ```

   O desfazer da edge para escalada recusada passa a devolver as duas colunas:
   `update({ severity: antes, nivel_avisado: nivel(antes) })`. Sem isso, a escalada recusada nunca mais sai.
2. **Banda no detector da 3.0.** Por exemplo, recuperar só abaixo de `limite − 0,3 pp` ou depois de 2 rodadas
   seguidas abaixo do limite. Vale como requisito de entrada da 3.0 e cobre o par abrir/fechar.
3. **Suíte.**
   - A R10 vira "subir de novo depois de descer = estado atualizado, sem mensagem".
   - Uma asserção nova: warn → error → warn → error → warn → error dá exatamente 1 mensagem.
   - Uma asserção para o desfazer: com `nivel_avisado` devolvido, a escalada sai no ciclo seguinte.
   - Um mutante sem a comparação com `nivel_avisado`, que tem de cair.

### 🟡 Problemas Médios

**M1. O primeiro resumo real, hoje às 12:00 UTC, sai com 9 de 10 itens do vigia antigo, o ruído que o PRD quer
tirar.** `alertas_02_reconcile_v2.sql:691-700` (filtro de 25 h no `ob_alert_digest`).

O que o `ob_alert_digest(3)` devolveu às 06:20:
- 9 itens `bounce_watch:*` com taxa **da vida inteira**:
  - "Bounce 2.40% em Teste Wagner Signals · aberto há 65 dias · 908 bounces em 37785 envios", sem envio desde
    02/10;
  - "Bounce 2.22% em AI Legacy … Lote 1 · há 65 dias", sem envio desde 07/09;
- 1 item `cold_call_enrich:pendente_48h`.

O filtro "visto nas últimas 25 h" equivale, na prática, a "o vigia postou sobre ele no último dia":
`ob_bounce_watch` só atualiza `last_seen_at` quando posta, a cada 12 h de cooldown. Então o resumo repete o que o
vigia já repete duas vezes por dia. E a idade mostrada é a do primeiro post do vigia, não a de um problema aberto.

O objetivo do resumo ("nada esquecido") não ganha nada com isso. A 3.0 fecha esses estados de qualquer jeito. O
primeiro contato da operadora com o resumo novo seria 90% exatamente o que a feature promete eliminar (77% das
mensagens, segundo o PRD).

Correção sugerida. **A decisão é do orquestrador ou da Karime, antes das 12:00 UTC (9h de Brasília):**
- (a) **recomendado:** tirar o vigia do resumo até a 3.0 aposentá-lo. Patch âncora-aborta numa função criada nesta
  tarefa, que nada mais usa:

  ```sql
  -- em ob_alert_digest, 1ª consulta: troca o filtro do vigia por só as fontes do reconcile
     and s.source in ('engine', 'email', 'warmup')
  ```

  Junto vão a G02 (o `bounce_watch:zzt_a02_visto` sai do esperado), o mutante G2 e o md5 na P01;
- (b) pausar o cron até a 3.0: `select cron.alter_job(job_id := 80, active := false);`;
- (c) aceitar o ruído por alguns dias.

Observação: o item do cold call fecha cerca de 1h30 depois do resumo, previsto às ~13:30 (ver "Pontos de atenção"),
e o detalhe dele tem jargão (B7).

**M2. Quando a fila vai para `paused_sender`, o motivo diz que "ninguém depende" do remetente, e há 205 pessoas
paradas esperando por ele.** `alertas_02_reconcile_v2.sql:341-343` (`sender_stuck`) e `:286-291` (campanha).

`sender_stuck` abre com o remetente inativo **e** `assigned_live > 0` (só `active`/`waiting`, pela
`ob_sender_health`). O motor tira essas matrículas para `paused_sender`: são 165 eventos
`enrollment_paused_sender_inactive` em 60 dias. Quando isso acontece, `assigned_live` vai a 0 e o alerta fecha. O
motivo cai em `v_vivas = 0` e diz "A fila do remetente terminou: ninguém em andamento depende dele."

Caso real, com o v2 rodando sobre ele agora:
- `sender_stuck:linkedin:qvfwS1wQSHaGTNnCSY3a8A` abriu em 13/08 18:30;
- as matrículas foram para `paused_sender` entre 18:25 e 20:25;
- o alerta recuperou às 20:30;
- hoje, **205 matrículas** seguem em `paused_sender` nessa conta inativa;
- `select * from ob_alert_motivo('sender_stuck:linkedin:qvfwS1wQSHaGTNnCSY3a8A','engine','2026-08-13 18:30:01+00')`
  devolve "A fila do remetente terminou: ninguém em andamento depende dele."

A classe ⚪ está certa. O texto engana a operadora, que conclui que não há nada a fazer. O mesmo vale para
`campaign_stale`/`campaign_starved`: com a campanha toda em `paused_sender`, o motivo diz "A cadência terminou:
ninguém segue em andamento na campanha."

Correção sugerida: antes do "fila terminou" / "cadência terminou", contar `paused_sender`:

```sql
select count(*) into v_suspensas from ob_enrollments e
 where e.assigned_linkedin_account = v_conta and e.status = 'paused_sender';   -- e o equivalente por e-mail/campanha
if v_suspensas > 0 then
  classe := 'encerrado';
  motivo := format('A fila foi suspensa à espera do remetente: %s pessoa(s) paradas até ele voltar ou ser trocado.', v_suspensas);
```

Acrescentar uma asserção por família e um mutante.

**M3. A família "demais" fecha como 🟢 Resolvido mesmo quando a condição some porque a janela fechou ou porque
ninguém tentou de novo.** `alertas_02_reconcile_v2.sql:367-369`; tabela da techspec, linha "demais | condição
normalizada".

O executor seguiu a techspec. O problema é que a techspec contradiz o objetivo do PRD: "nenhum diz 'resolvido'
quando a janela só fechou, a campanha foi pausada ou o prazo venceu". Lendo o `ob_engine_alerts`:
- **`webhook_silent:unipile`** (notifica): só vale de segunda a sexta, das 13h às 23h UTC. Aberto às 22h, fecha à
  meia-noite UTC como "🟢 Resolvido — A condição se normalizou.", sem nenhum evento novo. É o caso "janela fechou",
  e acontece toda vez que o alerta dispara no fim do dia. O ramo continua depois da 6.0, que só remove o
  `email_inbound`;
- **`li_account_down`** (notifica): a condição é a flag `disconnected_recent`, que exige conta ativa e erro de
  desconexão nas últimas 24 h. Desativar a conta, que é a reação natural, ou simplesmente passar 24 h sem tentar,
  fecha como 🟢;
- **`eng_error`, `li_engage_error` e `li_comment_*`**: janelas de 2 h sobre tentativas. Sem tentativa nova, fecha
  como 🟢;
- **`cold_call_enrich:pendente_48h`**: se a checagem lançar uma exceção, o detector emite só
  `cold_call_enrich:checagem_falhou`. Aí o `pendente_48h` fecha como "🟢 O retorno do Apollo chegou…", porque o
  `else` do motivo é "nenhum pedido vencido", e não "os pedidos foram respondidos".

A frequência hoje é baixa: em 60 dias, a única família "demais" que fechou foi `send_error` (`notify=false`). As
rotinas e campanhas de engajamento estão paradas.

Correção sugerida, como decisão de produto antes da 3.0:
- trocar o padrão de "demais" para ⚪ "Encerrado — a condição deixou de aparecer, sem prova de solução";
- dar 🟢 só onde o sumiço é prova:
  - `webhook_silent:*` com evento novo depois de `opened_at`;
  - `li_account_down` com a conta ativa e ação bem-sucedida depois de `opened_at`; se a conta ficou inativa, ⚪
    "A conta foi desativada";
  - `eng_error`/`li_engage_error` com sucesso depois de `opened_at`;
  - `pendente_48h` resolvido só se os pedidos da janela saíram de `pending`;
- atualizar a tabela de classes na techspec e no runbook.

### 🟢 Problemas Baixos

**B1. A V02 não distingue `desde = now()` de `desde = coalesce(updated_at, created_at)`, e o mutante T2 é fraco
demais para mostrar isso.** `.test.sql:539-545`; `.mutantes.sql:54-57`.

As fixtures são criadas na própria transação, e `ob_campaigns.created_at`/`updated_at` têm `default now()`, então
`coalesce(updated_at, created_at)` = `now()`. O T2 troca por `now() - interval '1 day'` e cai, mas o erro
realista, `desde = now()`, passaria.

A semeadura no ar está certa: conferi 55 de 55 com `desde = updated_at` e `status` igual ao da campanha.

Correção: uma fixture com `updated_at = now() - interval '3 days'`, a asserção de que o `desde` é esse valor, e o
mutante `desde = now()`.

**B2. C01/C03 e a morte do mutante S7 dependem de pedidos de telefone reais.** `.test.sql:268-285`.

- O nome da C01 diz "o retorno chegou", mas a fixture `found` não influi em nada: a função devolve "resolvido"
  pela ausência de pedido vencido.
- O S7, que tira o limite `> opened_at − 7 dias`, só cai porque hoje existem 10 pedidos `pending` antigos (de 15/10
  a 30/10). Se forem limpos, por LGPD por exemplo, o S7 sobrevive.

Correção: uma fixture `pending` com `attempted_at` antes de `opened_at − 7 dias`, e a asserção de que ela não conta.

**B3. O desfazer da edge deixa rastro que distorce as métricas.** `index.ts:131-158`.

- Abertura e escalada recusadas ficam em `ob_alert_log` (`open`/`escalate`) e se repetem no ciclo seguinte. A
  consulta "Mensagens por dia e família" do runbook conta mensagens que não saíram, justamente na meta de no máximo
  4 por dia útil.
- O desfazer da escalada devolve `severity` mas não o `title`.
- Fechamento recusado se perde, como na v17. Com o motivo novo, a operadora vê a abertura e nunca o fechamento, e o
  resumo não lista mais o alerta.

Correção:
- registrar o desfazer, por exemplo com `transition='undone'` ou marcando a linha;
- na consulta do runbook, descontar o desfazer ou contar pelo `transitions_posted` da resposta;
- devolver também o título na escalada.

**B4. O resumo roda no mesmo minuto do cron 38.** Cron 80 em `0 12 * * 1-5`.

- Às 12:00:0x, o `ob_alert_digest` lê o estado de antes da rodada das 12:00, que leva cerca de 10 s para commitar.
  Pode listar um alerta que a rodada fecha segundos depois.
- Os dois posts saem no mesmo segundo para o mesmo webhook. O Discord limita cerca de 5 posts a cada 2 s por
  webhook. Se o resumo for recusado, a edge devolve 502 e não há retentativa: o resumo do dia se perde.

Correção: `5 12 * * 1-5`, que continua sendo 9h de Brasília e lê o estado já reconciliado.

**B5. A limpeza do vigia pelo reconcile v2, se feita antes de desligar o cron 51, faz o vigia repostar tudo.**
Pendências do `2_task.md` e runbook.

O `ob_bounce_watch` usa `ob_alert_state.last_seen_at > now() - cooldown` como trava de repetição. Rodar
`ob_alert_reconcile_v2('ob_bounce_watch')` com o cron 51 ativo apaga essas linhas, e no minuto 10 seguinte o vigia
reposta todas as campanhas acima de 2% (hoje cerca de 9) e recria o estado. Vale o mesmo para `('warmup')` com o
cron 37, que usa o reconcile v1.

Correção: escrever a ordem na pendência e no runbook. Primeiro `cron.unschedule` do 51 (ou do 37), depois a
limpeza, de preferência na mesma migração da 3.0 (ou da 6.0).

**B6. A semeadura usa `updated_at`, que nenhum gatilho mantém.** `alertas_02_reconcile_v2.sql:115-117`.

`ob_campaigns` tem só os gatilhos `trg_ob_campaigns_li_engagement_key` e `trg_ob_campaigns_pace`. A parada de
emergência do `CLAUDE.md` (`UPDATE … SET status='paused'`) não mexe em `updated_at`. Então o `desde` semeado pode
ser anterior ao início real do status. O impacto se limita a campanhas que mudaram de status pouco antes de 06/11
04:28, porque a partir daí a própria tabela registra as mudanças.

Correção: uma nota no runbook para a 5.0. Opcionalmente, quando o status muda, usar
`greatest(v.visto_em, least(coalesce(c.updated_at, now()), now()))` em vez de `now()`: é mais preciso sem nunca
passar de `now()`.

**B7. O resumo reenvia todo dia o jargão do detalhe do cold call.** O texto vem do detector,
`ob_cold_call_enrich_alerts`: "O webhook ob-cold-call-phone-webhook nao recebeu … consulta de acompanhamento 011".
Ele fere a UX do PRD ("Nenhuma menciona tabela, função ou código"). Está fora do escopo da 2.0, que só muda o
formato. Fica registrado para a tarefa que reescrever os textos do detector.

**B8. A faixa de disparo único descarta em silêncio o que ficou mais de 24 h sem postar.** `ob_alert_oneshot_claim`
com `p_max_age` padrão de 24 h. Para o `eng_lifecycle` é o comportamento herdado. Para `spam_complaint:` (4.0,
RF-27, "cada reclamação gera um aviso"), um Discord fora por mais de 24 h faz a reclamação nunca aparecer. Fica
como requisito de entrada da 4.0: idade maior para esse prefixo, ou o resumo listar os `fired` não postados.

## Pontos de atenção pedidos

| Ponto | Resultado |
|---|---|
| Equivalência v1 × v2 (`open`/`recover` e estado) | ✅ Lendo o código: mesmas condições de abrir (chave ausente em qualquer fonte) e de fechar (chave da fonte fora do conjunto), na mesma ordem (fecha, depois abre), com o mesmo `detail`/`last_seen_at`. As diferenças são deliberadas: escalada/descida, título atualizado só na mudança de nível, e normalização (chave repetida, severidade, título ou `notify` nulos), casos em que o v1 derrubava a rodada. Ensaio meu às 06:31: 0 × 0 e o mesmo md5 de estado |
| Corrida v2 × v2 | ✅ `pg_advisory_xact_lock` por fonte, tomada antes do detector. Em READ COMMITTED, cada comando da função volátil pega snapshot novo depois da trava, então a segunda rodada vê o estado já commitado. As aberturas usam `ON CONFLICT DO NOTHING` e os fechamentos `DELETE … RETURNING`, então só sai o que foi de fato removido |
| Corrida v1 × v2 (janela de rollback) | ✅ O v1 não toma a trava, mas também não duplica: se o v2 abriu primeiro, o `INSERT` do v1 sem `ON CONFLICT` cai em `unique_violation` (rodada da v17 em 500, nada postado); fechamento pelos dois, só um `DELETE` devolve a linha. Na prática só uma versão da edge está no ar por vez, e o cron 80 sai no rollback (passo 2 do runbook) |
| `ob_alert_motivo` antes de remover o estado | ✅ O passo 2 calcula `v_fechar` com o estado ainda presente e só depois faz o `DELETE … USING`. Erro interno vira ⚪ com o SQLSTATE e um `raise warning`, nunca 🟢 (M15, S6) |
| Classes por família | ⚠️ Campanha e cold call corretos. `sender_stuck` com o texto errado no `paused_sender` (M2). "Demais" = 🟢 sem prova (M3) |
| `pendente_48h` → "Encerrado sem solução" | ✅ O pedido `pending` de 30/10 13:17:13 é o único dos últimos 10 dias. O alerta abriu em 01/11 14:00, e o detector usa `> now() − 7 dias` (estrito), o complemento exato do `<= now() − 7 dias` do motivo, com o mesmo `now()` da transação. Na primeira rodada depois de 06/11 13:17:13 (a das 13:30), fecha como ⚪ "Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo." Às 06:20 ainda dava "resolvido", como esperado. Nenhuma rotina tira `pending` de status (10 pendentes desde 15/10) |
| Semeadura `coalesce(updated_at, created_at)` | ✅ 55 de 55, todas `= updated_at`, status igual e `visto_em` da última rodada. Ressalvas na B1 e na B6 |
| Disparo único | ✅ Claim e unclaim idempotentes (O05, O07). Índice parcial `ob_alert_log_pending_oneshot_v2_idx (ts)` com os 2 prefixos. A claim nova e a antiga usam `FOR UPDATE SKIP LOCKED` com o filtro `posted_at is null` no mesmo nível da trava, que é revalidado (EPQ) na linha travada; então não reivindicam a mesma linha duas vezes. Não é o caso da lição do `ob_tick`, em que a trava ficava fora da subconsulta. A antiga segue funcionando (O08). O `fired` do vigia (`bounce_watch:`) não entra (O01) |
| Edge: `error` de toda chamada | ✅ RPC das fontes, claim, unclaim, digest, `delete`/`update` do desfazer: todas conferem `error`. Sem `catch {}` vazio: o do `fetch` devolve status 0 e dispara o desfazer; o do `req.json()` devolve 400 |
| Edge: fontes isoladas, desfazer, resumo | ✅ C13/C14 e o mutante M4. Desfaz `open` e `escalate` recusados (C09–C11). O resumo corta em 4.096 com "+N" (E03/E04) e não posta vazio (E01) |
| Edge: tempo | ✅ Máximo de 16,8 s nas rodadas observadas, de 14,1 s na de 06:15. O pg_net dá 60 s e a edge tem bem mais que isso. O pior caso teórico (30 s + 30 s de timeout de RPC + lotes do Discord a 15 s) passaria dos 60 s do pg_net só com o Discord travando várias vezes, e o estado já está commitado antes do post |
| LGPD | ✅ O detector não lê nome, e-mail nem URL de lead (busca no `prosrc`). Títulos e detalhes de `ob_alert_state` e do resumo de hoje sem `@`. As chaves `sender_stuck:email:*` na resposta da edge (`transitions_posted`, guardada 6 h no `net._http_response`) são caixas da Luby |
| Histerese | ❌ Ver A1 |
| Primeiro resumo real | ⚠️ Ver M1 |
| Asserções pelo motivo errado | V02 (B1), C01/C03/S7 (B2). R10 afirma a repetição como correta (A1). G01 e S07 recalculam o esperado com a mesma lógica da função. Valem como regressão, não como prova independente |
| Desvios declarados | ✅ 2 colunas a mais no digest (a edge usa as duas), `deescalate` no log e 400 para modo desconhecido. Conferi que os 3 chamadores reais mandam `{}`, `{"mode":"digest"}` e `{mode:'event'}` (`ob_eng_lifecycle_log`). O filtro de 25 h do vigia funciona, mas o resultado é o M1 |

## ✅ Destaques Positivos

- **Espelho honesto em todas as camadas.** Funções, migrações e edge batem com o repo, e a v17 de rollback é a do
  `HEAD`.
- **Nada vivo foi tocado.** Guardas por md5 antes e depois da migração; `P02` prova as funções do rollback na
  própria suíte.
- **Concorrência pensada:** trava consultiva por fonte, `ON CONFLICT`, `DELETE … RETURNING`, e a rodada boa
  registrada só quando a transação commita.
- **O motivo nunca mente para o lado do 🟢 por defeito técnico.** Erro vira ⚪ com o SQLSTATE, e classe ausente na
  edge vira ⚪ "Motivo não informado." (C07, M1 da edge).
- **Rollback testado em produção** com evidência nos logs da plataforma (versões 17 → 18 → 19 → 20), estado
  idêntico antes e depois.
- **Testes fortes e reproduzíveis.** Suíte pelos bytes do arquivo, 35 mutantes SQL e 17 de edge, cada um com a
  asserção que o mata, e zero resíduo. A suíte foi pensada para não usar as palavras que o MCP recusa.
- **Respostas da edge diagnosticáveis** (`fontes.*.ok`/`error`, `oneshot`), mais a tabela `ob_alert_fonte_rodada`
  para o aviso de fonte atrasada.

## Conformidade com Padrões

| Padrão | Status |
|---|---|
| Convenções do repo (`CLAUDE.md`, "Princípios" do `tasks.md`) | ✅ Tudo via MCP no `pbvjsixlqnuzcnqahbxu`, sem `DROP`, funções `_v2`, espelhos, ensaio antes de publicar, segredo do Vault |
| SQL/Postgres (`supabase-postgres-best-practices`) | ✅ `security definer` com `search_path` fixo, RLS nas tabelas novas, índice parcial, volatilidade correta |
| TypeScript/Deno (edge) | ✅ supabase-js com `error` conferido, timeout no `fetch`, sem `catch` vazio |
| REST/HTTP | ✅ 400 / 401 / 405 / 500 / 502 com semântica clara e status por fonte |
| Regras de negócio (PRD RF-08, RF-21, RF-22, RF-30) | ⚠️ A1 (repetição), M2/M3 (motivo falso), M1 (resumo com ruído) |
| LGPD | ✅ |
| Testes | ⚠️ B1, B2 e a R10 (A1). O resto está sólido: 101/101, 50/50, 35 + 17 mutantes |

## Recomendações

1. **M1, agora, antes das 12:00 UTC:** escolher entre (a) tirar o `ob_bounce_watch` do `ob_alert_digest`
   (recomendado), (b) pausar o cron 80 até a 3.0, ou (c) aceitar o ruído. Junto, avaliar a B4 (cron em `5 12 * * 1-5`).
2. **A1, antes da 3.0:** `nivel_avisado` no estado, escalada notificada só acima do já avisado, o desfazer da edge
   devolvendo a régua, a R10 reescrita, as asserções de oscilação e o mutante. Pôr a banda de histerese do detector
   como requisito de entrada da 3.0.
3. **M2 e M3 na mesma republicação do `ob_alert_motivo`:** o `paused_sender` com texto verdadeiro, e "demais" = ⚪
   sem prova. A M3 muda a tabela de classes da techspec e precisa do "sim" da Karime.
4. **B1, B2 e B3** junto da republicação. **B5** na pendência e no runbook antes da 3.0. **B6, B7 e B8** como notas
   para a 5.0, a reescrita dos textos e a 4.0.

## Veredito

**Aprovado com ajustes.** O que foi pedido está no ar, igual ao repo, testado e reversível. Refiz a suíte, o
harness, a equivalência e as rodadas, e os números se sustentam. Nenhum alerta de hoje abre ou fecha diferente do
v1.

Antes de a 3.0 ligar a fonte `email`, a A1 tem de estar corrigida: sem ela, o "🔴 Piorou" repete a cada oscilação
e o RF-30 cai.

Há uma decisão com hora marcada, a M1: o resumo das 12:00 UTC de hoje vai mostrar 9 avisos do vigia antigo (taxa
da vida inteira, "aberto há 65 dias") e 1 do cold call. A M2 e a M3 corrigem motivos que, em casos reais ou
previstos, dizem à operadora algo que não é verdade.

## Ajustes aplicados

**Executor, 06/11/2026 (UTC).** Tudo foi aplicado por patch âncora-aborta sobre o corpo vivo: md5 conferido antes e
depois, cada âncora exatamente uma vez, sem `DROP`. Foram duas migrações novas, espelhadas como trechos 3 e 4 de
`motor/alertas_02_reconcile_v2.sql`. O corpo de cada função, calculado por `alertas_02_reconcile_v2.patches.py corpos`
(trecho 1 + trocas dos trechos seguintes), bate com o `prosrc` vivo nas 12 funções.

**M1 (prazo das 11:30).** Opção (a), migração `alertas_02c_resumo_sem_vigia`, aplicada às **06:43:33 UTC**.
- `ob_alert_digest` passou a filtrar `s.source in ('engine', 'email', 'warmup')`. md5 `6fd98711…` → `d4773d05…`.
- Prova às 06:43:51: `select * from ob_alert_digest(3)` devolve 1 alerta (`cold_call_enrich:pendente_48h`) e 2
  linhas de fonte, **nenhum item `bounce_watch:*`**. As 12 linhas do vigia continuam em `ob_alert_state`.
- Suíte: G02 com o esperado novo (a fixture `g_zz_mais_velho` faz a ordem por idade diferir da alfabética), G02b
  (nenhum item do vigia, nem o visto há 1 h) e P01. Os mutantes G1, G2 (recoloca o vigia) e G3 morrem pela G02.
- O plano B (desligar o cron 80) não foi preciso.

**A1 (histerese).**
- Coluna nova `ob_alert_state.nivel_avisado`: o maior nível já avisado desde a abertura, gravado na abertura avisada.
- `ob_alert_reconcile_v2_aplicar` (`f6338b6f…`):
  - escala só quando o nível passa de `greatest(nível de antes, nivel_avisado)`;
  - subir de volta a um nível já avisado vira log `reescalate`, sem mensagem;
  - descer continua `deescalate`;
  - o log guarda `antes` (severity, title, nivel_avisado). O desfazer usa esse campo para devolver a régua (ver B3).
- R10 reescrita: subir de novo agora é "reescalate, sem mensagem". Novas: R01b, R06 e R09 com o nível avisado.
- **Y01**: a oscilação `warn → error → warn → error` dá exatamente 1 "🔴 Piorou".
- Mutantes: Y1 (sem histerese) e Y2 morrem pela Y01; A7 (escalate vira reescalate) pela R05.

**M2 (`paused_sender`).** `ob_alert_motivo` (`b0b1276f…`) conta quem está em `paused_sender` antes de dizer "a fila
terminou" (`sender_stuck`, por conta LinkedIn ou por `from_email`) e antes de "a cadência terminou" (campanha).
- O motivo fica ⚪: "A fila (da campanha) foi suspensa à espera do remetente: N pessoa(s) paradas até ele voltar ou
  ser trocado."
- Suíte: M16 e S09 (fixtures `c_susp` e `zzt_a02_li_suspensa`), e S07 com o esperado que inclui os suspensos.
  Mutantes: Q1 morre pela M16, Q2 pela S09.
- No ensaio das 06:50:27, o caso real `sender_stuck:linkedin:qvfwS1wQ…` já sai como "…205 pessoa(s) paradas…".

**M3 (🟢 só com prova).** "Demais" agora fecha ⚪ "A condição deixou de aparecer, sem prova de solução." 🟢 só sai
com prova lida no banco depois de `opened_at`:

| Família | 🟢 quando | ⚪ quando |
|---|---|---|
| `webhook_silent:*` | evento novo: `li_webhook_raw` (unipile) ou resposta no `warmup_log` (email_inbound) | nenhum evento novo |
| `li_account_down` | conta ativa com convite ou mensagem enviados | conta desativada ("A conta foi desativada."), conta ausente ("removida") ou nenhum envio |
| `eng_error` | houve `li_post_reacted` | nenhuma reação com sucesso |
| `li_engage_error` | houve ação `done` (fora a pré-conferência) | nenhuma ação deu certo |
| cold call | nenhum pedido da janela segue `pending` | pedido ainda pendente ("sem prova de solução") ou vencido ("sem solução") |

- Suíte: W01–W04, L01–L04, E01–E04, C01–C04, D01/D02 e R12/R27. Mutantes Q3–Q9.
- A tabela de classes foi atualizada na techspec, com nota do porquê, e no runbook. O `2_task.md` registra a mudança
  em "Desvios".
- Esta review pedia o "sim" da Karime para mudar a tabela da techspec. A mudança entrou por decisão do orquestrador.

**B1.** A fixture `c_rasc` tem `updated_at = now() − 3 dias`.
- A V02 confere `desde = coalesce(updated_at, created_at)` nas fixtures novas.
- A V02b confere que, para essa campanha, o `desde` é o `updated_at` antigo, e não `now()`.
- O mutante T2 agora é o erro realista (`desde = now()`) e morre.

**B2.** Três fixtures de pedido de telefone, com o alerta aberto há 10 min:
- `zzt_a02_cc_antigo`: pendente antes de `opened_at − 7 dias`, não conta (C02);
- `zzt_a02_cc_janela`: pendente dentro da janela (C03);
- `zzt_a02_cc_vencido`: passou de 7 dias (C04).

A C01 calcula o esperado pelo dado real, nos dois recortes. O S7 (tira o limite `> opened_at − 7 dias`) morre pela C02
sem depender dos pedidos reais; o Q3 pela C03.

**B3 (o desfazer).**
- Colunas novas: `ob_alert_log.discord_recusou_em` e `antes`.
- RPC nova `ob_alert_desfazer(p_recusadas jsonb)` (`f40e0689…`, só `service_role`):
  - abertura recusada: remove o estado;
  - escalada recusada: devolve severity, **title** e `nivel_avisado` de `antes`;
  - fechamento recusado: **fica registrado** (a linha do log é marcada). Havia um caminho simples, então não ficou
    como limitação.
- A edge chama a RPC e deixou de mexer no estado direto.
- Runbook:
  - a consulta "Mensagens por dia e família" ganhou `and discord_recusou_em is null`;
  - consulta nova "O que o Discord recusou".
- Suíte Y02–Y07, mutantes U2–U5. Edge: C09–C12, C15, C16 e C16b (fechamento recusado marcado, 502), e os mutantes de
  edge M2, M5 e M18.

**B4.** Na `alertas_02d`, `cron.alter_job` mudou o jobid 80 para `5 12 * * 1-5`. Ele segue ativo, com o mesmo comando
(md5 `696ff94d…`).

**B5.** Só documentação. A ordem certa, na mesma migração: primeiro `cron.unschedule(51)` (ou `(37)`), depois
`ob_alert_reconcile_v2('ob_bounce_watch')` (ou `('warmup')`). Está nas pendências do `2_task.md` e no runbook
(seção *Aposentar o vigia antigo*).

**B6.** Nota no runbook para a 5.0: o `desde` semeado é limite inferior. A melhoria opcional `greatest(...)` não foi
feita, porque mudaria a função que a rodada viva chama.

**B7.** Fora do escopo. Fica como pendência no `2_task.md`, para a tarefa que reescrever os textos do detector.

**B8.** `ob_alert_oneshot_claim` (`f86af2ae…`) usa 7 dias fixos para `spam_complaint:` e o `p_max_age` (24 h) para
`eng_lifecycle:`.
- O01/O04: o spam de 2 dias entra.
- O10: o spam de 8 dias e o ciclo de vida de 2 dias ficam fora.
- O09: o `p_max_age` nulo vale 24 h, agora provado com uma linha do ciclo de vida.
- Mutantes: O4 e O5 morrem pela O01/O10.

### Placar e evidência

- **Suíte: 127/127** pelos bytes do arquivo (md5 `935ed682006a8d1576b6cac21801fbc1`, 65.412 bytes, LF), log do Postgres
  às 07:37:59 UTC.
- **Mutantes SQL: 54/54 mortos** (`vivos=0`), com M0 = 127/127.
  - A rodada anterior (07:16:42, suíte `ecda6443…`) deixou 1 vivo, o O3 ("idade máxima nula some calado"). A O09
    usava a reclamação de spam, que desde a B8 tem 7 dias fixos.
  - A O09 passou a usar uma linha do ciclo de vida de 1 h, e o O3 morre por ela.
- **Edge:** harness **51/51**, mutantes **18/18**. Publicada como **plataforma 21** às 07:22 UTC (`verify_jwt=false`) e
  baixada pela CLI: md5 `a58df8a7dfc5678723622876ab71e2e7` = espelho `index.ts`.
- **Rodadas da plataforma 21:** 07:30 (servida pela versão 21, conforme `function_edge_logs`) e 07:45. Nas duas: 200, as duas fontes `ok`, 0 transições, disparo único `ok`, estado igual (14 linhas, md5 `c67b202a…`, o mesmo das 07:28) e nenhuma linha `engine`/`email` no log desde 04:28.
- **md5 final dos `prosrc` (12):**

  | Função | md5 |
  |---|---|
  | `ob_alert_desfazer` | `f40e0689eb2063b1aec59c55f0a00db8` |
  | `ob_alert_digest` | `d4773d05d7f3ffcc0d825d4a0d4c3247` |
  | `ob_alert_motivo` | `b0b1276f9eb8560ea942a8890f45ae74` |
  | `ob_alert_oneshot_claim` | `f86af2ae772bc7d1ec98b78195b50199` |
  | `ob_alert_reconcile_v2_aplicar` | `f6338b6f90ef4a38833a7875bbc07899` |
  | `ob_alert_oneshot_unclaim` | `9047a52d…` (sem mudança) |
  | `ob_alert_reconcile_email` | `7730e9fe…` (sem mudança) |
  | `ob_alert_reconcile_engine_v2` | `112b2518…` (sem mudança) |
  | `ob_alert_reconcile_v2` | `f3ba30ac…` (sem mudança) |
  | `ob_alert_severidade_nivel` | `cec5ad5c…` (sem mudança) |
  | `ob_alert_idade_texto` | `eb90d2bc…` (sem mudança) |
  | `ob_campaign_status_visto_atualizar` | `58b50414…` (sem mudança) |

  O rollback (`7f28879…`, `d6d6b515…`, `d66a2d7f…`, `6902ea49…`) e o detector (`e3d4dba6…`) estão intactos (P02).
- **Incidente: rodada das 07:15 com 500.**
  - A 1ª rodada de mutantes chegou ao banco às ~07:14:30 e cruzou a rodada das 07:15 do cron 38.
  - Às 07:15:05 o Postgres derrubou a fonte `engine` por deadlock. A suíte grava `ob_alert_fonte_rodada` antes do
    status visto; a rodada faz o contrário.
  - A `email` e o disparo único seguiram `ok`, e nada se perdeu: a transação voltou inteira e a rodada das 07:30
    reavaliou.
  - Ficou a regra: rodar suíte e mutantes só entre as rodadas, terminando antes de :00/:15/:30/:45. A rodada final
    (07:3x–07:37:59) já seguiu essa regra.

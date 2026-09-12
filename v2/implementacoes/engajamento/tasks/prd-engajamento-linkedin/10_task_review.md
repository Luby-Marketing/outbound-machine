# Review: Task 10.0 - Testes E2E integrados e go-live

**Revisor**: AI Code Reviewer
**Data**: 2026-09-11
**Arquivo da task**: 10_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 10.0 entregou o E2E de sistema (`014_e2e_engajamento.test.sql`), a metade de máquina do roteiro com dados reais (`015_roteiro_dados_reais.test.sql`), o `GO-LIVE.md` e a correção de duas suítes antigas (001 e 012). Não mudou função, edge nem cron. A qualidade é alta, e o registro é honesto no que importa: 10.2 e 10.6 estão marcadas como parciais e a 10.0 segue desmarcada no `tasks.md`.

**O que este review reproduziu por conta própria** (projeto `pbvjsixlqnuzcnqahbxu`, 2026-09-11 ~03:50 UTC):

| Verificação | Resultado |
|---|---|
| `014_e2e_engajamento.test.sql`, colado inteiro | **45/45** (placar por `raise`) |
| `015_roteiro_dados_reais.test.sql`, colado inteiro, depois do 014 | **16/16** |
| `ob-eng-scan-posts.unit.test.mjs` / `ob-engine-alert.unit.test.mjs` / `013_skill_engajamento.unit.test.mjs` | **59/59**, **32/32**, **49/49** |
| Arquivo = banco (script `drift.py` do README + consulta normalizada) | **18/18** md5 iguais |
| Edges publicadas | `ob-engine-alert` v7, `unipile-push` v30, `ob-eng-scan-posts` v5; `unipile-unreact-probe` ainda ACTIVE (B3 confere) |
| Consultas do `GO-LIVE.md` (§1, §3.3 d, 5.1–5.6) com a rotina `_eng3_real_36b…` | todas compilam e rodam |
| Resíduo depois das duas suítes | limpo: 2 rotinas `paused` (a `_eng3…` e a piloto), 1 linha no ledger, 0 `undone`, 0 sender/mercado `_`, 0 lead `_e2e_`, 0 rotina "Ensaio 10.0" |
| Correção da 012 (asserção 50) | certa: o `ob_engine_alerts` em produção tem "balde de leitura morto" e não tem mais o texto antigo |
| Correção da 001 (`post_id` curto) | certa, **mas a asserção 52 continua passando pela CHECK errada** (M2, verificado com bloco que aborta) |

**Não reexecutado:** as suítes SQL 001 e 004–013 inteiras. Houve uma mudança de estado **autorizada** em produção durante o review: a piloto `Piloto engajamento - ICP3 US (Rodrigo)` foi criada `paused` e o `daily_react_cap` do Rodrigo desceu de 80 para 5. Por isso a 001 falharia hoje na asserção 67 por **estado de dado**, não por código (M3).

**Segurança:** nenhuma das duas suítes novas consegue produzir reação real nem commitar. Ambas terminam sempre em `raise`, o `net.http_post` é transacional (#51) e o 014 segura o advisory lock do tick. O 015 só chama `ob_eng_activate(..., true)` e `ob_eng_stop(..., true, ...)`, sem tick e sem ativação real. A guarda de rotina `active` e a de `c_total` (45 e 16, conferidas) estão presentes. Uma asserção que avalie `NULL` cai fora dos dois filtros e dispara `SUITE INCOMPLETA`, então `NULL` não vira verde.

**Por que "mudanças solicitadas" sem nenhum defeito de produto:** há cinco achados major, e dois deles (M4 e M5) estão nas consultas que decidem **agora** se a piloto escala ou para. Os outros três são exatamente a família de falso verde que a própria 10.0 se propôs a eliminar (#77, #109). Todos têm correção pequena.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `../../014_e2e_engajamento.test.sql` | ⚠️ Problemas | 5 (1 major, 4 minor) |
| `../../015_roteiro_dados_reais.test.sql` | ⚠️ Problemas | 3 (minor) |
| `../../GO-LIVE.md` | ⚠️ Problemas | 7 (2 major, 1 parte do M3, 4 minor) |
| `../../001_ob_eng_schema.test.sql` | ⚠️ Problemas | 2 (major) |
| `../../012_ob_eng_alerts.test.sql` | ✅ OK | 0 |
| `../../README.md` | ⚠️ Problemas | 1 (parte do M3) |
| `10_task.md` | ⚠️ Problemas | 1 (minor) |
| `profile_engagement/CLAUDE.md` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. `014_e2e_engajamento.test.sql`, linhas 125–138 e 222–245: o cenário da varredura é um estado que a edge não produz com a rotina configurada.**
O cabeçalho (linhas 19–21) e o contrato #108 dizem que o que a suíte grava "foi copiado do código de produção". Isso vale para as **colunas**, mas não para o **conteúdo**:
- A rotina é criada com `p_backfill_recent := 1`.
- Na edge, `pickPosts` escolhe `[...fresh, ...old.slice(0, backfillRecent)]` e considera novo o post com `posted_at >= since`, onde `since = tgt.created_at` (`ob-eng-scan-posts/index.ts`, linhas 272–288 e 468).
- Dentro da transação, `now()` é fixo. O alvo nasce em `now()` e todo post da suíte é `now() - N horas`, ou seja, **antigo**.

Com essa configuração, a edge real gravaria **um** candidato por pessoa:
- Ana: só `e2eana1`.
- Bruno: só `e2ebruno1`. O `e2ebruno2` nunca seria nem triado.

Por isso a asserção 12 ("Ana recebe 1 apesar de 2 aprovadas"), a 15/16 ("+1 reprovada", "1 triado") e a 17 ("a 2ª publicação da Ana não sai") medem um estado inalcançável. A proteção que elas provam existe e importa, porque com posts **novos** a Ana pode ter vários candidatos no mesmo dia. Mas é a lição do #77 de novo: o fixture diverge de quem produz o dado. Se um dia alguém mudar a regra de backfill, este E2E não vê.

Correção mínima: dar ao cenário a folga de backfill que ele usa, e amarrar a escolha ao produtor no teste Node.

```sql
-- 014, nas duas chamadas de ob_eng_create_routine
p_backfill_recent := 3,   -- the scenario writes up to 2 pre-load posts per lead (pickPosts: fresh + N old)
```

```js
// ob-eng-scan-posts.unit.test.mjs — keep the 014 fixture honest
const since = new Date(Date.now()).toISOString();
const posts = [hoursAgo(3), hoursAgo(26)].map((t, i) => post({ post_id: `urn:li:activity:e2eana${i + 1}`, posted_at: t }));
assert.equal(pickPosts(posts, { since, backfillRecent: 1, providerId: null }).chosen.length, 1);
assert.equal(pickPosts(posts, { since, backfillRecent: 3, providerId: null }).chosen.length, 2);
```

**M2. `001_ob_eng_schema.test.sql`, linhas 281–285 (asserção 52): "CHECK undone_at exige reacted_at" continua passando pela constraint errada, e a correção da 10.0 não pegou.**
O #109 explica que o `post_id` curto fazia as asserções 47–52 passarem "pela constraint errada" e dá o assunto por corrigido. A 52 ainda passa pelo motivo errado. A linha que ela insere (`status='undone'`, `undone_at`, sem `reacted_at`, **sem conta e sem tipo**) viola duas CHECKs, e a que dispara primeiro é a `reacted_complete_check`. Verificado num bloco que aborta:
- **A52 como está no arquivo:** `23514 ... violates check constraint "ob_eng_actions_reacted_complete_check"`.
- **A mesma regra isolada** (`status='failed'` com `undone_at` e sem `reacted_at`): `23514 ... "ob_eng_actions_undone_check"`.

Na prática, a `ob_eng_actions_undone_check` não tem teste nenhum. O helper confere só o SQLSTATE, o que o próprio #109 aponta como risco sem aplicar.

```sql
-- 001: isolate the constraint under test
perform pg_temp.expect_fail(52, 'CHECK undone_at exige reacted_at',
  format($q$insert into public.ob_eng_actions
           (routine_id, target_id, lead_id, post_id, status, undone_at)
           values (%L, %L, %L, 'urn:li:activity:eng2_post_undo2', 'failed', now())$q$,
         v_rot, v_t1, v_l1), '23514');

-- and make expect_fail name the constraint (optional 5th arg)
exception when others then
  get stacked diagnostics v_con = constraint_name;
  ... case when sqlstate = p_state and (p_constraint is null or v_con = p_constraint) ...
```

**M3. `001_ob_eng_schema.test.sql`, linhas 365–368 (asserção 67): a suíte está acoplada a um valor de produção que o próprio go-live muda de propósito.**
A asserção exige `daily_react_cap = 80` em **todas** as linhas de `li_senders`. O plano da piloto (`GO-LIVE.md` §3.1–3.2) manda baixar o teto da conta para 5, e isso já foi feito na conta do Rodrigo. A 001 passa a falhar por estado de dado, e o operador aprende a ignorar vermelho. O mesmo acoplamento aparece nos registros, agora defasados:
- `GO-LIVE.md` linha 20: "✅ 80 nas 13".
- `GO-LIVE.md` linha 27 e `README.md` linha 1762: critério de resíduo "1 rotina (`paused`)". Hoje são 2.

Correção: testar o **contrato da coluna**, não o valor de cada linha, e escrever o critério de resíduo como "nenhuma rotina de teste, contagem de rotinas reais igual à do início".

```sql
perform pg_temp.chk(67, 'li_senders.daily_react_cap: default 80 (valor por conta e decisao operacional)',
  (select column_default from information_schema.columns
    where table_schema = 'public' and table_name = 'li_senders' and column_name = 'daily_react_cap'),
  '80');
```

**M4. `GO-LIVE.md`, linhas 185–193 (consulta 5.4) e 137–140 (critério "parar na hora"): a janela é medida no instante da reação, sem a tolerância do pg_net. A consulta acusa como violação um comportamento correto e manda parar a piloto.**
A cadeia é esta:
1. O tick roda nos minutos `9,19,29,39,49,59` (jobid 59).
2. `ob_li_in_window` usa `hour < hour_end`, então o disparo das **17:59** está dentro da janela.
3. O `009_ob_eng_tick.sql` não tem margem de fim de janela: não há nenhuma referência a `hour_end`.
4. O pg_net drena cerca de 2 min depois (lição do CLAUDE.md, #69), e o `reacted_at` é gravado pela edge nesse momento.

A reação decidida às 17:59 aparece como **18:01** na 5.4. Pelo §3.4, "qualquer reação ... fora da janela" é motivo de parada imediata. A 5.6 já usa a tolerância de 15 minutos; a 5.4 precisa da mesma. Vale registrar também um fato de produto, fora do escopo da 10.0: reações reais podem sair alguns minutos depois do fechamento da janela, e a asserção 10 do 014 mede o **enfileiramento**, não a execução.

```sql
-- 5.4 com a mesma tolerância da 5.6 (#69) no fim da janela
select a.id, a.reacted_at
  from ob_eng_actions a
  join li_senders s on s.unipile_account_id = a.unipile_account_id
  join li_market_config mc on mc.market = lower(s.market)
 where a.routine_id = '<ROTINA>' and a.status = 'reacted'
   and not ( (not mc.days_mon_fri
              or extract(dow from (a.reacted_at - interval '15 minutes') at time zone mc.business_tz) between 1 and 5)
         and extract(hour from a.reacted_at at time zone mc.business_tz) >= mc.hour_start
         and extract(hour from (a.reacted_at - interval '15 minutes') at time zone mc.business_tz) < mc.hour_end);
```

**M5. `GO-LIVE.md`, linhas 202–209 (consulta 5.6): a "parada efetiva" só enxerga a pausa feita pelo `ob_eng_stop`. No caso de emergência a consulta volta vazia, e vazio é lido como sucesso.**
A 5.6 procura `eng_lifecycle:paused|stopped:<ROTINA>` em `ob_alert_log`. Quem grava esse evento é o `ob_eng_stop`, via `ob_eng_lifecycle_log`. Os caminhos de emergência não gravam nada:
- `GO-LIVE.md` linha 154: `update ob_eng_routines set status = 'paused'`.
- A parada de emergência do CLAUDE.md, o mesmo `UPDATE`.

A tabela de rotinas não tem gatilho que registre a mudança; só existem `ob_eng_routines_ends_at` e `ob_eng_routines_moddatetime`. Isso está verificado na prática: a única rotina real já pausada (`_eng3_real_36b…`) tem **0** eventos de ciclo de vida, e a 5.6 devolve "0 violações" para ela sem ter pausa nenhuma para medir. É o falso verde que o subsistema já pagou caro, justamente no cenário em que a métrica mais importa.

Correção: registrar na §4 a hora exata da pausa manual e dar à 5.6 uma variante com essa hora. Ou dizer explicitamente que a 5.6 só vale para a pausa feita pela função.

```sql
-- 5.6b — depois de uma pausa por UPDATE direto: use a hora anotada no momento da pausa
select a.id, a.reacted_at
  from ob_eng_actions a
 where a.routine_id = '<ROTINA>' and a.status = 'reacted'
   and a.reacted_at > timestamptz '<HORA DA PAUSA>' + interval '15 minutes';   -- VAZIO
```

### 🟢 Problemas Minor

**m1. `014_e2e_engajamento.test.sql`, linhas 252–264 (asserção 10): o caminho depende da hora do dia, apesar de as linhas 25–26 dizerem o contrário.**
O `ob_eng_tick` sai cedo quando **nenhuma** conta ativa do banco está na janela. O detalhe decisivo é o `not exists (... tmp_eng_budget ... in_window)`, que olha todas as `li_senders` ativas, reais incluídas.
- **Fora do horário das contas reais** (o review rodou às 03:50 UTC), a asserção passa pelo ramo `fora_da_janela`.
- **Durante o horário comercial**, passa pelo ramo `skipped_window >= 3`.

O veredito é o mesmo nos dois casos, mas o ramo por conta (o que prova que a janela é **da conta**, #21/#54) só é exercitado em parte do dia.
Correção: acrescentar um terceiro sender sintético `_e2e_c` em `_e2eopen`, fora de qualquer rotina. Isso força o caminho por conta; então asserte `fora_da_janela = false` e `skipped_window >= 1`.

**m2. `014_e2e_engajamento.test.sql`, linhas 304–308 (asserção 14) e 393–397 (asserção 19): cláusulas que conferem valor escrito pela própria suíte.**
- A 14 verifica `error_reason = 'no_posts'`, que a suíte gravou na linha 248.
- A 19 verifica `sentinela is null`, que a suíte gravou na linha 354.

O que a 14 realmente prova é "o tick não mexeu na Carla". A limpeza da sentinela é da edge (#4) e está coberta na suíte Node.
Correção: tirar essas cláusulas, ou renomear para o que elas provam.

**m3. `014_e2e_engajamento.test.sql`, linhas 442–443 (asserção 25): cláusula vazia por construção.**
`split_part(alert_key, ':', 3) = v_r` nunca casa chaves como `eng_error:<uuid>`, em que o uuid é a parte 2. Além disso, o `ob_alert_reconcile` ainda não tinha sido chamado nesse ponto. O peso da asserção está no `ob_engine_alerts()`.
Correção: `alert_key like 'eng\_%:' || v_r::text and alert_key not like 'eng_lifecycle:%'`.

**m4. `014_e2e_engajamento.test.sql`, linhas 340–346 (asserção 17): o zero não é atribuído à regra de "1 por pessoa por dia".**
O tick não devolve um contador desse motivo, e falta o lado positivo.
Correção: logo depois, recuar o `reacted_at` da reação da Ana 24h (dado sintético, dentro da transação) e conferir que o tick simulado passa a disparar 1 para ela.

**m5. `015_roteiro_dados_reais.test.sql`, linhas 120–125 (R08b): o nome promete mais do que a asserção confere.**
O `resumo` do `ob_eng_activate` **não tem** linha nem campo de horário. A execução confirma: vêm só `contas[].market = 'br'` e `mercado_rotina = 'us'`. A suíte deriva o fuso sozinha, então a R08b prova "o resumo traz o mercado da conta", não "a linha Horário sai de São Paulo". Essa linha é texto da skill, coberto só pelo `013 .unit`.
Correção: renomear.

**m6. `015_roteiro_dados_reais.test.sql`, linhas 136–140 (R09): a cláusula da fila não consegue falhar.**
O corpo do evento de ciclo de vida é `{"mode":"event"}`, sem o id da rotina (o 014 mostra isso na linha 191). Filtrar a fila pelo id da rotina nunca veria um disparo indevido.
Correção: contar `url like '%/ob-engine-alert'` com corpo `{"mode":"event"}` antes e depois, como a asserção 07 do 014.

**m7. `015_roteiro_dados_reais.test.sql`, linhas 157–163 (R13): o nome diz "pausar reversível", mas só o `encerrar` é conferido.**
Correção: acrescentar `and (v_j->>'reversivel') = 'true'`.

**m8. `GO-LIVE.md`, linhas 176–183 (consulta 5.3): compara com o teto de **hoje**, não com o do dia da reação.**
Depois que a piloto devolver o teto a 80 (linha 142), um estouro do teto 5 durante a piloto fica invisível.
Correção: dizer que a 5.3 roda **antes** de devolver o teto, ou anotar o teto da piloto e compará-lo literalmente.

**m9. `GO-LIVE.md`, linhas 197–198 (consulta 5.5): `unipile_account_id <> assigned_account_id` acusa redistribuição legítima.**
Quando uma conta sai da rotina, o RF-12 redistribui os leads, e esse é o motivo do #102. Na piloto com 1 conta não aparece; numa rotina com várias contas vira "sem rastro" falso.
Correção: conferir que a conta que reagiu pertence (ou pertenceu) à rotina, via `ob_eng_accounts`.

**m10. `GO-LIVE.md`, linhas 76 e 80, e 112–114: duas imprecisões menores.**
- A §3.2 diz "nunca por `INSERT`/`UPDATE` à mão" e o passo 0 é um `UPDATE` à mão. Vale explicitar a exceção: baixar o teto é o único gesto sem RPC, e é o gesto seguro.
- A consulta 3.3 b mostra todo o `net._http_response`, inclusive o outbound ao vivo, sem separar o que é da rotina.

**m11. `10_task.md`, linha 34: "a metade de máquina dos 18 passos rodou" não é exato.**
- O 015 não executa a metade de máquina do passo 2 (lista de campanhas pelo nome) nem a do passo 16 (estender prazo vencido e voltar ao resumo).
- A recusa por `duracao_vencida` do passo 16 está coberta sinteticamente (013, asserção 19, e 011).
- Os passos 1 e 14 não têm metade de máquina.

Correção: escrever "os passos de máquina 3–13, 15, 17 e 18; o 16 coberto sinteticamente pela 013".

**m12. `GO-LIVE.md`, linha 69: a duração de 3 dias da piloto é curta demais se ela for ativada numa sexta-feira.**
Hoje, 2026-09-11, é sexta. Três dias corridos a partir de hoje dão **uma** janela útil, porque as contas são seg–sex, e a rotina encerra na segunda antes de Nova York abrir. Para 5 pessoas e 1 curtida cada isso tende a bastar, mas deixa pouca margem para os critérios da §3.4 ("depois do primeiro dia útil com janela").
Correção: ativar na segunda, ou usar 5 dias.

## ✅ Destaques Positivos

- **O elo que faltava está bem feito.** O 014 lê o corpo que o `ob_eng_tick` realmente enfileirou em `net.http_request_queue` e chama a `ob_eng_record_action` com um mapeamento idêntico ao `recordEng` da `unipile-push`:
  - `reaction_type` com default `linkedin_like`;
  - `post_url` e `post_summary` vindos do corpo;
  - `account_id` do corpo.

  A asserção 13 confere a conta fixa, o `post_url` do candidato e o tipo. É a lição do #77 aplicada onde ela vale mais.
- **Chamadas simuladas das edges fiéis ao código:**
  - o `recordScreenedOut` na mesma ordem da edge (RPC primeiro, `upsertCandidate` com `safe=false` depois), com o mesmo payload `{source: 'ob-eng-scan-posts'}`;
  - as colunas do `upsertCandidate` batem uma a uma;
  - o payload de falha segue o `unipile-push` (`klass`, `noop`).
- **Lado positivo antes do negativo onde importa:**
  - 36 antes de 39 (parada);
  - 11 e 12 logo depois da 10 (janela), mudando só o mercado das contas;
  - a 18 exige o motivo específico (`skipped_cap = 1`) em vez de só "zero".
- **O truque `Etc/GMT±N` vale nas 24 horas UTC** (de `Etc/GMT-14` a `Etc/GMT+9`), e a suíte recusa rodar se a hora local não der 14.
- **Limpeza recortada por rotina (#74)**, checagem de resíduo no fim e md5 do ledger de produção. Depois das duas execuções deste review, o resíduo conferido de fora da transação estava limpo.
- **O 015 traz o valor que nenhuma suíte sintética alcança**, confirmado na execução:
  - 502 entram, 501 elegíveis, 1 bloqueio (Sunwest Bank, cliente);
  - alcance realista 400 para 501 pessoas, com `capacidade_menor_que_alvos`, o que confirma o #112;
  - aviso de mercado (conta BR em público US);
  - a lista de remoção manual real mostra **Karime Kumagai** como o perfil que curtiu.
- **As duas correções de suíte têm diagnóstico preciso.** A da 012 está certa, confirmada contra o texto em produção. A da 001 destravou uma suíte que abortava desde a 4.0.
- **O `GO-LIVE.md` é um checklist com evidência verificável, não uma lista de ✅.**
  - O item 1 está bem argumentado: o cron 38 lê `LI_PUSH_SECRET` do Vault, e a `ob-engine-alert` compara com o próprio `LI_PUSH_SECRET` e devolve 401 quando diverge.
  - O item 3 está marcado honestamente como "indireto".
  - Os bloqueios B1–B4 conferem com o estado real: plugin 0.4.0 sem commit na `feat/fase2a-reply-inbound`, sonda ainda publicada.
- **O arquivo bate com o banco:** o script do README reproduziu os 18 md5 idênticos.
- **Registros honestos:** 10.2 e 10.6 parciais com o motivo, a 10.0 desmarcada no `tasks.md`, o `CLAUDE.md` atualizado (v7, estado, lição nova) e os contratos #108–#113 com a regra que fica.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ⚠️ — convenções do CLAUDE.md respeitadas (Supabase-native, sem camadas, dry-run, tudo em transação que aborta, recorte por `alert_key`); ressalvas de asserção nos M1/M2 e m2–m7 |
| TypeScript/Node.js | ✅ — nenhum TS alterado pela 10.0; as três suítes Node foram reexecutadas e passam |
| REST/HTTP | ✅ (não aplicável — nenhuma edge alterada; corpos HTTP conferidos contra o código das edges) |
| Logging | ✅ (não aplicável) |
| React | ✅ (não aplicável — Playwright corretamente descartado; a superfície é o plugin) |
| Testes | ⚠️ — 014 e 015 reproduzíveis e seguros; um fixture diverge do produtor (M1), uma asserção antiga continua passando pela constraint errada (M2) e outra depende de um valor de produção (M3) |
| SQL do `GO-LIVE.md` | ⚠️ — tudo compila; 5.4 sem tolerância do pg_net (M4) e 5.6 cega à pausa manual (M5) |

## Recomendações

1. **Antes da primeira janela da piloto** (seg–sex, 9h em Nova York = 13:00 UTC no horário de verão):
   - corrigir a 5.4 (M4) e a 5.6 (M5) no `GO-LIVE.md`, porque elas decidem "escalar" ou "parar na hora";
   - decidir a duração contra o calendário (m12).
2. **Corrigir o fixture do 014 (M1)** com `p_backfill_recent := 3`, acrescentar ao teste Node o caso do `pickPosts` que mantém o fixture honesto e reexecutar o 014 **a partir do arquivo** (#110).
3. **Isolar a asserção 52 da 001 (M2)** e fazer o `expect_fail` conferir o nome da constraint.
4. **Trocar a asserção 67 da 001 (M3)** por uma checagem do default da coluna. Atualizar o item 4 e o item 11 do `GO-LIVE.md` e o critério de resíduo do README ("1 rotina"), que o go-live já tornou falsos. Depois, reexecutar a 001 com a piloto existindo.
5. **Aplicar os minor de asserção** (m1–m7), sobretudo o m1: um terceiro sender sintético aberto torna a asserção 10 igual a qualquer hora.
6. **Ajustar o texto da 10.2 no `10_task.md`** (m11) e as notas das consultas 5.3, 5.5 e 3.3 b (m8–m10).
7. **Registrar como observação de produto para depois da piloto** (fora da 10.0): reações podem sair alguns minutos depois do fim da janela por causa da drenagem do pg_net. Se isso incomodar, a correção é no tick, não disparando reação nos últimos minutos da janela, e não na métrica.

## Veredito

**MUDANÇAS SOLICITADAS.** Nenhum defeito de produto apareceu, e este review confirma isso: o E2E (45/45) e o roteiro com dados reais (16/16) se reproduzem a partir dos arquivos, com o banco no estado novo da piloto e sem resíduo. As duas suítes novas são seguras por construção. A entrega é boa e o registro, franco.

O status vem de cinco achados major, e todos têm correção de poucas linhas:
- **M4 e M5** são urgentes pelo momento: estão nas consultas que vão julgar a piloto que acabou de ser montada. Uma manda parar por um comportamento correto; a outra dá "parada efetiva" sem ter visto a pausa.
- **M1 e M2** são a mesma família de falso verde que a 10.0 foi criada para caçar: um fixture que o produtor não gera e uma CHECK testada pela constraint vizinha.
- **M3** faz uma suíte ficar vermelha pelo próprio go-live.

Próximos passos: aplicar 1–4 das Recomendações, reexecutar 001 e 014 a partir dos arquivos, atualizar os placares e os critérios de resíduo no README e no `GO-LIVE.md`, e só então marcar a 10.0 como concluída no `tasks.md` (ainda pendentes de outras frentes: B1, B2 e a própria piloto).

---

## Resolução dos achados (2026-09-11, depois do review)

Todos os achados foram tratados. Os placares abaixo saíram de rodar os **arquivos salvos** depois da última edição (#110).

| Achado | O que foi feito |
|---|---|
| **M1** | `014`: as duas criações usam `p_backfill_recent := 3`, com o motivo no comentário. `ob-eng-scan-posts.unit.test.mjs` ganhou o teste do `pickPosts` com as publicações de 3h e 26h (backfill 1 → uma; 3 → duas). Contrato #115 |
| **M2** | `001`: `expect_fail` aceita o nome da constraint (`get stacked diagnostics … constraint_name`), com `drop` da versão de 4 argumentos. As 47–52 conferem o nome; a 52 grava `status='failed'` e agora sai `ob_eng_actions_undone_check` |
| **M3** | `001` asserção 67 confere `column_default` e `is_nullable` (`80/NO`). `GO-LIVE.md` itens 4 e 11 e o critério de resíduo do README reescritos sem número de rotinas |
| **M4** | `GO-LIVE.md` 5.4 com 15 min de tolerância no fim (hora e dia medidos em `reacted_at - 15 min`); critérios da §3.4 falam da tolerância. Contrato #114 |
| **M5** | `GO-LIVE.md` 5.6 dividida: (a) exige conferir antes que o evento existe; (b) nova, para a pausa por `UPDATE`, usando a hora anotada. A §4 manda anotar a hora |
| m1 | `014`: conta `_e2e_c` aberta e fora de rotina; a asserção 10 exige `fora_da_janela` falso e `skipped_window = 3` (conferido contra o código do tick: a saída antecipada olha todas as contas ativas, e o lote de varredura está vazio naquele ponto) |
| m2 | `014`: a 19 perdeu a cláusula da sentinela escrita pela suíte; o nome da 14 passou a dizer o que ela prova (o tick não mexe no lead) |
| m3 | `014` asserção 25 filtra por `eng\_%:<rotina>` e pelas chaves `eng_account_down` das contas sintéticas |
| m4 | `014` asserção 17 com lado positivo: reação da Ana recuada 24h → 1 no lote simulado; recuo desfeito antes dos ticks reais seguintes |
| m5 | `015` R08b renomeada para o que confere |
| m6 | `015` R09 por delta dos corpos `{"mode":"event"}` na fila |
| m7 | `015` R13 confere `reversivel = true` no pausar e `aplicou = false` nos dois |
| m8 | `GO-LIVE.md` 5.3: nota de rodar antes de devolver o teto |
| m9 | `GO-LIVE.md` 5.5: `sem_rastro` não usa mais a conta atribuída hoje; `conta_mudou` separado |
| m10 | `GO-LIVE.md` §3.2 declara a exceção do `UPDATE` do teto; 3.3 b avisa que inclui o tráfego do outbound |
| m11 | `10_task.md` 10.2 lista os passos cobertos (3–13, 15, 17, 18), o 16 sintético e os sem metade de máquina |
| m12 | `GO-LIVE.md` §3.1 registra que 3 dias a partir de uma sexta dão uma janela útil |
| Recomendação 7 | Registrada como contrato #114, fora da 10.0 |

**Placares:** 001 **68/68** · 014 **45/45** · 015 **16/16** · varredura Node **60/60**. Resíduo conferido de fora da transação: nenhuma rotina, conta, mercado ou lead de teste; nenhuma rotina `active`; 1 linha no ledger; 0 `undone`.

**Fato novo durante a correção:** às 04:20 UTC o Rodrigo Gardin criou pela skill publicada a rotina `Engagement Networking - Rodrigo - Set/26` (`paused`, 0 pessoas) **na mesma conta da piloto**. O teto é por conta (#43) e está em 5 por causa da piloto, então a ativação da piloto ficou para confirmação.

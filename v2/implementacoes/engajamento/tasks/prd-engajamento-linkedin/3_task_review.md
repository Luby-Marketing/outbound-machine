# Review: Task 3.0 - Executor `unipile-push`: ações `react`/`unreact`

**Revisor**: AI Code Reviewer
**Data**: 2026-09-09
**Arquivo da task**: 3_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A tarefa entregou muito mais do que "duas ações numa edge": diagnosticou três erros da techspec
contra a doc real do provedor, descobriu que `ob_activities` é inviável para rotina standalone e
respondeu com uma tabela append-only própria, e moveu a escrita do ledger para uma RPC plpgsql
atômica — exatamente onde o `CLAUDE.md` manda a regra de negócio morar. A suíte de 57 asserções é
séria: usa `has_table_privilege()` em vez de `information_schema`, exige SQLSTATE em cada
`expect_fail`, e pegou um defeito real de cascade (teste 51). Verifiquei tudo contra o banco vivo,
não contra os docs.

**Não há regressão** em `invite`/`message`/`withdraw`/`lookup` — comprovado abaixo.

O que impede a aprovação são três buracos de *guarda*, todos no caminho novo, todos concretos:

1. o `unreact` devolve `ok:true` (HTTP 200) numa situação em que a curtida continua viva no
   LinkedIn — é dizer "desfeito" para o usuário sem ter desfeito, na única ação que o `CLAUDE.md`
   exige confirmar;
2. a trava do RF-06 é *fail-open* no estado `assigned_account_id IS NULL`, que a própria migration
   003 declara suportado — abre a porta para reagir por uma conta fora da rotina;
3. nada no caminho novo lê `ob_eng_routines.status` nem `ob_eng_targets.status`, então a parada de
   emergência do `CLAUDE.md` não para as chamadas já enfileiradas no `pg_net`.

Nenhum dos três exige redesenho: são 3 a 8 linhas cada, no arquivo que já lê o target.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `../../../../../v2/implementacoes/fase2/unipile-push.index.ts` | ⚠️ Problemas | 3 críticos, 3 major, 3 minor |
| `../../../../../v2/implementacoes/fase2/edge-functions/unipile-push/index.ts` | ✅ OK | 0 (espelho byte-idêntico, conferido com `diff`) |
| `../../004_ob_eng_events.sql` | ✅ OK | 0 |
| `../../005_ob_eng_record_action.sql` | ⚠️ Problemas | 2 major |
| `../../004_005_executor.test.sql` | ⚠️ Problemas | 1 major (lacunas) |
| `../../README.md` | ⚠️ Problemas | 1 major (contradição #11 × #17/#20) |
| `3_task.md` | ⚠️ Problemas | 2 minor (bookkeeping) |

### Verificação contra o banco vivo (fonte de verdade)

Feito com a MCP do Supabase em `pbvjsixlqnuzcnqahbxu`, não a partir dos docs:

| Conferido | Resultado |
|---|---|
| Edge implantada × arquivo local | `unipile-push` v28, `verify_jwt=false`, **conteúdo idêntico** ao `fase2/unipile-push.index.ts` |
| Migrations | `ob_eng_events_v1`, `ob_eng_record_action_v1`, `ob_eng_events_lead_cascade_fix` aplicadas |
| RLS/grants de `ob_eng_events` | RLS on · `anon` sem nenhum privilégio · `authenticated` só `SELECT` |
| RPC `ob_eng_record_action` | `SECURITY DEFINER`, owner `postgres`, `search_path=public, extensions, pg_temp`, execute **só** `service_role` (`anon`/`authenticated`/`public` = false) |
| `get_advisors(security)` | **zero** menções a `ob_eng*` — nenhum aviso novo introduzido |
| Estado das tabelas | 0 rotinas / 0 targets / 0 ações / 0 eventos — nada em produção ainda |
| `li_senders.daily_react_cap` | existe nas 13 contas |

Também rodei quatro sondas na RPC dentro de uma transação com `rollback` (resultados citados nos
problemas 4, 5 e 8 abaixo).

## Problemas Encontrados

### 🔴 Problemas Críticos

---

#### C-1. `unreact` devolve `ok:true` com a curtida ainda viva no LinkedIn

**Arquivo**: `fase2/unipile-push.index.ts`, linhas **385–397** (e a origem em **72–80**)

O laço de variantes só continua em 404/405. Em qualquer outro status ele classifica com
`reactionNoop()` e, se houver no-op, retorna **HTTP 200 `{ok:true, noop:...}`**:

```ts
return noop
  ? j({ ok: true, noop, status: r.status, action_id: rec?.action_id, tried })
  : j({ ok: false, ... }, 502);
```

**Cenário concreto** (entrada → resultado errado):

1. Usuário confirma "desfazer as reações do lead X" (RF-11/RF-16).
2. Variante `v1` → 404 (a rota não existe na v1 — é o achado da própria tarefa). Segue.
3. Variante `v2-dsn` (`https://api50.unipile.com:18017/api/v2/...`) → 404. Segue.
4. Variante `v2-shared` (`https://api.unipile.com/v2/...`) → **401**, porque a chave da instância
   dedicada não vale no host compartilhado.
5. `reactionNoop(401, …)` → `"account_unavailable"` (linha 77).
6. A edge grava `failed`, e retorna **`{ok:true, noop:"account_unavailable"}` com status 200**.

Resultado: a curtida **continua no post do prospect**, o chamador vê `ok:true`, e a skill diz ao
usuário não-técnico que foi desfeito. É precisamente o que o `CLAUDE.md` proíbe: *"Undo is a real
reversal"* e *"hide the machine, never hide a business decision"*.

O erro de fundo é semântico: **RF-15 ("sem ação não é erro") vale para o que a rotina faz sozinha,
não para uma reversão que o usuário confirmou.** Aplicar `reactionNoop` no caminho do `unreact`
mistura as duas coisas.

Atenuante real: a RPC não rebaixa `reacted`→`failed` (linhas 82–86 do 005), então a linha do ledger
**continua `reacted`** e um retry ainda consegue desfazer. O direito de desfazer não se perde — o
que se perde é a verdade dita ao usuário.

**Correção sugerida** — no `unreact`, no-op nunca é sucesso:

```ts
if (r.status !== 404 && r.status !== 405) {
  const noop = reactionNoop(r.status, data);
  const cls  = classifyLiError(r.status, data);
  const rec  = await recordEng("failed", { /* ...igual... */ });
  // RF-11: so ha "desfeito" quando o provedor confirmou a remocao.
  return j({ ok: false, undone: false, reason: noop ?? cls, status: r.status,
             action_id: rec?.action_id, tried, raw: data }, 502);
}
```

E o mesmo para o retorno das linhas 402–407 (que já está correto: `ok:false`, 502).

---

#### C-2. A trava do RF-06 é *fail-open* quando `assigned_account_id IS NULL`

**Arquivo**: `fase2/unipile-push.index.ts`, linhas **289–293**

```ts
if (tgt.assigned_account_id && tgt.assigned_account_id !== accountId) {
  return j({ error: "account_id difere da conta fixa do lead (RF-06)", ... }, 409);
}
```

O `&&` transforma o guarda em no-op quando a conta fixa é nula. E nula **é estado suportado**: a
migration `003_ob_eng_hardening.sql`, linha 83, diz explicitamente *"assigned_account_id nullable +
MATCH SIMPLE => target sem conta continua ok"*, e é exatamente o estado transitório da
redistribuição do RF-12.

**Cenário concreto**:

1. RF-12: o usuário remove a conta A da rotina. A redistribuição zera `assigned_account_id` dos
   leads dela antes de reatribuir.
2. Uma chamada `react` para a conta A **já enfileirada no `pg_net`** drena nesse intervalo
   (o `CLAUDE.md` mede ~2 min de atraso e rajadas de 17 chamadas/segundo).
3. `tgt.assigned_account_id` é `null` → o guarda passa.
4. A reação sai **pela conta A, que não está mais na rotina**.
5. O ledger aceita: a FK de `ob_eng_actions.unipile_account_id` aponta para `li_senders`, não para
   `ob_eng_accounts` (conferido no banco).
6. `ob_eng_health.accounts_usage` itera **`ob_eng_accounts` da rotina** — a conta A não aparece
   mais lá. O consumo do `daily_react_cap` de uma conta de envio **ao vivo** fica invisível no
   status.

Isto é o dano de "conta errada" que a revisão pediu para procurar, e ele está aberto justamente na
janela que o RF-12 cria.

**Correção sugerida** — exigir conta fixa e conferi-la contra a rotina, no mesmo `select` que já
existe (sem round-trip extra):

```ts
const { data: tgt, error: tgtErr } = await sb.from("ob_eng_targets")
  .select("id, routine_id, lead_id, status, assigned_account_id, ob_eng_routines(status)")
  .eq("id", target_id).maybeSingle();
...
// RF-06: sem conta fixa nao ha reacao. Nulo e estado de redistribuicao (RF-12),
// nao autorizacao para usar qualquer conta.
if (!tgt.assigned_account_id) {
  return j({ ok: true, noop: "no_assigned_account" });
}
if (tgt.assigned_account_id !== accountId) {
  return j({ error: "account_id difere da conta fixa do lead (RF-06)",
             expected: tgt.assigned_account_id }, 409);
}
```

---

#### C-3. A parada de emergência não para nada: nem `routine.status` nem `target.status` são lidos

**Arquivo**: `fase2/unipile-push.index.ts`, linhas **281–283** (o `select` do target) e todo o bloco
269–408

O `select` pega `id, routine_id, lead_id, assigned_account_id` — e mais nada. O caminho
`react` nunca consulta `ob_eng_routines.status` nem `ob_eng_targets.status`.

**Cenário concreto** (é a parada de emergência que o próprio `CLAUDE.md` documenta):

1. O usuário diz "pare a rotina agora". A skill roda
   `UPDATE ob_eng_routines SET status='paused' WHERE id=…`.
2. O `ob_eng_tick` já disparou os `net.http_post` do ciclo. Pelo `CLAUDE.md`: *"`net.http_post` é
   enfileirado pelo cron e drenado depois pelo pg_net em rajadas (medido ~2 min depois, 17 chamadas
   num segundo)"*.
3. Essas 17 chamadas chegam na edge **depois** do `paused`.
4. A edge reage em 17 prospects reais, por contas de envio ao vivo, e grava tudo no ledger.
5. O usuário foi informado que parou.

O mesmo vale para o RF-10 por lead: um target `stopped` continua recebendo reação, porque
`tgt.status` nem é lido.

Sei que o `CLAUDE.md` diz que regra de negócio mora na RPC e a edge é adaptador fino — mas isto não
é pacing nem cap, é **guarda de autorização**, e a edge é o último ponto onde ainda dá para não
tocar o LinkedIn. O custo é zero: o `select` do target já acontece.

**Correção sugerida**:

```ts
// (usando o select embutido da correcao C-2)
const routineStatus = (tgt as any).ob_eng_routines?.status;
if (action === "react") {
  // A parada e imediata: o pg_net drena em rajada DEPOIS do cron, entao a edge
  // e o ultimo ponto que ainda pode nao tocar o LinkedIn (RF-10 / parada de emergencia).
  if (routineStatus !== "active") return j({ ok: true, noop: `routine_${routineStatus}` });
  if (tgt.status !== "active")    return j({ ok: true, noop: `target_${tgt.status}` });
}
// unreact continua permitido com rotina paused/completed: desfazer e o oposto de agir.
```

Note o assimétrico deliberado: `unreact` **precisa** funcionar com a rotina parada — é justamente
o cenário "parei e agora quero desfazer".

---

### 🟡 Problemas Major

---

#### M-1. `reactions_done` conta em dobro sob concorrência (corrida leitura-antes-do-upsert)

**Arquivo**: `engajamento/005_ob_eng_record_action.sql`, linhas **60–62** e **107** e **113**

```sql
select status into v_prev from public.ob_eng_actions
 where target_id = p_target_id and post_id = p_post_id;   -- linha 60-62
...
v_counted := (p_outcome = 'reacted' and (v_prev is null or v_prev not in ('reacted','undone')));
...
reactions_done = t.reactions_done + case when v_counted then 1 else 0 end;
```

O `v_prev` é lido **antes** do upsert, em READ COMMITTED. **Cenário concreto**:

1. Duas chamadas `react` para o mesmo `(target_id, post_id)` drenam quase juntas do `pg_net` —
   plausível quando a primeira ainda está em voo e o tick reenfileira, ou no retry após um 500.
2. Tx A: `select` → sem linha. `v_counted = true`. `insert` (não commitado).
3. Tx B: `select` → **sem linha** (A ainda não commitou). `v_counted = true`. `insert` **bloqueia**
   no índice único.
4. A commita. B acorda, cai no `on conflict do update` — o ledger fica com **1 linha só** (o guarda
   de idempotência funciona).
5. Mas ambas já calcularam `v_counted = true`, e ambas rodam `reactions_done + 1` →
   **`reactions_done = 2` para uma única reação**.

Consequência: o teto por lead do RF-05 se esgota antes da hora e `ob_eng_targets.reactions_done`
diverge do ledger (que o RF-14 vai mostrar ao usuário). A direção é fail-safe (reage de menos, não
de mais), por isso é major e não crítico — mas é o contador de que todo o cap depende.

O teste 11 da suíte prova a idempotência **sequencial**; a concorrente não é coberta.

**Correção sugerida** — derivar o contador do ledger em vez de incrementar, o que é exato,
idempotente e imune à corrida (as duas transações já se serializam na linha do ledger):

```sql
update public.ob_eng_targets t set
  reactions_done  = (select count(*) from public.ob_eng_actions x
                      where x.target_id = p_target_id
                        and x.status in ('reacted','undone')),
  ...
```

Semântica preservada: `undone` continua consumindo cota (teste 28) porque entra no `count`.

---

#### M-2. `reactionNoop` mascara falha global de credencial como "conta indisponível" por lead

**Arquivo**: `fase2/unipile-push.index.ts`, linhas **76–77**

```ts
if (s.includes("disconnected") || s.includes("credentials") || s.includes("unauthorized_account")
    || s.includes("account_mismatch") || status === 401 || status === 403) return "account_unavailable";
```

`status === 401` cru não distingue **"a conta do LinkedIn desconectou"** (transitório, por conta,
RF-15 legítimo) de **"o `UNIPILE_API_KEY` da edge expirou/está errado"** (erro de configuração,
global, que precisa gritar).

**Cenário concreto**:

1. A chave `UNIPILE_API_KEY` é rotacionada no painel da Unipile e o Edge Secret não é atualizado.
2. **Toda** chamada `POST /api/v1/posts/reaction` → 401.
3. Cada lead vira: ledger `failed`, `ob_eng_targets.error_reason='account_unavailable'`, e resposta
   **HTTP 200 `{ok:true, noop:"account_unavailable"}`**.
4. O `ob_eng_tick` conta sucesso, não faz backoff, e varre a rotina inteira marcando todo mundo.
5. O diagnóstico no status (RF-14) diz "contas indisponíveis" — e alguém vai reconectar contas do
   LinkedIn que estão perfeitamente conectadas.

É a lição literal do `CLAUDE.md`: *"An empty `catch {}` plus a silent fallback turns a transient
failure into a permanent wrong diagnosis. Two IMAP-poller bugs were misdiagnosed for days this
way. Distinguish transient from configuration errors."*

**Correção sugerida** — só tratar como no-op de conta quando o provedor **disser** que é a conta;
401/403 sem tipo reconhecido é erro de configuração e sobe:

```ts
function reactionNoop(status: number, data: any): string | null {
  const s = (String(data?.type ?? "") + " " +
             String(data?.message ?? data?.detail ?? data?.title ?? "")).toLowerCase();
  if (s.includes("already_reacted") || s.includes("already reacted")) return "already_reacted";
  // So o que o provedor identifica como problema DA CONTA e no-op por lead.
  // 401/403 sem tipo = chave da edge errada: erro de configuracao, tem de gritar.
  if (s.includes("disconnected") || s.includes("credentials_expired")
      || s.includes("unauthorized_account") || s.includes("account_mismatch")) {
    return "account_unavailable";
  }
  if (status === 404 || s.includes("not_found")) return "post_not_found";
  return null;
}
```

(Deliberadamente removi `s.includes("credentials")` genérico, que casa tanto com a credencial da
conta quanto com a da API.)

---

#### M-3. Reação órfã: sucesso no provedor + falha na RPC não deixa rastro em lugar nenhum

**Arquivo**: `fase2/unipile-push.index.ts`, linhas **320–322**, **131–146** e **411–414**

```ts
if (r.ok) {
  const rec = await recordEng("reacted", { p_payload: { api: "v1", http: r.status } });   // 321
  ...
}
...
} catch (e) {
  if (row) await sb.from("li_outbox").update({ ... }).eq("id", row.id);                    // 412
  return j({ error: String(e) }, 500);                                                     // 413
}
```

A janela entre o `200` do provedor e o commit da RPC é inerente (não há transação distribuída) — a
decisão de fazer a RPC atômica é a resposta certa e não é o problema. O problema é o que sobra
quando ela falha:

- `row` é **null** em `react`/`unreact` (não há `outbox_id`), então a linha 412 não faz nada;
- **não existe um único `console.error`** no bloco novo;
- o `post_id` só existe no corpo do 500 devolvido ao `pg_net`, que é descartado.

**Cenário concreto**: a reação é curtida no post do prospect; a RPC falha (timeout de statement,
blip com o PostgREST, ou o CHECK de payload da sonda abaixo); a edge devolve 500; **não há linha no
ledger, não há evento, não há log** — a curtida fica viva sem ninguém saber que ela existe, e o
`unreact` (linha 348, `if (!prev) return noop:"nothing_recorded"`) nunca vai achá-la.

Ela **se auto-cura** se o tick reagir de novo no mesmo post (o provedor devolve `already_reacted` e
a linha 328–331 grava `reacted` — esse caminho está bem pensado). Mas isso depende de o 6.0 fazer
retry e de o 4.0 ainda listar aquele post na próxima varredura. Nada nesta tarefa garante os dois.

Confirmei experimentalmente uma causa real de falha da RPC (`004_ob_eng_events.sql` linha 44,
`char_length(payload::text) <= 2048`): sonda em transação revertida, `p_payload` com 2100 chars →
`ABORTOU 23514` e a linha do ledger ficou **`<inexistente>`**. Ou seja, um CHECK de *logging*
descarta a prova da reação. Hoje o payload real é pequeno (`{api,http}`, ou `{variant,http,tried}`),
então a probabilidade é baixa — mas o modo de falha é exatamente o que o `CLAUDE.md` chama de
inaceitável.

**Correção sugerida** (duas, ambas baratas):

```ts
// 1) rastro obrigatorio: o post_id nunca pode existir so na memoria do processo.
if (r.ok) {
  try {
    const rec = await recordEng("reacted", { p_payload: { api: "v1", http: r.status } });
    return j({ ok: true, status: r.status, action_id: rec?.action_id, counted: rec?.counted });
  } catch (e) {
    // REACAO VIVA SEM LEDGER: o unico rastro possivel. Sem isto o post_id se perde.
    console.error("ORFA react ok mas ledger falhou:",
      JSON.stringify({ routine_id, target_id, lead_id, account: accountId, post_id, reaction }));
    throw e;
  }
}
```

```sql
-- 2) no 005: o log nunca pode derrubar o ledger. Trunca em vez de rejeitar.
--    (mantendo o CHECK da 004 como rede de seguranca contra INSERT direto)
v_payload := coalesce(p_payload, '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(...));
if char_length(v_payload::text) > 2048 then
  v_payload := jsonb_build_object('outcome', p_outcome, 'truncated', true,
                                  'error_reason', left(coalesce(p_error_reason,''), 200));
end if;
```

---

#### M-4. A RPC aceita `undone` sem linha prévia e fabrica um `reacted_at` que nunca existiu

**Arquivo**: `engajamento/005_ob_eng_record_action.sql`, linhas **68–78**

```sql
case when p_outcome in ('reacted','undone') then v_now end,   -- reacted_at
case when p_outcome = 'undone'              then v_now end,   -- undone_at
```

**Confirmado por sonda** (transação revertida): `ob_eng_record_action(..., 'urn:li:activity:P1',
'undone', 'linkedin_like')` **sem linha prévia** → cria linha `status='undone'` com
`reacted_at` preenchido e `previous = <null>`.

Consequências, todas verificáveis no banco:

- `ob_eng_health.accounts_usage.used_today` conta `status in ('reacted','undone') and reacted_at
  = hoje` (conferi a definição da view) → uma reação **que nunca aconteceu** consome o
  `daily_react_cap` de uma conta de envio ao vivo;
- o `react` daquele post fica **permanentemente bloqueado**: a linha 307 da edge devolve
  `skipped: "undone_by_user"` para qualquer `status='undone'`;
- o RF-14 mostra ao usuário uma reação desfeita que nunca foi feita.

Hoje a edge protege (linha 348 barra `unreact` sem `prev`). Mas o contrato #16 do README declara a
RPC como **o único caminho de escrita do ledger**, herdado pela 4.0 e adiante — a invariante tem de
estar na RPC, não só no chamador de hoje.

**Correção sugerida**:

```sql
  -- 'undone' e reversao: so existe sobre uma reacao registrada. Sem linha previa
  -- fabricaria reacted_at, consumindo cap e bloqueando o react daquele post.
  if p_outcome = 'undone' and v_prev is null then
    raise exception 'ob_eng_record_action: undone sem reacao registrada (target=%, post=%)',
      p_target_id, p_post_id using errcode = '22023';
  end if;
```

(logo depois do `select status into v_prev`, linha 62)

---

#### M-5. Não existe teste repetível da edge — os 10/10 foram manuais e não estão no repo

**Arquivos**: `3_task.md` linhas **51–53**, `engajamento/` (nenhum `*.test.ts`)

Os requisitos da tarefa pedem *"Testes unitários — mock só do fetch Unipile: mapeamento
`react`→POST e `unreact`→DELETE; gravação no ledger; `UNIQUE(target_id,post_id)` como guarda;
`classifyLiError`; gate `x-li-secret`"*, e a skill `vitest`/`testing-boss` está declarada no bloco
`<skills>`.

Procurei no repo `outbound_machine` inteiro: existe **um** `deno.json` e **nenhum** `*.test.ts` /
`*.spec.ts` / `vitest.config.*`. Os 10 cenários HTTP da tabela de resultados foram chamadas
manuais contra a v28 implantada — ótimos como validação pontual, **zero** como rede de segurança.

Consequência concreta: a próxima pessoa que "simplificar o `unreact` para uma rota só" (que o
contrato #15 do README manda fazer assim que o teste real disser qual é) não tem nada que prove
que `v1Reaction()` continua traduzindo, que o gate continua fechado, ou que o short-circuit de
idempotência continua evitando a 2ª chamada ao provedor. As três funções puras —
`v1Reaction`, `v2Reaction`, `reactionNoop`, `classifyLiError` — são testáveis sem rede nenhuma.

**Correção sugerida**: `engajamento/unipile-push.react.test.ts`, rodável com
`deno test --allow-none`, cobrindo no mínimo: as 6 traduções `linkedin_*` → v1; o typo proposital
da v2; `reactionNoop` por status × `data.type` (incluindo o caso M-2); e o short-circuit com um
`fetch` mockado provando **zero** chamada quando `prev.status='reacted'`.

---

#### M-6. README: o contrato #11 contradiz os contratos #17 e #20 que esta tarefa acrescentou

**Arquivo**: `engajamento/README.md`, linhas **109–111** × **177–180** e **193–195**

- **#11** (tarefa 2.0): *"A taxa de falha em 2h tem de sair de `ob_activities`, não da view."*
- **#20** (tarefa 3.0): *"`ob_activities` não serve para engajamento… não tente 'espelhar em
  `ob_activities`' — vai bater em NOT NULL."*
- **#17** (tarefa 3.0): a taxa de falha sai de `ob_eng_events`, com índice já pronto.

A tarefa 3.0 acrescentou #17 e #20 mas **deixou #11 apontando para a tabela errada**. O README é
declaradamente "contratos herdados pelas tarefas 4.0+", e #11 é o contrato que a **8.0** vai ler
primeiro, pelo nome (`Alerta eng_error (tarefa 8.0)`).

**Correção sugerida**: reescrever a última frase de #11 para *"A taxa de falha em 2h tem de sair de
`ob_eng_events` (ver contrato #17) — não da view e não de `ob_activities` (ver #20)."*

---

### 🟢 Problemas Minor

**m-1. `v2-shared` manda a chave da instância para um host que não é o `UNIPILE_DSN`.**
`fase2/unipile-push.index.ts` linha 358: `https://api.unipile.com/v2/...` com o header `X-API-KEY`
da instância dedicada (`api50.unipile.com:18017`). Continua sendo domínio da Unipile — não é
vazamento para terceiro — mas é uma credencial saindo para um host não configurado, e o 401
esperado de lá é o gatilho do C-1. Quando o teste real 3.6b definir a rota, esta variante deve ser
a primeira a sair.

**m-2. Nenhum `AbortSignal.timeout` no laço de 3 variantes.** Linhas 367–371. As outras ações
fazem 1 fetch; o `unreact` faz até 3 sequenciais, dois deles contra hosts que podem nem responder.
Um host que pendura segura a edge até o limite da plataforma e o ledger não é tocado. É padrão
pré-existente do arquivo (não é regressão), mas o laço novo é o mais exposto. Sugestão:
`{ signal: AbortSignal.timeout(15000) }` nas três.

**m-3. `already_reacted` gravado como `reacted` torna uma curtida manual do dono da conta
"desfazível" pelo RF-11.** Linhas 328–331. Se a pessoa dona da `li_senders` já tinha curtido aquele
post à mão, a rotina registra a curtida como dela e um undo futuro vai removê-la, além de consumir
`max_per_lead`. A decisão está bem justificada no comentário (sem a linha, a curtida ficaria viva e
inalcançável) e eu concordo com o trade-off — só vale registrar o efeito colateral, e talvez marcar
`p_payload.origin='pre_existing'` para o RF-14 poder diferenciar.

**m-4. Critério de sucesso diz 403, o código devolve 401.** `3_task.md` linha 46 (*"Chamada sem
`x-li-secret` válido → 403 (fail-closed)"*) × `unipile-push.index.ts` linha 96 (`401`). O código
está **certo** — é o padrão do motor para `invite`/`message`, e a própria tabela de resultados da
tarefa registra `401`. Corrigir o critério na spec, não o código. (Só o caso "`LI_PUSH_SECRET` não
configurado" devolve 403, linha 95, e isso está semanticamente correto.)

**m-5. Bookkeeping do `3_task.md`.** As três linhas de "Testes da tarefa" (51–53) estão todas `[ ]`
apesar de 57/57 + 10/10 terem rodado, e a 3.5 está `[x]` embora a conclusão real seja "não há o que
corrigir na v1". Deixar 51 e 52 desmarcadas está correto *se* for pelo M-5 acima (não há teste
unitário no repo) — mas então vale dizer isso na linha, senão parece esquecimento.

## ✅ Destaques Positivos

- **Verificou o provedor em vez de acreditar na techspec.** Os três achados (valor nu na v1, a v1
  não documentar remoção, `post_id` = `social_id`) não são detalhe: o terceiro sozinho evitaria que
  o `UNIQUE(target_id, post_id)` rachasse e o undo ficasse cego. Documentados no cabeçalho do
  arquivo, no README (#13–#15) e na task — nos três lugares onde alguém vai olhar.
- **Não "corrigiu" o typo `linkedin_insighful`.** `v2Reaction()` injeta o erro de propósito, com
  comentário explicando por quê. É exatamente o tipo de coisa que a próxima pessoa "arruma" e
  quebra.
- **A decisão de `ob_eng_events` em vez de afrouxar `ob_activities`** está certa e bem argumentada:
  não mexer em NOT NULL de uma tabela de ~137k linhas lida pelo `ob_tick` e por 3 views. E o
  subproduto — histórico imutável — resolve o contrato #11 de graça.
- **A RPC atômica é a leitura correta do `CLAUDE.md`**: regra de negócio em plpgsql, edge como
  adaptador fino, um único caminho de escrita do ledger (reusado pela 4.0 com `screened_out`).
- **"Nunca rebaixar `reacted`/`undone` para `failed`"** (005, linhas 82–86) é a decisão mais
  importante do arquivo, e está certa. Confirmei em sonda: `screened_out` depois de `reacted`
  mantém `reacted`, e um `failed` de undo grava `error_reason` sem tocar no status. É o que
  preserva o direito de desfazer.
- **`reacted_at` preservado no `coalesce`** (linha 89): re-carimbar mudaria o dia e falsearia o
  `used_today` da view. Detalhe fácil de errar, pego.
- **Sucesso limpa a sentinela do target** (linhas 119–121) — sem isso o lead `no_posts` que voltou
  a publicar ficaria em `leads_no_post` para sempre. É o contrato #4 sendo honrado por código, não
  por documentação.
- **Fuso do mercado *da conta*, não da rotina** (linhas 54–58), coerente com
  `ob_eng_health.accounts_usage` (que usa `smc`, o market config do sender) — conferi as duas
  definições e batem. Numa rotina BR com conta US isso é a diferença entre estourar o cap e não.
- **A suíte de 57 asserções** evita as três armadilhas certas: SQLSTATE explícito no `expect_fail`,
  `has_table_privilege()` em vez de `information_schema`, e baseline relativo para `used_today`.
  E o teste 51 **pegou um defeito real** de cascade composto — teste que encontra bug é teste bom.
- **Segurança impecável no que foi entregue.** Conferido no banco vivo: RLS ligada, `anon` sem
  nenhum privilégio (inclusive `TRUNCATE`, que ignora RLS), `authenticated` só `SELECT`, RPC
  `SECURITY DEFINER` com `search_path` fixo terminando em `pg_temp` e execute exclusivo de
  `service_role`. `get_advisors(security)` não retorna **nenhuma** menção a `ob_eng*`.
- **Zero regressão, comprovada e não assumida.** O `diff` do espelho é idêntico; a v28 implantada
  é byte-idêntica ao arquivo local; o gate das linhas 92–97 só acrescentou dois nomes de ação; os
  blocos `lookup`/`invite`/`message`/`withdraw` estão intocados; e a divisão
  `dsnRoot()`+`apiBase()` produz string idêntica ao `apiBase()` canônico do motor (comparei com
  `fase2/unipile-accept-reconcile.index.ts` linhas 9–13 — mesma normalização, mesmo resultado).
- **Honestidade sobre a pendência.** A tarefa diz, sem enfeite, que o RF-11 não está provado contra
  o provedor enquanto a 3.6b não rodar, e que a estratégia de 3 variantes é temporária. Isso vale
  mais do que um checkbox marcado.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ⚠️ (funções puras e nomes em inglês corretos; o bloco `react/unreact` tem ~140 linhas dentro do `Deno.serve` — acima do limite de 50 linhas por função; comentários abundantes, mas aqui são contrato de provedor, justificados) |
| TypeScript/Node.js | ⚠️ (`any` em `data`, `tgt`, `prev`, `rec` — padrão pré-existente do arquivo; `recordEng` devolve `Promise<any>`) |
| REST/HTTP | ❌ (C-1: 200 `ok:true` para uma reversão que não ocorreu; e 502 é usado corretamente para erro do provedor) |
| Logging | ❌ (M-3: nenhum `console.error` no caminho novo; o `catch` global só grava em `li_outbox`, que é sempre null aqui) |
| React | n/a |
| Testes | ⚠️ (banco: excelente, 57/57. Edge: nenhum teste repetível no repo — M-5) |
| Arquitetura Supabase-nativa (`CLAUDE.md`) | ✅ (plpgsql para regra de negócio, edge fina, sem ORM, sem camada de serviço, reúso de `classifyLiError` e do gate `x-li-secret`) |
| Segurança (RLS/grants/SECURITY DEFINER) | ✅ (conferido no banco vivo) |
| Não-negociáveis do `CLAUDE.md` | ⚠️ (`dry_run` presente e provado ✅; segredos só em Vault/Edge Secrets ✅; **parada de emergência não é honrada** ❌ — C-3; **"undo é confirmado"** ❌ — C-1) |

## Recomendações

Por ordem de risco para a produção, não por esforço:

1. **C-1 — `unreact` nunca devolve `ok:true` sem confirmação do provedor.** Uma linha. É a única
   correção que impede mentir para o usuário na ação que o `CLAUDE.md` manda confirmar.
2. **C-3 — ler `ob_eng_routines.status` e `ob_eng_targets.status` no `select` que já existe,
   e barrar `react` (só `react`).** Sem isso a parada de emergência documentada não para nada,
   porque o `pg_net` drena depois.
3. **C-2 — exigir `assigned_account_id` não-nulo e igual à conta recebida.** Fecha a janela de
   redistribuição do RF-12 contra uma reação por conta fora da rotina.
4. **M-2 — `reactionNoop` só trata como `account_unavailable` o que o provedor identifica como
   problema da conta.** 401/403 sem tipo é erro de configuração e tem de subir.
5. **M-4 — `raise exception` na RPC para `undone` sem linha prévia.** 4 linhas; blinda o contrato
   #16 antes que a 4.0 e a 6.0 sejam escritas em cima dele.
6. **M-1 — trocar o incremento por `count(*)` do ledger.** Elimina a corrida e alinha
   `reactions_done` com a fonte de verdade.
7. **M-3 — `console.error` com `post_id`/conta antes de propagar a falha do `recordEng`, e truncar
   o payload na RPC em vez de deixar o CHECK derrubar o ledger.** Duas mudanças pequenas que fazem
   a reação órfã ser recuperável em vez de invisível.
8. **M-6 — corrigir o contrato #11 do README** antes que a 8.0 seja escrita apontando para
   `ob_activities`.
9. **M-5 — `unipile-push.react.test.ts`** com as funções puras e o short-circuit mockado, **antes**
   de simplificar o `unreact` para uma rota só (contrato #15).
10. **Fechar a 3.6b.** Enquanto a rota do `unreact` for indefinida, o C-1 é mais provável de
    acontecer, não menos — as três variantes só existem por causa dessa indefinição. A saída (a) da
    task (pedir ao usuário a URL de um post do Rodrigo e extrair o `social_id`) custa uma pergunta
    e destrava tanto a prova do RF-11 quanto a simplificação.
11. **Depois, opcional**: extrair o bloco `react/unreact` para uma função nomeada (hoje ~140 linhas
    inline no `Deno.serve`) e tipar `recordEng`/`prev`/`tgt` com interfaces em vez de `any`.

## Veredito

**MUDANÇAS SOLICITADAS.**

O trabalho de fundo está certo e é acima da média: a escolha de tabela própria, a RPC atômica, o
não-rebaixamento do status, a preservação do `reacted_at`, o fuso do mercado da conta e a suíte de
57 asserções são decisões que só aparecem quando alguém entendeu o problema, e a segurança está
impecável no banco vivo. Também confirmei o que mais importava não quebrar: **`invite`, `message`,
`withdraw` e `lookup` estão intactos**, e a v28 implantada é idêntica ao snapshot no repo.

O bloqueio é de outra natureza. Os três críticos são **guardas que falham abertas** num subsistema
que aciona contas de LinkedIn reais e em uso no outbound ao vivo: um undo que se declara feito sem
ter sido (C-1), uma trava de conta que não trava no estado nulo que a 003 declara suportado (C-2),
e uma parada de emergência que não alcança o que o `pg_net` já enfileirou (C-3). Somados aos major
M-2 e M-4, o padrão é o mesmo e é o que o `CLAUDE.md` já registrou como lição cara: **um fallback
silencioso que transforma falha em diagnóstico errado permanente.**

Nenhuma das correções é estrutural. C-1 é uma linha; C-2 e C-3 cabem no `select` do target que já
existe, sem round-trip adicional; M-2 e M-4 são substituições locais. Estimo o conjunto em uma
sessão curta.

**Próximos passos, nesta ordem:**

1. Aplicar C-1, C-2, C-3 no `unipile-push.index.ts`; redeployar (v29) e atualizar os **dois**
   snapshots espelhados.
2. Aplicar M-4 e M-1 como uma migration `ob_eng_record_action_v2`; acrescentar as asserções
   correspondentes ao `004_005_executor.test.sql` (undone órfão rejeitado; `reactions_done`
   derivado do ledger) e rodar a suíte inteira de novo.
3. Corrigir o contrato #11 do README (M-6) e os checkboxes/critério 403→401 do `3_task.md`.
4. Escrever `unipile-push.react.test.ts` (M-5).
5. Só então fechar a **3.6b** com o `social_id` real, e imediatamente depois **simplificar o
   `unreact` para a rota única** que o teste apontar — o que remove por construção a variante
   `v2-shared` (m-1) e boa parte da superfície do C-1.

Feito isso, esta tarefa vira APROVADO com folga, e a 4.0 herda um contrato em que dá para confiar.

# Review: Task 8.0 - Alertas Discord (saúde/erro + ciclo de vida)

**Revisor**: AI Code Reviewer
**Data**: 2026-09-10
**Arquivo da task**: 8_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 8.0 entrega as duas faixas pedidas sem criar cron nem edge: três condições `eng_*` no detector
`ob_engine_alerts()` (10 → 13, com as 10 do motor reproduzidas **byte a byte** — conferido por md5 do
código sem comentários contra o `prosrc` vivo) e um modo de evento one-shot na edge `ob-engine-alert`
(v6 no ar, idêntica ao arquivo versionado) com `posted_at` + claim/unclaim como prova de entrega. A
armadilha do `transition='fired'` compartilhado com `ob_bounce_watch`/`ob_bounce_guard` está
**corretamente fechada nos quatro pontos** em que poderia vazar. O patch no `ob_eng_tick` está
aplicado e verificado (um escritor só). A qualidade do desenho é alta e a documentação é honesta.

O que reprova a task são três coisas, todas na fronteira entre "o contrato promete" e "o código faz":

1. uma **perda permanente de evento** quando o `fetch` do Discord *lança* em vez de devolver erro
   (exatamente o caso mais comum: reset de conexão/timeout) — `posted_at` fica marcado, `unclaim`
   nunca é chamado, e o contrato #82 promete "entrega exatamente uma vez, com retentativa";
2. `eng_error` conta como falha os **no-ops do RF-15** (`account_unavailable`, `post_not_found`,
   classificados pela própria `unipile-push` como "sem ação não é erro") — é o 🔴 falso-positivo que o
   contrato #85 diz que mata o canal, e é o quarto par simétrico da família #35/#53/#78;
3. `eng_stale` só enxerga defeito **depois** da varredura: como ele exige fila aprovada, todo modo de
   morte do lado do *scan* (balde de leitura nunca semeado, edge de varredura quebrada) é invisível —
   e é justamente o caso que o `detail` e o contrato #88 dizem denunciar.

Nada disso é risco de ato público indevido: o pior efeito é alerta que não chega, alerta duplicado ou
🔴 em silêncio legítimo. Mas a 8.0 **é** o subsistema de observabilidade, e os três defeitos atingem a
promessa central dela.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `engajamento/012_ob_eng_alerts.sql` | ⚠️ Problemas | 2 major, 2 minor |
| `fase2/ob-engine-alert.index.ts` (v6 no ar) | ❌ Crítico | 1 crítico, 1 major |
| `engajamento/009_ob_eng_tick.sql` (patch) | ✅ OK | 0 |
| `engajamento/012_ob_eng_alerts.test.sql` | ⚠️ Problemas | 2 minor |
| `engajamento/ob-engine-alert.unit.test.mjs` | ⚠️ Problemas | 1 minor |
| `engajamento/011_ob_eng_ops.test.sql` (correção #90) | ✅ OK | 0 |
| `fase2/ob_engine_alerts.sql` (snapshot antigo) | ⚠️ Problemas | 1 major |
| `engajamento/011_ob_eng_ops.sql` (snapshot) | ⚠️ Problemas | (mesmo major) |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` + README 8.0 | ⚠️ Problemas | 1 minor (linha 141) |

## Problemas Encontrados

### 🔴 Problemas Críticos

**C-1. `fetch` que LANÇA perde o evento para sempre — e deixa `posted_at` mentindo.**
`fase2/ob-engine-alert.index.ts`, `postDiscord()` (linhas 42-55) e `flushLifecycle()` (linhas 103-124).

```ts
const res = await fetch(webhook, { ... });   // nenhum try/catch
if (!res.ok) return { ok: false, status: res.status };
```

Só a **resposta** de erro tem rota de volta. Falha de rede (connection reset, DNS, TLS, timeout —
que é como o Discord "cai" visto de uma edge) **lança**, a exceção sobe por `flushLifecycle`, sobe
pelo handler, e a requisição morre em 500. Consequências, confirmadas rodando a edge de produção no
harness do próprio projeto:

```
RPCs chamadas: [ 'ob_eng_lifecycle_claim' ]
handler lancou? TypeError: error sending request: connection reset
unclaim chamado? false
```

A claim **já commitou** `posted_at = now()` (é outra transação, via PostgREST). Então: o embed nunca
sai, `ob_eng_lifecycle_unclaim` nunca é chamado, o ciclo de 15 min não reenvia (a linha não está mais
pendente) e a auditoria afirma que foi entregue. Isso viola o contrato #82 ("entrega exatamente uma
vez, **com retentativa**") e o cabeçalho da própria edge ("Nenhum alerta é perdido por um 502 do
Discord" — é verdade só para o 502). É a forma inversa da lição do IMAP no CLAUDE.md: não é `catch {}`
vazio, é ausência de `catch` onde existe rota de recuperação pronta e não usada.

Na faixa 1 o mesmo `throw` pula o `delete from ob_alert_state` do rollback, então uma **abertura** de
`eng_account_down`/`eng_error`/`eng_stale` fica registrada como aberta sem nunca ter sido postada e
**não reabre** — o 🔴 é engolido. Esse caminho é pré-existente do motor, mas as condições novas passam
a andar nele.

Correção (um lugar só resolve as duas faixas):

```ts
async function postDiscord(webhook: string, embeds: unknown[]): Promise<{ ok: boolean; status: number }> {
  for (let i = 0; i < embeds.length; i += 10) {
    const chunk = embeds.slice(i, i + 10);
    let res: Response;
    try {
      res = await fetch(webhook, { method: "POST", headers: { "Content-Type": "application/json" },
                                   body: JSON.stringify({ embeds: chunk }),
                                   signal: AbortSignal.timeout(15000) });
    } catch (e) {
      // rede/timeout é indistinguível de 5xx para quem decide retentar: devolve, não lança.
      return { ok: false, status: 0, sent: i };
    }
    if (!res.ok) return { ok: false, status: res.status, sent: i };
  }
  return { ok: true, status: 204, sent: embeds.length };
}
```

E um teste no `ob-engine-alert.unit.test.mjs` com `globalThis.fetch = async () => { throw new TypeError("reset") }`
provando que `ob_eng_lifecycle_unclaim` é chamado e o status é 502 (hoje não existe — o `makeFetch`
nunca lança). Note que o `AbortSignal.timeout` também falta: sem ele a edge pode morrer por wall-clock
com a linha reivindicada, que é o mesmo buraco por outro caminho (a `unipile-push` já usa timeout de
15 s no `fetch` da reação — é o par simétrico dentro do próprio repositório).

### 🟡 Problemas Major

**M-1. `eng_error` conta os no-ops do RF-15 como falha → 🔴 em silêncio legítimo (o quarto par simétrico).**
`012_ob_eng_alerts.sql`, condição 12 (linhas ~466-480).

```sql
count(*) filter (where ev.event_type = 'li_react_failed')::int as falhas,
```

A `unipile-push` (linhas 97-114 e 426-436) classifica três situações como **no-op registrado** —
`already_reacted` (que vira `reacted`), **`account_unavailable`** e **`post_not_found`** — e devolve
**200** explicitamente "para o ob_eng_tick nao contar falha nem parar a rotina". Mas as duas últimas
são gravadas com `recordEng("failed", …)`, o que produz `ob_eng_actions.status='failed'` **e**
`ob_eng_events.event_type='li_react_failed'` — a fonte do `eng_error`. Resultado: a regra "sem ação
não é erro" foi aplicada no lado do **tick** e esquecida no lado do **alerta**, que lê a mesma tabela.
É literalmente a forma do contrato #78 (robustez aplicada a um lado do par).

Dois cenários concretos, ambos 🔴 indevido:
- conta desconectada: 5 tentativas, 5 `[account_unavailable]` → 100% → abre `eng_error` **além** do
  `eng_account_down` (que é o alerta certo, com o texto certo). O usuário recebe dois vermelhos e um
  deles aponta para "a rotina está falhando" quando o problema é conta;
- lead apagou os posts entre a varredura e a reação: 5 `[post_not_found]` → 100% → "Rotina de
  engajamento com falhas". Nada está com defeito, e a política de retentativa do tick já trata esses
  posts como encerrados.

Correção (o dado para distinguir já está gravado — `payload->>'noop'` e o `[...]` do `error_reason`):

```sql
count(*) filter (where ev.event_type = 'li_react_failed'
                   and coalesce(ev.payload->>'noop', '') = '')::int as falhas,
```

e tirar os mesmos eventos do denominador, senão 5 no-ops + 1 falha real viram "1 em 6 = 17%" e
escondem a falha real (erre para menos no numerador, mas não infle o denominador com tentativa que
não chegou a ser tentada). O `exemplo` do `detail` deve usar o mesmo filtro.

A suíte não tem como ver isso: ela **fabrica** as linhas de `ob_eng_events` com `error_reason` que ela
mesma escolhe (`[transient]`, `[permanent]` — asserções 29-35) e nunca com `[account_unavailable]` /
`[post_not_found]`, que é o que a produção escreve. É a família do contrato #77 aplicada ao dado de
entrada do detector.

**M-2. `eng_stale` é cego para todo defeito do lado da VARREDURA — inclusive o que ele diz denunciar.**
`012_ob_eng_alerts.sql`, condição 13, porta (d) `join lateral (… ob_eng_post_candidates …) q on q.fila > 0`.

A condição só abre se existir publicação aprovada esperando. Mas candidato só existe se a varredura
rodou, e a varredura depende do balde de leitura: `009_ob_eng_tick.sql` linha 640
(`if coalesce(v_read_left,0) <= 0 then v_skip_read := v_skip_read + 1; continue;`). Verificado no
banco: `li_senders.read_tokens` é **nullable e sem default**, e `ob_li_reserve_read` nunca semeia a
partir de NULL (`coalesce(read_tokens,0) + (now - coalesce(refilled_at, now)) * rate` = 0 para
sempre). Logo, uma conta nova entrando numa rotina (gesto normal da 7.0, `ob_eng_edit_accounts`) com
`read_tokens` NULL:

- nunca varre → nunca produz candidato → `q.fila = 0` → **`eng_stale` nunca abre**;
- está `active` e conectada → **`eng_account_down` não abre**;
- zero reação, zero alerta, indefinidamente.

É exatamente o caso que o `detail` se prepara para denunciar (`sem_balde > 0 → 'ATENCAO: … nunca
varre'`), que o contrato #88 lista como coberto ("balde de leitura nunca semeado") e que o RUNBOOK
(linha 76) repete. A asserção 50 parece provar a cobertura, mas prova só o **texto**: ela insere o
candidato à mão e acrescenta a conta sem balde a uma rotina que já tem outra conta saudável — o
cenário em que o buraco **não** se manifesta. Hoje as 13 contas vivas estão semeadas (conferido), o
que torna isto latente e não ativo; a próxima conta inserida o ativa.

Mesma cegueira para: edge `ob-eng-scan-posts` quebrada desde o início da rotina, e
`li_senders` apagado debaixo de um `assigned_account_id`.

Correção proposta (sem inventar alarme falso — todas as portas continuam exigindo rotina `active`,
janela aberta ≥4h e cota sobrando; só troca "fila aprovada esperando" por "**ou** há alvo ativo devido
a varredura há mais de X h sem nenhum candidato jamais descoberto"):

```sql
-- porta (d'): alternativa à fila, para o lado da varredura
or exists (
  select 1 from ob_eng_targets t
   where t.routine_id = r.id and t.status = 'active'
     and t.next_poll_at < now() - interval '4 hours'
     and not exists (select 1 from ob_eng_post_candidates c2 where c2.target_id = t.id)
)
```

Alternativa mais barata e igualmente honesta: **uma condição nova `eng_no_scan:<rotina>`** (ou
`eng_read_bucket:<conta>`, que é a causa-raiz e não precisa de rotina nenhuma para ser detectada:
`li_senders.read_tokens is null and active`). Se a decisão for não cobrir, então o contrato #88, o
RUNBOOK (linha 76) e o `detail` têm de parar de afirmar que cobrem — hoje eles afirmam.

**M-3. Falha no 2º lote de 10 devolve à fila o que o Discord JÁ aceitou → embeds duplicados.**
`fase2/ob-engine-alert.index.ts`, `postDiscord` + `flushLifecycle` (e, na faixa 1, o
`rolled_back_open`).

`postDiscord` posta em lotes de 10 e devolve `{ok:false}` no primeiro lote que falhar, **sem dizer
quantos já saíram**. `flushLifecycle` então faz `unclaim` de **todos** os `log_id` reivindicados (até
20). Confirmado rodando a edge de produção com 12 eventos pendentes e o 2º lote respondendo 500:

```
embeds que o Discord JA aceitou: 10 ev1,ev2,ev3
RPCs: [ 'ob_eng_lifecycle_claim', 'ob_eng_lifecycle_unclaim ids=[1,...,12]' ]
status 502 {"claimed":12,"posted":0,...,"unclaimed":12}
```

O ciclo seguinte reposta os 12 → **10 embeds duplicados**, e o retorno informa `posted: 0`, que é
falso. Cenário realista: depois de uma indisponibilidade do Discord a fila passa de 10 facilmente
(`p_max` = 20). A faixa 1 tem a mesma forma: chaves abertas e postadas no lote 1 são apagadas de
`ob_alert_state` e reabrem no ciclo seguinte → 🔴 repetido, que é justamente o que o modelo
"caiu→voltou" existe para evitar.

Correção: `postDiscord` devolve `sent` (índice do primeiro não enviado) e o chamador desfaz **só o
resto** — `events.slice(sent)` no `unclaim`, `notifiable.slice(sent)` no rollback de aberturas. E um
teste com `statuses: [204, 500]` e 12 eventos (hoje o único teste de chunk na faixa 2 usa 12 eventos
todos com sucesso, e o de `statuses` mistos cruza as duas faixas, não dois lotes da mesma).

**M-4. O snapshot `fase2/ob_engine_alerts.sql` ficou para trás e o replay dele apaga a 8.0.**

A task manda estender `fase2/ob_engine_alerts.sql`; a implementação (defensavelmente) pôs a definição
nova em `engajamento/012_ob_eng_alerts.sql` e **não tocou** o arquivo antigo: ele é de 29/07, tem 9
condições (sem `batch_stuck`, sem as três `eng_*`) e contém um `create or replace function
public.ob_engine_alerts()` completo. Quem reaplicar esse arquivo — é o que o `8_task.md` (linhas 37 e
55) e o RUNBOOK (linha 141) mandam ler — **apaga silenciosamente** `eng_account_down`, `eng_error`,
`eng_stale` e `batch_stuck`. Nenhum teste pega isso: as suítes só rodam sob demanda.

Mesmo risco, versão pior, em `engajamento/011_ob_eng_ops.sql`: ele ainda define
`ob_eng_lifecycle_log(uuid,text,text,text)` (4 parâmetros), que a 012 faz `drop`. Reaplicar a 011
depois da 012 recria a sobrecarga ao lado da de 5 parâmetros com default, e **toda** chamada de 4
argumentos (são cinco, dentro de `ob_eng_stop`, `ob_eng_activate` e os três `ob_eng_edit_*`) passa a
falhar com `function ... is not unique`. Ou seja: o replay de um snapshot versionado quebra os gestos
do usuário em runtime.

Correção (duas linhas de cabeçalho, zero SQL): em `fase2/ob_engine_alerts.sql`, um aviso
"⚠️ HISTÓRICO — a definição viva de `ob_engine_alerts()` tem 13 condições e está em
`engajamento/012_ob_eng_alerts.sql` (8.0). Não reaplicar este arquivo."; em `011_ob_eng_ops.sql`, o
mesmo apontando a 012 para o `ob_eng_lifecycle_log` (e, idealmente, o `drop function if exists` da
versão de 4 parâmetros no topo da própria 011). Corrigir também a linha 141 do RUNBOOK.

### 🟢 Problemas Minor

**m-1. A suíte da edge não tem a guarda de contagem que a do banco tem (#48/#90).**
`ob-engine-alert.unit.test.mjs`, linhas 427-429: `const total = pass + fails.length` — o placar é
autorreferente. Some um `await t(...)` por acidente e o arquivo imprime "26/26 PASS" com cara de
sucesso. A suíte SQL recusa imprimir o placar fora de `c_total` (53). É o mesmo par aplicado a um lado
só. Uma linha: `const ESPERADAS = 27; if (total !== ESPERADAS) { console.log(...); process.exit(1); }`.
(Conferido: o arquivo roda e dá **27/27 PASS** hoje, e os cinco arquivos `*.test.sql` do engajamento
passam o verificador estático de variável declarada que o contrato #90 recomenda — inclusive a
correção do `v_ts2` na 011.)

**m-2. Asserção 06 é frágil por construção.** `012_ob_eng_alerts.test.sql`, linhas 163-170: conta
`net.http_request_queue` com `body = {"mode":"event"}` e exige **exatamente 2**. Como o corpo
deliberadamente não carrega o evento (contrato #82), não há como recortar a contagem pela rotina: no
dia em que existir rotina de produção, um gesto concorrente (ou o `completed` de um tick) derruba a
asserção sem nada estar quebrado. Medir o **delta** (contar antes, contar depois) resolve sem perder
poder.

**m-3. A janela do `eng_stale` mistura agregados de contas diferentes.**
`012_ob_eng_alerts.sql`, lateral `w`: `max(hora_local - hour_start)` e `bool_or(em_janela)` são
calculados **independentemente**. Numa rotina com contas de mercados diferentes — que
`ob_eng_create_routine` só **avisa** (`contas_de_outro_mercado`, linha 1630), não bloqueia — a conta
BR fora da janela pode fornecer o `horas_abertas >= 4` e a conta US recém-aberta o `em_janela`,
abrindo 🔴 numa rotina cuja única conta em janela trabalha há 1h. Contraria a intenção do contrato
#88. Correção: correlacionar na mesma linha —
`bool_or(coalesce(ob_li_in_window(s.unipile_account_id),false) and (hora_local - hour_start) >= 4)`.

**m-4. O índice parcial não é da fila que ele diz proteger.**
`ob_alert_log_pending_oneshot_idx` é `where transition='fired' and posted_at is null`, então indexa as
39 linhas `fired` do `ob_bounce_watch`/`ob_bounce_guard` (conferido no banco) e cresce com elas — a
"fila de pendentes sempre curta" do comentário vale só para as linhas `eng_lifecycle:%`. `starts_with`
é `immutable` e pode entrar no predicado: `… and posted_at is null and alert_key like 'eng_lifecycle:%'`.

**m-5. Dois detalhes de baixo impacto, registrados para não voltarem como surpresa:**
(a) o `ob_eng_tick` enfileira **um** `{"mode":"event"}` por rotina encerrada no mesmo tick; a primeira
invocação reivindica tudo e as demais respondem `claimed:0` — correto, só desperdiça invocação
(poderia enfileirar uma vez por tick). (b) a porta (d) do `eng_stale` não exige que
`t.assigned_account_id` ainda seja conta **da rotina**, então alvo órfão (redistribuição recusada,
linha 910 da 011) entra na fila e o `detail` pode apontar a conta errada. (c) a limpeza da suíte da
6.0 (`delete … like 'eng_lifecycle:%' and source='ob_eng_tick'`) continua não recortada por rotina —
já registrado no README da 8.0, e continua valendo.

## ✅ Destaques Positivos

- **Identidade entre arquivo e banco, provada e não afirmada.** O código vivo de `ob_engine_alerts()`
  é **byte a byte** igual ao do `012_ob_eng_alerts.sql` (md5 das 155 linhas de código, ignorando
  comentários: `a5a74bff…` nos dois lados); a edge v6 no ar é idêntica ao
  `fase2/ob-engine-alert.index.ts`; só existe a versão de 5 parâmetros de `ob_eng_lifecycle_log`; o
  `prosrc` do tick não tem mais `insert into public.ob_alert_log` e tem a chamada do helper. As 10
  condições do motor foram reproduzidas sem alteração.
- **A armadilha do `transition='fired'` está fechada nos quatro pontos, não em três.** claim
  (`starts_with`), unclaim (`starts_with`), o backfill do item 5 da migration (`starts_with`) e a
  limpeza da suíte (por `id`, para a linha sintética de `ob_bounce_watch`). Conferido também que todos
  os `insert into ob_alert_log` do banco usam lista de colunas explícita, então a coluna nova não
  quebra escritor nenhum. A asserção 12 prova o caso com uma linha `fired` de verdade de outro
  subsistema.
- **Chave única por ciclo: as três condições são seguras.** `eng_account_down` produz uma linha por
  conta porque `li_senders` tem **PK em `unipile_account_id`** e as rotinas são agregadas no `detail`
  (asserção 27 monta o caso perigoso); `eng_error` agrupa por `routine_id` e junta 1:1 com
  `ob_eng_routines`; `eng_stale` sai de `ob_eng_health`, que é uma linha por rotina (`li_market_config`
  tem PK em `market`). Conferido no reconcile vivo que o `insert into ob_alert_state` não tem
  `on conflict` — o risco do contrato #89 é real e está coberto.
- **A ordem claim→post→unclaim está certa, e o `for update skip locked` é o padrão canônico de fila.**
  Duas invocações simultâneas (disparo imediato × varredura do cron) não postam o mesmo embed: a
  segunda não vê a linha. A auditoria nunca depende do Discord, e a falha de enfileiramento do pg_net
  grava `warning` **e** deixa rota de recuperação — não é `catch {}` vazio.
- **Os falsos positivos mais prováveis estão genuinamente fechados** (asserções 38-49 e o código):
  candidato reprovado, candidato sem veredito com triagem ligada, candidato recém-descoberto, reação
  na última hora, teto do dia consumido (RF-07), alvo no teto do lead, alvo que já reagiu hoje, fora
  da janela, janela aberta há 1h (o caso "segunda-feira às 9h"), rotina ativada há 30 min, rotina
  pausada, conta removida da rotina, conta caída sem alvo ativo. A porta `sender_active` do
  `accounts_usage` também evita `eng_stale` duplicar o `eng_account_down` quando a única conta está
  pausada. `li_senders.daily_react_cap` é **NOT NULL default 80**, então o buraco simétrico do
  `left_today` nulo não existe. Pausar rotina **não** gera evento de falha (a `unipile-push` devolve
  `noop: routine_paused` sem escrever no ledger), então pausar no meio de um dreno do pg_net não abre
  `eng_error`.
- **`eng_account_down` cobre um buraco real e provado.** A asserção 22 mostra o motor cego para conta
  pausada numa rotina standalone (`inactive_with_queue` mede `ob_enrollments`, que a rotina não tem) —
  não é cópia do `li_account_down`.
- **O detector vivo roda e está limpo:** 4 condições abertas agora, todas pré-existentes do motor
  (`campaign_stale` ×3, `sender_stuck:email`), zero `eng_*`, zero chave repetida, nenhum evento de
  ciclo de vida pendente (conferido: as 39 linhas `fired` pendentes são todas de bounce).
- **Honestidade documental.** O 8.4 aberto (o `{"test":true}` posta de verdade), o contrato #90
  confessando que o arquivo da 7.0 não compilava, e a observação sobre a limpeza da 6.0 são exemplos
  do tipo de registro que evita que o próximo herde um problema sem saber.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ |
| TypeScript/Node.js | ⚠️ (`fetch` sem try/catch e sem timeout; `sent` ausente no contrato de `postDiscord`) |
| REST/HTTP | ✅ (gate `x-li-secret`, 401/405/500/502 coerentes, `verify_jwt=false`) |
| Logging | ✅ (auditoria antes da entrega, `warning` com rota de recuperação) |
| Supabase-native / Clean Arch **não** aplicada | ✅ (regra no plpgsql, edge como adaptador fino, zero cron/edge novos) |
| Testes | ⚠️ (53/53 e 27/27 reais, mas sem o caminho `throw`, sem o lote parcial e com fixture que esconde o M-1) |

## Recomendações

1. **C-1** — `try/catch` + `AbortSignal.timeout(15000)` no `fetch` do `postDiscord`, com teste de
   exceção provando que `unclaim` roda. É a correção de maior valor: sem ela, `posted_at` não é prova
   de entrega.
2. **M-3** — `postDiscord` devolve `sent`; `unclaim`/rollback só do resto. Mesmo arquivo, mesma
   função: fazer junto com a 1.
3. **M-1** — excluir `payload->>'noop'` do numerador **e** do denominador do `eng_error`, e
   acrescentar à suíte um bloco com `[account_unavailable]`/`[post_not_found]` (o dado que a produção
   escreve, não o que a suíte escolhe).
4. **M-4** — cabeçalho de "histórico, não reaplicar" em `fase2/ob_engine_alerts.sql` e em
   `011_ob_eng_ops.sql`; corrigir a linha 141 do RUNBOOK e as referências do `8_task.md`.
5. **M-2** — decidir explicitamente: ou a porta alternativa para o lado da varredura (ou uma condição
   `eng_read_bucket`), ou corrigir contrato #88, RUNBOOK linha 76 e o `detail` para não prometerem o
   que não detectam. Enquanto não houver decisão, semear `read_tokens` ao adicionar conta a uma rotina
   é uma mitigação de uma linha na 7.0.
6. **m-3** e **m-1** — correlacionar janela×horas na mesma conta; guarda de contagem na suíte da edge.
7. **m-2, m-4, m-5** — quando houver outro motivo para tocar os arquivos.
8. **8.4 continua aberta** e deve continuar: validar o canal com `{"test":true}` posta no Discord da
   equipe e precisa de autorização. Recomendo validar **depois** das correções 1-3, e no mesmo
   momento, com a fila vazia, conferir um ciclo de ponta a ponta.

## Veredito

**MUDANÇAS SOLICITADAS.** O desenho está certo, a migration é reprodutível, a edge no ar é a do
repositório e as três condições não estouram o reconcile — nada disso precisa ser mexido. O que
precisa é fechar o caminho em que um `fetch` que lança perde o evento com `posted_at` marcado (C-1),
parar de devolver à fila o que o Discord já aceitou (M-3) e parar de contar os no-ops do RF-15 como
falha (M-1); as três são correções locais, somam poucas linhas e têm teste óbvio. Em paralelo, uma
decisão de escopo sobre o M-2 (o `eng_stale` não vê o lado da varredura) e dois cabeçalhos de aviso
para o M-4. Feito isso, a 8.0 cumpre o que o enunciado pediu e o que os contratos #81-#91 prometem.

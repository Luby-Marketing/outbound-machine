# Review: Task 4.0 — Edge `ob-eng-scan-posts` (varredura + triagem de posts)

**Revisor**: AI Code Reviewer
**Data**: 2026-09-09 (1ª rodada) · 2026-09-10 (verificação das correções)
**Arquivo da task**: `4_task.md`
**Status**: **APROVADO COM OBSERVAÇÕES** — *(1ª rodada: MUDANÇAS SOLICITADAS; os 2 críticos foram
corrigidos e verificados. Ver "Segunda rodada", no fim, para os 3 achados novos.)*

## Resumo

A 4.0 entrega uma edge tecnicamente sólida, com o raciocínio de risco escrito no código e não só no
README: a triagem falha fechada, a falha de LLM nunca vira veredito, o `screened_out` só entra no
ledger pela `ob_eng_record_action`, e o CHECK `urn:li:%` transformou o contrato #13 de disciplina em
constraint no momento certo. O deploy confere com o snapshot (v2, `verify_jwt=false`), as duas
migrations estão aplicadas, e os 35 testes unitários rodam de verdade contra o `index.ts` de
produção.

O que impede a aprovação são três coisas verificadas ao vivo, não hipóteses:

1. o `locked_at` **não** é liberado em ~7 caminhos de saída, incluindo o `catch` geral — enquanto o
   contrato #22 declara o oposto e proíbe a 6.0 de compensar. Um `LI_PUSH_SECRET` rotacionado trava
   todos os alvos de todas as rotinas, em silêncio;
2. a query da fila publicada no contrato #21 (e consagrada pelos testes 18/19) **não filtra status
   de rotina nem de alvo** — se a 6.0 copiá-la, um lead parado pelo usuário recebe curtida pública e
   irreversível;
3. `31/31 PASS` é falso hoje: rodei a suíte e ela fecha em **30/31**, na asserção que fixa o modelo
   morto que o próprio contrato #24 documenta como armadilha.

Nenhum desses achados desfaz o desenho. O desenho está certo — inclusive a decisão de criar
`ob_eng_post_candidates`, que se sustenta.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `../../edge-functions/ob-eng-scan-posts/index.ts` | ❌ Crítico | 1C + 5M + 6m |
| `.../engajamento/006_ob_eng_post_candidates.sql` | ✅ OK | 0 |
| `.../engajamento/007_eng_screen_prompt.sql` | ✅ OK | 0 |
| `.../engajamento/006_007_scan_posts.test.sql` | ❌ Crítico | 1C + 1M |
| `.../engajamento/ob-eng-scan-posts.unit.test.mjs` | ⚠️ Problemas | lacunas de cobertura (sem crítico) |
| `.../engajamento/README.md` (contratos #21–#27) | ❌ Crítico | contratos #21 e #22 incorretos |
| `4_task.md` | ⚠️ Problemas | "31/31 PASS" desatualizado |

Verificado contra o banco (`pbvjsixlqnuzcnqahbxu`), não contra os `.md`:

- `get_edge_function('ob-eng-scan-posts')` → **v2, ACTIVE, `verify_jwt=false`**, conteúdo idêntico
  ao snapshot local (diff limpo).
- `ob_eng_post_candidates` existe com as 15 colunas, 4 índices, RLS ligada, 3 CHECKs e as 4 FKs.
- `ob_eng_actions_post_id_urn_check` aplicado: `CHECK ((post_id ~~ 'urn:li:%'))`.
- `prompts`/`prompt_configs` `eng-screen-post-v1`: 1.702 chars, `google/gemini-3.8-flash`,
  `temperature 0`, `active`, `mode='ai'`.
- Sem resíduo do teste real da 4.0: `ob_eng_post_candidates` = 0 linhas; os 2 eventos e a 1 linha de
  ledger são os da 3.0 (`_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO`, `paused`, de propósito).

## Problemas Encontrados

### 🔴 Problemas Críticos

#### C-1. `locked_at` não é liberado em ~7 caminhos de saída — e o contrato #22 proíbe a 6.0 de compensar

**Onde:** `index.ts:273, 276, 277, 280, 285, 306, 312` e o catch-all `index.ts:587-590`.
O helper `unlock` só nasce na linha **323** — todas as saídas acima estão *antes* dele. O catch-all
está depois e simplesmente não chama.

**Provado** (harness carregando o `index.ts` de produção):

```
PROBE C  (RPC ob_eng_record_action devolve erro)
  http: 500 | body: {"error":"Error: ob_eng_record_action(screened_out): boom PostgREST"}
  -> algum UPDATE com locked_at=null?  NAO — alvo fica travado para sempre

PROBE D  (segredo errado / rotacionado)
  http: 401 | updates: 0  -> destrava? NAO
```

**Por que é crítico.** O comentário da linha 322 diz "é o mesmo cuidado que o `unipile-push` tem com
`li_outbox`" — e o `unipile-push` **destrava no catch**:

```ts
// fase2/edge-functions/unipile-push/index.ts:442
if (row) await sb.from("li_outbox").update({ error_reason: String(e), attempts: (row.attempts ?? 0) + 1, locked_at: null }).eq("id", row.id);
```

Mais grave: o motor **nunca** confia no destravamento pelo worker. Ele sempre pareia o lock com uma
janela de reclaim, verificado no banco agora:

| função | cláusula de claim |
|---|---|
| `li_tick` | `locked_at is null or o.locked_at < now() - interval '5 minutes'` |
| `claim_outbound_batch_v1` | `locked_at is null or locked_at < now() - interval '15 minutes'` |

O contrato #22 (`README.md:315-320`) diz o contrário, com todas as letras: *"**Todo** caminho de
saida da edge grava `locked_at = null`. […] A 6.0 nao precisa (nem deve) destravar depois."* A
primeira metade é falsa; a segunda desativa a única rede que o motor tem.

**Cenário de falha:** `LI_PUSH_SECRET` rotacionado (ou qualquer soluço do PostgREST na RPC). O
`ob_eng_tick` trava cada alvo devido, chama a edge, toma 401/500 → **todos os alvos, de todas as
rotinas, ficam travados para sempre**. Nenhum evento, nenhum alerta, nenhuma sentinela: a rotina
simplesmente para de agir e continua `active` no RF-14.

**Correção (as duas metades, não uma):**

```ts
// (a) na edge: envelope try/finally em volta de TODO o corpo
try { /* ... */ }
catch (e) {
  console.error("ob-eng-scan-posts:", String(e));
  return j({ error: String(e) }, 500);
} finally {
  if (!dryRun && target_id) {
    await sb.from("ob_eng_targets")
      .update({ locked_at: null, next_poll_at: nextPollAt("retry") })
      .eq("id", target_id).eq("locked_at", "not.is.null"); // ou update incondicional
  }
}
```

```sql
-- (b) na 6.0: reclamar lock velho, como o resto do motor
and (t.locked_at is null or t.locked_at < now() - interval '15 minutes')
```

E reescrever o contrato #22 para dizer isso.

---

#### C-2. A fila do contrato #21 não filtra status de rotina nem de alvo — entrega reação em lead parado

**Onde:** `README.md:303-310` (a query publicada como "a fila que a 6.0 deve ler") e
`006_007_scan_posts.test.sql:183-189` e `:196-202`, que **testam e abençoam a mesma query
incompleta**.

```sql
select c.* from ob_eng_post_candidates c
 where c.routine_id = $1
   and c.screen_safe is not false
   and not exists (select 1 from ob_eng_actions a
                    where a.target_id = c.target_id and a.post_id = c.post_id
                      and a.status in ('reacted','undone','screened_out'));
```

Não há join com `ob_eng_targets` nem com `ob_eng_routines`. Faltam, todos:

| falta | consequência |
|---|---|
| `ob_eng_targets.status = 'active'` | lead **parado pelo usuário** (RF-10), `exhausted`, `no_profile` ou `skipped` continua na fila com candidatos de ontem |
| `ob_eng_routines.status = 'active'` | rotina pausada (parada de emergência) tem fila viva; a edge protege a varredura, mas quem reage lê **daqui** |
| `reactions_done < max_per_lead` | teto por lead do RF-05 não é imposto pela fila |
| `max_per_lead_per_day` / `last_reacted_on` | teto diário (default 1) não aparece em lugar nenhum da 4.0 |
| `assigned_account_id is not null` | candidato de lead na janela de redistribuição do RF-12 |
| `order by` / `limit` | sem paginação nem prioridade |

**Por que é crítico e não "problema da 6.0":** o contrato é o entregável da 4.0, é apresentado como
"a query exata" (`4_task.md:99`), e a suíte SQL o consagra. A 6.0 vai copiá-lo. E o resultado de
copiá-lo é uma curtida pública e permanente num lead que o usuário mandou parar — o único tipo de
erro que este subsistema não consegue desfazer.

**Correção — publicar a query completa no #21:**

```sql
select c.*
  from ob_eng_post_candidates c
  join ob_eng_targets  t on t.id = c.target_id
  join ob_eng_routines r on r.id = c.routine_id
 where r.id = $1
   and r.status = 'active'
   and t.status = 'active'
   and t.assigned_account_id is not null
   and t.reactions_done < r.max_per_lead
   and (t.last_reacted_on is null
        or t.last_reacted_on < (now() at time zone mc.business_tz)::date)   -- max_per_lead_per_day
   and (c.screen_safe = true or r.screen_enabled = false)   -- ver m-* sobre screen_safe null
   and not exists (select 1 from ob_eng_actions a
                    where a.target_id = c.target_id and a.post_id = c.post_id
                      and a.status in ('reacted','undone','screened_out'))
 order by c.posted_at desc nulls last
 limit $2;
```

Nota sobre `screen_safe is not false`: além de `true` (liberado) e `null` (triagem desligada), o
`is not false` também aceita linhas gravadas com `screen_source='disabled'` **enquanto** a rotina
estava com triagem desligada. Se alguém ligar `screen_enabled` depois, esses candidatos são reagidos
sem nunca terem passado pela barreira. O RF-12 não lista `screen_enabled` como editável, então hoje
é teórico — mas trocar por `(c.screen_safe = true or r.screen_enabled = false)` fecha de graça.

### 🟡 Problemas Major

#### M-1. O teto do lead é aplicado **antes** do filtro de já-conhecidos — o lead pode ficar sem candidato para sempre

**Onde:** `index.ts:238` (`chosen: chosen.slice(0, Math.max(0, opts.remaining))`) contra
`index.ts:446-452`, onde o ledger só é consultado **depois** do corte.

**Provado:**

```
PROBE A  (5 posts novos válidos, max_per_lead=3, reactions_done=0,
          os 3 mais recentes já screened_out)
  posts_seen: 5  usable: 5  already_known: 3  candidatos: 0  llm_calls: 0
  -> posts 4 e 5 (válidos, nunca triados) foram considerados? NAO — starvation
```

O corte gasta as 3 vagas em posts que já estão resolvidos. E como `screened_out` **não** incrementa
`reactions_done` (correto — a `ob_eng_record_action` só conta `reacted`/`undone`), `remaining`
continua 3 na varredura seguinte, que repete o mesmo corte. O lead nunca mais recebe candidato,
mesmo publicando. Nada disso aparece no RF-14: o alvo fica `active`, sem sentinela.

**Correção:** consultar `known` sobre `usable` e cortar em `remaining` **depois**; ou pedir
`remaining + already_known` a `pickPosts`.

---

#### M-2. `31/31 PASS` é falso: a suíte fecha em 30/31

**Onde:** `006_007_scan_posts.test.sql:270-272`.

```sql
select llm_model into v_txt from public.prompt_configs where prompt_id='eng-screen-post-v1' and active;
insert into _eng4_res values ('30 config ativa com Gemini Flash em uso no projeto',
  v_txt = 'google/gemini-2.0-flash-001', 'modelo='||coalesce(v_txt,'null'));
```

Rodei a suíte inteira em `execute_sql`:

```
ERROR:  P0001: tarefa 4.0: 1 assercoes falharam
        (30 config ativa com Gemini Flash em uso no projeto — modelo=google/gemini-3.8-flash)
```

A limpeza rodou (handler de exceção) — confirmado sem resíduo. Os mtimes explicam:
`006_007_scan_posts.test.sql` é de 22:58, `007_eng_screen_prompt.sql` de 23:17. O teste é **anterior**
à troca de modelo e nunca foi re-rodado.

O agravante é irônico: a asserção cristaliza exatamente `google/gemini-2.0-flash-001`, o modelo morto
que o contrato #24 acabou de documentar como armadilha, e o coloca como critério de sucesso.

**Correção** — não asserir id literal; asserir a invariante:

```sql
insert into _eng4_res values ('30 config ativa nao usa o default morto da coluna',
  v_txt is not null and v_txt <> 'google/gemini-2.0-flash-001', 'modelo='||coalesce(v_txt,'null'));
```

E corrigir `4_task.md:48` e `README.md:381` (`31/31 PASS` → o número real depois do conserto).

---

#### M-3. Nenhuma falha de varredura deixa rastro histórico — o alerta da 8.0 nasce cego

**Onde:** `index.ts:361-378` (lookup), `:397-410` (listagem de posts), `:437-443` (`no_posts`),
`:534-549` (falha de LLM). Nenhum grava em `ob_eng_events`. O único rastro é
`ob_eng_targets.error_reason`, que é **estado atual** e é sobrescrito pela varredura seguinte
(`index.ts:569-576`).

O contrato #17 (e o #11 corrigido) diz que a taxa de falha do alerta `eng_error` da 8.0 **tem** de
sair de `ob_eng_events`, justamente porque o ledger é reescrito. A varredura é a metade do subsistema
que faz chamadas externas — Unipile e OpenRouter — e não emite **nenhum** evento próprio.

Consequência concreta, e ela contradiz o comentário do próprio arquivo. `index.ts:137-141` diz que
401/403 cru é "erro de configuracao GLOBAL, que tem de gritar". Nada grita: com a
`UNIPILE_API_KEY` rotacionada, `scanSentinel` devolve `null`, `classifyLiError(401)` devolve
`unknown`, `kind = "ok"` e cada lead vira `error_reason='err:posts 401'` com HTTP **200 `ok:true`** e
`next_poll_at` +24h. A rotina inteira para de descobrir post e ninguém é avisado.

**Correção:** emitir `eng_scan_failed` (append-only, em `ob_eng_events`) nesses quatro caminhos, com
`payload` contendo status e sentinela, e a 8.0 lendo dele.

---

#### M-4. O cache de triagem não tem invalidação — ele anula o motivo de o prompt viver no banco

**Onde:** `index.ts:457-460` (lookup do cache) e `:495-514` (uso).

```ts
const cnd: any[] = must(await sb.from("ob_eng_post_candidates")
  .select("post_id, screen_safe, screen_reason, post_summary, screen_model, target_id")
  .in("post_id", ids).not("screen_safe", "is", null), "ob_eng_post_candidates") ?? [];
```

Busca por `post_id` e mais nada: sem filtro por `screen_model`, por versão do prompt ou por idade.
O `screen_model` é gravado (`:625`) e **nunca comparado**.

O contrato #26 justifica o prompt no banco assim: *"com o RF-11 fora, calibrar a **unica** barreira
antes de um ato publico e permanente nao pode depender de um deploy"*. Mas depois de recalibrar, todo
post já visto mantém o veredito antigo — inclusive um `safe=true` que a nova calibração reprovaria.
A calibração só vale para posts inéditos. É o contrário do que o contrato promete.

**Correção:** gravar `prompt_version` (ou hash do texto do prompt) no candidato e tratar divergência
como *miss*. Um TTL também resolve, mas é menos preciso.

---

#### M-5. `no_assigned_account` não reagenda `next_poll_at` → laço quente a cada tick

**Onde:** `index.ts:331` — `if (!accountId) { await unlock(); return j({...}); }`, e `unlock`
(`:323`) só grava `{ locked_at: null }`.

**Provado:**

```
PROBE B  (lead sem conta atribuída)
  noop: no_assigned_account | patches em ob_eng_targets: [{"locked_at":null}]
  -> next_poll_at reagendado? NAO — re-chamado a cada tick
```

`next_poll_at` continua no passado, então a 6.0 re-seleciona o mesmo alvo a **cada** tick (10 min) e
dispara uma chamada `pg_net` por tick, indefinidamente, durante toda a janela de redistribuição do
RF-12. Barato por chamada, mas é ruído permanente numa fila que também serve o outbound ao vivo.

**Correção:** `next_poll_at: nextPollAt("retry")` nesse caminho.

---

#### M-6. "sem texto" vira veredito permanente `screened_out` — contradiz o contrato #23 e a própria lição do LLM

**Onde:** `index.ts:520-529`. Grava no ledger via `recordScreenedOut` com `p_screen_safe: false` e
`screen_reason: "sem texto para triar"`.

O contrato #23 (`README.md:328-329`) diz, sobre os descartes de graça: *"`screened_out` fica reservado
para veredito **de triagem**, senao o RF-14 passa a dizer 'a IA reprovou' para coisa que a IA nem
viu."* É exatamente o que este caminho faz — e a view `ob_eng_health` conta essa linha em
`posts_screened_out`, que é o número que o RF-14 mostra ao usuário.

Além disso, `text` ausente nem sempre é propriedade do post: pode ser um campo que a Unipile não
devolveu naquela resposta. Aí um transitório vira diagnóstico permanente — a armadilha que o próprio
`index.ts:538-544` evita, com todo cuidado, para o LLM.

Falha para o lado seguro (não curte), por isso é Major e não Crítico. Mas ou o contrato #23 muda de
redação, ou o caminho muda de tratamento.

### 🟢 Problemas Minor

**m-1. LGPD — o texto vai para o OpenRouter sem opt-out de retenção.** `index.ts:682-698` não envia
`provider: { data_collection: "deny" }`. O comentário `:49-50` e o contrato #9 dizem "o texto do post
vai para o LLM e morre aqui" — verdade para o **nosso** banco, não para o processador. Publicação de
LinkedIn é dado pessoal de terceiro. Vale o parâmetro, ou uma linha explícita na política.

**m-2. `is_repost` não separa reshare puro de repost com comentário.** `index.ts:205`,
`README.md:322-326`. Um "repost com os seus comentários" é post novo do lead, com urn próprio, e
reagir a ele **notifica o lead**. Descartar os dois é conservador e defensável sem desfazer — mas o
README afirma como fato ("Repost NAO e publicacao do lead") o que só vale para o reshare puro.
Documentar como escolha deliberada, não como propriedade da plataforma.

**m-3. Os contadores de descarte morrem no corpo da resposta.** `index.ts:582-586` devolve
`skipped`/`usable`, e o próprio contrato #21 explica que o `pg_net` joga o corpo em
`net._http_response` sem retorno ao plpgsql. Um lead cujos 10 posts são todos repost fica sem
candidato, sem sentinela e sem evento — no RF-14 ele é indistinguível de um lead saudável que ainda
não teve post triado. (Mesma raiz do M-3.)

**m-4. `err:<detalhe>` nunca é limpo.** `index.ts:570` só limpa `no_posts`, `profile_not_found` e
`account_unavailable`. Um `err:posts 500` de ontem sobrevive à varredura bem-sucedida de hoje, contra
o contrato #4 ("limpar para `NULL` quando a situacao se resolve"). O CHECK do banco aceita `err:%`,
confirmado — então é só a limpeza que falta.

**m-5. `screen_source` e `screened_at` são reescritos na revarredura.** O lookup de `index.ts:457`
não exclui o próprio `target_id`, então na varredura seguinte o alvo encontra o **próprio** veredito
como "cache hit": `cache_hits` infla, `screen_source` migra de `llm` para `cache` (`:509-511`) e
`screened_at` avança (`:624`). Perde-se quando e como o veredito original foi tomado — que é
justamente o que se quer saber ao auditar a barreira.

**m-6. `linkedin_url` do corpo tem precedência sobre `ob_leads`.** `index.ts:343-349`. O chamador
pode apontar o `provider_id` do alvo para outro perfil, e ele fica em cache no target. Hoje o
chamador é o tick, então é teórico — mas note a assimetria: o `account_id` do corpo (que a
`techspec.md:103` pede) é corretamente **ignorado** em favor de `assigned_account_id`; o
`linkedin_url` merecia a mesma disciplina.

**m-7. A conta não é revalidada.** `index.ts:330` usa `assigned_account_id` sem conferir
`ob_eng_accounts.is_active` nem `li_senders.active` — lê posts por uma conta que já pode ter saído da
rotina (RF-12) ou estar desconectada.

**m-8. Um post sem data encerra a paginação.** `index.ts:422-425`: `!Number.isFinite(t)` marca
`sawOld`. Conservador, mas não é o que o comentário logo acima descreve ("post ANTERIOR a entrada do
lead").

**m-9. `max_per_lead_per_day` (default 1, com CHECK `<= max_per_lead`) não aparece em nada da 4.0** —
nem na edge, nem no contrato #21. É legítimo que a imposição seja da 6.0; o problema é o #21 se
apresentar como "a query exata" e omitir o teto diário do Q3.

## ✅ Destaques Positivos

- **Falha de LLM não vira veredito** (`index.ts:534-549`). A decisão certa, com o raciocínio ligado
  ao caso dos dois bugs do poller IMAP do `CLAUDE.md`, e com **três** testes cobrindo os três modos
  de falha (exceção, HTTP ≠ 2xx, JSON inválido). Foi provado ao vivo, ainda por cima: a primeira
  varredura real tomou o 404 do modelo morto e não gravou nada.
- **`screened_out` só pela `ob_eng_record_action`** — contrato #16 honrado, com um teste que prova o
  negativo (`unit.test.mjs:305-312`: nenhuma escrita direta em `ob_eng_actions` **nem** em
  `ob_activities`). Testar a ausência de um caminho é raro e é o que dá valor ao contrato.
- **Parada de emergência checada na edge** (`index.ts:325-326`), com o motivo escrito (o `pg_net`
  drena em rajada ~2 min depois do cron) e teste provando zero chamada à Unipile e zero candidato.
- **CHECK `post_id like 'urn:li:%'` nas duas tabelas** (`006_*.sql:78-79` e `:144-148`). Promoveu o
  contrato #13 de disciplina a constraint exatamente na tarefa que passou a *descobrir* o `post_id`.
  É a leitura correta de quando endurecer uma invariante.
- **FKs espelhando o ledger + `lead_id → ob_leads ON DELETE CASCADE`** — contrato #18 aplicado com
  precisão, e os testes 23/24/25/26 provam que a erasure LGPD não trava com `23503`.
- **`classifyLiError` byte-idêntico ao do `unipile-push`** (conferido linha a linha contra
  `fase2/edge-functions/unipile-push/index.ts:89-96`).
- **O harness Node é honesto.** Carrega o `index.ts` de produção, troca só o import remoto e
  **aborta se a troca não acontecer** (`unit.test.mjs:41`) — sem essa guarda, um shim silencioso
  faria a suíte testar outra coisa. Rodei: **35/35 PASS**. Nenhuma asserção vazia ou tautológica;
  `pick()` (`:121`) em vez de `??` para deixar `null`/`""` chegarem à normalização é o tipo de
  cuidado que evita teste que passa por acidente.
- **Contrato #24** (id de modelo apodrece; `google/gemini-2.0-flash-001` ainda é o DEFAULT morto da
  coluna) é um achado real, com o comando para reconferir a lista pública. Exatamente a lição
  "verifique a premissa contra o provedor" que o `CLAUDE.md` registra.
- **A migration 006 documenta a decisão, não a sintaxe.** O bloco "POR QUE UMA TABELA NOVA" explica
  o `pg_net` fire-and-forget e o CHECK do ledger — quem ler daqui a seis meses entende a escolha sem
  reconstruir o contexto.

## Conformidade com Padrões

| Padrão | Status |
|---|---|
| Arquitetura Supabase-native (sem Clean Architecture) | ✅ regra em plpgsql, edge como adaptador fino, sem ORM/serviço/camadas |
| Contrato do motor (`classifyLiError`, sentinelas, gate `x-li-secret`) | ✅ idêntico ao `unipile-push`; `err:%` passa o CHECK de `error_reason` |
| Contrato #16 (escrita do ledger só pela RPC) | ✅ com teste de ausência |
| Contrato #22 (`locked_at` / `next_poll_at`) | ❌ C-1, M-5 |
| Contrato #21 (a fila da 6.0) | ❌ C-2 |
| Contrato #23 (`screened_out` só para triagem) | ⚠️ M-6 |
| Contrato #17 (histórico em `ob_eng_events`) | ⚠️ M-3 |
| RF-05 (recentes + novos, teto por lead) | ⚠️ M-1 |
| RF-15 (sem ação ≠ erro) | ✅ todos os no-ops devolvem 200 e registram sentinela |
| LGPD (nada de texto integral) | ✅ no banco; ⚠️ m-1 no processador |
| Testes (unitários) | ✅ 35/35, harness confiável |
| Testes (banco) | ❌ 30/31 (M-2) |
| Deploy × snapshot | ✅ v2, `verify_jwt=false`, conteúdo idêntico |

## Recomendações

Em ordem de risco, não de esforço:

1. **C-1** — `try/finally` que sempre solta o `locked_at`, **e** reescrever o contrato #22 para
   mandar a 6.0 reclamar lock velho (`< now() - interval '15 minutes'`), como `li_tick` e
   `claim_outbound_batch_v1` já fazem. As duas metades; nenhuma sozinha resolve.
2. **C-2** — substituir a query do contrato #21 pela versão completa (join com `ob_eng_targets` e
   `ob_eng_routines`, tetos por lead e por dia, `order by`/`limit`) e ajustar os testes 18/19 para
   provarem que um alvo `stopped` e uma rotina `paused` **saem** da fila.
3. **M-1** — filtrar os já-conhecidos antes de cortar em `remaining`, com um teste que reproduza o
   PROBE A.
4. **M-2** — corrigir a asserção 30, re-rodar a suíte e atualizar o número em `4_task.md` e no
   `README.md`.
5. **M-3** — evento `eng_scan_failed` em `ob_eng_events` nos quatro caminhos de falha, e registrar no
   `8_task.md` que o alerta tem de lê-lo.
6. **M-4** — versionar o cache de triagem por prompt/modelo.
7. **M-5, M-6** — reagendar `next_poll_at` no `no_assigned_account`; decidir entre mudar o caminho
   "sem texto" ou a redação do contrato #23.
8. **m-1 a m-9** — backlog. O m-1 (retenção no OpenRouter) merece uma decisão explícita registrada,
   não só uma linha de código.

## Veredito

**MUDANÇAS SOLICITADAS.**

A engenharia da 4.0 é boa e o desenho está certo — a tabela nova se justifica, a barreira falha
fechada, o ledger continua com um único caminho de escrita. Mas dois dos entregáveis são contratos
que a 6.0 vai consumir literalmente, e os dois estão errados de um jeito que só aparece em produção:
o #22 declara uma garantia que o código não dá e desliga a rede de segurança do motor; o #21 entrega
uma fila que não sabe que um lead pode ter sido parado. O terceiro item, a suíte em 30/31, é o menor
dos três e o mais fácil de resolver.

**Bloqueia a 6.0** — é ela quem herda os dois contratos. C-1, C-2 e M-1 antes de qualquer linha da
6.0; M-2 antes de fechar a 4.0. O resto pode ir como backlog rastreado.

Nada aqui pede reescrita: são quatro correções pontuais na edge, uma query no README e uma asserção
no teste.

---

# Segunda rodada — verificação das correções (2026-09-10)

Edge em **v4**. Não aceitei o relato: rodei as duas suítes, comparei o deploy com o snapshot,
executei a query do contrato contra o banco e escrevi 8 sondas novas contra o `index.ts` de produção.

## Placar da verificação

| Achado | Relato | Verificado | Como |
|---|---|---|---|
| C-1 `locked_at` | corrigido | ✅ **confirmado** | sonda B: erro na RPC → HTTP 500 **com** `locked_at=null` **e** `next_poll_at` |
| C-2 fila | corrigido | ⚠️ **corrigido no teste, quebrado no contrato** | ver N-1 |
| M-1 teto × dedup | corrigido | ✅ **confirmado** | sonda A: 5 posts, 3 já `screened_out`, teto 3 → `already_known:3`, `llm:2`, 2 candidatos |
| M-2 placar da suíte | 33/33 | ✅ **confirmado rodando** | `RESULTADO 4.0: 33/33 PASS. sem falhas` |
| M-3 401/403 | corrigido | ⚠️ **parcial** — o 401/403 grita; falha de varredura ainda não gera evento |
| M-4 cache | corrigido | ✅ com ressalva | sonda F: invalida por modelo e por edição do prompt; fail-open em dois casos (N-4) |
| M-5 reagendamento | corrigido | ✅ **confirmado** | sonda D: patch `{locked_at, next_poll_at}` |
| M-6 sem texto | corrigido | ✅ **confirmado** | não grava mais nada |
| m-1…m-6, m-8 | corrigidos | ✅ | `data_collection:"deny"`, `err:sem post elegivel` (sonda H), limpeza de `err:%`, `source:"stored"`, `linkedin_url` só de `ob_leads`, repost documentado como escolha |
| m-7 `li_senders.active` | parcial, deliberado | ✅ **concordo** | ver abaixo |

Unitários: **54/54 PASS** (rodados). Banco: **33/33 PASS** (rodado). Deploy **v4 ACTIVE,
`verify_jwt=false`**. Banco sem resíduo: 0 candidatos, 0 rotinas de teste, **0 alvos travados**.

**Sobre o m-7 — concordo com a decisão.** `li_senders.active` muda entre a varredura e a reação; o
ponto de corte tem de ser o último antes do LinkedIn, que é o `unipile-push`. Checar na varredura
seria uma segunda fonte de verdade que envelhece. Só peça que isso vire uma linha explícita no
contrato, para a 6.0 não assumir que a varredura já filtrou a conta.

**Achado novo do implementador, e é bom:** o `google/gemini-3.8-flash` responde 200 mas devolve corpo
sem JSON sob `data_collection:"deny"`. Isolar trocando só o modelo no banco, sem deploy, é
exatamente o que o contrato #26 prometia e ninguém tinha exercitado. O diagnóstico de **forma** da
resposta em `index.ts:830-831` (`finish_reason`, tamanho, choices, provider — nunca o conteúdo) é a
lição do poller IMAP aplicada corretamente, e com cuidado de LGPD.

## Achados novos

### N-1 (MAJOR) — a query do contrato #21 não roda, e diverge da que os testes provam

**Onde:** `README.md`, contrato #21. Rodei a query publicada, literalmente, contra o banco:

```
ERROR: 42P01: missing FROM-clause entry for table "mc"
LINE 10: or t.last_reacted_on < (now() at time zone mc.business_tz)::date)
```

Não há `join li_market_config mc`. E a query que os **testes 18/19/20** exercitam é outra: ela não
tem a cláusula do `mc` **nem o teto diário**. Ou seja, a única cláusula quebrada é também a única
sem cobertura.

**Por que importa.** Quem for consertar o `42P01` vai fazer o conserto mais barato: apagar a linha do
`mc`. Aí o `max_per_lead_per_day` (default **1**, com CHECK `<= max_per_lead`) some sem que nenhum
teste acuse — e um lead passa a poder receber 3 reações no mesmo dia, de uma conta que também manda
convite em campanha ao vivo. É o mesmo padrão do C-2: o contrato é o artefato que a 6.0 copia.

**Correção:**

```sql
  join ob_eng_routines   r  on r.id = c.routine_id
  left join li_market_config mc on mc.market = r.market
 ...
   and (t.last_reacted_on is null
        or t.last_reacted_on < (now() at time zone coalesce(mc.business_tz,'America/New_York'))::date)
```

E um teste 34 que prove o teto diário: alvo com `last_reacted_on = hoje` sai da fila.

### N-2 (MAJOR) — o teto não desconta os candidatos já liberados na fila

**Onde:** `index.ts:569-590`. O ramo `stored` (`:581`) empurra para `out.candidates` **sem** consumir
`remaining`; o corte em `:587-590` só olha `pending`.

**Sonda E** — 3 candidatos liberados já na fila, `max_per_lead=3`, 6 posts no perfil:

```
candidatos: 6   llm: 3   budget_deferred: 0
-> fila ficou acima do teto do lead? SIM (LLM pago a toa)
```

Seis candidatos para um lead que só pode receber três reações, e três chamadas de LLM que nunca
serão usadas. E cresce: enquanto as reações não acontecem, cada varredura diária soma mais um lote,
até o teto de descoberta (`MAX_PAGES × POSTS_PAGE_LIMIT` = 30 posts). Num lead prolífico com a
reação emperrada, são ~30 triagens pagas para um teto de 3.

Não gera curtida errada — a query do #21 corta `reactions_done < max_per_lead` na hora de reagir.
Mas anula o objetivo declarado do teto, escrito em `index.ts:399-400`: *"cada post descoberto a mais
e uma chamada de LLM paga por nada"*. É o M-1 espelhado: o orçamento aplicado ao conjunto errado.

**Correção (uma linha), depois do laço de `pending`:**

```ts
const budget = Math.max(0, remaining - out.candidates.length);   // stored já ocupa vaga
if (pending.length > budget) { out.budget_deferred = pending.length - budget; pending.length = budget; }
```

### N-3 (MAJOR, carregado da 1ª rodada) — falha de varredura ainda não vira evento

`isGlobalAuthError` resolveu o pior caso (401/403 global agora é 502 + `console.error`, sem sentinela
por lead — confirmado em `index.ts:429-433` e `:469-473`). Mas continua não existindo **nenhuma**
escrita em `ob_eng_events` vinda da varredura, exceto o `li_post_screened` que a RPC emite.
`posts_fetch_failed`, `lookup_transient`, `no_posts`, `no_eligible_posts` e `llm_errors` só deixam
rastro em `ob_eng_targets.error_reason`, que é estado atual e é sobrescrito na varredura seguinte.

O contrato #17 diz que a taxa de falha do alerta da **8.0** tem de sair de `ob_eng_events`. Hoje a
8.0 não tem como calcular taxa de falha de varredura. Não é regressão — é o M-3 que ficou aberto.
Registrar no `8_task.md`, ou emitir um `eng_scan_failed` append-only.

### N-4 (MINOR) — `cacheStillValid` é fail-open em dois pontos

**Onde:** `index.ts:184-190`.

```ts
if (hit.screen_model && hit.screen_model !== model) return false;
if (promptUpdatedAt && hit.screened_at && Date.parse(hit.screened_at) < Date.parse(promptUpdatedAt)) return false;
```

**Sonda F:**

```
screen_model null + prompt editado hoje -> true   (deveria ser false)
screened_at  null + prompt editado hoje -> true   (deveria ser false)
```

Linha com `screen_model` nulo é tratada como cache válido para sempre. A edge de hoje não produz
essa linha — **mas o teste 24 da própria suíte produz** (`insert ... (screen_safe, screen_source)
values (..., true, 'cache')`, sem `screen_model`), e qualquer backfill manual também. É a guarda que
protege a única barreira antes de um ato permanente, e é exatamente o padrão fail-open que a memória
deste revisor já lista como violação recorrente nº 1.

```ts
if (!hit.screen_model || hit.screen_model !== model) return false;
if (promptUpdatedAt && (!hit.screened_at || Date.parse(hit.screened_at) < Date.parse(promptUpdatedAt))) return false;
```

### N-5 (MINOR) — o teste 32 não bloqueia o modelo que vocês acabaram de reprovar

`006_007_scan_posts.test.sql:236-238` bloqueia `google/gemini-2.0-flash-001` e
`google/gemini-flash-1.5` — os dois 404. Não bloqueia `google/gemini-3.8-flash`, que é o que devolve
**200 sem JSON** sob `data_collection:"deny"` e deixaria a triagem sem veredito. Invariante melhor
que uma lista negra: asserir que o modelo do banco é o mesmo do `SCREEN_MODEL_FALLBACK` da edge —
assim o teste também pega drift entre config e código.

### N-6 (MINOR) — snapshot local está atrás do deploy

`edge-functions/ob-eng-scan-posts/index.ts:16` diz `// v3 (09/09)`; o deployado (v4) diz
`// v3/v4 (09/09)` e tem uma linha a mais: `- resposta ilegivel do LLM agora diz a FORMA da resposta
(v4)`. Só o cabeçalho — o código é idêntico, conferido. Mas é drift entre snapshot e produção, que
neste projeto é achado por definição.

### N-7 (MINOR) — o #22 ainda tem uma frase absoluta demais

O comentário do código está certo e é preciso: *"TODA saida **com alvo conhecido** passa por aqui"*
(`index.ts:338`). O texto corrido do contrato #22 diz *"Todo caminho de saida da edge — inclusive
erro, 409, 502 e o `catch` — grava `locked_at = null`"*. Não é verdade para o portão: **sonda C**
mostra 401 com **zero** updates, porque o corpo ainda não foi lido e o `target_id` não existe.

Está coberto — o mesmo contrato agora exige o reclaim de 15 min, e é ele que resolve esse caso. Mas
foi uma frase absoluta demais que produziu o C-1; vale alinhar a redação com o comentário do código.

### N-8 (MINOR) — dois nitpicks

- **Teste 08 é tautológico:** `insert into _eng4_res values ('08 candidato liberado gravado', true, null)`
  grava `true` fixo (`006_007_scan_posts.test.sql:88`). Só prova algo porque o INSERT anterior
  abortaria a suíte. Um `count(*) = 1` diria o que ele afirma dizer. (Vinha da 1ª versão; não é
  regressão.) Os testes 18/19 **não** são tautológicos: são diferenciais reais sobre a mesma query,
  mudando só `t.status`. O 20 é mais fraco (usa uma query reduzida), mas isola a rotina.
- **Ligar/desligar `screen_enabled` apaga rastro:** com triagem desligada, o ramo `mine` é ignorado
  (`index.ts:579` exige `screen`) e o upsert sobrescreve um veredito `true` do LLM com
  `null`/`disabled` — apagando o que o contrato #31 acabou de proteger. O RF-12 não lista
  `screen_enabled` como editável, então é teórico; vale uma linha no contrato.

## Veredito da segunda rodada

**APROVADO COM OBSERVAÇÕES.** Os dois críticos estão resolvidos e eu provei os dois com o código de
produção rodando, não com leitura. O M-1 está genuinamente corrigido, não mascarado. O placar 33/33 é
real desta vez — e a mudança que fez a suíte **sempre** mostrar o número é a correção mais valiosa
desta rodada, porque resolve a classe do erro, não a instância.

Antes de a 6.0 começar: **N-1** (a query do #21 não roda, e a cláusula quebrada é a única sem teste).
**N-2** cabe junto, é uma linha. **N-3** é decisão para a 8.0. O resto é backlog.

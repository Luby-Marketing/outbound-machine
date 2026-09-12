# Review: Task 6.0 - RPC `ob_eng_tick` (motor recorrente) + agendamento `pg_cron`

**Revisor**: AI Code Reviewer
**Data**: 2026-09-10
**Arquivo da task**: 6_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

O tick está bem construído no que é o coração do RF-05/RF-07: o `tmp_eng_tickcnt` é a linha mais
importante da tarefa e evita exatamente o defeito que custaria 5 curtidas públicas onde o teto é 1;
o dry-run é genuinamente inerte e percorre a mesma classificação do real; janela e dia vêm da
**conta**, não da rotina, e a suíte prova isso com um mercado sintético em vez de depender da hora
em que alguém a roda. Comparei a supressão de runtime predicado a predicado com a
`ob_eng_load_targets` — **não há divergência**: os dois níveis de bloqueio, as quatro fontes de
opt-out e as três de resposta estão iguais, com a mesma prioridade e o mesmo cast `b.id::text` do
contrato #34. A falha do contrato #35 não se repetiu.

Confirmo também a afirmação do autor: **nenhuma das 59 asserções usa o ledger como *saída* do tick.**
`ob_eng_actions` só aparece como entrada, via `ob_eng_record_action`.

O que impede a aprovação são **dois caminhos em que o tick faz mais do que deveria**, os dois
concretos e os dois contra contas de LinkedIn vivas:

1. **A fase de varredura não tem teto por conta.** Reação tem `burst_per_tick`; varredura não tem
   nada. Uma rotina com uma conta só dispara `p_batch_size = 50` varreduras por tick na mesma conta,
   6× por hora — e cada varredura é 1 lookup + até 3 páginas de posts. O motor **já resolveu esse
   problema exato** com `ob_li_reserve_read` e o balde `li_senders.read_tokens` (20 de burst, 60/h),
   e nem o tick nem a edge o chamam.
2. **Reação `failed` é retentada para sempre**, sem backoff nem teto de tentativas — e, com
   `max_per_lead_per_day = 1`, o post condenado consome a vaga do dia e **congela o lead com zero
   reações**. É a mesma família de "congelado para sempre" que a 4.0 já corrigiu duas vezes.

Há ainda um achado de processo que vale mais do que a sua severidade: o comentário do código **e o
`COMMENT ON FUNCTION` que está no banco** afirmam que a suíte tem uma asserção de equivalência com a
`ob_eng_load_targets`. Ela não existe. A rede de segurança contra a reincidência do contrato #35 está
declarada e não instalada.

Tudo abaixo foi conferido contra o banco vivo (`pbvjsixlqnuzcnqahbxu`), não contra os documentos.
Nada foi alterado: só leitura e um `ob_eng_tick(true, 50, false)` em dry-run.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `../../009_ob_eng_tick.sql` | ❌ Crítico | 2 críticos, 4 major, 6 minor |
| `../../009_ob_eng_tick.test.sql` | ⚠️ Problemas | 2 major (lacunas / asserção não discriminante) |
| `../../README.md` (contratos #49–#60) | ⚠️ Problemas | 2 major (afirmação sem lastro), 1 minor |
| `public.ob_eng_lead_suppression` (banco) | ✅ OK | 0 — md5 idêntico ao snapshot (`d0c3490c82a99f7a6dfbe4d64c8d4a15`) |
| `public.ob_eng_tick` (banco) | ⚠️ Problemas | drift de comentário vs. snapshot (M-6) |
| `cron.job` jobid 59 | ✅ OK | minuto/frequência corretos; ver ressalva de dimensionamento em C-1 |

## Problemas Encontrados

### 🔴 Problemas Críticos

#### C-1 — A varredura não tem teto por conta: até 50 leituras por tick numa conta só, ignorando o balde `read_tokens` que o motor criou para isso

`009_ob_eng_tick.sql:478-538` (FASE 7) e `009_ob_eng_tick.sql:348-362` (lote de varredura).

A fase de reação aplica três tetos por conta: `react_left`, `burst` e a janela. A fase de varredura
aplica **só dois** — janela e `react_left <= 0` (que adia). Não há nenhum equivalente de
`burst_per_tick`. O único limitador é o `p_batch_size`, que é **global**, não por conta.

Consequência com números reais: uma rotina com **uma** conta (permitido) e alguns milhares de leads
carregados. O `next_poll_at` nasce `now()` para todos na carga da 5.0 (não há jitter lá — o próprio
comentário em `009_ob_eng_tick.sql:345-347` reconhece isso). Então:

- 50 varreduras por tick, todas na mesma conta;
- 6 ticks por hora → **300 varreduras/hora na mesma conta**;
- cada varredura é 1 lookup de perfil + até `MAX_PAGES = 3` páginas de posts
  (`edge-functions/ob-eng-scan-posts/index.ts:63,470`) → até **~1.200 chamadas de leitura por hora**;
- na mesma conta que está mandando convite em campanha ao vivo.

O motor **já tem** a resposta para isso, para a operação *idêntica*. A edge `ob-profile-insights`
faz "perfil raso + 3 posts" e reserva antes de ler:

```ts
// v2/implementacoes/fase2/edge-functions/ob-profile-insights/index.ts:95
const { data: reserve } = await sb.rpc("ob_li_reserve_read", { p_account_id: account });
```

contra `li_senders.read_tokens` / `read_tokens_max` / `read_refill_per_hour` — que hoje, conferido
ao vivo, valem **20 de burst e 60/hora** em todas as 13 contas. O `ob_tick_profile_insights_hook`
documenta a divisão de trabalho: *"Pacing fica DENTRO da edge (`ob_li_reserve_read`); aqui só
dispara"*. No engajamento **nenhum dos dois lados paga**: `grep ob_li_reserve_read` na
`ob-eng-scan-posts` não retorna nada, e o tick não tem burst de varredura.

Isso contraria diretamente o `CLAUDE.md`: *"Do not re-implement what the engine already does. If a
cap, window, suppression check, or alert already exists in `ob_*` / `li_*`, call it."* — e o efeito
não é teórico: 300 lookups/hora numa conta é o tipo de padrão que restringe um perfil real.

O comentário de dimensionamento do cron (`009_ob_eng_tick.sql:586-589`) só considera a reação:

> *"10 contas x burst 3 = 30 disparos por tick no pior caso, e o cap diario corta bem antes."*

O pior caso do tick é **30 reações + 50 varreduras**, e as 50 podem estar todas na mesma conta.

**Correção sugerida** (as duas, não uma):

```sql
-- 1) no laço da FASE 7, o mesmo burst que a FASE 6 já usa:
select b.react_left, b.in_window, b.tz, b.hour_start, b.burst, b.fired_tick
  into v_left, v_inwin, v_tz, v_hstart, v_burst, v_fired_tick
  from tmp_eng_budget b where b.account_id = r.account_id;
...
if coalesce(v_fired_tick, 0) >= coalesce(v_burst, 3) then
  v_skip_burst := v_skip_burst + 1; continue;
end if;
...
update tmp_eng_budget set fired_tick = fired_tick + 1 where account_id = r.account_id;
```

(ou uma coluna `scan_fired_tick` própria, se não se quiser que varredura e reação disputem o mesmo
balde — mas então diga qual é o teto de varredura, não deixe sem.)

```ts
// 2) na ob-eng-scan-posts, antes do lookup — o mesmo gesto da ob-profile-insights:
const { data: reserve } = await sb.rpc("ob_li_reserve_read", { p_account_id: accountId });
if (!reserve?.ok) return j({ ok: true, noop: "read_paced" });
```

---

#### C-2 — Reação `failed` é retentada para sempre, sem backoff nem teto, e congela o lead

`009_ob_eng_tick.sql:335-337`:

```sql
and not exists (select 1 from public.ob_eng_actions a
                 where a.target_id = c.target_id and a.post_id = c.post_id
                   and a.status in ('reacted', 'undone', 'screened_out'))
```

`'failed'` ficar de fora é intencional e está certo como princípio (contrato #21: *"reacao que falhou
sera retentada"*). O que falta é o **limite** dessa retentativa. Não existe backoff, não existe
contador de tentativas em `ob_eng_actions` (conferi as colunas: não há `attempts`), e o tick não lê o
resultado da edge — o `pg_net` é *fire-and-forget* e o corpo cai em `net._http_response` (contrato
#21).

Um post que falha **permanentemente** existe hoje: `unipile-push.index.ts:112` classifica HTTP 404 /
`not_found` como no-op `post_not_found`, e `unipile-push.index.ts:427-432` grava
`ob_eng_record_action('failed', p_error_reason := 'react 404 [post_not_found]')`. Post apagado pelo
autor = 404 para sempre. O ciclo então é:

1. tick T dispara a reação, trava o alvo (`locked_at = now()`);
2. edge falha, grava `failed`;
3. tick T+10min: alvo travado há 10 min < reclaim de 15 → fora do lote;
4. tick T+20min: lock reivindicado, o candidato **volta** (não está em `reacted|undone|screened_out`)
   → dispara de novo.

A cada ~20 minutos, para sempre. Três danos, em ordem crescente:

- uma chamada Unipile desperdiçada por ciclo, indefinidamente;
- **queima uma vaga de `burst_per_tick` da conta** a cada ciclo, atrasando candidatos bons;
- com `max_per_lead_per_day = 1` (o default), o `tmp_eng_tickcnt` marca o alvo como "já disparou
  neste tick" (`009_ob_eng_tick.sql:470-471`) e o laço nunca chega aos outros candidatos do mesmo
  lead. O post condenado consome a vaga do dia todo dia: **o lead fica com zero reações para sempre,
  sem nenhuma sentinela dizendo por quê.** É literalmente a família de bug dos contratos #25 e #28,
  que a 4.0 já teve de corrigir duas vezes.

E há um **contrato quebrado entre 3.0 e 6.0**. A edge diz, em `unipile-push.index.ts:434-436`:

> *"RF-15: no-op registrado devolve 200 — a rotina segue. Erro de verdade devolve **502 para o
> ob_eng_tick reagendar com backoff**."*

O `ob_eng_tick` não reagenda nada e não pode: não lê a resposta. O 502 morre em
`net._http_response` e ninguém o consome. A 3.0 escreveu esperando um comportamento na 6.0 que a 6.0
não implementou.

**Correção sugerida** — usar o que já existe, sem coluna nova. `ob_eng_actions.updated_at` dá o
backoff e `ob_eng_events` (append-only justamente por isso, contrato #17) dá a contagem de tentativas:

```sql
and not exists (
  select 1 from public.ob_eng_actions a
   where a.target_id = c.target_id and a.post_id = c.post_id
     and ( a.status in ('reacted', 'undone', 'screened_out')
        -- backoff: falha recente espera
        or (a.status = 'failed' and a.updated_at > now() - interval '6 hours')
        -- terminal: post que não existe não volta a existir
        or (a.status = 'failed' and a.error_reason like '%post_not_found%')
        -- teto de tentativas: 3 falhas e o post sai da fila
        or (a.status = 'failed' and 3 <= (
              select count(*) from public.ob_eng_events e
               where e.target_id = c.target_id and e.post_id = c.post_id
                 and e.event_type = 'li_react_failed'))))
```

E, se o post sair da fila por teto, o alvo merece a sentinela `err:%` para o RF-14 não mostrar um
lead parado sem explicação.

---

### 🟡 Problemas Major

#### M-1 — `daily_react_cap` é um teto MOLE: conta contra um contador atrasado, sem reserva

`009_ob_eng_tick.sql:272-297` (FASE 3) monta `react_left` a partir do **ledger**, e o ledger só é
escrito pela edge **depois** da chamada ao provedor (`unipile-push.index.ts:402-411`: `fetch` e só
então `recordEng("reacted", …)`). O tick dispara sem reservar nada.

Dentro de um tick a contabilidade está correta — `update tmp_eng_budget set react_left = react_left - 1`
(`009_ob_eng_tick.sql:468-469`). **Entre** ticks, o único guarda é o `locked_at` de 15 min contra o
cron de 10 min, e ele é **por alvo**, não por conta. Se o ledger atrasar mais de um tick (fila do
`pg_net` acumulada, edge lenta, ou — pior — edge que reagiu no LinkedIn e falhou ao gravar), a conta
recebe um orçamento novo de 80 a cada tick. O limite duro por tick continua sendo `burst_per_tick`
(3), então o desvio é limitado por tick e **ilimitado por dia**.

Some-se a isso que o `pg_cron` **não pula** uma execução quando a anterior ainda está rodando, e não
há `pg_try_advisory_lock` no tick: dois ticks sobrepostos leem o mesmo `react_left` e cada um dispara
até o burst.

O padrão do motor para isso é **reservar antes de agir**, não contar depois — é o que
`ob_li_reserve_read` faz com o balde de leitura. A mesma forma aplicada ao `daily_react_cap` (um
balde ou um contador reservado em `li_senders`, decrementado no ato do disparo e reconciliado com o
ledger) transforma o teto em duro. Enquanto isso não existir, a documentação não deveria chamá-lo de
"teto": é um alvo.

Guarda mínima, de uma linha, para o caso da sobreposição:

```sql
if not pg_try_advisory_lock(hashtext('ob_eng_tick')) then
  return jsonb_build_object('ok', true, 'skipped', 'tick_em_andamento');
end if;
```

#### M-2 — A "asserção de EQUIVALÊNCIA" que o código promete não existe

`009_ob_eng_tick.sql:45-47`:

> *"Aqui ha UM lugar so, e a suite da 6.0 tem uma asercao de EQUIVALENCIA que roda o mesmo cenario
> pela ob_eng_load_targets e por esta funcao e exige o mesmo veredito lead a lead. Se alguem mexer em
> um lado, a suite quebra no outro."*

E o mesmo texto está **no banco**, no `COMMENT ON FUNCTION` (`009_ob_eng_tick.sql:133`, conferido em
`pg_proc`): *"a suite da 6.0 exige equivalencia lead a lead com ob_eng_load_targets"*.

```
$ grep -n "load_targets\|equivalen\|EQUIVAL" 009_ob_eng_tick.test.sql
(nada)
```

A suíte **nunca chama** `ob_eng_load_targets`. Não há asserção de equivalência. A rede de segurança
declarada contra a reincidência do contrato #35 — o defeito que deixaria 6 pessoas reais passarem —
não está instalada: mexer na 5.0 não quebra a suíte da 6.0, e vice-versa.

Fiz a comparação à mão e **os predicados estão idênticos hoje** (detalhe nos Destaques Positivos),
então isto não é uma divergência viva. É uma guarda faltando e uma afirmação falsa num comentário que
está publicado no banco — que é pior do que não ter comentário, porque a próxima pessoa vai confiar
nele.

**Correção**: ou escrever a asserção (montar 1 rotina + N leads cobrindo as sete fontes, rodar
`ob_eng_load_targets(…, p_dry_run := true)` e `ob_eng_lead_suppression(array[…])` e exigir o mesmo
veredito lead a lead), ou corrigir o comentário **e o `COMMENT ON FUNCTION`** para dizer o que
existe de fato. A primeira é a certa.

#### M-3 — Só 3 das 7 fontes de supressão têm teste

O README (contrato #53) afirma: *"as asserções 55-58 exercitam **cada fonte sozinha**, com os
booleanos de `ob_leads` em `false`"*. O que as asserções realmente cobrem:

| Fonte | Asserção |
|---|---|
| `ob_leads.do_not_contact / unsubscribed` | A52-A54 (via tick) |
| `ob_enrollments.status in (unsubscribed, do_not_contact)` | **A55** (`:516`) |
| `ob_activities` `enrollment_stopped_unsubscribe/complaint` | ❌ nenhuma |
| `ob_suppression` (`unsubscribe`/`complaint`/`manual`) | ❌ nenhuma |
| `ob_activities` `enrollment_stopped_reply` / `reply_received_no_stop` | ❌ nenhuma |
| `ob_enrollments.status = 'replied'` | ❌ nenhuma |
| `messages_received` (cast `b.id::text`, #34) | **A56** (`:521`) |
| `block_company` por **nome** | **A57** (`:529`) |
| `block_company` por **domínio** | ❌ nenhuma |

A ausência que mais pesa é o **domínio**: é o nível de casamento que cobre 52 das 54 empresas
bloqueadas (nota do próprio `008_ob_eng_load_targets.sql`), e é o ramo que depende de `norm_domain` +
`email_norm is not null`. A `ob_suppression` também: foi acrescentada no review da 5.0 (M2) e aqui
entra sem cobertura.

#### M-4 — `screen_enabled` não é reconferido: candidato gravado com triagem desligada continua elegível depois de ligá-la

`009_ob_eng_tick.sql:334`: `and c.screen_safe is not false`.

A leitura está correta **hoje**: `null` só existe quando a triagem estava desligada
(`ob-eng-scan-posts/index.ts:615` empurra `screen_safe: null, source: "disabled"`), e o contrato #25
garante que falha de LLM **não grava nada** — falha fechada. Conferi os dois. O comentário
`-- true = liberado; null = triagem off` é fiel.

Mas o tick nunca lê `r2.screen_enabled`. Quando a 7.0 permitir ligar a triagem numa rotina em
andamento, **todo candidato enfileirado enquanto ela estava desligada continua elegível** e vai ser
curtido sem passar pela única barreira que existe antes de um ato público e permanente. O usuário
que liga a triagem no meio do caminho está justamente dizendo "não confio no que sai sem triagem".

O endurecimento custa uma cláusula:

```sql
and (c.screen_safe = true or r2.screen_enabled = false)
```

Com ela, o `is not false` deixa de depender de uma invariante da edge que vive em outro repositório.

#### M-5 — Asserção 11 passa pelo motivo errado; o teto total no lote de reação fica sem teste discriminante

`009_ob_eng_tick.test.sql:265` — *"11 teto/lead cheio: nao dispara"*, `react_fired = 0`.

O alvo `v_t8` tem **um único** candidato (`urn:li:activity:eng6_11`) e, na linha anterior, ele acaba
de ser gravado no ledger como `reacted`. Ou seja: a cláusula `not exists (… a.status in ('reacted',
…))` já tira esse candidato do lote sozinha. **Apague `and t.reactions_done < r2.max_per_lead` da
query da FASE 4 e a asserção 11 continua verde.**

O teto total em si não fica descoberto — A12 (`targets_exhausted`), A14 e A16 cobrem o *sweep* da
FASE 2, e é o sweep que na prática tira o alvo do lote (marcando `exhausted`). Mas a cláusula
defensiva do lote não tem nenhum teste que a discrimine. Correção de duas linhas: dar um **segundo**
candidato a `v_t8`, para que o `not exists` não seja suficiente.

Na mesma linha, mais fracas: **A36** (`:394`, conta inativa sai da fila) e **A44** (`:446`) afirmam
`= 0` sem um controle positivo na mesma linha — não consegui construir um caminho em que passem por
outro motivo, mas o par A37/A38 e o par A42/A43 mostram o formato certo (falso e verdadeiro sobre a
*mesma* linha) e deveriam ser o padrão.

#### M-6 — O snapshot no repo não é o que está no banco

`pg_proc.prosrc` da `ob_eng_tick` tem **19.508** caracteres; o corpo entre `$fn$…$fn$` em
`009_ob_eng_tick.sql` tem **19.840**. Investiguei a diferença com hashes de prefixo:

- normalizando os dois (remover `--…` até o fim da linha, colapsar espaços), sobram **7 caracteres**
  de diferença, e todos são espaços à direita deixados onde o comentário foi removido;
- ou seja, **a diferença é exatamente 7 comentários de fim de linha acrescentados ao snapshot depois
  do deploy**: `-- RF-10: parada de emergencia`, `-- RF-10 por lead`, `-- teto TOTAL por lead`,
  `-- true = liberado; null = triagem off`, `-- teto por DIA`, `-- RF-06: a conta FIXA do lead`,
  `-- social_id (urn:li:...), contrato #13`.

**Não há drift semântico** — isso é a boa notícia, e é o que interessa para o risco. Mas o arquivo
não é o que roda, e reaplicá-lo é um deploy que ninguém testou. Neste projeto, cuja primeira lição
registrada é *"verifique o doc contra o banco"*, snapshot que não bate é achado por definição.

(Para contraste: `ob_eng_lead_suppression` bate **byte a byte** — md5 `d0c3490c82a99f7a6dfbe4d64c8d4a15`
nos dois lados, 3.121 caracteres.)

**Correção**: reaplicar o arquivo como está (os comentários são bons e valem no banco), ou removê-los
do snapshot. Não deixar os dois diferentes.

---

### 🟢 Problemas Minor

#### N-1 — `starts_at` no futuro não é respeitado

Não há nenhum `now() >= starts_at` no tick. Uma rotina criada `active` com `starts_at` na próxima
segunda começa a reagir hoje. O conceito existe no schema (o `ends_at` é derivado de `starts_at` por
trigger, contrato #6, e há `CHECK (ends_at > starts_at)`), então a coluna não é decorativa. Fecha-se
com uma cláusula em cada lote:

```sql
and (r2.starts_at is null or now() >= r2.starts_at)
```

Alternativa: a 7.0/9.0 garantirem `starts_at <= now()` na ativação — mas então diga isso no contrato,
porque hoje o banco aceita o contrário.

#### N-2 — JWT anon embutido no corpo da função

`009_ob_eng_tick.sql:168`. É consistente com o motor (os jobs 6 e 39 fazem igual) e é a chave
*publishable*, com as edges do motor rodando `verify_jwt=false` — ou seja, o header é decorativo.
Ainda assim: o Vault **já tem** `SUPABASE_ANON_KEY` (o job 20 a lê de lá), `pg_proc.prosrc` é legível
por qualquer papel com leitura no catálogo, e ler do Vault custa a mesma linha que já existe para o
`LI_PUSH_SECRET` — e sobrevive a uma rotação.

#### N-3 — `routines_completed` conta tentativas, não transições

`009_ob_eng_tick.sql:209`: `v_completed := v_completed + 1` roda **antes** do
`update … where status = 'active'` e antes do `if found`. Com dois ticks concorrentes os dois
reportariam 1 e só um teria escrito. O `ob_alert_log` está correto (é o `if found` que o protege, e a
asserção 32 prova a idempotência) — só o contador é que mente. Mover para dentro do `if found`.

#### N-4 — `done_today` conta só `reacted`; o orçamento da conta conta `reacted` + `undone`

`009_ob_eng_tick.sql:320` usa `a2.status = 'reacted'`; `009_ob_eng_tick.sql:287` usa
`y.status in ('reacted', 'undone')`. Como `undone` é inalcançável no v1, hoje dá no mesmo. Mas são
duas regras diferentes lendo a mesma realidade, e no dia em que o `undone` existir uma delas vai
estar errada. Escolha uma e comente por quê.

#### N-5 — Fora da janela o tick não roda "só os sweeps"

`009_ob_eng_tick.sql:583-584` e o README dizem *"Fora da janela o tick e no-op de reacao e so roda os
sweeps, que sao baratos."* Na prática, fora da janela ele ainda: monta `tmp_eng_react` (join sobre
candidatos + ledger), monta `tmp_eng_poll`, e roda `ob_eng_lead_suppression` sobre até 100 leads
(joins em `ob_activities`, `ob_enrollments`, `messages_received`, `ob_suppression`, `block_company`).
São 144 execuções/dia, ~90 delas fora da janela.

Nos volumes de hoje isso é barato de verdade (`ob_activities` 142k com `idx_ob_activities_lead`,
`messages_received` 333 linhas, `ob_leads` 24k) — não é um problema de performance. É um comentário
impreciso, e a conta piora com a base de alvos. Um retorno antecipado (nenhuma conta em janela **e**
nenhuma rotina vencida ⇒ `return`) seria honesto e de graça.

#### N-6 — `sem_linkedin` está na 5.0 e não no runtime

A comparação é a única assimetria real entre os dois lados: a carga recusa lead sem `linkedin_url`,
o runtime não reconfere. O risco é baixo (a reação usa `post_id` + conta, não a URL; e a varredura de
uma URL apagada devolve `profile_not_found`), mas é exatamente a forma de assimetria contra a qual o
`CLAUDE.md` avisa. Se é deliberado — e parece ser —, diga isso no contrato, em vez de deixar quem
comparar os dois lados descobrir sozinho.

#### N-7 — `burst_per_tick` é compartilhado com o convite

O `CLAUDE.md` exige que reagir não consuma `daily_invite_cap` / `daily_message_cap` / os baldes de
token — e isso está respeitado, a reação só **lê** `burst_per_tick`. Mas ler o mesmo botão significa
que abaixar o burst de convite abaixa silenciosamente o burst de reação. Ou uma coluna
`react_burst_per_tick`, ou uma linha no contrato dizendo que o acoplamento é intencional.

#### N-8 — Reativar rotina vencida re-encerra e grava um segundo `ob_alert_log`

`alert_key` repete e não há constraint de unicidade em `ob_alert_log`. O comportamento em si é
defensável (rotina passada do `ends_at` deve encerrar), mas a 7.0/9.0 precisam dizer ao usuário
"reativar sem estender a duração não faz nada" — senão ele clica em ativar, vê `completed` de novo e
não entende.

---

## ✅ Destaques Positivos

1. **`tmp_eng_tickcnt` (`:404-405, 431-434, 470-471`) é a melhor linha da tarefa.** `done_today` é
   medido uma vez, na montagem do lote, e o ledger só chega depois — sem o contador, um lead com 5
   candidatos e teto 1/dia receberia **5 curtidas públicas e permanentes**. E a asserção 06 (`:233`)
   é uma **igualdade exata** (`= 2`), não um `>= 1`, porque cada bloco isola uma rotina. O raciocínio
   e o teste combinam.

2. **A supressão de runtime não divergiu.** Comparei `ob_eng_lead_suppression` (`:54-130`) com
   `008_ob_eng_load_targets.sql:309-420` linha a linha:
   - `bc`: os dois calculam `norm_name(company_name)` na CTE e **os dois evitam a coluna gerada
     `block_company.name_norm`** (a armadilha que devolveria zero parecendo que ninguém está
     bloqueado);
   - `bloq`: os dois níveis da seção 4, com o mesmo recorte (`email_norm is not null` ⇒ domínio;
     `is null` ⇒ nome);
   - `parou`: as **quatro** fontes, idênticas, e `bounce` fora das duas (contrato #45);
   - `respondeu`: as **três** fontes, idênticas, com `m.lead_id = b.id::text` — o cast na direção
     certa do contrato #34;
   - prioridade `empresa_bloqueada > opt_out > ja_respondeu` igual nos dois (contrato #41).

   Além disso, cada CTE usa `union` (não `union all`), então um lead com três matrículas
   `unsubscribed` sai uma vez só — e o `create unique index on tmp_eng_supp (lead_id)` (`:377`)
   estouraria alto se isso deixasse de valer. É uma guarda barata e bem colocada.

3. **Janela e dia vêm da CONTA, não da rotina** (`:280, 289-290, 321-322`) — coerente com o
   `last_reacted_on` que a `ob_eng_record_action` grava, e o teste prova de verdade: a rotina `r2`
   está no mercado **aberto** e a conta no **fechado**, então as asserções 02-04 só passam se a
   janela vier da conta.

4. **O dry-run é genuinamente inerte e percorre a mesma classificação, inclusive fora da janela**
   (`:419-421`, contrato #55). Isso é a diferença certa em relação ao `li_tick`: aqui o número do
   dry-run é o número que o usuário confirma antes de um ato irreversível. Verificado ao vivo:
   `ob_eng_tick(true, 50, false)` devolveu todos os contadores zerados e `push_secret_present: true`,
   sem escrever nada.

5. **`s.active` conferido nos dois lotes**, com o comentário (`:292-295`) explicando por que isso não
   contradiz o contrato #32. É a leitura certa: o #32 diz que a *varredura* não confere e que a 6.0
   não deve **supor** que ela filtrou — não que a 6.0 esteja proibida de conferir.

6. **O evento de ciclo de vida recusou `ob_eng_events` pelo motivo certo** (`target_id`/`lead_id`
   NOT NULL, CHECK só com os quatro tipos de reação — conferido no banco) e foi para `ob_alert_log`
   com `transition='fired'`, o padrão one-shot que `ob_bounce_watch`/`ob_bounce_guard` já usam. A
   idempotência sai do `update … where status='active'` e a asserção 32 a prova.

7. **A asserção 59 (`:550`) testa a premissa da própria suíte** — que `net.http_post` é transacional.
   Sem ela, um teste "real" passaria a mandar curtida de verdade de uma conta viva no dia em que o
   pg_net mudasse. Testar a propriedade de segurança que torna o teste seguro é o instinto certo, e
   raro.

8. **Guardas de contagem, de resíduo e de ambiente.** O placar recusa imprimir se não rodarem
   exatamente 59 asserções (contrato #48); há checagem de resíduo em rotinas, senders e mercados; e a
   suíte **se recusa a rodar** com qualquer rotina ativa no ar, em vez de medir errado. Confirmei que
   o banco está em 0 rotinas ativas, então ela roda hoje.

9. **A limpeza de lock no bloco 8** (`009_ob_eng_tick.test.sql:389-391`), com o comentário *"sem isso
   as asercoes seguintes achariam a fila vazia por causa do lock e passariam pelo motivo errado — que
   e pior do que falhar"*. É exatamente a classe de defeito que este review foi encarregado de
   caçar, e o autor já a caçou. (Ela sobreviveu em M-5, mas por outro caminho.)

10. **`targets_revived`** (`:252-258`): `max_per_lead` é editável, e sem o ramo de ressurreição um
    alvo exaurido no teto 3 ficaria parado para sempre depois de o usuário subir para 5. Antecipar a
    classe "congelado para sempre" em vez de descobri-la em produção.

11. **Adiar a varredura quando a conta não tem cota** (`:502-512`), com jitter de até 59 min para a
    abertura da janela do dia seguinte — resolve o item que a 5.0 deixou explicitamente em aberto
    (`next_poll_at` nasce `now()` sem jitter) e é a leitura correta do RF-07: adia, não perde.

12. **Confirmado: nenhuma asserção usa o ledger como saída do tick.** Percorri as 59. Elas leem os
    contadores do `jsonb`, `tmp_eng_react`/`tmp_eng_poll`, `ob_eng_targets`, `ob_eng_routines`,
    `ob_alert_log`, `ob_eng_post_candidates`, `net.http_request_queue`, e chamam
    `ob_eng_lead_suppression` direto. `ob_eng_actions` aparece **só como entrada**, sempre via
    `ob_eng_record_action` (contrato #16). A afirmação do autor procede.

13. **O cron está certo, e pelo motivo certo.** Reconferi os 40 jobs em `cron.job`: os minutos
    9,19,29,39,49,59 são de fato os únicos livres (34 `*/2` toma os pares; 42 toma 3,13…; 33 toma
    5,15…; 36 toma 1,11… nas 11-23h; 30 toma o 7 horário; 38 e 28 tomam 0,15,30,45). O jobid 59 está
    `active` com `select public.ob_eng_tick(false, 50, false)`. Rodar **todo dia** em vez de só dias
    úteis está bem justificado (o encerramento por `ends_at` não deve esperar até segunda). E o
    raciocínio sobre o `pg_net` está correto e bem escrito: o que o minuto 9 compra é distância do
    **dreno** do `ob_tick_linkedin` (~7,17,27), não do cron dele.

## Conformidade com Padrões

| Padrão | Status |
|---|---|
| Arquitetura Supabase-native (regra em plpgsql, edge como adaptador) | ✅ nenhuma camada nova, nenhum ORM, nenhum serviço |
| Reúso dos primitivos do motor (`ob_li_in_window`, Vault, `ob_alert_log`) | ⚠️ ✅ para janela/segredo/alerta; ❌ para o balde de leitura (C-1) |
| Contrato #21 (a fila da 4.0, palavra por palavra) | ✅ o núcleo é idêntico; os filtros extras são só restritivos |
| Contrato #22 (`locked_at` + reclaim de 15 min) | ✅ reclaim presente, asserções 42/43 discriminantes |
| Contrato #32 (não supor que a varredura filtrou conta) | ✅ `s.active` nos dois lotes, com justificativa |
| Contrato #35 / #53 (supressão num lugar só, sem divergir) | ⚠️ predicados idênticos hoje, mas a guarda prometida não existe (M-2) e 4 de 7 fontes sem teste (M-3) |
| Contrato #38 / #55 (dry-run = previsão do real) | ✅ inclusive fora da janela |
| Contrato #43 (teto da conta é global, somando rotinas) | ✅ na leitura; ⚠️ mole na escrita (M-1) |
| RF-05 (teto por lead e por lead/dia) | ✅ `tmp_eng_tickcnt` fecha o buraco assíncrono; ⚠️ M-5 no teste |
| RF-07 (bateu o teto, adia — não perde) | ✅ reação e varredura, com jitter |
| RF-08 (janela comercial; fora dela é no-op) | ✅ pela conta, testado com mercado sintético |
| RF-09 (supressão reaplicada em runtime) | ✅ nos dois lotes, sentinela `err:%` no CHECK |
| RF-10 (parada de emergência = silêncio total) | ✅ todo sweep escopado em `status='active'`; asserção 33 |
| RF-13 (encerrar por `ends_at` + evento) | ✅ idempotente, gravado, testado |
| RF-15 (sem ação ≠ erro) | ⚠️ os no-ops do provedor não param a rotina, mas `failed` sem teto vira dano (C-2) |
| Segredos no Vault, nunca em arquivo/GUC | ✅ `LI_PUSH_SECRET` do Vault; ⚠️ N-2 no anon |
| Snapshot do repo = o que roda no banco | ❌ M-6 (comentário; sem drift semântico) |
| Testes (SQL, relógio fixo) | ⚠️ 59 asserções sérias, mas M-3 e M-5 |

## Recomendações

Em ordem — as duas primeiras antes de qualquer rotina real entrar no ar.

1. **Pôr teto por conta na fase de varredura (C-1).** O burst da FASE 6 replicado na FASE 7, e
   `ob_li_reserve_read` chamado dentro da `ob-eng-scan-posts`, como a `ob-profile-insights` já faz.
   Enquanto isso não existir, **não carregue uma rotina com poucas contas e muitos leads** — o
   primeiro dia depois do load é o pior caso e é o dia em que ninguém está olhando.
2. **Limitar a retentativa de reação falha (C-2).** Backoff por `updated_at`, teto de tentativas pelo
   `li_react_failed` em `ob_eng_events`, e `post_not_found` como terminal. Sem isso, um post apagado
   congela o lead para sempre e queima uma vaga de burst a cada 20 minutos.
3. **Escrever a asserção de equivalência (M-2)** — a que o comentário e o `COMMENT ON FUNCTION` já
   prometem — e, no mesmo passo, cobrir as quatro fontes de supressão sem teste (M-3), começando pelo
   casamento por **domínio**, que é o que pega 52 das 54 empresas.
4. **Endurecer o `screen_safe is not false` com `screen_enabled` (M-4)**, antes de a 7.0 permitir
   editar essa flag. Uma cláusula.
5. **Guarda de sobreposição no tick (M-1)**: `pg_try_advisory_lock('ob_eng_tick')`. É a correção
   barata; a reserva de cota é a correção certa e pode ficar para depois, desde que a documentação
   pare de chamar `daily_react_cap` de teto duro.
6. **Alinhar snapshot e banco (M-6)** e dar um segundo candidato ao `v_t8` para a asserção 11 passar
   a discriminar (M-5).
7. **Fechar o `starts_at` (N-1)** antes da 7.0 — ou no tick, ou como invariante explícita da
   ativação.
8. Backlog, na ordem em que doem: N-3, N-4, N-2, N-5, N-8, N-7, N-6.

## Veredito

**MUDANÇAS SOLICITADAS.**

O desenho está certo e a parte difícil está bem feita: o contador por tick, a supressão num lugar só
(e sem divergir — conferi), a janela pela conta, o dry-run inerte, o encerramento idempotente e um
cron cujo minuto foi escolhido pensando no **dreno** do `pg_net` e não no relógio. A suíte é honesta
em coisas que suítes costumam mentir: isola uma rotina por bloco para poder afirmar igualdade,
recusa rodar num ambiente impróprio, recusa imprimir placar incompleto, e testa a própria premissa
de segurança que a torna segura.

O que bloqueia são dois caminhos em que o tick faz **mais** do que deveria, e nos dois o alvo é uma
conta de LinkedIn que hoje manda convite em campanha viva. **C-1** é o mais sério porque é
silencioso: nada no `jsonb` de retorno denuncia que as 50 varreduras foram todas para a mesma conta,
e o motor já tinha a solução pronta (`ob_li_reserve_read`) e ela não foi chamada. **C-2** é o mais
insidioso porque produz um lead permanentemente parado sem sentinela — a classe de defeito que este
subsistema já corrigiu duas vezes e que continua reaparecendo em forma nova.

**M-2** não muda o risco de hoje (os predicados estão idênticos, verifiquei), mas muda o risco de
amanhã: é uma rede de segurança **declarada em produção** e não instalada. Uma afirmação falsa num
`COMMENT ON FUNCTION` é pior do que a ausência do comentário, porque a próxima pessoa vai mexer na
5.0 confiando que a suíte da 6.0 avisaria.

Nenhum dos seis achados major/críticos exige redesenho. C-1 são ~8 linhas no laço mais 3 na edge;
C-2 são 6 linhas na cláusula `not exists`; M-4 é uma linha; M-1 são duas. O caminho para APROVADO é
curto — mas ele passa pelos dois críticos, porque uma reação disparada por engano aqui não tem
desfazer.


---

# Resolução — aplicada em 2026-09-10

Migration **`ob_eng_tick_v2_review`** (a função foi para 23.902 chars) +
**`ob_eng_lead_suppression_comment_fix`**. A suíte passou de 59 para **77 asserções, 77/77 PASS**,
sem resíduo. O snapshot `009_ob_eng_tick.sql` foi sincronizado e agora **bate com o `pg_proc.prosrc`
caractere a caractere** (23.902 dos dois lados).

| # | Achado | O que foi feito |
|---|---|---|
| **C-1** | Varredura sem teto por conta | A fase 7 passou a chamar **`ob_li_reserve_read`** — o mesmo balde (`li_senders.read_tokens`, 20 de burst / 60 por hora) que a `ob-profile-insights` usa. O `read_left` entra no orçamento da fase 3 com a mesma fórmula, para o dry-run continuar honesto; a reserva de verdade acontece no disparo. Falta de token **não** adia o `next_poll_at`: o alvo volta no tick seguinte. Novo contador `skipped_read_tokens`. Asserções 66-67. |
| **C-2** | `failed` retentado para sempre, consumindo a vaga do dia | Política de retentativa lendo a classe que a edge já grava em `error_reason`: `[post_not_found]` e `[permanent]` nunca voltam; o resto espera **2h** e é abandonado depois de **24h**; e o lote passou a ordenar **nunca-tentado antes de já-falhado**. Sem coluna nova — `updated_at` é a última tentativa, `created_at` a primeira. Asserções 39 e 60-65. |
| **M-1** | Ticks sobrepostos, e teto contado em vez de reservado | Duas rodadas. Primeiro `pg_try_advisory_xact_lock` (de transação, solta no commit) — asserção 71 —, que fecha o caso **sobreposto**. Depois, **fechado por inteiro**: `ob_eng_reserve_react` debita a cota no ato do disparo, com a guarda no `WHERE` de um único `UPDATE`, no molde do `ob_li_reserve_read`. O caso **sequencial** (dois ticks a 10 min, `pg_net` atrasado, mesmo número lido do ledger) era o que faltava. Contrato #67, suíte `010` (12/12), e a view `ob_eng_health` ganhou `reserved_today` para o `left_today` não prometer folga já gasta. |
| **M-2** | Asserção de equivalência prometida e inexistente | Ela agora existe (**77**): mesmo lote pela `ob_eng_load_targets` em dry-run e pela `ob_eng_lead_suppression`, exigindo contagem igual nos três motivos. O `COMMENT ON FUNCTION` **no banco** foi corrigido para descrever o que a suíte faz de fato, em vez de "lead a lead". |
| **M-3** | 3 de 7 fontes de supressão testadas | As sete têm teste agora, cada uma sozinha e com os booleanos de `ob_leads` em `false` — inclusive o casamento por **domínio**. Asserções 72-76. |
| **M-4** | `screen_enabled` não reconferido | O filtro virou `screen_safe = true or screen_enabled = false`. Asserções 38 (ligada ⇒ `null` não entra) e 69 (desligada ⇒ entra). |
| **M-5** | Asserção 11 passava pelo motivo errado | O alvo ganhou um **segundo** candidato, então o `not exists` do ledger deixou de ser suficiente e a asserção passou a discriminar a cláusula de teto. |
| **M-6** | Snapshot ≠ banco | Sincronizado e **verificado por contagem de caracteres**, não no olho. |
| **N-1** | `starts_at` no futuro ignorado | Cláusula nos dois lotes. Asserção 68. |
| **N-3** | `routines_completed` contava tentativa | Movido para dentro do `if found`. Asserção 70. |
| **N-4** | `done_today` divergia do orçamento | As duas contam `reacted` + `undone`. |
| **N-5** | "Fora da janela só roda os sweeps" era falso | Retorno antecipado de verdade, devolvendo **o mesmo conjunto de chaves** zerado + `fora_da_janela: true`. |

**Aceitos como estão, com o porquê registrado:**

- **N-2** (JWT anon embutido) — mantido por consistência com o motor: `li_tick` e os jobs 6 e 39 fazem
  igual, é a chave *publishable*, e as edges do motor rodam `verify_jwt=false` (o header é decorativo).
  Trocar por leitura do Vault é uma mudança que faz sentido para **todos** os ticks de uma vez, não só
  para este.
- **N-6** (`sem_linkedin` só na carga) — deliberado: a reação usa `post_id` + conta, não a URL, e uma
  URL apagada vira `profile_not_found` na varredura. Agora está dito, em vez de deixar quem comparar
  os dois lados descobrir sozinho.
- **N-7** (`burst_per_tick` compartilhado com o convite) — o acoplamento é intencional: é pacing **por
  conta**, e a conta é a mesma. Abaixar o burst do convite abaixar o da reação é o comportamento
  desejado, não um efeito colateral.
- **N-8** (reativar rotina vencida re-encerra) — comportamento correto; vira texto de UX na 7.0/9.0
  ("reativar sem estender a duração não faz nada").
- **O cron 59 executa — confirmado em 2026-09-10.** A leitura de `cron.job_run_details` estava
  bloqueada pelo classificador de permissões da sessão (o Postgres liberava: `current_user`=`postgres`
  com `SELECT` na tabela), então quem rodou a consulta foi o usuário. Cinco execuções seguidas, todas
  `succeeded`, de 10 em 10 minutos nos minutos 39/49/59/09/19, **76 a 191 ms** cada.

  Duas coisas que esse número diz, além de "o job roda":
  - **Foi o caminho completo, não o atalho.** 15:19 UTC é 11:19 em Nova York — dentro da janela
    comercial —, então o retorno antecipado do contrato #66 **não** disparou: o tick montou os dois
    lotes e rodou a supressão. ~100 ms é o custo do caminho quente com o banco vazio de rotina ativa,
    e é a linha de base contra a qual comparar quando houver alvo de verdade.
  - **Nenhuma execução falhou nem demorou.** Sem timeout, sem erro de permissão do `SECURITY DEFINER`,
    sem problema com o Vault (`push_secret_present` já vinha `true` no dry-run).

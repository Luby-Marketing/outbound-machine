# Review: Task 7.0 - Status, relatório e prévia de comentários

**Revisor**: AI Code Reviewer
**Data**: 2026-09-17
**Arquivo da task**: 7_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A tarefa entrega uma migration aplicada e igual ao arquivo, a ação `preview` escrita mas **não publicada**, e as
suítes:

- **`031`**: `ob_li_engagement_status(p_campaign_id, p_lead_id default null)` — volume por tipo de passo, a lista de
  remoção manual do RF-41, a lista irmã `pode_ter_sido_publicado`, pulados por motivo, descartes por família, falhas
  por motivo, respostas, cotas no dia da conta, as duas métricas do PRD e o resumo de ativação;
- **edge `ob-li-engage` v7 (no arquivo)**: a ação `preview` e a refatoração do laço do preparo em
  `evaluateCandidates`, com as travas de `ctx.readOnly`;
- suítes `031` (34), `020` (15), Node 179 e 77 mutantes.

**O que se sustenta, e conferi de forma independente:**

- **Espelho honesto do que está no banco.** `statements` de `ob_li_engagement_status_v1` = `031_…sql` byte a byte
  (`95b1a937…`, 29.259 dos dois lados); o corpo vivo tem o md5 normalizado declarado (`cdc553e1…`); a prova dentro da
  própria migration confere atributos, ACL e corpo **depois** dos grants.
- **Blindagem conferida no `pg_proc`, não no texto:** `security definer`, `stable`, `search_path=public, pg_temp`,
  retorno `jsonb`, `anon`/`authenticated`/`public` sem EXECUTE, `service_role` com.
- **O placar saiu do arquivo salvo (#90, #110).** Achei nos logs do Postgres `PLACAR 031 … 34/34 PASS [ARQUIVO md5
  7544d834598438c9548481676db2e242]` às 17:30:10 UTC e `PLACAR 020 … 15/15 [ARQUIVO md5 82016a86…]` às 17:31:17 —
  os dois md5 iguais aos arquivos em disco. A rodada anterior, **33/34 às 17:26:48** (asserção 05 falhando), está lá
  também: o placar não foi maquiado.
- **Node 179/179**, rodado por mim.
- **A `024` e a `029` realmente não precisavam rodar de novo:** md5 dos dois `.test.sql` em disco = os da 6.0
  (`5d3a6e94…`, `1346d8c4…`), e os testes 117/117b/117c provam que as três suítes embutem exatamente os corpos
  capturados agora.
- **A refatoração do laço do preparo não mudou o `prepare` — e não é pelos corpos capturados.** Baixei a **v6
  publicada** e dei `diff` contra o `index.ts`: fora do bloco da prévia há **cinco** mudanças, todas no-op para o
  preparo (detalhe em "Conferência dos fatos").
- **`cotas[].usado` é mesmo o número da reserva (#160).** Conferi contra o corpo vivo de `ob_li_reserve_engagement`
  **e** por experimento: com `usado=8`, teto 2 e depois 5, a reserva devolveu `cap` nas duas vezes, e a trava do dia
  (#136) entrou pelo `reserved_count`, como o contrato promete.
- **A decisão de parar antes de publicar foi a certa.** A publicada é a v6 (117.815 bytes, `04cf3aa0…`), com
  `ACTIONS` sem `preview`, sem `handlePreview` e sem `readOnly` — nada meio publicado. O único chamador vivo (o cron
  da 6.0) segue atendido, e reemitir 135 KB à mão numa chamada de deploy é justamente onde o escape de 4 dígitos já
  mordeu antes.
- **Produção intacta:** ledger 0, `li_engagement_steps` `false` em toda campanha, `ob_li_post_screenings` 0,
  `li_sender_engagement_usage` 0, nenhum resíduo sintético (da suíte nem dos meus dois experimentos), 8 advisors de
  segurança e **nenhum** citando objeto `ob_li_*`.

**O que ficou são dois problemas maiores e oito menores, nenhum alcançável hoje** (ledger vazio, chave desligada,
prévia não publicada).

- **M1.** A lista de remoção (e a irmã) não cobre o comentário **devolvido à fila depois de o POST ter saído**. O
  ramo `deferForAccount` é o único da fase de escrita que ignora o princípio "depois do POST, pode ter saído":
  429, 401/403, rota inexistente, conta indisponível e 4xx desconhecido viram `requeue`. A rede de proteção é a
  pré-conferência da próxima tentativa — que só existe se houver próxima tentativa e se a leitura funcionar.
- **M2.** O orçamento de tempo da prévia reserva 40 s por lead, mas um lead pode gastar 80 s só de leitura. No pior
  caso a prévia estoura a parede de 150 s e **não devolve nada** — nem o parcial que o #161 promete —, depois de já
  ter gasto até 10 reservas do mesmo balde dos convites no ar.

M1 é **pré-requisito da piloto (10.0)**: é a lista que alguém vai usar para apagar comentário à mão.

### Conferência dos fatos (leituras via MCP; experimentos só em bloco que termina com `raise exception`)

| Fato conferido | Como | Resultado |
|---|---|---|
| Migration = arquivo | `md5(array_to_string(statements,''))` × `md5sum` local | ✅ `ob_li_engagement_status_v1` (`20260917172347`) `95b1a93783ddc0967b632f1f40aae798`, 29.259 bytes dos dois lados |
| Função viva = arquivo | `pg_proc.prosrc` normalizado | ✅ `cdc553e1a19030e0010bc4252ddaa582`, o md5 da guarda e da prova |
| Blindagem (#10, #117) | `pg_proc` + `has_function_privilege` | ✅ `prosecdef=t`, `provolatile=s`, `proconfig={search_path=public, pg_temp}`, anon `f`, authenticated `f`, service_role `t` |
| Edge publicada | `get_edge_function` salvo em arquivo, bytes e `ACTIONS` | ✅ **v6**, 117.815 bytes, `04cf3aa0cded69587f20921c4649ebac`; `ACTIONS = [visit, prepare, like, comment, reconcile, watch]`, sem `handlePreview`/`readOnly`/`evaluateCandidates`. Arquivo local: `75ab64296ba41dde88d145fa945037cc`, 135.251 bytes |
| Diff v6 publicada → v7 do arquivo | `diff -u` da v6 baixada contra o `index.ts` | ✅ fora do bloco da prévia, 5 mudanças, **todas no-op para o `prepare`**: (1) `readFailure` e `listAuthorPosts` trocam `"prepare"` literal por `ctx.action` (= `"prepare"` naquele caminho); (2) `saveProfileIdentity` ganha `&& !ctx.readOnly` (= `false` no preparo); (3) `Outcome.ready` ganha `summary?`, que o `recordReady` não lê e o patch não carrega; (4) `screenForComment` ganha `if (!ctx.readOnly || !allowed) return cached` (com `readOnly=false` retorna igual); (5) `runPreparePipeline` vira chamador de `evaluateCandidates` com o `summary` montado uma vez de `end.tried`/`end.discards`, iguais aos de cada `return` da v6 |
| `usado` × o número da reserva (#136, #160) | `prosrc` de `ob_li_reserve_engagement` + experimento **P3** | ✅ a reserva compara `greatest(ledger_de_hoje, reserved_count)` com o teto; a `031` calcula `greatest(ledger, coalesce(reserved,0))`, mesma lista de status e mesma data (`coalesce(done_at, claimed_at, created_at) at time zone tz`). No experimento, `usado=8` com teto 2 → `cap`; teto 5 → `cap` |
| Critério de `comentarios_sem_idioma` = o do trigger da chave | `018_ob_li_tetos_e_chave.sql:136-141` | ✅ o mesmo: todo passo `linkedin_comment_post` das sequências da campanha, ativo ou não |
| Colunas usadas | `information_schema` | ✅ `ob_activities` tem `campaign_id`/`lead_id`/`step_id`/`event_type`; `li_sender_engagement_usage` tem `reserved_count`/`usage_date`; `ob_li_engagements` tem `comment_gone_at`, `next_watch_at`, `reply_notified_at` |
| Placares | `query_logs` (`postgres_logs`, `%PLACAR%`) | ✅ `031` 34/34 @17:30:10Z `[ARQUIVO md5 7544d834…]`, `020` 15/15 @17:31:17Z `[82016a86…]`; a tentativa 33/34 @17:26:48Z registrada. `024` 53/53 @16:02:12Z com `5d3a6e94…` e `029` 47/47 @15:34:00Z com `1346d8c4…` — os md5 que ainda estão em disco |
| Node | `node ob-li-engage.unit.test.mjs` | ✅ 179/179, incluindo 145–156 (prévia) e 117c |
| Advisors | `get_advisors(security)` | ✅ 8 lints, 0 ocorrências de `ob_li_` |
| Estado de produção | contagens | ✅ ledger 0, chave em 0 campanha, triagens 0, uso de cota 0, 0 resíduo `_t31`/`_t7rv`/`_t7rw`; os 112 `step_skipped` existentes são **todos** de passo `email` (`no_email_or_suppressed`), fora do filtro da `031` |
| **Experimentos do review** | dois blocos `do … raise exception`, 19:3x UTC, mercado/contas/campanha pausada `_t7rv` e `_t7rw`; 0 resíduo | **P1** `bool_or` transforma post reprovado na triagem em aprovado; **P2** comentário devolvido à fila some das duas listas; **P3** `usado` = o número da reserva, inclusive com a trava do dia; **P4** `read_tokens is null` ≠ "a conta não lê"; **A** `done` com `comment_gone_at` continua na lista, com `sumiu_em`; **B** `failed li_engage:opt_out` fica fora das duas listas (correto) |

Resultado bruto dos experimentos (transações desfeitas):

```
P1 metricas          = {"pct": 100.0, "posts_analisados": 2, "com_texto_aprovado": 2,
                        "aprovados_na_triagem": 2, "reprovados_na_triagem": 0}
P1 descartes         = [{familia contexto_post, li_engage:vaga_ocupada, 1},
                        {familia tema_sensivel, li_engage:triagem_comentario:duro, 1}]   <- MESMO post
P2 volume.comentario = {"na_fila": 1, "descartados": 2, "concluidos": 0, ...}
P2 publicados=0 pode_ter_sido=0  (P2 status=queued reason=li_engage:limite_429 tem_texto=t)
P3 cap=2 status.comentario={"teto": 2, "usado": 8, "restante": 0, "concluidos_hoje": 1} reserve=cap
P3 cap=5 reserve=cap status.comentario={"teto": 5, "usado": 8, ...} reserved_count=8
P4 conta B (read_tokens NULL + refill 1h): reserve_read=ok  status.sem_balde_de_leitura=true
A) itens na lista=1  sumiu_em=2026-09-17T19:37:11Z  status_linha=done
B) opt_out na fila: status=failed publicados?=f pode_ter_sido?=f
   falhas=[{comentario, li_engage:opt_out, total 1, sem_efeito 1}]
```

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/engajamento/031_ob_li_engagement_status.sql` | ⚠️ Problemas | 4 (M1, m1, m2, m3) |
| `v2/implementacoes/engajamento/edge-functions/ob-li-engage/index.ts` (ação `preview` + `evaluateCandidates`) | ⚠️ Problemas | 3 (M2, m4, m6) |
| `v2/implementacoes/engajamento/031_ob_li_engagement_status.test.sql` | ⚠️ Problemas | 1 (m8) |
| `v2/implementacoes/engajamento/020_ob_li_funcoes_blindagem.test.sql` (asserção 15) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/ob-li-engage.unit.test.mjs` (145–156, 117c) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/ob-li-engage.mutantes.mjs` (12 da prévia) | ✅ OK | 0 (registro de equivalentes correto; ver m5) |
| `v2/implementacoes/engajamento/ob-li-engage.ledger-bodies.json` / `.watch-bodies.json` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/README.md` (#158–#162, "Rodar os testes da 7.0") | ⚠️ Problemas | 4 (M1, m1, m5, m7) |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 1 (m7) |
| `v2/implementacoes/engajamento/CLAUDE.md`, `techspec.md`, `tasks.md` | ⚠️ Problemas | 1 (m7) |
| `tasks/prd-comentarios-linkedin/7_task.md` | ✅ OK | 0 |
| Banco: `ob_li_engagement_status_v1`; edge `ob-li-engage` v6 | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. A lista de remoção não cobre o comentário devolvido à fila DEPOIS de o POST ter saído. Ele fica `queued` (ou
`failed`) com o texto, e não aparece em `comentarios_publicados` nem em `pode_ter_sido_publicado`.**

*Arquivo:* `031_ob_li_engagement_status.sql:168-199` (filtro `g.status in ('uncertain','in_flight')`) e o contrato
**#160** no `README.md:3090-3091`.

O `postComment` marca `state.providerWriteStarted = true` **antes** do POST e, no erro, chama
`settleProviderError(exec, result, "write")`. Ali, só o ramo `incerto` respeita a fase:

```ts
if (err.origin === "incerto") {
  if (phase === "write" && row.action === "comment") return settle(exec, "uncertain", …);  // ← o único
  return settle(exec, "requeue", …);
}
return deferForAccount(exec, err, result);   // ← conta_recusou e conta_indisponivel: requeue, na fase de escrita
```

Pelo `classifyEngageError`, caem no `deferForAccount` **na fase de escrita**: `429`, `401`/`403`, rota inexistente,
`account_unavailable` e todo 4xx de `type` desconhecido (duas vezes; na terceira vira `failed
li_engage:422_desconhecido`). O `deferForAccount` grava `requeue` → a linha volta a `queued` com `comment_text`.

**Reproduzi (P2):** linha `queued → in_flight → requeue{reason: li_engage:limite_429}`. O status devolveu
`volume.comentario.na_fila = 1` e **zero** item nas duas listas.

A proteção real existe e é boa: na próxima tentativa o `executeComment` roda o `findOwnComment` **provado** antes de
postar, e um comentário que tenha saído vira `done` com `achado_por: pre_conferencia`. Só que ela depende de haver
próxima tentativa **e** de a leitura funcionar. Não há, ou não prova, quando:

- a campanha fica pausada (o passo não roda mais), a sequência/passo muda ou a matrícula avança;
- o lead pede opt-out — a `ob_li_engage_step:349-353` marca a linha `queued` de comentário como
  `failed li_engage:opt_out` (conferi em B: fica fora das duas listas). Aqui **nada saiu** de fato, porque a
  reivindicação da edge falha depois do `failed` — mas a linha que já tinha POSTado antes do 429 não se distingue
  dessa;
- a desistência de 3 dias úteis grava `failed li_engage:conta_indisponivel` (`026:465-473`) sem nunca ter conseguido
  uma leitura provada — exatamente o cenário em que a conta está fora do ar.

A máquina de estados é da 5.0 e não é escopo desta tarefa mexer nela. **O artefato desta tarefa é a lista**, e o
#160 afirma que `pode_ter_sido_publicado` é "a lista irmã" do que pode estar no ar. Hoje ela é a lista do que o motor
**classificou** como incerto, que é menos.

*Correção mínima (sem tocar na máquina):* incluir em `pode_ter_sido_publicado` — ou numa terceira lista,
`pode_ter_saido_antes_do_erro` — as linhas de comentário `queued`/`failed` cujo `payload` mostra que houve POST
(`payload ? 'ultimo_adiamento'` depois de um `claimed_at`, ou `attempts > 0` com `claimed_at is not null`), com a
`situacao` dizendo por quê. Se a Karime preferir não crescer a lista agora, o #160 e o comentário do `031:168-172`
precisam dizer **em uma frase** que o comentário devolvido à fila por erro atribuído à conta depois do POST não
aparece, e que a conferência dele é a pré-conferência da próxima tentativa.

---

**M2. O orçamento de tempo da prévia reserva 40 s por lead, mas um lead pode gastar 80 s só de leitura — e aí a
prévia morre na parede sem devolver o parcial que o #161 promete.**

*Arquivo:* `edge-functions/ob-li-engage/index.ts:2352` (`hasBudgetFor(ctx, 2 * HTTP_TIMEOUT_MS)`), com
`PREPARE_BUDGET_MS = 110000`, `HTTP_TIMEOUT_MS = 20000`, `MAX_POST_PAGES = 3`.

A conta:

- `hasBudgetFor(40 s)` ⇒ um lead pode **começar** com 70 s já decorridos;
- `previewLead` gasta, no pior caso, 1 GET de perfil (20 s) + 3 páginas de posts (60 s) = **80 s**, e
  `listAuthorPosts` **não confere orçamento entre páginas**;
- 70 + 80 = **150 s**, que é a parede que o próprio arquivo documenta para o plano Free
  (`index.ts:93-96`, os três tetos da `watch`: 100 s / 120 s / 140 s);
- só **depois** disso o `evaluateCandidates` chega ao primeiro `hasBudgetFor(LLM_TIMEOUT_MS)` e devolveria
  `orcamento_de_tempo`.

O `prepare` não tem essa exposição: o `pg_net` o chama **um lead por invocação**, começando do zero. A prévia
empilha até 10 leads na mesma invocação e reusa um orçamento que foi dimensionado para um.

*Consequência:* justamente numa lentidão da Unipile — quando o operador mais precisa da prévia — a chamada morre sem
resposta nenhuma: sem `exemplos`, sem `motivo_parada`, sem `contas_sem_leitura`, e com até 10 reservas de leitura já
gastas do **mesmo balde dos convites no ar** (#61). A promessa do #161 ("devolve o que conseguiu e diz por quê, em
vez de esperar") só vale para o balde vazio; o estouro de tempo não tem essa rede.

*Correção:* reservar `(1 + MAX_POST_PAGES) * HTTP_TIMEOUT_MS` antes de cada lead (ou um teto próprio da prévia,
tipo `PREVIEW_BUDGET_MS = 100000`, no molde da `watch`) e conferir o orçamento entre as páginas do
`listAuthorPosts`. O teste 152 já cobre o parcial por barreira indisponível; falta o irmão por tempo.

### 🟢 Problemas Minor

**m1. `aproveitamento_da_triagem` mistura a triagem do v1 com a de comentário, e é essa mistura que o PRD chama de
"aproveitamento da triagem de comentário".**

*Arquivo:* `031_ob_li_engagement_status.sql:398-405` (`starts_with(reason, 'li_engage:triagem')`) e o **#159**.

O `evaluateComment` roda `screenForReaction` (a triagem de curtida do v1) **antes** da triagem de comentário, e a
reprovação dela vira `li_engage:triagem_curtida` — que casa com o prefixo. Pior: essa reprovação pode não ter
**nenhuma chamada nova de IA**, porque `screenForReaction` devolve `reprovado_pela_rotina` quando o post já está em
`ob_eng_post_candidates` com `screen_safe = false`, e `reprovado_no_cache` quando o veredito `duro` já está gravado.

Hoje a rotina do v1 tem **329 candidatos com 143 reprovados (43%)** no banco. Numa campanha cujos leads já tenham
sido varridos pela rotina, a meta de 40–80% do PRD passa a medir as duas barreiras somadas, e mexer no prompt da
**curtida** (ou na rotina) move o número que existe para calibrar o prompt do **comentário**. É exatamente o efeito
que a decisão 4 desta tarefa quis evitar entre a triagem e o redator — e aqui ficou dentro da métrica.

O #159 registra a escolha ("a do v1 ou a de comentário"), então é decisão declarada, não engano. Mas o dado já está
separado no `reason`: quebrar `reprovados_na_triagem` em `reprovados_triagem_v1` e `reprovados_triagem_comentario`
(e um `pct` para cada) custa duas linhas e devolve à métrica o que o PRD nomeia.

---

**m2. `passou_triagem` é um `bool_or` sobre a publicação: um descarte não-triagem na mesma publicação apaga a
reprovação da triagem.**

*Arquivo:* `031_ob_li_engagement_status.sql:400-401`.

```sql
bool_or(not (c.status = 'discarded' and starts_with(coalesce(c.reason,''), 'li_engage:triagem'))) as passou_triagem
```

Basta **uma** linha do post que não seja descarte-de-triagem para o post inteiro contar como aprovado. **Reproduzi
(P1)**: duas linhas do mesmo `post_id`, uma `discarded li_engage:vaga_ocupada` e outra `discarded
li_engage:triagem_comentario:duro` → `posts_analisados 2, aprovados_na_triagem 2, reprovados_na_triagem 0`.

Precisa ser dito com honestidade: **não consegui chegar nesse estado pelos produtores reais**. Os únicos descartes
não-triagem que o preparo grava são validador e juiz — que o contrato *quer* contando como aprovados — e o
`li_engage:vaga_ocupada` da `026:511-525` exige outra linha **da mesma conta** segurando o post, que o
`dropTakenPosts` já tiraria da seleção do passo seguinte. Escrevi as duas linhas à mão.

É fragilidade latente, não defeito ativo: qualquer motivo novo de descarte não-triagem no pipeline (ou na máquina de
estados) converte, em silêncio, uma reprovação de triagem em aprovação. Um `bool_and` sobre as linhas de triagem, ou
"o último veredito de triagem daquele post", é imune à ordem e ao motivo novo.

---

**m3. `sem_balde_de_leitura` é `read_tokens is null`, e não é isso que o `ob_li_reserve_read` decide.**

*Arquivo:* `031_ob_li_engagement_status.sql:368-369` ("sem balde semeado a conta nunca lê, e preparo e previa nunca
saem (#61)").

O `ob_li_reserve_read` calcula
`LEAST(coalesce(read_tokens_max,20), coalesce(read_tokens,0) + elapsed*coalesce(read_refill_per_hour,60)/3600) >= 1`.
Com `read_tokens` NULL mas `read_tokens_refilled_at` no passado, a recarga sozinha já dá token. **Reproduzi (P4)**:
conta com `read_tokens = null`, `read_tokens_refilled_at = now() - 1 hour`, `read_refill_per_hour = 60` →
`ob_li_reserve_read` devolveu **`ok`** e o status disse `sem_balde_de_leitura: true`.

Hoje nenhuma conta viva está nesse estado (0 de 13 com `read_tokens` nulo), então a bandeira não mente em produção. A
asserção 24 da `031` prova que a bandeira espelha a **coluna**, não o comportamento — ela passaria numa conta que lê
normalmente. Ou a bandeira chama a mesma fórmula, ou o texto (e o contrato #158) diz "sem balde **semeado**", que é o
que ela de fato mede.

---

**m4. A prévia varre no máximo 100 matrículas e chama isso de `leads_esgotados`.**

*Arquivo:* `index.ts:115` (`PREVIEW_SCAN_ENROLLMENTS = 100`) e `:2370-2371`.

O teto está no código, com comentário (`:110-112`), mas **não está no #161 nem no `7_task.md`** — os dois só falam em
"até 10 leads tentados". Numa campanha de 5.000 leads cujas 100 primeiras matrículas caiam todas em opt-out, URL
suprimida, conta inativa ou matrícula sem conta, o operador recebe `motivo_parada: "leads_esgotados"` com zero
exemplos, e nada no corpo diz que sobraram 4.900 leads não olhados. O `ignorados[]` mostra o que foi descartado, mas
o rótulo da parada afirma outra coisa.

*Correção:* um motivo próprio (`matriculas_varridas`) quando a lista de 100 acaba sem esgotar a campanha, ou o número
varrido no corpo — e o teto no contrato.

---

**m5. A "última barreira" da prévia não consegue reprovar nada, e o #161 a apresenta como rede de segurança.**

*Arquivos:* `index.ts:2421-2425` e `README.md:3108-3109`.

`commentRowProblem(patch)` confere (a) `comment_language` — que o `handlePreview:2251-2254` já garantiu com o
`409 passo_de_comentario_sem_idioma` — e (b) `validateCommentText(comment_text)` — que o `writeAndJudge:2196-2199` já
rodou, e o `ready` só sai sem violação. Sobre o patch da própria prévia, ela é tautologia.

O próprio `ob-li-engage.mutantes.mjs:15-21` registra isso, corretamente, como **equivalente**. O #161, porém, escreve
"o exemplo ainda passa pela última barreira da execução (`commentRowProblem`, #138)" ao lado de "texto reprovado nunca
vira exemplo", o que sugere duas garantias onde há uma. O que garante o critério de sucesso é o `evaluateCandidates`
só devolver `ready` com validador **e** juiz aprovando. Vale manter o código (defesa em profundidade, e ele pega um
refactor futuro) e ajustar a frase — o registro de equivalentes já está mais honesto que o contrato.

---

**m6. A quarta trava da prévia está no fluxo, não no ponto de I/O.**

*Arquivos:* `index.ts:962-969` (`saveProfileIdentity`) e `:1958`.

Das quatro escritas possíveis, três têm a guarda no próprio sink — `unipileRequest:764` (GET-only),
`recordEngagement:890` (recusa qualquer transição) e `storeScreening:2095` (não grava veredito). A quarta, o único
`li_outbox.update` da edge, é barrada pelo **chamador**: `if (sc.outbox && !ctx.readOnly) await saveProfileIdentity(…)`.

O #161 é honesto ao listar o `li_outbox` à parte, mas a frase "as outras três travas ficam **no ponto de I/O**, e não
no fluxo" fica ao lado de uma quarta que ficou no fluxo. Um `if (ctx.readOnly) return;` no topo de
`saveProfileIdentity` fecha o padrão sem custo, e o mutante "preview: grava o provider_id do lookup no li_outbox"
continua pego.

---

**m7. Docs que o banco já não confirma.**

1. **`v2/implementacoes/INDEX.md:312`** — a tabela de edge functions, que é a fonte operacional de "o que está no
   ar", ainda diz: *"Snapshot `engajamento/edge-functions/ob-li-engage/index.ts` = publicado (v6, md5
   `04cf3aa0…`)"*. Conferi: publicado = v6, `04cf3aa0cded69587f20921c4649ebac`, 117.815 bytes; arquivo =
   `75ab64296ba41dde88d145fa945037cc`, 135.251 bytes. **A linha 157 do mesmo arquivo avisa o contrário.** Quem for
   publicar a v7 consulta a tabela, não o changelog — e essa é a primeira vez desde a 4.0 que a invariante
   "snapshot = publicado" quebrou, então é justamente a linha que precisa dizer.
2. **`engajamento/README.md:2837`** (seção da 6.0) mantém "**`ob-li-engage` v6** (publicado = arquivo `04cf3aa0…`,
   117.815 bytes)". É registro datado, mas nada ali aponta para o #162.
3. **`techspec.md:50` e `:193`** listam `preview` entre as ações da edge sem marca de pendência; o aviso está só nas
   linhas 10–13.
4. **`engajamento/CLAUDE.md:27`** diz "7.0 done in the database" e descreve a inércia corretamente, mas não menciona
   que o snapshot da edge está à frente do publicado — e é o arquivo que o agente lê primeiro nesta pasta.

O resto do registro do #162 é honesto e bem-feito: diz o tamanho, por que não coube, o que **não** quebrou, os três
caminhos de publicação e o aviso para a 8.0/9.0.

---

**m8. Cobertura da suíte: três afirmações do contrato sem asserção.**

*Arquivo:* `031_ob_li_engagement_status.test.sql`.

- **`sumiu_em` preenchido.** O #160 afirma "comentário que sumiu continua na lista, com `sumiu_em`", e a asserção 15
  só confere `jsonb_typeof(v_x->'sumiu_em') = 'null'`. Rodei o caso (experimento A) e **está certo** — o `done` com
  `comment_gone_at` continua na lista com a data —, mas quem prendeu foi o review, não a suíte.
- **`respostas.avisos_pendentes` × `aviso_abandonado`.** A fórmula tem a cláusula
  `and not (g.payload ? 'aviso_abandonado')` (`031:274`), e o cenário só produz `avisos_abandonados: 0`. Um erro
  nessa cláusula passaria: nenhum aviso abandonado é criado.
- **`pode_ter_sido_publicado[].buscas`.** Vem de `payload.reconcile_buscas`, que só o `reconcile_miss` escreve, e a
  suíte não replica esse cenário — `buscas` é sempre 0. (Já o irmão `desde` **é** exercitado: conferi que o escritor
  carimba `payload.incerto_desde` em toda entrada em `uncertain`, `024:402`, então o `coalesce` cai no ramo certo em
  L05.)

Fora isso, a suíte é das melhores da série: as 21 linhas nascem dos corpos reais da edge pelo escritor único, os
quatro pulos saem da própria `ob_li_engage_step` em modo real (#77, #115), as chaves são conferidas no **retorno** e
não no texto (#107), o fuso da conta é escolhido em tempo de execução para nunca coincidir com o UTC, e a asserção 28
prende que `cotas` e `resumo_ativacao` **não** mudam com o filtro por lead. O ensaio que corrigiu a expectativa de 20
para 21 linhas ("o produtor é que manda") é o tipo de rigor que faz a suíte valer.

## ✅ Destaques Positivos

1. **A prova mora dentro da migration.** O `031` abre com a guarda por md5 normalizado (um corpo diferente por fora
   aborta em vez de ser apagado em silêncio, #84) e fecha com a prova **depois dos grants**, conferindo
   `prosecdef`, `provolatile`, `proconfig`, tipo de retorno, as três ACLs e o md5. Reaplicar é seguro e barulhento.
2. **A lista de remoção acertou o que mais importa no RF-41.** Plana, sem limite, um item por comentário, com a conta
   **do registro** e não da matrícula de hoje (#102) — a asserção 14 troca a conta de propósito, e a 32 prova 60
   itens sem corte. É a diferença entre uma lista que serve para apagar comentário e uma que serve para ilustrar.
3. **Decisão 2 (o `in_flight` na lista irmã) é melhor que a spec pedia.** A spec só falava em `uncertain`; incluir o
   `in_flight` cobre o órfão do #150, que também pode estar no ar. Boa leitura do que a lista é para quê.
4. **`usado` é o número da reserva, não uma média inventada.** Conferi linha a linha contra o corpo vivo e por
   experimento: mesma lista de status, mesma data (`coalesce(done_at, claimed_at, created_at)` no fuso da conta),
   mesmo `greatest` com o `reserved_count` — e a trava do dia (#136) aparece como `usado` no teto, o que faz `usado`
   poder passar do `teto` depois de uma redução de cap. O `concluidos_hoje` ao lado é a leitura honesta do que
   realmente saiu. **Nota para a 9.0:** a skill não pode renderizar `usado/teto` como "quanto já foi feito hoje".
5. **Decisões 3, 4 e 5 bem escolhidas.** "Analisado = ter linha com `post_id`" aproveita que o descarte gratuito não
   grava linha (#134) e dispensa lista de exceções; separar validador/juiz da triagem evita que calibrar o redator
   mexa na métrica da triagem (é o mesmo raciocínio do m1, levado um passo adiante); e não filtrar `cotas`/
   `resumo_ativacao` por lead evita o número menor e falso.
6. **`pct` nulo em vez de zero.** As duas métricas devolvem `null` sem denominador — nunca "0% medido" onde não houve
   medição. A asserção 31 prende isso na campanha vazia.
7. **A prévia trata o cache com a mão certa (#140/#161):** reprovação em cache vale; **aprovação** em cache faz triar
   de novo (sem gravar) porque o cache não guarda o resumo. Aperta, nunca afrouxa. E o `summary` do modelo ficou
   **fora** do `patch` que vai ao registro — só a resposta HTTP o devolve, e a prévia não grava nada.
8. **`readOnly` no ponto de I/O.** Três das quatro escritas recusam no próprio sink, e não no fluxo (o m6 é a quarta).
   Isso é o que faz um refactor futuro bater na trava antes de sair — e os mutantes que o fluxo alcança (cache e
   `li_outbox`) estão na rodada, com os inalcançáveis **registrados como equivalentes**, com justificativa. É o
   padrão certo para mutação honesta.
9. **A refatoração do laço é de verdade uma refatoração.** Conferi pelo diff contra a v6 publicada, não pela
   ausência de mudança nos corpos: `evaluateCandidates` devolve `PipelineEnd` e quem chama decide o que fazer com o
   descarte. A prévia passa um `onDiscard` vazio; o preparo passa o `recordEngagement`. Uma função, dois donos, zero
   ramo `if (previa)` dentro do laço.
10. **A pendência foi registrada onde se olha.** #162, `INDEX.md:157`, `7_task.md` e `tasks.md` dizem o mesmo: v6 no
    ar, arquivo à frente, três caminhos para publicar, nada quebrado. O único lugar que ficou para trás é a tabela do
    `INDEX.md` (m7).
11. **Nenhum resíduo.** Nem da suíte, nem do ensaio, nem dos meus dois experimentos: o ledger, as triagens e o uso de
    cota continuam em zero, e não há conta, campanha ou lead sintético no banco.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (`CLAUDE.md` da raiz e da pasta) | ✅ |
| PL/pgSQL / `supabase-postgres-best-practices` | ✅ `stable`, `security definer`, `search_path` fixo com `pg_temp` por último, tudo qualificado por schema, sem escrita |
| TypeScript / Deno (edge) | ⚠️ M2 (orçamento), m6 (guarda no fluxo) |
| Contrato do motor (`ob_*`, `li_*`) | ✅ nada tocado fora do escopo; #10, #48, #54, #61, #73, #77, #102, #107, #110, #115, #117, #131, #134, #136, #140, #143, #144, #150 honrados (ressalvas em M1 e m1) |
| Espelho `.sql` / edge = banco | ⚠️ migration e função ✅; edge **divergente de propósito e registrada**, mas a tabela do `INDEX.md` ainda diz o contrário (m7) |
| Testes (banco) | ⚠️ 34/34 do arquivo, cenário do produtor real; lacunas em m8 |
| Testes (Node + mutantes) | ✅ 179/179 e 77/77, equivalentes registrados com justificativa |
| Segurança / LGPD | ✅ ACL fechada; `summary` e `reason` do modelo não persistidos; `respostas` sem texto; advisors sem `ob_li_*` |
| Docs | ⚠️ m7 |

## Recomendações

1. **M1 — antes da piloto (10.0).** Decidir com a Karime entre (a) incluir na lista irmã as linhas de comentário
   `queued`/`failed` que já tinham sido reivindicadas e sofreram erro de conta **depois** do POST, ou (b) escrever no
   #160 e no cabeçalho do `031` que essa classe não aparece e por quê. Sem uma das duas, a lista de remoção promete
   mais do que entrega no único momento em que alguém vai usá-la.
2. **M2 — antes de publicar a v7.** Reservar `(1 + MAX_POST_PAGES) * HTTP_TIMEOUT_MS` por lead (ou um
   `PREVIEW_BUDGET_MS` próprio, no molde dos três tetos da `watch`) e conferir orçamento entre páginas do
   `listAuthorPosts`; acrescentar o teste irmão do 152, para o parcial por tempo.
3. **m1 — barato e vale muito.** Quebrar `reprovados_na_triagem` em v1 × comentário, com `pct` para cada. Sem isso,
   a meta 40–80% do PRD não é calibrável para o prompt que ela nomeia.
4. **m7 — hoje.** Atualizar `INDEX.md:312` para dizer "v6 no ar; snapshot à frente (v7, `75ab6429…`) — ver #162";
   um ponteiro na seção da 6.0 do `README.md`; marca de pendência no `techspec.md:193`; uma linha no `CLAUDE.md` da
   pasta. É o que impede alguém de publicar a v6 por cima achando que está igual.
5. **m4, m3, m5, m6 — junto com a publicação da v7.** Motivo de parada próprio para a janela de 100; bandeira de
   balde pela fórmula (ou renomear); frase do #161 sobre a última barreira; `if (ctx.readOnly) return;` no
   `saveProfileIdentity`.
6. **m2, m8 — quando a suíte for mexida de novo.** Trocar o `bool_or` por uma regra que não dependa de descarte
   não-triagem, e acrescentar as três asserções (comentário sumido, aviso abandonado, `buscas` > 0).
7. **Publicação da v7:** pelo painel ou pela CLI, e **conferir por bytes** (`get_edge_function` salvo em arquivo ×
   `md5sum` local) antes de marcar a 7.3. Depois, rodar a integração HTTP da `preview` (gate, campanha inexistente,
   campanha sem passo de comentário) e atualizar `INDEX.md` e #162.
8. **Para a 8.0 e a 9.0:** o #162 já avisa que toda mudança nesta edge herda o teto de publicação. Vale decidir
   **antes** de escrever: ou a edge é dividida e publicada por uma via que lê do disco, ou a 8.0 não cresce o
   `index.ts`.

## Veredito

**APROVADO COM OBSERVAÇÕES**, com **M1 como pré-requisito da piloto (10.0)** e **M2 como pré-requisito da publicação
da v7**.

O status entregue é sólido e está provado onde importa: migration = arquivo, função viva = arquivo, blindagem lida do
catálogo, placar saído do arquivo salvo (com a tentativa anterior registrada), cenário nascido dos corpos reais da
edge e pulos gerados pela própria máquina de estados. A parte que mais podia dar errado — `usado` prometer ser o
número da reserva — conferi de duas maneiras e está certa, inclusive com a trava do dia. E a refatoração do laço do
preparo, que o task justifica pelos corpos capturados, eu verifiquei pelo caminho mais forte (diff contra a v6
publicada): é mesmo sem regressão, mas fica a nota metodológica — **corpos idênticos não provam ausência de
regressão**, porque não cobrem o `noop`, a ordem da escrita `ready`, nem caminho sem cenário capturado. O diff cobre.

Parar antes de publicar a edge foi a decisão certa, e o registro dessa parada é honesto nos quatro lugares em que a
tarefa a escreveu — falta só a tabela do `INDEX.md`, que é exatamente onde a próxima pessoa vai olhar.

Nada aqui é alcançável hoje: o ledger está vazio, a chave está `false` em toda campanha e a `preview` não existe para
quem chama a edge. M1 e M2 são dívidas para **antes** de a primeira campanha ligar.

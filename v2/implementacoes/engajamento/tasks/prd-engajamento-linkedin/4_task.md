# Tarefa 4.0: Edge `ob-eng-scan-posts` (varredura + triagem de posts)

## Visão geral

Criar a edge `ob-eng-scan-posts`, evolução da `li-screen-post`: dado um lead da rotina, **lista os posts recentes** do perfil (`GET /users/{provider_id}/posts`), **descarta os já reagidos** (consultando o ledger `ob_eng_actions`), aplica **triagem de conteúdo por IA** (OpenRouter/Gemini Flash) quando `screen_enabled`, e **registra candidatos seguros** para o motor reagir. Cobre RF-05 (recentes + novos) e RF-15 (sem post = no-op).

<skills>
### Conformidade com skills

- **`context7`** — API Unipile de listagem de posts (paginação por `cursor`) e contrato do OpenRouter.
- **`supabase`** — `deploy_edge_function`, leitura do ledger, Vault (`OPENROUTER_API_KEY`).
- **`vitest`** / **`testing-boss`** — mock do fetch de posts e do LLM; cenários safe/unsafe/sem-post/sem-texto.
- **`outbound-campaigns:motor-outbound-base`** — reúso do padrão `li-screen-post`, prompts de triagem, `classifyLiError`.
</skills>

<requirements>
- Body de entrada: `{routine_id, target_id, lead_id, account_id, linkedin_url}` (§ "Endpoints da API").
- Listar posts **autorados pelo perfil** do lead (não o feed — restrição do provedor), com paginação por `cursor` e `limit` alinhado a `backfill_recent`/posts novos.
- **Filtrar já-reagidos** via ledger (`ob_eng_actions` por `target_id`/`post_id`) — não reprocessar.
- Triagem IA **configurável (default ON)** com **cache por `post_id`** para conter custo/latência; gravar `screen_safe`/`screen_reason` e, para descartados, `status='screened_out'` no ledger.
- Respeitar o **escopo por lead** (Q3): backfill de 1 post recente no início + posts novos; não exceder o que o motor vai consumir sob teto.
- **RF-15:** "sem post"/"perfil não encontrado"/"sem texto" = no-op registrado, sem erro; espelhar `li_post_screened` em `ob_activities`.
- **LGPD:** `post_summary` curto e opcional; **não** persistir o texto integral do post.
</requirements>

## Subtarefas

- [x] 4.1 Partir de `li-screen-post/index.ts` e definir o contrato de entrada/saída de `ob-eng-scan-posts`.
- [x] 4.2 Implementar a listagem de posts (Unipile) com paginação e o filtro de já-reagidos via ledger.
- [x] 4.3 Integrar a triagem IA (OpenRouter/Gemini) com cache por `post_id` e gravação de `screen_safe/reason`.
- [x] 4.4 Tratar os casos "sem ação" como no-op (RF-15) e espelhar o evento — **em `ob_eng_events`, não em `ob_activities`** (ver *Desvios*).
- [x] 4.5 Deploy em `nearsmart` (v2), snapshot espelhado, testado contra perfil real — **não existe conta sandbox** (contrato #19).

## Detalhes de implementação

Ver `techspec.md` § "Visão dos componentes" (`ob-eng-scan-posts`), § "Endpoints da API" e § "Pontos de integração" (OpenRouter, `classifyLiError`). Evoluir `../../../mnt/user-data/outputs/outbound-machine/edge-functions/li-screen-post/index.ts` (confirmar caminho exato no build). **Não reproduzir a implementação.**

## Critérios de sucesso

- Para um perfil com posts, retorna apenas **candidatos novos e seguros** (já-reagidos e reprovados na triagem ficam de fora).
- Triagem com cache: reprocessar o mesmo `post_id` **não** chama o LLM de novo.
- Perfil sem posts / URL inválida → no-op registrado, sem erro (RF-15).
- Nenhum texto integral de post persistido (LGPD); só `post_summary` curto quando aplicável.

## Testes da tarefa

- [x] **Testes unitários** — `ob-eng-scan-posts.unit.test.mjs`, **35/35 PASS**. Cobrem safe, unsafe, sem-post, sem-texto, filtro pelo ledger, cache por `post_id`, LGPD, gate do header, parada de emergência, teto por lead e falha de LLM. Rodam o `index.ts` de produção dentro do Node (não há Deno nesta máquina).
- [x] **Testes de integração** — `006_007_scan_posts.test.sql`, **31/31 PASS** (schema, CHECK de `social_id`, fila do tick, cache, erasure LGPD, evento `li_post_screened` em `ob_eng_events`) + varredura real ponta a ponta via `pg_net` contra a Unipile e o OpenRouter.
- [x] **Testes E2E** — n/a isolado (entra na 10.0 via tick).

## Arquivos relevantes

- `../../../mnt/user-data/outputs/outbound-machine/edge-functions/li-screen-post/index.ts` — **evoluir** para `ob-eng-scan-posts`.
- Tabela `ob_eng_actions` (Tarefa 2.0) — origem do filtro de já-reagidos e destino de `screened_out`.
- `techspec.md` § "Endpoints da API" / "Pontos de integração" — contrato Unipile/OpenRouter.


---

## Resultado (2026-09-09)

**Concluída, com as duas rodadas de review aplicadas.** Edge `ob-eng-scan-posts` **v5** no ar em `nearsmart`
(`verify_jwt=false`, gate `x-li-secret`). Nada a invoca ainda — o cron é da 6.0.

Entregue em `../../`:
`006_ob_eng_post_candidates.sql` · `007_eng_screen_prompt.sql` · `006_007_scan_posts.test.sql` ·
`edge-functions/ob-eng-scan-posts/index.ts` · `ob-eng-scan-posts.unit.test.mjs`.
Migrations: `ob_eng_post_candidates_v1`, `eng_screen_post_prompt_v1`, `eng_screen_post_model_gpt4omini`.
Contratos #21–#33 no `README.md` do subsistema.

**Testes: 59/59 unitários + 36/36 de banco**, mais o teste real contra a Unipile e o OpenRouter.

### Critérios de sucesso — verificados contra a API real

| Critério | Como foi provado |
|---|---|
| Só candidatos **novos e seguros** | 10 posts listados → 4 repostos descartados → 1 candidato liberado pela triagem |
| Cache não rechama o LLM | revarredura do mesmo post: `llm_calls:0` (`source:"stored"`); e ao editar a config, o cache **invalidou** e reavaliou |
| Perfil sem posts / URL inválida = no-op | URL inexistente → `profile_not_found`, HTTP 200, rotina segue |
| Nenhum texto integral persistido | só `post_summary` (95 chars); teste unitário falha se o texto vazar para qualquer escrita |

### Desvios do enunciado — e por quê

1. **O espelho do `li_post_screened` vai para `ob_eng_events`, não para `ob_activities`.** A 4.4
   pedia `ob_activities`, mas o contrato #20 (provado na 3.0) mostra que `enrollment_id` e
   `campaign_id` são NOT NULL lá e uma rotina standalone (RF-02) não tem nenhum dos dois — o insert
   bateria em NOT NULL. A `ob_eng_record_action` já emite o mesmo `event_type` na tabela certa.
2. **Tabela nova `ob_eng_post_candidates`.** O enunciado manda "registrar candidatos" e a techspec
   manda "gravar candidatos", mas o schema da 2.0 não tem onde: o CHECK de `ob_eng_actions.status`
   só aceita `reacted|undone|failed|screened_out`. Inventar um `candidate` no ledger sujaria a
   única lista confiável do que foi curtido. Detalhe no contrato #21.
3. **Não existe conta sandbox** (contrato #19). O teste real usou o mesmo envelope autorizado da
   3.0 — conta Karime Kumagai (`active=false`) sobre um perfil da própria Luby — e **nenhuma reação
   foi feita**: a varredura só lê, tria e enfileira.
4. **Modelo de triagem: `openai/gpt-4o-mini`, não Gemini Flash.** Os dois Gemini Flash citados na
   techspec e na `li-screen-post` **não existem mais** no OpenRouter (404), e o
   `google/gemini-3.8-flash`, que existe, devolve **200 com corpo sem JSON** sob o
   `data_collection:"deny"` que a LGPD exige. Contrato #24.

### Review (@task-reviewer) — duas rodadas, **aprovado**

O reviewer rodou as suítes e escreveu sondas próprias contra o código de produção. Achados
principais e o que mudou:

| Achado | Correção |
|---|---|
| **C-1** `locked_at` não era liberado em ~7 saídas nem no `catch`; e o contrato #22 ainda proibia a 6.0 de compensar | `unlock()` em toda saída **e** no catch-all; contrato #22 reescrito para **exigir** reclaim por tempo na 6.0 (15 min), como `li_tick` e `claim_outbound_batch_v1` |
| **C-2** a fila do contrato #21 não filtrava status de rotina/alvo — lead parado (RF-10) seguia na fila | query corrigida com os dois joins + tetos + `order by`; testes 18/19/20 da suíte SQL provam |
| **M-1** teto aplicado **antes** do dedup: 3 posts já triados congelavam o lead para sempre | corte movido para depois do dedup, com contador `budget_deferred`; 2 testes novos |
| **M-2** a suíte SQL fixava o id do modelo e estava em **30/31**, não 31/31 como eu havia relatado | asserção virou negativa ("não aponta para modelo morto") e a suíte passou a **sempre** mostrar o placar |
| **M-3** 401/403 global virava no-op verde lead a lead | vira **502** + `console.error`, sem sentinela por lead |
| **M-4** cache de triagem sem invalidação | invalida por modelo e por edição do prompt (contrato #30) |
| **M-5** `no_assigned_account` não reagendava (loop a cada tick) | reagenda; e conta removida da rotina virou no-op próprio (RF-12) |
| **M-6** post sem texto virava `screened_out` permanente | deixou de gravar: só não vira candidato nesta passada |
| minors | `data_collection:"deny"` no OpenRouter · sentinela `err:sem post elegivel` · limpeza de `err:%` · veredito próprio não reescrito como cache · `linkedin_url` só de `ob_leads` · repost documentado como escolha, não como fato da plataforma |

Erro de relato meu, registrado: eu afirmei "31/31" numa suíte cujo placar eu **não tinha visto** —
o `execute_sql` não devolve `raise notice`. A suíte agora termina sempre com um erro proposital
carregando o número, justamente para isso não se repetir.

**Segunda rodada — status APROVADO COM OBSERVAÇÕES, e mais três achados, todos corrigidos:**

| Achado | Correção |
|---|---|
| **N-1** (major) a query que eu publiquei no contrato #21 **não rodava**: usava `mc.business_tz` sem o join (`42P01`). E os testes exercitavam uma versão reduzida, **sem o teto diário** — a única cláusula sem cobertura era a única quebrada | query corrigida com `join li_senders` + `left join li_market_config`, e o teto diário virou `count` do ledger; **testes 34/35/36 rodam a query publicada inteira** |
| **N-2** (major) o teto não descontava os candidatos **já na fila**: um lead com 3 candidatos de ontem ganhava mais 3 hoje — 6 para um teto de 3, com triagem paga que nunca seria usada | `budget = remaining - candidatos_já_na_fila`; 2 testes |
| **N-4** (minor, mas na barreira) `cacheStillValid` era **fail-open** quando `screen_model`/`screened_at` eram nulos | falha fechada: veredito órfão volta para o LLM; 3 testes |
| **N-7** o texto do contrato #22 ainda dizia "todo caminho de saída" — a frase absoluta que autorizou o C-1 | redação alinhada ao código ("toda saída **com alvo conhecido**"), com as guardas pré-corpo explicadas |
| teste 08 tautológico (gravava `true` fixo) | virou `count(*) = 1` |
| N-5 | o teste 32 passou a reprovar também o `gemini-3.8-flash` |
| N-6 | cabeçalho do snapshot sincronizado com o publicado |

**N-3 fica como decisão explícita da 8.0** (contrato #33): a varredura não escreve em `ob_eng_events`
porque o CHECK de `event_type` só tem quatro valores e nenhum descreve "a varredura falhou" — usar
`li_react_failed` poluiria a taxa de falha de **reação** do alerta `eng_error`. Quem detecta varredura
caída hoje é o `eng_stale`. Se a 8.0 quiser taxa de falha de varredura, precisa de um `event_type`
novo no CHECK. Está escrito para ser decidido, não herdado por omissão.

O reviewer também concordou explicitamente com deixar `li_senders.active` para a hora de reagir
(contrato #32): estado que muda entre varrer e reagir tem de ser cortado no último ponto antes do
LinkedIn, senão vira uma segunda fonte de verdade que envelhece.

### O que a 6.0 herda

- A fila a consumir e a query exata: contrato #21 (com status de rotina e alvo).
- A varredura é dona do `next_poll_at` e solta o `locked_at` em toda saída — **mas a 6.0 tem de
  manter um reclaim por tempo mesmo assim** (contrato #22): se a edge morrer, nada dela roda.
- `ob_eng_post_candidates` é **derivado**: pode ser reconstruído por uma revarredura. O ledger não.
- `max_per_lead_per_day` é imposição da 6.0 — a 4.0 só respeita o teto total por lead. A cláusula
  está na query do contrato #21 e é testada (34/35).
- A varredura **não** confere `li_senders.active` (contrato #32): isso é do `unipile-push`.

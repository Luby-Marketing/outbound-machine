# Especificação técnica
## Gerar campanha a partir das conexões de 1º grau (`/gerar-campanha-conexoes`)

> Escrita contra o banco vivo `pbvjsixlqnuzcnqahbxu` em **2026-10-13**, depois da prova de premissa do
> RF-33 (registrada em [`../../CLAUDE.md`](../../CLAUDE.md)). Decisões de desenho fechadas com a Karime na
> mesma data — ver **Principais decisões**.

## Resumo executivo

A feature **não é um motor novo**: é um *pipeline de preparação* que termina entregando ao `ob_*` uma campanha
LinkedIn comum. Tudo que é campanha (cadência, matrícula, janela, parar-ao-responder, pacing, status) continua
no motor; o que se constrói aqui é o caminho **listar → enriquecer → pontuar → revisar → escrever → revisar →
carregar**, em tabelas `ob_cx_*` com uma fase persistida que torna a rodada retomável (RF-03).

A espinha dorsal é **`ob_cx_*` + quatro edges finas + um cron de espera**: regra de negócio em plpgsql, edge só
como adaptador HTTP (Unipile, Apify, OpenRouter). A decisão mais consequente é a do **RF-21** — o texto
aprovado sai pelo modo `template` que o `gen-li-copy` já tem (`template_message` = `{cx_<rodada>_t1}`,
resolvido contra `ob_leads.variables`), sem alterar nenhuma função que serve campanha no ar, ao custo de duas
travas novas no banco: o gerador **corta em silêncio** no limite de caracteres e **só lê `variables` quando
`ob_leads.people_id IS NULL`**.

## Arquitetura do sistema

### Visão dos componentes

**Novos — banco (migrações `ob_cx_*`)**

| Objeto | Responsabilidade |
|---|---|
| `ob_offers_luby` + `ob_offers_luby_upsert/disable` | catálogo de ofertas mantido por conversa (RF-13/14) |
| `ob_cx_rounds` | a rodada: conta, oferta, **`offer_snapshot`**, idioma, `phase`, teto, `campaign_id` |
| `ob_cx_network` | a rede listada por conta (cache idempotente) |
| `ob_cx_profiles` · `ob_cx_companies` | o enriquecimento **sem prazo**, reusado entre rodadas (RF-11) |
| `ob_cx_round_items` | rodada × pessoa: estado, motivo, nota, justificativa, copy por toque |
| `ob_cx_enrich_runs` | um run da Apify: ator, `runId`, `datasetId`, itens, custo real |
| `ob_cx_events` | trilha por rodada — a rastreabilidade que o PRD pede |
| `ob_cx_screen` | **a regra determinística** de corte e supressão (RF-15/16/17) |
| `ob_cx_apply_review` | aplica a planilha que voltou (`dry_run` default `true`) |
| `ob_cx_build_campaign` | campanha `paused` + sender + sequência + copy fixa + carga |
| `ob_copy_fixa_status` · `ob_copy_fixa_guard` | a trava do RF-21 — **já construída** (`conexoes/001`–`003`), e no nível do motor, não da feature |
| `ob_cx_status` | o resumo de confirmação do RF-30 |

**Novos — edges** (Deno, `verify_jwt=false`, falham fechadas em `x-li-secret`): `ob-cx-list` (Unipile →
`ob_cx_network`) · `ob-cx-enrich` (`plan`/`start`/`poll`/`cancel` na Apify) · `ob-cx-ai`
(`voice`/`score`/`copy` via OpenRouter, com lote-orçamento-retomada) · `ob-cx-sheet` (`export`/`import` do CSV
no Storage).

**Novo — cron:** `ob_cx_enrich_poll`, **`17,27,47,57 * * * *`**, `net.http_post` → `ob-cx-enrich` com
`{action:"poll"}`. ⚠️ Correção desta spec: os minutos originais (`6,16,…,56`) eram **todos pares** e `ob_tick_*` roda
`*/2` — colidiriam em **100%** das execuções, exatamente o que se queria evitar. Minuto de cron novo tem de ser
**ímpar**, fora de `…9` (`ob_eng_tick`), `…3` (`ob_drain_email`) e `37` (`ob_li_comment_watch`) — o pg_net drena em
rajada, e colisão de segundo já foi medida neste projeto.

**Novo — plugin:** comando `/gerar-campanha-conexoes` + skill `campanha-conexoes` com
`references/receitas-conexoes.md`, carregando `motor-outbound-base` **primeiro**.

**Reusados sem alteração:** `ob_campaigns`/`ob_sequences`/`ob_steps`/`ob_campaign_senders`/`ob_leads`/
`ob_load_campaign`/`ob_tick`/`li_outbox`/`gen-li-copy`/`unipile-push`/`ob_eng_lead_suppression`/
`ob_lead_opt_out`/`block_company`/`ob_campaign_funnel`/`prompts`+`prompt_configs`/bucket `lead-imports`.

**Fluxo:** a skill chama RPC e edge em fases com parada obrigatória, e cada fase só avança gravando `phase` e
um evento. `enriquecendo` é a única assíncrona: a edge dispara o run, o cron colhe, a skill lê o progresso.

## Design de implementação

### Principais interfaces

```sql
-- RPCs: a API da feature. A skill não escreve SQL ad-hoc.
ob_cx_round_create(p_account text, p_offer_id text, p_language text, p_budget_usd numeric,
                   p_created_by text)                                 returns jsonb  -- {round_id, fase}
ob_cx_screen(p_round_id uuid)                                         returns jsonb  -- {aprovados, por_motivo}
ob_cx_apply_review(p_round_id uuid, p_fase text, p_rows jsonb,
                   p_opcoes jsonb default '{}', p_actor text default 'ob-cx-sheet',
                   p_dry_run boolean default true)                    returns jsonb
                   -- 5.0 (review, CX-54): p_opcoes {codificacao, confirmo_remocao_em_massa}
ob_cx_score_recut(p_round_id uuid, p_cut_score int, p_actor text,
                  p_dry_run boolean default true)                     returns jsonb  -- 5.0: o corte e sugestao (CX-53)
ob_cx_build_campaign(p_round_id uuid, p_cadencia jsonb, p_nome text,
                     p_dry_run boolean default true)                  returns jsonb
ob_copy_fixa_status(p_campaign_id uuid)                               returns jsonb  -- bloqueia = 0 ou recusa
ob_cx_status(p_round_id uuid)                                         returns jsonb  -- o resumo do RF-30
ob_offers_luby_upsert(p_id text, p_name text, p_resolve text, p_para_quem text,
                   p_sinais text[], p_contraindicacoes text[])        returns jsonb
```

```ts
// Edges — contrato único: POST + header x-li-secret, corpo {action, ...}
ob-cx-list    { action:"list", round_id, dry_run? }                 -> {paginas, itens, novos, cursor_esgotado}
              // dry_run e TRUE por padrao (CX-30): sem `dry_run:false` a listagem so simula
ob-cx-enrich  { action:"plan"|"start"|"poll"|"cancel", round_id }   -> {reuso, a_buscar, custo_projetado, runs}
ob-cx-ai      { action:"voice"|"score"|"copy", round_id, limit }    -> {processados, restantes, reinvocar, custo}
ob-cx-sheet   { action:"export"|"create-upload"|"import", round_id, fase, lista?, upload_id?, dry_run?,
                confirmo_remocao_em_massa? }                        -> {url | upload_url | contadores, rejeitadas}
              { action:"purge" }   // so o cron ob_cx_sheet_purge: todas as rodadas, >24 h e orfaos (CX-55)
              // 5.0 (CX-55): a volta precisa de URL de upload assinada (bucket privado); import com dry_run TRUE por padrao
              // export sem ninguem no corte: 409 ninguem_passou com {corte, faixas, fora_por_motivo} -> ob_cx_score_recut
              // ob-cx-ai score: {..., dry_run? (TRUE por padrao), limite?} (CX-49/CX-52)
```

### Modelos de dados

**`ob_cx_rounds`** — `unipile_account_id` (→ `li_senders`, **o remetente**, RF-02) · `offer_id` +
`offer_snapshot jsonb NOT NULL` (é o que cumpre "editar oferta não altera rodada aprovada") ·
`language CHECK (IN ('pt-BR','en-US')) NOT NULL` · `phase NOT NULL` (`criada → listada → enriquecendo →
triada → pontuada → revisao1 → voz → copy → revisao2 → campanha_pausada → ativada`, mais `abortada`) ·
`cut_score` (**aplicado na pontuação, não na triagem** — a nota só existe depois do `ob-cx-ai score`) ·
`budget_usd`/`spent_usd` · `batch_label UNIQUE` · `campaign_id` · `copy_slug_prefix`.

**`ob_cx_round_items`** — `round_id` + `public_identifier` (**unique**) · `lead_id` (só na carga) · `status`
(`listado|sem_dado|suprimido|cortado|pontuado|aprovado|removido|copy_pronto|carregado`) · `motivo` · `score` ·
`justificativa` · `em_campanha jsonb` · `copy jsonb` (`{"t1":…,"t2":…}`).

**`ob_cx_profiles`** — `public_identifier` PK · `title` · `company_name` · `company_linkedin_url` ·
`location` · `experience`/`education`/`skills` jsonb · `fetched_at` · `cost_usd`. Guarda **só o que decide**;
o payload cru do ator não é persistido (LGPD — a rede inteira é enriquecida, inclusive quem nunca será
contatado).

**Chave-copy:** `copy_slug_prefix = 'cx' || left(round_id::text, 8)` — **sem hífen**. ⚠️ Correção de um erro desta
spec, provado no corpo publicado do `gen-li-copy` (v38): a substituição é
`bodyText.replace(/\{(\w+)\}/g, …)`, e `-` **não** é `\w`. Com o prefixo antigo (`cx-3f2a9b1c`), o token
`{cx-3f2a9b1c_t1}` **não** seria substituído e sairia **literal para o prospect** — e `ob_copy_fixa_status`, que
espelha o mesmo regex (`'^\s*\{\w+\}\s*$'`), diria `copy_fixa=false`, `tokens=[]` e **`bloqueia = 0`**: a guarda
aprovaria a campanha que não funciona. Teste: `select ('{cx-3f2a9b1c_t1}' ~ '\{(\w+)\}')` → `false`; sem hífen →
`true`. É por isso que o precedente do Alon (`{gancho}`) funcionou.

Por toque *n*, são **três** linhas, não uma:

1. `prompts(id='<prefix>_t<n>')` — **obrigatória mesmo em modo `template`**: o gerador busca `prompts` antes de olhar
   o modo e devolve **404** se não achar;
2. `prompt_configs(prompt_id='<prefix>_t<n>', channel='linkedin', mode='template',
   template_message='{<prefix>_t<n>}', msg_char_limit = ceil(maior_texto × 1,1))`;
3. **`ob_steps.content.prompt_id = '<prefix>_t<n>'`** — é daqui que o `ob_tick` copia
   `li_outbox.prompt_version` (`NULLIF(r_step.content->>'prompt_id','')`). **Sem isso o gerador cai no fallback
   `li-offer-ai-v1`, que está em `mode='ai'`: o modelo reescreve a mensagem aprovada.** E a guarda, que junta
   `prompt_configs` por `prompt_id`, devolveria `passos_template = 0` e `bloqueia = 0` — "nada a conferir".

E `ob_leads.variables -> '<prefix>_t<n>'` com o texto exato. O token é **namespaced por rodada** porque `ob_leads` é
pool compartilhado e a mesma pessoa pode voltar numa oferta seguinte (RF-32).

### Endpoints da API

Não há API HTTP pública própria. As edges acima são os únicos endpoints, todas em
`https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/<slug>`, `POST`, autenticadas por `x-li-secret`
(`LI_PUSH_SECRET`, Vault) e **sem** JWT, como todo o motor.

## Pontos de integração

| Serviço | Uso | Erro |
|---|---|---|
| **Unipile** `GET /api/v1/users/relations` | a rede pela sessão conectada; paginar pelo `cursor` **até vir `null`** (`limit` é pedido, não promessa: 500 → 480) | `401/403` ⇒ decide `/accounts/{id}` (CX-31): ele também recusa ⇒ `chave_recusada`; responde com a conta fora de `OK` ⇒ `conta_desconectada` (reconectar, nunca recriar); 404 ⇒ `conta_inexistente_na_unipile`; falha passageira dele ⇒ transitório |
| **Unipile** posts da própria conta | cartão de voz (RF-23); pacing por `ob_li_reserve_read` | sem post ⇒ cartão só com os exemplos colados |
| **Apify** `POST /v2/acts/{ator}/runs` | **assíncrono**, com `maxTotalChargeUsd` (teto duro), `maxItems` e **`profileScraperMode` fixado** ("no email", US$ 4/mil contra US$ 10/mil); o ator de perfil aceita **`queries` ou `publicIdentifiers`** (a divergência registrada antes era falso alarme), empresa por `companies` — e a URL da empresa vem de `experience[].companyLinkedinUrl`, **não** de `currentPosition` | **201 com zero linha é FALHA** (`zero_linhas`), nunca "não tem dados" |
| **Apify** `GET /v2/actor-runs/{runId}` + `/v2/datasets/{id}/items?offset&limit` | o cron colhe quando `SUCCEEDED` | `FAILED`/`ABORTED` ⇒ item `sem_dado` com motivo (RF-10) |
| **OpenRouter** | nota, justificativa, cartão de voz e copy | sem saída útil ⇒ volta à fila; nunca texto inventado |
| **Storage** `lead-imports/conexoes/<round>/` | as duas planilhas, por URL assinada; o cru é removido no `import` | — |

O caminho síncrono da Apify (`run-sync-get-dataset-items`) **não é usado**: trava em 300 s, devolve **408** e o
run continua rodando — paga-se e perde-se o resultado.

## Abordagem de testes

### Testes unitários

Suíte de banco em arquivo (`0NN_*.test.sql`), no padrão das 001–035 do engajamento: asserção que falha
`raise exception` e aborta; placar por `raise warning` + `query_logs` (`raise notice` é descartado com
`log_min_messages=warning`); md5 do arquivo impresso para provar **qual byte rodou**. Casos críticos:

1. **A trava do RF-21** — **já escrita e rodada**, `conexoes/003`, 11 OK: `people_id IS NOT NULL` ⇒ recusa; texto maior que
   `msg_char_limit` ⇒ recusa; `template_message` diferente de `{<prefix>_t<n>}` ⇒ recusa.
2. **Regra de corte:** Luby cortada por nome (ela **não** está em `block_company`); empresa bloqueada casando
   por **nome** quando não há e-mail; prioridade `empresa_bloqueada > opt_out > ja_respondeu`.
3. **Idioma:** rodada sem `language` não nasce; toque sem `content.language` não entra.
4. **`offer_snapshot`:** editar a oferta depois não muda rodada aprovada nem campanha no ar.
5. **Idempotência:** relistar a rede não duplica; reimportar a planilha não reabre item removido.
6. **`dry_run` é read-only** em `ob_cx_apply_review` e `ob_cx_build_campaign` (zero escrita).

### Testes de integração

Chamada real, conta da Karime, **5 conexões**: `ob-cx-list` → `ob-cx-enrich` (`plan`/`start`/`poll`) →
`ob-cx-ai score` → `ob-cx-sheet` (`export`/`import`). Auditoria por `net._http_response` (forma: chave, tipo,
tamanho — nunca texto de perfil) e por `ob_cx_enrich_runs.cost_usd` contra o teto. Mais o par
`ob_load_campaign(…, true)` → `(…, false)` com a campanha ainda `paused`.

### Testes E2E

**Playwright não se aplica — a feature não tem frontend** (banco + edges; a UI Next.js do
`v2/implementacoes/README.md` nunca existiu). O E2E é a **rodada piloto do RF-34**: uma conta, oferta de
refatoração de legado, 5 pessoas, pt-BR, as duas revisões com "sim" explícito, campanha `paused`, e a prova
final — `li_outbox_steps.body_text` **byte a byte** igual ao texto aprovado (md5 de ida e de volta), com
`ob_tick` fora da janela ou em `dry_run` para nada sair.

## Sequenciamento do desenvolvimento

### Ordem de construção

1. **Esquema + catálogo de ofertas** (`ob_offers_luby`, `ob_cx_rounds`, itens, caches, eventos) e a RPC de
   oferta — nada depende de rede externa, e todo o resto depende dele.
2. **`ob-cx-list`** — premissa já provada; produz os dados reais que alimentam o resto.
3. **`ob-cx-enrich` + `ob_cx_enrich_runs` + cron** — a parte assíncrona e a única que gasta; vem antes da
   pontuação porque define o que a nota pode afirmar.
4. **`ob_cx_screen`** — a regra determinística, encaixada em `ob_eng_lead_suppression` (dono único de "quem
   pediu para parar"), mais Luby e `em_campanha`.
5. **`ob-cx-ai score`** + **`ob-cx-sheet`** + `ob_cx_apply_review` — fecha a revisão 1.
6. **`ob-cx-ai voice` → `copy`** — o cartão de voz é pré-requisito do copy; fecha a revisão 2.
7. **`ob_cx_build_campaign` + `ob_cx_status`**, com `ob_copy_fixa_status` já pronta — por último, porque é a única etapa
   que pode mandar mensagem.
8. **Skill + comando no plugin** (**v0.7.0** — a 0.6.0 já é da `/cold-call`) e o **piloto** do RF-34.

### Dependências técnicas

`APIFY_API_TOKEN` já está nos Edge Function Secrets (13/10) — **não** no Vault, e é lá que deve ficar;
`UNIPILE_API_KEY` / `UNIPILE_DSN`, `LI_PUSH_SECRET` e `OPENROUTER_API_KEY` já existem. Conta Apify com run
ilimitado (o plano free trava em 50 runs no total). Uma conta LinkedIn ativa **sem campanha no ar** — hoje há
exatamente uma, Karime Kumagai (`br`, `daily_message_cap = 40`). Nenhuma infra nova.

## Monitoramento e observabilidade

**Não há Prometheus nem Grafana neste projeto** — a infra é `ob_engine_alerts` → edge `ob-engine-alert` →
Discord, mais views de saúde e `query_logs`. A feature usa isso:

- **Views:** `ob_cx_round_status` (fase, idade da fase, contadores, gasto × teto) e `ob_cx_cost_daily`. A
  campanha resultante aparece em `ob_campaign_funnel`/`ob_campaign_metrics` como qualquer outra (RF-31).
- **Trilha:** `ob_cx_events` (fase, ator, contadores, custo) — base do relato em português da skill.
- **Níveis:** erro de configuração (`secret_ausente`) **distinto** de falha transitória
  (`secret_lookup_failed`, `http_429`, `apify_run_failed`) — a lição dos dois bugs do poller IMAP. Nenhum
  `catch {}` vazio; lista vazia nunca vira "sem dados".
- **Alerta no Discord fica para tarefa própria:** acrescentar ramo a `ob_engine_alerts` é **recortar** um corpo
  vivo de 33 KB e exige prova reversa por md5. Na v1 a espera é visível pela view, não por alerta.

## Considerações técnicas

### Principais decisões

1. **O texto aprovado sai pelo modo `template`, sem tocar no `gen-li-copy`.** Medido no corpo publicado: o
   gerador substitui `{chave}` pelos campos de `ob_leads` + `variables` e grava em `li_outbox_steps.body_text`.
   Descartados: um modo `fixed` no gerador (mexe numa função v38 compartilhada com a Talent Pool e ~4,8 mil
   matrículas vivas) e pré-gravar `li_outbox_steps` (a linha só nasce depois que o `ob_tick` cria o `li_outbox`).
   **Preço da escolha, e a razão de `ob_copy_fixa_status` existir:** (a) o corte `bodyText.slice(0, limit)`
   roda nos dois modos, então `msg_char_limit` baixo **corta a mensagem em silêncio**; (b) o gerador só lê
   `variables` quando `li_outbox.person_id` é nulo — e ele vem de `ob_leads.people_id` —, então lead ligado ao
   cadastro `people` manda **mensagem vazia**.
   ✅ **Validado em produção antes de a feature existir** (2026-10-14): a campanha "Webinar Legacy to AI-Ready
   - Alon - US - Out/26" usou exatamente este caminho, com `template_message='{gancho}'`, e **283 de 283**
   toques saíram com `body_text` idêntico ao texto gravado, zero LLM, nada truncado. Ela passou raspando nas
   duas armadilhas: limite em 600 contra um maior texto de 549 (no default de 500, 42 mensagens cortadas) e
   `people_id` nulo nos 284 leads. **Decorrência:** a trava deixou de ser artefato desta feature e virou
   objeto do motor — `ob_copy_fixa_status` + a suíte `003` (11 OK), aplicadas em 14/10. O gatilho que recusa
   a ativação (`002`) está escrito e **não instalado**; a conferência é **passo obrigatório da skill**,
   escrito em 14/10 na Fase 7 de `criar-campanha-outbound` e em `sql-receitas.md §7` (depois de carregar, antes do
   "sim"). ⚠️ **São três números, não dois** (revisão de 14/10): `passos_template > 0`, `bloqueia = 0` e `tokens` não
   vazio — `bloqueia = 0` sozinho é verdadeiro também quando a guarda não encontrou passo nenhum (falta `prompt_id`)
   ou nenhum token (hífen na chave).
2. **Planilha em CSV com vírgula** (decisão da Karime), UTF-8 com BOM para preservar acento, e `import`
   tolerante a `,` ou `;` com ou sem BOM, porque o Excel pt-BR re-salva com `;`. A coluna-chave é opaca
   (`#id`) e é por ela que a volta casa; **linha removida é pessoa removida** (RF-19).
3. **Regra determinística corta, IA só pontua quem sobrou** — mais barato, mais rápido, e a nota passa a
   existir só para quem pode entrar; os de fora saem como contagem por motivo (RF-15).
4. **Espera por cron, não por webhook da Apify** — padrão provado do `ob-enrich-leads` (lote, orçamento,
   retomada) e nenhuma porta pública a mais com segredo na configuração de terceiro.
5. **Sequência plana, sem convite** (1º grau já aceitou): `linkedin_message` + `wait` + `end`, e **um único**
   `ob_campaign_senders` com a conta do dono — é o que garante o RF-02, já que `ob_load_campaign` faz
   round-robin ponderado entre os senders que encontrar.
6. **A correção limpa fica registrada como dívida, não feita agora** (decisão da Karime, 14/10). O lugar certo
   da trava é dentro do `gen-li-copy`: em `mode='template'` e toque que não é convite, **falhar** quando o
   corpo renderiza vazio ou passa do limite, em vez de enviar. Isso dispensa o espelho em SQL — e
   `ob_copy_fixa_status` **é** um espelho do gerador, que descola se o gerador mudar. Duas armadilhas de
   escopo para quem fizer: convite com `note_mode:"none"` tem corpo vazio **de propósito** (a guarda não pode
   pegá-lo), e no modo `ai` o corte é a contenção desejada, não um defeito. Enquanto não for feito, a camada
   real é a skill.
7. **O default de `msg_char_limit` fica em 500.** Subir para 1000 foi considerado e descartado: `alter column
   set default` só vale para linhas futuras que omitam a coluna, então não mexe nas 8 configs de template que
   hoje estão em 500 — não cobre a exposição atual. E onde agiria, agiria contra: o mesmo campo vira
   `{char_limit}` no prompt de IA, e o único sinal de resposta que temos associa texto longo a taxa pior
   (146–284 caracteres → 16–22%; 402–581 → ~3,6–3,8%). O limite passa a ser **sempre explícito** na receita.

### Riscos conhecidos

> ⚠️ **Quatro armadilhas provadas no banco vivo em 2026-10-14** (revisão do plano, ver
> [`revisao-do-plano.md`](./revisao-do-plano.md)) — as três primeiras são **silenciosas**: a campanha "funciona" e a
> mensagem sai errada.
>
> 1. **Token com hífen não é substituído** e a guarda não vê (ver "Chave-copy", reescrita).
> 2. **Sem `ob_steps.content.prompt_id`** o gerador cai em `li-offer-ai-v1`, que está em `mode='ai'`: o modelo
>    reescreve a copy aprovada, e a guarda diz "nada a conferir". A linha em `prompts` também é obrigatória.
> 3. **`ob_suppression` não tem nenhuma linha `type='linkedin_url'`** (509 linhas, todas `email`), e a trava por valor
>    do `ob_tick` no LinkedIn é `ob_is_suppressed(v_li_url,'linkedin_url')`: a rede de segurança está vazia para este
>    canal. Lead novo tem de **herdar** a supressão de quem já existia no pool e gravar a linha
>    `type='linkedin_url'`.
> 4. **A prova byte a byte não roda em `dry_run`**: o tick não cria `li_outbox` ali, e campanha pausada ou fora de
>    janela sai antes. Ver a 9.0 para o desenho em duas partes.

- **`people_id` não nulo zera a copy.** O maior risco, e chega por caminhos plausíveis: o dedup do
  `ob-ingest-leads` casa por e-mail/LinkedIn contra o `ob_leads` inteiro e pode **reaproveitar linha antiga que
  já tem `people_id`**; e rodar `ob-enrich-leads` neste lote preenche `people_id` de propósito. Mitigação: a
  feature **não** usa `ob-ingest-leads` nem Apollo, cria lead próprio, e `ob_copy_fixa_status` acusa qualquer
  lead em voo que renderizaria vazio. ⚠️ **Hoje isso não impede ninguém de ativar** — o gatilho não está
  instalado —, e mesmo instalado ele não cobre ativar a campanha vazia e carregar depois, porque o
  `ob_load_campaign` não chama a conferência. A segunda camada é a skill.
- **A chave de copy em `ob_leads.variables` é pool compartilhado.** Medido na campanha do Alon: os 284 leads
  vieram de **5 lotes**, incluindo lotes de agosto e setembro de outras campanhas, e a chave usada foi o
  genérico `gancho`. Nada quebrou porque só aquela campanha lê `{gancho}` em template, mas em passo de **IA**
  o `variables` inteiro entra no JSON `{person}`: texto pronto de uma campanha pode virar material para o
  modelo de outra. Daí a chave namespaced por rodada ser regra, não estilo.
- **Bloqueio de empresa só casa por nome, e só depois do enriquecimento.** Conexão não traz e-mail, e
  `ob_eng_lead_suppression` casa por domínio quando há e-mail e por **nome** quando não há — logo
  `ob_leads.company` **tem** de vir preenchido do enriquecimento, senão o nível "provável" não casa com nada.
- ✅ *Resolvido na 4.1 (15/10): a dona pôs a Luby no `block_company`, para todo o motor — CX-42 do README.*
  **A própria Luby não está em `block_company`** (conferido: zero linhas) ⇒ regra explícita por nome/domínio,
  senão colega entra na campanha.
- **Ritmo:** a única conta livre tem `daily_message_cap = 40`; 811 conexões num toque = **~21 dias úteis**, e o
  teto é dividido com o que já estiver no ar. O RF-29 proíbe subir teto para a rodada andar.
- **Janela:** a conta é `market='br'` ⇒ 9–18 `America/Sao_Paulo` (ativa, conferido). O `contrato-motor.md`
  ainda afirma que só existem contas `us` — **está desatualizado**; corrigir na entrega.
- **Apify:** contrato de entrada **por ator** (`publicIdentifiers` no de perfil, `companies` no de empresa —
  campo errado devolve 201 com zero linha); o tempo de 811 perfis é **medição, não extrapolação**; o teto de
  gasto só é garantido por `maxTotalChargeUsd` no próprio run.
- **LGPD:** enriquece-se quem nunca será contatado — guardar só o que decide, purgar o cru e a planilha, e
  honrar pedido de não contatar nas rodadas seguintes.
- **Mensagem enviada não volta.** Pausar interrompe só o que não saiu, e a skill diz isso.

### Conformidade com rules

**`.claude/rules` não existe neste repositório** (conferido: `.claude/` tem só `agents/` e `settings*.json`).
As regras vinculantes vivem em [`CLAUDE.md`](../../../../CLAUDE.md) da raiz (Supabase MCP, dry-run antes de
mutar, segredo no Vault, nunca inline de CSV, criar `paused`, idioma explícito), em
[`conexoes/CLAUDE.md`](../../CLAUDE.md) (a fronteira listar × ler perfil) e em
`references/como-falar-com-usuario.md`. Esta spec não se desvia de nenhuma; os dois desvios de **ergonomia** a
registrar são o **CSV com vírgula** (escolha explícita do usuário, contra o Excel pt-BR) e o **alerta no
Discord adiado**, para não recortar `ob_engine_alerts` agora.

### Conformidade com skills

**`.claude/skills` não existe**; as skills moram em `plugins/outbound-campaigns/skills/`. Aplicam-se:
`motor-outbound-base` (base obrigatória, com as seis referências), `criar-campanha-outbound` (o roteiro de
fases a espelhar), `bloqueio-empresas` (as 6 razões), `status-campanha-outbound` (RF-31) e `lista-cold-call`
(o padrão *view + RPC com `dry_run` default `true` + lote idempotente* que esta feature repete). A skill nova
é **fina**: carrega a base e executa as receitas, sem duplicar o contrato do motor.

### Arquivos relevantes e dependentes

| Arquivo | Relação |
|---|---|
| `tasks/prd-campanha-conexoes/prd.md` | o PRD que esta spec implementa |
| `conexoes/CLAUDE.md` | a prova de premissa (RF-33) e os números medidos |
| `conexoes/001_ob_copy_fixa_status.sql` | **aplicada 14/10** — a conferência da copy fixa, no nível do motor |
| `conexoes/002_ob_copy_fixa_guard.sql` | o gatilho que recusa ativar — **escrito, não aplicado** (recusado em 14/10) |
| `conexoes/003_ob_copy_fixa.test.sql` | a suíte — 11 OK, 2 casos pulados por falta do gatilho |
| `conexoes/edge-functions/ob-probe-conexoes/index.ts` | a sonda — **apagada** do projeto (14/10, não aparece mais em `list_edge_functions`); o arquivo fica como registro da prova |
| `fase2/edge-functions/gen-li-copy/index.ts` | **dependência crítica** do RF-21 (modo `template`, corte por `limit`, ramo `person_id`) |
| `enriquecimento/edge-functions/ob-enrich-leads/index.ts` | o padrão de lote / orçamento / retomada a copiar |
| `fase2/edge-functions/ob-profile-insights/index.ts` | prior art de cache de digest (cartão de voz) |
| `cold-call/006_ob_cold_call_review_ajustes.sql` | prior art de view + RPC `dry_run` + lote idempotente |
| `INDEX.md` · `v2/README.md` · `CREDENCIAIS.md` · `plugin.json` | a atualizar na entrega (objetos, edges, cron, `APIFY_API_TOKEN`, versão 0.6.0) |

# Especificação técnica

> **Visitar, curtir e comentar como passos da cadência** — PRD `prd.md` (RF-18…RF-45). Conferida contra o projeto
> `pbvjsixlqnuzcnqahbxu` em **2026-09-14**; onde divergir do banco, **o banco vence**. Os `#NN` são os contratos de
> `../../README.md`.
>
> **Ajustes de 2026-09-16**, depois da tarefa 2.0 e do review dela: a classificação de erro ("Pontos de integração →
> Erros") e o alerta de taxa de falha seguem as decisões 4 e 5 de `tasks.md`.
>
> **Ajustes de 2026-09-17, na tarefa 7.0:** `ob_li_engagement_status` **não tem parâmetro de limite** (a lista de
> remoção é sempre completa, #73/#160), e `cotas` e `resumo_ativacao` **não** filtram por `p_lead_id`; as chaves e as
> duas fórmulas viraram contrato (#158, #159). A ação `preview` está no ar desde 21/09, na **v7** da edge, publicada
> pela CLI: o `index.ts` (136.417 bytes) não cabe numa chamada de `deploy_edge_function` (#162).
>
> **Ajustes de 2026-09-17**, na tarefa 6.0: a ação `watch` recebe `engagement_ids` de uma conta (e não um
> `engagement_id`), e a agenda, as retentativas e o aviso seguem os contratos #151–#155 de `../../README.md`. No review
> da 6.0, a última checagem passou a terminar só com leitura provada (`watch_read`), o aviso que não sai mais ficou
> carimbado (`reply_abandoned`) e o opt-out passou a encerrar o acompanhamento (decisão 12 de `tasks.md`, #157).

## Resumo executivo

Os três passos entram no **motor de campanhas `ob_*`**, não no subsistema `ob_eng_*`. O `ob_tick_linkedin` já varre
os tipos `linkedin%`, e a `CHECK` de `ob_steps.type` já aceita `linkedin_visit`, `linkedin_react_post` e
`linkedin_comment_post`. Hoje um ramo do `ob_tick` pula esses tipos com `linkedin_step_deferred`. Esse ramo passa a
delegar a uma função nova, `ob_li_engage_step`, só em campanha com a chave `li_engagement_steps` ligada (RF-19).
Toda chamada à Unipile e ao LLM fica numa **edge nova e isolada, `ob-li-engage`**; a `unipile-push`, que envia
convites e mensagens das campanhas no ar, não é republicada.

Três garantias orientam o desenho:
- **Comentário nunca sai duas vezes.** A vaga é reservada no ledger antes da chamada, os comentários do post são
  conferidos antes de publicar, e resultado incerto é reconciliado, nunca repetido.
- **Nada público sai sem barreiras em série.** Filtros determinísticos, a triagem de curtida do v1 intacta, a
  triagem de comentário e, para o texto, um validador determinístico mais um juiz de IA de outro modelo.
- **Cota e ritmo próprios por conta**, reservados no disparo, sem consumir convite, mensagem nem `daily_react_cap`.

## Arquitetura do sistema

### Visão dos componentes

**Novos**
- **`ob_li_engagements`** (tabela) — ledger dos três passos; também guarda descartes e é a lista de remoção (RF-41).
- **`ob_li_post_screenings`** (tabela) — cache de veredito por publicação e prompt, sem o texto do post.
- **`li_sender_engagement_usage`** (tabela) — reservas do dia por conta e tipo.
- **`ob_li_engage_step()`** — máquina de estados do passo, chamada pelo `ob_tick`.
- **`ob_li_reserve_engagement()`** — reserva atômica de cota e espaçamento (#67).
- **`ob_li_record_engagement()`** — único escritor do ledger, para o tick e para as edges (#16).
- **`ob_lead_opt_out()`** — dono único do opt-out, com as quatro fontes (#35).
- **`ob_li_comment_watch()`** e o cron de mesmo nome — agendam a leitura das threads.
- **`ob_li_engagement_status()`** — status, relatório e dados do resumo de ativação (RF-35, RF-41–43).
- **Edge `ob-li-engage`** — ações `visit`, `prepare`, `like`, `comment`, `reconcile`, `watch` e `preview` (esta
  escrita na 7.0 e publicada na v7 em 21/09, #162).
- **Prompts no banco** — `eng-screen-comment-v1`, `eng-write-comment-v1` e `eng-judge-comment-v1`.

**Modificados**
- **`ob_tick`** — só o ramo de engajamento; `linkedin_reply_comment` continua pulado.
- **`ob_eng_lead_suppression`** — passa a chamar `ob_lead_opt_out`.
- **`li_senders`** — `daily_visit_cap` 30, `daily_step_like_cap` 15, `daily_comment_cap` 8.
- **`ob_campaigns`** — `li_engagement_steps boolean not null default false`.
- **`li_market_config`** — `discord_template_comment`.
- **`ob_campaign_health`** — `last_dispatch_at` passa a contar os passos novos. Sem isso, `campaign_stale` (mais de
  26 h) e `campaign_starved` (3 h ou mais; condição 14, aplicada em 2026-09-14) acusariam campanha parada numa
  cadência de engajamento.
- **`ob_engine_alerts()`** — condições `li_engage_error` e `li_comment_uncertain`.
- **Plugin** — `contrato-motor.md`, `sql-receitas.md`, `como-falar-com-usuario.md` e as skills de criar e de status;
  versão 0.5.0. A skill de criar grava o idioma da campanha também nos passos de comentário.

**Fluxo de dados.** O `ob_tick` roda o prelúdio LinkedIn que já existe (conta fixa, sender ativo, janela da conta,
URL, supressão e `li_outbox`) e chama `ob_li_engage_step`. Pelo ledger, ela dispara `prepare` (que deixa uma linha
`ready`), reserva e dispara a execução (`queued` → `done`), ou avança e pula a matrícula. As respostas correm à parte:
o cron `ob_li_comment_watch` chama a edge `watch`, que grava no ledger e avisa no Discord.

## Design de implementação

### Principais interfaces

```sql
ob_li_engage_step(p_enr ob_enrollments, p_step ob_steps, p_lead ob_leads,
                  p_lo li_outbox, p_dry_run boolean) returns text
  -- contador do tick: advanced | waiting | dispatched | would_send | skipped | skipped_cap
ob_li_reserve_engagement(p_account text, p_action text) returns text
  -- ok | cap | spacing | inactive | not_found   (dia no fuso da CONTA, #54)
ob_li_record_engagement(p_engagement_id uuid, p_transition text, p_patch jsonb) returns jsonb
ob_lead_opt_out(p_lead_ids uuid[]) returns setof uuid
ob_li_comment_watch(p_batch int, p_dry_run boolean) returns jsonb
ob_li_engagement_status(p_campaign_id uuid, p_lead_id uuid default null) returns jsonb
```

Contrato de `ob_steps.content`, no vocabulário do banco, que a edge traduz para a v1 (#14):
- **`linkedin_visit`:** `{}`.
- **`linkedin_react_post`:** `{"reaction_type":"linkedin_like"}`.
- **`linkedin_comment_post`:** `{"language":"pt-BR","tone_hint":"…"}`.
  - `language` é **obrigatório**: a skill grava o idioma da campanha, como já faz nos demais toques (RF-38).
  - `tone_hint` é opcional, com até 280 caracteres.
  - Sem `language`, o comentário **não sai**. O trigger da chave recusa ligar a campanha, e em tempo de execução o passo
    é pulado com `li_engage:sem_idioma`. Diferente da mensagem de LinkedIn, **não há fallback** para o mercado da
    conta.

**Máquina de estados do passo** (em ordem):
1. **Opt-out** → `ob_skip_step('li_engage:opt_out')`. Não use o motivo único de `ob_eng_lead_suppression`: ele põe
   bloqueio antes de opt-out, e bloqueio não barra passo (RF-32). O opt-out de um lead de empresa bloqueada sumiria.
2. **`done`** → avança. **`skipped`** → `ob_skip_step` com o motivo gravado.
3. **`queued`/`in_flight` com menos de 15 min** → espera. Mais velha: visita e curtida voltam à fila; **comentário
   vira `uncertain`**.
4. **`uncertain`** → dispara `reconcile`.
5. **Visita** → reserva, `queued`, `visit`.
6. **Curtida e comentário.**
   - Com `ready`: reserva, `queued` e disparo. Conflito no índice de vaga descarta o post e volta a preparar.
   - Sem `ready`: reserva leitura (`ob_li_reserve_read`, #61), dispara `prepare` e adia 10 min.
   - Falha do post: tenta o próximo, até 3 por passo. Falha da conta: adia para a janela seguinte, e desiste do post
     depois de 3 dias úteis contados do primeiro adiamento. A classificação está em "Pontos de integração → Erros"
     (decisões 4 e 5 de `tasks.md`, 2026-09-16).
7. **`cap`** → adia para a abertura da janela seguinte, com jitter (#57). **`spacing`** → +3 a 8 min. Nunca troca de
   conta (RF-21).
8. **Dry-run** → mesma classificação, sem escrita (#55).

**Validador determinístico do texto** (RF-36/37). Cada regra tem canário (#100):
- uma ou duas frases, sem quebra de linha, entre 30 e 300 caracteres;
- sem URL, `@`, `#` nem emoji (`Extended_Pictographic`);
- sem os traços U+2012–U+2015;
- sem "Luby", "Nearsmarter" nem a lista de termos de serviço.

O juiz `eng-judge-comment-v1`, de modelo diferente do redator, decide o resto: texto específico ao post, sem pitch
nem CTA, e escrito no idioma do passo (`content.language`), mesmo quando o post está em outra língua. Desde a
calibração v5 (decisão 8 de `tasks.md`), o juiz primeiro lista em `afirmacoes_fora_da_publicacao` os trechos que a
publicação não sustenta, e a edge reprova quando a lista tem algum trecho, mesmo com os booleanos verdadeiros.

### Modelos de dados

```sql
ob_li_engagements(
  id uuid pk,
  action text,                                    -- visit | like | comment
  campaign_id, enrollment_id, step_id uuid,       -- FK NO ACTION (#2)
  lead_id uuid,                                   -- FK ob_leads ON DELETE CASCADE (#18)
  unipile_account_id text,                        -- FK li_senders
  post_id text,                                   -- CHECK like 'urn:li:%' (#13): activity OU ugcPost (1.0); nulo na visita
  post_url, posted_at, post_language,             -- post_language = detectado na triagem
  comment_language,                               -- = content.language do passo
  reaction_type, comment_text,                    -- comment_text com até 1250 caracteres
  comment_id text,
  status text,  -- ready|queued|in_flight|done|uncertain|failed|discarded|skipped
  family text,  -- opt_out|tema_sensivel|nao_avaliavel|contexto_post|validacao
  reason text,
  attempts int, claimed_at, done_at,
  payload jsonb,                                  -- até 2 KB
  watch_until, next_watch_at, lead_replied_at, reply_comment_id,
  reply_notified_at, comment_gone_at, created_at, updated_at)
-- vagas (índices únicos parciais):
--   visit   (enrollment_id, step_id)       em queued|in_flight|done
--   like    (unipile_account_id, post_id)  em queued|in_flight|done                   -- RF-26
--   comment (unipile_account_id, post_id)  em queued|in_flight|done|uncertain|failed  -- RF-27
--   qualquer (enrollment_id, step_id)      em ready|skipped
-- CHECK: done exige conta e done_at; like/comment done exige post_id e post_url;
--        comment done exige comment_id, comment_text e comment_language

ob_li_post_screenings(
  post_id, prompt_id,                             -- pk
  screen_model, screened_at, verdict, family, reason, confidence, language,
  summary,                                        -- até 280 caracteres
  source)                                         -- llm | rule
-- cache inválido se mudar o modelo ou o prompt (#30)

li_sender_engagement_usage(
  unipile_account_id, usage_date, action,         -- pk; data no fuso da conta
  reserved_count, last_reserved_at)
```

**Seleção de publicação** (feita pela `prepare`), da mais recente para a mais antiga. A edge ordena por
`parsed_datetime` e não depende da ordem da Unipile: na 1.0, um repost veio entre autorais fora da ordem de
`parsed_datetime`, que no repost é a data do post original (#126):
- **Descartes gratuitos, antes da IA:** sem `social_id`; todo repost (#23); autor diferente; ano anterior, pelo corte
  de `ob_eng_post_min_posted_at` (#122).
- **Curtida:** `permissions.can_react`, `user_reacted` vazio (ausente ou nulo), nenhuma curtida da conta no ledger nem em
  `ob_eng_actions`, aprovada pelo `eng-screen-post-v1` do v1 intacto e sem veredito duro de comentário (RF-33/34).
  Reprovação já gravada em `ob_eng_post_candidates` vale. **O passo de curtida roda a triagem de comentário** quando
  não há veredito válido em cache (decisão 7 de `tasks.md`): o v1 sozinho aprovava post fora do B2B. Só o `duro` barra.
- **Comentário:** `permissions.can_post_comments`, no máximo 60 dias, as duas triagens aprovadas com confiança e texto
  aprovado pelo validador e pelo juiz. Post em língua diferente da do passo **é elegível**; o impedimento é só o
  idioma que a triagem não identifica (RF-32).
- **Falha não é veredito.** Erro de IA ou da Unipile não grava veredito nem descarte (#25).

### Endpoints da API

A edge responde em `POST /functions/v1/ob-li-engage`, com `verify_jwt=false` e falha fechada em `x-li-secret`.

| `action` | Corpo | O que faz |
|---|---|---|
| `visit` | `engagement_id` | `GET /users/{id}?notify=true`; grava `provider_id`/`network_distance` no `li_outbox`, sem lookup à parte |
| `prepare` | `enrollment_id`, `step_id` | resolve o `provider_id` (lookup sem notificação) se faltar; lista até 3 páginas; filtra, tria, redige e valida; grava `ready`, `discarded` ou `skipped`; orçamento de 110 s |
| `like` | `engagement_id` | `POST /posts/reaction` |
| `comment` | `engagement_id` | se a conta já comentou o post, grava `done`; senão, `POST /posts/{social_id}/comments`. A pré-conferência só autoriza o POST se for **provada**: todas as páginas lidas até `cursor` nulo, cada uma com `200` e `items` em array. Página ilegível, `200` sem `items` ou páginas esgotadas com `cursor` restante **não publicam** (as duas primeiras adiam; páginas esgotadas viram `failed` com `noop`, e o `prepare` já descarta post com mais de 500 comentários: decisão 6 de `tasks.md`). Antes do POST a execução revalida texto, idioma e validador da linha e reconfere campanha, matrícula e chave. A garantia contra duplicata é a vaga reservada antes, não a pré-conferência |
| `reconcile` | `engagement_id` | procura o comentário da conta (`author_details.id` = `li_senders.provider_id`) em **todos** os itens das páginas: achou, `done`; 3 buscas em 1 h sem achar, `failed` (vaga segue queimada) |
| `watch` | `engagement_ids` (1 a 10, uma conta; 6.0) | `GET /posts/{social_id}/comments?comment_id=…`, lida até `cursor` nulo; resposta do lead (`author_details.id` = `provider_id` do lead) vai para o ledger (só ids e horário) e o Discord (entrega única); retentativa do aviso relê a thread |
| `preview` (v7, 21/09) | `campaign_id`, `limit` ≤ 3 | exemplos reais do RF-42, até 10 leads tentados (varrendo até 100 matrículas); só reserva leitura. Portas conferidas em produção: 401 segredo errado, 404 campanha inexistente, 409 campanha sem passo — sem chamada externa |

Antes de tocar o LinkedIn, toda escrita reivindica a linha (`queued` → `in_flight`, update condicional) e reconfere
campanha ativa, matrícula `active`/`waiting` e chave ligada: o `pg_net` drena depois da pausa (#69).

## Pontos de integração

**Unipile v1** (`UNIPILE_API_KEY`/`UNIPILE_DSN`, Edge Secrets). Conferido na documentação em 2026-09-14 e **provado na
instância real em 2026-09-15** (`1_task.md`, contratos #123 a #126):
- **Perfil:** `notify` vale `false` por padrão. Com `notify=true` (a visita), a resposta traz `provider_id` e
  `network_distance`.
- **Comentar:** `POST /api/v1/posts/{social_id}/comments`, multipart, texto de 1 a 1250 caracteres. Devolve 201
  `{object:"CommentSent", comment_id}`. O `comment_id` é igual ao `id` do item na listagem.
- **Listar comentários:** aceita `sort_by`, mas **não dependa da ordem**: o mais antigo veio primeiro com `MOST_RECENT`
  (post da Febraban Tech) e sem `sort_by` (post da Karime), com 2 comentários em cada. Com `comment_id`, lista as
  respostas, que trazem `thread_id` igual ao id do pai.
  - **Autor.** Cada item traz `author` (nome) e `author_details.id`, que é o `provider_id` (`ACo…`). A leitura por outra
    conta foi provada no caso da `watch`: a resposta da Karime, lida pela conta do Rodrigo, veio com o
    `li_senders.provider_id` dela.
  - **Distância.** `author_details.network_distance` não é confiável (`DISTANCE_3` até para primeiro grau).
  - **`reply_counter`.** No item de primeiro nível, sobe quando chega resposta.
  - **Vazia.** A listagem de respostas vazia devolve `items=[]` e `total_items=null`.
- **Post:** traz `permissions.can_post_comments` e `user_reacted`. A chave `user_reacted` falta quando a conta não
  reagiu.
  - **`social_id`.** Vem como `urn:li:activity:…` **ou** `urn:li:ugcPost:…`. Nos `ugcPost` autorais vistos, o `id` difere
    do número do `social_id`; nos reposts `ugcPost`, coincidiu. O `social_id` nunca é derivado do `id` nem da URL.
  - **Data.** `parsed_datetime` é o relógio do id; no repost, é a data do post original, e o item traz
    `repost_parsed_datetime`. O `date` do post é relativo ("2w"); o do comentário é ISO.
  - **Ordem.** Entre os autorais, a listagem veio em ordem decrescente; o repost entra fora da ordem de
    `parsed_datetime`. A edge ordena mesmo assim.
- **Não existem:** webhook de comentário e rota para apagar ou editar.
- **Limites recomendados:** cerca de 100 perfis e 100 ações por tipo, por conta e por dia. A visita soma com os
  lookups dos convites.

**Erros.** A edge segue a classificação da `unipile-push`: `classifyLiError`, no-op por conta, e 401/403 global grita
(#29). No comentário, timeout, rede ou 5xx depois do envio viram `uncertain`.
- **O 422 se classifica pelo `type`, nunca só pelo status (#125).** A classificação por post fica numa função própria
  da `ob-li-engage`, no molde de `reactionNoop`. Ela roda antes do `classifyLiError`, que continua idêntico ao da
  `unipile-push` e preso pelo teste de equivalência.
  - **`422 errors/invalid_post`** ("Post cannot be found") e **`404 errors/resource_not_found`** são falha do post: tenta
    o próximo.
  - **404 de rota** (`{message:"Cannot GET …"}`, sem `type`) é erro de configuração e grita.
  - **422 com outro `type`** (decisão 5, 2026-09-16). O `type` do 422 de limite **nunca foi observado**, então o
    desconhecido é tratado como "conta recusou" (abaixo), com três travas: alerta na **primeira** ocorrência, com status,
    `type` e corpo truncado; no máximo **2 tentativas** no mesmo post, e a segunda vira `failed`
    (`li_engage:422_desconhecido`); e a vaga segue ocupada. Retentar é seguro porque a pré-conferência provada roda antes
    de qualquer POST novo. Quando o `type` aparecer, ele vira contrato e muda de classe.
- **A fronteira entre `failed` e "adia" é a origem do erro** (decisão 4, 2026-09-16). Vale para as três ações; só no
  comentário a vaga faz diferença.

  | Origem | Exemplos | No ledger | Vaga do comentário | `li_engage_error` |
  |---|---|---|---|---|
  | Post | `invalid_post`, `resource_not_found`, comentários fechados, post fora da data na retentativa | `failed` com `noop`; tenta o próximo | queima, sem custo | não conta (#93) |
  | Conta indisponível | `account_unavailable` | `requeue` + trava do dia | guardada pela mesma linha | não conta: já há alerta de conta caída (#93) |
  | Conta recusou | 429; 401/403 (que também grita, #29); 422 desconhecido | `requeue` + trava do dia | guardada pela mesma linha | conta |
  | Não se sabe se saiu | timeout, rede, 5xx depois do envio | `uncertain` → `reconcile` | segue queimada | `li_comment_uncertain` |

  - **Trava do dia:** esgota a cota daquela ação na conta em `li_sender_engagement_usage`, que zera sozinha na virada no
    fuso da conta. Nunca zera `daily_*_cap`, que é a parada de emergência manual e não expira.
  - **Retentativa reconfere a data do post** (60 dias no comentário, ano vigente na curtida).
  - **O adiamento grava evento append-only.** `requeue` não gera evento, e sem ele o `li_engage_error` não veria o
    limite. O `ob_li_record_engagement` ganha na 4.0 um evento de adiamento, com a classe do erro no payload.

**OpenRouter** (`OPENROUTER_API_KEY`), sempre com `data_collection:"deny"`:
- **Triagem e juiz:** `openai/gpt-4o-mini`, temperatura 0.
- **Redator:** `anthropic/claude-sonnet-4.6`, temperatura 0,7, provado com JSON sob `deny` antes de ligar (#24).

**Discord.** Usa o `discord_webhook_url` do mercado da conta, com o template `discord_template_comment`.
- **Entrega única:** `reply_notified_at` é reivindicado antes do POST e desfeito se falhar; o `fetch` tem
  `try/catch` e timeout (#82, #92).
- **Não é resposta da campanha:** nada de `ob_stop_on_reply`, `messages_received` nem evento lido pela supressão
  (RF-40).

**Prova de premissa** (bloqueava a construção; **feita em 2026-09-15**, evidência em `1_task.md`).
- **Sentido Karime → Rodrigo.** A conta **Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`, `active=false` no motor) visitou o
  perfil do **Rodrigo Gardin** com `notify=true` e comentou um post dele.
- **Teste inverso,** decidido pela Karime e autorizado pelo Rodrigo. A conta do Rodrigo, que é viva, visitou o perfil da
  Karime e comentou um post `ugcPost` dela; a Karime confirmou a visita e respondeu na hora.
- **Provado na instância dedicada:**
  - a rota de comentário existe e o POST devolve `comment_id`;
  - o autor listado é o `li_senders.provider_id` de quem comentou;
  - a pré-conferência acha o comentário sem segundo POST;
  - a resposta de outra pessoa aparece listada por `comment_id`, com o `provider_id` dela, em até 89 s;
  - a visita notificada aparece para quem foi visitado.
- **Atos públicos.** Os dois comentários e as duas visitas ficam públicos (lista em `1_task.md`).

## Abordagem de testes

### Testes unitários

- **Edge** — harness Node sobre o `index.ts` de produção, mockando só Unipile, OpenRouter e Discord. Cobre cada regra
  do validador com canário; a seleção de post (repost, 60 dias, ano, `user_reacted`, `can_post_comments`);
  `notify=true` só na visita; comentário no idioma do passo, também sobre post em outra língua; passo sem `language`
  sem comentário; pré-conferência positiva sem POST; timeout virando `uncertain` sem repetição; campanha
  pausada depois do disparo sem chamada ao provedor; resposta de terceiro ignorada; e Discord desfazendo só o que não
  saiu (#95).
- **Fixtures com o formato real da 1.0.** Precisam cobrir:
  - post `urn:li:ugcPost` com `id` diferente do `social_id`;
  - um repost com `parsed_datetime` do original, mais antigo que o de um autoral listado depois;
  - um repost com `author.id` igual ao dono do perfil (`is_repost=true`), que só o filtro de repost descarta;
  - listagem de comentários em que o nosso não é o primeiro;
  - pré-conferência não provada (página com `cursor` restante depois da última, `200` sem `items`) sem POST;
  - `user_reacted` ausente;
  - `422 errors/invalid_post` classificado como falha do post, e não como limite;
  - 404 de rota diferente do 404 de recurso;
  - resposta com `thread_id` e listagem de respostas vazia com `total_items=null`.
- **Equivalência** — as mesmas fixtures passam por `normalizePost`/`pickPosts` da `ob-eng-scan-posts` e da
  `ob-li-engage`, com resultado idêntico.
- **Banco** — via `execute_sql`, com guarda de contagem, sem resíduo e com contas e mercados sintéticos (#48). Cobre
  índices de vaga; reserva com ledger atrasado (#67) e espaçamento; cada ramo de `ob_li_engage_step`, em dry-run e
  real; opt-out por cada uma das quatro fontes sozinha, inclusive lead de empresa bloqueada; e status com lista
  completa por padrão (#73) e chaves conferidas (#107).

### Testes de integração

- **`ob_tick` real em transação desfeita (#51).** O corpo enfileirado alimenta `ob_li_record_engagement` com o
  mapeamento da edge (#77, #108). Com a chave desligada, sai `linkedin_step_deferred`.
- **Não regressão do `ob_tick`.** O md5 normalizado fora do ramo substituído não muda (#111), o dry-run dá os mesmos
  contadores antes e depois, e a prioridade da fila trata passo de engajamento já preparado como pronto para enviar.
- **Alertas.** `ob_campaign_health`, `campaign_stale` e `campaign_starved` com cadência só de engajamento; alertas com o
  payload real da edge (#93).
- **v1.** Suítes 008–016 depois da refatoração do opt-out.

### Testes E2E

A superfície é o terminal, então Playwright não se aplica. O E2E é o roteiro de `/campanha-nova` com os passos novos,
até o resumo do RF-42 e sem "sim", seguido da piloto do RF-45.

## Sequenciamento do desenvolvimento

### Ordem de construção

1. **Prova de premissa.** Se falhar, o escopo é revisto antes de qualquer migration.
2. **Esquema e funções base.** Inclui o trigger que só deixa ligar a chave em campanha `paused`, sem matrícula (RF-19)
   e com `language` em todo passo de comentário (RF-38). Fica inerte.
3. **Opt-out com dono único.** Refatoração do v1 em janela de manutenção: 009–015 recusam rodar com rotina ativa
   (#60).
4. **Edge `ob-li-engage` e prompts.**
5. **`ob_li_engage_step`, ramo do `ob_tick` e `ob_campaign_health`.** Patch derivado do corpo vivo com md5 (#84); fica
   inerte com a chave desligada. O corpo mudou em 2026-09-14 (`prd-fila-justa-tick`): a prioridade "pronto para
   enviar" já cobre `linkedin%` e rebaixa para "preparo" o passo sem `li_outbox.network_distance`. Por isso `visit` e
   `prepare` gravam esse campo ao resolver o perfil.
6. **Leitura de respostas.** Cron `37 * * * *`, livre em 2026-09-14. Checagens em +2 h, 6 h, 1, 2, 4, 7, 10 e 14
   dias, só na janela da conta, com uma leitura reservada cada.
7. **Status e preview.**
8. **Alertas.** Detector reescrito a partir do corpo vivo (14 condições em 2026-09-14; espelho em
   `../../../motor/ob_engine_alerts_campanha_parada.sql`), em segunda janela com regressão completa.
9. **Skills e plugin 0.5.0**, com suíte de texto.
10. **Go-live.** RF-44 reconferido, roteiro e piloto. Antes de baixar o teto da conta, listar toda campanha que a usa.

### Dependências técnicas

- **Prova de premissa:** a conta da Karime conectada (`li_contas_status()`) e o Rodrigo disponível.
- **Janelas 3 e 8:** autorização explícita da Karime para pausar e religar as rotinas `Engagement Networking -
  Rodrigo - Set/26` e `Engagement Networking - Tiago - Set/26`, ativas até 2026-10-02. Depois dessa data não há pausa.
- **Segredos:** nenhum novo. O balde de leitura já está semeado nas 9 contas ativas (#94).
- **Plugin:** publicar é ato de git (#113).

## Monitoramento e observabilidade

A pilha é **Supabase e Discord**, sem Prometheus nem Grafana.

**Métricas.** `ob_li_engagement_status` devolve, por campanha: volume por tipo de passo, comentários com texto e
conta, passos pulados por motivo, descartes por família, respostas, `uncertain` pendentes e uso de cota por conta e
tipo.

**Eventos** em `ob_activities`, append-only e com campanha e matrícula: `li_profile_visited`, `li_post_liked`,
`li_post_commented`, `li_comment_uncertain`, `li_engage_failed` e `li_comment_reply_received`. Nenhum é lido como
resposta.

**Logs das edges.** `info` por ação; `warn` para no-op esperado; `error` para ledger que falha depois de o provedor
aceitar.

**Alertas** no pipeline `ob_engine_alert`, uma linha por chave (#89):
- `li_engage_error:<conta>` — ≥ 30% de falha com ≥ 5 tentativas em 2 h, no-op excluído (#87, #93). Conta como falha o
  `li_engage_failed` fora do no-op **e** o evento de adiamento por "conta recusou"; falha do post e
  `account_unavailable` ficam fora (decisão 4). **Exceção:** um 422 de `type` desconhecido abre o alerta na primeira
  ocorrência, sem os limiares (decisão 5).
- `li_comment_uncertain:<conta>` — comentário sem reconciliar há mais de 1 h.

**Parada de emergência.**
- Pausar a campanha.
- Zerar `daily_comment_cap` para uma conta. É a alavanca **manual** e não expira; a trava automática por erro da conta
  é outra coisa (esgota só a cota do dia) e nunca mexe no teto.
- `cron.unschedule('ob_li_comment_watch')`.

Não desligue a chave de uma campanha no ar: isso pula os passos e avança a matrícula.

## Considerações técnicas

### Principais decisões

- **Passos no motor de campanhas.** O PRD reverte o v1, e cadência, conta fixa, parar ao responder e pausa já
  existem no `ob_tick`. O risco de mexer nele fica contido num ramo só, que delega a uma função testável.
- **Edge nova e isolada** (a opção mais robusta, escolhida em 2026-09-14). Um bug de engajamento não derruba
  convite nem mensagem; a `unipile-push` não é republicada, e edge publicada já divergiu do repo (#122); e comentar
  exige várias chamadas encadeadas, que não cabem num executor de chamada única. O custo é a classificação de erro
  duplicada, presa por teste de equivalência. Estender a `unipile-push` foi descartado.
- **Ledger próprio.** `li_outbox_steps.action` só aceita convite, mensagem e inmail; o `unipile-webhook` mostraria o
  comentário como "abordagem"; e `ob_eng_actions` exige rotina.
- **Vaga de comentário queimada na primeira tentativa.** É a leitura segura do RF-27, já que não há como apagar.
- **Curtida usa a triagem do v1 intacta** (RF-34); a triagem de comentário vem por cima, também no passo só de curtida
  (decisão 7, 2026-09-16).
- **Chave por campanha, desligada por padrão.** O comportamento atual fica preservado, e o RF-44 vira conferência de
  go-live. Nenhuma sequência tinha passo de engajamento em 2026-09-14.
- **Idioma do comentário vem do passo, nunca do post nem do mercado** (ajuste do PRD em 2026-09-14). Um comentário
  irreversível só sai numa língua que alguém escolheu na montagem da campanha, inclusive sobre post em outra língua.
- **Decisões de 2026-09-14:** opt-out com dono único já nesta entrega; visita sem trava de modo privado, só com aviso
  no RF-42.
- **Resposta do lead sem texto persistido.** O ledger guarda só ids e horários (LGPD).

### Riscos conhecidos

- **Termos do LinkedIn.** O User Agreement proíbe comentar e curtir por automação. Mitigação: tetos baixos,
  espaçamento, janela, piloto com teto 5 e critérios de parada.
- **Instância dedicada.** A v1 já negou uma rota documentada (#15). Mitigação: a prova de premissa vem primeiro.
- **Patch do `ob_tick`.** Outra frente mexeu no mesmo corpo em 2026-09-14. Mitigação: derivar do corpo vivo no dia,
  conferir md5, dry-run antes e depois, e manter a chave desligada até a piloto.
- **Cota de perfil.** Visita soma com os lookups; o 422 de limite de perfil, reconhecido pelo `type`, adia em vez de
  falhar (#125).
- **Visita invisível.** Modo privado, ou o lead com conta gratuita, que só mostra 3 visitantes. É aviso, não
  garantia.
- **Rotinas reais** pausadas nas janelas 3 e 8.
- **Virada do ano e 60 dias.** Fixtures em horas; corte fixo nos testes da edge (#122).
- **LGPD.** O comentário segue público depois que o lead é apagado. A remoção manual vem antes, pela lista do RF-41
  (#3).

### Conformidade com rules

- Não há pasta `.claude/rules` no repositório nem em `~/.claude` (conferido em 2026-09-14). As regras de fato estão
  no `CLAUDE.md` da raiz (projeto único, dry-run, criar `paused`, segredos, tick global), no `engajamento/CLAUDE.md`
  (Supabase-native, as RPCs são a API, não-negociáveis) e no `plugins/CLAUDE.md` (conhecimento na base, regra de UX,
  nenhuma edge republicada por plugin).

### Conformidade com skills

- Não há pasta `.claude/skills` no repositório.
- **`outbound-campaigns:motor-outbound-base`** — base obrigatória.
- **`outbound-campaigns:criar-campanha-outbound` e `outbound-campaigns:status-campanha-outbound`** — as skills que
  mudam; `engajamento` serve de referência de texto sobre irreversibilidade.
- **`supabase-postgres-best-practices` e `supabase`** — migrations, funções, RLS, `pg_cron`/`pg_net`, edges.
- **`context7`** — API da Unipile, consultada nesta spec.

### Arquivos relevantes e dependentes

- **Plano e registro:** `./prd.md`, `../../README.md` (contratos citados), `../../CLAUDE.md`, `../../GO-LIVE.md`
  (molde da piloto).
- **Referência** (ler, não republicar): `../../edge-functions/ob-eng-scan-posts/index.ts`,
  `../../../fase2/edge-functions/unipile-push/index.ts`, `../../../fase2/edge-functions/gen-li-copy-preview/index.ts`,
  `../../005_ob_eng_record_action.sql`, `../../007_eng_screen_prompt.sql`, `../../010_ob_eng_reserve_react.sql`,
  `../../../motor/ob_tick_cold_start_prioridade_envio.sql` (último patch do `ob_tick`).
- **A modificar:**
  - banco: `ob_tick` (com snapshot novo), `../../009_ob_eng_tick.sql` (`ob_eng_lead_suppression`),
    `../../../motor/ob_engine_alerts_campanha_parada.sql` (detector vivo), `../../../fase2/ob_metrics_health_views.sql`;
  - plugin: `plugins/outbound-campaigns/skills/motor-outbound-base/references/{contrato-motor,sql-receitas,como-falar-com-usuario}.md`,
    `plugins/outbound-campaigns/skills/{criar-campanha-outbound,status-campanha-outbound}/SKILL.md`,
    `plugins/outbound-campaigns/.claude-plugin/plugin.json`;
  - docs: `v2/implementacoes/INDEX.md`, `CREDENCIAIS.md`.
- **A criar:** `../../017_…` em diante (migrations e suítes), `../../edge-functions/ob-li-engage/index.ts` e sua suíte
  Node.
- **Objetos do banco lidos ou reusados:** `ob_skip_step`, `ob_next_step`, `ob_li_in_window`, `ob_li_reserve_read`,
  `ob_eng_post_min_posted_at`, `ob_steps`, `ob_enrollments`, `ob_activities`, `li_outbox`, `li_senders`,
  `li_market_config`, `ob_campaigns`, `ob_eng_actions` e `ob_eng_post_candidates` (só leitura), `prompts`,
  `prompt_configs`.

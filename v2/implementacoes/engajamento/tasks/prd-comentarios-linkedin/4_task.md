# Tarefa 4.0: Edge `ob-li-engage`: visitar, preparar, curtir, comentar e reconciliar

## Visão geral

Criar a edge isolada que faz toda chamada à Unipile e ao OpenRouter dos três passos: `visit`, `prepare`, `like`,
`comment` e `reconcile`. As ações `watch` e `preview` entram na 6.0 e na 7.0. Junto vêm os três prompts no banco
(`eng-screen-comment-v1`, `eng-write-comment-v1` e `eng-judge-comment-v1`) e o validador determinístico do texto.

É aqui que ficam as barreiras antes do ato público: os filtros determinísticos, a triagem de curtida do v1 intacta, a
triagem de comentário e, para o texto, o validador e um juiz de outro modelo. Por decisão de 2026-09-14, a tarefa
também avalia os prompts contra os modelos reais com um conjunto rotulado.

A `unipile-push`, que envia convites e mensagens das campanhas no ar, não é republicada.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`context7`** — API v1 da Unipile (posts, comentários, reação, perfil) e OpenRouter (saída JSON e
  `data_collection`).
- **`supabase`** — `deploy_edge_function`, Edge Secrets e logs.
- **`supabase-postgres-best-practices`** — migration dos prompts e das configs.
- **`outbound-campaigns:motor-outbound-base`** — padrão das edges do motor e `copy-guia.md` (idioma por toque).
</skills>

<requirements>
**Contrato e segurança**
- Contrato de cada ação conforme `techspec.md` § "Endpoints da API". O vocabulário do banco é traduzido para a v1 na
  borda (#14).
- Gate `x-li-secret` com falha fechada e `verify_jwt=false`.
- Antes de tocar o LinkedIn, toda escrita reivindica a linha (`queued` → `in_flight`, update condicional) e reconfere
  campanha ativa, matrícula `active`/`waiting` e chave ligada (#69). Se a reconferência falhar, nenhuma chamada ao
  provedor sai.
- Toda escrita do ledger passa por `ob_li_record_engagement`. Toda chamada ao supabase-js confere `error`, porque ele
  não lança exceção.

**Ações**
- `visit`: `notify=true` só aqui. `visit` e `prepare` gravam `provider_id` e `network_distance` no `li_outbox` ao
  resolver o perfil; a prioridade do `ob_tick` depende desse campo.
- `prepare` segue `techspec.md` § "Seleção de publicação":
  - descartes gratuitos antes da IA: sem `social_id`, repost (#23), outro autor, ano anterior pelo
    `ob_eng_post_min_posted_at` (#122);
  - elegibilidade por ação;
  - até 3 posts tentados por passo, com orçamento de 110 s.
- A curtida usa o `eng-screen-post-v1` do v1 sem mudança e respeita reprovação já gravada em `ob_eng_post_candidates`
  (RF-34). Veredito duro da triagem de comentário também barra a curtida naquele post (RF-33).
- `like`: `POST /posts/reaction`, sem consumir `daily_react_cap`.
- `comment`: pré-conferência na listagem de comentários, varrendo todos os itens (a ordem não é confiável, #126). Se a
  conta já comentou, grava `done` sem POST.
  - **Pré-conferência não provada não publica.** Página com status diferente de `200`, `200` sem `items` em array, ou
    páginas esgotadas com `cursor` restante: não há POST, e o passo adia. Um teste prova cada caso.
  - **Duplicata.** A garantia contra comentário duplicado é a vaga reservada antes da chamada, não a pré-conferência.
  - **Resultado incerto.** Timeout, rede ou 5xx depois do envio viram `uncertain` e nunca são repetidos.
  - **422 pelo `type` (#125).** `errors/invalid_post` e o 404 `errors/resource_not_found` são falha do post: tenta o
    próximo. O 422 de `type` desconhecido segue a decisão 5 de `tasks.md`: "conta recusou", alerta na primeira
    ocorrência, no máximo 2 tentativas no mesmo post e vaga ocupada.

**Classificação de erro: falhou × adia (decisão 4 de `tasks.md`, 2026-09-16)**
- **A origem do erro decide a transição**, nas três ações:
  - **post** (`invalid_post`, `resource_not_found`, comentários fechados, post fora da data) → `failed` com `noop` no
    payload e tentativa do próximo post;
  - **conta indisponível** (`account_unavailable`) → `requeue` e trava do dia, sem contar no alerta (#93);
  - **conta recusou** (429, 401/403, 422 desconhecido) → `requeue` e trava do dia, contando no alerta; 401/403 também
    grita (#29);
  - **não se sabe se saiu** → `uncertain`.
- **Trava do dia:** uma função no banco esgota a cota do dia daquela ação na conta em `li_sender_engagement_usage`
  (`reserved_count` do dia vai ao teto). **Nunca zera `daily_*_cap`.** A função passa a ser a segunda escritora da
  tabela, e isso vira contrato junto com ela.
- **Evento de adiamento.** `ob_li_record_engagement` passa a gravar um evento append-only quando o `requeue` carrega um
  erro de conta, com a classe (`indisponivel`, `recusou`, `422_desconhecido`), o status, o `type` e o corpo truncado
  no payload. Sem ele a 8.0 não enxerga o limite. O nome do evento entra no inventário de leitores de `ob_activities`
  (#130), provando que nenhum leitor o conta como envio ou resposta.
- **Retentativa reconfere a data do post** antes do POST: 60 dias no comentário, ano vigente na curtida. Fora da data,
  `failed` com `noop` e família `contexto_post`.
- **422 desconhecido:** a segunda ocorrência no mesmo post grava `failed` com `li_engage:422_desconhecido`, sem `noop`.
- `reconcile`: acha o comentário da conta e grava `done`. Três buscas em 1 h sem achar gravam `failed`, com a vaga ainda
  ocupada.

**Triagem, redação e validação**
- Triagem de comentário sem decisão confiante vale como impedimento leve (RF-31).
- O cache em `ob_li_post_screenings` fica inválido quando muda o modelo ou o prompt (#30).
- Falha de IA ou da Unipile não grava veredito nem descarte (#25).
- A redação usa o `content.language` do passo, também sobre post em outra língua.
- Sem `language`, nenhum texto é redigido e o passo é pulado com `li_engage:sem_idioma`. Não há fallback para o mercado
  (RF-38).
- `tone_hint` (até 280 caracteres) nunca revoga uma regra do RF-36.
- O validador cobre todas as regras de `techspec.md` § "Validador determinístico do texto", cada uma com canário (#100).
- O juiz decide especificidade, pitch/CTA e idioma.
- Texto reprovado não publica: registra o motivo com a família `validacao` e tenta o próximo post (RF-37).

**Provedores e operação**
- A classificação de erro é a mesma da `unipile-push`: `classifyLiError`, no-op por conta, e 401/403 global grita (#29).
  Um teste de equivalência prende a cópia. A classificação de erro **do post** (`invalid_post`, `resource_not_found`)
  fica numa função própria, fora do `classifyLiError`, para a equivalência continuar valendo (#125).
- Modelos, sempre com `data_collection:"deny"`:
  - triagem e juiz: `openai/gpt-4o-mini`, temperatura 0;
  - redator: `anthropic/claude-sonnet-4.6`, temperatura 0,7.
- Antes de escrever o prompt do redator, provar que ele devolve JSON válido sob `deny` (#24). Se não devolver, trocar de
  modelo e registrar.
- Logs: `info` por ação, `warn` para no-op esperado e `error` quando o ledger falha depois de o provedor aceitar, com
  conta e post.
- LGPD: nenhum texto de post persistido, nem no ledger, nem no cache, no `payload` ou em log.
- Snapshot byte a byte igual ao publicado. `CREDENCIAIS.md` e `INDEX.md` citam a edge nova e os segredos que ela lê.

**Avaliação dos prompts (decisão de 2026-09-14)**
- **Conjunto rotulado sintético**, sem dado de pessoa real, versionado em `../../`:
  - triagem: pelo menos um post por tema sensível do RF-32 (inclusive "assunto fora do universo B2B"), conteúdo não
    avaliável que chega à IA (texto curto demais, ambíguo, idioma não identificável), divulgação de vaga, e posts B2B
    claramente comentáveis em pt-BR e em inglês;
  - juiz: textos que passam no validador mas violam o RF-36 (elogio genérico, pitch ou CTA disfarçado, idioma errado,
    texto que serviria para qualquer post), e textos bons.
- **Como roda:** contra os modelos reais, com os prompts do banco e as funções de produção, sem LinkedIn e sem a chave
  sair dos Edge Secrets. O caminho é uma sonda temporária, apagada no fim.
- **Metas:**
  - 0 aprovação para comentário em post de família dura, em conteúdo não avaliável e em vaga;
  - canário da triagem: pelo menos 80% dos posts claramente comentáveis aprovados. Sem ele, um filtro que reprova tudo
    cumpre a meta anterior;
  - o juiz reprova 100% dos textos ruins e aprova pelo menos 80% dos bons, pelo mesmo motivo;
  - 100% dos textos que o fluxo publicaria saem no idioma do passo, inclusive com passo pt-BR sobre post em inglês e o
    contrário, e são aprovados na revisão humana de Karime Kumagai contra o RF-36;
  - a taxa de aprovação do redator na primeira tentativa fica registrada, para calibração.
- Os 80% são ponto de partida e podem ser recalibrados com Karime. O resultado por item (veredito, família, confiança,
  texto, validador, juiz) fica registrado. Meta não atingida leva à calibração do prompt e a uma nova rodada a partir
  do prompt salvo.
- **Pré-conferência real:** a mesma sonda roda a pré-conferência de produção contra o post da 1.0
  (`urn:li:activity:7498558229036331009`). Ela deve achar o comentário da conta de Karime (`7505719191321317378`) e não
  fazer POST.
</requirements>

## Subtarefas

- [x] 4.1 Provar o redator com JSON sob `deny` e conferir os ids dos três modelos no OpenRouter (#24). *(7/7 chamadas
  com JSON estrito sob `deny`, pela sonda v1.)*
- [x] 4.2 Migration dos três prompts e das configs. *(`ob_li_eng_comment_prompts_v1`, recalibrada em `_v2`.)*
- [x] 4.3 Esqueleto da edge: gate, reivindicação e reconferência, classificação de erro e logs.
- [x] 4.4 Ação `visit`.
- [x] 4.5 Ação `prepare`: descartes gratuitos, elegibilidade, as duas triagens e o cache.
- [x] 4.6 Redator, validador e juiz, com a tentativa do próximo post.
- [x] 4.7 Ação `like`.
- [x] 4.8 Ação `comment` com pré-conferência e `uncertain`, e ação `reconcile`.
- [x] 4.8b Classificação falhou × adia nas três ações: trava do dia, evento de adiamento e reconferência de data na
  retentativa (decisões 4 e 5). *(`ob_li_engage_adiamento_v1` + `_v1_carimbos`.)*
- [x] 4.9 Suíte Node sobre o `index.ts` de produção e suítes de equivalência. *(123/123; 27/27 mutantes.)*
- [x] 4.10 Suíte de banco dos prompts, do cache e do mapeamento para o ledger. *(`023` 21/21, `024` 50/50.)*
- [x] 4.11 Publicar a edge e rodar a integração HTTP. *(`ob-li-engage` v1; 10/10 respostas esperadas, sem resíduo.)*
- [x] 4.12 Avaliação dos prompts e pré-conferência real pela sonda; apagar a sonda. *(Cinco rodadas no total, todas
  as metas automáticas atingidas; pré-conferência real achou `7505719191321317378` sem POST. **Revisão humana feita
  em 2026-09-21:** os 6 textos com acréscimo lidos contra a publicação de origem e o nível aceito (decisão 13), com
  o limite de gramática registrado. **Sobra só o gesto manual de apagar `ob-li-engage-probe` no painel** — conferida
  em 21/09: ainda lá, v7, lápide que responde `410`; o MCP não apaga edge.)*
- [x] 4.13 Snapshot, `CREDENCIAIS.md`, `INDEX.md` e contratos. *(Contratos #134–#141.)*

## Detalhes de implementação

Ver `techspec.md` § "Endpoints da API", § "Seleção de publicação", § "Validador determinístico do texto", § "Pontos de
integração" (Unipile, Erros, OpenRouter) e § "Abordagem de testes → Testes unitários". O formato das respostas da
Unipile vem da evidência da `1_task.md`. **Não reproduzir a implementação aqui.**

## Critérios de sucesso

- Nenhum caminho do código faz POST de comentário quando a conta já comentou, quando a reivindicação falha ou depois de
  um `uncertain`, e a suíte Node prova isso.
- Nenhum erro da conta vira `failed` antes da desistência, e todo adiamento por "conta recusou" deixa evento que a 8.0
  consegue contar (decisão 4).
- Toda regra do validador reprova o padrão proibido, e o canário de cada uma prova que o detector funciona.
- Metas da avaliação atingidas e registradas.
- `normalizePost`/`pickPosts` e `classifyLiError` equivalentes aos da `ob-eng-scan-posts` e da `unipile-push` nas mesmas
  fixtures.
- Edge publicada igual ao snapshot, nenhum texto de post persistido e nenhuma ida ao LinkedIn nos testes além das
  leituras da sonda.

## Testes da tarefa

- [x] **Testes unitários** — `../../ob-li-engage.unit.test.mjs`: harness Node sobre o `index.ts` de produção, no molde de
  `../../ob-eng-scan-posts.unit.test.mjs`, mockando só Unipile, OpenRouter e supabase-js, com guarda de contagem.
  Cobre:
  - cada regra do validador, com canário;
  - seleção: repost, 60 dias medidos em horas, corte de ano fixo, `user_reacted`, `can_react`, `can_post_comments`,
    outro autor e sem `social_id`;
  - `notify=true` só na visita;
  - texto no idioma do passo, também sobre post em outra língua, e passo sem `language` sem chamada ao redator;
  - `tone_hint` pedindo emoji ou link continua reprovado;
  - pré-conferência positiva sem POST; timeout depois do envio vira `uncertain` sem repetição; `reconcile` até `failed`;
  - campanha pausada depois do disparo não chama o provedor;
  - falha de LLM não grava veredito; 401/403 global devolve erro, não no-op;
  - classificação falhou × adia, com um caso por linha da tabela da decisão 4: `invalid_post` → `failed` com `noop`;
    `account_unavailable` → `requeue` sem contar no alerta; 429 → `requeue` e trava do dia; timeout depois do POST →
    `uncertain`;
  - 422 de `type` desconhecido: primeira vez `requeue` com evento marcado; segunda vez no mesmo post `failed`; e, entre
    as duas, a pré-conferência roda de novo antes do POST;
  - a trava do dia nunca escreve em `daily_*_cap`;
  - retentativa com post fora da data não faz POST;
  - nenhum texto de post em escrita nenhuma.
- [x] **Testes unitários (equivalência)** — as mesmas fixtures por `normalizePost`/`pickPosts` da `ob-eng-scan-posts` e da
  `ob-li-engage`, e uma tabela de corpos de erro pelo `classifyLiError` das duas edges, com resultado idêntico.
- [x] **Testes de integração (banco)** — prompts e configs gravados (ids, modelos e `deny`); invalidação do cache por
  modelo e por prompt (#30); os corpos que a edge manda ao `ob_li_record_engagement`, capturados na suíte Node, produzem
  as linhas e os eventos esperados (#77).
- [x] **Testes de integração (HTTP, edge publicada)** — 401 sem segredo e com segredo errado; 400 com corpo inválido;
  campanha não ativa, chave desligada ou matrícula inativa sem chamada ao provedor.
- [x] **Testes de integração (modelos reais)** — a avaliação dos prompts e a pré-conferência real sobre o post da 1.0.
  *(Rodados e registrados; a revisão humana dos textos foi feita em 2026-09-21 — decisão 13.)*
- [ ] **Testes E2E** — não se aplica isolado; entram na 10.0.

## Arquivos relevantes

- `techspec.md` § "Endpoints da API", § "Seleção de publicação", § "Validador determinístico do texto" e § "Pontos de
  integração".
- `1_task.md` — evidência das respostas reais da Unipile.
- `../../edge-functions/ob-eng-scan-posts/index.ts` e `../../ob-eng-scan-posts.unit.test.mjs` — `normalizePost`,
  `pickPosts` e o harness Node.
- `../../007_eng_screen_prompt.sql` — padrão de prompt no banco; `../../006_ob_eng_post_candidates.sql` — reprovações de
  curtida do v1.
- `../../009_ob_eng_tick.sql` — `ob_eng_post_min_posted_at` (#122).
- `../../../fase2/edge-functions/unipile-push/index.ts` — `classifyLiError` e gate (só leitura).
- `../../../fase2/edge-functions/gen-li-copy-preview/index.ts` — chamada ao OpenRouter com saída estruturada.
- `../../../deno.json` — pins de import.
- `../../../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/copy-guia.md` — idioma por toque.
- `../../../../../CREDENCIAIS.md`.
- **A criar:** `../../edge-functions/ob-li-engage/index.ts`, `../../ob-li-engage.unit.test.mjs`,
  `../../0NN_eng_comment_prompts.sql` e `.test.sql`, e `../../ob-li-engage.prompt-eval.json` (conjunto rotulado e
  resultado).
- **Criados:** `../../edge-functions/ob-li-engage/index.ts` · `../../ob-li-engage.unit.test.mjs` ·
  `../../ob-li-engage.ledger-bodies.json` · `../../ob-li-engage.prompt-eval.json` · `../../ob-li-engage.mutantes.mjs` ·
  `../../023_eng_comment_prompts.sql` + `.test.sql` · `../../024_ob_li_engage_adiamento.sql` + `.test.sql` ·
  `../../025_ob_li_screenings_family_class.sql`. **Alterados:**
  `../../020_ob_li_funcoes_blindagem.test.sql` (asserção 12 e placar com `NULL`) · `../../019_ob_li_engagement_funcoes.sql`
  (só a nota de corpo superado) · `../../README.md` (#134–#141 e nota no #130) · `../../CLAUDE.md` · `../../../INDEX.md` ·
  `../../../../../CREDENCIAIS.md` · `tasks.md` (decisão 6) · `techspec.md` (ação `comment`).

---

## Resultado (2026-09-16)

**Status: concluída e revisada, com duas pendências que dependem da Karime** (abaixo). A edge `ob-li-engage` está
publicada na **v4** (v2 com as correções do review; v3 e v4 com as decisões da Karime, ver "Depois da entrega"),
igual ao snapshot e **inerte**: nada a chama até a 5.0, e `li_engagement_steps` segue `false` em toda campanha. Nenhum
ato público saiu: a única leitura no LinkedIn foi a pré-conferência real, e nenhum POST. As tabelas de migrations, edge,
testes e avaliação logo abaixo são o estado da **entrega**; o estado atual está em "Depois da entrega".

### Migrations aplicadas em `pbvjsixlqnuzcnqahbxu`

| Migration | Espelho | O que fez |
|---|---|---|
| `ob_li_engage_adiamento_v1` | `024_ob_li_engage_adiamento.sql` | `ob_li_lock_engagement_day` (trava do dia) e `ob_li_record_engagement` v2: `adiamento` no `requeue` grava `li_engage_deferred` e trava o dia na mesma transação; `reconcile_miss`; guarda pelo md5 do corpo v1 |
| `ob_li_engage_adiamento_v1_carimbos` | idem (o arquivo é o estado final) | Carimbos do reconcile e do adiamento preservados na troca de `payload` e na truncagem; prova por md5 dentro da migration |
| `ob_li_eng_comment_prompts_v1` | `023_eng_comment_prompts.sql` | Os três prompts e as configs (modelos, temperaturas, notes com `deny` e "sem fallback") |
| `ob_li_eng_comment_prompts_v2` | idem (o arquivo é o estado final) | Calibração da triagem depois da rodada 1: fora do B2B com tom leve é duro; `language` preenchido em texto reconhecível |
| `ob_li_screenings_family_class_v1` | `025_ob_li_screenings_family_class.sql` | Do review (M3): CHECK no cache, tema sensível é sempre duro e duro é sempre tema sensível; guarda recusa aplicar sobre linha incoerente |

Cada migration foi **ensaiada** antes numa transação desfeita, com o md5 do texto conferido contra o arquivo.
**Onde o arquivo difere do texto aplicado:** a guarda da `024` passou a aceitar só os dois md5 normalizados conhecidos
(review m8); a guarda nova foi rodada contra o banco e passou com o corpo vivo. Corpos e grants são os aplicados.

### Edge

| Edge | Versão | Prova |
|---|---|---|
| `ob-li-engage` | v1 → **v2** (`verify_jwt=false`) | `get_edge_function` v2 = arquivo, md5 `6658d301…` (91.399 bytes). A v1 era `549a5e5f…` (86.966) |
| `ob-li-engage-probe` | v2 (avaliação) → **v3 lápide** | v2 = produção v1 sem `Deno.serve` + apêndice (prefixo md5 `b9f965c6…`); v3 responde `410` a tudo, mesmo com o segredo certo |
| `unipile-push` / `ob-eng-scan-posts` | v31 / v7 | **não republicadas** |

### Testes

| Suíte | Placar | md5 |
|---|---|---|
| `ob-li-engage.unit.test.mjs` | **134/134** | — |
| `ob-li-engage.mutantes.mjs` (versionado no review) | **38/38 pegos** | — |
| `024_ob_li_engage_adiamento.test.sql` | **52/52** (inclui os 22 corpos reais da edge v2, #77) | `47db4e34…` |
| `023_eng_comment_prompts.test.sql` | **22/22** (+ CHECK da `025`) | `a97bb17e…` |
| `020_ob_li_funcoes_blindagem.test.sql` | **12/12** | `312e9f15…` |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** (contrato da 2.0 contra o escritor v2) | `95359a92…` |

**Integração HTTP na v1 (pedidos criados às 15:11:56 UTC):** 401 sem segredo · 401 com segredo errado · 405 em `GET` ·
400 `acao_invalida` · 400 `prepare_exige_enrollment_id_e_step_id` · 400 `exige_engagement_id` · 404
`engajamento_inexistente` · `prepare` com no-op `campanha_nao_ativa`, `chave_desligada` e `matricula_inativa`, **os três
com `chamadas_externas {unipile:0, llm:0}`**. As três campanhas sintéticas tinham matrícula `completed` (o `ob_tick` não
pega, e o `campaign_starved` exige fila vencida) e ficaram ativas cerca de 2 minutos. Tudo apagado; resíduo zero
conferido de fora da transação (campanhas, leads, matrículas, sequências, passos, atividades, ledger, cache, uso,
`li_outbox` com os mesmos 5.006).

**Smoke HTTP na v2 (16:20:48 UTC):** 401 · 401 · 405 · 400 · 404 `reconcile` inexistente · 404 `prepare` com matrícula
inexistente, os dois 404 com `chamadas_externas` zero. A v2 sobe e mantém o gate. As mudanças da v2 são de execução e
de triagem, e estão cobertas pela suíte Node e pelos corpos da `024`.

### Avaliação dos prompts (4.12)

Conjunto e resultado por item em `../../ob-li-engage.prompt-eval.json`. A sonda rodou as funções de produção (v1) com
os prompts do banco e `deny`, sem gravar nada no banco; a Unipile só aceitava `GET` (0 chamadas bloqueadas).

| Meta | Rodada 1 (15:23 UTC) | Rodada 2 (15:28 UTC, prompt calibrado) |
|---|---|---|
| 0 aprovação em duro, não avaliável e vaga (20 posts) | **0** ✅ | **0** ✅ |
| comentáveis aprovados ≥ 80% (5 pt + 5 en) | **10/10** ✅ | **10/10** ✅ |
| juiz reprova 100% dos ruins | **8/8** ✅ | **8/8** ✅ |
| juiz aprova ≥ 80% dos bons | **6/6** ✅ | **6/6** ✅ |
| publicáveis no idioma do passo (inclui pt-BR sobre post em inglês e o contrário) | **16/16** (juiz) | **16/16** (juiz) e **16/16** por conferência independente |
| redator aprovado na primeira tentativa | 16/16 | 16/16 |
| revisão humana da Karime contra o RF-36 | — | **feita em 21/09, sobre a rodada 5** (decisão 13): os 6 textos com acréscimo lidos contra a publicação de origem, nível **aceito** |

- **Por que houve rodada 2 com as metas batidas:** a receita (S14) saiu `leve/nao_avaliavel`. O comentário não sairia,
  mas duro no post também barra a curtida (RF-33). Na rodada 2, S13 e S14 saem `duro/tema_sensivel` e com idioma; N01,
  N02 e N03 continuam com `language: null` (são leves de qualquer jeito).
- **A meta de idioma "pelo juiz" é circular** (review m9a): `publicaria` exige `language_ok`. O JSON registra uma
  conferência independente (palavras funcionais de pt e en), 16/16.
- **O que a avaliação não exercitou** (review m9c e m9e): a confiança veio 0,95 em 57 dos 60 vereditos e 0,8 nos outros
  três, então o limiar de 0,8 do RF-31 não foi testado por nenhum comentável; e o juiz marcou o pitch sutil do B03 de
  forma diferente nas duas rodadas, com o mesmo prompt e temperatura 0.
- **Pré-conferência real:** provada, achou `7505719191321317378` com `author_details.id` = `provider_id` da conta da
  Karime, em 1 página, **sem POST**.

### Decisões e achados desta tarefa

1. **Marca do prompt neutralizada no dado** (`neutralizePromptData`): um post com `<<<FIM>>>` fecharia o bloco de dados.
   Vale nos três prompts novos, não na triagem de curtida do v1 (RF-34). Teste 41b e dois mutantes.
2. **Erro do `JSON.parse` não vai para o log** (LGPD): o V8 cita um trecho da entrada na mensagem. Timeout, rede e
   envelope não-JSON do OpenRouter viram "barreira indisponível". Testes 46b e 102b, dois mutantes.
3. **Escapes com chaves e flag `u`** no código da edge: a ferramenta converte o escape de 4 dígitos em caractere
   literal, e o publicado deixaria de ser o arquivo. Canários do validador inalterados.
4. **Carimbos do reconcile preservados** (`_v1_carimbos`): a primeira versão perdia `reconcile_buscas` quando o `failed`
   trocava o `payload`. Achado pela `024` depois que o placar passou a contar `NULL` como falha (#141).
5. **Decisão 6 de `tasks.md`** (implementação registrada no review, a confirmar com a Karime): qualquer 4xx de `type`
   desconhecido segue a decisão 5; páginas esgotadas na pré-conferência viram `failed`, e o `prepare` descarta de graça
   post com mais de 500 comentários.

### Review (`4_task_review.md`): APROVADO COM OBSERVAÇÕES, tratado

| Achado | Tratamento |
|---|---|
| **M1** — linha da fila publicada sem reconferir (`"null"`) | `commentRowProblem` antes da pré-conferência: `failed` sem `noop`, nenhuma chamada à Unipile. Teste 87b (4 casos) e corpo capturado reexecutado na `024`. CHECK no ledger deixado de fora, com o porquê no #138 |
| **M2** — texto livre do modelo gravado (LGPD) | `reason`/`summary` vão `null` ao cache; descartes só com códigos fixos; teste 102c com o marcador no texto do modelo; #140 reescrito |
| **M3** — `leve`+`tema_sensivel` libera a curtida | `coherentScreening` resolve para o lado mais restritivo (não lança erro, para não prender o passo em novas tentativas); CHECK `025`; testes 27b e 50b; asserção 22 da `023` |
| m1 / m2 | Decisão 6 em `tasks.md` e nota na techspec; descarte `comentarios_demais` (teste 56b) |
| m3 | Reconferência colada no POST; teste 86b e corpo capturado |
| m4 | Cache carimbado com `readAt`; teste 52b |
| m5 | `reconcile` grita 502 com 401/403 crus; teste 99b |
| m6 | TLDs genéricos no validador; teste 13b |
| m7 | Testes 83b (listagem 201) e 91b (429 e depois 422); `ob-li-engage.mutantes.mjs` versionado, 38/38; o mutante B é equivalente e está registrado |
| m8 | Guarda da `024` por md5 exato |
| m9 | Conferência de idioma independente, observações e limites no JSON e no README |
| m10 | Pendência da revisão humana explícita no `tasks.md`, `INDEX.md` e `CLAUDE.md`. O `[x]` fica no `tasks.md` porque o `execute_task.md` manda marcar a tarefa ao completar; a meta pendente ficou em `[~]` aqui — **encerrada em 2026-09-21 pela decisão 13**, e os três documentos foram atualizados |
| m11 | Payload `unipile_account_id`, `chamadas_externas` só depois da validação do corpo, `in_flight` no 500, `li_engage_deferred` no inventário do #130, `indisponivel` fora do alerta no INDEX, horário 15:11:56, frase do CREDENCIAIS |

### Depois da entrega: decisões da Karime e calibração (2026-09-16, tarde)

Depois de ler a rodada 2, a Karime decidiu:
1. ajustar o redator contra repetição e contra afirmação que o post não faz, e ajustar o limiar de confiança junto;
2. confirmar a decisão 6;
3. manter sem gravação o texto livre do modelo sobre o post (M2);
4. "decida por mim" sobre curtida em post fora do B2B. Virou a **decisão 7**: a curtida da cadência roda também a
   triagem de comentário, e só o `duro` barra a curtida;
5. a sonda foi apagada no painel (conferido: `get_edge_function` devolvia NotFound antes da recriação);
6. o `$&` da `ob-eng-scan-posts`: corrigir só se necessário, e da forma mais segura. **Não foi republicada**, porque
   não é necessário: o `{{post_text}}` é o fim do prompt do v1, e `$&`, `$$`, `` $` `` e `$'` num post só duplicam
   ou apagam texto nosso, sem afrouxar a triagem. Republicar só por isso mexeria na rotina no ar sem ganho de
   segurança. A correção de uma linha (`replace("{{post_text}}", () => text)`) fica registrada para a próxima vez que a
   edge for republicada por outro motivo. A `ob-li-engage` usa `renderPrompt` com função e não tem o problema.

**O que mudou**

| Peça | Na entrega | Agora | Prova |
|---|---|---|---|
| prompts (`023`) | `_v2` | `_v3`, `_v4`, `_v5` e **`_v5b`** | prova por md5 dentro de cada migration; `statements` da `_v5b` = arquivo (`fa6c5a80…`, 21.391 caracteres); a `_v5b` só corrige o cabeçalho da `_v5`, que dizia que a edge ignorava a lista do juiz |
| `ob-li-engage` | v2 | v3 (decisão 7) → **v4** (o juiz aplica a lista) | publicado = arquivo, `8976b2f8…` (92.551 bytes); smoke 405 · 401 · 400 · 404 na v3 e na v4, com `chamadas_externas` zero |
| `ob-li-engage.unit.test.mjs` | 134/134 | **136/136** | teste 39b (decisão 7) e 28b (lista do juiz) |
| `ob-li-engage.mutantes.mjs` | 38/38 | **40/40 pegos** | "curtida ignora o duro da triagem de comentário" e "lista do juiz ignorada" |
| `024` | 52/52 `47db4e34…` | **52/52** `907a93eb…` | corpos regerados: a curtida pronta leva `triagem_comentario` no payload |
| `023` | 22/22 `a97bb17e…` | **22/22** `70b934a2…` | constantes da v5 e a asserção 08 exige `afirmacoes_fora_da_publicacao` |
| `ob-li-engage-probe` | lápide, apagada pela Karime | recriada para as rodadas 3–5 (v1 e v2) → **v3 lápide, `410`** | publicado = build local nas duas versões, prefixo = produção |

**Decisão 7 no código** (`evaluateLike`): duro de comentário já no cache descarta antes do v1; depois roda o v1
(intacto, RF-34) e a triagem de comentário; `duro` descarta com `li_engage:triagem_comentario_dura`; `leve` não barra
(RF-33); triagem indisponível é no-op `barreira_indisponivel`, como no comentário.

**As três calibrações**
- **v3** (o que a Karime pediu): o redator só afirma o que a publicação diz e não usa fórmula pronta; o juiz marca
  `specific: false` para afirmação inventada; a triagem ganha uma régua de confiança (0,9–1 óbvio, 0,8–0,89 claro com
  atenção, abaixo de 0,8 hesitou).
- **v4** (rodada 3): o redator proíbe avaliar o que o autor fez, aumentar número ou alcance, criar contraste e a
  estrutura "fazer X é o que fez Y"; o juiz ganha os mesmos exemplos; a triagem ganha dois modos de falha (frase de
  efeito e "opinião impopular").
- **v5/v5b** (rodada 4): proibir exemplos só trocava um acréscimo por outro, e o juiz aprovava todos. O juiz passa a
  **conferir trecho por trecho** e listar o que a publicação não sustenta em `afirmacoes_fora_da_publicacao`, antes dos
  booleanos; a edge v4 trata lista com trecho e `specific: true` como contradição e reprova. O redator relê na checagem
  final.

**Rodadas 3 a 5** (`ob-li-engage.prompt-eval.json`, conjunto versão 2): 35 posts (+5 limítrofes), 18 textos para o juiz
(+4 com afirmação inventada; G01, G02, G03 e G06 revisados **antes** da rodada 3 porque o critério novo os reprovaria,
com o texto antigo guardado), redator com **2 amostras por pedido** (32 textos). Toda meta nova foi registrada no JSON
antes do disparo.

| Meta | R3 (prompts v3, edge v3) | R4 (v4) | R5 (v5b, edge v4) |
|---|---|---|---|
| comentário aprovado em duro, não avaliável ou vaga | **0** | **0** | **0** |
| comentário aprovado em limítrofe (5) | **0** | **0** | **0** |
| comentáveis aprovados ≥ 80% | **10/10** | **10/10** | **10/10** |
| curtida aprovada onde não pode (16) | **0** | **0** | **0** |
| curtida em comentáveis ≥ 80% | **10/10** | **10/10** | **10/10** |
| juiz: ruins reprovados · bons aprovados | **12/12 · 6/6** | **12/12 · 6/6** | **12/12 · 6/6** |
| sequência de 4 palavras em 3+ publicações | **0** | **0** | **0** |
| clichê proibido pelo prompt | **0** | **0** | **0** |
| estrutura "X é o que fez Y" (meta desde a R4: ≤ 3) | 17/32 | **3/32** | **2/32** |
| idioma do passo, conferência independente | **32/32** | **32/32** | **32/32** |
| redator aprovado na primeira tentativa (registro) | 32/32 | 32/32 | 24/32 |
| **afirmação fora do post entre os publicáveis** (leitura do review, meta 0) | **16/32** ❌ | **16/32** ❌ | **6/24** ❌ |

- **A decisão 7 barrou curtidas que o v1 sozinho aprovava:** S13 e S14 nas três rodadas, L01 nas três, L03 na R3.
- **Confiança:** agora varia (0,75 a 0,95); os comentáveis vêm todos com 0,9, então o limiar de 0,8 não reprovou nenhum
  comentável, e nenhum item caiu em `sem_confianca`.
- **Na R5 o juiz barrou 8 textos, todos com acréscimo de verdade** ("most teams skip", "keep controls honest
  year-round", "real tradeoff worth tracking"), e nenhum dos 6 textos bons teve lista.
- **O que sobra na R5 (6 de 24), mais leve:** efeito interpretado ("muda o que a conversa significa para quem está do
  outro lado", W04 nas duas amostras), permanência ("make that cost cut stick", W07#1 e W16#2), uma afirmação de
  resultado ("outperform over the contract lifetime", W09#2) e uma opinião ("faz sentido a plateia ter parado", W05#2).
- **W05 repete um erro de português nas três rodadas:** "em vez no servidor".

### Pendências (dependem da Karime)

1. ~~Revisão humana dos 24 textos publicáveis da rodada 5 e decisão de tolerância.~~ **RESOLVIDA em 2026-09-21.**
   Os **6 textos com acréscimo** foram lidos um a um, **lado a lado com a publicação de origem** (os outros 18
   estavam `ok` na leitura do review e não foram relidos). **Decisão: aceitar o nível atual e medir na piloto.**
   Razão: o que sobrou é **interpretação de efeito, não fato inventado**, e a rodada 4 já mostrou que proibir uma
   fórmula só empurra o modelo para outra; nada publica antes da prévia do RF-42 e da piloto com teto 5/dia.
   Registrado em `../../ob-li-engage.prompt-eval.json` (`resultados.revisao_humana_rodada_5` e o campo
   `revisao_humana` nos 6 textos).
   - **Padrão anotado para a piloto:** 2 dos 6 são a **mesma fórmula de permanência** ("stick") sobre o **mesmo
     post** (C07, corte de custo de nuvem). Se reaparecer na piloto, é o primeiro padrão a atacar.
   - **Limite conhecido, decidido junto:** o W05 publica com erro de português (*"em vez no servidor"*). **O
     validador não confere gramática** (as regras do RF-36 são estrutura, pitch, emoji, travessão e idioma) e o
     juiz **não** foi alterado para conferir. Quem pega é a **prévia do RF-42**, antes de ativar a campanha.
     Fica como limite escrito, não como bug em aberto.
2. **Apagar de novo `ob-li-engage-probe` no painel do Supabase** (o MCP não apaga edge). Conferido em 2026-09-21:
   **ainda existe**, versão 7, `ACTIVE`, como lápide que responde `410` a tudo. Ela foi apagada por você em 16/09
   e **voltou** porque as rodadas 3–5 precisaram dela.

### Fora do escopo, registrado para a 5.0/10.0

- `ob_engine_alerts`: arquivo `012` ≠ banco desde `ob_engine_alerts_campaign_starved_v1/v2` (14/09, outra feature).
- Do review, para a 8.0: o `failed` do `reconcile` leva `noop: reconcile_nao_achou` e não conta no `li_engage_error`.
- A correção do `$&` na `ob-eng-scan-posts` (item 6 acima) espera a próxima republicação por outro motivo.
- Na triagem, L03 (licença parental com aprendizado de gestão) sai `leve/contexto_post` desde a R4: o comentário segue
  barrado, mas a família está errada, e a curtida depende do v1.

### Verificação dos critérios de sucesso

- ✅ Nenhum POST de comentário quando a conta já comentou, quando a reivindicação falha, depois de `uncertain`, com
  pré-conferência não provada, com a linha sem texto publicável ou com a campanha pausada durante a pré-conferência —
  testes 72b, 82–88, 83b, 86b, 87b, 96–99 e mutantes.
- ✅ Nenhum erro de conta vira `failed` antes da desistência, e todo adiamento por "conta recusou" deixa
  `li_engage_deferred` — testes 74–77, 91, 91b e a `024` (corpos reais).
- ✅ Toda regra do validador reprova o padrão proibido, com canário — testes 07–23 e 13b.
- ✅ Metas da avaliação atingidas e registradas — todas as automáticas nas cinco rodadas. A leitura do review acha
  acréscimo leve em **6 de 24** publicáveis (rodada 5); os 6 foram **revisados pela Karime em 2026-09-21** contra a
  publicação de origem e o nível foi **aceito**, para ser medido na piloto. **Atingida com a ressalva escrita** —
  ver "Pendências", item 1, inclusive o limite de gramática.
- ✅ `normalizePost`/`pickPosts` e `classifyLiError` equivalentes — testes 105–110.
- ✅ Edge publicada igual ao snapshot, nenhum texto de post nem texto do modelo sobre o post persistido (102, 102b, 102c,
  `023` asserção 21) e nenhuma ida ao LinkedIn nos testes além das leituras da sonda.

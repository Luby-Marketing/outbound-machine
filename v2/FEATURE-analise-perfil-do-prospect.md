# Análise de Perfil do Prospect — como funciona

> Feature adicionada em **12/08/2026** ao motor de outbound da Luby (`ob_*`), canal **LinkedIn**.
> Deixa a copy de IA **ler o perfil real do prospect** antes de escrever, para calibrar o **tom** da
> abordagem e usar um **gancho verdadeiro** do que a pessoa anda publicando. É **opcional por
> campanha** e vem **desligada por padrão** — campanhas que não ligam continuam idênticas.

---

## 1. O problema que resolve

Antes, a copy de IA personalizava com dados rasos (nome, cargo, empresa) — as mensagens saíam
corretas, mas genéricas. Agora, quando a campanha liga a análise, a IA lê o **perfil + os posts
recentes** do prospect no LinkedIn e ajusta a abordagem:

- **técnica** (fala de engenharia/código/arquitetura) para quem é hands-on;
- **de negócio** (resultado da operação) para quem é comercial/gestão;
- **executiva** (estratégia e impacto) para C-level/diretoria.

E abre/fecha com um **gancho real** (ex.: "vi seu post sobre X"), em vez de um genérico.

---

## 2. O fluxo, em uma passada (on-demand, pós-aceite)

1. O prospect **aceita a conexão** (vira 1º grau — perfil e posts ficam visíveis).
2. Quando o motor (`ob_tick`) chega no **toque de mensagem por IA** marcado para análise, ele
   **dispara a coleta ANTES de gerar a copy**.
3. A edge **`ob-profile-insights`** monta um **dossiê** do prospect e o destila num **digest** compacto.
4. O digest fica **em cache** (30 dias) e é injetado na copy pelo token **`{profile_insights}`**.
5. A copy sai **calibrada** pelo tom e ancorada num gancho real.

Roda **sob demanda** (só para quem chega no toque, uma vez por pessoa) e **só depois do aceite**
(quando ler o perfil é comportamento normal, de baixo risco).

---

## 3. O que ele capta (as fontes do dossiê)

| Fonte | De onde vem | O que traz |
|---|---|---|
| **Perfil raso** | Unipile `GET /users/{id}` (já buscado no passo de *lookup*) | headline, localização, nº de seguidores, sinais (`is_open_to_work`, `is_hiring`, `is_creator`) |
| **Histórico** | **Apollo** (offline, se o lead foi enriquecido) | `employment_history` (cargos/empresas ao longo do tempo), headline, senioridade, departamento |
| **Atividade** | Unipile `GET /users/{id}/posts` (**os 3 posts mais recentes**) | texto do post, data, nº de reações, nº de comentários — **este é o sinal de "tom de voz"** |

> **Nota de escopo:** as seções profundas do LinkedIn (o "Sobre", experiência detalhada, skills) via
> `with_sections` **não estão disponíveis no nosso plano de API Unipile** — por isso o "histórico"
> vem do **Apollo**. Habilitar essas seções é uma melhoria futura (depende de upgrade da API).

---

## 4. O digest — o coração da feature

Um **passe de IA** (prompt interno **`li-profile-digest-v1`**, modelo `gpt-4o-mini`, temperatura
baixa) transforma o dossiê cru num **JSON compacto**. Campos que ele produz:

| Campo | O que é |
|---|---|
| `tone` | o registro recomendado: `technical` \| `business` \| `executive` \| `mixed` |
| `tone_reason` | 1 frase justificando o tom |
| `seniority_signal` | sinal de senioridade (ex.: "director", "hands-on IC") |
| `themes` | 2 a 4 temas de interesse da pessoa |
| `recent_activity_summary` | 1–2 frases do que ela postou recentemente |
| `hooks` | 1 a 3 **ganchos factuais e específicos** para a mensagem usar |
| `summary` | resumo de quem é / como pensa |
| `evidence` | de onde veio cada afirmação (ex.: `"post 2026-03-25"`, `"employment_history[0]"`) |

**Regra dura:** o destilador usa **só o que está no dossiê** — não inventa fato, número, empresa
nem tema. Sem posts úteis, ele se apoia no que existe (headline/histórico) e usa tom `mixed`.

**Exemplo (ilustrativo):** um CTO cujos posts recentes falam de *agentes de código e refatoração*
→ o digest sai com `tone: "technical"`, `themes: ["IA","refatoração de código","arquitetura"]`,
`hooks: ["desafios de agentes de código em refatoração (post recente)"]` → a copy então abre/ancora
nesse tema e fala num registro técnico. Um perfil executivo de fintech vira `tone: "executive"` e a
copy fala em impacto/governança.

---

## 5. Onde os dados ficam (tabelas e funções)

- **`ob_profile_insights`** — cache durável do digest. Chave = **`provider_id`** (o id estável do
  LinkedIn). Colunas principais: `public_identifier`, `person_id`, `lead_id`, `raw_profile` (perfil
  raso usado), `raw_posts` (os posts coletados), `digest` (o JSON acima), `source`, `fetched_at`,
  **`expires_at` (30 dias)**. Acesso restrito (RLS `service_role`).
- **Token bucket de leitura** em `li_senders`: colunas `read_tokens`, `read_tokens_max`,
  `read_refill_per_hour`, `read_tokens_refilled_at` + a função **`ob_li_reserve_read(account)`**.
  É um limitador de **leituras** separado do de **envio** — assim a coleta de perfis não "rouba"
  o ritmo de convites/mensagens.
- **`ob_campaign_registry.profile_analysis`** (boolean) — registro de governança (marca que a
  campanha usa a análise).
- **Espelho:** o digest também é gravado em `li_outbox.prompt_inputs.insights` — é daí que a copy
  lê, sem consulta extra.

---

## 6. As peças de código (edges e o motor)

- **`ob-profile-insights`** (edge nova, **read-only**, protegida por header `x-li-secret`) — o
  **coletor + destilador**. Entrada `{outbox_id, step_no}`. Monta o dossiê, chama o destilador,
  grava o cache e o espelho. Tem um modo `debug` que retorna o dossiê cru sem gravar nada.
- **`gen-li-copy` (v28)** — o gerador da copy de LinkedIn. Passou a resolver o token
  **`{profile_insights}`** (injeta o digest no prompt). Se o prompt **não** cita o token, é **no-op**
  — por isso campanhas antigas não mudam.
- **`unipile-push`** — faz o `lookup` (perfil raso) e a chamada de **posts**. **v23**: mensagem
  para quem **não é conexão** (2º grau) agora **falha rápido** (classificada como permanente), em
  vez de re-tentar 6× à toa.
- **`ob_tick` (hook)** — no toque de IA com `content.profile_analysis = true`, **se ainda não há
  digest no cache**, o motor dispara a `ob-profile-insights` e adia 3 minutos; no ciclo seguinte,
  com o digest pronto, gera a copy já calibrada.

---

## 7. Como ligar numa campanha

1. No **toque de LinkedIn por IA**, marcar `"profile_analysis": true` dentro do `content` do passo
   (ex.: `{"days":0,"prompt_id":"...","language":"pt-BR","profile_analysis":true}`).
2. No **prompt da copy**, citar o token **`{profile_insights}`** — a IA recebe o digest em JSON e o
   usa para calibrar o tom e escolher o gancho.

> Na ferramenta de criação de campanha (skill `criar-campanha-outbound`), isso é a **Fase 4,
> passo 3c**: a skill oferece a análise, costura o `{profile_insights}` no prompt e grava a flag.

---

## 8. Garantias e características

- **Opcional, desligada por padrão** — sem a flag, nada muda (a campanha Talent Pool segue idêntica).
- **Pós-aceite** — só roda com o prospect já em 1º grau (perfil/posts visíveis; comportamento normal).
- **On-demand + cache** — calcula **1× por pessoa** e reusa por 30 dias.
- **Ritmo próprio** — o token bucket de leitura garante que a coleta não atrapalhe os envios.
- **Read-only** — a feature **não envia nada**; apenas lê o perfil/posts.
- **Custo ≈ US$ 0** — o Apollo é offline (grátis) e os posts do Unipile estão inclusos (sem scraper
  externo/Apify).

---

## 9. Limitações e melhorias futuras

- **Seções profundas** (Sobre/experiência/skills via Unipile `with_sections`) não estão no nosso
  plano de API → o histórico vem do Apollo (só para leads enriquecidos). Habilitar = futuro.
- **Canal e-mail** — o token `{profile_insights}` e o cache já ficam prontos; injetar no
  `gen-email-copy` é task futura.
- **Post off-topic** — se o post recente não tem relação com a oferta, o tratamento vive no **prompt
  da campanha** (ignora o post e ancora no cargo/empresa), não no motor. Depende de o prompt estar
  bem escrito.

---

## 10. Recência dos posts — `ob-profile-insights` v2/v3 (24/08/2026)

Medido ao preparar a campanha **Partner Network US - Ago/26** (3 perfis reais + 1 controle):

| Sintoma | Causa | Onde foi consertado |
|---|---|---|
| Copy dizia *"your recent post about X"* sobre post de **2021/2022** | o `/posts` do Unipile não tem piso de data; o destilador rotulava qualquer post como *recent activity* | **v2** — filtro na origem: só posts do **ano vigente** (override: `body.posts_since`) |
| Sem post, a copy **inventava** um fecho (*"I noticed your insights on Operations Management"*) | sem posts, o destilador fabricava `hooks`/`themes`/`recent_activity_summary` a partir de headline, cidade e **follower_count** (*"414 followers indicating influence"*) — a regra "se vier vazio, omita" nunca disparava | **v3** — sem post elegível, o digest é reduzido a `tone/tone_reason/seniority_signal/summary` + **`has_recent_post:false`** |
| "0 posts" era ambíguo | `catch` silencioso | **v2** — `posts_fetched` / `posts_dropped_stale` / `posts_error` na resposta e no `debug` |

**A lição, que vale para o próximo caso:** tentamos primeiro resolver no prompt (*"só use post de
2025-08 em diante"*). O modelo **desobedeceu em 2 de 3 casos** — LLM pequeno não faz comparação de
data confiável no meio de um prompt longo. **Não peça julgamento ao modelo sobre um dado que você
pode simplesmente não entregar.** Depois do corte na origem, a regra que já funcionava (sem post →
omite o fecho) assumiu sozinha.

**Contrato novo para quem escreve prompt de campanha:** use **`{profile_insights}.has_recent_post`**
como portão binário do fecho. `hooks` e `recent_activity_summary` **só existem quando é `true`**.

⚠️ **Modelo importa.** Com `gpt-4o-mini`, mesmo com o digest reduzido, o fecho ainda era inventado
(1 a 2 falhas por rodada de 3). Com **`gpt-4o`**: 12/12 corretos em 3 rodadas. Campanha que depende
do fecho deve rodar num modelo mais forte.

### 10.1 A trava no código — `gen-li-copy` v29 (24/08/2026)

Nem o corte na origem nem três versões de prompt zeraram a fabricação no `gpt-4o-mini`. Medido nos
mesmos 6 casos: prompt v4 fabricou **12 de 14**; prompt v5 (portão explícito + aviso de que `themes`
não são posts), **6 de 17**; `gpt-4o`, **0 de 12**. O time optou por seguir no mini ⇒ o corte deixou
de depender do modelo e virou regra de código.

`gen-li-copy` descarta o **último parágrafo** quando ele abre com a forma típica do fecho fabricado
(`I noticed` / `I saw` / `I found` / `your recent` / `by the way` / …) **e** não é a frase de convite.
Resultado: **18 de 18** corretos em 3 rodadas, com 0 cortes indevidos.

⚠️ **A condição é `has_recent_post === false`, NÃO `!== true`.** Digest no formato antigo não tem o
campo; com `!== true` o `undefined` passaria e a trava cortaria o fecho de campanhas que nunca
pediram isso (havia **70** linhas assim na "IA Agêntica - BR" e 1 na Talent Pool). Foi pego antes de
causar dano, mas é o tipo de erro que só aparece em produção.

O trecho descartado é gravado em `li_outbox_steps.elementos_usados.closing_stripped` e devolvido na
resposta HTTP — corte silencioso viraria "a copy encurtou e ninguém sabe por quê".

**O que a trava NÃO resolve** (segue valendo revisar): o `mini` continua furando a lista de jargão
proibido ("operational excellence", "leverage", "dynamic markets", "vibrant"), e mesmo com
`has_recent_post=true` ele às vezes ancora o fecho no **headline** em vez do post.

⚠️ **Cache de 30 dias.** Digest antigo (sem `has_recent_post`) continua sendo servido até expirar.
Ao mudar o comportamento, limpe `ob_profile_insights` dos prospects afetados ou aguarde a expiração.

⚠️ **Impacto na campanha "IA Agêntica - BR"**: o prompt `li-ia-agentica-ai-v3` cita `hooks` e
`recent_activity_summary`, que agora **somem** quando não há post do ano. Ela roda em `gpt-4o-mini`.
Revisar o prompt dela (portão `has_recent_post`) e considerar modelo mais forte antes de retomar.

---

## Referências técnicas (no repositório)

- **Migrations:** `v2/implementacoes/fase2/profile_insights_foundation.sql` ·
  `prompt_li_profile_digest_v1.sql` · `ob_tick_profile_insights_hook.sql`
- **Edges:** `ob-profile-insights` · `gen-li-copy` (v28) · `unipile-push` (v23)
- **Índice do motor:** `v2/implementacoes/INDEX.md`
- **1ª campanha em produção com a feature:** "IA Agêntica - Mão de Obra Infinita - BR" (LinkedIn),
  copy `li-ia-agentica-ai-v3`.

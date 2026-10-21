# Tarefa 3.0: `ob-cx-site` — leitura e decisão da página inicial

**Status:** ✅ entregue em 21/10/2026 (UTC); **review (MUDANÇAS SOLICITADAS, 5 Major + 15 Minor) tratado no mesmo dia** — ver a seção "Tratamento" de [`03_task_review.md`](03_task_review.md). Migrations `ob_cx_site_v3a_prompt_home` (`042`, `a6879f66…`), `_v3b_decisao` (`042b`, `28d3dc6a…`), `_v3c_causa_cancelado` (`042c`, `f2c9750e…`, a única com `DROP CONSTRAINT`) e, do review, `_v3d_prompt_home_v2` (`042d`, `1ab44c93…`) e `_v3e_review` (`042e`, `95f39ff3…`) — md5 de `schema_migrations` = arquivo nas cinco; os corpos conferem por md5 de `prosrc`. **Estado atual: `042b` + `042e`, prompt `ob_cx_site_home_v2`.** Edge `ob-cx-site` **v6** (`24e24814…`, 85.024 bytes, publicado = arquivo). ⚠️ **Desvios:** a tarefa previa a migração `042` e o prompt v1; saíram **`042b`–`042e`** a mais (o validador e o `cancel` da 3.0; o tratamento) e o prompt **v2** (linha nova — o conector recusa `UPDATE` de prompt); a decisão é a **versão 2** (motivo em código); e a techspec mudou numa linha (erro de configuração da IA para o poll — decisão técnica da sessão principal, M2). Suítes `043` **59/59** (**68/68** mutantes), `042` **19/19** (`0302484e…`), `040` **36/36** (`1e12d174…`), `006` **12/12**. Integração (3.5) e **releitura do review**: 16 das 17 decididas relidas com o prompt v2 — Pipefy `sim`, 2/2 concorrentes `nao`, nenhum "não" por ausência, a Fidelity na raiz; a Lockton não (o `robots.txt` da origem do cadastro não responde). Nada vivo mudou (480 funções, 50 crons, 108 prompts — o mesmo md5 antes e depois). Contratos **CX-100…CX-115** no `../../README.md`. ⚠️ A IA custa **US$ 0,0177 por empresa** (mediana; acima da meta de US$ 0,01 — o raciocínio do modelo que o jev escolhe é 88% da saída, e o `reasoning: low` não reduz: decisão de custo da dona). Gestos da dona: abortar a rodada de teste `6457647e` (o `UPDATE` voltou `declined`; SQL pronto no [`INTEGRACAO-site-3-0.md`](INTEGRACAO-site-3-0.md)) e apagar a sonda `ob-cx-probe-site` pelo painel.

## Visão geral

A edge nova lê a página inicial de cada empresa e decide nos 11 campos fixos do RF-09. Ela resolve o endereço do
cadastro (redirecionamentos, "site" que não é o site), respeita o `robots.txt` pelo RFC 9309, lê pelo crawl4ai, decide
pelo `typesafe/jev-router`, confere cada evidência contra a página e grava pelo `ob_cx_site_apply`. Ainda **sem cron**:
nesta tarefa ela roda chamada à mão, no plano gratuito.

<skills>
### Conformidade com skills

- `supabase` — Edge Function Deno, segredos, limites (idle 150 s).
- `context7` — documentação do crawl4ai e do OpenRouter quando houver dúvida de contrato.
- `verification-before-completion`.
</skills>

<requirements>
- Ações `poll` e `cancel`, contrato de `techspec.md` § "Principais interfaces"; `x-li-secret` antes de ler o corpo;
  `export handler(req, now)` para o harness.
- Resolução do endereço e `robots.txt` conforme `techspec.md` § "Pontos de integração" (inclusive a 2ª tentativa pelo
  provedor e `robots_inalcancavel`). Reaproveitar `robots`/`permitido`/`destino` da sonda **corrigidos**.
- Decisão pelo jev-router **sem `data_collection:"deny"`**, `json_schema strict`, prompt `ob_cx_site_home_v1` lido do
  banco com marcadores obrigatórios; `modelo_usado` registrado.
- **Conferência de evidência em todos os níveis** (o defeito do estágio D da sonda): campo cuja evidência não está na
  página é descartado, nunca afirmado.
- **RF-11 imposto pelo código**: situação diferente de `lido` nunca produz "não é bom alvo".
- Falhas pela natureza (RF-24): `402` do provedor para tudo e avisa; `429`/`503`/rede devolvem o job à fila;
  `403`/`502` viram situação da empresa.
- Ritmo e simultaneidade por configuração (`CRAWL4AI_POR_MINUTO`, `CRAWL4AI_SIMULTANEAS`); padrão do plano gratuito.
- Orçamento de tempo por chamada abaixo do idle de 150 s; `reinvocar` quando sobra trabalho.
- Logs só com contadores.
</requirements>

### Herdado do review da 2.0 (registrado em 21/10 — [`02_task_review.md`](02_task_review.md), seção "Tratamento")

O que a 2.0 já entrega pronto e a edge **tem** de seguir (CX-91/92 e CX-96–CX-99 no `../../README.md`):

- **Um worker por vez (m3).** Cada execução do `poll` gera um `worker_id` (uuid) e o passa em **toda** chamada de
  `ob_cx_site_claim(p_worker_id, …)`; quem não tem o lease do worker recebe `worker_ocupado: true` e lote vazio — o
  `poll` termina sem trabalho. No fim do `poll`: `ob_cx_site_worker_release(worker_id, …, false)` **e só depois**
  `ob_cx_site_kick()` (o encadeamento). O kick devolve `worker_em_voo` enquanto o lease do worker vale.
- **`p_lease_s` ≥ orçamento de tempo da edge + a maior chamada.** Padrão **420 s** (`ob_cx_site_parametros().lease_s`):
  a parede da edge no plano Pro é **400 s** e o `poll` orça **~100 s** (abaixo do idle de 150 s), então nem uma edge
  que morra na parede vê o seu lease vencer em vida. Se o orçamento da edge subir, o lease sobe junto (o mesmo
  parâmetro vale para o lease do worker e o de cada job).
- **`reinvocar` pelo `ob_cx_site_has_work()`**, que aplica a mesma regra da claim (empresa ocupada só com lease
  **válido** — M4): verdadeiro só quando a claim entregaria, fecharia ou criaria algo. Nada de laço apertado.
- **`403 blocked` → `bloqueado`** (anti-robô/WAF, validade **7 dias**); `bloqueado_robots` só quando o `robots.txt`
  proíbe; `so_login` para o login-wall (M5). A lista fechada é `ob_cx_site_situacoes()`.
- **Validade por situação (decisão de 21/10):** `fora_do_ar`, `robots_inalcancavel`, `bloqueado` e `lido` **sem**
  decisão (`motivo = 'decisao_indisponivel'`) valem 7 dias; o resto, 90. A edge não escolhe a validade — a coluna é
  gerada.
- **`aprofundar` (RF-14) vai no `apply` da home** só com `situacao = 'lido'` e decisão; ele fica no cache
  (`ob_cx_sites.aprofundar`), e é o que faz a próxima rodada que reaproveitar a home ganhar o seu `deep` (M1).
- **m7 — o validador de `decisao`.** Antes de gravar decisão real: uma função imutável `ob_cx_site_decisao_ok(jsonb)`,
  no molde dos validadores da 1.0, chamada pelo `apply` **e** por um CHECK novo (`add constraint`, sem DROP), fechando
  as chaves (os 11 campos do RF-09), o tamanho de cada trecho de evidência (≤ ~300 caracteres) e nenhum texto livre de
  página. Hoje a guarda de LGPD só vale no primeiro nível do `p_resultado` (chave desconhecida é recusada).
- **Integração:** rodar **dois `poll` simultâneos** — a prova de "um worker por vez" e do `SKIP LOCKED` com duas sessões
  (a suíte `040` prova numa transação só).

## Subtarefas

- [x] 3.1 Prompt `ob_cx_site_home_v1` em `prompts`/`prompt_configs` (migração `042`), com a definição de concorrente e
  de potencial cliente fechadas com a dona. *(Do review: **`ob_cx_site_home_v2`** (`042d`) — a regra do bom alvo sem a
  contradição e o motivo em código; a v1 fica como registro. No banco, `042b` e `042e`: o validador da decisão (v2), o
  CHECK, o `apply` v4, o `cancel`, o `reler`, a lista de motivos.)*
- [x] 3.2 Edge `ob-cx-site` (ação `poll`, etapa `home`) e o deploy pelo MCP, com o snapshot espelhado. *(v2 na entrega; **v6**
  depois do review, `24e24814…`, publicado = arquivo por bytes em cada versão.)*
- [x] 3.3 Teste de premissa: jev-router com `json_schema strict` **e** `require_parameters` numa chamada real (a sonda
  não testou essa combinação); registrar o resultado. *(HTTP 200; no review, também `reasoning: low` — aceito, mas sem
  reduzir o raciocínio. `INTEGRACAO-site-3-0.md`.)*
- [x] 3.4 Suíte Node `043_ob_cx_site.unit.test.mjs` e mutantes. *(59/59; 68 de 68 mutantes, com o M0 antes.)*
- [x] 3.5 Integração: ~10 sites da rede da dona, incluindo um "site errado", um bloqueado e um concorrente. *(21 empresas;
  e a releitura do review das 17 decididas — 16 relidas.)*

## Detalhes de implementação

`techspec.md` § "Pontos de integração", § "Abordagem de testes → Testes unitários" e decisões 4 e 6. Achados e
números da `sonda.md` §§ Estágio B e "Achados para a especificação técnica".

## Critérios de sucesso

- [x] Os 12 casos de `robots.txt` da sonda + 5xx/rede passam; os 3 tipos de "site errado" resolvidos como decidido. *(`043`
  07, 08, 30–32, 50–52, 59. O 4º tipo que o review achou — rastreio que cai numa página interna, a Fidelity — também, pelo
  M3: a home é a raiz; casos 49 e a releitura.)*
- [x] 100% dos campos gravados com evidência achada na página. *(Por construção e pelos mutantes; depois do review, o campo
  de juízo exige 20+ caracteres e o motivo é código coerente. Limite conhecido, m8: "achado" ainda não é sempre "mostra o
  valor" — medido na 9.0.)*
- [x] Nenhuma empresa com situação ≠ `lido` sai como "não é bom alvo". *(Três camadas; e, depois do review, nenhuma
  `lido` sai "não" por ausência: o "não" de quem é potencial cliente é incoerente.)*
- [x] Na integração: os concorrentes da amostra marcados; custo por empresa registrado; nenhum `402` não tratado. *(2/2
  concorrentes, na 3.5 e na releitura; custo e tokens por chamada; nenhum 402.)*

## Testes da tarefa

- [x] Testes unitários — `043` (harness Node, `fetch` falso que afirma `api.crawl4ai.com`, `openrouter.ai` e o host do
  site) e mutantes (`OB_CX_SITE_SRC`). — **59/59** (`f110902e…`), **68 de 68** mutantes (`62d1e72e…`); e as suítes de banco
  `042` **19/19**, `040` **36/36**, `006` **12/12** (do arquivo, placar em `query_logs`).
- [x] Testes de integração — chamada real com ~10 empresas; `net._http_response` em forma; custo × `x-c4-cost`. — 21 empresas
  na 3.5; a releitura do review (17, 16 relidas); créditos registrados 13,75 = debitados 13,75.
- [x] Testes E2E — não se aplica.

## Arquivos relevantes

- `edge-functions/ob-cx-probe-site/index.ts` (a sonda), `sonda.md`
- `edge-functions/ob-cx-enrich/index.ts` e `011_ob_cx_enrich.unit.test.mjs` (molde de edge e de harness)
- **Criados:** `edge-functions/ob-cx-site/index.ts`, `042_ob_cx_site_prompts.sql`, `043_ob_cx_site.unit.test.mjs`,
  `043_ob_cx_site.mutantes.mjs`, `042b_ob_cx_site_decisao.sql`, `042c_ob_cx_site_presumido_cancelado.sql`,
  `042_ob_cx_site_decisao.test.sql`, [`INTEGRACAO-site-3-0.md`](INTEGRACAO-site-3-0.md); do review, `042d_ob_cx_site_prompt_v2.sql`
  e `042e_ob_cx_site_review_3_0.sql`
- **Alterados:** `040_ob_cx_site.test.sql` (as decisões da fixture, a versão 2 e o `reler` nas listas — diffs no Tratamento do
  review), `techspec.md` (a linha do jev-router e as notas do review), `../../README.md` (CX-100…CX-115, Dívidas, suítes)

# Tarefa 8.0: Skill e plugin 0.7.1, documentação e credenciais

## Visão geral

A superfície que o time usa. A skill `campanha-conexoes` passa a perguntar os campos novos da oferta, mostra a linha do
site no quadro de custo e tempo da Etapa 5, traduz o motivo "empresa concorrente" na triagem e apresenta as colunas
novas da planilha. O plugin sobe para **0.7.1** (incremento numa feature existente: patch). Documentação e
credenciais atualizadas.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (`como-falar-com-usuario.md`: esconder a máquina, nunca uma decisão).
- `writing-skills`, `verification-before-completion`.
</skills>

<requirements>
- Etapa 2 (`OFERTA-CAMPOS`, `OFERTA-CONFIRMA`): os campos do formato 2, setores mostrados como lista para escolher,
  contraindicação pedida como "algo que se vê"; receitas §1/§2 com a assinatura nova.
- Etapa 5 (`CUSTO-E-TEMPO-PERFIS`): linha própria do site, **todo número de `{chave}`** (suíte `036`, caso 07); fala
  "o site da empresa", nunca "crawl", "Markdown" ou provedor (caso 17).
- `TETO-E-CORTE`: o teto cobre perfis, site e IA.
- Etapa 6 (`TRIAGEM`) e receitas §5: `empresa_concorrente` traduzido.
- `PLANILHA-1`: as colunas novas explicadas; continuam só de leitura.
- Plugin 0.7.1 (`plugin.json`, `README.md` do plugin, `v2/README.md`); `CREDENCIAIS.md` §3 com `CRAWL4AI_API_KEY`
  (Edge Function Secret, contrata plano e compra crédito); `INDEX.md`, `conexoes/README.md` (contratos `CX-NN` novos e
  dívidas), `conexoes/CLAUDE.md`.
- Suítes `035`/`036` atualizadas e verdes, com os mutantes.
</requirements>

### Herdado do review da 5.0 (registrado em 22/10 — [`05_task_review.md`](05_task_review.md), seção "Tratamento")

- **O "sim" é SEMPRE pedido** (M1, CX-137). Tirar o "§5 direto" de `receitas-conexoes.md:77` (`| listada | §4 enriquecer (ou §5
  direto, se o plan disser a_buscar = 0) |`) e de `SKILL.md:103` ("Se já estiver tudo lido (`a_buscar = 0`), pule para a 6"):
  o `start` é sempre chamado — numa rede já lida ele **só autoriza os sites** e não paga a Apify (CX-128). A triagem sem o "sim"
  recusa `leitura_do_site_nao_autorizada: N empresa(s) …` — traduzir na §5 ("falta autorizar a leitura dos sites").
- **O kick logo depois do `start`** (CX-134): sem ele, a 1ª leitura espera o cron de hora em hora — o plano do site diz
  `mais_espera_do_cron_ate_min: 60` (CX-141). A linha do site na conversa avisa "pode levar até 1 h para começar" se a skill não
  chamar `select public.ob_cx_site_kick()` depois do `start` com sucesso.
- **Retomar a leitura parada** (CX-110/CX-131): o `site_retomado` da integração foi gravado por `INSERT` à mão — a skill precisa
  de uma RPC (ou receita sancionada) para "religar a leitura do site" depois de `parou_por` (crédito, configuração), com a
  pergunta à dona.
- **A pergunta do teto (RF-22, M2, CX-138/CX-139):** com `pendencia.parou_por = 'site_teto_insuficiente'` (`sem_saldo` = N), a
  triagem recusa dizendo as duas saídas — a skill pergunta em linguagem de negócio: **"seguir sem os N sites que faltam"**
  (`ob_cx_site_cancel`) **ou "começar uma rodada nova com teto maior"** (não existe RPC que suba o teto). E o teto proposto na
  criação já cobre a **margem da reserva** (`orcamento.margem_reserva_usd`; `cabe_no_teto` a soma).
- **`completo` junto de `autorizado`/`site.pendencia`:** desde o review o `completo` é falso antes do "sim" quando há site a ler
  (`pendencia.nao_autorizada`), mas "completo" sozinho ainda não diz se a leitura começou — ler os três.
- **"Custo máximo" × estimativa** (m4): `mensagens-conexoes.md:124` mostra `| Custo máximo | US$ {total_pior_caso_usd} |`, e
  esse total soma a **estimativa** do site (`site_usd`) + a **margem da reserva** (`site_margem_reserva_usd`). Separar "custo máximo
  da leitura dos perfis" (Apify, pior caso) e "estimativa da leitura dos sites" (com o limite = o teto).
- **O `start` com `limite` não soma o site** (CX-129): `piorCaso = min(total, limite × par + run)` — dizer o custo do site à parte.
- **Até a 8.0, o time não roda `/gerar-campanha-conexoes` em rede real** (a recusa nova não é traduzida e a receita manda pular o
  "sim") — a ressalva vai na mensagem de entrega da 8.0.

### Herdado da 6.0 (registrado em 22/10 — [`INTEGRACAO-site-6-0.md`](INTEGRACAO-site-6-0.md); contratos CX-143–CX-153)

- **Os prompts da nota e da copy saem do ponteiro** `ob_cx_prompts_vigentes()` (vigente **desde a `052`**: nota `ob_cx_score_v6` + juiz
  `ob_cx_score_juiz_v2`, copy `ob_cx_copy_v3` + juiz `ob_cx_copy_juiz_v3`). A skill não muda prompt; se a edge devolver `prompt_ausente`
  com `uso` no detalhe, é configuração (quem mantém o motor). As respostas de `score` e `copy` trazem `prompts` (quais valeram).
- **A justificativa da nota** agora diz se o cargo decide/influencia e se a empresa encaixa no setor e no porte — a receita (§6) e o bloco
  da planilha podem dizer isso ao dono. Pessoa sem site = "o site não disse nada", nunca "não".
- **Perguntas da 6.0 em aberto para a dona** (porte pela faixa do LinkedIn, "Tech lead", sede fora dos mercados da oferta): se ela
  decidir antes da 8.0, a mudança é prompt novo + ponteiro (ou a `ob_cx_mercado_da_empresa`), não texto da skill.
- **As 4 rodadas de teste da 6.0 seguem abertas** até a dona rodar o SQL do `INTEGRACAO-site-6-0.md`; a `1582a91a` (em `copy`) faz as 4
  pessoas dela saírem `ja_abordado_nesta_oferta` numa rodada nova de legado — a sessão real da 8.0 não deve usar a oferta de legado
  antes disso.

### Herdado do review da 6.0 (registrado em 22/10 — [`06_task_review.md`](06_task_review.md), seção "Tratamento"; contratos CX-154–CX-160)

- **Vigentes desde a `052`**: nota `ob_cx_score_v6` + juiz `ob_cx_score_juiz_v2`; copy `ob_cx_copy_v3` + juiz `ob_cx_copy_juiz_v3`. O id do
  ponteiro tem o prefixo do uso (a edge recusa `score` → prompt de copy). **A skill não oferece "voltar para a v5" nem troca de prompt no
  meio de uma rodada** (m2a): os eventos do lote agora registram o prompt usado (`prompts` em `pontuacao_lote`/`copy_lote`), mas trocar
  o ponteiro no meio ainda mistura versões numa rodada.
- **A revisão 2 mostra ao dono, ao lado de cada mensagem, o trecho do site da pessoa** (o portão humano do M2): os trechos de
  `setor`/`vende`/`publico` e dos ganchos que a copy viu (`ob_cx_pessoa` → `paraCopy`); o dono confere a afirmação contra o trecho e
  contra a **data** da página. A edge não guarda o par afirmação × trecho que o juiz devolve (só o veredito).
- **Quem sai `copy_sem_lastro`** (na remedida, 1 de 4: o site em inglês, cheio de nomes de produto) chega à revisão 2 **sem texto**: a skill
  diz por quê em palavras simples ("não achei como escrever sem afirmar o que o site não diz") e pergunta se o dono escreve ou tira a
  pessoa.
- **O tamanho da edge** (m7): `ob-cx-ai` v9 com **106.873 bytes** (~11 KB do teto do `deploy_edge_function`). Medir antes de qualquer
  deploy; passando de ~118 KB, montar a pasta da CLI (`supabase/functions/ob-cx-ai/`) e a publicação vira gesto da dona.
- **As 5 rodadas de teste da 6.0** (as 4 da amostra + a `46d046ef` do review) seguem abertas até a dona rodar o bloco do
  `INTEGRACAO-site-6-0.md`; enquanto isso, a sessão real da 8.0 não usa a oferta de legado (as pessoas `copy_pronto` saem
  `ja_abordado_nesta_oferta`).
- **Perguntas da dona** agora são quatro (porte — a regra da coordenação está aplicada e isolada em `ob_cx_porte_alcanca`; "Tech lead";
  sede fora dos mercados; **m1**, sinal acima do corte nas faixas baixas): mudança = migration da função ou prompt novo + ponteiro, nunca
  texto da skill.

### Herdado da 7.0 (registrado em 22/10 — [`INTEGRACAO-site-7-0.md`](INTEGRACAO-site-7-0.md); contratos CX-161–CX-166)

- **As planilhas têm 19 colunas** (a revisão 2, 19 + uma por mensagem): as seis do site depois de Porte — Setor, Potencial cliente,
  Concorrente, Bom alvo, Países e Ofertas que encaixam, todas "(pelo site)". O bloco que apresenta a planilha diz, em palavras simples, o
  que cada uma quer dizer, que **célula vazia é "não dá para saber"** (nunca "não") e que **mudar nelas não muda nada**: são só de leitura.
- **A resposta do `import` traz `colunas_so_leitura`** (as do site que vieram no arquivo): quando não vier vazia, a skill avisa que essas
  colunas não valem — sem tratar como erro (nada foi recusado nem ficou pendente).
- **O Porte agora fala do mínimo da oferta** ("alcança o mínimo de 200 funcionários (Brasil)", "não dá para saber se alcança…") — é o que a
  nota viu; a skill não reinterpreta a faixa.
- **Na lista de quem saiu, o concorrente vem com a confiança** (no Motivo — desde o review, só nele: CX-169): é a informação para a dona
  decidir o piso de confiança do corte (ponto aberto).
- **A `70d52cec` está em `revisao1`** desde a volta real da 7.0 (o bloco de encerramento da 6.0 continua valendo).

### Herdado do review da 7.0 (registrado em 22/10 — [`07_task_review.md`](07_task_review.md), seção "Tratamento"; contratos CX-167–CX-170)

- **O Porte também é só de leitura** (edge v6, CX-167): `colunas_so_leitura` traz `porte` quando a coluna vem no arquivo. A skill diz que
  as colunas do site **e o Porte** são para ler — mudar nelas não muda nada — e nunca trata isso como erro. Se, por algum caminho que não
  a `ob-cx-sheet` v6, aparecer `nao_aplicadas.porte` (ou uma coluna do site) na resposta, a skill diz que **não foi ajuste do dono** e
  não repete a meta "aprovadas sem ajuste" como se fosse dele.
- **"Ofertas que encaixam" começa pela oferta desta análise** (CX-168): "<oferta> (oferta desta análise): aderência alta" ou "não
  encaixa"; depois, só as outras ofertas que encaixam (na versão ativa do catálogo quando a planilha foi gerada). O texto que apresenta a
  planilha explica isso em uma frase; célula vazia = não dá para saber.
- **Na lista de quem saiu, a confiança do concorrente vem só no Motivo** (CX-169) — a que a triagem gravou; é com ela que a dona decide o
  piso de confiança do corte (ponto aberto).

## Subtarefas

- [ ] 8.1 Receitas (`receitas-conexoes.md` §1, §2, §4, §5, §7) e a tabela §0 com a assinatura nova. ✅ **Adiantado no
  review da 1.0 (21/10):** §0 (assinatura v2 do upsert), §1 (o catálogo com as colunas do formato 2) e §2 (o bloco do
  upsert e o texto dos obrigatórios e das recusas) — só o SQL da receita, igual byte a byte ao `c_rec` da `035`; a `036`
  voltou a 24/24 (27/27 mutantes). Falta aqui: §4, §5 e §7, e a conversa (`OFERTA-CAMPOS`, `OFERTA-CONFIRMA`, a
  `SKILL.md`, que ainda diz "os seis campos").
- [ ] 8.2 Mensagens (`OFERTA-CAMPOS`, `OFERTA-CONFIRMA`, `CUSTO-E-TEMPO-PERFIS`, `TETO-E-CORTE`, `TRIAGEM`,
  `PLANILHA-1`) e a `SKILL.md`.
- [ ] 8.3 Suítes `035`/`036` e mutantes.
- [ ] 8.4 Plugin 0.7.1 e documentação; `CREDENCIAIS.md`.
- [ ] 8.5 A skill numa sessão de verdade (`claude -p --plugin-dir`) até a Etapa 6, numa rodada de teste.

## Detalhes de implementação

`techspec.md` § "Visão dos componentes" (linha da skill) e o mapa de pontos de mudança levantado para a techspec
(Etapas 2, 5, 6 e 8; asserções da `035`/`036`).

## Critérios de sucesso

- `035` e `036` verdes com os mutantes; nenhum termo técnico na fala.
- A conversa cadastra uma oferta no formato 2 sem SQL e mostra a linha do site com os números lidos.

## Testes da tarefa

- [ ] Testes unitários — `036` (texto da skill) e mutantes.
- [ ] Testes de integração — `035` (receita × banco) e a sessão real do 8.5.
- [ ] Testes E2E — coberto pela 9.0.

## Arquivos relevantes

- `plugins/outbound-campaigns/skills/campanha-conexoes/{SKILL.md, references/receitas-conexoes.md, references/mensagens-conexoes.md}`
- `plugins/outbound-campaigns/.claude-plugin/plugin.json`, `plugins/outbound-campaigns/README.md`
- `035_ob_cx_receitas.test.sql`, `036_ob_cx_skill.unit.test.mjs`, `036_ob_cx_skill.mutantes.mjs`
- `CREDENCIAIS.md`, `v2/README.md`, `v2/implementacoes/INDEX.md`, `conexoes/README.md`, `conexoes/CLAUDE.md`

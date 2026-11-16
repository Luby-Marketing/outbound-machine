# Resumo das tarefas de implementação de Catálogo de ofertas estruturado e leitura do site das empresas

> **Base:** [`prd.md`](./prd.md) (RF-01…RF-26), [`techspec.md`](./techspec.md), [`sonda.md`](./sonda.md) (a premissa do
> RF-25, feita em 20/10) e [`proposta-catalogo-ofertas.md`](./proposta-catalogo-ofertas.md) (o rascunho das 3 ofertas,
> em revisão pela dona). **Alvo:** Supabase `pbvjsixlqnuzcnqahbxu`, a edge nova `ob-cx-site`, as edges `ob-cx-ai` e
> `ob-cx-sheet` (mudanças pequenas), a skill `campanha-conexoes` (plugin **0.7.1**).
> ~~**Plano do crawl4ai: gratuito até a skill estar validada** (decisão da dona, 20/10) — nenhuma tarefa depende do pago.~~

> **Revisão 2, aprovada pela dona em 26/10/2026** — [`revisao-leitura-local.md`](revisao-leitura-local.md). A leitura do
> site sai da nuvem e vai para o computador de quem roda a skill: o crawl4ai de código aberto (v0.9.5) instalado na
> máquina e o Claude Code da própria pessoa como IA (decisões 19–28, abaixo). **O plano gratuito do crawl4ai deixa de
> valer**, e as decisões 3, 7, 8, 10, 11, 12 e 17 ficam superadas onde a revisão diz. As tarefas 1.0–8.0 continuam
> valendo; a antiga 9.0 (a validação "no plano gratuito") não rodou e virou a **13.0**. **Alvo da revisão:** o leitor
> local (no computador de cada pessoa, Windows e Mac), a edge fina nova `ob-cx-site-local`, migrations pequenas no banco e
> a skill no plugin **0.8.0**. A edge `ob-cx-site`, o cron `ob_cx_site_poll`, o bucket `cx-sites` e a `CRAWL4AI_API_KEY`
> são aposentados. O PRD e a techspec foram reescritos com a revisão (partes marcadas *(revisto em 26/10)* /
> *(revisão 26/10)*).

## Tarefas

- [x] 1.0 Catálogo de ofertas estruturado e as 3 ofertas — [01_task.md](01_task.md) · ✅ 20–21/10, review tratado ([01_task_review.md](01_task_review.md)) · ⚠️ não pontuar rodada real antes da 6.0 · `ob_offers_luby_upsert_v1_obsoleta` apagada pela dona em 21/10
- [x] 2.0 Estrutura da leitura do site, inerte — [02_task.md](02_task.md) · ✅ 21/10, review tratado ([02_task_review.md](02_task_review.md)) · inerte até a 5.0 · `ob_cx_site_claim_v1_obsoleta`/`_has_work_v1_obsoleta` apagadas pela dona em 21/10
- [x] 3.0 `ob-cx-site`: leitura e decisão da página inicial — [03_task.md](03_task.md) · ✅ 21/10, review tratado ([03_task_review.md](03_task_review.md)) · sem cron até a 5.0 · IA acima da meta de custo (decisão da dona) · rodada `6457647e` encerrada e sonda `ob-cx-probe-site` apagada em 21/10
- [x] 4.0 Aprofundamento dos bons alvos e o Markdown no Storage — [04_task.md](04_task.md) · ✅ 21/10, review tratado ([04_task_review.md](04_task_review.md)) · sem cron até a 5.0 · meta de US$ 0,05 no limite (alavancas: decisão da dona) · confirmar se aderência `baixa` conta no bom alvo final (`06_task.md`/`07_task.md`)
- [x] 5.0 Ligação à leitura dos perfis e à triagem — [05_task.md](05_task.md) · ✅ 21–22/10, review tratado ([05_task_review.md](05_task_review.md)) · cron `ob_cx_site_poll` no 35 · a triagem exige o "sim" com site a ler · piso de confiança do concorrente: decisão da dona · não rodar a skill 0.7.0 em rede real até a 8.0
- [x] 6.0 A nota e a mensagem usando o site — [06_task.md](06_task.md) · ✅ 22/10, review tratado ([06_task_review.md](06_task_review.md)) · vigentes: nota v6 (porte calculado no banco) + juiz v2, copy v3 + juiz v3, edge `ob-cx-ai` v9 · v3 × v5 foi empate: a escolha do prompt é medida na 9.0 (hoje 13.0) · 5 rodadas de teste abertas e 7 mensagens de teste com primeiro nome: gesto da dona (SQL no [INTEGRACAO-site-6-0.md](INTEGRACAO-site-6-0.md))
- [x] 7.0 As seis colunas novas na planilha — [07_task.md](07_task.md) · ✅ 22/10, review tratado ([07_task_review.md](07_task_review.md)) · edge `ob-cx-sheet` v6 (as seis e o Porte só de leitura na volta) · ida e volta real pelo Google Sheets (`70d52cec` foi para `revisao1`) · as 3 planilhas na lixeira do Drive até a dona esvaziar · segue aberta com a dona: o piso de confiança do concorrente (a lista de quem saiu mostra a confiança da triagem)
- [x] 8.0 Skill e plugin 0.7.1, documentação e credenciais — [08_task.md](08_task.md) · ✅ 26/10, review tratado ([08_task_review.md](08_task_review.md)) · RPC `ob_cx_site_retomar` (`054`), os trechos do site na revisão 2 (`055` + edge `ob-cx-sheet` v7) · sessão real até a triagem (análise de teste `5ff0afc0` aberta em `triada`: encerrar com a dona) · **falta publicar**: commit (o `INDEX.md` por pedaço), push, PR do 0.7.1, merge pela dona e `/plugin marketplace update` · ⚠️ **não anunciar a 0.7.1 ao time** (decisão 22: o time vai direto à 0.8.0) · perguntas da dona para a 9.0 na [09_task.md](09_task.md) (hoje [13_task.md](13_task.md))
- [ ] 9.0 O leitor local da home e a nuvem desligada — [09_task.md](09_task.md) · o servidor local do crawl4ai, o adaptador do `claude -p`, o leitor Node com a edge v12, a conferência de IP, o ritmo por site, a edge fina `ob-cx-site-local`, as migrations (fontes novas; um leitor por análise) e a nuvem desligada (410 + cron fora) **com o "sim" da dona no momento**, antes da integração
- [ ] 10.0 O aprofundamento local e o texto que não fica — [10_task.md](10_task.md) · o deep pelo leitor local (uma página por vez em cada site, Sonnet pelo `claude -p`), o texto apagado assim que o resumo chega ao banco, a purga final e o bucket `cx-sites` esvaziado
- [ ] 11.0 O banco da etapa 5 e do "sim" — [11_task.md](11_task.md) · o plano com o site em tempo e cota, o teto só dos perfis, o `ob_cx_site_retomar` com a causa nova, o kick sem a edge aposentada, os parâmetros recalibrados e os contadores do status
- [ ] 12.0 Skill e plugin 0.8.0 — [12_task.md](12_task.md) · o instalador (Windows e Mac) e a conferência, o leitor como processo próprio e religado na volta, o quadro com tempo e cota, as falas novas, os docs e as suítes `035`/`036` · publicação com merge pela dona, **sem aviso ao time**
- [ ] 13.0 Validação na rede da dona e com alguém do time (Windows e Mac) — [13_task.md](13_task.md) · era a 9.0 · a comparação com as 76 leituras da nuvem, o tempo e a cota, uma pessoa não técnica do time no Windows e no Mac; depois, os gestos da dona que apagam a nuvem e, só então, o aviso ao time da 0.8.0

## Ordem e dependências

| Tarefa | Depende de | Observação |
|---|---|---|
| 1.0 | revisão da dona sobre a proposta do catálogo | o prompt da decisão e o da nota leem os campos novos |
| 2.0 | 1.0 | **inerte**: nenhum cron, nada chama as peças novas |
| 3.0 | 2.0 | primeira chamada externa paga (créditos grátis do crawl4ai) |
| 4.0 | 3.0 | só empresas com decisão |
| 5.0 | 3.0, 4.0 | **liga** a leitura do site à análise: a partir daqui ela muda o fluxo |
| 6.0 | 1.0, 4.0 | reescreve o prompt da nota (absorve a `038`) |
| 7.0 | 3.0 | colunas lidas do cache do site |
| 8.0 | 1.0–7.0 | a superfície que o time usa |
| ~~9.0~~ | ~~todas~~ | ~~gasto real (créditos grátis + IA) na rede da dona~~ — virou a 13.0 (revisão de 26/10) |
| 9.0 | 1.0–8.0 e o **"sim" da dona, no momento**, para desligar a nuvem | **troca o leitor**: daqui em diante a nuvem não lê mais. A skill 0.7.1 fica sem quem leia os sites até a 0.8.0 — por isso não é anunciada ao time. Custo em dinheiro: zero (a cota do Claude da dona) |
| 10.0 | 9.0 | o deep local; esvazia o bucket (LGPD: o cron, que era o relógio da purga, saiu na 9.0) |
| 11.0 | 9.0 (os motivos de configuração) e as medidas da 9.0 e da 10.0 | muda funções vivas da etapa 5 (guarda de md5 e prova reversa) |
| 12.0 | 9.0–11.0 | a superfície do time; plugin 0.8.0 (merge pela dona; aviso ao time só depois da 13.0) |
| 13.0 | todas | a validação; depois, os gestos da dona (apagar a edge, o bucket e a chave) e o aviso ao time |

## Decisões que estas tarefas não reabrem

Tomadas com a dona em 20/10 (PRD, rodadas Q1–Q25; techspec, perguntas de esclarecimento):

1. Um PRD com as duas partes; catálogo antes do site.
2. Só **concorrente** corta sozinho, e **só pela IA** (a tabela `public.competitors` não é usada). "Não é bom alvo" marca.
3. Decisão da home pelo **`typesafe/jev-router` sem `data_collection:"deny"`**, sem fallback; aprofundamento pelo
   **`anthropic/claude-sonnet-5.5` com `deny`**. *(Superada pela revisão de 26/10 — decisões 19 e 20: a IA da leitura é o
   Claude Code da pessoa, com o Sonnet. O "sem fallback" continua.)*
4. `robots.txt` pelo RFC 9309; 5xx/erro de rede → 2ª tentativa pelo provedor, senão **não lê**. *(Revisão de 26/10: o RFC
   9309 e a falha fechada continuam — e o leitor usa a nossa regra, porque a do crawl4ai libera na falha. A 2ª tentativa
   passa a vir do navegador local, na mesma rede de quem lê, e não mais da rede do provedor.)*
5. "Site" do cadastro que é vagas/Linktree/rastreio: raiz do domínio da própria empresa; de terceiros → sem site.
6. Aprofunda `bom alvo = sim` e `não` de confiança baixa; até 4 níveis e 20 páginas.
7. Resumo ligado a todas as ofertas ativas; Markdown guardado (bucket privado) enquanto o resumo vale (90 dias).
   *(Superada pela revisão de 26/10 na parte do Markdown — decisão 24: o texto não é guardado. O resumo ligado a todas as
   ofertas continua.)*
8. Leitura do site no mesmo "sim" da leitura dos perfis, custo somado ao mesmo teto. *(Revisão de 26/10 — decisão 23: o
   mesmo "sim" continua; o site sai do teto, que volta a ser só dos perfis.)*
9. A `038` não é aplicada: a regra "sinal é bônus, nunca exigência" vive no RF-18 e no prompt reescrito na 6.0.
10. Plano gratuito do crawl4ai até a validação; a meta de ≤ 30 min fica como ressalva medida. *(Superada pela revisão de
    26/10: não há mais plano de provedor. A referência de ≤ 30 min continua como ressalva medida na 13.0.)*
11. **Decisão da home segue pelo `jev`** (dona, 21/10): o custo medido (mediana US$ 0,0177/empresa, meta US$ 0,01) é
    medido de novo na 9.0. **O Gemini Flash não é alternativa** — ele não funciona mais. *(Superada pela revisão de 26/10 —
    decisões 19 e 20.)*
12. **Aprofundamento segue como está** (dona, 21/10): mediana ≈ US$ 0,049/empresa, sem as alavancas de custo da 4.0.
    *(Superada pela revisão de 26/10: o aprofundamento não custa dinheiro; o que se mede é a cota.)*
13. **Rede de proteção do RF-14 aprovada** (dona, 21/10): aprofunda também `potencial_cliente = sim` + `bom_alvo = nao`
    que **não** é concorrente — implementada na 5.0.
14. **"Oferta aderente" no bom alvo final inclui `baixa`** (dona, 21/10): home `sim`, OU `deep` com ≥ 1 oferta `alta`,
    `media` ou `baixa` (`nenhuma`/`null` não contam) — 6.0 e 7.0.
15. Rodada de teste `6457647e` encerrada em 21/10 a pedido da dona; as sondas `ob-cx-probe-site` e `ob-cx-probe-apify`
    apagadas por ela no mesmo dia — e, pelo SQL Editor, as 5 funções `*_v1_obsoleta` (`ob_offers_luby_upsert`,
    `ob_cx_site_claim`, `ob_cx_site_has_work`, `ob_cx_screen_verdicts`, `ob_cx_apply_review`; conferido: 0 restantes).
16. **Decisões da dona para o corte 5.0 → 8.0** (21/10, respondidas de uma vez; o corte roda sem parar e para antes da 9.0):
    - **5.0** — cron `ob_cx_site_poll` **ligado no minuto 35** (desde 21/10 o `ob_tick_linkedin` roda em todo minuto ímpar e
      não sobra minuto livre; o cron do site não divide API com os ticks e faz uma chamada por hora); **integração até a
      triagem com no máximo 30 empresas** na conta da dona, rodada encerrada no fim (rede inteira só na 9.0); a **rede de
      proteção do RF-14** (item 13) entra aqui. *(Revisão de 26/10: o cron sai na 9.0 — decisão 22.)*
    - **6.0** — amostra paga de **~40 pessoas do piloto** com a oferta de legado, **até 3 ajustes** do prompt, **teto US$ 3**;
      metas que não fecharem viram **ressalva com número e a tarefa segue** (a dona decide na 9.0); **resumo de versão de
      oferta diferente gera o `deep` de novo para a oferta** (o "opcional" do m8); se a `ob-cx-ai` passar do teto do MCP,
      o deploy vai pela CLI rodada pela dona e só esse passo fica pendente.
    - **7.0** — a ida e volta no Google Sheets é feita **por um agente pelo conector do Google Drive**, com a planilha das
      poucas pessoas do teste, e o arquivo é **apagado** no fim.
    - **8.0** — a sessão real da skill (`claude -p`) **roda mesmo que a cota acabe** (sem cota = ressalva); no fim, push da
      branch, PR do plugin 0.7.1 e **merge autorizado pela dona** (o PR #16 já foi mergeado em 21/10).
17. **A 9.0 roda com o crédito que sobrar** do plano gratuito no mês (dona, 21/10): sem comprar crédito; a rodada lê o que
    couber e registra o resto como ressalva. *(Superada pela revisão de 26/10: a validação — hoje a 13.0 — não usa crédito.)*
18. **Do review da 6.0** (coordenação, 22/10; a dona confirma ou troca): o **porte** é calculado no banco por uma função só (`ob_cx_porte_alcanca`): com a contagem de funcionários, o número decide; só com a faixa do LinkedIn, a que encosta ou atravessa o mínimo é "não dá para saber" (neutro). O **lastro da copy** sobre a empresa é o trecho de um gancho **ou** das evidências de `setor`/`vende`/`publico` da decisão.

**Da revisão 2, aprovadas pela dona em 26/10** ([`revisao-leitura-local.md`](revisao-leitura-local.md) §5; a letra entre
parênteses é a da revisão):

19. **(A) A IA da leitura do site é o Claude Code de cada pessoa** (`claude -p`, pela assinatura dela). Custo zero em
    dinheiro; usa a cota. O OpenRouter na leitura sai; o modelo local (Ollama) foi descartado.
20. **(B) Sonnet na home e no aprofundamento.** A 1ª leitura de uma rede inteira consome ~US$ 35–50 equivalentes da cota;
    as seguintes reaproveitam o cache. O Haiku na home só volta como decisão se a cota apertar na validação, com o número
    na mão — ele mudou de ideia em 1 de 3 na prova, e um "não" errado de confiança alta não é aprofundado. A leitura usa a
    **mesma cota da conversa** de quem roda, e a skill avisa isso no "sim".
21. **(C) Roda no computador de cada pessoa**, com a própria assinatura (uso pessoal, sem conta compartilhada). A
    **skill instala** na primeira vez, com um "sim" (~1 GB, num caminho curto), e **confere** o leitor antes de cada
    análise. A alternativa de uma máquina fixa da Luby não foi escolhida.
22. **(D) A nuvem é desligada na 1ª tarefa (9.0)**, com o "sim" explícito da dona no momento: a edge `ob-cx-site` responde
    410 e o cron `ob_cx_site_poll` sai, para não haver dois leitores na mesma fila. Apagar a edge, o bucket e a
    `CRAWL4AI_API_KEY` fica para **depois da validação** (gestos da dona, pelo painel). **A 0.7.1 não é anunciada ao
    time** — o time vai direto à 0.8.0; o `/plugin marketplace update` da dona não faz mal, mas o aviso espera.
23. **(E) O "sim" do site continua**, e o quadro diz, em linhas próprias: o custo dos perfis (dinheiro, sob o teto), o
    **tempo** dos sites, que a leitura usa a **cota do Claude** da pessoa e que o **computador precisa ficar ligado**. O
    teto volta a ser **só dos perfis** (Apify).
24. **(F) O texto das páginas não é guardado.** Ele fica no computador só enquanto a empresa é lida e é apagado assim que o
    resumo está no banco. Muda o RF-17.
25. **(G) O leitor roda como processo próprio.** A pessoa pode fechar a conversa; o computador precisa ficar ligado e sem
    suspender. Computador desligado é pausa: na volta, a skill confere o andamento e religa o leitor. A pergunta "o motor
    deve acordar a fila sozinho?" deixa de existir.
26. **(H) Um leitor por análise.** Hoje a fila aceita um leitor no sistema inteiro (`ob_cx_site_worker`). A trava por
    empresa já existe: a mesma empresa nunca é lida por dois ao mesmo tempo, e o que um lê, os outros reaproveitam por 90
    dias.
27. **(I) A validação inclui instalar e rodar no computador de uma pessoa não técnica do time**, com a conta dela — a prova
    de que o time consegue usar, e a medida da cota no plano que o time tem.
28. **O time usa Windows e Mac** (resposta da dona, 26/10): o instalador e o leitor cobrem os dois. A prova de 26/10 foi
    só no Windows; o código é portável desde a 9.0 e a prova no Mac é da 13.0.
29. **O time usa contas pessoais do Claude (Pro/Max)** (resposta da dona, 27/10). O texto das páginas vai à Anthropic pela
    conta de quem roda o leitor, e nessas contas o uso das conversas para treinar modelos depende de uma opção da conta (na
    nuvem ia com `data_collection: deny`). O instalador (12.0) **recomenda desligar essa opção** antes da 1ª leitura e diz
    por quê; não a lê nem a muda sozinho.
30. **O segredo do leitor na integração da 9.0 é lido do Vault pela sessão** (resposta da dona, 27/10, entre "eu copio do
    painel" e "você lê do cofre"): o valor de `CX_SITE_LOCAL_SECRET` passa pela conversa e vai ao processo do leitor por
    variável de ambiente — nunca a arquivo, log ou registro. É o mesmo caminho que as skills já usam com o
    `LI_PUSH_SECRET`; a 12.0 parte dele, salvo decisão diferente da dona.

## Matriz RF → tarefa

| RF | Tarefa | RF | Tarefa |
|---|---|---|---|
| RF-01…RF-04 catálogo estruturado e as 3 ofertas | 1.0 | RF-15 até 4 níveis, 20 páginas | 4.0 (local: 10.0) |
| RF-05 cadastro pela skill | 1.0 (RPC) + 8.0 (conversa) | RF-16 resumo por oferta + ganchos | 4.0 (local: 10.0) |
| RF-06 versão congelada na análise | 1.0 | RF-17 guardado no banco; o texto não fica *(revisto em 26/10)* | 2.0 + 4.0; 10.0 |
| RF-07 mesmo "sim", linhas próprias, fora do teto *(revisto em 26/10)* | 5.0 + 8.0; 11.0 + 12.0 | RF-18 nota | 6.0 |
| RF-08 por empresa, 90 dias, para o time *(revisto em 26/10)* | 2.0 + 3.0; 11.0 (tempo e cota) | RF-19 planilha | 7.0 |
| RF-09 decisão em campos fixos | 3.0 (local: 9.0) | RF-20 mensagem | 6.0 |
| RF-10 bom alvo geral | 3.0 | RF-21 "não é bom alvo" marca | 5.0 + 7.0 |
| RF-11 falha não é "não" | 3.0 | RF-22 tempo e cota antes do "sim"; teto só dos perfis *(revisto em 26/10)* | 2.0 + 5.0; 11.0 + 12.0 |
| RF-12 `robots.txt` | 3.0 (local: 9.0) | RF-23 no computador de cada pessoa, instalado pela skill *(revisto em 26/10)* | 8.0; 9.0 + 12.0 |
| RF-13 concorrente corta | 3.0 (decide) + 5.0 (corta) | RF-24 falhas pela natureza *(revisto em 26/10)* | 3.0; 9.0 + 11.0 + 12.0 |
| RF-14 quem aprofunda | 4.0 | RF-25 sonda | ✅ feita em 20/10; prova local em 26/10 |
| | | RF-26 a IA é o Claude Code da pessoa, Sonnet *(revisto em 26/10)* | 3.0 + 4.0; 9.0 + 10.0 |

## Convenções (as mesmas da feature de conexões)

- Tudo pelo Supabase MCP em `pbvjsixlqnuzcnqahbxu`; **`dry_run` antes de escrever** em produção; RPC nova com
  `p_dry_run boolean default true` como último parâmetro.
- Migração espelhada em `v2/implementacoes/conexoes/0NN_*.sql` (a numeração segue da `039`; a `038` fica como registro,
  não aplicada; **na revisão, segue da `056`**); edge em `edge-functions/<slug>/index.ts`; tudo no `INDEX.md`.
- Suíte SQL em arquivo, terminando em `raise exception` com o placar e `raise warning '[ARQUIVO md5 …]'`, conferida em
  `query_logs`. ⚠️ O `execute_sql` do MCP recusa bloco com `DELETE`; o `apply_migration` recusa `DROP`/`TRUNCATE`.
- Suíte Node no harness das `008/011/020` (`handler(req, now)` exportado, `fetch` falso que afirma o host) e mutantes.
  *(Revisão de 26/10:)* a `043` roda também contra o leitor local, que usa o mesmo mecanismo do harness.
- Logs e respostas **só com contadores** — nunca texto de página nem de perfil (LGPD). *(Revisão de 26/10:)* vale também
  para o estado local do leitor no computador.
- Segredo só em Edge Function Secret ou Vault; `CRAWL4AI_API_KEY` já existe. *(Revisão de 26/10:)* o leitor local recebe
  o `LI_PUSH_SECRET` por variável de ambiente, nunca em arquivo, e nunca tem a service role; a `CRAWL4AI_API_KEY` deixa de
  ser usada na 9.0 e é apagada pela dona depois da 13.0.
- Toda fala da skill em pt-BR, pela `como-falar-com-usuario.md`: esconder a máquina, nunca esconder uma decisão.
- Autorização é por tarefa: cada uma é executada inteira com o "pode ir" dela e para no fim, à espera do próximo.
- *(Revisão de 26/10:)* encerrar rodada de teste é gesto da sessão principal, com o "sim" da dona; desligar a nuvem (9.0)
  pede o "sim" dela no momento.

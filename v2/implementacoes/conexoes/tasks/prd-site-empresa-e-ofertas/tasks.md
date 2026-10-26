# Resumo das tarefas de implementação de Catálogo de ofertas estruturado e leitura do site das empresas

> **Base:** [`prd.md`](./prd.md) (RF-01…RF-26), [`techspec.md`](./techspec.md), [`sonda.md`](./sonda.md) (a premissa do
> RF-25, feita em 20/10) e [`proposta-catalogo-ofertas.md`](./proposta-catalogo-ofertas.md) (o rascunho das 3 ofertas,
> em revisão pela dona). **Alvo:** Supabase `pbvjsixlqnuzcnqahbxu`, a edge nova `ob-cx-site`, as edges `ob-cx-ai` e
> `ob-cx-sheet` (mudanças pequenas), a skill `campanha-conexoes` (plugin **0.7.1**).
> **Plano do crawl4ai: gratuito até a skill estar validada** (decisão da dona, 20/10) — nenhuma tarefa depende do pago.

## Tarefas

- [x] 1.0 Catálogo de ofertas estruturado e as 3 ofertas — [01_task.md](01_task.md) · ✅ 20–21/10, review tratado ([01_task_review.md](01_task_review.md)) · ⚠️ não pontuar rodada real antes da 6.0 · `ob_offers_luby_upsert_v1_obsoleta` apagada pela dona em 21/10
- [x] 2.0 Estrutura da leitura do site, inerte — [02_task.md](02_task.md) · ✅ 21/10, review tratado ([02_task_review.md](02_task_review.md)) · inerte até a 5.0 · `ob_cx_site_claim_v1_obsoleta`/`_has_work_v1_obsoleta` apagadas pela dona em 21/10
- [x] 3.0 `ob-cx-site`: leitura e decisão da página inicial — [03_task.md](03_task.md) · ✅ 21/10, review tratado ([03_task_review.md](03_task_review.md)) · sem cron até a 5.0 · IA acima da meta de custo (decisão da dona) · rodada `6457647e` encerrada e sonda `ob-cx-probe-site` apagada em 21/10
- [x] 4.0 Aprofundamento dos bons alvos e o Markdown no Storage — [04_task.md](04_task.md) · ✅ 21/10, review tratado ([04_task_review.md](04_task_review.md)) · sem cron até a 5.0 · meta de US$ 0,05 no limite (alavancas: decisão da dona) · confirmar se aderência `baixa` conta no bom alvo final (`06_task.md`/`07_task.md`)
- [x] 5.0 Ligação à leitura dos perfis e à triagem — [05_task.md](05_task.md) · ✅ 21–22/10, review tratado ([05_task_review.md](05_task_review.md)) · cron `ob_cx_site_poll` no 35 · a triagem exige o "sim" com site a ler · piso de confiança do concorrente: decisão da dona · não rodar a skill 0.7.0 em rede real até a 8.0
- [x] 6.0 A nota e a mensagem usando o site — [06_task.md](06_task.md) · ✅ 22/10, review tratado ([06_task_review.md](06_task_review.md)) · vigentes: nota v6 (porte calculado no banco) + juiz v2, copy v3 + juiz v3, edge `ob-cx-ai` v9 · v3 × v5 foi empate: a escolha do prompt é medida na 9.0 · 5 rodadas de teste abertas e 7 mensagens de teste com primeiro nome: gesto da dona (SQL no [INTEGRACAO-site-6-0.md](INTEGRACAO-site-6-0.md))
- [x] 7.0 As seis colunas novas na planilha — [07_task.md](07_task.md) · ✅ 22/10, review tratado ([07_task_review.md](07_task_review.md)) · edge `ob-cx-sheet` v6 (as seis e o Porte só de leitura na volta) · ida e volta real pelo Google Sheets (`70d52cec` foi para `revisao1`) · as 3 planilhas na lixeira do Drive até a dona esvaziar · segue aberta com a dona: o piso de confiança do concorrente (a lista de quem saiu mostra a confiança da triagem)
- [x] 8.0 Skill e plugin 0.7.1, documentação e credenciais — [08_task.md](08_task.md) · ✅ 26/10, review tratado ([08_task_review.md](08_task_review.md)) · RPC `ob_cx_site_retomar` (`054`), os trechos do site na revisão 2 (`055` + edge `ob-cx-sheet` v7) · sessão real até a triagem (análise de teste `5ff0afc0` aberta em `triada`: encerrar com a dona) · **falta publicar**: commit (o `INDEX.md` por pedaço), push, PR do 0.7.1, merge pela dona e `/plugin marketplace update` · perguntas da dona para a 9.0 na [09_task.md](09_task.md)
- [ ] 9.0 Rodada de validação no plano gratuito — [09_task.md](09_task.md)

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
| 9.0 | todas | gasto real (créditos grátis + IA) na rede da dona |

## Decisões que estas tarefas não reabrem

Tomadas com a dona em 20/10 (PRD, rodadas Q1–Q25; techspec, perguntas de esclarecimento):

1. Um PRD com as duas partes; catálogo antes do site.
2. Só **concorrente** corta sozinho, e **só pela IA** (a tabela `public.competitors` não é usada). "Não é bom alvo" marca.
3. Decisão da home pelo **`typesafe/jev-router` sem `data_collection:"deny"`**, sem fallback; aprofundamento pelo
   **`anthropic/claude-sonnet-5.5` com `deny`**.
4. `robots.txt` pelo RFC 9309; 5xx/erro de rede → 2ª tentativa pelo provedor, senão **não lê**.
5. "Site" do cadastro que é vagas/Linktree/rastreio: raiz do domínio da própria empresa; de terceiros → sem site.
6. Aprofunda `bom alvo = sim` e `não` de confiança baixa; até 4 níveis e 20 páginas.
7. Resumo ligado a todas as ofertas ativas; Markdown guardado (bucket privado) enquanto o resumo vale (90 dias).
8. Leitura do site no mesmo "sim" da leitura dos perfis, custo somado ao mesmo teto.
9. A `038` não é aplicada: a regra "sinal é bônus, nunca exigência" vive no RF-18 e no prompt reescrito na 6.0.
10. Plano gratuito do crawl4ai até a validação; a meta de ≤ 30 min fica como ressalva medida.
11. **Decisão da home segue pelo `jev`** (dona, 21/10): o custo medido (mediana US$ 0,0177/empresa, meta US$ 0,01) é
    medido de novo na 9.0. **O Gemini Flash não é alternativa** — ele não funciona mais.
12. **Aprofundamento segue como está** (dona, 21/10): mediana ≈ US$ 0,049/empresa, sem as alavancas de custo da 4.0.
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
      proteção do RF-14** (item 13) entra aqui.
    - **6.0** — amostra paga de **~40 pessoas do piloto** com a oferta de legado, **até 3 ajustes** do prompt, **teto US$ 3**;
      metas que não fecharem viram **ressalva com número e a tarefa segue** (a dona decide na 9.0); **resumo de versão de
      oferta diferente gera o `deep` de novo para a oferta** (o "opcional" do m8); se a `ob-cx-ai` passar do teto do MCP,
      o deploy vai pela CLI rodada pela dona e só esse passo fica pendente.
    - **7.0** — a ida e volta no Google Sheets é feita **por um agente pelo conector do Google Drive**, com a planilha das
      poucas pessoas do teste, e o arquivo é **apagado** no fim.
    - **8.0** — a sessão real da skill (`claude -p`) **roda mesmo que a cota acabe** (sem cota = ressalva); no fim, push da
      branch, PR do plugin 0.7.1 e **merge autorizado pela dona** (o PR #16 já foi mergeado em 21/10).
17. **A 9.0 roda com o crédito que sobrar** do plano gratuito no mês (dona, 21/10): sem comprar crédito; a rodada lê o que
    couber e registra o resto como ressalva.
18. **Do review da 6.0** (coordenação, 22/10; a dona confirma ou troca): o **porte** é calculado no banco por uma função só (`ob_cx_porte_alcanca`): com a contagem de funcionários, o número decide; só com a faixa do LinkedIn, a que encosta ou atravessa o mínimo é "não dá para saber" (neutro). O **lastro da copy** sobre a empresa é o trecho de um gancho **ou** das evidências de `setor`/`vende`/`publico` da decisão.

## Matriz RF → tarefa

| RF | Tarefa | RF | Tarefa |
|---|---|---|---|
| RF-01…RF-04 catálogo estruturado e as 3 ofertas | 1.0 | RF-15 até 4 níveis, 20 páginas | 4.0 |
| RF-05 cadastro pela skill | 1.0 (RPC) + 8.0 (conversa) | RF-16 resumo por oferta + ganchos | 4.0 |
| RF-06 versão congelada na análise | 1.0 | RF-17 guardado; Markdown privado | 2.0 + 4.0 |
| RF-07 mesmo "sim", linha própria | 5.0 + 8.0 | RF-18 nota | 6.0 |
| RF-08 por empresa, 90 dias | 2.0 + 3.0 | RF-19 planilha | 7.0 |
| RF-09 decisão em campos fixos | 3.0 | RF-20 mensagem | 6.0 |
| RF-10 bom alvo geral | 3.0 | RF-21 "não é bom alvo" marca | 5.0 + 7.0 |
| RF-11 falha não é "não" | 3.0 | RF-22 custo antes e teto | 2.0 + 5.0 |
| RF-12 `robots.txt` | 3.0 | RF-23 conta e credencial | 8.0 |
| RF-13 concorrente corta | 3.0 (decide) + 5.0 (corta) | RF-24 falhas pela natureza | 3.0 |
| RF-14 quem aprofunda | 4.0 | RF-25 sonda | ✅ feita em 20/10 |
| | | RF-26 modelos | 3.0 + 4.0 |

## Convenções (as mesmas da feature de conexões)

- Tudo pelo Supabase MCP em `pbvjsixlqnuzcnqahbxu`; **`dry_run` antes de escrever** em produção; RPC nova com
  `p_dry_run boolean default true` como último parâmetro.
- Migração espelhada em `v2/implementacoes/conexoes/0NN_*.sql` (a numeração segue da `039`; a `038` fica como registro,
  não aplicada); edge em `edge-functions/<slug>/index.ts`; tudo no `INDEX.md`.
- Suíte SQL em arquivo, terminando em `raise exception` com o placar e `raise warning '[ARQUIVO md5 …]'`, conferida em
  `query_logs`. ⚠️ O `execute_sql` do MCP recusa bloco com `DELETE`; o `apply_migration` recusa `DROP`/`TRUNCATE`.
- Suíte Node no harness das `008/011/020` (`handler(req, now)` exportado, `fetch` falso que afirma o host) e mutantes.
- Logs e respostas **só com contadores** — nunca texto de página nem de perfil (LGPD).
- Segredo só em Edge Function Secret ou Vault; `CRAWL4AI_API_KEY` já existe.
- Toda fala da skill em pt-BR, pela `como-falar-com-usuario.md`: esconder a máquina, nunca esconder uma decisão.
- Autorização é por tarefa: cada uma é executada inteira com o "pode ir" dela e para no fim, à espera do próximo.

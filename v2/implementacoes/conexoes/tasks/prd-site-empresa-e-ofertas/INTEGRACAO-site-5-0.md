# Integração da 5.0 — a leitura do site ligada à etapa 5 e à triagem (21/10 23:07 – 22/10 14:39 UTC)

Registro da **5.6**: a rodada de teste até a triagem, o cron no minuto 35, o encadeamento, a purga ociosa e o que a medida
mudou no código (o `sem_tempo`, CX-135). As respostas da edge foram lidas em `net._http_response` **só em forma** (chaves,
contadores, códigos); nenhum texto de página passou pela conversa. Os números saem de `ob_cx_site_calls`, `ob_cx_sites`
(códigos da decisão, nunca os trechos), `ob_cx_site_jobs`, `ob_cx_events`, `cron.job_run_details` e `ob_cx_rounds.spent_usd`.
**O `pg_net` guarda as respostas por 6 h** (review m2): as de 23:35 e 00:35 (276070 e 276144) já tinham saído de
`net._http_response` quando o review conferiu — passado esse prazo, a prova da chamada fica em `function_edge_logs` (as duas:
POST 200, em 1.804 ms e 8.306 ms), e a do conteúdo, só no que foi registrado aqui na hora.

## Terreno

- Rodada **`aaadb23a-ae4d-47d2-80ff-689f8a32975e`**, conta `br` da Karime (`WFlzk3F2QFi2V9_nfDJyLA`), oferta **`agentes-de-ia` v1**
  (formato 2 — a de legado tem rodada do piloto e cortaria por `ja_abordado_nesta_oferta`), teto **US$ 3**, criada por
  `ob_cx_round_create` (simulada antes).
- **21 pessoas / 21 empresas**, copiadas da rodada `e57624d3` (a rede já lida no piloto — perfis e empresas no cache): 16
  empresas com site e **sem** leitura (sorteio por `md5(slug)`), MadeiraMadeira (leitura **invalidada** por `ob_cx_site_reler` para
  a prova da purga — abaixo), Stefanini e NextAge (concorrentes no cache) e Pipefy e Kev Seguros (`sim`, com resumo, no cache).
  Fixture como nas integrações anteriores: os itens inseridos à mão, a fase `listada` e o evento `rede_listada` (`fixture: true`).
- **O "sim" foi o de verdade:** a edge `ob-cx-enrich`, `start` simulado e depois gravado.

## O "sim" com tudo reaproveitado (CX-128, CX-129)

| Passo | Resultado |
|---|---|
| `ob_cx_enrich_plan` (antes do "sim") | perfis 21 reaproveitados, empresas 21 reaproveitadas, **Apify US$ 0**; `site`: `a_ler` 17, `reuso` 4, estimativa **US$ 1,479** (sem histórico de aprofundamento no cache, todas contadas como aprofundadas — `aprofundar_base: pior_caso`), `tempo_estimado_s` 468; **`total_pior_caso_usd` = US$ 1,479** (só o site), `cabe_no_teto` sim; `completo` **true** com `autorizado` false (nada em leitura ainda — CX-130) |
| `start` simulado (edge) | `pior_caso_usd` 1,479, `cabe_no_teto` true; as duas reservas `nada_a_fazer` com **`autoriza_site: true`** |
| `start` gravando (21/10 23:50:41) | **200 em 183 ms, `runs: []`** (nenhum run da Apify) — e o evento **`enriquecimento_autorizado` com `so_site: true`**, a fase `enriquecendo`; `pendencia` = **21 homes a criar**, `ob_cx_site_has_work()` verdadeiro, `ob_cx_enrich_has_work()` falso |
| A triagem logo depois | **recusada**: `enriquecimento_incompleto: 0 run(s) aberto(s), 0 pessoa(s) sem perfil, 0 empresa(s) a buscar, 21 leitura(s) de site pendente(s)` (CX-131) |

Sem a `045`, esse `start` voltaria `runs: []` com a rodada em `listada`, e a leitura do site nunca começaria.

## O cron `ob_cx_site_poll` no minuto 35 (CX-134)

`cron.job_run_details` do job 78 (`35 * * * *`, `select public.ob_cx_site_kick()`): **16 execuções** entre 21/10 23:35 e 22/10
14:35, todas `succeeded` (o registro de antes dizia "as quatro" — eram as quatro que **fizeram** algo; corrigido no review, m2):

| Run | Quando (UTC) | O que o kick fez |
|---|---|---|
| 225217 | 21/10 **23:35:00** | **Purga ociosa** (M2 da 4.0): fila vazia, `has_work` falso e os 20 objetos da MadeiraMadeira invalidada (o `reler` simulado e gravado às 23:08) na lista da purga → edge com `{"action":"poll","purga":true}` → resposta **276070**: 200 em 1.332 ms, `processados: 0`, **`purga: {apagados: 20, falhou: 0}`**, `kick: null`. Depois: 0 objetos dela, 79 no bucket, lista da purga vazia, worker solto |
| 225444 | 22/10 **00:35:00** | O 1º acordar depois do "sim": a claim **criou as 21 homes** (CX-127) e entregou 2; a 1ª IA voltou **402 do OpenRouter** em 549 ms (crédito esgotado — o incidente, abaixo) → o **disjuntor** parou o poll (276144: `parou_por: openrouter_sem_credito`, `o_que_fazer` dito, custo 0,5 crédito, a 2ª faixa devolveu a empresa dela **sem pagar**), a rodada parou com `site_configuracao` e a triagem passou a dizer "a leitura do site parou: site_configuracao" |
| 228360 | 22/10 **13:35:00** | No meio da cadeia (o poll de 13:34:02 estava em voo): nenhum poll novo começou nesse minuto — `worker_em_voo` |
| 228589 | 22/10 **14:35:00** | Os **3 últimos deeps**: poll 278269, 59,9 s, `aprofundados: 3`, `retentar: 0`, kick `sem_trabalho` — a fila esvaziou sem mão humana |

**As outras 12 (01:35 → 12:35), com a rodada parada pelo 402, não chamaram a edge**: `function_edge_logs` tem 11 POSTs da
`ob-cx-site` na janela inteira e **nenhum entre 00:36 e 13:33** — a parada não custa nada, provado ao vivo. O kick levou
0,26–0,40 s (0,04 s quando devolve `worker_em_voo`), sem ler o Vault quando não há trabalho.

O 35 cai num minuto ímpar do `ob_tick_linkedin` (`1-59/2` desde 21/10 17:33 UTC): o cron do site não divide API nem tabela com os
ticks e faz uma chamada por hora (CX-12, atualizado). Nas 15 execuções dos dias úteis os dois rodaram no mesmo minuto (início
com milissegundos de diferença), sem erro, e o tick não mudou de perfil (0,26–0,67 s; 13:35 e 14:35 mais longos com a fila viva).

## O incidente do OpenRouter e a retomada

O OpenRouter ficou **sem crédito** em 21/10, a partir de ~21:27 UTC — a conta inteira (o `gen-li-copy` do motor teve 17 passos
`failed` "LLM sem campo útil" entre ~21:27 e 22:59 UTC). A dona repôs o crédito em 22/10 e mandou continuar:

1. **`site_retomado`** gravado às 13:33:35 (evento 1962, ator `karime (pediu na conversa, 22/10)` — não existe RPC; Dívidas);
   `ob_cx_site_rodada_ativa` voltou a verdadeiro.
2. **Uma chamada de verificação**: `poll {round_id, limite: 1}` (278025): **200**, 19,0 s, 1 empresa lida (Forteam, concorrente),
   a IA **200** em 16,8 s por US$ 0,0127 (o 402 não voltou). O fim do poll chamou o kick e a cadeia seguiu.

## A cadeia (CX-127, CX-134) e o achado do `sem_tempo` (CX-135)

| Poll | Início | Duração | Processados | Lidos (com decisão) | Aprofundados | Custo | Fim |
|---|---|---|---|---|---|---|---|
| 278025 | 13:33:43 | 19,0 s | 1 | 1 | 0 | 0,0126 | kick → **chamado** |
| 278029 | 13:34:02 | 81,9 s | 3 | 1 | 0 | 0,0823 | chamado |
| 278039 | 13:35:26 | 87,2 s | 3 | 2 | 0 | 0,0843 | chamado |
| 278044 | 13:36:54 | 78,5 s | 4 | 2 | 0 | 0,0915 | chamado |
| 278050 | 13:38:14 | 59,2 s | 3 | 3 | 0 | — | chamado |
| 278056 | 13:39:15 | 65,5 s | 9 | 3 | 0 | — | chamado — **e 6 deeps devolvidos `sem_tempo` em ~3 s** |
| 278075 | 13:40:21 | 15,6 s | 1 | 0 | 1 | — | **`sem_trabalho`** — a cadeia parou com 6 deeps em recuo |
| 278098 | 13:45:57 (kick à mão, vencido o recuo) | 36,6 s | 6 | 0 | 3 | — | `sem_trabalho` — 3 deeps de novo devolvidos `sem_tempo` |
| 278269 | 14:35:00 (cron) | 59,9 s | 3 | 0 | 3 | 0,1072 | `sem_trabalho` (fila vazia) |

**O achado:** a faixa que termina uma home perto do limite pega o próximo job; se é um `deep`, ele só começa se a home dele
couber com mais duas vezes do ritmo antes do lote (`depoisHome`, 4.0) — senão volta `retentar/sem_tempo` **sem custo**. O
`apply` v6 tratava isso como devolução do provedor (**+1 devolução e 5 min de recuo**), e a faixa pegava o seguinte e o
devolvia também: **6 deeps em ~3 s** (13:39:54–57, `liberacoes` 1), o `has_work` dormiu, o kick disse `sem_trabalho` e a fila só
voltaria no cron da hora seguinte (o kick à mão às 13:45 repetiu: 3 deeps, `liberacoes` 2). Com a rede inteira (9.0), cada deep
gastaria uma devolução por poll até `falhou/provedor_indisponivel` — o diagnóstico errado. **Corrigido no mesmo dia:**
`045c` (`apply` v7: `sem_tempo` sem custo volta **sem recuo e sem contar**) e edge **v11** (a faixa **para** depois desse retorno;
o poll **sem nenhum progresso não encadeia**, `kick: "sem_progresso"`), com a `045` caso 13 e a `043` casos 81–82 + 2 mutantes
(contra a v10, caem exatamente 81 e 82). Os 3 deeps restantes foram lidos pelo **cron das 14:35 com a v11** num poll só, sem
devolução — o caminho novo do `sem_tempo` **não chegou a acontecer ao vivo** (a prova dele é das suítes). ⚠️ O review (M3)
mostrou que a `045c` deixava sem fim o `deep` que **nunca** cabe num poll: a `045d` (`apply` v8) e a edge **v12** separaram o tardio
(não conta) do `sem_tempo_no_inicio` (conta, recua e fecha `nao_cabe_no_poll`) e tiraram a guarda `sem_progresso` — ver o fim.

## As 21 empresas

| Situação | n | Empresas |
|---|---|---|
| **Reaproveitadas** (sem custo, `feito/reaproveitado`) | 4 | NextAge e Stefanini (concorrentes), Pipefy e Kev Seguros (`sim`, com resumo) |
| `lido` **com decisão** | 12 | 5 **concorrentes** novas (`servicos_de_ti`, motivo `concorrente`, alta: AgWorks, EXL, Forteam, Grupo Regazzo, Tavant); **7 `sim`** — 6 `setor_da_oferta` (CMSW, HighLevel, Marqeta, Reaver, Vantage Circle, VertoFX) e 1 `pouca_informacao` de confiança baixa (Up2Sales) |
| `lido` **sem decisão** (`decisao_indisponivel`, 7 dias) | 4 | befunded, Confidential Careers, Grupo Tecer, MadeiraMadeira (a relida — antes `sim`/`pouca_informacao`) |
| `nao_e_o_site` | 1 | Good Sales AI (o cadastro leva a outro domínio, `redireciona_outro_dominio`) |

- **Aprofundamento:** os 7 `sim` lidos → **7 deeps feitos** (17–19 páginas por lote + a home; a Reaver com 1 página — o site é de
  uma página); ganchos 1–4 por empresa. Nenhum "não" fora dos concorrentes ⇒ a **rede de proteção do RF-14** (`não` de potencial
  cliente) **não apareceu ao vivo** (0 casos; provada na `042` caso 06, `045` casos 09–10 e `043` 80).
- **⚠️ `saida_cortada`: 10 de 24 chamadas da IA da home** (42%) bateram no `max_tokens` de 5.000 — o jev mandou **23 de 24** para
  `google/gemini-3.8-flash` (na releitura da 3.0, para `meta/muse-spark-1.2`), cujo raciocínio come a saída; 4 empresas ficaram
  **sem decisão** (2 delas com as duas chamadas pagas: US$ 0,047 e 0,044). Na 3.5 foram 0 de 17. Achado para a calibração da 9.0
  (Dívidas): é a configuração da 3.0 (`MAX_TOKENS_IA`), não a 5.0.

## A triagem (CX-131, CX-132)

Simulada e depois **gravada** (22/10 14:38): `fase` `triada`, **21 triados, 7 cortados — todos `empresa_concorrente`** (status
`suprimido`, `motivo_detalhe = {fonte: "site", lido_em}` igual ao `lido_em` da leitura que decidiu — desde o review (`047b`,
m5) também a `confianca` da decisão; as 7 daqui eram `alta` —, texto legível **"Empresa concorrente da Luby (pelo site dela)"**),
**14 aprovados**; `site: {concorrentes: 7, nao_e_bom_alvo: 0}` (não houve "não" fora dos
concorrentes — o "não é bom alvo" marcando sem cortar está provado na `013` caso 19); nenhum outro corte novo (`por_motivo` só
`empresa_concorrente`); nenhuma pessoa tinha lead.

## Custo e tempo

| Fonte | Chamadas | Créditos | US$ |
|---|---|---|---|
| `crawl4ai_scrape` (homes, homes do deep) | 25 (25 ok) | 11,00 | 0,0114 |
| `crawl4ai_batch` (lotes do deep) | 9 (9 ok) | 57,75 | 0,0578 |
| `openrouter_site_home` (jev) | 24 (13 ok; 10 `saida_cortada`; 1 = o 402) | — | **0,3844** |
| `openrouter_site_deep` (Sonnet 5.5) | 7 (7 ok) | — | **0,2343** |
| **Total** | 65 | **68,75** | **US$ 0,6879** (= `spent_usd` = a soma de `ob_cx_site_calls`) |

- **Apify US$ 0** (tudo reaproveitado). Dentro do autorizado (créditos grátis + até ~US$ 2 de IA).
- IA da home: mediana **US$ 0,0182 por empresa** (chamada que valeu: mediana 0,0127, máx. 0,0237) — acima da meta de 0,01 (decisão
  11 da dona: segue o jev). Aprofundamento: **US$ 0,0425–0,0474** por empresa em 6 de 7 (a meta é 0,05 ✅; a Reaver, 1 página,
  0,0203).
- **Tempo:** 17 homes e 1 deep em ~7 min de cadeia (13:33:43–13:40:37), 6 deeps depois em dois polls (o kick à mão e o cron) — sem
  a parada do `sem_tempo`, ~10 min. A espera entre o "sim" e a 1ª leitura foi a do cron (aqui também a do crédito).

## A rodada encerrada e "nada vivo mudou"

- **Rodada encerrada** às 14:39 UTC (fase `abortada`, `aborted_reason`, evento `rodada_abortada`, ator `karime (pediu na conversa,
  22/10)`). Depois: `has_work` falso, worker solto, lista da purga vazia, 198 objetos no bucket (os resumos válidos).
- **A foto** (as fórmulas do `INTEGRACAO-site-4-0.md` § 5, com o escopo "fora do prefixo `ob_cx_`"), antes (21/10 23:07:54) ×
  depois (22/10 14:39:33):

| | Antes | Depois |
|---|---|---|
| funções fora de `ob_cx_` sem o `ob_tick` | `399:8e1ae0d6…` | `399:c4335374…` — **só `ob_stop_on_reply` mudou** (xmin depois da `047`, fora de `schema_migrations`: não é desta tarefa — nenhuma migration dela o cita; é a outra frente ou o SQL Editor) |
| `ob_tick` | `066a986c…` | `066a986c…` |
| crons (sem o novo) | `50:4d58b1c7…` | `50:4d58b1c7…` — e o 51º é o `ob_cx_site_poll` |
| prompts · configs · policies · buckets · constraints · gatilhos | `8e73679e…` · `5e2e39ca…` · `ce45a760…` · `36e45055…` · `f36ee3a2…` · `3de59c84…` | iguais |
| funções `ob_cx_` | 107 | 109 (as 2 novas); as 11 mudadas provadas pela troca reversa |

- **Prova reversa** (as 11 da `045`/`045b`/`047`, e o `apply` de novo na `045c`): desfazer as trocas no corpo publicado devolve o md5
  de antes em todas — `has_work` `fdf8a987…`, `claim` `312cbd67…`, `plan` do site `7ac4d2b0…`, `decisao_erro` `dd14ec87…`, `apply`
  `ed087b8e…` (e da v7 para a v6, `7a863a32…`), `enrich_plan` `b7ec5bfc…`, `enrich_has_work` `4c7b8593…`, `enrich_reserve`
  `b9dd8da6…`, `screen` `53c04f71…`, `verdicts` `bf725cdd…`, `motivo_legivel` `640566a5…`.

## Depois do review (22/10, 15:30–16:15 UTC) — o que mudou e onde está provado

O review ([`05_task_review.md`](05_task_review.md), MUDANÇAS SOLICITADAS) achou três buracos na promessa "a triagem espera os
sites e a fila anda sozinha" (M1–M3) e cinco menores. O tratamento está na seção "Tratamento" do review; o resumo:

- **Banco:** [`045d`](../../045d_ob_cx_site_review_5_0.sql) (`ob_cx_site_v5e_review`, 15:30:49 UTC) e
  [`047b`](../../047b_ob_cx_screen_review_5_0.sql) (`ob_cx_site_v5f_triagem_review`, 15:32:03), md5 de `schema_migrations` =
  arquivo; 8 funções vivas da feature mudaram, as 8 com a prova reversa por md5 **no banco** (desfazer as trocas no `prosrc`
  publicado devolve o md5 de antes).
- **Edge `ob-cx-site` v12** (15:42 UTC, 112.243 bytes, `b6ff37de…`, publicado = arquivo, `verify_jwt=false`).
- **Nenhuma rodada nova ao vivo.** As correções foram provadas nas suítes (abaixo); o cenário do revisor para o M3 (o `deep` 1º e
  único do poll, `Crawl-delay` 20 s e o `robots.txt` em 16 s) é o caso **83** da `043`, rodado contra o `index.ts` publicado.
- **Produção depois:** 0 rodadas abertas, `ob_cx_site_has_work()` e `ob_cx_enrich_has_work()` falsos, os 4 crons `ob_cx_*`
  como antes (o `ob_cx_site_poll` segue em `35 * * * *`, só o kick). Atributos das 8 funções (definer, `search_path`,
  `lock_timeout`, ACL) iguais aos de antes.

# Integração da 4.0 — o aprofundamento na rede da dona (21/10/2026, 10:38–11:12 UTC)

Registro da **4.4**: 5 empresas reais aprofundadas pela edge publicada (`ob-cx-site` **v7** `2bb2757f…` na 1ª parte, **v8**
`d1ba54a4…` depois — publicado = arquivo nas duas, conferido por bytes no `get_edge_function`) e, depois do review, **a v9** (o
tratamento: a purga sem trabalho ao vivo e **uma leitura nova** medida — seção "Depois do review", no fim), chamada por `net.http_post` com o
`LI_PUSH_SECRET` lido do Vault dentro do SQL. As respostas foram lidas em `net._http_response` **só em forma** (504–545 bytes, só
chaves de contador — nenhum texto de página); os números saem de `ob_cx_site_calls`, `ob_cx_sites` e de `storage.objects` (contagem,
tamanho, `mimetype` — **nenhum objeto foi aberto**). Os textos curtos do resumo (fato, trecho, motivo) foram lidos no banco para julgar a
qualidade — são trechos de página pública de empresa, não texto de página inteira.

**Terreno:** a rodada de teste **`6457647e`** da 3.0 (ainda aberta; a dona decide o abort — não foi tocada fora da fila do site).
O `deep` dessas empresas tinha fechado na 3.0 como `falhou/deep_so_na_tarefa_4_0`; a home de cada uma foi relida por
**`ob_cx_site_reler`** (simulada antes, depois gravada), e o `apply` v5 (`044c`) **reabriu o `deep` terminado** (o caminho novo
do CX-120, provado ao vivo). Nenhum cron, nenhuma campanha, nenhuma outra edge.

## Os polls

| Poll (`request_id`) | Edge | O que fez | Duração | Purga |
|---|---|---|---|---|
| 270724 (`limite` 4) | v7 | 3 homes relidas (MadeiraMadeira, Kev, Sicoob); os 3 `deep` reabertos; kick → encadeou | 56 s | 0 |
| 270725 (kick) | v7 | `deep` da Kev e da MadeiraMadeira; a Sicoob pagou a home (0,25 crédito) e voltou `sem_tempo` (sem vez do ritmo para o lote); home da Softplan | 59 s | 0 |
| 270726 (kick) | v7 | `deep` da Softplan; kick `sem_trabalho` | 15 s | 0 |
| — | **v8** | publicada com os 3 ajustes que a medida pediu (abaixo) | | |
| 270761 | v8 | `deep` da Sicoob (2ª tentativa); home da Sisprime relida; o `deep` dela **voltou sem custo** (`liberacoes` 1 — a guarda nova: sem vez para o lote, a home não é paga) | 52 s | 0 |
| 270765 | v8 | `deep` da Sisprime; **Kev relida e reaprofundada na v8**; a purga apagou os **20** objetos da leitura anterior da Kev | 51 s | **20** |

## Por empresa

| Empresa | Edge | Páginas (por nível) | Créditos | Sonnet (entrada / saída) | US$ resumo | **US$ total** | Ganchos com URL | Aderências afirmadas | Objetos (bytes) |
|---|---|---|---|---|---|---|---|---|---|
| Kev Seguros | v7 | 20 (1 + 17 + 2) | 11,25 | 17.340 / 734 | 0,0421 | **0,0534** ❌ | 4 (um com número fora do trecho — abaixo) | IA média | 20 (60 KB) — **apagados** pela releitura |
| MadeiraMadeira | v7 | 20 (1 + 18 + 1) | 9,75 | 19.865 / 737 | 0,0471 | **0,0569** ❌ | 4 | IA média | 20 (131 KB) |
| Softplan | v7 | 20 (1 + 19) | 9,75 | 18.640 / 1.018 | 0,0475 | **0,0573** ❌ | 4 | IA média, legado média | 20 (108 KB) |
| Sicoob Crediceripa | v8 | 19 (1 + 18) | 9,50 (0,25 da 1ª tentativa) | 13.838 / 744 | 0,0352 | **0,0447** ✅ | 4 | nenhuma | 19 (73 KB) |
| Sisprime | v8 | 20 (1 + 18 + 1) | 10,00 (robots pelo provedor) | 16.040 / 854 | 0,0407 | **0,0507** ❌ (1% acima) | 4 | nenhuma | 20 (110 KB) |
| Kev Seguros | v8 | 20 (1 + 17 + 2) | 5,50 — **do arquivo do provedor** (os 2 lotes em 41 e 187 ms, 19 páginas por 5,25; a v7 leu as mesmas 19 em 3,1 e 5,0 s por 11,00) | 14.895 / 902 | 0,0389 | 0,0444 **servida do arquivo** — **≈ 0,050 em leitura nova** (11,25 créditos) | 3 (**1 descartado**: número fora do trecho) | staff média | 20 (60 KB) |

**Contra as metas** (corrigido no review — M4): ≥ 2 ganchos com URL por empresa ✅ (3–4 em todas); **nenhum gancho sem URL gravado** ✅
(o validador do banco recusaria; 0 descartados por URL); **≤ 25 créditos** ✅ (5,5–11,25); **≤ US$ 0,05 ❌, não cumprido com folga.**
Na v7, 0,053–0,057 nas três. Na v8, **contando só leitura nova** (a página servida do arquivo do provedor custa metade e não é
medida — a Kev da v8 saiu dele, meia hora depois da leitura da v7): **1 de 3 dentro** — Sicoob 0,0447 ✅, Kev ≈ 0,050 (no limite),
Sisprime 0,0507 ❌ —, **mediana ≈ 0,050, no limite**. O relatório anterior dizia "2 de 3 dentro" somando a Kev do arquivo: estava
errado. E o **pior caso não foi medido**: 2 chamadas do Sonnet (a 1ª sem lastro, cortada ou ilegível) ≈ **US$ 0,08–0,09** por
empresa; o `retentar` refaz a leitura inteira. A medida da v9 em leitura nova está abaixo. O raciocínio do Sonnet saiu **0 token**
(`reasoning: low`, `exclude`); o custo é **~80% entrada**. Tempo do `deep`: 15–52 s (lote 0,2–27 s — a Sicoob é a lenta, como na
sonda; Sonnet 5–6,5 s). Nenhum nível 4 foi necessário (as homes tinham links suficientes).

**Storage:** **99 objetos** `text/markdown` em 5 prefixos `<slug>/<lido_em>/` (a Sicoob na chave com `!` no lugar de `%`), maior
arquivo **21.291 bytes** (da Sicoob; o relatório dizia 20,5 KB); ao fim, **`ob_cx_site_purga_lista()` vazia e 0 objeto sem registro**
em `ob_cx_sites`. A releitura da Kev provou "a releitura substitui": o cache foi invalidado, a home relida zerou o prefixo, o `deep`
novo subiu os 20 dele (11:11:41) e a purga, no `finally` do **mesmo** poll — **depois** do upload, não antes como dizia o relatório —,
apagou os 20 objetos da leitura anterior (`purga: {apagados: 20, falhou: 0}`). O resultado é o mesmo; a ordem é essa.

**Total:** US$ **0,419** (IA da home 0,109 — 6 releituras, 7 chamadas, uma `saida_cortada` da Kev recuperada na 2ª —, IA do resumo
0,2515, **57,75 créditos**); `spent_usd` da rodada 0,6097 → 1,0287. Eventos: 6 `site_lido`, 6 `site_aprofundado`, 2 `site_retentar`,
3 `site_releitura_pedida`. Ao fim: worker livre, zero job aberto, zero presumido, `has_work` falso. ⚠️ O `creditos_saldo` da resposta
(o `x-c4-balance`) **não fecha com os créditos gravados** quando a última chamada do poll é um lote: o cabeçalho do `/scrape/batch`
chega **antes** de as páginas serem cobradas (é stream) — o registro vale pelas linhas e pelo resumo do lote.

## O que a medida mudou (v7 → v8)

1. **Número fora do trecho (RF-20).** O gancho da Kev "**Mais de 21 milhões** de apólices emitidas pela plataforma…" veio com o
   trecho "de apólices emitidas pela plataforma tecnológica da Kev em 5 anos" — sem o 21: a conferência olhava o trecho, não o fato.
   Na v8, **todo número do fato tem de estar no trecho** dele, e todo número do motivo numa evidência da oferta (`numerosNoTrecho`);
   na releitura da Kev pela v8, 1 gancho foi descartado por isso.
2. **Custo.** Com 32 mil caracteres de página, 17–20 mil tokens de entrada (US$ 0,042–0,047 só de resumo). `TEXTO_DEEP_MAX` caiu para
   **24 mil**: 13,8–16 mil tokens, US$ 0,035–0,041.
3. **Tempo.** A Sicoob pagou a home do `deep` e não teve vez do ritmo (10/min, compartilhado pelas duas faixas) para o lote antes do
   prazo da leitura: tentativa paga perdida. Na v8, a home do `deep` **só é paga se, depois da vez dela, couberem mais duas vezes do
   ritmo** (`depoisHome`); senão o job volta **sem custo** — provado ao vivo na Sisprime (poll 270761).

## Comparação com a sonda (estágio C, Sonnet 5.5)

| Empresa | Sonda (20/10): legado / IA / staff | Agora | Ganchos (sonda → agora) |
|---|---|---|---|
| Kev Seguros | média / alta / média | v7: — / média / —; v8: — / — / média | 4 → 4 (v7), 3 (v8) |
| Sicoob Crediceripa | baixa / média / baixa ("a tecnologia é definida pelo Centro Cooperativo") | — / — / — | 4 → 4 |
| Softplan | média / alta / média | média / média / — | 4 → 4 |

(— = "não dá para saber".) **O resumo da construção é bem mais conservador que o da sonda:** 4 aderências afirmadas em 15 (5
empresas × 3 ofertas), contra 9 de 9 na sonda. É o efeito pedido pelo prompt ("falta de informação é `nao_da_para_saber`, nunca
`nenhuma` nem `baixa`") e pela regra do banco (aderência só com motivo **e** evidência conferida) — nenhum "não" por ausência. Também
houve variação entre execuções (a Kev: IA média na v7, staff média na v8). Os ganchos ficaram tão bons quanto os da sonda: fatos
verificáveis da empresa, todos com URL de página lida.

## Leitura texto a texto (os trechos curtos do resumo)

- **Nenhum nome de pessoa** em fato, motivo ou trecho; nenhuma URL de página de equipe (o validador recusaria).
- **Ganchos bons** (exemplos): Kev — faturamento de R$ 2,6 bilhões em 2025, três frentes (Ramos Gerais, Previdência, Capitalização),
  white label com tecnologia própria; MadeiraMadeira — 58 Guide Shops, app com cashback, assistente virtual 24h; Softplan — linha de
  IA para o setor público (Iris), clientes em todos os estados + Argentina, Colômbia e Peru, SAJ em seis tribunais; Sicoob — 32
  cidades, fundada em 1995, autorização do Banco Central em 2013; Sisprime — 60 mil cooperados e 47 agências, líder em rating.
- **Defeitos que ficam como dívida** (README): o fato é paráfrase e só o **número** é conferido — "iniciou operações em 1996 **em
  Itaí/SP**" (a cidade veio do cadastro, não do trecho); trecho de **menu** ainda passa ("Open Finance", 12 caracteres); o **motivo**
  livre ainda deduz ("o volume de atendimento **sugere** fila repetitiva", "o que **sugere** plataformas de longa data").
  *Na v9 (review, M3):* o fato confere também a **grandeza** do número e as **palavras com maiúscula** (o "em Itaí/SP" cairia); o
  adjetivo continua sem conferência — por isso a 6.0 usa o **trecho** como lastro, nunca o fato (`06_task.md`).

## Depois do review (v9 — 21/10, 12:35–12:39 UTC)

O tratamento do review (`04_task_review.md`, "Tratamento") publicou a **v9** (`1f651c4c…`, 109.195 bytes, publicado = arquivo por bytes
no `get_edge_function`) e aplicou a `044d` (o kick que purga, o validador v2, a página de equipe mais larga) e a `044e` (abaixo).
Tudo na rodada de teste `6457647e`, pelo caminho de sempre (`ob_cx_site_reler` simulado antes, `ob_cx_site_kick`), respostas lidas
só em forma.

**1. A Sisprime saiu do contrato e o resumo dela foi retirado (`044e`).** A página de equipe mais larga (m2) inclui
**governança** — e o resumo da Sisprime da v8 citava `/governanca` entre as 20 páginas lidas (nenhum gancho nem evidência dela).
O CHECK do resumo é conferido em **todo** update da linha: o `ob_cx_site_reler` da Sisprime voltou **`23514
ob_cx_sites_resumo_conteudo_check`** e não gravou nada. A `044e` (só dado, `73e51c82…` = arquivo) tirou da linha o resumo que não
passa no validador atual (1 linha: resumo, prefixo, modelo e `aprofundado_em` nulos; a decisão da home fica). Lição registrada:
apertar um validador que um CHECK chama exige limpar as linhas que ele passa a recusar.

**2. A purga sem trabalho, ao vivo (M2).** Com a fila vazia (`has_work` falso) e os 20 objetos da Sisprime sem registro,
**`ob_cx_site_kick()` → `{"chamado": true, "purga": true, "request_id": 271320}`**; a edge respondeu 200 em **966 ms**, 482 bytes,
só contadores: `processados: 0`, **`purga: {apagados: 20, falhou: 0}`**, `kick: null` (não encadeou), custo zero. Depois: **0** objetos
da Sisprime, **79** no bucket, `ob_cx_site_purga_lista` vazia, worker solto.

**3. Uma leitura nova, medida (M4).** A doc do provedor (`crawl4ai.com/llms.txt`, `/v1/prices`) diz que **o `/scrape` não tem
parâmetro de "sem cache"** (o `fresh` é só do `/serp`): a página que já está no arquivo compartilhado sai pela metade do preço
(0,25 crédito), e o único caminho sempre novo é `engine: "browser-light"`/`"browser"` — mais lento e cobrado pelo motor que servir
(1× a 2×; 4× no pior). Por isso a medida foi feita numa empresa **cujas páginas internas nunca tinham sido lidas** — a **Pipefy**
(home `sim` da 3.0, nunca aprofundada) — pelo `ob_cx_site_reler` + kick (poll **271321**, 26,6 s, 200, 507 bytes):

| Chamada | Créditos | US$ | Tempo | Observação |
|---|---|---|---|---|
| home (job da home) | 0,25 | 0,00025 | 148 ms | do arquivo (lida na 3.0) |
| IA da home (jev → `meta/muse-spark-1.2`) | — | 0,0123 | 10,0 s | 4.138 / 2.729 tokens (2.312 de raciocínio) |
| home do `deep` | 0,25 | 0,00025 | 49 ms | do arquivo (a home de segundos antes) |
| lote, 19 páginas | **10,50** | 0,0105 | 3,0 s | **leitura nova**: 17 × 0,5 + 2 × 1,0 (2 páginas pelo navegador) |
| Sonnet do resumo | — | **0,0373** | 6,0 s | 14.079 / 918 tokens, 0 de raciocínio |

**Custo do aprofundamento em leitura nova: US$ 0,0481** (0,0484 com a home do deep nova) — dentro da meta, sem folga. Com os
números corrigidos, em leitura nova: **Sicoob 0,0447 ✅, Pipefy 0,0484 ✅, Kev ≈ 0,050 (no limite), Sisprime 0,0507 ❌ — mediana
≈ 0,049, 2 de 4 abaixo**. O pior caso (2 chamadas do Sonnet) segue não medido (≈ 0,08–0,09). Gasto deste passo: US$ 0,0496 de IA +
11 créditos (≈ US$ 0,061; `spent_usd` 1,0287 → 1,0895).

O resumo da Pipefy pela v9: 20 páginas (1 + 19; **nenhuma de blog, notícias ou equipe** — `/about-us/`, `/platform/`, `/products`,
`/careers/`, `/customers/`, `/success-story/`, `/ai-agents/`…), **2 ganchos com URL** (o reconhecimento do Gartner e a nota 4,7/5 com
94% de recomendação — fatos em português sobre trechos em inglês: é exatamente por isso que o lastro da copy é o trecho), **2
ganchos descartados** pela conferência (o motivo exato não fica — a resposta crua não é guardada), `descartados.aderencias` 0;
aderência: agentes de IA **`nenhuma`** (a Pipefy vende agentes de IA — é do ramo), modernização `baixa`, staff `null`. 20 objetos
(215 KB) sob o prefixo da leitura; ao fim, **99 objetos** no bucket, lista da purga vazia, `has_work` falso, worker solto. Os logs da
edge no intervalo: só as duas linhas `ob-cx-site: poll {…}` com contadores (500 e 525 caracteres).

**4. As alavancas de custo (para a dona escolher — Dívidas do README):**

| Alavanca | Estimativa por empresa | Efeito colateral |
|---|---|---|
| **Cache de prompt** do prefixo fixo (instruções ≈ 2,8 mil + catálogo ≈ 6 mil caracteres ≈ 2,3 mil tokens; `cache_control` repassado pelo OpenRouter ao Anthropic) | **−US$ 0,004** (a leitura do cache custa 0,1× a entrada; +25% na 1ª de cada 5 min) — a medir | nenhum no texto; depende do provedor que o roteamento escolher com `deny` + `require_parameters` |
| `TEXTO_DEEP_MAX` 24 → **20 mil** caracteres | **−US$ 0,002** (≈ 1,1 mil tokens de entrada) | menos texto por página → menos evidência |
| **Menos páginas** (20 → 12 no nível 2) | **−US$ 0,004** em leitura nova (8 × 0,5 crédito); a IA não muda (o texto já está no teto) | menos cobertura (o RF-15 diz "até 20") |
| Saída menor (2–3 ganchos, 1–2 evidências) | **−US$ 0,002 a 0,003** | prompt novo (`ob_cx_site_deep_v2`) |

As duas primeiras juntas levam a mediana a **≈ US$ 0,043**. Nenhuma foi aplicada: é decisão de custo × cobertura da dona.

**5. A foto "nada vivo mudou" — agora com a fórmula** (m10; `scratchpad` → registrada aqui e no README). Antes (11:56) e depois
(12:39), iguais: **480** funções fora do prefixo `ob_cx_site_` `c1001a4c…`, crons **`50:08f6879d…`**, prompts fora do prefixo
`5f3bc74d…`, configs `cd49cc85…`, policies `ce45a760…`, buckets `36e45055…`; o prefixo do site com **32** funções (a `044d` só
trocou corpos). As fórmulas (a das funções e a dos crons são as da foto de antes do review — reproduzem os mesmos md5):

```sql
-- funcoes fora do prefixo
select md5(string_agg(p.oid::regprocedure::text || ':' || md5(p.prosrc) || ':' || coalesce(array_to_string(p.proconfig, ','), '')
       || ':' || p.prosecdef || ':' || coalesce(p.proacl::text, ''), '|' order by p.oid::regprocedure::text))
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname not like 'ob\_cx\_site\_%';
-- crons
select count(*) || ':' || md5(string_agg(jobname || '|' || schedule || '|' || command || '|' || active, '#' order by jobid)) from cron.job;
-- prompts e configs fora do prefixo
select md5(string_agg(p.id || ':' || md5(p.prompt), '|' order by p.id)) from public.prompts p where p.id not like 'ob\_cx\_site\_%';
select md5(string_agg(c.prompt_id || ':' || c.llm_model || ':' || coalesce(c.temperature::text, '') || ':' || c.active, '|'
       order by c.prompt_id, c.llm_model)) from public.prompt_configs c where c.prompt_id not like 'ob\_cx\_site\_%';
-- policies e buckets
select md5(coalesce(string_agg(pl.schemaname || '.' || pl.tablename || ':' || pl.policyname || ':' || coalesce(pl.qual, '') || ':'
       || coalesce(pl.with_check, ''), '|' order by pl.schemaname, pl.tablename, pl.policyname), '')) from pg_policies pl;
select md5(string_agg(b.id || ':' || b.public || ':' || coalesce(b.file_size_limit::text, '') || ':'
       || coalesce(array_to_string(b.allowed_mime_types, ','), ''), '|' order by b.id)) from storage.buckets b;
```

A rodada `6457647e` ficou aberta até o fim da 4.0 (encerrada em 21/10, a pedido da dona): zero job aberto, `has_work` falso, worker livre, nenhum presumido.

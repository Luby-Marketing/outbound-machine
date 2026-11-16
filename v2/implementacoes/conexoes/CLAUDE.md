# CLAUDE.md — `conexoes/` (Campanha a partir das conexões de 1º grau)

Guia para o Claude Code **nesta pasta**. As regras do repo inteiro estão no
[`CLAUDE.md`](../../../CLAUDE.md) da raiz; aqui só o que é específico desta feature.

## O que esta pasta é

**Uma feature, de ponta a ponta** — plano e implementação no mesmo lugar, como
[`../engajamento/`](../engajamento/CLAUDE.md), que é o modelo a copiar.

A feature: o comando **`/gerar-campanha-conexoes`** lê a rede de 1º grau de uma conta conectada, enriquece
pessoa e empresa **sem usar a sessão de ninguém**, pontua cada conexão contra **uma oferta** do catálogo,
entrega uma planilha para o dono da rede revisar, escreve o copy individual **na voz dele**, devolve a planilha
para ele ler tudo e só então cria a campanha no motor `ob_*` e dispara pelo LinkedIn.

| Caminho | O que é |
|---|---|
| [`tasks/prd-campanha-conexoes/prd.md`](tasks/prd-campanha-conexoes/prd.md) | **O PRD** — RF-01…RF-34, escopo e fora de escopo. Numeração **própria**, independente dos RF da rotina de engajamento |
| `create_prd.md` · `create_techspec.md` · `create_tasks.md` · `execute_*.md` | Os prompts que produzem e executam a feature (genéricos, copiados de `engajamento/`) |
| [`edge-functions/ob-cx-list/index.ts`](edge-functions/ob-cx-list/index.ts) | A edge da **listagem da rede** (2.0) — snapshot do que está publicado (v3) |
| [`edge-functions/ob-cx-enrich/index.ts`](edge-functions/ob-cx-enrich/index.ts) | A edge do **enriquecimento sem sessão** (3.0) — `plan`/`start`/`poll`/`cancel` na Apify; snapshot do publicado (**v2**, republicada em 15/10 com o review; md5 `d9a0d35c…`, conferido pela CLI) |
| [`edge-functions/ob-cx-ai/index.ts`](edge-functions/ob-cx-ai/index.ts) | A edge da IA — `score` (5.0), **`voice`** e **`copy`** (6.0); snapshot do publicado (**v9**, a 6.0 de `prd-site-empresa-e-ofertas` com o review: o ponteiro `ob_cx_prompts_vigentes` com o prefixo do uso, o site na barreira pelo `paraLastro` — só o trecho, sem a URL —, a copy pelo `paraCopy`, o juiz da copy estruturado, `fato_datado`, `codigo_na_frase` e os prompts no lote; md5 `508e0069…`, **106.873 bytes**, versão 13 da plataforma, conferido pelo `get_edge_function`; ~11 KB do teto do MCP) |
| [`edge-functions/ob-cx-sheet/index.ts`](edge-functions/ob-cx-sheet/index.ts) | A edge das **planilhas** — `export`/`create-upload`/`import`/`purge`, fases `revisao1` (5.0) e **`revisao2`** (6.0); snapshot do publicado (**v7**, a 8.0 de `prd-site-empresa-e-ofertas`: na revisão 2, ao lado das mensagens, a coluna "Trechos do site (para conferir a mensagem)"; as seis colunas do site, o Porte e os trechos só de leitura — a volta não os manda ao banco e devolve `colunas_so_leitura`; md5 `f2814117…`, 34.795 bytes, versão 11 da plataforma, publicada pelo MCP em 26/10) |
| [`edge-functions/ob-cx-site/index.ts`](edge-functions/ob-cx-site/index.ts) | A edge da **leitura do site** (`prd-site-empresa-e-ofertas`, 3.0 e 4.0) — `poll` (a home: endereço, `robots.txt` pelo RFC 9309, leitura no crawl4ai, decisão no jev-router com a conferência de evidência em todos os níveis; o **deep**: até 20 páginas em 4 níveis por `/scrape/batch`, o resumo por oferta no Sonnet 5.5 com `deny`, ganchos com URL, o Markdown no bucket `cx-sites` e a purga — inclusive **só a purga**, `purga: true`, quando o kick a chama sem trabalho) e `cancel`; snapshot do publicado (**v12**, o review da 5.0 — a rede de proteção do RF-14, o `sem_tempo` que para a faixa e o `sem_tempo_no_inicio` de quem nunca caberia num poll —, md5 `b6ff37de…`, **112.243 bytes** — ~7 KB do teto do `deploy_edge_function`; o caminho da CLI está nas Dívidas do README —, conferido pelo `get_edge_function`); de 21/10 a 27/10 o cron **`ob_cx_site_poll`** (`35 * * * *`) a chamava pelo kick. **Desde a 9.8 (27/10, com o "sim" da dona) o publicado é o stub 410** (este arquivo = [`stub-410.ts`](edge-functions/ob-cx-site/stub-410.ts), md5 `7fe7d348…`, versão 15 da plataforma) e o cron saiu ([`056e`](056e_ob_cx_site_sem_cron.sql)); a v12 fica em [`v12-nuvem.ts`](edge-functions/ob-cx-site/v12-nuvem.ts) e o código vivo da leitura é o do leitor local, no plugin |
| [`edge-functions/ob-cx-site-local/index.ts`](edge-functions/ob-cx-site-local/index.ts) | A **edge fina do leitor local** (9.0 de `prd-site-empresa-e-ofertas`): `claim` (uma rodada), `apply`, `release`, `insumos`, `pendencia` e `purga`, atrás do header `x-cx-site-local` com o segredo próprio `CX_SITE_LOCAL_SECRET` (Vault, conferido no banco); só repassa, log só com contadores. Snapshot do publicado (**v2**, md5 `1de75965…`, conferido pela CLI) |
| [`edge-functions/ob-cx-probe-apify/index.ts`](edge-functions/ob-cx-probe-apify/index.ts) | A **sonda temporária da 3.1** — desativada em 15/10 e **apagada pela dona em 21/10** (a v2 só respondia 410); a v1 das provas (preço, ligação pessoa → empresa, teto mínimo) fica em [`sonda-v1.ts`](edge-functions/ob-cx-probe-apify/sonda-v1.ts) — o arquivo fica como registro |
| [`PILOTO-conexoes.md`](PILOTO-conexoes.md) · [`PILOTO-parte2-wagner.sql`](PILOTO-parte2-wagner.sql) | O registro do **piloto da 9.0** (terreno, metas, as duas partes da prova) e o SQL da campanha-teste do envio real |
| [`LGPD-esquecer-pessoa.sql`](LGPD-esquecer-pessoa.sql) | O procedimento de **esquecer a pessoa** (simula por padrão, SQL Editor, não rodado) |
| [`edge-functions/ob-probe-conexoes/index.ts`](edge-functions/ob-probe-conexoes/index.ts) | A **sonda** da prova de premissa — **já apagada** do projeto (2.7, conferido em 14/10); o arquivo fica como registro da prova |

**Estado em 2026-10-20: tarefas 1.0 a 9.0 executadas. O piloto rodou e a prova do RF-21 fechou; o go-live NÃO aconteceu, por decisão da dona; o merge da branch do plugin 0.7.0 é gesto dela.** Existem o PRD, a
[especificação técnica](tasks/prd-campanha-conexoes/techspec.md), as [9 tarefas](tasks/prd-campanha-conexoes/tasks.md)
com a [revisão do plano](tasks/prd-campanha-conexoes/revisao-do-plano.md) já tratada, e o
[`README.md`](README.md) com os contratos `CX-NN` e as dívidas. No banco, a **trava da copy fixa**
(`001_ob_copy_fixa_status.sql` + a suíte `003`, 11 OK, aplicadas em 14/10 — objeto **do motor**, não da feature), o
esquema `ob_cx_*` e a edge `ob-cx-list` (abaixo). A sonda `ob-probe-conexoes` já foi apagada.

**Tarefa 1.0 entregue em 14/10 (falta um gesto: rodar a suíte de apagamento no SQL Editor):** o esquema `ob_cx_*` (`004`), o catálogo **`ob_offers_luby`** com a primeira oferta
(`modernizacao-de-legado`) e as RPCs `ob_offers_luby_upsert` / `ob_offers_luby_disable` / `ob_cx_round_create` (`005`),
todas com `dry_run` padrão `true`. **Inerte:** zero rodada existe e nada chama essas peças — sem cron, sem edge, sem
skill. Suítes `004` 38/38, `005` 22/22, `006` 12/12 (depois do review); a `004…apagamento` (cascata por comportamento) roda pelo SQL
Editor e **ainda não foi rodada** (a única pendência da 1.0). Os contratos novos são `CX-17`–`CX-28`.

**Tarefa 2.0 entregue em 14/10 (review tratado; a sonda `ob-probe-conexoes` já foi apagada):** a edge [`ob-cx-list`](edge-functions/ob-cx-list/index.ts) lista a rede pela Unipile e grava por três RPCs novas (`007`: `ob_cx_network_apply`, `ob_cx_list_finish`, `ob_cx_list_fail`), andando a rodada `criada → listada`. **Retomada = relistar do zero** (CX-29). Na conta da Karime: **811 conexões, 3 páginas, ~4 s**; relistar deu `novos: 0`; `li_senders` com o mesmo md5 antes e depois. Quem some da rede sai da rodada como `sem_dado`/`fora_da_rede` antes de custar (CX-33). Lista truncada não marca ninguém (`queda_suspeita`). Suítes `007` 22/22, `008` (Node) 32/32 com 15 de 15 mutantes pegos, `006` 12/12. Existe **uma rodada de teste** (`e57624d3`, `listada`). Contratos `CX-29`–`CX-33`.

**Tarefa 3.0 entregue em 14–15/10 (review tratado em 15/10, delta em `012`):** o enriquecimento sem sessão. Edge [`ob-cx-enrich`](edge-functions/ob-cx-enrich/index.ts) (`plan` só lê; `start` com `dry_run` padrão `true` e `limite`; `poll`; `cancel`), o escritor único da colheita e a reserva do teto único (`009`), o cron `ob_cx_enrich_poll` em `17,27,47,57` que só chama a edge quando há trabalho (`010`), e a view `ob_cx_cost_daily`. As três provas da 3.1 estão nos contratos `CX-34`–`CX-36`; a integração com 5 conexões, no README. Suítes `009` 29/29, `010` 7/7 (o cron, inclusive `secret_lookup_failed`), `011` (Node) 37/37 com 35 de 35 mutantes pegos, `006` 12/12. Do review: no máximo 2 tentativas pagas por chave, casamento pela forma canônica, `inicio_incerto` prendendo teto **e** chaves até `ob_cx_enrich_resolve_incerto`, custo sempre para cima, contadores da colheita em `harvest_stats`, o dataset apagado na Apify depois de colhido. ⚠️ A `009` foi aplicada **em cinco partes**: o conector do MCP devolve `declined` para migration com `DROP … IF EXISTS` ou `TRUNCATE`, mesmo aprovada.

**Tarefa 4.0 entregue em 15/10:** a triagem determinística [`013_ob_cx_screen.sql`](013_ob_cx_screen.sql) — `ob_cx_screen` (`dry_run` padrão `true`) corta `empresa_bloqueada > opt_out > ja_abordado_nesta_oferta > sem_empresa` e **marca** `ja_respondeu`/`em_campanha` sem cortar. Quem já tem lead passa pelo dono único `ob_eng_lead_suppression` **chamado como está**; a regra de empresa (`ob_cx_block_match`) usa **todas as empresas atuais** do perfil (nome, nome da página **e o domínio do site**); `ob_suppression` por `linkedin_url`/`domain` também corta; o item guarda qual empresa/fonte cortou (`motivo_detalhe`). ⚠️ **Por decisão da dona, a própria Luby entrou no `block_company`** — vale para **todo** o motor, inclusive a rotina v1 (11 leads passaram a ser bloqueados — entre eles o **destinatário interno de teste `@luby.com.br`** nos caminhos `ob_eng_*`; 1 colega segue matriculado numa campanha **pausada**, a parar só com o "sim" dela). Limite escrito: opt-out só por e-mail em lead sem LinkedIn não alcança a conexão (CX-48). Nenhuma função viva mudou. Review tratado no mesmo dia (`016`; a verdicts antiga ficou como `ob_cx_screen_verdicts_v1_obsoleta` — **apagada pela dona em 21/10**). Suítes `013` 15/15, `014` paridade 6/6 (0 divergência em 2.374 leads sem e-mail, 3 mutantes), `015` 5/5, `006` 12/12. Contratos `CX-42`–`CX-48`. A rodada real `e57624d3` ainda não pode ser triada: 806 conexões sem enriquecimento (9.0).

**Tarefa 5.0 entregue em 15/10 (review tratado no mesmo dia):** a **revisão 1**. Edge [`ob-cx-ai`](edge-functions/ob-cx-ai/index.ts) dá nota e justificativa por pessoa contra o `offer_snapshot` (modelo `anthropic/claude-haiku-5.5`, prompt `ob_cx_score_v1` no banco — `017`; **sem teto para a IA**, decisão da dona) com uma **barreira determinística** antes de qualquer nota chegar ao usuário; o **corte por nota** e a fila com 3 tentativas pagas vivem em [`018_ob_cx_score_review.sql`](018_ob_cx_score_review.sql) (estado atual; deltas `019`, `022` e `023a–d`); edge [`ob-cx-sheet`](edge-functions/ob-cx-sheet/index.ts) leva a planilha ao **Google Sheets** (CSV com BOM e vírgula) e a traz de volta por URL assinada, e `ob_cx_apply_review` (`dry_run` padrão `true`) aplica com o carimbo igual/editada/removida/reincluída. ⚠️ **Duas armadilhas do Haiku 5.5, medidas na integração:** não aceita `temperature` (404 "No endpoints found that can handle the requested parameters" — a v1 o diagnosticou errado como modelo fora do ar) e **raciocina por padrão** (com 400 tokens de saída, devolveu vazio nas 15 chamadas e queimou as 3 tentativas das 5 pessoas). A edge v4 consulta as capacidades do modelo antes de reservar, usa 2.000 tokens e raciocínio curto, e `saida_cortada`/lote inteiro sem saída param sem queimar tentativa. **Review (MUDANÇAS SOLICITADAS) tratado no mesmo dia:** a barreira ganhou o **juiz** (`ob_cx_score_juiz_v1`, `024a`) e o corpus só da pessoa; timeout e 200 sem `choices` pagos e contados, 403 de moderação é da pessoa, `liberado` recua a reserva e tem teto; meta dos 60% **por rodada** com carimbo que não regride; `ob_cx_score_recut` (o corte é sugestão de verdade); freios da volta (nenhuma remoção com `#id` desconhecido, remoção em massa pede confirmação, `planilha_errada` pelo conteúdo); cron **`ob_cx_sheet_purge`**. Migrations `ob_cx_score_review_v4a_fila`/`v4b_legiveis_recut`/`v4c_apply_review`/`v4d_purga` (`023a–d`) + `ob_cx_prompt_juiz_v1` (`024a`); a `024b` (ajuste do prompt da nota) foi **aplicada pela dona no SQL Editor** em 15/10 (fora de `schema_migrations`: o conector recusou o `UPDATE`). Edges **`ob-cx-ai` v5** e **`ob-cx-sheet` v2**. Suítes `018` 28/28, `020` 36/36 (45/45 mutantes), `021` 23/23 (28/28), `006` 12/12. Contratos `CX-49`–`CX-55`. As quatro rodadas de teste (`d8c9f666`, `3bf0b0ef`, `5f6db624`, `9de3f6ef`) foram **abortadas pela dona** em 15/10 — rodada abortada não conta no `ja_abordado_nesta_oferta`. O Talent Pool segue **pelo nome real** na coluna "Em outra campanha" (decisão dela).

**Tarefa 6.0 entregue em 15/10:** a **revisão 2** — cartão de voz e copy individual. Migrations `ob_cx_voz_copy_v1a_voz`/`_v1b_fila`/`_v1c_revisao2`/`_v1d_prompts` (arquivos [`025a`](025a_ob_cx_voz.sql), [`025b`](025b_ob_cx_copy_fila.sql), [`025c`](025c_ob_cx_revisao2.sql), [`026`](026_ob_cx_prompts_voz_copy.sql); md5 de `schema_migrations` = arquivo nas quatro). A edge [`ob-cx-ai`](edge-functions/ob-cx-ai/index.ts) **v6** ganhou `voice` (o **cartão de voz** dos posts **da própria conta** — uma leitura reservada no balde de leitura dela, repost descartado — + os exemplos que o dono cola, no **Sonnet 5.5**; aprovado é **reusado sem ler nem pagar**; a aprovação é gesto humano, `ob_cx_voice_approve` com `p_by`) e `copy` (as N mensagens de cada aprovado, contra o `offer_snapshot` e o `voice_snapshot` congelados; **o nome nunca vai ao modelo** — o redator escreve `{{nome}}` e a edge troca depois; barreira determinística + **juiz** no Haiku; 3 tentativas pagas e a pessoa sai `copy_sem_lastro`). A [`ob-cx-sheet`](edge-functions/ob-cx-sheet/index.ts) **v3** ganhou a fase `revisao2` (uma coluna por mensagem); na volta, **o texto chega ao banco byte a byte** e `ob_cx_apply_copy_review` grava junto o **`copy_md5`** por texto (contrato CX-27 — o que a 9.0 compara com o enviado). A **regra de formato do texto é uma só** (`ob_cx_copy_formato` = `formatoCopy`, mesmos 20 casos nas duas suítes). Suítes `025` **30/30**, `027` **31/31** (43/43 mutantes), `028` **10/10** (10/10), `020`/`021` com uma asserção de cada ajustada (`voice` e `revisao2` passaram a existir), `006` **12/12**. Contratos `CX-56`–`CX-60`. **Review (MUDANÇAS SOLICITADAS) tratado no mesmo dia** — [`06_task_review.md`](tasks/prd-campanha-conexoes/06_task_review.md), seção "Tratamento": deltas [`025d`](025d_ob_cx_voz_copy_review.sql) e [`025e`](025e_ob_cx_copy_formato_zwj.sql) e edges **`ob-cx-ai` v7** / **`ob-cx-sheet` v4**. O juiz do copy que não dá veredito deixou de ser laço pago (403 = reprovação da pessoa, cortado = para tudo, ilegível com teto de 3 → `ia_indisponivel`/`copy_juiz`). A revisão 2 calcula os valores da planilha uma vez (era O(N²) e passava do `statement_timeout` perto de 285 linhas), e o `57014` de planilha virou configuração. `ASP.NET` do perfil deixou de ser "link" e encurtador passou a ser. A regra de formato ganhou emoji do plano básico e invisíveis (nos dois lados). Windows-1252 é recusado na revisão 2, o `apply` é idempotente por lote e existe `copy_em_voo`. Suítes depois do review: `025` **35/35**, `027` **32/32** (52/52), `028` **11/11** (14/14), `020`/`021` de novo verdes. Integração na conta da dona (rodada de teste **`685ec17e`**, que fica em `revisao2` como entrada da 7.0): cartão aprovado por ela, 2 pessoas com texto, e **a reescrita feita por ela no Google Sheets voltou com os mesmos md5** (inclusive a quebra de linha dentro da célula). Decisões dela: Sonnet 5.5 para voz e copy, 2 mensagens, teto de 600.

**Tarefa 7.0 entregue em 15/10 (review com ressalvas tratado no mesmo dia — `031`: o bloqueio de empresa é reconferido na carga, e `ob_cx_recheck` / `ob_cx_sync_supressao` cobrem o opt-out e o bloqueio que chegam DEPOIS da construção; o cron `ob_cx_sync_supressao` (`032`, `25,55`) sincroniza sozinho, instalado com o "sim" da dona; contratos `CX-68`–`CX-72`; `030` 30/30):** a **campanha pausada com a copy fixa**. [`029_ob_cx_status.sql`](029_ob_cx_status.sql) (`ob_cx_status`, o resumo do RF-30, só leitura) e [`030_ob_cx_build_campaign.sql`](030_ob_cx_build_campaign.sql) (`ob_cx_build_campaign`, `dry_run` padrão `true` que **roda tudo e desfaz**; o executor `ob_cx_build_campaign_exec` é interno; `ob_cx_copy_template_ok` é a trava do token). A RPC só **insere** no motor: campanha `paused` com a janela do mercado da conta, **um** remetente, sequência `mensagem → wait → mensagem → end` (o intervalo é **só o `wait`**: o `ob_tick` não confere `content.days` para 1º grau — CX-63), as **três linhas por toque**, um lead **próprio** por pessoa (`people_id` nulo, texto conferido por md5 contra o aprovado), a **supressão herdada** com a linha `ob_suppression(linkedin_url)` (o `hard_bounced` **não** é herdado — CX-65), o CX-26 travando as rodadas da oferta, o par de carga e **a conferência dos três números dentro da própria RPC** (qualquer falha aborta tudo). Nenhuma função viva mudou. Suítes `030` **26/26** (8 mutantes do executor recusados; as 4 fixtures quebradas derrubando exatamente um número cada) e `006` **12/12**. Com o "sim" da dona, a rodada `685ec17e` virou a campanha **`[TESTE] Conexões Karime – Legado – Out/26`** (`c02d8568…`), pausada com 2 pessoas e nada enviado; depois do review, também com o "sim" dela, a campanha foi **arquivada** e a rodada **abortada** (libera as 2 pessoas para o piloto da 9.0). Contratos `CX-61`–`CX-67`.

**Tarefa 8.0 entregue em 16/10 (sem merge; publicar é a 9.0):** a superfície que o time usa. O comando
**`/gerar-campanha-conexoes`** e a skill **`campanha-conexoes`** (nomes diferentes de propósito — com o mesmo nome eles se
sombreiam, achado da `/cold-call`), no plugin **0.7.0**: `SKILL.md` (14 etapas, sete travas, as decisões de negócio
com padrão e pergunta), `references/receitas-conexoes.md` (§0–§14: as RPCs com a assinatura exata, as quatro edges por
`curl` com o segredo do Vault, a tradução de cada recusa) e `references/mensagens-conexoes.md` (os blocos que o usuário
lê, sem número de cor). Duas RPCs novas que a skill precisava e não existiam: **`ob_cx_activate`** (`033` — a ativação
confere no banco os três números da copy fixa e a reconferência, no mesmo instante em que liga a campanha; antes disso
ativar seria `UPDATE` solto e a fase `ativada` nunca seria escrita) e **`ob_cx_nao_contatar`** (`034` — o pedido de
não contatar feito na conversa grava `ob_suppression(linkedin_url)`, que a triagem e a carga já leem pela chave da
pessoa: vale nas rodadas seguintes). Só funções novas, md5 = arquivo, nada vivo mudou. Na base do plugin: o
`contrato-motor.md` deixou de dizer "só contas `us`" (e ganhou as janelas reais: `us` 9–19 Nova York, `br` 9–18 São
Paulo) e a copy pré-aprovada passou a exigir **três linhas por toque e três números**; o mesmo em `sql-receitas.md`, na
skill de criar campanha e na base. Suítes `035` (receita × banco) e `036` (Node, o texto da skill). Contratos
`CX-73`–`CX-76`. **Review com ressalvas tratado no mesmo dia** (`037`, estado atual das duas RPCs): a campanha pausada volta ao ar
pela mesma conferência (retomada), a ativação confere o texto de cada lead contra o aprovado, e o não-contatar resolve o link
`/in/ACoA…` e diz em quais outras campanhas a pessoa segue. ⚠️ Fora do escopo, registrado no README: a tabela
`li_first_connections` (com `raw jsonb` das conexões) entrou no banco em 16/10 sem arquivo neste repositório.

**Tarefa 9.0 (16–20/10) — o piloto, a prova byte a byte e o fechamento** ([`PILOTO-conexoes.md`](PILOTO-conexoes.md), contratos
`CX-77`–`CX-80` no README). A rodada `e57624d3` rodou pela skill até a campanha pausada: rede inteira lida em **25 min por
US$ 5,17**, nota de 662 pessoas (**máximo 40** — o corte padrão 70 não deixaria ninguém; a dona usou 25), revisões com 5 e 4
pessoas, campanha **`[PILOTO] Conexões Karime – Legado – Out/26`** (`0ef9752f…`), total **US$ 6,54**. **A dona decidiu que nenhuma
mensagem real vai às pessoas do piloto:** a campanha nunca foi ativada e está **arquivada**. A prova saiu em duas partes: o
`gen-li-copy` publicado sobre os 4, sem envio — **8/8 md5 iguais à aprovação**; e um toque **real** para o Wagner Lopes (interno,
consentido, campanha-teste `b967938c…` fora da rodada, porque a Luby está no `block_company`) — **enviado em 19/10 13:52 UTC com o
md5 aprovado**, respondido 8 min depois, e a matrícula parada pelo parar-ao-responder. As suítes 1.0–8.0 rodaram de novo do
arquivo: as 14 SQL e as 7 Node verdes, depois de ajustar fixtures velhas na `004`/`005` (a CHECK de copy da 6.0) e de excluir da `030` as 3
funções da frente `li_first_connections`. ⚠️ Achados que viraram dívida: a calibração da nota e a barreira (30% sem nota), o
`ob_campaign_funnel` do motor que nunca conta resposta, o `gen-li-copy` sem segredo. O procedimento de esquecer a pessoa está em
[`LGPD-esquecer-pessoa.sql`](LGPD-esquecer-pessoa.sql) (não rodado). Pendências da dona: ~~apagar a sonda `ob-cx-probe-apify` pelo painel~~ (apagada em 21/10),
rodar `004…apagamento` no SQL Editor, o merge do PR e o `/plugin marketplace update`.

**Feature seguinte — [`prd-site-empresa-e-ofertas`](tasks/prd-site-empresa-e-ofertas/) (catálogo estruturado + leitura do site). Tarefa
1.0 entregue em 20–21/10 (UTC), review (APROVADO COM OBSERVAÇÕES) tratado em 21/10** — seção "Tratamento" de
[`01_task_review.md`](tasks/prd-site-empresa-e-ofertas/01_task_review.md). O catálogo `ob_offers_luby` no **formato 2**: setores da lista
fechada `ob_cx_setores()` (na ordem da lista), porte mínimo **por mercado**, mercados da lista fechada **`ob_cx_mercados()`** (código ISO
com os nomes de país das sedes — é por ela que a 6.0 traduz a sede em mercado), cargos que decidem/influenciam, sinais `{texto, onde,
peso}`, contraindicações que **se veem** (a escrita como ausência é recusada pela RPC **e** por CHECK — RF-03, regra ampliada no review,
sem o "no" solto do inglês); a trilha `ob_offers_luby_events` com **antes/depois** e escrita só pelas RPCs; o `offer_snapshot` congelado
no formato 2 (`ob_cx_round_create` recusa oferta ainda no formato 1). Migrations `039a`/`039b`/`039c`/`039d` (md5 = arquivo); a v1 do
upsert virou `ob_offers_luby_upsert_v1_obsoleta` (fechada; **apagada pela dona em 21/10**). **As 3 ofertas estão no catálogo** com o "sim" da
dona — `modernizacao-de-legado` v3 (convertida), `agentes-de-ia` v1, `staff-augmentation` v1 —, conferidas 27/27 campos contra a
proposta; a rodada de teste `597cea6c` provou o formato 2 e foi abortada. A receita da skill (§0/§1/§2) já está no formato 2. Suítes
`039` 30/30, `004`/`005`/`006`/`007`/`009`/`010`/`013`/`018`/`025`/`030`/`035` verdes de novo, `036` 24/24 (27/27 mutantes). ⚠️ **Até a
6.0, não pontuar rodada real**: o prompt da nota ainda cita `para_quem` (a trava que falha fechado está **proposta, não aplicada**, no
README) e, na copy, a barreira de lastro aceita os números e siglas da régua da oferta (M2 — corrigir na 6.3). *(Os dois resolvidos na 6.0, abaixo.)* Contratos `CX-81`–`CX-86`.

**Tarefa 2.0 da mesma feature entregue em 21/10 (UTC); review (MUDANÇAS SOLICITADAS) tratado no mesmo dia** — seção "Tratamento" de
[`02_task_review.md`](tasks/prd-site-empresa-e-ofertas/02_task_review.md). A estrutura da leitura do site, **inerte** (nenhum cron, nenhuma
edge, zero linha). [`040_ob_cx_site_schema.sql`](040_ob_cx_site_schema.sql) (`ob_cx_site_v1a_schema`): o cache por empresa **`ob_cx_sites`**
(RF-11 em CHECK — decisão só com site `lido`), a fila **`ob_cx_site_jobs`** (lease = `claim_id` + `lease_ate` + `reservado_usd` juntos; no
máximo 2 tentativas pagas e 5 devoluções), o custo **`ob_cx_site_calls`** (o `service_role` só lê) e o bucket **`cx-sites`** (privado, sem
policy, 5 MiB, só `text/markdown`). [`041_ob_cx_site_funcoes.sql`](041_ob_cx_site_funcoes.sql) (`ob_cx_site_v1b_funcoes`) + o tratamento
[`041b`](041b_ob_cx_site_review_schema.sql)/[`041c`](041c_ob_cx_site_review_situacao.sql)/[`041d`](041d_ob_cx_site_review_funcoes.sql)
(estado atual das funções = `041` + `041d`): `ob_cx_site_plan` (só leitura, **sobre o total** — numa rede nova as empresas desconhecidas
entram pela razão empresas/pessoa do cache; o custo é **estimativa**, o limite é o teto), `ob_cx_site_claim(p_worker_id, …, p_rounds, …)`
(`FOR UPDATE SKIP LOCKED`; **um worker por vez** pela linha `ob_cx_site_worker`, lease padrão 420 s; empresa ocupada só com lease
**válido**; a reserva de um claim vencido vira **presumido** e só sai quando o `apply` atrasado liquida o custo real; cria o `deep` que falta
a quem reaproveitou a home), `ob_cx_site_apply` (escritor único, idempotente por (job, claim); o `deep` leva o `lido_em` da leitura —
trocada no voo, `cancelado/leitura_trocada`), `ob_cx_site_has_work(p_rounds)` (a mesma regra da claim), `ob_cx_site_kick` (**sem cron**),
`ob_cx_site_worker_release` e o ramo `crawl4ai_*`/`openrouter_site_*` de `ob_cx_cost_daily`. **Validade por situação** (decisão de 21/10):
7 dias para `fora_do_ar`, `robots_inalcancavel`, `bloqueado` (situação nova, anti-robô) e `lido` sem decisão; 90 para o resto. md5 de
`schema_migrations` = arquivo nas cinco; os 19 corpos = arquivo. **Nada vivo mudou** (os 35 corpos que a etapa 5, a triagem e o `ob_tick`
leem, as outras funções e o cron com o mesmo md5 antes e depois — de novo no tratamento). Suítes `040` **36/36** (reescrita: escopada à
fixture, roda com a fila viva em uso), `006` 12/12, `009` 29/29. Contratos `CX-87`–`CX-99`. O que a 3.0, a 4.0 e a 5.0 herdam (o
`worker_id` e o lease ≥ orçamento da edge, o validador de `decisao`/`resumo`, a purga por prefixo de empresa, a reserva do site no
enriquecimento, o cancelamento job → rodada) está registrado em cada `0N_task.md`. As v1 renomeadas
(`ob_cx_site_claim_v1_obsoleta`/`ob_cx_site_has_work_v1_obsoleta`) foram **apagadas pela dona em 21/10**, pelo SQL Editor.

**Tarefa 3.0 da mesma feature entregue em 21/10 (UTC); review (MUDANÇAS SOLICITADAS) tratado no mesmo dia** — ver o Tratamento em
[`03_task_review.md`](tasks/prd-site-empresa-e-ofertas/03_task_review.md). A edge
[`ob-cx-site`](edge-functions/ob-cx-site/index.ts) (**v6**, `24e24814…`, publicado = arquivo) lê a home de cada empresa e decide nos
campos do RF-09: resolve o endereço do cadastro (Linktree/rede social → `sem_site`, plataforma de vagas de terceiros →
`so_vagas_de_terceiros`, rastreio e encurtador seguidos até 5 saltos, página ou subdomínio de vagas da própria empresa → a raiz),
confere o `robots.txt` pelo RFC 9309 (5xx/rede: 2ª tentativa pelo provedor, senão `robots_inalcancavel`), lê no crawl4ai no ritmo do
plano gratuito (`CRAWL4AI_POR_MINUTO`/`CRAWL4AI_SIMULTANEAS`), decide pelo prompt **`ob_cx_site_home_v2`** (`042d`; a v1 da `042` fica como registro) no
**`typesafe/jev-router`** (`json_schema strict` + `require_parameters`, **sem** `data_collection`, sem fallback) e **confere cada trecho na
página em todos os níveis** — o campo sem evidência é descartado, nunca afirmado. RF-11 pelo código; concorrente nunca é
potencial cliente; 402 para tudo; um worker por vez, release antes do kick; sem cron (é da 5.0); o `deep` fecha sem custo (é da
4.0). No banco ([`042b`](042b_ob_cx_site_decisao.sql) + [`042c`](042c_ob_cx_site_presumido_cancelado.sql)): o validador
**`ob_cx_site_decisao_erro`/`_ok`** no `apply` (v3, que também impõe o RF-14) e no CHECK novo, e a RPC **`ob_cx_site_cancel`**
(`dry_run` padrão true; a reserva em voo vira presumido `cancelado`). A 3.3 provou a premissa (o jev aceita a combinação) e a 3.5 leu
21 empresas da rede da dona — [`INTEGRACAO-site-3-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-3-0.md).
**O review** ([`042d`](042d_ob_cx_site_prompt_v2.sql) + [`042e`](042e_ob_cx_site_review_3_0.sql); **estado atual = `042b` + `042e`**):
403/502 do provedor só viram situação **com o código dele** (M1); erro de **configuração** da IA (404/400 de parâmetros, política,
modelo; 503 de roteamento) aciona o **disjuntor** — para o `poll` sem pagar mais nada (M2, CX-110); **a home é a raiz** do destino
(salvo raiz de idioma), sem query (M3); o prompt v2 corrige a regra do bom alvo (geral; "não" só por motivo visto; pouca
informação = sim de confiança baixa — M4) e o **motivo vira código** de `ob_cx_site_motivos_bom_alvo()`, coerente com os campos,
com a tradução em `ob_cx_site_motivo_legivel()` (M5, CX-111; a decisão é a **versão 2**); `apply` **v4** (tokens da IA,
`redireciona_outro_dominio`), RPC **`ob_cx_site_reler`** (invalida e reabre — CX-114); robots **antes** de qualquer GET, host
validado a cada salto, a empresa que é a plataforma, `try/finally` no poll, tempo recalibrado (45 s, IA com o timeout inteiro,
`max_tokens` 5.000). Suítes `042` **19/19**, `040` **36/36**, `006` **12/12**, Node `043` **59/59** (**68/68** mutantes). A
**releitura** das 17: Pipefy `sim`, 2/2 concorrentes `nao`, nenhum "não" por ausência, Fidelity lida na raiz; a Lockton não (o
`robots.txt` da origem do cadastro não responde). ⚠️ A IA custa **US$ 0,0177 por empresa** (mediana; o raciocínio do modelo que o
jev escolhe é 88% da saída e o `reasoning: low` não reduz — decisão de custo da dona); a sonda `ob-cx-probe-site` e a
rodada `6457647e` foram resolvidas em 21/10 (sonda apagada e rodada encerrada, a pedido da dona). Contratos `CX-100`–`CX-115`.

**Tarefa 4.0 da mesma feature (21/10, UTC) — o aprofundamento e o Markdown no Storage; review (MUDANÇAS SOLICITADAS) tratado no
mesmo dia** — ver o Tratamento em [`04_task_review.md`](tasks/prd-site-empresa-e-ofertas/04_task_review.md). Migrations
[`044`](044_ob_cx_site_prompt_deep.sql) (o prompt **`ob_cx_site_deep_v1`**, Sonnet 5.5), [`044b`](044b_ob_cx_site_resumo.sql) (o validador
**`ob_cx_site_resumo_erro`/`_ok`** + CHECK, `ob_cx_site_prefixo`/`_chave`/`_url_de_equipe`, o CHECK que amarra o `storage_prefix` à
leitura e a lista da purga **`ob_cx_site_purga_lista`**) e [`044c`](044c_ob_cx_site_apply_v5.sql) (o **`apply` v5**: resumo validado,
prefixo da leitura, e a home relida **reabre** o `deep` terminado) — md5 = arquivo. Edge **v8** (`d1ba54a4…`): o `deep` relê a home com
os links, escolhe até **20 páginas em até 4 níveis** (mesma origem, robots, nunca equipe/login/arquivo, prioridade do RF-15), lê por
`/scrape/batch` (custo pela linha de resumo do lote; corte no prazo; `Crawl-delay` = uma página por pedido), resume no **Sonnet 5.5 com
`data_collection: deny`** (sem `temperature`), confere cada trecho na página da URL citada (**gancho sem URL cai**; o número do fato tem
de estar no trecho), sobe o Markdown em `cx-sites/<slug>/<lido_em>/<n>.md` (o `%` do slug vira `!` na chave) **só depois do resumo
valer**, e purga no fim do `poll` o que não é da leitura atual. Suítes **`044` 11/11** (nova), `042` 19/19, `040` 36/36, `006` 12/12,
Node `043` **75/75** com **107/107** mutantes. Integração em 5 empresas da rede (rodada `6457647e`):
[`INTEGRACAO-site-4-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-4-0.md). Contratos `CX-116`–`CX-122`. **Sem cron** (é da
5.0). **O review** ([`044d`](044d_ob_cx_site_review_4_0.sql) + [`044e`](044e_ob_cx_site_resumo_equipe_retirado.sql); **estado atual
= `044b` + `044c` + `044d`**; edge **v9** `1f651c4c…`): o `Crawl-delay` decide **antes** de pagar a home do deep — acima de 20 s,
`crawl_delay_alto` sem custo — e nenhum sono passa do fim da leitura (M1); o **kick chama a edge só para purgar** quando não há
trabalho (`purga: true`; o `has_work` não muda; o cron da 5.0 vira o relógio da purga — M2); o fato do gancho confere o número
**com a grandeza** e as **palavras com maiúscula**, e **o lastro da copy é o trecho, nunca o fato** (M3, registrado na `06_task.md`);
a meta de US$ 0,05 **corrigida** (a Kev da v8 saiu do arquivo do provedor; em leitura nova a mediana fica ≈ 0,049 — a Pipefy medida
em 0,0481; alavancas para a dona — M4); `descartados.aderencias`, página de equipe mais larga, cargo + nome de pessoa fora,
blog/notícias fora, `www.` × raiz = o mesmo site. ⚠️ **Apertar um validador que um CHECK chama prende as linhas antigas**: o resumo
da Sisprime (citava `/governanca`) travou o `reler` com `23514` e saiu pela `044e`. Suítes `044` **12/12**, `040` 36/36, `042` 19/19,
`006` 12/12, Node `043` **79/79** com **123/123** mutantes. Contratos `CX-123`–`CX-126`. A rodada `6457647e` foi encerrada em 21/10, a pedido da dona.

**Tarefa 5.0 da mesma feature (21–22/10, UTC) — a ligação da leitura do site à etapa 5 e à triagem; review (MUDANÇAS SOLICITADAS) tratado
em 22/10** (contratos `CX-127`–`CX-136` e, do review, `CX-137`–`CX-142` no README; integração em [`INTEGRACAO-site-5-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-5-0.md)).
Migrations [`045`](045_ob_cx_site_etapa5.sql) (a empresa entra na fila **pela claim** — `ob_cx_site_homes_faltando`; a regra única
`ob_cx_site_pendencia`; o plano da etapa 5 com a **linha do site** e o **total somado** no mesmo teto, o saldo sem o preso do site; o
**"sim" com tudo reaproveitado** autoriza os sites), [`045b`](045b_ob_cx_site_rf14_rede.sql) (a **rede de proteção do RF-14**, decisão 13
da dona: o "não" de quem é potencial cliente vale e aprofunda — validador v3, `apply` v6, edge v10), [`046`](046_ob_cx_site_cron.sql)
(o cron **`ob_cx_site_poll`, `35 * * * *`**, só o kick — o relógio da purga e o despertador da fila; CX-12 atualizado),
[`047`](047_ob_cx_screen_concorrente.sql) (a triagem **espera os sites** e corta **`empresa_concorrente`** — bloqueada > concorrente >
opt-out; "não é bom alvo" só é contado) e, do achado da integração, [`045c`](045c_ob_cx_site_sem_tempo.sql) (o `apply` v7: o
`sem_tempo` sem custo não conta nem recua) com a edge **v11** (a faixa para; o poll sem progresso não encadeia). Onze funções vivas
mudaram, todas com a prova reversa por md5; nada fora do prefixo `ob_cx_` foi tocado. Suítes do arquivo: `045` **13/13** (nova), `013`
**19/19**, `015` 5/5, `014` 6/6, `040` 36/36, `042` 19/19, `044` 12/12, `009` 29/29, `010` 7/7, `006` 12/12; Node `043` **82/82** com
**127/127** mutantes. Integração na rede da dona (rodada `aaadb23a`, 21 empresas, **encerrada**): o cron no 35 provado nas 16
execuções (purga ociosa, o 402 do OpenRouter parando sem pagar, a cadeia, os últimos deeps; as 12 com a rodada parada não chamaram a edge), 7 concorrentes cortados, 7 aprofundadas,
**US$ 0,69** (Apify zero). ⚠️ O OpenRouter ficou **sem crédito** em 21/10 ~21:27 UTC (o `gen-li-copy` do motor também falhou); a dona
repôs em 22/10. **O review** ([`05_task_review.md`](tasks/prd-site-empresa-e-ofertas/05_task_review.md), seção "Tratamento"):
[`045d`](045d_ob_cx_site_review_5_0.sql) + [`047b`](047b_ob_cx_screen_review_5_0.sql) e a edge **v12** — sem **nenhum** "sim", a triagem
recusa (`leitura_do_site_nao_autorizada`) quando há empresa com site sem leitura válida (M1; a rede já lida passa); o teto que acaba no
meio é parada com nome (`sem_saldo`, `site_teto_insuficiente`) e a recusa diz as duas saídas — cancelar o resto do site ou rodada nova
com teto maior —, e o "cabe no teto" soma a margem da reserva (M2); o `sem_tempo` de quem nunca caberia num poll vira
`sem_tempo_no_inicio`, conta e fecha `nao_cabe_no_poll` (M3, `apply` v8); o `so_site` só sem empresa a buscar; a IA estimada da home
pela medida (0,018); a confiança no `motivo_detalhe` do concorrente (o **piso** é decisão da dona, ponto aberto). 8 funções vivas,
todas com a prova reversa no banco. Suítes `045` **17/17**, `013` 19/19, `040` 36/36, `042` 19/19, `044` 12/12, `009` 29/29, `010`
7/7, `014` 6/6, `015` 5/5, `006` 12/12; Node `043` **84/84** com **131/131** mutantes. ⚠️ A skill 0.7.0 ainda manda pular o "sim"
numa rede já lida (a triagem agora recusa): **não rodar `/gerar-campanha-conexoes` em rede real até a 8.0**.

**Tarefa 6.0 da mesma feature (22/10, UTC) — a nota e a mensagem usando o site** (contratos `CX-143`–`CX-153` no README; amostra em
[`INTEGRACAO-site-6-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-6-0.md)). Migrations [`048`](048_ob_cx_prompt_score_v2.sql)
(o prompt **`ob_cx_score_v2`** — a regra do RF-18 sobre o formato 2, absorvendo a `038`, que segue não aplicada — e **o ponteiro
`ob_cx_prompts_vigentes()`**: prompt novo é **inserido** e o ponteiro trocado por migration, nunca `UPDATE` no texto medido; a guarda
da `048` prova que o `ob_cx_score_v1` vivo é o texto que o piloto mediu), [`049`](049_ob_cx_pessoa_site.sql) (`ob_cx_pessoa` com a
oferta da rodada: `empresa.site` vira o **objeto da leitura**, só com campo de evidência — setor, vende, público, o bom alvo final
com `baixa` (decisão 14), a aderência à oferta **na versão do snapshot** e os ganchos —, e `empresa.mercado`, que escolhe o porte;
a v1 virou `ob_cx_pessoa_v1_obsoleta`), [`049b`](049b_ob_cx_site_deep_da_oferta.sql) (decisão 16: resumo de outra versão da oferta
gera o `deep` de novo, só quando ele cobriria) e [`050`](050_ob_cx_prompt_copy_site.sql) (**`ob_cx_copy_v2`** e
**`ob_cx_copy_juiz_v2`**: fato da empresa só de gancho, o **trecho** é o lastro, o fato é sugestão) e, na amostra (6.6), as fatias `048b`/`048c`/`048d` (os três ajustes da nota: a **`ob_cx_score_v3`** com o juiz **`ob_cx_score_juiz_v2`**, que separa fato de avaliação contra a oferta; a v4 e a v5) e `048e` (o ponteiro de volta à v3 — **provisória**: o review mostrou que v3 × v5 é empate dentro do ruído). Edge
[`ob-cx-ai`](edge-functions/ob-cx-ai/index.ts) **v8** (`e222557e…`, 101.712 bytes, versão 12 da plataforma, publicada pelo MCP): o
ponteiro, `site` em `CAMPOS`, **`paraLastro`** (do site, só trecho e URL — nunca o fato, o motivo nem trecho com nome de pessoa — no
corpus das duas barreiras, no campo `site` e no que a nota e os juízes veem) e o **M2 da 1.0** (da oferta, só `name` + `resolve`
são lastro da copy). Quatro funções vivas mudaram (as duas claims, `ob_cx_site_destino`, `ob_cx_site_deeps_faltando`), todas com
a prova reversa no banco. Suítes: `049` **12/12** (nova), `040` 36/36, `018` 28/28, `025` 35/35, `044` 12/12, `045` 17/17, `006`
12/12; Node `020` **41/41** (54/54 mutantes) e `027` **36/36** (59/59). Amostra paga (rodadas de teste `70d52cec`, `1582a91a`, `c228c39f`, `500406c5` na conta `br` da dona, 40 pessoas do piloto, legado v3): a v2 levou 28 de 37 sem nota; com a v3 + juiz v2, **1 de 37** sem nota, M-a **3/3**, M-b **14/14**, nenhuma justificativa pela falta de sinal; copy de 4 pessoas com ganchos, 3 limpas e 1 com a paráfrase do fato aceita pelo juiz (ressalva); **US$ 1,87** (teto US$ 3). **Review (MUDANÇAS SOLICITADAS) tratado no mesmo dia** — seção "Tratamento" de [`06_task_review.md`](tasks/prd-site-empresa-e-ofertas/06_task_review.md), contratos `CX-154`–`CX-160`: [`051`](051_ob_cx_porte_alcanca.sql) (o **porte calculado no banco** — `ob_cx_porte_alcanca`, a regra isolada: com a contagem, o número decide; a faixa que só encosta no mínimo é "não dá para saber" —; as chaves do site **projetadas** e o `fato` do gancho fora), [`052b`](052b_ob_cx_apply_prompts_lote.sql) (o **prompt usado** no evento do lote, por patch âncora-aborta nos dois applies) e [`052`](052_ob_cx_prompts_review_6_0.sql) (a **nota v6**, a **copy v3** e o **juiz da copy v3**, estruturado; o ponteiro `stable`); edge **v9**. Nove funções `ob_cx_` mudaram, o `ob_tick` não. Remedida nas mesmas 37 (rodada `46d046ef`): **0 sem nota**, M-a 3/3, M-b 14/14, nenhum dos 10 abaixo do porte com ≥ 70 (os 6 aprovados indevidos da v3 foram a 40–48); copy 3 de 4 com lastro em UM trecho e a do fato de 2021 **sem texto** (`copy_sem_lastro`). Suítes `049` **15/15**, `040` 36/36, `018` 28/28, `025` 35/35, `044` 12/12, `045` 17/17, `006` 12/12; Node `020` **45/45** (58/58), `027` **43/43** (70/70). **US$ 2,06** no total (teto US$ 3). ⚠️ As **5** rodadas de teste **não foram encerradas** e 7 mensagens de teste guardam o primeiro nome — um bloco de SQL, ensaiado com rollback, no `INTEGRACAO-site-6-0.md` (gesto da dona). Perguntas abertas para a dona: a regra do porte (a da coordenação está aplicada), "Tech lead" genérico, sede fora dos mercados da oferta, e o sinal acima do corte nas faixas baixas (m1).

**Tarefa 7.0 da mesma feature (22/10, UTC) — as seis colunas do site na planilha** (contratos `CX-161`–`CX-166` no README; a ida e volta e
os tempos em [`INTEGRACAO-site-7-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-7-0.md)). Migrations
[`053`](053_ob_cx_planilha_site.sql) (as chaves `setor_site`, `potencial_cliente`, `concorrente`, `bom_alvo`, `paises_site`, `ofertas_site` na
`ob_cx_review_row_values`, os legíveis — setor, país pelo CLDR pt-BR, confiança — e as funções puras `ob_cx_site_celulas` e
`ob_cx_porte_planilha`), [`053b`](053b_ob_cx_planilha_site_textos.sql) (três frases), [`053c`](053c_ob_cx_planilha_site_por_empresa.sql)
(o porte e as células **uma vez por empresa** — por pessoa, 1.000 linhas levavam ~4,4 s e iriam aos 8 s do `authenticator` perto de 1.600)
e [`053d`](053d_ob_cx_planilha_site_plpgsql.sql) (as duas funções em plpgsql, mesmo md5 de saída); md5 = arquivo nas quatro. **Uma função
viva mudou** (`ob_cx_review_row_values`, `abd1bcdd…` → `f27b4a29…`, guarda + prova reversa). As células: vazias sem leitura válida (nunca
"Não"); o bom alvo pela regra final com motivo e confiança em texto; o concorrente com a confiança (e no Motivo da lista de quem saiu); as
ofertas só na versão certa; o setor diz qual site foi lido quando o cadastro levou a outro domínio; o **Porte** com o `porte_alcanca` do
banco no mesmo mercado e mínimo que a nota recebe. Edge [`ob-cx-sheet`](edge-functions/ob-cx-sheet/index.ts) **v5**: as seis depois de
Porte, nas duas revisões, e **só de leitura** — a volta as reconhece e não as manda ao banco (`colunas_so_leitura`). Medido: 285 pessoas
em 170 empresas ~0,4 s na ida e ~0,5 s na volta; 1.000 em 600, 663 ms / 1.248 ms (revisão 1). Suítes `018` **34/34** (6 casos novos),
`025` **35/35** (o volume com site: 1.000 em 600, ida 753 ms, volta 2.021 ms), `006` **12/12**; Node `021` **25/25** (35/35 mutantes) e `028` **12/12** (17/17). Ida e volta de verdade pelo
Google Sheets (decisão 16): revisão 1 na `70d52cec` — export e volta byte a byte, nota e justificativa aplicadas (md5 da justificativa = o
do texto editado), quatro células do site mexidas e ignoradas, gravado (a rodada foi para `revisao1`); revisão 2 na `46d046ef` só em
`dry_run` (21 colunas, as 6 mensagens com o md5 do banco, 3 iguais). As três planilhas foram para a lixeira do Drive. ⚠️ O custo que sobra é
~1,3 ms por empresa distinta (o mercado do `ob_cx_pessoa`): ~5 mil empresas numa rodada chegam aos 8 s (Dívidas).
**Review (APROVADO COM OBSERVAÇÕES, 1 Major e 6 Minor) tratado no mesmo dia** — seção "Tratamento" de
[`07_task_review.md`](tasks/prd-site-empresa-e-ofertas/07_task_review.md), contratos `CX-167`–`CX-170`: edge **v6** (`cc5b5a99…`) — o
**Porte** também só de leitura na volta (M1: comparado, um texto de outra época marcava toda linha "editada" e zerava a meta; na `500406c5`
em `dry_run`, 10 editadas/0% → 10 iguais/100%); [`053e`](053e_ob_cx_planilha_site_review.sql) — "Ofertas que encaixam" começa pela **oferta
desta análise**, marcada, e "não encaixa" só para ela (m1/m2); na lista de quem saiu, a confiança do concorrente só no Motivo (m6); os
casos de volume com limite **por linha** (< 2 ms) e **por empresa** (< 3 ms) (m3). Suítes `018` **35/35**, `025` **35/35**, `006` **12/12**;
Node `021` **26/26** (36/36), `028` **13/13** (18/18). As cópias com dado de pessoa da ida e volta e quando cada uma some: `INTEGRACAO-site-7-0.md` §5.

**Tarefa 8.0 da mesma feature (26/10, UTC) — a skill e o plugin 0.7.1; review (MUDANÇAS SOLICITADAS: 3 Major, 13 Minor — banco, edge e
suítes aprovados) tratado no mesmo dia, só em texto e suítes** (contratos `CX-171`–`CX-184` no README; a sessão real em
[`INTEGRACAO-site-8-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-8-0.md)). A skill `campanha-conexoes` passa a ler o site da
empresa no mesmo "sim" dos perfis: o **"sim" é sempre pedido e o `start` sempre chamado** (numa rede já lida ele só autoriza os sites), a
skill **acorda a leitura** com `ob_cx_site_kick()` logo depois, o quadro da etapa 5 tem a **linha do site** (estimativa, nunca "custo
máximo"; o total com a folga da reserva), o teto que não cabe ou acaba no meio vira pergunta com as duas saídas, e a leitura parada por
crédito ou conta só é religada com o "sim" do dono pela RPC nova **`ob_cx_site_retomar`** ([`054`](054_ob_cx_site_retomar.sql) — até aqui o
`site_retomado` só se gravava à mão); a triagem traduz o concorrente e a falta do "sim"; a planilha 1 explica as seis colunas do site (só de
leitura, vazia = "não dá para saber"); a revisão 2 ganhou, ao lado das mensagens, a coluna dos **trechos do site** que a mensagem pode
citar ([`055`](055_ob_cx_revisao2_trechos.sql): `ob_cx_tem_pessoa`, `ob_cx_site_trechos_celula` e a chave `trechos_site` na
`ob_cx_review_row_values` — viva, guarda e prova reversa — + edge `ob-cx-sheet` **v7**); o catálogo no formato 2 pela conversa. Plugin
**0.7.1**. Suítes `054` **11/11**, `055` **7/7**, `018` **35/35**, `025` **35/35**, `035` **20/20**, `006` **12/12**; Node `036` **30/30**
com **43/43** mutantes (o texto da skill — mutantes por arquivo temporário, nenhum arquivo do repo reescrito), `021` 26/26 (36/36), `028`
**15/15** (**23/23**). **A sessão real** (CX-179): a skill 0.7.1 por `claude -p --plugin-dir`, na conta `br` da dona com `agentes-de-ia` e teto
US$ 3, da abertura até a triagem gravada — o teto que não cabia na rede inteira (US$ 30,06) virou a pergunta das duas saídas; numa amostra
de 38 pessoas, 1º site 19 s depois do "sim", 9 concorrentes cortados, **US$ 1,80**. "Triagem" escapou para a fala e foi corrigido; a skill
esperar a leitura dentro do turno ficou nas Dívidas. A análise de teste **`5ff0afc0`** fica aberta em `triada` (encerrar é gesto da dona).
**O review** ([`08_task_review.md`](tasks/prd-site-empresa-e-ofertas/08_task_review.md), seção "Tratamento"): o teto **limita a leitura
dos perfis e dos sites — a nota e as mensagens não param nele** (CX-49; a fala dizia o contrário — CX-180); sem o site lido **ninguém é
cortado como concorrente**, e o padrão sugerido do teto que não cabe é a **análise nova com teto maior** (CX-181); a fila do site **para
entre as tentativas** e só o cron de hora em hora a acorda — a skill **devolve a vez** e a acorda **a cada volta** do usuário (na sessão
real, os kicks dela foram o que fez a leitura acabar em 22 min, e não ~82 — CX-182); `SITE-PAROU` genérico, a conta do teto sugerido, o
corte de concorrente que não volta pela planilha e "triagem" fora do nome da etapa, do bloco (`QUEM-NAO-ENTRA`) e do comando (CX-183); a
`035` não toma o worker com leitura real andando e o cadastro de oferta foi exercitado numa conversa só em simulação (CX-184). Exceção
registrada: a edge `ob-cx-sheet` foi republicada numa tarefa de plugin (o trecho do site não tinha onde aparecer). Suítes depois do
review, do arquivo: `006` 12/12, `054` 11/11, `055` 7/7, `035` **20/20**, `018` 35/35, `025` 35/35; Node `036` **34/34** (**53/53**),
`021` 26/26 (36/36), `028` 15/15 (23/23). Perguntas da dona para a 9.0 (a IA sob o teto, o despertador da fila no motor, o piso do
concorrente, o `copy_sem_lastro`, o autor do "sim") na `09_task.md` (hoje `13_task.md`). **Falta publicar** (commit com o `INDEX.md` por pedaço, PR, merge
pela dona).
⚠️ **Até a 0.7.1 chegar ao time (merge + `/plugin marketplace update`), ninguém roda `/gerar-campanha-conexoes` em rede real.**

**Tarefa 9.0 da mesma feature (26/10, UTC) — revisão da leitura local: o leitor da home no computador de quem roda a análise**
(decisões A–H da dona em [`revisao-leitura-local.md`](tasks/prd-site-empresa-e-ofertas/revisao-leitura-local.md); registro em
[`INTEGRACAO-site-9-0.md`](tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-9-0.md); contratos `CX-185`–`CX-195`). **Feitas a 9.1–9.7 e
a 9.9; a 9.8 (a nuvem desligada: a `ob-cx-site` em 410 e o cron `ob_cx_site_poll` fora) foi feita em 27/10 com o "sim" da dona; a 9.10
(a rodada de teste no computador dela) está em andamento.** O leitor mora no plugin, em
[`plugins/.../campanha-conexoes/leitor/`](../../../plugins/outbound-campaigns/skills/campanha-conexoes/leitor/): a edge **v12 com as
bordas do modo local** (`ob-cx-site.ts`, 22 trechos de diff contra [`v12-nuvem.ts`](edge-functions/ob-cx-site/v12-nuvem.ts)) carregada
no **Node 24** como o harness da `043`, com as três pontas trocadas — o crawl4ai Cloud por um **servidor local do crawl4ai 0.9.5**
(Python, só `127.0.0.1`, uma página por vez em cada site, o IP de cada pedido do navegador conferido), o OpenRouter pelo **`claude -p`**
(modo restrito, Sonnet, a assinatura: US$ 0 e o equivalente em API) e o banco pela **edge fina
[`ob-cx-site-local`](edge-functions/ob-cx-site-local/index.ts)** (v2, segredo próprio `CX_SITE_LOCAL_SECRET` no header
`x-cx-site-local`, gerado no banco, só no Vault). Migrations `056`/`056b`/`056c`/`056d`: as fontes de custo locais, **um leitor por
análise** (`ob_cx_site_worker` por rodada), o `apply` v9, `ob_cx_site_local_confere` e `ob_cx_site_leitor_estado` — três vivas com guarda
e prova reversa. Suítes `056` **16/16**, `040` 36/36, `042` 19/19, `044` 12/12, `045` 17/17, `054` 11/11, `035` 20/20, `006` 12/12; Node
`043` **90/90** contra o arquivo e contra o leitor, `057` 12/12, `058` 23/23; Python `059` 16/16. Prova mínima da cadeia real (2 homes,
o `claude -p` de verdade, sem banco): as mesmas decisões da nuvem, ~15 s de IA por home, equivalente **US$ 0,055–0,066** por home.
⚠️ **Não anunciar a 0.7.1 ao time** (decisão D): depois da 9.8 ela não tem quem leia os sites — o leitor é ligado pela skill na 12.0.

## A prova de premissa (RF-33) — o registro

O PRD trava a construção atrás do RF-33: *provar na instância real, com chamada de verdade, antes de
construir*. Isso foi feito em **2026-10-13**, com a sonda `ob-probe-conexoes` chamada por `net.http_post`
(segredo lido do Vault dentro do SQL) e auditada em `net._http_response`. A sonda devolve **forma** — chave,
tipo, tamanho, quantos preenchidos — e **nunca conteúdo de perfil**.

### ✅ (a) A Unipile lista a rede inteira de 1º grau — PROVADO

`GET {UNIPILE_DSN}/api/v1/users/relations?account_id=…&limit=…&cursor=…`, header `X-API-KEY`.
Conta usada: **Karime Kumagai** (`br`, ativa, zero campanha ativa — a própria rede de quem autorizou).

| O que foi medido | Resultado |
|---|---|
| Rede inteira | **811 conexões** em **3 páginas**, `cursor` esgotado (`null`) ao fim |
| Tempo | **2.251 + 1.233 + 490 ms** — a rede toda em **~4 s** |
| Raiz | `{ object: "UserRelationsList", items: [...], cursor }` |
| Campos de cada item | `first_name` · `last_name` · `headline` · `public_identifier` · `public_profile_url` · `created_at` (number) · `member_id` (39) · `member_urn` (58) · `connection_urn` (61) · `profile_picture_url` (46/49) · `object` |
| `headline` | **480/480 preenchida**, de **1 a 218** caracteres |
| Empresa | **nenhum campo de empresa, organização, cargo ou experiência** |
| Trava | segredo errado → **401**, antes de qualquer chamada externa |

**O que isso decide:**

- **RF-05 está de pé**: listar é barato, completo e **não gera visita nem consome cota**. Não precisa de
  amostragem, nem de "ler por dias".
- **`limit` é um pedido, não uma promessa**: `limit=50` devolveu **49**; `limit=500` devolveu **480**. Quem
  paginar tem de ir pelo `cursor` até ele vir `null`, **nunca** contar páginas por divisão.
- **A empresa NÃO vem da lista** (RF-07 e RF-18 já diziam isso) — ela só existe depois do enriquecimento.
  Qualquer plano que suponha filtrar por empresa antes de enriquecer está errado.
- **`headline` preenchida ≠ `headline` útil**: o mínimo medido foi **1 caractere**. Pré-filtro por headline
  teria descartado gente por ela não ter escrito nada no perfil.
- **`created_at` é a data em que vocês se conectaram** — material honesto para o copy, e de graça.
- **Não é estreia do endpoint:** a edge `unipile-accept-reconcile` já chama `GET /users/relations` em
  produção, no cron `ob_li_accept_reconcile` (`0 */6 * * 1-5`). O caminho é conhecido do motor.

### ✅ (b) Enriquecer perfil e empresa sem sessão — PROVADO

`APIFY_API_TOKEN` foi criado nos Edge Function Secrets em **13/10** e as duas ações rodaram contra os atores
reais. Perfis usados: o da própria Karime (quem autorizou) e um perfil público (`williamhgates`); empresas:
Microsoft e Luby. **Nenhum cookie nosso em nenhuma das chamadas.**

| Ação | Ator | HTTP | Tempo | Linhas | Campos que importam |
|---|---|---|---|---|---|
| `apify_profile` | `harvestapi~linkedin-profile-scraper` | 201 | **4.866 ms** / 2 perfis | 2 | `experience` · `currentPosition` · `organizations` · `education` · `profileTopEducation` · `skills` · `topSkills` |
| `apify_company` | `harvestapi~linkedin-company` | 201 | **7.586 ms** / 2 empresas | 2 | `industries` · `employeeCount` · `employeeCountRange` · `locations` · `description` · `specialities` · `foundedOn` · `website` · `tagline` · `followerCount` · `universalName` · `phone` |

**O que isso decide:**

- **RF-07 está de pé**: experiência, formação, competências, indústria, porte e sede **existem** por esse
  caminho — justamente o que a Unipile não entrega no nosso plano (ver a seção seguinte).
- **O contrato de entrada é POR ATOR, não por família.** O de perfil quer `queries`; o de empresa quer
  **`companies`** (URLs) ou `searches` (nomes). Mandar `queries` para o de empresa devolve **201 com zero
  linhas** — foi o que aconteceu na primeira tentativa.
  ⚠️ *Superado pela 3.1 (CX-34/CX-35, `README.md`):* o ator de perfil aceita `queries` **e** `publicIdentifiers`; a
  `ob-cx-enrich` usa `publicIdentifiers` com `profileScraperMode` fixado em "no email".
- **201 com zero linha não é sucesso.** A sonda dizia `ok: true` porque o HTTP estava bom; foi corrigida para
  `ok: items.length > 0` + `motivo: "zero_linhas"`. É a mesma armadilha do `catch {}` vazio: resposta boa,
  dado nenhum, diagnóstico errado. Quem escrever o adaptador de produção **tem de tratar lista vazia como
  falha**, não como "essa pessoa não tem dados".
- **O caminho síncrono NÃO serve para a rodada inteira.** A sonda usa `run-sync-get-dataset-items`, que a
  Apify documenta com teto de **300 s**: passando disso a requisição HTTP devolve **408** e **a execução
  continua rodando em segundo plano** — ou seja, você paga o run e perde o resultado. Dois perfis levaram
  ~5 s; **quanto 811 levam é medição, não extrapolação**, mas a Especificação Técnica deve partir de **run
  assíncrono** (`POST /v2/acts/.../runs`, depois `GET /v2/actor-runs/{runId}` ou webhook) e leitura do
  dataset. Edge function tem o seu próprio limite de tempo, então o padrão a copiar é o do
  `ob-enrich-leads`: lote, orçamento e retomada.
- `originalQuery` e `requestId` voltam na resposta: é por aí que se casa a linha com a conexão que a pediu.
- **Observação para outra feature:** o ator de empresa devolve `phone` da empresa. Pode interessar à tarefa
  4.0 do [`../cold-call/`](../cold-call/CLAUDE.md), que hoje planeja telefone via Apollo. Não foi avaliado
  aqui — é só um ponteiro.

Custo medido em preço de tabela: a rede de 811 pessoas sai por **~US$ 3,24** de perfil mais ~US$ 2,40 de
empresa. A meta do PRD (abaixo de US$ 15 por rodada) tem folga grande. ⚠️ *Superado pela 3.1 (CX-34):* a empresa
custa US$ 0,004 por item + 0,00005 por run, então o pior caso da rede é **US$ 3,24 de empresas** (US$ 6,49 no total).

### Por que o Apify entra, e por que não é só velocidade

`v2/FEATURE-analise-perfil-do-prospect.md` e a linha do `ob-profile-insights` no
[`../INDEX.md`](../INDEX.md) registram o mesmo fato: **`with_sections` não funciona no nosso plano da API
Unipile**. Ou seja, "o Sobre, a experiência detalhada e as competências" **não existem** pelo caminho da
Unipile, em nenhuma velocidade. A leitura sem sessão não é um atalho de performance — é **a única fonte**
desses campos. (A Unipile recomenda ~80–100 leituras de perfil por conta por dia; aqui esse teto nem entra
em jogo, porque a conta não é usada para ler.)

## A fronteira que organiza esta feature

```
LISTAR  → só pela sessão conectada (dado privado; scraper sem cookie não vê a sua rede)
LER PERFIL → NUNCA pela sessão (visita, notificação e risco de restrição na conta que vai assinar)
```

Essa divisão é o requisito, não uma preferência de implementação. **Nenhum cookie de conta real
(`li_at`, `JSESSIONID`) em ferramenta de terceiro** — foi avaliado e recusado: o risco cairia sobre a conta
do dono da rede, que é quem assina as mensagens, e se ela for restringida a campanha morre com ela.

## Arquitetura: Supabase-native. Clean Architecture não se aplica

Igual ao resto do motor, e por igual motivo: o valor desta feature é **reusar as primitivas provadas** do
`ob_*`. Regra de negócio em plpgsql; edge function é adaptador fino (HTTP entra, provedor sai, resultado
grava); a skill é roteiro de conversa, não camada de aplicação. Sem entidades/casos de uso/repositórios,
sem ORM, sem build local, sem camada de serviço — as RPCs **são** a API.

## Não reimplementar o que o motor já faz

| Precisa de | Já existe |
|---|---|
| Campanha, cadência, matrícula, janela, parar-ao-responder, status | `ob_campaigns` / `ob_sequences` / `ob_steps` / `ob_enrollments` / `ob_load_campaign` / `ob_tick` |
| Enriquecer pessoa e empresa por provedor pago, com `dry_run` e teto de crédito | edge `ob-enrich-leads` (Apollo) + `ob_enrich_candidates` / `ob_enrich_apply` — **o padrão de orçamento a copiar** |
| Ler perfil e posts de uma pessoa, destilar com IA e **cachear** | edge `ob-profile-insights` (cache 30 d por `provider_id`) — prior art do **cartão de voz** (RF-23) |
| Listar as próprias conexões | edge `unipile-accept-reconcile` (já em produção) |
| Supressão: opt-out, descadastro, não-contatar, bounce | `ob_lead_opt_out`, `ob_is_suppressed`, `ob_suppression`, as colunas de `ob_leads` |
| Empresa bloqueada, com as 6 razões | `block_company` + a skill `/bloqueio` |
| Ingerir planilha **no servidor**, sem passar pelo chat | edge `ob-ingest-leads` (CSV, parse/dedup/enroll server-side) — é o caminho do RF-19 |
| Ritmo e tetos por conta | `li_senders` (`daily_message_cap`, `read_tokens`, janela por mercado) |

## Não negociáveis (herdados)

- **Sempre `dry_run` antes de mutar produção.** Rodar, reportar os contadores em português, esperar um "sim"
  explícito, só então valer. É a regra mais antiga do motor.
- **Criar `paused`, ativar por último.** `draft` **não** impede envio; só `paused` impede. Carregar lead em
  campanha não pausada dispara no tick seguinte.
- **Nunca inline de CSV.** Não `Read` de arquivo de leads, não `INSERT` linha por linha, não raciocinar sobre
  duplicata linha a linha. Parse, validação e dedup são server-side.
- **Idioma explícito** por toque (`ob_steps.content.language`). Sem ele, o e-mail cai em `en-US` fixo e o
  LinkedIn cai no mercado da conta. O RF-26 manda **perguntar** o idioma da rodada.
- **Segredo mora no Vault ou em Edge Function Secret, nunca em arquivo e nunca em GUC.** Toda edge roda
  `verify_jwt=false` e **falha fechado** no header (`x-li-secret` / `x-ob-secret`).
- **Mensagem enviada no LinkedIn não volta.** Não existe desfazer; o texto aprovado é definitivo.
- **Tudo em `pbvjsixlqnuzcnqahbxu`.** Nunca outro projeto.
- Idioma dos docs e de toda saída para o usuário: **pt-BR**.

## Sistemas vivos — não perturbar

As contas que esta feature vai ler **são as mesmas** que mandam o outbound ao vivo: 15 em `li_senders` (conferido 14/10),
**10 ativas** (9 `us`, 1 `br`), teto de 15 a 55 mensagens/dia, e **8 delas com campanha ativa** (conferido
13/10; uma tem 4). Só duas contas ativas estão sem campanha no ar — Karime Kumagai e Alon Lubieniecki —, e a
prova rodou na da Karime, que é quem autorizou ler a própria rede.

Listar relations não gasta cota nem gera visita (provado acima), mas **mandar mensagem gasta**: uma campanha
desta feature concorre pelo `daily_message_cap` da conta com o que já está no ar. O RF-29 manda usar o teto
da conta como está — não subir teto para a rodada andar mais rápido.

Parada de emergência, quando existir campanha desta feature:

```sql
UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';
```

## Lições já pagas, que valem aqui

- **Premissa de viabilidade em PRD é hipótese até alguém chamar a API.** "Undo é viável: a Unipile remove
  reação" sobreviveu ao PRD, ao tech spec e a quatro arquivos de tarefa, e era **falsa** para a nossa
  instância. Custou o RF-11 da rotina de engajamento. Daí o RF-33 vir **antes** do esquema — e daí a parte
  (b) travar a construção em vez de virar nota de rodapé.
- **Doc de provedor descreve o produto dele, não a sua instância.** v1 × v2, host dedicado × compartilhado,
  qual chave autentica onde, e **quais campos o seu plano libera** (`with_sections`!) só a chamada real diz.
- **`catch {}` vazio + fallback silencioso transforma falha transitória em diagnóstico errado permanente.**
  Dois bugs do poller IMAP foram mal diagnosticados por dias assim. Por isso a sonda devolve
  `secret_ausente` (configuração) e não um `ok:false` genérico.
- **O tempo da falha diz a natureza dela:** ~1 s = credencial recusada; 20 s de silêncio = conta ou serviço
  desativado. Não rotacione senha quando o sintoma é silêncio.
- **Verifique o doc contra o banco antes de construir em cima dele.** Quatro afirmações do tech spec da
  rotina de engajamento já eram falsas quando foram conferidas.
- **`supabase-js` não lança em erro de PostgREST** — devolve `{data:null, error}`. Confira `error`.

## Por onde começar

| Preciso de | Leia |
|---|---|
| O que a feature faz e o que está fora | [`tasks/prd-campanha-conexoes/prd.md`](tasks/prd-campanha-conexoes/prd.md) |
| Contrato do motor: tabelas, colunas, tipos de toque, armadilhas | [`../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`](../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md) |
| O SQL exato de criar, carregar e lançar campanha | `.../motor-outbound-base/references/sql-receitas.md` |
| **Como falar com o usuário** (a regra de UX em pt-BR) | `.../motor-outbound-base/references/como-falar-com-usuario.md` |
| Copy, variáveis e idioma por canal | `.../motor-outbound-base/references/copy-guia.md` |
| Estado do motor: migrations, edges, crons, secrets | [`../INDEX.md`](../INDEX.md) |
| Toda credencial e onde ela mora | [`../../../CREDENCIAIS.md`](../../../CREDENCIAIS.md) |
| O modelo de feature a copiar (PRD → techspec → tarefas → review → QA) | [`../engajamento/CLAUDE.md`](../engajamento/CLAUDE.md) |
| Prior art de leitura de perfil e cache de digest | `../../FEATURE-analise-perfil-do-prospect.md` |

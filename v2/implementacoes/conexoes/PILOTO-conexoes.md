# Piloto do RF-34 — registro (tarefa 9.0)

Números e ressalvas do piloto de `/gerar-campanha-conexoes`. Cada número tem a consulta que o produziu; nada aqui é
estimativa sem estar escrito como tal.

## 9.1 — O terreno no dia (16/10/2026, 11:50 de São Paulo, sexta)

### Conta, campanhas no ar, teto e janela

| O que | Medido |
|---|---|
| Conta do piloto | **Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`), `market='br'`, ativa |
| `daily_message_cap` | **40** — nenhuma campanha **ativa** na conta (duas **pausadas**: "IA Agêntica – Mão de Obra Infinita – BR – Daniel – Ago/26" e "Piloto passos de engajamento – Karime – Set/26"). O teto não é dividido com ninguém hoje |
| Janela | `br` = seg–sex, 9h–18h `America/Sao_Paulo`; às 11:50 de sexta, **dentro** |
| Outras contas ativas | 10 (9 `us`, 1 `br`); Alon segue sem campanha **ativa** (7 pausadas) |
| Crons | `ob_tick_linkedin` `*/2 * * * 1-5` · `ob_cx_enrich_poll` `17,27,47,57` · `ob_cx_sync_supressao` `25,55` · `ob_cx_sheet_purge` `45 7 * * *` — todos ativos |

### A rodada que já existe

`e57624d3` (`modernizacao-de-legado`, pt-BR, teto US$ 15, corte 70) está em **`enriquecendo`** desde 15/10 00:13
UTC: **811** conexões `listado`, **5** perfis e **5** empresas lidos (o teste de integração da 3.0, US$ 0,0401).
Nenhum outro perfil está guardado (`ob_cx_profiles` = 5 linhas no total).

⚠️ **A triagem só roda com a rede inteira lida** (`ob_cx_screen` levanta `enriquecimento_incompleto` se houver run
aberto, pessoa `listado` sem perfil ou empresa a buscar). Logo o piloto "de 5 pessoas" **pela skill** é: ler os 811,
triar, pontuar, e chegar a 5 na revisão 1. Não existe caminho da skill que trie só os 5 lidos.

### `notify=false` na verificação de 1º grau — conferido no **publicado**

`unipile-push` **v34** (publicada; `ezbr_sha256 f905551b…`), ação `lookup`:

```ts
fetch(`${B}/users/${encodeURIComponent(identifier)}?account_id=${encodeURIComponent(accountId)}&notify=false`, { headers: H })
```

✅ A verificação de conexão vai com `notify=false`. Ressalva registrada, não decidida aqui: o `lookup` grava a resposta
inteira do perfil em `li_outbox.prompt_inputs.person` — comportamento do motor para todas as campanhas, não desta
feature.

### O freio: a cota de mensagem é conferida DEPOIS do rascunho

Leitura do `ob_tick` publicado (`md5(prosrc) = c2445bab260ced0b2e0de57fb0df615c`, 53.370 caracteres), ramo
`MESSAGE / INMAIL`, na ordem em que roda:

1. conta atribuída, conta ativa, **janela**, URL, `ob_is_suppressed(url,'linkedin_url')`;
2. **cria o `li_outbox`** (com `prompt_version = content.prompt_id`, `language = content.language`);
3. `lookup` se `network_distance` nulo (adia 3 min);
4. para 1º grau, ignora `content.days` (CX-63);
5. **`gen-li-copy`** se o passo não tem `body_text` → grava `li_outbox_steps.body_text` (adia 3 min);
6. **só então** `ob_li_budget(conta).messages_left` — `= daily_message_cap − mensagens com sent_at hoje`; se `<= 0`,
   adia **3 h** e conta `skipped_cap`;
7. `ob_li_reserve_action` (token bucket) e o `net.http_post` da ação `message`.

**Resposta:** `daily_message_cap = 0` **impede o envio sem impedir** a criação do `li_outbox`, o `lookup` e a
geração do texto — com a campanha **ativa** e dentro da janela. Campanha `paused` ou fora da janela sai no passo 1,
antes de tudo (C4). `dry_run` sai antes do passo 2.

### Correção ao texto da tarefa: a verdade do envio de **mensagem** não é `connection_sent_at`

`unipile-push` v34, ação `message`, em sucesso: `li_outbox_steps` ← `status='sent'`, `sent_at`, `unipile_message_id`,
`unipile_chat_id`; `li_outbox` ← `msg1_sent_at`, `unipile_chat_id`. **`connection_sent_at` só é escrito na ação
`invite`.** É também `li_outbox_steps.sent_at` que o `ob_li_budget` conta. A parte 2 da prova lê `sent_at`. O texto
que sai é `body.text ?? step.body_text ?? row.first_message` — sem `text` no corpo vindo do tick, **é o
`body_text`**.

### O destinatário interno e a Luby no `block_company`

O `ob_tick` **não** consulta `block_company` (nem `ob_eng_lead_suppression`) — só `ob_is_suppressed` por URL. O
bloqueio da Luby (CX-42) vive na triagem (`ob_cx_screen`) e na carga (`ob_cx_build_campaign`, reconferência da 7.0).
Consequência: um colega da Luby **não passa pela skill** — é cortado como `empresa_bloqueada`. A parte 2 com
destinatário interno precisa de um caminho fora da rodada, ou de outro desenho (decisão da dona, abaixo).

### Sondas e edges

| Edge | Estado |
|---|---|
| `ob-probe-conexoes` | ✅ não existe mais em `list_edge_functions` |
| `ob-cx-probe-apify` | ⚠️ **ainda publicada** (v2, só responde 410) — apagar pelo painel |
| `ob-cx-list` v3 · `ob-cx-enrich` v2 · `ob-cx-ai` v7 · `ob-cx-sheet` v4 | as versões documentadas |
| `li-first-connections` v1 | fora do escopo desta feature (ver README) |

### Custo de referência para decidir (medido, `ob_cx_cost_daily`)

| Fonte | Medido | Projeção para a rede de 811 |
|---|---|---|
| Apify perfil + empresa | US$ 0,0401 por 5 pessoas | pior caso US$ 6,49 (`plan` da 3.0) |
| Nota (Haiku + juiz) | US$ 0,0007–0,0011 por chamada | ~US$ 1–2 se ~todos passarem a triagem |
| Copy (Sonnet + juiz) | US$ 0,0677 por 2 pessoas | ~US$ 0,17 para 5 |
| Cartão de voz | já aprovado (reuso, US$ 0) | — |

### Suítes das tarefas 1.0–8.0, de novo, do arquivo (16/10)

**Node** (`node <arquivo>`, md5 = `tr -d '\r' | md5sum`, 12 primeiros):

| Suíte | md5 | Placar | Mutantes |
|---|---|---|---|
| `008` ob-cx-list | `2a7efdcb07e3` / `d89b25edb8c0` | 32/32 | 15/15 |
| `011` ob-cx-enrich | `9391ea152354` / `d83f975eb8b1` | 37/37 | 35/35 |
| `020` ob-cx-ai (nota) | `14ab1e53e8c4` / `ea11de9fd099` | 36/36 | 45/45 |
| `021` ob-cx-sheet | `29c1f4258986` / `c278df68f70a` | 23/23 | 28/28 |
| `027` ob-cx-ai (voz, copy) | `64201bbcbfd0` / `cb052f0ad640` | 32/32 | 52/52 |
| `028` ob-cx-sheet (revisão 2) | `eb640d53a8cb` / `a68474054783` | 11/11 | 14/14 |
| `036` skill | `be0a979608c9` / `24750d34c2e6` | 24/24 | 27/27 |

**SQL** (envelope `do $wrap$ … raise warning '[ARQUIVO md5 %]' … execute v_src`; md5 que o **banco** calculou,
lido em `query_logs` `%ARQUIVO md5%`, igual ao `tr -d '\r' | md5sum` do disco nas 19 execuções; placar em `%PLACAR%`):

| Suíte | md5 (arquivo = banco) | Placar | Hora (UTC) |
|---|---|---|---|
| `003` copy fixa | `0091c3bd…` | 11 OK, 2 pulados (o gatilho `002` não está instalado) | 17:15 |
| `004` esquema | `56c7079f…` (ajustada) → **`4156f1b4…`** (review m2) | **38/38** e **38/38** | 17:51 · 20/10 01:31 |
| `005` catálogo e rodada | `7d785272…` (ajustada) | **22/22** | 17:52 |
| `006` blindagem | `35bbc9cf…` | 12/12 | 17:21 |
| `007` listagem | `a55223fc…` | 22/22 | 17:22 |
| `009` enriquecimento | `aa3b7304…` | **29/29** (2ª rodada) | 17:54 |
| `010` cron do enriquecimento | `7dbdcf9f…` | **7/7** (2ª rodada) | 17:55 |
| `013` triagem | `d40e85e2…` | 15/15 | 17:28 |
| `014` paridade | `8fb3ce7d…` | 6/6 (2.376 leads, 0 divergentes) | 17:29 |
| `015` nada vivo mudou | `6e75f728…` | 5/5 | 17:29 |
| `018` revisão 1 | `2955524f…` | 28/28 | 17:32 |
| `025` voz, copy, revisão 2 | `5df4e165…` | 35/35 | 17:36 |
| `030` campanha pausada | `04dd0234…` (ajustada) → **`426f7312…`** (review m1) | **30/30** e **30/30** (600 pessoas em 6,9 s e 7,5 s — o teto da asserção é 8 s) | 17:59 · 20/10 01:35 |
| `035` receitas × banco | `48d24268…` | 20/20 | 17:42 |

`004…apagamento` segue **não rodada** (tem `DELETE`; só pelo SQL Editor) — a pendência da 1.0.

**As cinco que não fecharam na 1ª passada, e por quê** (nenhuma era defeito de produção):

- **`009` (caso 26) e `010` (caso 01)** exigem `ob_cx_enrich_has_work() = false` — e às 17:25 a leitura **real** da
  rodada `e57624d3` ainda colhia empresas. Rodadas de novo às 17:54 com `has_work = false`: verdes, **sem mudar uma
  linha** (mesmo md5).
- **`004` (casos 13 e 14) e `005` (caso 16)**: fixture velha. A 6.0 criou `ob_cx_rounds_copy_params_required_check`
  (`copy`/`revisao2`/`campanha_pausada`/`ativada` exigem `copy_toques` e `copy_char_limit`), e as CHECK são avaliadas
  em **ordem de nome** — `copy_params…` vem antes de `voice_required…`. As duas suítes da 1.0 nunca tinham sido
  rodadas depois da 6.0. Ajuste: as fixtures declaram `copy_toques = 2, copy_char_limit = 600` (4 linhas), e cada
  caso volta a isolar a CHECK que testa.
- **`030` (caso 24)**: 388 funções fora de `ob_cx_*`, contra 385 congeladas. As 3 a mais são de **outra frente** —
  `li_buscar_conexoes`, `li__coletar`, `li__atualizar_campos_mensagem` (migrações `li_buscar_conexoes*` e
  `li_conexoes_campos_mensagens*`, 16/10). **Sem elas, as 385 dão o md5 congelado `8d7f72d5…`** (conferido), e
  nenhuma das 388 chama as funções desta feature. A suíte passou a excluir as três pelo nome, com o motivo escrito. As
  10 funções vivas conferidas por nome (`ob_tick` `c2445bab…`, `ob_li_budget`, `ob_load_campaign`, …) bateram já na
  1ª passada.

⚠️ **`036` caiu para 23/24 depois de uma edição externa** da `SKILL.md` (Etapa 4 sem "sim" para gravar a lista); a
edição foi desfeita com o "pode" da dona (19/10) e a `036` voltou a **24/24, 27/27 mutantes** (`be0a979608c9`).

## 9.2 — O piloto, pela skill

Rodada `e57624d3`, conduzida pelas receitas e blocos da skill **da branch** (o plugin instalado na máquina é o 0.3.0 do
cache — ver 9.7). Autor em todo registro: `Karime (sim no chat, DD/MM/2026)`, nome dado por ela.

| Momento (UTC) | Etapa | O que aconteceu |
|---|---|---|
| 16/10 17:01:51 | 5 — ler os perfis | "pode começar" da dona; 2 runs de perfil (500 + 306) |
| 16/10 17:17 | colheita | 806 perfis colhidos pelo cron; 478 empresas disparadas sozinhas |
| 16/10 17:27 | colheita | empresas colhidas; `plan.completo = true`, 811/811 com perfil |
| 16/10 19:15:20 | 6 — triagem | "pode" da dona; **662 seguem**; 119 `sem_empresa`, 30 `empresa_bloqueada` (inclui o Wagner); marcados 2 `em_campanha`, 0 `ja_respondeu`; limite 32 opt-out só por e-mail |
| 19/10 13:17–13:46 | 7 — nota | "sim" da dona; 35 chamadas à edge (136 eventos `pontuacao_lote`), **1.352 chamadas pagas, US$ 1,27** (projeção era US$ 0,63: a barreira reprovou **891 de 1.352 = 65,9%** das respostas e cada pessoa tem 3 tentativas) |
| 19/10 13:46 | 7 — corte | **ninguém passa o 70**: 461 com nota (mín 2, máx **40**, média 10,8); **201 `nota_sem_lastro`** (30%, 26 com cargo de decisor) |
| 19/10 | 7 — corte | dona escolhe **25** (25 passam; 12 no Brasil — com 30 ou 35 seriam só 3 no Brasil, e o idioma é pt-BR) |
| 19/10 | 8 — revisão 1 | 1 em outra campanha (marcada); planilha de 25 para `Downloads`; volta: **5 iguais, 20 removidas, 0 pendentes**; remoção em massa confirmada; `aprovadas_sem_ajuste_pct = 20`; arquivos apagados do Storage (2) |
| 19/10 | — | **decisão da dona: nenhuma mensagem real para as pessoas do piloto** (ver "Decisões", item 4) |
| 19/10 | 9 — voz | cartão **já aprovado** por ela em 15/10 (`a1f5b357…`), reusado sem custo; congelado na rodada |
| 19/10 21:26 | 10 — copy | 2 mensagens, até 600 caracteres (sugestão aceita); **4 de 5 com texto**, 1 `copy_sem_lastro` (3 reprovações por `empresa_de_outro_perfil`); **US$ 0,10** (projeção 0,07) |
| 20/10 00:05 | 11 — revisão 2 | planilha de 4 para `Downloads`, devolvida **sem alteração**: 4 iguais, 0 reescritas; `maior_texto = 409`, limite sugerido 450; aplicada (8 textos com `copy_md5`); arquivos apagados (2) |
| 20/10 ~00:20 | 12 — campanha pausada | 2 mensagens, 4 dias úteis (só o `wait`), nome `[PILOTO] Conexões Karime – Legado – Out/26`; simulada e gravada: **`0ef9752f-977f-4c99-bed9-4487fa249cd6`**, `paused`, 4 matrículas, 0 vetados na carga, **`passos_template=2`, `bloqueia=0`, `tokens=[cxe57624d3_t1, cxe57624d3_t2]`**, 409/450 e 226/249 caracteres |
| 20/10 00:26 | — | campanha **arquivada** (decisão da dona); **nunca foi ativada** |
| 20/10 | — (review M3) | com o "sim" da dona: as 4 matrículas da piloto → **`expired`** (`next_run_at` nulo; antes estavam `active` com o texto pronto — um `UPDATE … 'active'` genérico as faria enviar em ~5 min); a rodada → **`abortada`** (evento `rodada_abortada`, libera as 4 pessoas para uma rodada futura da mesma oferta); a campanha-teste do Wagner → **`archived`** |

⚠️ **Achado de calibração (vai para a 9.6 e vira dívida):** a nota desconta de todos a mesma coisa — "o perfil não
mostra sistema legado nem experiência com modernização" —, evidência que perfil de LinkedIn quase nunca traz. Chief
Digital Officer de seguradora de 5–10 mil funcionários e Deputy CEO de corretora ficaram em 40. Corte simulado (sem
pagar de novo, `ob_cx_score_recut`): 40 → 4 · 35 → 7 · 30 → 9 · 25 → 25 · 20 → 54 · 15 → 124.

**Leitura da rede inteira: 25 min 10 s de ponta a ponta** (do `run_reservado` às 17:01:53 ao `enriquecimento_concluido` às 17:27:03) (a estimativa do `plan` era 56 min + até 20 de espera) e
**US$ 5,17** gastos na rodada (US$ 5,13 nesta leitura; o pior caso projetado era US$ 6,45).

### Decisões da dona sobre o desenho do piloto (16/10)

1. **Ler a rede inteira e ficar com 5 na revisão 1**, continuando a rodada `e57624d3` — é também o que mede as metas
   de tempo e custo.
2. **Freio da parte 1: `daily_message_cap = 0` na conta dela**, com a campanha ativada: o tick gera os textos pelo
   caminho real e para no passo 6; comparados os md5, o limite volta a **40** com o "sim" dela. Baixar o teto a zero
   não fere o RF-29 (que proíbe **subir**), e nenhuma campanha ativa usa a conta.
3. **Parte 2: campanha-teste à parte**, uma pessoa da Luby que consentiu e é conexão da conta, montada com o mesmo
   mecanismo de copy fixa (três linhas por toque), fora da rodada — o tick não consulta `block_company`.
4. **(19/10) Nenhuma mensagem real para as pessoas do piloto.** Supera o item 2: a campanha **não é ativada nunca** —
   nem com o limite em zero —; a parte 1 vira o desenho original (rascunho de teste + `gen-li-copy` chamado direto,
   campanha pausada), e a campanha é arquivada no fim. O que só a ativação provaria (o tick criando o rascunho com
   `prompt_version` e `language` certos) já está provado pela parte 2. **O go-live da 9.5 não acontece** — ressalva.
5. **(19/10) A edição externa da `SKILL.md`** (Etapa 4 sem "sim") **foi desfeita** com o "pode" dela: contradizia o
   bloco `REDE` e a trava 1. `036` de volta a 24/24 (27/27).

## 9.4 — Prova byte a byte, parte 2: um toque real para destinatário interno (19/10)

Campanha-teste **`[TESTE] Conexões – envio interno (Wagner) – Out/26`** (`b967938c-d3a1-4f29-aba5-bbf135783a4d`),
montada fora da rodada pelo molde do `ob_cx_build_campaign_exec` — SQL em
[`PILOTO-parte2-wagner.sql`](PILOTO-parte2-wagner.sql). Destinatário: **Wagner Lopes** (`wagnerprofile`), conexão de
1º grau da conta, **consentimento informado pela dona no chat em 19/10** (registrado na descrição da campanha). Texto
escrito por mim e **aprovado pela dona**, com acento e linha em branco de propósito.

| Momento (UTC) | O que | Prova |
|---|---|---|
| ~13:29 | montada **pausada** (simulação com rollback antes) | `ob_copy_fixa_status`: `passos_template=1`, `bloqueia=0`, `tokens=[cxtestewagner_t1]`, 262/289 caracteres; md5 da variável = aprovado |
| 13:43:59 | **ativada com o "sim" da dona** | `update … status='active'` |
| ≤ 13:47 | tick criou o `li_outbox` + `lookup` | `network_distance=FIRST_DEGREE`, `prompt_version=cxtestewagner_t1`, `language=pt-BR`, `person_id` nulo |
| ≤ 13:49 | `gen-li-copy` (modo template) | `li_outbox_steps.status=copy_ready`, **`md5(body_text) = 029a0bf69cdc7d77acfb8553c2f21a43`** = o aprovado, 262 caracteres |
| **13:52:09** | **envio** | `status=sent`, `sent_at`, `unipile_message_id` e `unipile_chat_id` preenchidos, `msg1_sent_at`, evento `li_message_sent`, `attempts=0`; resposta da edge 200 `{ok,raw,status,chat_id}` (forma, em `net._http_response`); `connection_sent_at` nulo, como previsto |

**O que está provado:** a corrente inteira do motor — rascunho, verificação de 1º grau, geração pelo modo template e
envio — com o texto **idêntico por md5** ao aprovado em cada elo que guardamos. A edge envia literalmente
`step.body_text` (`unipile-push` v34). **O que não está provado por md5:** o texto como o LinkedIn o guardou —
`li_linkedin_messages` (outra frente) não guarda texto, e ler de volta exigiria uma chamada nova à Unipile. Fica a
**confirmação humana** do recebimento (acentos e quebra de linha).

**Depois do envio:** o Wagner **respondeu às 13:59:59 UTC** (8 min depois), e o motor parou a matrícula pelo
parar-ao-responder — `enrollment_stopped_reply`, matrícula `replied`, nenhum toque a mais. É a prova de ponta a ponta
do RF-29 numa campanha desta feature, e a resposta na mesma conversa confirma que a mensagem chegou.

## 9.3 — Prova byte a byte, parte 1: o gerador sobre os 4 do piloto, sem envio (20/10)

SQL da fixture e da comparação em [`PILOTO-parte1-fixture.sql`](PILOTO-parte1-fixture.sql). A suíte `024_ob_cx_e2e.test.sql`
que a 9.0 propunha **não foi criada**: o E2E desta feature é o piloto na infraestrutura real (com gasto pago e conta viva), e
o que ele prova está registrado aqui, com a consulta de cada número — uma suíte que o repetisse precisaria pagar a Apify e
a IA a cada rodada.

Campanha `0ef9752f…` **pausada** (trava no SQL: aborta se não estiver `paused` ou se já houver rascunho). Para cada uma
das 4 matrículas, o **mesmo `INSERT` do `ob_tick`** (ramo `MESSAGE`): `li_outbox` com `person_id` do lead (nulo),
`prompt_version = content.prompt_id` do 1º toque, `language = 'pt-BR'`, `li_queued`, `ob_enrollment_id`; e as duas
linhas de `li_outbox_steps` (`step_no` = `sort_order` 0 e 2, `prompt_version` do toque, `pending`). Depois, o
**`gen-li-copy` publicado (v38)** chamado direto, `{outbox_id, step_no}`, **com o corpo da resposta descartado**
(`curl -o /dev/null`): o texto não passou pela conversa. 8 chamadas, 8 × HTTP 200 (00:25 UTC).

Rascunhos: `363bf993…`, `50cbd9ca…`, `86d795ff…`, `d006e1ab…` (ficam como registro; a campanha está arquivada, e o
`ob_cx_activate` recusaria ativá-la — hoje com `campanha_nao_pausada`, porque está arquivada; e as 4 matrículas estão `expired`).

| Lead | Toque | `md5(body_text)` = `copy_md5` da revisão 2 | `body_text` = variável do lead | `llm_model` | `char_count` = tamanho | `sent_at` |
|---|---|---|---|---|---|---|
| `08271826` | 1 / 2 | ✅ / ✅ (409 / 226) | ✅ / ✅ | nulo | ✅ | nulo |
| `0e99ab4a` | 1 / 2 | ✅ / ✅ (337 / 215) | ✅ / ✅ | nulo | ✅ | nulo |
| `6002f6d7` | 1 / 2 | ✅ / ✅ (403 / 196) | ✅ / ✅ | nulo | ✅ | nulo |
| `dbc43807` | 1 / 2 | ✅ / ✅ (336 / 178) | ✅ / ✅ | nulo | ✅ | nulo |

**8 de 8 idênticos.** A referência é o `copy_md5` gravado **na aprovação** (o texto que voltou da planilha), não o
texto do lead — as duas pontas são independentes. `llm_model` nulo = nenhum modelo tocou no texto; `char_count` igual
ao tamanho = nada cortado; nenhuma linha `sent`.

**Lidos no código publicado do `gen-li-copy` v38 para desenhar a fixture:** sem `campaign_id`, o prompt de cada toque
vem de `li_outbox_steps.prompt_version` (por isso a linha do passo é obrigatória, como o tick faz); o modo template é
`template_message` com `{(\w+)}` trocado pelos campos de `ob_leads` + `variables`, cortado em `msg_char_limit`.
⚠️ **Fora do escopo, do motor:** o `gen-li-copy` **não confere segredo nenhum** (`verify_jwt=false` e nenhum header
exigido) — quem souber um `outbox_id` faz o gerador rodar, e no modo `ai` isso gasta OpenRouter.

## 9.5 — Go-live: **não feito, por decisão da dona** (19/10)

A campanha do piloto **não foi ativada** — a dona não quis mensagem real para as 4 pessoas. O que a 9.5 pedia e onde
ficou:

| Item da 9.5 | Situação |
|---|---|
| ativar com o "sim" | não feito (decisão); campanha **arquivada** em 20/10 00:26 UTC, nunca ativa |
| acompanhar os primeiros envios | feito **na campanha-teste** (9.4): rascunho → 1º grau → texto → envio → resposta → parada |
| `/campanha-status` mostra a campanha como qualquer outra (RF-31) | ✅ as duas campanhas aparecem em `ob_campaign_funnel` (fonte do status) com nome, status e matrículas |
| `ob_campaign_funnel` | ⚠️ **defeito do motor, fora do escopo:** `total_replied` conta `email_replied`/`li_message_replied`, eventos que **não existem** em `ob_activities` (o motor grava `enrollment_stopped_reply` — 87 — e `reply_received_no_stop` — 37). A resposta do Wagner aparece como **0**; e `reply_rate_pct` divide por `email_sent`, então é nulo para LinkedIn. **Vale para todas as campanhas**, inclusive e-mail |
| parada de emergência | `UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';` — não precisou |

## 9.6 — As metas do PRD, medidas

| Meta | Medido | Situação |
|---|---|---|
| ≥ 20% de resposta à 1ª mensagem | **não mensurável**: nenhuma mensagem foi a prospect (decisão da dona); a única enviada foi interna (1/1 respondeu — não conta) | ⚠️ ressalva. **Rodada seguinte: ≥ 100 mensagens enviadas** — com n = 100, o intervalo de 95% em torno de 20% fica em ±8 pontos (12–28%), o mínimo para separar "acertou" de "errou a seleção" |
| 0 visitas de perfil | listar não visita (2.0); perfis lidos **sem sessão** (Apify, 811 + 478 empresas); a verificação de 1º grau vai com **`notify=false`** (publicado, 9.1) e só rodou para o Wagner; a fixture da 9.3 não faz `lookup` | ✅ 0 visitas geradas pela análise |
| 0 contas restringidas | a conta da dona segue `active` em `li_senders` depois do piloto | ✅ (amostra de 1 conta, 1 envio) |
| ≥ 60% das linhas aprovadas sem ajuste | revisão 1: **20%** (5 de 25) — o corte 25 foi escolhido para **chegar a 5**, não por confiança na nota; revisão 2: **100%** (4 de 4, 8 textos, nenhuma reescrita) | ⚠️ ressalva: a revisão 1 não mede o que a meta quer, e a calibração da nota (abaixo) a derrubaria de qualquer jeito |
| 100% das mensagens com o texto aprovado | **8/8** no gerador (9.3) + **1/1** enviada (9.4), por md5 contra a aprovação | ✅ |
| 100% de rastreabilidade | 4/4 carregados com nota, justificativa, oferta (`offer_snapshot`), idioma (rodada) e `copy_md5`; **807 descartes, 0 sem motivo**; 170 eventos em `ob_cx_events` | ✅ |
| 0 mensagens para quem pediu para parar | 0 mensagens a prospects; a triagem não achou opt-out nesta rede (`opt_out = 0`) | ✅, mas **sem caso real exercitado** — o limite conhecido é o dos 32 opt-outs só por e-mail (CX-48) |
| < 1 dia útil até a campanha pausada (rede ≤ 2.000) | **tempo de máquina ~56 min** para 811: listar ~4 s (14/10) + ler perfis **26 min** + nota **29 min** + copy < 1 min + montar segundos. O relógio de parede do piloto **não foi medido contínuo** (16/10 → 20/10, com as paradas da dona e um fim de semana) | ✅ na máquina, por extrapolação linear ~2,5 h para 2.000; ⚠️ o tempo humano das duas revisões não foi medido |
| < US$ 15 por rodada de 1.500 | **US$ 6,54** para 811 (perfis 3,24 + empresas 1,93 + nota 1,27 + copy 0,10) ⇒ ~US$ 12 para 1.500, linear | ✅ apertado: a nota custou **2×** a projeção |

### Achados do piloto (viram dívida — nenhum corrigido na 9.0)

1. **Calibração da nota** (`ob_cx_score_v1` + `024b`): a nota desconta "o perfil não mostra sistema legado", que
   LinkedIn quase nunca mostra — máximo **40** em 461 pessoas, inclusive Chief Digital Officer e Deputy CEO de
   seguradoras grandes. Com o corte padrão (70), **nenhuma rodada desta oferta teria ninguém na planilha**.
2. **A barreira tira 30% da rede sem nota** (`nota_sem_lastro`, 201; 26 com cargo de decisor, um CTO) e ~60% das
   respostas pagas são reprovadas — por isso a nota custa o dobro da projeção. Reavaliar `juiz_sem_lastro` e
   `mais_de_uma_frase`.
3. **Copy:** 1 de 5 sem texto por `empresa_de_outro_perfil` três vezes — o redator insiste numa empresa que não é a
   atual.
4. **Motor (fora da feature):** `ob_campaign_funnel` nunca conta resposta (9.5); `gen-li-copy` sem segredo (9.3); o
   `lookup` do `unipile-push` grava o perfil inteiro em `li_outbox.prompt_inputs.person` (9.1, LGPD).

## Integração: o cron colheu e não colidiu com o `ob_tick` (`cron.job_run_details`, 16/10 17:00–17:31 UTC)

`ob_cx_enrich_poll` rodou às **17:17:00** (colheu os 806 perfis e disparou as empresas) e às **17:27:00** (colheu as empresas),
`succeeded`, ~0,05 s cada (o trabalho é da edge, chamada por `pg_net`). Os 16 `ob_tick_linkedin` da janela, todos em minuto par,
`succeeded` em 0,3–2,0 s — nenhum começou no mesmo minuto que o cron da feature. `net._http_response` foi auditado só em **forma**
(chaves, tipos, status) — nenhum texto de perfil ou de mensagem foi lido nesta tarefa.

## 9.7 — Publicação do plugin

Os arquivos da 9.0 foram commitados na branch `feat/conexoes-plugin-0.7.0` (sobre o `a36ca2f` da 8.0), a branch foi
para o `origin` e o PR foi aberto. **O merge, o `/plugin marketplace update` e a conferência numa sessão nova (`0.7.0`
visível, `/gerar-campanha-conexoes` existindo) são da dona** — o modo automático barra `gh pr merge` e push em `main`.
Na máquina dela, o plugin carregado nesta sessão ainda era o **0.3.0** do cache (`~/.claude/plugins/cache/luby-outbound/
outbound-campaigns/0.3.0`): o piloto foi conduzido pelas receitas da branch, não pela skill instalada.

Correção levada junto, achada no piloto (review M1): a skill de status contava o envio de LinkedIn **só por
`connection_sent_at`** — numa campanha só de mensagens (todas as desta feature) daria **0 enviados**. A consulta passou a
contar **mensagens por `li_outbox_steps.sent_at`** (conferida na campanha do Wagner: 0 convites, **1 mensagem**, 1
resposta), e o mesmo foi corrigido na base (`SKILL.md` gotcha 5, `contrato-motor.md` gotcha 5, `como-falar-com-usuario.md`),
no comando `/campanha-status` e no `CLAUDE.md` da raiz (CX-78).

## 9.8 — LGPD de encerramento e pendências

| Conferência | Resultado |
|---|---|
| Planilhas no Storage (`lead-imports/conexoes/`) | **0 objetos** (as 4 do piloto apagadas no `import`: `purga.apagados = 2` em cada revisão) |
| Payload cru do ator | nenhuma coluna `ob_cx_*` guarda o cru; `experience` = `{cargo, empresa, empresa_slug, inicio, fim}`, `education` = `{area, grau, instituicao, periodo}`; maior perfil 4,4 KB |
| Dataset da Apify | apagado pela colheita (`DELETE /v2/datasets/{id}`), mas o resultado só fica na resposta HTTP (~6 h) — **não conferível depois** (dívida) |
| Eventos (`ob_cx_events`) | só contadores e ids |
| `net._http_response` | lido só em forma; o pg_net guarda ~6 h |
| Planilhas locais | `Downloads
evisao1-quem-passou.csv` e `Downloads
evisao2-mensagens.csv` + as cópias no Drive: **da dona, a apagar por ela** |

### Onde o dado da rede mora, e por quanto tempo

| Onde | O quê | Prazo |
|---|---|---|
| `ob_cx_network` | nome, headline, `public_identifier`, `member_id`, data da conexão — 811 da conta da dona | sem prazo; atualizada a cada listagem |
| `ob_cx_profiles` | cargo, empresa, experiência e formação reduzidas, competências, local — 811 | **sem prazo** (RF-11: reusado na próxima oferta) |
| `ob_cx_companies` | dados da **empresa** (não da pessoa) — 482 | sem prazo |
| `ob_cx_enrich_requests` | a chave de cada pessoa pedida à Apify (`key`) — 811 perfis + empresas | some com a rodada (cascade) |
| `ob_cx_round_items` | nota, justificativa, copy e `copy_md5` por pessoa — 811 nesta rodada | some com a rodada (cascade); a rodada abortada fica como registro |
| `ob_cx_review_marks` | md5 do antes/depois de cada linha revisada | some com o item (cascade) |
| `ob_leads` (4 do piloto + 1 do Wagner) e `li_outbox(_steps)` | nome, URL, empresa, o texto aprovado em `variables`; `li_outbox_steps.prompt_inputs.lead` guarda o lead inteiro; `li_outbox.prompt_inputs.person` o perfil do `lookup` (Wagner) | do **motor**, sem prazo — o procedimento de apagar lead é de quem mantém o motor |
| `li_outbox.replied_at` / `reply_text` | o motor **guarda o texto da resposta** (o webhook grava `reply_text`; a do Wagner tem 1 caractere) | do motor, sem prazo |
| `li_first_connections` (+ `_csv`) | `raw jsonb` das conexões — **outra frente** (16/10), fora desta feature | — |

Procedimento de esquecer a pessoa: [`LGPD-esquecer-pessoa.sql`](LGPD-esquecer-pessoa.sql) (v2 depois do review M2:
chave `ob_cx_linkedin_ident` — 53/53 das chaves não-ASCII a partir do link percent-encoded, contra 0/53 da v1 —, `/in/ACoA…`
resolvido pela rede, `ob_cx_enrich_requests` incluída, `ob_cx_ai_calls` preservada, `pessoa_nao_encontrada`). **Não rodado.**

**Pendências fechadas aqui:** sonda `ob-probe-conexoes` ✅ apagada (não está em `list_edge_functions`).
`002_ob_copy_fixa_guard.sql` ✅ registrado como **dívida viva** (escrito, não instalado; a camada real é a skill e, desde a 8.0, o
`ob_cx_activate`, que confere os três números no instante de ativar). **Abertas, da dona:** apagar `ob-cx-probe-apify` pelo
painel; rodar `004…apagamento` no SQL Editor; merge + `marketplace update`; apagar as planilhas locais e do Drive.

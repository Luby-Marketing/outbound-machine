# Tarefa 13.0: Aviso de falha do OpenRouter — saldo, causa real e o que ficou parado

**Status:** planejada em 21/12/2026; **decisões aprovadas pela Karime em 21/12** ("Sim, as seis" — K13.1–K13.6 como
recomendado, tabela no fim). Em execução. **Etapa A (13.1, 13.2, 13.3, 13.5) aplicada e publicada em 21/12/2026**,
revisada (`13_task_review.md`, "aprovado com observações") e **ajustada no mesmo dia** — `gen-li-copy` v49 (código v31),
`gen-email-copy` v26 (código v13) e `alertas_14b_openrouter_freio.sql` no ar; ver "Ajustes da review da etapa A".
**Etapa B1 (13.6, os avisos) aplicada em 21/12/2026 18:20 UTC** (migração `20261221182055`, `alertas_14c_openrouter_alertas.sql`):
detector `95932fce…` → `b6a79aac…`, motivo `87741e39…` → `9bb1507c…`; suíte 62/62, mutantes 25/25; ver "Etapa B1 (13.6)".
Revisada (`13_task_review.md`, "Review da etapa B1", aprovado com observações) e **ajustada no mesmo dia: migração
`20261221190749` (`alertas_14d_openrouter_ajustes.sql`)** — motivo `9bb1507c…` → **`e502bb7d…`**, detector igual
(`b6a79aac…`), `ob_openrouter_alerts` `f87f5fee…` → `5a6ce627…`; suíte 74/74, mutantes 25/25; ver "Ajustes da review da
B1 (14d)". A contagem de falhas passageiras no resumo diário (K13.5) segue **em arquivo, não aplicada** (muda
`ob_alert_digest` e a edge). **Etapa B2 (13.4, as outras edges) em 21/12/2026:** `ob-profile-insights` **v24** e
`ob-eng-scan-posts` **v20** publicadas = espelho pelos bytes; `ob-li-engage` (v22 no espelho, 152,7 KB) e `ob-cx-ai` (v19 no
espelho, 117,9 KB) **prontas para a Karime publicar pela CLI** (não cabem no MCP); harness B2 1194/1194, mutantes 40/40,
suítes antigas sem regressão; ver "Etapa B2 (13.4)". Revisada (`13_task_review.md`, "Review da etapa B2", aprovado com
observações) e **ajustada no mesmo dia: migração `20261221202419` (`alertas_14e_openrouter_edges.sql`)** — o aviso
`openrouter_config` com texto e fechamento por edge e as decisões D1–D3 (decididas por Claude em 21/12, revisáveis pela
Karime); alerts `5a6ce627…` → `af7f7d47…`, motivo `e502bb7d…` → `732c54d2…`, detector igual (`b6a79aac…`), `ob_tick` igual;
suíte 32/32, mutantes 13/13; `ob-eng-scan-posts` **v21** (MI1, `2a342f42…`); ver "Ajustes da review da B2 (14e)".
**Etapa C em 21/12/2026:** `ob-li-engage` v22 e `ob-cx-ai` v19 publicadas pela Karime (CLI) e provadas no ar (404 com ids
inexistentes, nada chamado); **13.7 feita** (runbook, `CREDENCIAIS.md`, `INDEX.md`, `CLAUDE.md`, `tasks.md`; suítes 14c e 14d
rodadas do arquivo uma vez e marcadas históricas); **13.8 decidida: não reprocessar** (Karime, 21/12 — as 4 ficam em `error`, a
cadência delas termina no "obrigado"); `alertas_14f_reprocessar_4_networking.sql` fica no repo, não aplicado. Ver "Etapa C (13.7 e 13.8)".

**Arquivos desta tarefa usam o prefixo `alertas_14_openrouter_*`** (o `alertas_13_` já é do PR #24,
`motor/alertas_13_ramo8_pendente_desde.sql`).

## Visão geral

Nenhum alerta do motor sabe que o OpenRouter existe, e a falta de crédito já parou mensagens duas vezes sem que ninguém
fosse avisado da causa.

**O que aconteceu (conferido no banco em 21/12):**

| Dia | Mensagens de LinkedIn sem copy | Modelo | O que o OpenRouter respondeu | O que o motor gravou |
|---|---|---|---|---|
| 21/10/2026 | 8 | `anthropic/claude-sonnet-4.6` | `402` — o pedido reservava até **65.536 tokens** (sem `max_tokens`), mais do que o saldo cobria | `LLM sem campo util` |
| 23/11/2026 | 4 | `openai/gpt-4o-mini` | `402` — "maximum cost exceeds your available credits": o saldo estava no fim | `LLM sem campo util` |

- As **12 matrículas** foram para `status='error'` (via `li_max_attempts`) e **seguem lá**: 7 em campanhas pausadas
  (Partner Network US — ICP1 1, ICP3 1, ICP4 5, ICP6 1) e 4 em campanhas **ativas** (Networking BR nos EUA — Tiago 3,
  Rodrigo 1). Contagem por `li_outbox_steps.status='failed'` com `error_reason ilike '%llm%'` nos últimos 90 dias.
- Em 23/11 abriu `send_error:linkedin` com o texto "li_max_attempts" — ramo que **registra e não notifica** por
  desenho. Nenhum aviso disse "OpenRouter sem crédito".

**Por que ninguém soube** (leitura dos espelhos em 21/12; a 13.1 confere contra o publicado):

| Edge | Usa o OpenRouter para | Confere `resp.ok`/`error` no corpo | `max_tokens` | Hoje, numa falha |
|---|---|---|---|---|
| `gen-li-copy` | a mensagem e o convite do LinkedIn (modo `ai`) | não | não | grava `LLM sem campo util`, soma tentativa; após N, matrícula em erro |
| `gen-email-copy` | o e-mail em modo `ai` | não | não | idem, no e-mail |
| `ob-profile-insights` | o resumo do perfil que alimenta a copy | não | não | lança erro genérico |
| `ob-eng-scan-posts` | triagem dos posts para curtir (rotina v1) | sim | sim | classifica transitório × resto |
| `ob-li-engage` | triagens, redator e juiz do comentário | sim | sim | idem; o alerta `li_engage_sem_progresso` cita o OpenRouter como causa provável, só quando a campanha inteira para |
| `ob-cx-ai` | nota, cartão de voz, copy e juiz das conexões | sim | sim | classifica `sem_credito`, `chave_recusada`, `modelo_indisponivel`… e diz o que fazer — **só a quem roda a skill na hora** |

**O que a documentação do OpenRouter diz** (lida em 21/12: `docs/api-reference/errors`, `/limits`, `/get-credits`,
`/api-keys/get-current-key`):

- Erro vem como `{ "error": { "code", "message", "metadata"? } }`, e **pode vir com HTTP 200** sem `choices` — conferir
  o campo `error` mesmo no 200. É exatamente o que virou "LLM sem campo útil".
- `402` = sem crédito. `error.metadata.limit_source` separa `openrouter_in_flight_budget` (passageiro, com
  `Retry-After`), `openrouter_key_limit` (limite da chave) e `openrouter_credits` (saldo não cobre). "Um 402 sem o
  header não é caso de esperar e tentar de novo." `403` com `limit_source` = orçamento de guardrail/workspace/chave.
  `401` = chave inválida. `404`/`not_found` = modelo inexistente. `408`, `429`, `502`, `503` = passageiros.
- O OpenRouter **estima o custo antes** e reserva os tokens de `max_tokens` (ou um teto fixo quando ele falta) no
  orçamento em voo; a orientação é baixar `max_tokens`. Foi o caso de 21/10.
- Saldo: `GET /api/v1/credits` → `total_credits − total_usage`. A página diz que conta de **organização** exige chave
  de gestão (ou criada por admin); sem ela, `403`. `GET /api/v1/key` funciona com qualquer chave, mas só dá o limite
  **da chave** (`limit_remaining`, `usage_daily`), não o saldo da conta.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato do motor; passos `ai` × `template`).
- `supabase` (edge function; supabase-js não lança: `{data, error}`; Vault).
- `supabase-postgres-best-practices` (tabela nova, índice, permissões).
</skills>

<requirements>
- Toda chamada ao OpenRouter das edges do motor confere `resp.ok` **e** o campo `error` do corpo, e grava a causa real
  por código (`sem_credito`, `limite_da_chave`, `orcamento`, `chave_recusada`, `modelo_indisponivel`, `pedido_recusado`,
  `limite_de_requisicoes`, `provedor_fora`, `tempo_esgotado`, `resposta_sem_campo`), com natureza `configuracao` ×
  `transitorio` — no padrão do `ob-cx-ai`, que já faz isso.
- Um registro de chamadas (tabela nova, só contadores e códigos: edge, ação/prompt, modelo, HTTP, código,
  `limit_source`, natureza, tokens, custo, instante). **Nenhum texto de lead, de prompt ou de resposta** (LGPD).
- `max_tokens` explícito em `gen-li-copy`, `gen-email-copy` e `ob-profile-insights`, medido pelos gastos reais.
- Uma sonda de saldo de hora em hora, com o resultado gravado (sem a chave em log nem em tabela).
- Alertas novos no canal do motor, com a causa e o que fazer em pt-BR, sem jargão; 🟢 só com prova (uma chamada que
  deu certo depois da abertura), senão ⚪.
- Vigia da própria sonda (lição da 8.0 do cold-call: o que fecha sozinho precisa de quem vigie).
- Função viva alterada por **patch âncora-aborta**; edges publicadas = espelho byte a byte; suítes, mutantes e harness
  no padrão do pacote; rollback escrito e ensaiado.
- Não tocar campanha, matrícula, remetente, supressão nem crons de tick. As 12 matrículas só com a decisão K13.6.
</requirements>

## Subtarefas

- [x] 13.1 **Terreno e prova de premissa.** (21/12; números na seção "Terreno (13.1)" abaixo. Conferido só contra os
  espelhos de `gen-li-copy`, `gen-email-copy` e `ob-profile-insights`; o das edges da 13.4 fica para a etapa B.)
  - md5 vivo de `ob_engine_alerts`, `ob_alert_motivo` e das fontes; código publicado de cada edge da tabela acima
    contra o espelho (os de `gen-li-copy`/`gen-email-copy`/`ob-profile-insights` são de ago–set: conferir antes de
    mexer).
  - Com a `OPENROUTER_API_KEY` (Edge Function Secret), por uma edge descartável sem log de corpo: `GET /api/v1/credits`
    e `GET /api/v1/key`. Responde: a conta é pessoal ou de organização? `/credits` dá 200 ou 403? A chave tem limite
    próprio? Isso decide a K13.4.
  - Medir, em `llm_raw_output.usage` dos últimos 60 dias, os tokens de saída reais por prompt de `gen-li-copy` e
    `gen-email-copy` (p99 e máximo) — base do `max_tokens`.
  - Gasto por dia (do registro da sonda, se a conta permitir; senão pela soma de `usage.cost` onde houver) — base da
    K13.1.
- [x] 13.2 **Registro de chamadas.** Tabela `ob_ia_chamadas` (só service_role escreve; retenção de 30 dias) e a RPC
  `ob_ia_chamada_registrar(p jsonb)` que valida os códigos. Índice por instante e por natureza.
  → `motor/alertas_14_openrouter_registro.sql`, migração `20261221170602`, `md5(statements[1])` = arquivo =
  `1ec912b1542b9ad0e68ee3468f267be1`. Também `ob_ia_natureza`, `ob_ia_codigo_conta`, `ob_ia_freio` (o freio da K13.2) e
  `ob_ia_limpar` (retenção, chamada pela sonda — sem cron próprio). Suíte `alertas_14_openrouter_registro.test.sql`
  **30/30** (ensaio antes da migração na mesma transação: 28/30 — os 2 eram o `EXECUTE`/`UPDATE`/`DELETE` que o
  `pg_default_acl` dá também a `service_role`; corrigido com `revoke … from service_role` antes de aplicar).
  Rollback: `alertas_14_openrouter_rollback.sql` (usa DROP: roda pelo SQL Editor; não ensaiado — o MCP recusa DROP).
- [x] 13.3 **Caminho de envio** — `gen-li-copy` e `gen-email-copy`: classificador de erro (o do `ob-cx-ai` como
  referência), `error_reason` com a causa real (ex.: `gen_copy: openrouter sem_credito (402)`), registro de cada
  chamada, `max_tokens`, e o comportamento da falha de configuração conforme a **K13.2**. Harness com mutantes no padrão
  do `resend-webhook.harness.ts` (200 com `error`, 402 com e sem `Retry-After`, 401, 404, 429, 5xx, corpo ilegível).
  → `gen-li-copy` **v48** (código v30) e `gen-email-copy` **v25** (código v12), publicado = espelho pelos bytes
  (`239c4cfecb634d554a1278a7603ef886` e `6da0151241298208612b00678d1c52cd`); rollback = os publicados anteriores,
  `fase2/edge-functions/gen-li-copy/gen-li-copy.v47.rollback.ts` e `…/gen-email-copy/gen-email-copy.v24.rollback.ts`.
  Harness `fase2/edge-functions/openrouter-falhas.harness.mjs` (Node, `fetch` e supabase-js falsos, roda os bytes dos
  espelhos e dos rollbacks) **253/253**, saída em `openrouter-falhas.harness.saida.txt`; mutantes de código
  `openrouter-falhas.mutantes.py` **10/10 mortos**. `max_tokens`: 1024 no LinkedIn, 1500 no e-mail (ver Terreno).
  **K13.2 resolvida nas edges, sem tocar o `ob_tick`:** no LinkedIn a tentativa é somada pela própria edge
  (`li_outbox.attempts`; o `ob_tick` só lê o `>= 6`), então a falha da conta simplesmente não soma; no e-mail quem soma
  é o `ob_tick` (`email_outbox.attempts += 1` a cada novo disparo, `>= 3` → `gen_email_copy_failed`), então a edge
  **desconta** essa tentativa numa falha da conta (`attempts − 1`, com guarda pelo valor lido). Em ambas o freio
  (`ob_ia_freio`, 15 min por edge+modelo, solto por um sucesso posterior) evita chamar o OpenRouter a cada 3 min.
  "Falha da conta" = `sem_credito`, `limite_da_chave`, `orcamento`, `chave_recusada`, `modelo_indisponivel`,
  `secret_ausente`; `pedido_recusado` é configuração mas **soma** (um 400/403 de moderação pode ser do texto de uma
  pessoa só — sem somar, ela ficaria presa para sempre). Códigos acrescentados à lista da ficha: `orcamento_em_voo`
  (o 402 passageiro com `Retry-After`), `falha_de_rede` e `secret_ausente`. Prova ao vivo até agora: as duas edges
  sobem e respondem (404 `outbox_id nao encontrado` / 200 `no_outbox_row` com ids inexistentes); **a primeira chamada
  real registrada em `ob_ia_chamadas` ainda não aconteceu** (0 e-mails de IA desde 17/12, 5 copies de LinkedIn/24 h).
- [~] 13.4 **As outras edges** (escopo conforme a **K13.3**): `ob-profile-insights` (classificar + `max_tokens`),
  `ob-li-engage`, `ob-eng-scan-posts` e `ob-cx-ai` (só passam a registrar; a classificação delas fica). Etapa B2, 21/12;
  detalhes na seção "Etapa B2 (13.4)".
  - [x] Terreno: publicado = espelho nas quatro antes de mexer (`functions download --use-api` + md5): `ob-profile-insights`
    v23 `733f411c…`, `ob-eng-scan-posts` v19 `4498aa42…`, `ob-li-engage` v21 `d5e40b7c…`, `ob-cx-ai` v18 `508e0069…`.
  - [x] `ob-profile-insights` v24: bloco comum (byte a byte o da `gen-li-copy`), registro de cada chamada, `max_tokens` 1024,
    nada de pessoa em erro; publicado = espelho (`0822aea8…`).
  - [x] `ob-eng-scan-posts` v20: registra; comportamento igual ao v19 (o harness compara os dois); publicado = espelho
    (`67974ba4…`). **v21** (review B2, MI1): o log e o erro da triagem ilegível não citam mais a resposta; publicado = espelho
    (`2a342f42…`).
  - [x] `ob-li-engage` v22 (`a1256946…`): registra (o preview não); comportamento igual ao v21; **publicada pela Karime pela CLI
    em 21/12** (publicado = espelho pelo download, conferido pelo orquestrador; plataforma versão 22, `verify_jwt=false`).
  - [x] `ob-cx-ai` v19 (`257b92b0…`): registra (inclusive a chave ausente); comportamento igual ao v18; **publicada pela Karime
    pela CLI em 21/12** (publicado = espelho, idem; plataforma versão 19).
  - [x] Checklist do MI7: todos os códigos que as quatro gravam já são aceitos por `ob_ia_natureza` (conferido no banco, os
    14) — **nenhum código novo**; nada mudou em `ob_ia_natureza`, no CHECK, nas edges da etapa A nem no `NAT` do harness.
  - [x] Harness `openrouter-falhas-b2.harness.mjs` **1194/1194**; mutantes `openrouter-falhas-b2.mutantes.py` **40/40**;
    suítes antigas das três sem regressão (scan 67/67, engage 191/191 e 90/90 mutantes, cx 020 45/45 e 58/58, 027 43/43 e
    70/70) e o harness da etapa A 482/482 (controle).
  - [x] Prova no ar (as quatro): `ob-profile-insights` e `ob-eng-scan-posts` (etapa B2); `ob-li-engage` v22 → 404
    `matricula_inexistente` e `ob-cx-ai` v19 → 404 `rodada_inexistente` (21/12 21:28:03 UTC, `net._http_response` 373031/373032,
    `chamadas_externas` `unipile 0, llm 0`; `ob_ia_chamadas` seguiu com 0 linhas). Nenhuma chamada ao OpenRouter nem à Unipile.
  - [ ] A 1ª linha real de cada edge em `ob_ia_chamadas` (0 linhas às 21:40 de 21/12: nenhuma chamada real de IA desde a etapa A).
  - [ ] K13.2 na `ob-profile-insights`: **não se aplica** (a pessoa não vai a erro, a copy sai sem o digest); proposta escrita na
    seção B2, para a decisão da Karime.
  - [x] Review da B2 (14e): M1 (texto e fechamento do aviso por edge, D1–D3 decididas por Claude em 21/12, revisáveis pela
    Karime), MI1 (`ob-eng-scan-posts` v21) e MI2 (inventário de quem chama o OpenRouter) — ver "Ajustes da review da B2
    (14e)"; O4 só documentada.
- [x] 13.5 **Sonda de saldo.** Edge nova `ob-ia-saldo` (`x-li-secret`, `verify_jwt=false`, falha fechada,
  `secret_ausente` × `secret_lookup_failed`) chamada por um cron de hora em hora num minuto livre (fora de :00/:15/:30/:45
  ±2 e de minuto terminado em 0); grava `ob_ia_saldo` (instante, saldo, gasto do dia, fonte `credits`/`key`, HTTP).
  → tabela e `ob_ia_saldo_gravar`/`ob_ia_saldo_kick` em `motor/alertas_14_openrouter_saldo.sql` (migração
  `20261221170627`, md5 `15cbf569d86aa9c240cd437d0ba1274a` = arquivo); edge `fase2/edge-functions/ob-ia-saldo/index.ts`
  **v1**, publicado = espelho (`9276cd7ea71228407235160350a917a9`); cron **jobid 150 `ob_ia_saldo`, `34 * * * *`**
  (`motor/alertas_14_openrouter_saldo_cron.sql`, migração `20261221170846`, md5 `1850ecb2…` = arquivo). Quem distingue
  `secret_lookup_failed` × `secret_ausente` é o kick (lê o Vault) e ele **grava a linha** em vez de levantar exceção.
  Ensaio: `dry_run` pela edge (200 nas duas fontes, nada gravado) e uma rodada real pelo kick (linhas 4 e 5; os ids 1–3
  e 6–9 foram consumidos por ensaios de suíte desfeitos — sequência de identidade não volta com rollback). O cron rodou
  às 17:34 e gravou as linhas 10 e 11 (mesmo saldo).
- [x] 13.6 **Alertas** — ramos novos no detector por patch âncora-aborta, e o motivo do 🟢/⚪ no `ob_alert_motivo`:
  (21/12, `alertas_14c_openrouter_alertas.sql`, migração `20261221182055`; números na seção "Etapa B1 (13.6)" abaixo;
  ajustada pela review em `alertas_14d_openrouter_ajustes.sql`, migração `20261221190749` — "Ajustes da review da B1 (14d)")
  - [x] `openrouter_saldo` — 🟡/🔴 pelos limites da **K13.1** (`ob_openrouter_saldo_limites()`: 7, 2, US$ 5, 24 h, 7 dias).
  - [x] `openrouter_config:<código>` — 🔴 na 1ª falha de **configuração** (sem crédito, limite da chave, orçamento, chave
    recusada, modelo indisponível, chave ausente), com a edge, o modelo, o HTTP, quantas mensagens esperam e o que fazer;
    🟢 só quando uma chamada da mesma edge (do mesmo modelo, no `modelo_indisponivel`) der certo depois da abertura.
    `pedido_recusado` 🟡: desde a 14d, a partir de 2 pessoas, 🟢 com `ok` do mesmo prompt; e a chave segue aberta enquanto
    houver mensagem esperando com o código (M2).
  - [x] `openrouter_sonda_parada` — 🟡 sem leitura boa em 3 h (de qualquer fonte, ou do saldo da conta) ou as 3 últimas
    leituras com erro, com o código.
  - [x] K13.5 — falha passageira **não** abre aviso (provado: asserção 24 e mutante A12). `openrouter_instavel` não existe.
  - [ ] K13.5 — contagem das passageiras no resumo diário: **não aplicada**; exige mudar `ob_alert_digest` (função viva
    fora do detector e do motivo) **e** a edge `ob-engine-alert` → `alertas_14c_resumo_diario_PROPOSTA.sql`, ensaiada.
- [x] 13.7 **Suítes, reprodução e documentação.** (21/12; suítes, mutantes, reprodução e rollbacks ensaiados nas etapas A,
  B1 e B2; na etapa C, os documentos e as suítes 14c/14d históricas — ver "Etapa C (13.7 e 13.8)".) Suíte do banco (registro, sonda, ramos, motivo, permissões, motor
  intocado fora dos ramos), reprodução de 21/10 e 23/11 com fixture (o alerta teria aberto e quando), rollback ensaiado;
  `ALERTAS-MOTOR-RUNBOOK.md` (seção nova), `CREDENCIAIS.md` (linha do OpenRouter: quem usa e o "sem ela" real),
  `INDEX.md`, `CLAUDE.md` da raiz (linha dos alertas), este arquivo e `tasks.md`.
- [x] 13.8 **As 12 matrículas** — só se a **K13.6** disser reprocessar: ensaio sem gravar, a lista por campanha (sem
  nome de pessoa), e então o retorno ao passo com o "sim". (21/12: lista conferida — 4 nas ativas, 8 nas pausadas;
  `alertas_14f_reprocessar_4_networking.sql` + rollback escritos e ensaiados numa transação desfeita. **Decisão da Karime em
  21/12: deixar como estão** — não aplicado; ver "Etapa C (13.7 e 13.8)".)

## Terreno (13.1) — medido em 21/12/2026

**md5 vivo (antes e depois da etapa A — iguais):** `ob_engine_alerts` `95932fce92c9a1451dd9ed998cc3263b`,
`ob_alert_motivo` `87741e39937b6609fecb35706c893bfd`, `ob_tick` `066a986c4aecb2dc61daae7a534b951c`. A etapa A não tocou
nenhum deles.

**Publicado × espelho (o publicado manda; espelhos atualizados com os bytes publicados, tirados do `get_edge_function`):**

| Edge | Versão publicada | md5 publicado | Espelho antes | Diferença |
|---|---|---|---|---|
| `gen-li-copy` | v47 | `dabc98dc…` | `20969a87…` | só o cabeçalho (comentário do v29 reescrito) |
| `gen-email-copy` | v24 | `1e701b8e…` | `606f1560…` | só comentários (o espelho tinha mais comentários que o publicado) |
| `ob-profile-insights` | v23 | `733f411c…` | `69809cf6…` | cabeçalho "v3.1" e um bloco de comentário do v3; código igual. Espelho atualizado (nenhuma mudança de código nesta etapa) |

**Achado: já existe uma edge `openrouter-credits-alert` (v4, publicada em 03/12/2026 19:26 UTC, fora do repo).** Ela
lê `/credits` com um secret `OPENROUTER_MANAGEMENT_KEY` e posta no Discord abaixo de US$ 10 (`CREDIT_THRESHOLD_USD`), com
um `CRON_SECRET` (Vault `openrouter_alert_cron_secret`, criado no mesmo dia). **Não há cron chamando-a** (conferido em
`cron.job`) e o `OPENROUTER_MANAGEMENT_KEY` **não está nos Edge Function Secrets** (a sonda nova o lê se existir e gravou
`chave='inferencia'`). Não foi chamada nem alterada. Fica para a Karime decidir: aposentar (a sonda + 13.6 a substituem)
ou manter; se for ligada como está, postaria no Discord por fora do canal do motor.

**Onde a tentativa é somada e a matrícula vai a erro (tudo lido do corpo vivo do `ob_tick`):**
- LinkedIn: quem soma `li_outbox.attempts` é a **edge** `gen-li-copy` (e a `unipile-push` nas falhas de envio); o
  `ob_tick` redispara a geração a cada 3 min enquanto o passo não está `copy_ready` (`next_run_at = now()+3 min`) e tem um
  backstop `IF COALESCE(r_lo.attempts,0) >= 6` → `status='error'`, `error_reason='li_max_attempts'`. → K13.2 cabe na edge.
- E-mail: quem soma é o **`ob_tick`** (`UPDATE email_outbox SET attempts=attempts+1, created_at=NOW()` antes de cada novo
  disparo do `gen-email-copy`, quando a linha está `awaiting_copy` há > 3 min); `attempts >= 3` → `status='error'`,
  `error_reason='gen_email_copy_failed'`. A edge não soma. → K13.2 resolvida na edge **descontando** a tentativa (sem
  `create or replace` do `ob_tick`).

**Tokens de saída reais (`li_outbox_steps.llm_raw_output.usage`):**

| Prompt (60 dias) | Modelo | Chamadas | p99 saída | máx saída | máx entrada | custo somado |
|---|---|---|---|---|---|---|
| `li-offer-ai-v3` | gpt-4o-mini | 324 | 185 | 226 | 12.502 | US$ 0,256 |
| `li-networking-br-us-tiago-msg-ai-v1` | gpt-4o-mini | 45 | 64 | 64 | 1.684 | US$ 0,010 |
| `li-networking-br-us-msg-ai-v1` | gpt-4o-mini | 43 | 63 | 63 | 1.493 | US$ 0,010 |
| `li-partner-icp4-sponsors-ai-v6` | claude-sonnet-4.6 | 19 | 190 | 192 | 2.836 | US$ 0,201 |
| `li-partner-icp1-board-ai-v6` | claude-sonnet-4.6 | 17 | 233 | 234 | 3.092 | US$ 0,201 |
| `li-partner-icp3-fractional-ai-v6` | claude-sonnet-4.6 | 5 | 263 | 264 | 3.192 | US$ 0,064 |
| `li-partner-icp2-consult-ai-v6` | claude-sonnet-4.6 | 1 | 143 | 143 | 2.610 | US$ 0,010 |

Desde 10/07 (toda a história com `usage`): 1.246 chamadas, **p99 253, máximo 520**, US$ 2,11; nenhuma cortada por
`finish_reason='length'`. Os 12 erros com `error` no corpo são exatamente os do incidente: 8 em 21/10 e 4 em 23/11, todos
`402` com `limit_source=openrouter_credits`.
- **`gen-email-copy` não guarda `usage`** (só grava assunto e corpo no `email_outbox`). Medido pelo texto gravado nos
  últimos 60 dias (7.434 e-mails de IA, 3 prompts, todos gpt-4o-mini): máximo 1.132 caracteres de assunto+corpo (p99
  ≤ 1.122) — ~300–400 tokens. Como o texto gravado já foi cortado no limite, o bruto pode ter sido maior; o registro novo
  passa a medir de verdade.
- **`max_tokens` escolhidos:** LinkedIn **1024** (~2× o máximo histórico de 520, ~4× o máximo de 60 dias); e-mail **1500**
  (~4× a estimativa pelo texto). O que reserva no orçamento em voo: 1024 tokens de Sonnet 4.6 ≈ US$ 0,015 por pedido,
  contra os 65.536 sem teto de 21/10.

**Sonda (ensaio real, 21/12 17:08 UTC):**
- `/credits` com a **chave de inferência** (`OPENROUTER_API_KEY`): **200** — total_credits **US$ 190,00**, total_usage
  **US$ 147,49** → **saldo US$ 42,51**.
- `/key`: **conta de organização** (`organization_id` preenchido), chave **não** é de gestão, **sem limite próprio**
  (`limit` e `limit_remaining` nulos), não é free tier. Uso da chave: US$ 21,73 desde sempre, US$ 0,1259 em dezembro
  (≈ **US$ 0,006/dia** nos 21 dias), US$ 0,0037 hoje.
- **K13.4: nada a fazer** — mesmo sendo organização, `/credits` respondeu 200 com a chave atual; nenhuma chave nova foi
  criada.
- `/credits` e `/key` não gastaram crédito: `total_usage` idêntico (147,488090614) no `dry_run` e na rodada real.
- **Gasto/dia da conta (base da K13.1): ainda não medível.** A chave do motor gasta ~US$ 0,006/dia, mas ela responde por
  só US$ 21,73 dos US$ 147,49 usados pela conta — o resto vem de outras chaves da organização. O gasto diário da conta
  sai da diferença de `total_usage` entre leituras da sonda; com 24–72 h de cron dá para fixar os limites da K13.1 (13.6).
  Pela regra aprovada, com o saldo de hoje o 🔴 por "< US$ 5" só abriria muito à frente; o "< 2 dias / < 7 dias" depende
  dessa medição.

## Detalhes de implementação

- **Onde o alerta mora.** Ramos novos em `ob_engine_alerts` (fonte `engine`) por recorte do corpo vivo, como as tarefas
  5.0/6.0 e o PR #24 fizeram; o motor confere o md5 de cada peça antes e depois. Alternativa, se a 13.1 mostrar que o
  detector ficaria lento: uma função própria lida pela edge `ob-engine-alert` como terceira fonte (exige mudar a edge).
- **Sem segredo no banco.** A sonda lê a chave dos Edge Function Secrets, como as outras edges; a tabela guarda números.
  Se a K13.4 pedir chave de gestão, ela entra como Edge Function Secret com nome próprio (`OPENROUTER_MGMT_KEY`) e linha
  nova no `CREDENCIAIS.md`.
- **Custo da sonda:** `GET /credits` e `/key` não consomem crédito (conferir na 13.1).
- **Falha de configuração não deve virar erro de lead.** Hoje cada falha soma tentativa e, depois de N, a matrícula vai a
  `error` — a pessoa perde a mensagem por um problema da nossa conta. A recomendação da K13.2 é a falha de configuração
  **não** contar tentativa: o passo volta a esperar e é retomado sozinho quando o crédito voltar, com o alerta aberto.
  Risco: o tick tenta de novo a cada rodada; um 402 não cobra, mas a edge precisa de um freio (ex.: ao ver uma falha de
  configuração aberta há menos de 15 min, não chamar o OpenRouter).

## Ajustes da review da etapa A (21/12/2026)

Review: `13_task_review.md` (aprovado com observações, sem crítico). Tudo abaixo está no ar e provado; publicado =
espelho por bytes (`get_edge_function` × `md5sum`).

| Achado | O que mudou | Prova |
|---|---|---|
| **M1** 403 de conteúdo virava `chave_recusada` (pessoa presa + freio do modelo para todos) | 403 sem `limit_source`: `metadata.reasons`/`flagged_input`/`patterns` ou mensagem com `moderat\|flagged\|guardrail\|polic\|refus\|block\|injection\|content\|safety\|violat` → `pedido_recusado` (soma, não freia); só sinal de chave/permissão → `chave_recusada`; **403 sem sinal nenhum → `pedido_recusado`** | harness: `content_policy_violation`, `refusal`, guardrail com `patterns`, `reasons`+"Forbidden", "Forbidden: blocked by … guardrail", sem sinal, chave desativada; mutantes M1 ×3 mortos |
| **M2** `choices[0].error`/`finish_reason` não conferidos (e-mail cortado podia sair) | `choices[0].error` tratado como o `error` do topo; `finish_reason:"error"` → `provedor_fora`; `"length"` → `resposta_sem_campo` com o motivo "…, cortada no max_tokens". Conteúdo parcial nunca chega ao `parseLoose`/`looseExtract`, não registra `ok` e não solta o freio | harness: 3 respostas parciais × 2 edges, e o JSON cortado que o `looseExtract` aceitaria (e-mail continua `awaiting_copy`); mutantes M2 ×3 mortos |
| **MI1** freio por modelo e rajada ao vencer a janela | `alertas_14b_openrouter_freio.sql` (migração `20261221174202`, `statements[1]` = arquivo `512fdcf3…`, âncora-aborta sobre o corpo `0e2e14b6…`): falha da **conta** freia a edge para qualquer modelo (qualquer `ok` da edge solta); `modelo_indisponivel` segue por modelo; vencida a janela, **uma chamada de prova por vez** (vaga de 2 min em `ob_ia_freio_sonda`). `ob_ia_freio` passa a volatile (`c0f14c61…`) | suíte 15–21f (prova única, vaga vencida, 24 h, por modelo); ensaio do 14b + suíte desfeito antes de aplicar: 13/13 |
| **MI2** 400 de configuração somava | 400/404 com `parameter\|structured\|response format\|json schema\|modelo inválido\|no endpoints found` ou política de dados (`data policy\|privacy\|zdr`) e 503 de roteamento → `modelo_indisponivel` (falha da conta por modelo: não soma, freia o modelo) — sem código novo no banco (MI7) | harness: 400 parâmetro, 400 política, 404 sem endpoints, 503 roteamento; mutantes MI2 ×2 mortos |
| **MI3** guardas de status sem teste; corrida da guarda por valor | asserts: linha que virou `queued`/`error` durante a chamada não recebe `error_message` nem desconto. A corrida (tick redispara antes de a edge anterior acabar: fila do pg_net + 60 s > 3 min) **não foi corrigida — documentada** no cabeçalho da v13 e aqui: a falha da conta "vaza" 1 tentativa nesse caso; 3 vazamentos = `gen_email_copy_failed`. Corrigir pede desconto atômico por RPC; raro, fica para a 13.4 se aparecer | X3 e X4 mortos |
| **MI4** `max_tokens` conta o raciocínio | a edge reconhece `finish_reason:"length"` (motivo "cortada no max_tokens"). **Regra:** apontar um prompt de `gen-li-copy`/`gen-email-copy` para modelo com raciocínio (Haiku/Sonnet 5.5) exige rever o `MAX_TOKENS` (1024/1500) ou desligar o raciocínio — hoje só os `ob_cx_*` usam esses modelos | mutante MI4 morto |
| **MI5** suíte sem md5; rollback não ensaiado | suíte rodada do arquivo por envelope que publica `md5(texto)` num `raise warning`: `ARQUIVO … md5 08cc69780d9254149a660e984122ab08` (= `md5sum` do arquivo) e `PLACAR alertas_14: 36/36` às 17:43:01 UTC (`query_logs`). Rollback do 14b (`alertas_14b_openrouter_freio_rollback.sql`, sem DROP: devolve o corpo antigo e aposenta a tabela por RENAME) **ensaiado** numa transação desfeita: voltou `md5(prosrc)=0e2e14b6…`, stable, ACL igual. O rollback da etapa A (`alertas_14_openrouter_rollback.sql`) usa DROP: continua **escrito e não ensaiado** (o MCP recusa DROP) — roda pelo SQL Editor; a ordem e o efeito estão no cabeçalho dele | `query_logs` |
| **MI6** lacunas do harness | timeout de 60 s observado (`AbortSignal.timeout`), `llm_raw_output` da falha conferido chave a chave, dados gravados varridos por PII | X5 e X7 mortos |
| **MI7** CHECK depende de `ob_ia_natureza` | **documentado**: na 13.4, código novo exige mudar juntos `ob_ia_natureza` (e o CHECK), `naturezaIA`/`CODIGOS_CONTA` nas edges e o `NAT` do harness; sem isso a linha do registro cai com 22023 (o log mostra). Por isso o MI2 reaproveitou `modelo_indisponivel` | — |
| **MI8** docs | `tasks.md` (linha 13.0) e esta ficha atualizados; ids 1–3 e 6–9 da sonda explicados na 13.5 | — |
| **O1** LGPD no `llm_raw_output` | na falha, `llm_raw_output = {openrouter_falha: {codigo, http, code, limit_source, finish_reason}}` (`rawDeFalha`); `error_reason`/`error_message` só com o nosso código, HTTP e o porquê do corte. O sucesso continua gravando a resposta como antes | harness: 403 com `flagged_input` contendo dado fictício — nada dele no que foi gravado; X5/O1 mortos |
| **O2/O3/O4** | documentados: até a 13.6, a falha da conta é muda (consulta manual: `select codigo, count(*) from ob_ia_chamadas where natureza='configuracao' and ts > now()-interval '1 day' group by 1`); `openrouter-credits-alert` segue decisão da Karime; o texto do `openrouter_sonda_parada` (13.6) deve dizer "conferir `LI_PUSH_SECRET` e a edge `ob-ia-saldo`" | — |

Placar depois dos ajustes: harness **482/482**, mutantes de código **24/24 mortos** (os 10 de antes, X3/X4/X5/X7 da
review e 10 novos; mutante do bloco comum aplicado nas duas edges, sem morrer pela asserção "bloco idêntico"), suíte do
banco **36/36**. Rollbacks das edges: `gen-li-copy.v48.rollback.ts` (v30) / `.v47` (antes da tarefa) e
`gen-email-copy.v25.rollback.ts` (v12) / `.v24`. A regra do freio mudou de propósito em relação à R1 da review: para os
códigos da conta, um `ok` de **outro modelo** da mesma edge agora solta o freio (o crédito voltou); para
`modelo_indisponivel`, não.

## Etapa B1 (13.6) — os avisos, aplicada em 21/12/2026

**O que entrou** (`motor/alertas_14c_openrouter_alertas.sql`, migração `20261221182055` às 18:20:55 UTC,
`md5(statements[1])` = `a2fe82db69a5614f4672a60db854d2b9` = `md5sum` do arquivo, 39.263 bytes LF, 0 CR):

| Objeto | O que é | md5 do corpo |
|---|---|---|
| `ob_openrouter_alerts(p_agora)` | plpgsql, as três chaves; nunca lança (seção que falha vira `openrouter_checagem_falhou` 🟡 e as outras seguem); `p_agora` só para suíte e reprodução | `f87f5fee324b3bd04356a64b49d13ce6` |
| `ob_openrouter_saldo_limites()` | 7 / 2 dias, US$ 5, 24 h mínimas, janela 7 dias | — |
| `ob_openrouter_config_limites()` | 24 h de janela da falha | — |
| `ob_openrouter_sonda_limites()` | 3 h sem leitura boa, 3 leituras com erro | — |
| `ob_openrouter_alvo(...)` | o que precisa dar certo: a edge; edge + modelo (`modelo_indisponivel`); edge + pedido (`pedido_recusado`) | — |
| `ob_openrouter_codigo_do_motivo(text)` | lê o código do `error_reason`/`error_message` das edges, para contar quem espera | — |
| `ob_engine_alerts` | peça **20) OPENROUTER** antes do ramo 19, por patch âncora-aborta | `95932fce…` → **`b6a79aace867cd33bf609561284f8f02`** (40.612 car., 18 peças) |
| `ob_alert_motivo` | três ramos antes do `else` final | `87741e39…` → **`9bb1507c18ce91b1462308784859aa86`** |

Grants das seis funções novas: só `postgres` e `service_role` (revogado de `public`/`anon`/`authenticated`). Atributos e
ACL do detector e do motivo iguais aos de antes (conferido na migração e na asserção 57). `ob_tick` `066a986c…`,
`ob_alert_reconcile_v2` `10357d91…`, `ob_alert_digest` `d4773d05…`, `ob_ia_natureza`/`ob_ia_codigo_conta` intocados
(guarda e conferência da migração, asserção 60). Nenhum índice novo.

**As regras como ficaram:**
- `openrouter_saldo`: última leitura `credits` ok; gasto/dia = soma das **subidas** de `total_usage` entre leituras
  `credits` ok nos 7 dias até ela ÷ o intervalo coberto. `total_usage` só cresce: recarga mexe em `total_credits` e não
  vira gasto negativo (asserção 10: recarga no meio dá 9/dia, não −16); uma descida, se acontecer, conta 0 (11). Com menos
  de 24 h entre a 1ª e a última leitura, só o piso de US$ 5 vale (06–08). Texto: saldo, instante da leitura, ritmo (da
  conta inteira, "somando todas as chaves da organização"), dias, o que fazer (openrouter.ai, Credits), os limites.
  **Hoje:** saldo US$ 42,51, leituras desde 17:08 → só o piso vale até ~17:08 de 22/12; não abre.
- `openrouter_config:<código>`: uma chave por código; abre na **1ª** falha de natureza `configuracao` nas últimas 24 h que
  não tenha chamada `ok` do mesmo alvo depois dela; segue aberta enquanto houver uma assim (o freio deixa passar uma
  prova a cada ~15 min, que renova a janela). 🔴, salvo `pedido_recusado` 🟡. Texto: edge com rótulo ("mensagens do LinkedIn
  (gen-li-copy)"), modelo, 1ª falha, quantas, HTTP, código, **quantas mensagens esperam** (passos `failed` do LinkedIn com
  matrícula ativa e e-mails `awaiting_copy` cujo motivo traz o código), o que fazer por código, quando fecha.
  Motivo: 🟢 só se **todo** alvo que estava pendente na abertura (ou falhou com ela aberta) teve `ok` depois da abertura
  **e** da sua última falha; parte → ⚪ "N de M"; nenhum → ⚪.
- `openrouter_sonda_parada` 🟡: sem leitura `ok` de nenhuma fonte há ≥ 3 h, **ou** sem leitura `ok` do saldo da conta há
  ≥ 3 h (a sonda responde só com a `key` — ex.: `/credits` passou a dar 403), **ou** as 3 últimas leituras com erro (os
  códigos e HTTP no texto; 401 → trocar a chave; 403 → chave de gestão `OPENROUTER_MANAGEMENT_KEY`; `secret*` → Vault/Secrets;
  resto → conferir o agendamento `ob_ia_saldo`, o `LI_PUSH_SECRET` e a função `ob-ia-saldo`). Motivo: 🟢 com leitura do
  saldo depois da abertura; só a `key` → ⚪; nada → ⚪. Vigia da própria checagem: `openrouter_checagem_falhou` (asserção
  40: sem a tabela da sonda, as seções de saldo e sonda viram esse aviso e a de configuração segue).

**Prova de que os ramos antigos ficaram intactos:** a migração recorta o corpo vivo (`95932fce`), confere a âncora 1 vez,
faz a prova reversa (tirar a peça nova devolve `95932fce`), e compara peça a peça pelo split `\n  union all\n`: 17 → 18
peças, **peças 1–16 iguais byte a byte, peça 18 nova = peça 17 antiga (ramo 19)**, peça 17 nova contém "20) OPENROUTER"
(guarda com `|| chr(10)`). No motivo, a prova reversa (tirar o trecho novo devolve `87741e39`). Repetido na suíte (55–57),
no ensaio do rollback e no espelho: `motor/ob_engine_alerts_campanha_parada.sql` atualizado — corpo entre os marcadores
= `b6a79aac…` (Python sobre o arquivo). A suíte `cold-call/023` (27/27 de novo, md5 do arquivo `57c33683…`, 18:31 UTC)
segue provando o ramo 19 entregando a chave dele (caso 04).

**`cold-call/023` atualizada (caso 17):** ela fixava o detector em `85efb7fe` (o de antes do PR #24) e o motivo em
`87741e39`; falhava por construção desde 17/11 (o PR #24 não a atualizou). Agora espera `b6a79aac` / `9bb1507c`, com um
comentário no caso explicando o histórico (`85efb7fe` → `95932fce` → `b6a79aac`) e que a 022/024 não tocam os dois.
`cold-call/014_rollback_ob_engine_alerts.sql` continua abortando pela guarda de md5 (o ramo 19 intacto).

**Ensaio antes de aplicar** (migração + suíte na mesma transação desfeita, 18:15 UTC): arquivo `a2fe82db` = disco,
suíte 62/62; **no estado real o detector novo não abria nada de OpenRouter** (só a chave que já estava aberta,
`campaign_stale:5edf6958…`), `ob_openrouter_alerts()` = vazio.

**Suíte** `alertas_14c_openrouter_alertas.test.sql` (62 asserções: saldo 01–12, configuração 13–30, sonda 31–40, motivo
41–54, detector/motor/permissões/limites 55–62; fixtures só em `ob_ia_chamadas`/`ob_ia_saldo`, em 2032–2040, e uma em
now()−1 min para o detector de verdade): **62/62** do arquivo depois de aplicar (M0 dos mutantes, `query_logs`
`PLACAR alertas_14c: 62/62` às 18:33:53 com o arquivo `61e5f23b…`, e de novo no lote final, às 18:39:18, com o arquivo
atual **`f330a8248fcabcabb8240acf880b69e7`** = `md5sum`, que só endurece a 32). Depois: `ob_ia_chamadas` 0 linhas, nenhuma
chave `openrouter%` em `ob_alert_log` — nada das fixtures ficou.

**Mutantes** (`alertas_14c_openrouter_alertas.mutantes.py`, troca no corpo vivo numa subtransação): **25/25 mortos** —
17 em `ob_openrouter_alerts` (bordas de 7/2 dias e do piso, `greatest`, 24 h exatas, janela de 7 dias, ok antes da falha,
alvo ignorado, janela de 24 h, falha futura, passageira abrindo, pedido 🔴, borda de 3 h, saldo sem leitura, "um erro
basta", ordem das leituras, checagem muda), 6 no motivo (🟢 sem recarga, falha já resolvida contando, prova antes da
última falha, parcial 🟢, alvo ignorado, `key` valendo como saldo), 1 em `ob_openrouter_alvo`, 1 no detector (sem a peça
20). O A14 sobreviveu à 1ª suíte (na borda de 3 h os dois motivos da sonda valem juntos e o texto não os separava): a 32
passou a exigir "está sem leitura boa há mais de 3 h" e ele morreu.

**Rollback** `alertas_14c_openrouter_alertas_rollback.sql` (sem DROP; arquivo `de5303d6…`): tira a peça 20 e os ramos do
motivo conferindo os md5 de partida e chegada e tira o EXECUTE das funções novas de `service_role`. **Ensaiado** numa
transação desfeita às 18:26: detector `95932fce` (17 peças, responde), motivo `87741e39`, atributos/ACL do detector iguais,
`ob_openrouter_alerts` só `postgres`.

**Reprodução** (`alertas_14c_openrouter_alertas.reproducao.sql`, arquivo `b16bb199…`, transação desfeita): a fixture sai
dos 12 passos reais com o 402 guardado em `llm_raw_output` (só instante e modelo):

| Dia | Falhas (instantes gravados) | Modelo | 1 s antes | 1 s depois da 1ª | Rodada do cron 38 seguinte | +24 h da última |
|---|---|---|---|---|---|---|
| 21/10 | 8, de 21:27:01 a 22:59:01 | `anthropic/claude-sonnet-4.6` | nada | `openrouter_config:sem_credito` 🔴 "mensagens do LinkedIn (gen-li-copy), modelo anthropic/claude-sonnet-4.6: primeira falha em 21/10 às 21:27 UTC … (código sem_credito, HTTP 402)" | 21:30 UTC, aberto | fecha (⚪, sem `ok` registrado) |
| 23/11 | 4, de 16:17:01 a 23:07:01 | `openai/gpt-4o-mini` | nada | idem, "modelo openai/gpt-4o-mini … 23/11 às 16:17" | 16:30 UTC, aberto | fecha (⚪) |

O instante gravado é o da **última** tentativa de cada passo (o `updated_at`); as anteriores, a cada ~3 min desde o
`created_at` (21:07 e 15:57), não ficaram registradas. Com a v49 cada tentativa vira uma linha: se a 1ª também deu 402,
o aviso teria aberto ~20 min antes (rodadas das 21:15 e das 16:00). As chamadas que deram certo naquela época não têm
registro (`ob_ia_chamadas` existe desde 21/12), então a reprodução não mostra fechamento intermediário: hoje, um `ok` da
mesma edge entre as falhas fecharia 🟢 e a falha seguinte reabriria.

**Tempo do detector** (`ob_engine_alerts()` inteiro, `clock_timestamp`, sessões novas — cada `execute_sql` abre um
backend): antes, 1.454 / 1.362 / 1.346 / 1.367 / 1.369 ms; depois, 1.395 / 1.349 / 1.344 ms e 1.406 / 1.387 ms;
`ob_openrouter_alerts()` sozinha 5–7 ms. A rodada do cron 38 das 18:30 (a 1ª com a peça nova) gravou `engine` às 18:30:02,
0 transições.
**Corrigido pela review da B1 (MI1)** — o diagnóstico que estava aqui ("1ª execução lenta uma vez só depois da troca de
corpo", "teto de 8 s", "aquecer depois do patch") estava errado:
- **Causa:** é **cache frio** (blocos lidos do disco), e acontece **em quase toda rodada**, não por causa da troca de corpo:
  o `pg_stat_statements` mostra 86 mil blocos lidos na chamada de 15,5 s, e uma chamada com o corpo **antigo** (`95932fce`)
  às 17:57 também levou 10,1 s. Os 8,7–11 s que medi foram leitura fria, não um efeito do patch.
- **Teto:** **30 s**, o `statement_timeout` da própria `ob_alert_reconcile_engine_v2` (não os 8 s do `authenticator`).
- **Margem real:** o reconcile tem **média de 10 s e máximo de 28,1 s** (4.373 chamadas, `pg_stat_statements`, review).
  A margem curta é anterior à B1 e merece tarefa própria (custo do detector inteiro). "Chamar o detector depois do
  patch" não ajuda e foi retirado.
- **Quanto a peça 20 soma no pior caso, depois do M1 (14d):** sem falha de configuração pendente nos últimos 7 dias,
  ~5–7 ms. Com falha pendente: a seção de configuração custa poucos ms (bench abaixo: com 395 falhas sobre 46 mil `ok`, o
  motivo foi de ~150 ms para 1–3 ms), e o que pesa é `ob_openrouter_esperando()`, que lê `email_outbox` inteira sem
  índice: **~0,43 s com 11.617 blocos vindos do disco** (`explain (analyze, buffers)` às 19:09) e ~1,2 s no frio medido
  antes (11.344 blocos). Pior caso frio da peça 20 ≈ **1,2–1,3 s** a mais, e por até 7 dias depois de uma falha (M2). O
  índice parcial `create index … on email_outbox (status) where status = 'awaiting_copy'` (sugestão da review) tiraria
  isso, mas é DDL em tabela viva do motor: fica para a decisão da Karime.

**K13.5 (resumo diário):** o resumo é o cron 80 → edge `ob-engine-alert` `{mode:'digest'}` → `ob_alert_digest(3)`, que
só devolve linhas `alerta` (abertas há > 3 dias) e `fonte`; a edge só posta se houver alerta velho ou fonte atrasada. Pôr
a contagem exige `create or replace` de `ob_alert_digest` (fora do detector e do motivo) **e** mudar a edge — por isso
ficou em `motor/alertas_14c_resumo_diario_PROPOSTA.sql`, **não aplicada**: acrescenta uma linha tipo `contagem`
(`openrouter_transitorio`, "N chamada(s): limite_de_requisicoes 2, provedor_fora 1. Elas se resolvem sozinhas…"), por
patch âncora-aborta (`d4773d05` → `b89dadd8`). Ensaiada numa transação desfeita: sem falha, nada muda; com 3 passageiras
nas 24 h, 1 de 25 h e 1 de configuração, a linha conta só as 3. A edge v19 ignora o tipo novo (aplicar só o banco não muda
o Discord); a mudança da edge está descrita no cabeçalho do arquivo.

**`pedido_recusado` (superado pela 14d, MI4):** entrou na 14c como 🟡 a partir de 1 pessoa, fechando só com o mesmo
pedido — 🟢 inalcançável para quem vai a erro. Na 14d: conta pessoas, abre a partir de 2 e fecha 🟢 com um `ok` do mesmo
prompt. Ver "Ajustes da review da B1 (14d)".

**Rodar suíte/mutantes:** fora do minuto 34 e de :00/:15/:30/:45 até +3 min (a asserção 40 troca o nome de
`ob_ia_saldo` até o fim da suíte). O lote 1 dos mutantes passou pelo minuto 34: o kick da sonda das 18:34 esperou ~2 s
(terminou às 18:34:02; a edge gravou às 18:34:05, normal).

## Ajustes da review da B1 (14d) — aplicados em 21/12/2026

Review: `13_task_review.md`, "Review da etapa B1" (aprovado com observações; M1, M2 maiores). Migração
**`motor/alertas_14d_openrouter_ajustes.sql`**, versão **`20261221190749`** (19:07:49 UTC), `md5(statements[1])` = `md5sum`
= **`114abf55b138b39bdc0e05365dd01b50`** (37.715 bytes, LF, 0 CR). Patch âncora-aborta sobre os md5 vivos (guarda de 9
corpos). Depois: `ob_alert_motivo` `9bb1507c…` → **`e502bb7d8ce6b633f9ad4817886b3f8a`** (só o ramo `openrouter_config`;
prova reversa = `9bb1507c`; atributos/ACL iguais); `ob_engine_alerts` **igual** (`b6a79aac…`: a peça 20 só chama a
função); `ob_openrouter_alerts` `f87f5fee…` → `5a6ce627…` (função desta tarefa, troca guardada pelo md5).

| Achado | O que mudou | Prova |
|---|---|---|
| **M1** custo quadrático | "resolvido depois" virou o **último `ok` por alvo**, calculado uma vez e só desde a falha mais antiga (CTEs `oks`/`ok_alvo`), no detector e no motivo; índice parcial novo **`ob_ia_chamadas_ok_edge_ts_idx (edge, ts) where codigo='ok'`** | `alertas_14d_openrouter_ajustes.bench.sql` (`f113796a…`), mesmo arquivo antes e depois, fixture de 46 mil `ok` em 30 dias + 95 e 395 falhas (bloco desfeito): **antes** (14c) alerts 1.116/215 ms e motivo 154/146 ms com 95; alerts 676/684 ms e motivo 147/148 ms com 395. **Depois** alerts 766/444 ms e motivo **3/1 ms** com 95; alerts 460/442 ms e motivo **2/2 ms** com 395. O que sobra nos alerts é `ob_openrouter_esperando()` (~0,43 s, `email_outbox` sem índice), igual nos dois e fixo, não cresce com as falhas. Os 0,9/2,6 s da review eram outra distribuição; o meu "antes" usou a mesma fixture do "depois". Asserções 19, 29, 54–56, 62; mutantes N3, N10–N13, N20 |
| **M2** fim de semana fecha ⚪ | falha "pendente" olha **7 dias** (`dias_espera`); a chave abre com falha pendente **recente** (24 h) **ou**, sem ela, com **mensagem esperando** com o código (`ob_openrouter_esperando()`, também `sem_credito`); o texto diz "A última tentativa foi em … e o aviso segue aberto porque há mensagem esperando". Fecha 🟢 com `ok` posterior; ⚪ só sem ninguém esperando e sem falha recente (texto novo do motivo) | asserções 35–39 (fixture: falha sexta 03/06/2033 18:00; sábado 19:00 e domingo 20:00 seguem 🔴; sem ninguém esperando fecha; `ok` na segunda tira a chave e o motivo dá 🟢), 57; mutantes N4, N5, N14, N17. A troca de `ob_openrouter_esperando` pela de fixture é feita e desfeita dentro da suíte (corpo real conferido por md5 na 40) |
| **MI3** régua de saldo | 🔴 **pelo ritmo** só com ≥ `dias_minimos_vermelho` (**3**) dias de leitura; antes disso, piso de US$ 5 e 🟡 de 7 dias; o texto explica. `ob_openrouter_saldo_limites()` ganhou a coluna (a da 14c virou `…_14c`, sem EXECUTE) | asserções 03 (3 dias exatos → 🔴), 04 (2 dias → 🟡 com o porquê), 72; mutantes N1, N2. Histerese no fechamento (sugestão "folga") não entrou |
| **MI4** `pedido_recusado` | conta **pessoas** (`ref_id` distintos), abre a partir de **2** nas últimas 24 h (`pessoas_minimas_recusa` em `ob_openrouter_config_limites()`); texto: recusa de conteúdo/formato/parâmetro pelo provedor, quantas pessoas, "o mais provável é o próprio prompt da campanha", sem sugerir tirar a pessoa; alvo da prova = **prompt** (`ob_openrouter_alvo_prova`, `acao`): 🟢 com um `ok` posterior do mesmo prompt na mesma edge | asserções 24–27, 60, 61; mutantes N6, N7, N9, N15 |
| **MI5** resumo diário | proposta conta **desde o resumo anterior** (última rodada boa do cron `ob_alert_digest` com mais de 1 h; sem ela 24 h; teto 7 dias): na segunda, desde sexta 12:05. **Segue só proposta** | ensaio desfeito: hoje (segunda) contaria desde 21/12 12:05; a rodada de hoje teria contado desde **18/12 12:05** (sexta); falha de 2 dias atrás fora. Arquivo `alertas_14c_resumo_diario_PROPOSTA.sql` = `5beefa89…` (o bloco ensaiado = `a3c005cc…`) |
| **MI2** espelho | linhas 32–33 do `ob_engine_alerts_campanha_parada.sql` com `--` (e uma nota da 14d no cabeçalho) | Python: nenhuma linha fora de comentário antes do `create`; corpo = `b6a79aac…`. Postgres: cabeçalho (`953d3847…`, 8.114 bytes) + definição viva + rodapé (`f658972c…`) executados numa transação desfeita sem erro. Arquivo `8100bd12…` |
| **MI1** diagnóstico de desempenho | parágrafo "Tempo do detector" da B1 corrigido (cache frio, teto 30 s, média 10 s, máximo 28,1 s) e o pior caso da peça 20 medido | ver o parágrafo |
| **O3** rollback | `alertas_14c_openrouter_alertas_rollback.sql` (`0e9fa8e2…`): guarda "corpo 1 vez em `pg_get_functiondef`" e conferência de atributos/ACL antes e depois, no detector e no motivo; cabeçalho diz que aplicá-lo com aviso aberto **posta ⚪** e que vem depois do rollback da 14d | ensaiado junto com o da 14d (abaixo) |
| **O1** `cold-call/023` | **documentado:** o caso 17 fixa o md5 **inteiro** do detector e do motivo; a 14d já mudou o motivo (`9bb1507c` → `e502bb7d`), então a `023` volta a falhar no 17 por construção. Não foi atualizada de novo (mesma armadilha a cada patch); a saída duradoura é o caso comparar só a peça do ramo 19 e o ramo de cold call do motivo | — |
| **O2** | já documentado (a 40/50 segura `ob_ia_saldo`); a suíte da 14d rodou às 19:16:34–19:16:48, depois da rodada das 19:15 (gravada 19:15:01) | — |
| **O4** corte por `max_tokens` é passageiro | **documentado:** `resposta_sem_campo` "cortada no max_tokens" é `transitorio` (K13.5), mas num prompt apontado para modelo com raciocínio corta **toda** chamada e as pessoas vão a erro uma a uma, sem aviso. Fica para a 13.4/13.7 (ex.: aviso quando X% das chamadas de um prompt em 1 h são cortadas) | — |
| **O5** sem crédito avisa duas vezes | **documentado:** `openrouter_saldo` 🔴 (< US$ 5) e `openrouter_config:sem_credito` 🔴 abrem juntos; fatos diferentes, mesma ação. Aceito | — |

**Funções novas:** `ob_openrouter_alvo_prova(text,text,text,text)`, `ob_openrouter_esperando()`, limites recriados
(`ob_openrouter_saldo_limites()` com `dias_minimos_vermelho`; `ob_openrouter_config_limites()` com `dias_espera` e
`pessoas_minimas_recusa`); as da 14c ficaram como `ob_openrouter_saldo_limites_14c()`/`…_config_limites_14c()`, sem
EXECUTE. `ob_openrouter_alvo(…uuid)` da 14c fica sem uso.

**Ensaio antes de aplicar** (migração inteira numa transação desfeita, 19:05): arquivo `114abf55` = disco; nada de OpenRouter
abria no estado real. Depois de aplicar: `ob_openrouter_alerts()` = 0 linhas; rodada das 19:15 gravou `engine` às 19:15:01.

**Suíte** `alertas_14d_openrouter_ajustes.test.sql` (74 asserções; sucede a da 14c, que passa a falhar por construção nas
de régua e texto): **74/74** do arquivo às 19:16:48 (`8957e4dc…`) e de novo como M0 do lote final às 19:24 com o arquivo
atual **`6b45a778b9e94ee942b74f683cc5bfef`** (só a 19 mudou: falha, ok, falha).

**Mutantes** `alertas_14d_openrouter_ajustes.mutantes.py`: **25/25 mortos** — 19 novos (M1, M2, MI3, MI4, motivo) e 6 da
14c refeitos na função nova. O N3 sobreviveu à 1ª suíte (os `ok` anteriores à falha mais antiga nem entram na conta, e a
19 só tinha esse caso); a 19 ganhou "falha, ok, falha" e ele morreu. Equivalente conhecido, fora da lista: tirar
`o.ts > min(f.ts)` (só custo).

**Rollback** `alertas_14d_openrouter_ajustes_rollback.sql` (`4e04a059…`, sem apagar objetos): troca o ramo do motivo de
volta (prova `9bb1507c`, definição 1 vez, atributos), devolve os limites da 14c pelos nomes, recria o corpo da 14c de
`ob_openrouter_alerts` (`f87f5fee`) e tira o EXECUTE das funções novas; o índice fica. **Ensaiado** junto com o rollback
da 14c numa transação desfeita (19:14): depois do da 14d, motivo `9bb1507c`, alerts `f87f5fee`, limites `7c24b8ac`/`8389ce56`;
depois do da 14c, detector `95932fce` (17 peças, responde), motivo `87741e39`, atributos/ACL iguais. Os dois arquivos dizem
no cabeçalho que aplicá-los com aviso aberto posta ⚪.

**O que ficou aberto:** índice de `email_outbox` para a contagem de quem espera (decisão da Karime, DDL em tabela viva);
histerese no fechamento do saldo; o custo do detector inteiro (média 10 s, máx. 28,1 s de 30 s — anterior à B1, tarefa
própria); `cold-call/023` caso 17 (O1); O4.

## Etapa B2 (13.4) — as outras edges, em 21/12/2026

Escopo da **K13.3** ("todas"): `ob-profile-insights` passa a classificar e registrar como a `gen-li-copy`/`gen-email-copy`;
`ob-eng-scan-posts`, `ob-li-engage` e `ob-cx-ai` **só passam a registrar** cada chamada em `ob_ia_chamadas` — a classificação
e o comportamento delas ficam como estavam. Nada no banco mudou nesta etapa (nem função, nem tabela, nem cron); `ob_tick`
`066a986c…`, detector `b6a79aac…` e motivo `e502bb7d…` conferidos depois, iguais. `gen-li-copy` e `gen-email-copy` intocadas.

**Antes de mexer** (`npx supabase functions download <slug> --project-ref pbvjsixlqnuzcnqahbxu --use-api` + `md5sum`): as
quatro publicadas eram iguais ao espelho do repo — `ob-profile-insights` v23 `733f411c…`, `ob-eng-scan-posts` v19 `4498aa42…`,
`ob-li-engage` v21 `d5e40b7c…`, `ob-cx-ai` v18 `508e0069…`. Os publicados viraram os rollbacks:
`fase2/edge-functions/ob-profile-insights/ob-profile-insights.v23.rollback.ts`,
`engajamento/edge-functions/ob-eng-scan-posts/ob-eng-scan-posts.v19.rollback.ts`,
`engajamento/edge-functions/ob-li-engage/index.v21.rollback.ts` e `conexoes/edge-functions/ob-cx-ai/ob-cx-ai.v18.rollback.ts`.

### O que mudou em cada edge

| Edge | Versão | md5 do espelho | Publicada | O que mudou |
|---|---|---|---|---|
| `ob-profile-insights` | **v24** (código v4) | `0822aea876c653bd1b5dd3528e8e8508` (26.913 bytes) | **sim, MCP; publicado = espelho** (download + `cmp`) | bloco comum da `gen-li-copy` copiado byte a byte; `max_tokens` 1024; registro de cada chamada (`acao` = `li-profile-digest-v1`, `ref_id` = `li_outbox.id`); `distill_error` só com o código ("ob-profile-insights: openrouter sem_credito (402)"); `posts_error` só com o nome do erro; o 400 "sem identifier/account" não devolve o identificador |
| `ob-eng-scan-posts` | **v20** | `67974ba485fe56a5e52c989f359bab98` (58.064 bytes) | **sim, MCP; publicado = espelho** | `screenPost` registra (`acao` = `eng-screen-post-v1`, `ref_id` = `ob_eng_targets.id`, `max_tokens` 300); erros lançados e pedido ao OpenRouter idênticos ao v19 |
| `ob-li-engage` | **v22** | `a12569468c7ebf586dfa23071eb642b3` (152.710 bytes) | **não — pronta para a Karime (CLI)** | `callLlm` registra (`acao` = o prompt, `ref_id` = a matrícula do `prepare`); o `preview` (somente leitura, RF-42) **não** registra; erros e pedido idênticos ao v21 |
| `ob-cx-ai` | **v19** | `257b92b030f6264314538fd29dd453cb` (117.918 bytes) | **não — pronta para a Karime (CLI)** | `chamar` registra (`acao` = `cfg.id`, o prompt; `ref_id` = `item_id` da pessoa na nota e no copy, nenhum na voz) e a falta da `OPENROUTER_API_KEY` registra `secret_ausente` nas três ações; retorno e pedido idênticos ao v18 |

**O bloco "IA registro"** (idêntico nas três que já classificavam; fica no **fim** do arquivo, antes do `Deno.serve`):
`classificarOpenRouter` e os `RE_*` são byte a byte os do bloco comum da etapa A (uma regra só para os avisos), aplicados ao
corpo que a edge **já leu**; `registrarChamadaIA` dispara a RPC **sem await** (entrega a promessa ao
`EdgeRuntime.waitUntil`), nunca lança nem rejeita, e erro/exceção viram uma linha `"<edge> passo=registro_ia codigo=… erro=…"`
só com códigos. `acao`, `modelo` e `ref_id` fora do formato (uuid, regex da tabela) ficam de fora em vez de derrubar a linha.
O único `await` novo nas três é ler o corpo de um **erro** HTTP que a edge antes descartava (já chegou; o mesmo timeout vale).
- Por que no fim do arquivo: um mutante antigo da `020_ob_cx_ai.mutantes.mjs` troca a **primeira** ocorrência de
  `if (status === 404) return "modelo_indisponivel";`; com o bloco no topo ele passou a mutar o registro e escapou (56/58).
  Pelo mesmo motivo a falta da chave no `ob-cx-ai` é registrada numa linha **antes** das duas linhas originais (alvo do mutante
  "chave checada só depois de reservar itens"), sem tocá-las. Depois disso, 58/58.

### Mapeamento dos códigos

`ob-eng-scan-posts` e `ob-li-engage` **não tinham código próprio** (toda falha do LLM é transitória / `BarrierUnavailableError`):
o código do registro sai da regra comum sobre a resposta crua. No `ob-cx-ai` (`classifyOpenRouter` + `chamar`):

| `ob-cx-ai` (motivo próprio, que ele continua usando) | Registro (`ob_ia_chamadas.codigo`) |
|---|---|
| pago, conteúdo não vazio | `ok` |
| pago e `cortada` (`finish_reason` length / saída vazia) — `saida_cortada` | `resposta_sem_campo` (transitório; ver O4 abaixo) |
| `moderacao` (403 com moderat/flagged/guardrail/[reasons]) | `pedido_recusado` |
| `chave_recusada` (401; 403 com sinal de chave) | `chave_recusada` |
| `chave_recusada` (403 **sem sinal**, ou de conteúdo fora da regex do cx) | `pedido_recusado` (regra M1 da etapa A) |
| `chave_recusada` (403 com `limit_source`) | `limite_da_chave` / `orcamento` |
| `sem_credito` (todo 402) | `sem_credito`; `limite_da_chave` (`openrouter_key_limit`); `orcamento_em_voo` (em voo **com** Retry-After) |
| `politica_de_dados`, `parametros_nao_suportados`, `modelo_indisponivel` | `modelo_indisponivel` |
| `pedido_recusado` (outros 4xx) | `pedido_recusado` (400 de parâmetro/modelo inválido → `modelo_indisponivel`) |
| `http_429` | `limite_de_requisicoes` |
| `http_5xx` (503 de roteamento → `politica_de_dados`/`parametros_nao_suportados`) | `provedor_fora` (503 de roteamento → `modelo_indisponivel`) |
| `openrouter_sem_resposta` (timeout) | `tempo_esgotado` |
| `falha_de_rede` | `falha_de_rede` |
| `resposta_inesperada` (200 sem `choices`, ou não-JSON) | o código do `error` do corpo, se houver (ex.: 200 com 402 → `sem_credito`); senão `resposta_sem_campo` |
| `secret_ausente` | `secret_ausente` |

**MI7:** todos os códigos que as quatro edges gravam estão entre os 14 que `ob_ia_natureza` aceita (conferido no banco em
21/12; natureza e `ob_ia_codigo_conta` batem com o `NAT` do harness) — **nenhum código novo**, então nada mudou em
`ob_ia_natureza`, no CHECK, em `naturezaIA`/`CODIGOS_CONTA` da etapa A nem no `NAT`. Cinco linhas no formato exato das edges
(uma por edge, com `acao`, `modelo`, `limit_source`, `retry_after_s`, `max_tokens` e `ref_id`) foram aceitas pela RPC real num
bloco desfeito (`raise exception` no fim: ids 142485–142489 consumidos, nada gravado; `ob_ia_chamadas` seguiu com 0 linhas).

**Divergências conhecidas (de propósito, documentadas, sem mudar o `ob-cx-ai`):** um 403 sem sinal para o lote inteiro no
`ob-cx-ai` como `chave_recusada`, mas o registro diz `pedido_recusado` (o aviso é 🟡 a partir de 2 pessoas, não 🔴); um 402 em
voo com Retry-After para o lote como `sem_credito`, mas o registro diz `orcamento_em_voo` (passageiro, sem aviso); e
`saida_cortada`, que o `ob-cx-ai` trata como configuração, vira `resposta_sem_campo` (transitório) — é a O4 da review da B1,
que segue aberta.

### `ob-profile-insights`: `max_tokens` e o que acontece com a pessoa

- **`max_tokens` = 1024.** A edge nunca guardou `usage`; medido pelo que ela grava: 178 digests em `ob_profile_insights`
  (12/08 → 01/10/2026, `openai/gpt-4o-mini`), **máximo 1.291 caracteres** (~350 tokens), mediana 993. 1024 ≈ 3× o máximo.
  O registro novo passa a medir os tokens de verdade. Modelo com raciocínio exige rever o teto (mesma regra da MI4).
- **Uso hoje:** nenhum passo de campanha **ativa** tem `content.profile_analysis = true` (2 passos no total, em campanhas não
  ativas); a última análise é de 01/10. Ou seja, a mudança está no ar mas a edge quase não roda.
- **Quem chama:** só o `ob_tick` (hook v28): no toque de IA com `profile_analysis=true` e `li_outbox.prompt_inputs.insights` nulo,
  dispara a edge pelo `pg_net` e adia a matrícula 3 min; no ciclo seguinte, com `insights` preenchido, vai para a `gen-li-copy`.
- **Numa falha do destilador (qualquer código, inclusive sem crédito):** a pessoa **não vai a erro** e nenhuma tentativa é
  somada — a edge grava `insights = {}` no espelho (como antes), o `ob_tick` segue para a `gen-li-copy`, e a mensagem sai **sem
  a análise de perfil** (o prompt recebe `{}`). Se a falha for da conta (sem crédito), a própria `gen-li-copy` falha com o mesmo
  código e **espera** (K13.2); quando o crédito volta, a copy sai, mas sem o digest. Throttle da leitura (`ob_li_reserve_read`)
  não grava nada e o tick redispara.
- **Por isso a K13.2 não foi aplicada aqui** (a regra era: só se o efeito fosse a pessoa ir a erro). **Proposta, não aplicada:**
  numa falha **da conta**, não gravar `insights = {}` (o tick redispara a cada 3 min até o crédito voltar e a copy sai com o
  digest). Exige, na própria edge, consultar o freio (`ob_ia_freio`) **antes** de `ob_li_reserve_read` — senão cada redisparo
  gasta uma leitura do LinkedIn da conta — e aceitar que, com o crédito fora por dias, essas pessoas ficam paradas antes da copy.
  Cabe na edge (sem tocar o `ob_tick`); fica para a decisão da Karime.
- **Mudança de comportamento intencional (a única):** o v23 aproveitava como digest um conteúdo **parcial** (`finish_reason`
  `length`/`error`); o v4 não (regra M2 do bloco comum) — a pessoa segue sem digest, como em qualquer falha. O harness separa esse
  caso dos demais e confere que o v23 de fato aproveitava.

### Testes e placares

- **Harness** `fase2/edge-functions/openrouter-falhas-b2.harness.mjs` (Node 24, `stripTypeScriptTypes`, roda os bytes dos espelhos
  **e** dos rollbacks; `fetch`, supabase-js, `Deno` e `EdgeRuntime.waitUntil` falsos; a RPC falsa aplica as regras da migração
  `alertas_14_openrouter_registro.sql`): **1194/1194**, saída em `openrouter-falhas-b2.harness.saida.txt`. Cobre:
  blocos idênticos (o comum na `ob-profile-insights`; o de registro nas três; `classificarOpenRouter` e `RE_*` = os da
  `gen-li-copy`); 18 cenários do OpenRouter (ok, 402, 200 com `error` 402, 402 em voo com Retry-After, 402 key limit, 401, 403 de
  moderação com `flagged_input` fictício, 404, 400 de parâmetro, 429, 502 HTML, 503 de roteamento, 200 ilegível, sem `choices`,
  `length`, `choices[0].error`, timeout, rede) **em cada edge pelo ponto de uso** (`screenPost`, `callLlm`, `chamar`,
  `pontuarUm`, o handler inteiro da `ob-profile-insights`) — código, natureza, HTTP, `limit_source`, `retry_after_s`, `acao`,
  `modelo`, `max_tokens`, `ref_id`, tokens e custo; nas três, **o mesmo retorno/erro e o mesmo pedido ao OpenRouter que o
  publicado anterior** em todos os cenários; RPC com `{error}`, exceção síncrona, rejeição e **pendurada** (a edge não espera);
  `waitUntil` recebendo cada registro; `preview` sem registro; `handlePrepare` guardando a matrícula; chave ausente; nada de
  pessoa/prompt/resposta no registro nem no log do registro.
- **Mutantes** `openrouter-falhas-b2.mutantes.py`: **40/40 mortos** (9 da `ob-profile-insights`, 15 do bloco de registro aplicados
  nas três de uma vez, 6 do `ob-eng-scan-posts`, 6 do `ob-li-engage`, 4 do `ob-cx-ai`), saída em
  `openrouter-falhas-b2.mutantes.saida.txt`. O R6 (`ref_id` sem conferir uuid) sobreviveu à 1ª rodada — a asserção "fora do
  formato fica de fora" passava no vazio porque a RPC falsa recusava a linha; passou a exigir que a linha **entre** e ele morreu.
- **Suítes antigas, contra os arquivos novos** (antes → depois, sem regressão): `engajamento/ob-eng-scan-posts.unit.test.mjs`
  67/67 → 67/67; `ob-li-engage.unit.test.mjs` 191/191 → 191/191; `ob-li-engage.mutantes.mjs` 90/90 → 90/90;
  `conexoes/020_ob_cx_ai.unit.test.mjs` 45/45 → 45/45; `020_ob_cx_ai.mutantes.mjs` 58/58 → 58/58 (56/58 na 1ª versão, ver acima);
  `027_ob_cx_ai_voz_copy.unit.test.mjs` 43/43 → 43/43; `027_ob_cx_ai_voz_copy.mutantes.mjs` 70/70 → 70/70; controle
  `fase2/edge-functions/openrouter-falhas.harness.mjs` (etapa A) 482/482. Linhas de resultado em
  `fase2/edge-functions/openrouter-falhas-b2.suites-antigas.saida.txt`. A `ob-eng-scan-posts.unit.test.mjs` derrubou a 1ª
  versão (8 falhas): o `fetch` falso dela não tem `r.text()`; a triagem voltou a ler com `r.json()` (o registro aceita o corpo já
  lido como objeto) e passou.
- **No ar (sem gerar nada):** `ob-profile-insights` v24 com `outbox_id` inexistente → 404 `outbox_id não encontrado`;
  `ob-eng-scan-posts` v20 com ids inexistentes e `dry_run` → 404 `target_id nao encontrado` (`net._http_response` 372939/372940,
  19:55 UTC). Nenhuma chamada ao OpenRouter, nenhuma linha em `ob_ia_chamadas`.

### Publicar `ob-li-engage` e `ob-cx-ai` (a Karime roda; o modo automático barra deploy pela CLI)

Não cabem no `deploy_edge_function` do MCP (152,7 KB e 117,9 KB). Árvores prontas no scratchpad da sessão (não no repo):
`…\scratchpad\b2deploy\supabase\functions\{ob-li-engage,ob-cx-ai}\index.ts` (= os espelhos) e
`…\scratchpad\b2deploy-rollback\supabase\functions\{ob-li-engage,ob-cx-ai}\index.ts` (= os publicados de hoje). Se o scratchpad
tiver sido limpo, recriar copiando `engajamento/edge-functions/ob-li-engage/index.ts` e `conexoes/edge-functions/ob-cx-ai/index.ts`
para `supabase/functions/<slug>/index.ts` numa pasta vazia. **Sempre com `--project-ref`** (a conta tem outro projeto):

```bash
cd <pasta>\b2deploy
npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt
npx supabase functions deploy ob-cx-ai --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt
```

Conferência depois (numa pasta vazia): publicado = espelho pelo md5.

```bash
npx supabase functions download ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --use-api
npx supabase functions download ob-cx-ai --project-ref pbvjsixlqnuzcnqahbxu --use-api
md5sum supabase/functions/ob-li-engage/index.ts   # a12569468c7ebf586dfa23071eb642b3 (v22)
md5sum supabase/functions/ob-cx-ai/index.ts       # 257b92b030f6264314538fd29dd453cb (v19)
```

Prova no ar sem gerar nada (ids inexistentes; segredo lido do Vault dentro do SQL): `ob-li-engage` `{action:"prepare",
enrollment_id:<uuid inexistente>, step_id:<uuid inexistente>}` → 404 `matricula_inexistente`; `ob-cx-ai` `{action:"score",
round_id:<uuid inexistente>}` (dry_run é o padrão) → 404 `rodada_inexistente` — as duas respostas medidas hoje nos publicados
v21/v18 (`net._http_response` 372943/372944, `chamadas_externas.llm = 0`), o mesmo caminho do código novo. Rollback: o mesmo `deploy` de dentro de
`b2deploy-rollback` (md5 esperado depois: `d5e40b7c…` e `508e0069…`).

### O que fica aberto

- **Publicar `ob-li-engage` v22 e `ob-cx-ai` v19** (Karime, CLI) e conferir o md5.
- **1ª linha real** de cada edge em `ob_ia_chamadas` (só aparece quando a rotina de curtidas, um prepare de comentário, uma
  rodada de conexões ou uma análise de perfil chamar o OpenRouter).
- **Proposta K13.2 na `ob-profile-insights`** (esperar em vez de seguir sem digest) — decisão da Karime.
- **Sem freio nas três:** numa falha da conta, `ob-eng-scan-posts`/`ob-li-engage` seguem chamando no ritmo delas (cada chamada
  vira uma linha `configuracao`, que mantém o aviso aberto; um 402 não cobra). Pôr o freio mudaria o comportamento — fora do
  escopo da 13.4.
- **Achados anteriores, não mexidos (comportamento das edges)** — o primeiro foi corrigido depois na v21 (MI1 da review, ver
  14e): a `ob-eng-scan-posts` põe `String(e)` do `JSON.parse` da
  resposta do modelo na mensagem de erro e no `console.warn` ("triagem ilegivel … SyntaxError…" cita um trecho da resposta, que
  pode citar o post); o `ob-cx-ai` devolve até 200 caracteres da `message` do provedor em `detalhe.mensagem_do_provedor`. E o
  `registrarIA` do bloco comum (etapa A, `gen-li-copy`/`gen-email-copy`) espera a RPC: se ela lançasse, derrubaria a geração
  (o supabase-js devolve `{error}` e não lança; a `ob-profile-insights` embrulha a chamada por isso).
- **`unipile-admin`** também usa a `OPENROUTER_API_KEY` (`CREDENCIAIS.md`) e não registra — fora da lista da K13.3.
- O4 (corte por `max_tokens` tratado como passageiro) segue para a 13.7.

## Ajustes da review da B2 (14e) — aplicados em 21/12/2026

Review: `13_task_review.md`, "Review da etapa B2" (aprovado com observações; M1 maior, MI1 e MI2 menores). As três decisões
que a review deixou para a Karime foram **decididas por Claude em 21/12, revisáveis pela Karime** (D1–D3 abaixo).

### Decisões (decididas por Claude em 21/12, revisáveis pela Karime)

| # | Decisão | Como ficou |
|---|---|---|
| **D1** | Fechamento do `openrouter_config` | A chave continua `openrouter_config:<código>`, juntando as edges que falham com aquele código, cada uma com a sua linha de efeito. Para os códigos **da conta** (`sem_credito`, `limite_da_chave`, `orcamento`, `chave_recusada`, `secret_ausente`), um `ok` de **qualquer** edge depois da última falha resolve (prova que a conta voltou) e o motivo dá 🟢; se uma edge falhar de novo depois disso, a chave reabre. `modelo_indisponivel` segue por edge + modelo; `pedido_recusado` por edge + prompt. Efeito colateral aceito: um `ok` barato (triagem, 300 tokens) pode fechar enquanto um pedido caro ainda falha por "custo máximo excede o saldo"; a próxima falha reabre. Também: um `ok` de outra edge fecha mesmo com mensagem da copy esperando (a M2 da 14d só segura a chave enquanto há falha pendente) |
| **D2** | `pedido_recusado` vindo das triagens | As recusas de `ob-eng-scan-posts` e `ob-li-engage` **não contam** para o aviso nem para o motivo (moderação do post de um terceiro, que a triagem existe para barrar). Continuam em `ob_ia_chamadas`, para o resumo |
| **D3** | Cartão de voz do `ob-cx-ai` sem `ref_id` | **Não conta como pessoa:** `count(distinct ref_id)` ignora as linhas sem `ref_id` (antes, `coalesce(ref_id, id)` contava cada chamada como uma pessoa) |

### O que mudou no banco — migração `20261221202419` (`motor/alertas_14e_openrouter_edges.sql`)

`md5(statements[1])` = `md5sum` do arquivo = **`01a6ea4ff5d846c76979d4bbf904bb90`** (42.764 bytes, LF, 0 CR). Guarda de 9
corpos vivos; aborta se já aplicada.

| Objeto | Antes → depois | Como |
|---|---|---|
| `ob_openrouter_alerts` | `5a6ce627…` → **`af7f7d479771fa11306dc7e599f2c50b`** | patch âncora-aborta **só na seção 2** (configuração); prova reversa = `5a6ce627`: saldo e sonda intocados por construção |
| `ob_alert_motivo` | `e502bb7d…` → **`732c54d2a5cac5bc38d126b29170ff5f`** | patch âncora-aborta só no ramo `openrouter_config`; prova reversa = `e502bb7d`; atributos e ACL iguais |
| `ob_openrouter_alvo_prova` | `ab951da5…` → **`f1fae8ef38dd2d6c5346587e0f94586b`** | `create or replace` guardado pelo md5; devolve `'conta'` para as cinco da conta |
| `ob_openrouter_prova_global(text)` | nova | `ob_ia_codigo_conta(c)` menos `modelo_indisponivel` |
| `ob_openrouter_recusa_conta(text)` | nova | falso para `ob-eng-scan-posts` e `ob-li-engage` |
| `ob_openrouter_efeito(edge, código)` | nova | o que acontece enquanto a falha dura, por edge (texto abaixo) |
| `ob_engine_alerts` | **igual, `b6a79aac…`** | a peça 20 só chama `ob_openrouter_alerts` |
| `ob_tick` `066a986c…`, `ob_alert_reconcile_v2` `10357d91…`, `ob_alert_digest` `d4773d05…`, `ob_openrouter_esperando` `34666f64…`, `ob_openrouter_config_limites` `3919bc94…` | iguais | conferidos na guarda, na conferência final da migração e na asserção 28 |

Grants das três funções novas: só `postgres` e `service_role` (conferido na migração e na asserção 31). No estado real, depois
de aplicar: `ob_openrouter_alerts()` = 0 linhas, `ob_ia_chamadas` = 0 linhas, o detector respondeu.

**O texto por edge** (`ob_openrouter_efeito`, lido no código de cada edge em 21/12):

| Edge | Falha de configuração (o que acontece enquanto dura) | `pedido_recusado` |
|---|---|---|
| `gen-li-copy` | a IA não escreve; as mensagens esperam e voltam sozinhas, sem gastar tentativa | cada recusa conta tentativa; passadas **6**, a pessoa sai da cadência com erro |
| `gen-email-copy` | idem, e-mails | idem; passadas **3** |
| `ob-profile-insights` | as mensagens que pedem a análise saem sem ela; a análise não é refeita | a mensagem dessa pessoa sai sem a análise |
| `ob-cx-ai` | a rodada parou e **não volta sozinha**: rodar de novo a skill de conexões | a pessoa recusada fica reprovada na rodada |
| `ob-eng-scan-posts` | os posts novos não são triados, nenhuma curtida nova sai; cada pessoa é varrida de novo em ~1 dia (o `unlock` final reagenda em 20–24 h) e volta sozinha | não conta (D2) |
| `ob-li-engage` | o passo não fica pronto e nada é publicado (`BarrierUnavailableError` → `noop barreira_indisponivel`); a preparação é tentada de novo nas rodadas seguintes | não conta (D2) |

O "Esperando por isso agora" só aparece quando a falha é da copy (ou há mensagem esperando); o "6 no LinkedIn, 3 no
e-mail" saiu do texto geral e ficou só nas linhas da `gen-li-copy`/`gen-email-copy`; o "quando fecha" das falhas da conta
diz "qualquer chamada do motor … de qualquer função … se uma função falhar de novo depois disso, ele reabre".

**Ensaio antes de aplicar:** migração + suíte na mesma transação desfeita: 31/32 (a única falha era o md5 do motivo ainda
como marcador; alerts já `af7f7d47`).

**Suíte** `motor/alertas_14e_openrouter_edges.test.sql` (32 asserções, fixtures só em `ob_ia_chamadas`, em 2035–2041 e uma
em `now() − 1 s`; troca `ob_openrouter_esperando` dentro da transação e devolve; nada fica): **32/32** do arquivo
(`[ARQUIVO alertas_14e suite md5=5e489042c2729974f96feb7f9560c9f8 bytes=22576]` e `M0 … 32/32` em `query_logs`, 20:26:49–
20:27:06 UTC; ~16,5 s por rodada, quase tudo `ob_openrouter_esperando`). Cobre fixtures reais de `ob-cx-ai` (sem crédito,
voz sem `ref_id`, modelo indisponível, recusa), `ob-profile-insights`, `ob-eng-scan-posts` e `ob-li-engage` (efeito e
recusa de triagem), três edges na mesma chave, o fim de semana com gente esperando, o motivo nos quatro casos e o detector de
verdade com uma falha do `ob-cx-ai`. **A suíte da 14d** passa a falhar por construção nas asserções 18 ("ok de outra edge não
fecha" — agora fecha, D1), 34 (alvo da conta = `'conta'`) e 66 (md5 do motivo); as de saldo e sonda seguem valendo (seções
intocadas). Não foi rodada de novo nesta etapa.

**Mutantes** `motor/alertas_14e_openrouter_edges.mutantes.py`: **13/13 mortos** (+ M0), em dois lotes (20:26 e 20:28 UTC,
`MUTANTE alertas_14e` em `query_logs`): alvo sem `'conta'`; `ok` de outras edges fora do último ok; recusa de triagem
contando; `ref_id` nulo como pessoa; "esperando" em toda edge; texto único da copy; recusa com o limite da copy para todos;
motivo sem prova global; motivo com recusa de triagem; `ob-li-engage` voltando a contar; `modelo_indisponivel` como da conta;
efeito do `ob-cx-ai` errado; "quando fecha" antigo. Cada um derrubou ao menos uma asserção além da 29 (md5).

**Rollback** `motor/alertas_14e_openrouter_edges_rollback.sql` (`d92c6bf9…`, sem apagar objetos): volta a seção 2 de
alerts (prova reversa), o ramo do motivo (prova reversa), o corpo da 14d da `alvo_prova` e tira o EXECUTE de `service_role`
das três funções novas. **Ensaiado** numa transação desfeita (raise no fim): alerts `5a6ce627`, motivo `e502bb7d`, alvo
`ab951da5`, detector `b6a79aac` e respondendo; ACL do motivo igual; `ob_openrouter_efeito` só `postgres`. No ensaio, o bloco
de alerts rodou como no arquivo; o do motivo foi ensaiado pelo efeito (as quatro diferenças, conferindo que o resultado é
exatamente `e502bb7d`), não pelo bloco do arquivo. O cabeçalho avisa que aplicá-lo com aviso `openrouter_config` aberto
pode postar no Discord.

### MI1 — `ob-eng-scan-posts` v21

O `String(e)` do `JSON.parse` saiu do erro (`triagem ilegivel […]: json_invalido`) e do `console.warn` da triagem
(`error: e instanceof SyntaxError ? "json_invalido" : String(e)`, que cobre também o `r.json()` do corpo ilegível), como no
`callLlmJson` do `ob-li-engage`. Os outros erros (frases fixas) saem como antes. **Publicada pelo MCP como v21; publicado =
espelho** (`functions download` + `cmp`): **`2a342f4227abe9d71c17966d01500c00`** (58.840 bytes). Rollback:
`ob-eng-scan-posts.v20.rollback.ts` (`67974ba4…`). Prova no ar: ids inexistentes → 404 `target_id nao encontrado`.
Testes: harness B2 **1197/1197** (3 asserções novas: o erro sai com `json_invalido` e sem a resposta; o v19/v20 citava — controle;
o `console.warn` troca o `SyntaxError`), mutantes **42/42** (S7 e S8 novos, os dois mortos), suíte antiga
`ob-eng-scan-posts.unit.test.mjs` 67/67.

### MI2 — quem mais chama o OpenRouter (inventário de "todas", K13.3)

| Quem | Registra? | Por quê |
|---|---|---|
| `gen-li-copy`, `gen-email-copy` (etapa A); `ob-profile-insights`, `ob-eng-scan-posts`, `ob-li-engage`, `ob-cx-ai` (B2) | sim | o escopo da K13.3 |
| `ob-ia-saldo` | não (tem o próprio registro, `ob_ia_saldo`) | é a sonda de saldo |
| **`gen-li-copy-preview`** (v14) | **não — fica fora** (decidido por Claude em 21/12, revisável pela Karime) | é a bancada de prompt: prévia, sem envio, sem pessoa esperando, como o `preview` do `ob-li-engage`. **Diverge da `gen-li-copy` desde a etapa A** (sem `max_tokens`, sem conferir `error` no corpo, sem registro); o cabeçalho dela diz que é cópia "verbatim" e tem de mudar junto. O efeito é só a mensagem de erro mostrada na prévia: um 402 ou um corte volta a aparecer como "LLM sem campo útil" |
| `unipile-admin` | não | fora da lista da K13.3; ferramenta administrativa |
| **Leitor local da skill de conexões** (`plugins/.../campanha-conexoes/leitor/ob-cx-site.ts`, `rede.mjs`) | não | roda no computador de quem faz a análise, fora do motor e sem o `service_role`; a skill mostra a falha na hora |
| `ob-cx-site` | não chama mais | desligada (tarefa 9.8 de conexões): só responde 410 |
| `ob-cx-probe-site`, `li-screen-post` (rascunho em `mnt/`) | — | sonda temporária e rascunho, não publicados no fluxo |

`CREDENCIAIS.md` (linha do `OPENROUTER_API_KEY`) ganhou a `gen-li-copy-preview`, o leitor local e a nota de quem registra.

### O4 — corte por `max_tokens` no `ob-cx-ai` (só documentado; tarefa seguinte)

O `ob-cx-ai` roda em Haiku/Sonnet 5.5 com raciocínio. O `saida_cortada` dele (configuração para ele) vai ao registro como
`resposta_sem_campo`, que é passageiro e não abre aviso: se o raciocínio comer o `MAX_TOKENS`, toda pessoa da rodada sai "sem
saída útil" e nada avisa no Discord (a skill mostra a quem roda). Fica como tarefa seguinte (ex.: aviso quando X% das
chamadas de um prompt em 1 h saem cortadas), junto da O4 da B1.

### O que fica aberto depois da 14e

- Publicar `ob-li-engage` v22 e `ob-cx-ai` v19 (Karime, CLI). **As árvores da CLI não mudaram** (a 14e não toca as edges):
  md5 seguem `a1256946…` e `257b92b0…`.
- A 1ª linha real de cada edge em `ob_ia_chamadas` (O1 da review).
- O4 (acima) e a proposta K13.2 da `ob-profile-insights`.
- Rodar de novo a suíte da 14d para registrar as três asserções que caem por construção (18, 34, 66).
- `gen-li-copy-preview` fora do bloco comum (MI2): rever se ela voltar a ser usada para testar modelo novo.

## Etapa C (13.7 e 13.8) — 21/12/2026

### Prova de que as duas edges publicadas pela CLI sobem

`ob-li-engage` (plataforma v22, `verify_jwt=false`) e `ob-cx-ai` (v19) chamadas às 21:28:03 UTC por `net.http_post`, com o
`LI_PUSH_SECRET` lido do Vault dentro do SQL (não impresso) e só ids inexistentes: `prepare` com matrícula e passo
inexistentes → **404 `matricula_inexistente`**, `chamadas_externas: {unipile: 0, llm: 0}` (`net._http_response` 373031);
`score` com rodada inexistente (dry-run padrão) → **404 `rodada_inexistente`** (373032). `ob_ia_chamadas` 0 linhas antes e
depois. Nada chamou o OpenRouter nem a Unipile.

### 13.7 — documentos

- `fase2/ALERTAS-MOTOR-RUNBOOK.md`: nota de atualização, linha 20 na tabela de condições e a seção nova **"OpenRouter:
  saldo, falha da conta e sonda"** (as cinco chaves e o que fazer, fechamento, passageiras, limites e suas funções, a sonda
  e o cron 150, `ob_ia_chamadas` e o freio, K13.2, consultas prontas sem dado de lead, rollback em ordem, desempenho);
  "Peças / fontes" com os arquivos da 13.0 e o detector `b6a79aac…` (18 peças).
- **Sobre "aquecer o detector depois do patch":** o runbook diz o contrário do que a B1 escreveu no começo — a review MI1
  provou que a lentidão é cache frio em quase toda rodada (também com o corpo antigo), então aquecer não ajuda; o que vale é
  conferir a rodada seguinte do cron 38 e o teto de 30 s.
- `CREDENCIAIS.md`: a linha do `OPENROUTER_API_KEY` (inventário da B2 mantido, sem duplicar) ganhou o "sem ela" real de hoje
  (copy espera em vez de erro, análise sem resumo, triagens/preparo param, conexões param e não voltam sozinhas, o aviso,
  a sonda com a mesma chave; `ob-cx-site` desligada); a tabela de contas externas idem.
- `INDEX.md`: `ob-ia-saldo` (linha nova), versões novas de `gen-li-copy` v49, `gen-email-copy` v26, `ob-profile-insights` v24,
  `ob-li-engage` v22, `ob-cx-ai` v19 (e `ob-eng-scan-posts` v21), o parágrafo das migrações `alertas_14`–`14e` (tabelas
  `ob_ia_chamadas`, `ob_ia_saldo`, `ob_ia_freio_sonda`, cron 150) e a frase na linha dos alertas.
- `CLAUDE.md` da raiz: na linha dos Health alerts, `ob_engine_alerts()` passa a **18 branches** (conferido no banco: 18 peças
  pelo split `\n  union all\n`, ramos 1–5, 7, 8, 10–20; md5 `b6a79aac…`) e duas frases sobre a peça 20, a sonda e a K13.2.
- `tasks.md` (linha 13.0) e esta ficha.

**Suítes históricas** (rodadas do arquivo uma vez pelo envelope de md5, por um subagente; md5 e placar conferidos por mim
em `query_logs`), depois marcadas como históricas no cabeçalho (o cabeçalho mudou o md5 dos arquivos; o texto rodado é o de
antes):

| Suíte | md5 rodado | Quando (UTC) | Placar | Caíram |
|---|---|---|---|---|
| `alertas_14d_openrouter_ajustes.test.sql` | `6b45a778…` (37.020 bytes) | 21:37:10–21:37:24 | **69/74** | 18, 29, 34, 56, 66 |
| `alertas_14c_openrouter_alertas.test.sql` | `f330a824…` (32.576 bytes) | 21:39:13–21:39:15 | **52/62** | 03, 11, 16, 18, 21, 22, 25, 46, 50, 55 |

Todas por construção: na 14d, 18/29/56 são a D1 (falha da conta fecha com `ok` de qualquer edge), 34 o alvo `'conta'` e 66
o md5 do motivo — **a ficha da 14e previa só 18, 34 e 66; a 29 e a 56 também são da D1** (o cabeçalho da suíte da 14e, não
alterado para não mudar o md5 provado, cita só as três). Na 14c: 03/11 (MI3), 18 (M2), 21/22/50 (MI4), 16/25/46 (D1), 55 (md5).
Suíte vigente: a da 14e (32/32), e a da 14d para saldo e sonda. Nenhuma migração nova.

### 13.8 — as matrículas paradas (K13.6: reprocessar só as 4 das campanhas ativas)

**Lista conferida em 21/12** (`li_outbox_steps.status='failed'`, `error_reason ilike '%llm%'`, 90 dias, ligado por
`li_outbox.ob_enrollment_id`): **12 — 4 nas ativas e 8 nas pausadas, como na ficha.** Todas `error`/`li_max_attempts`,
`li_outbox.attempts = 6`, passo `step_no 2` (2ª mensagem) `failed` "LLM sem campo util", sem texto.

| Campanha | Status | Matrículas (ids internos) |
|---|---|---|
| Networking BR nos EUA - Tiago - Set/26 (`322ddead…`) | active | `9c2ac1f1-7e5a-4f22-a0b9-1e2798cd11b1`, `792d7a5c-d1c0-426d-943c-1519bd12ab81`, `7d571e64-87c7-45f5-b29d-154cba6f35a8` |
| Networking BR nos EUA - Rodrigo - Set/26 (`395da82e…`) | active | `5c54b962-6c30-4c11-8481-e05b3898e2df` |
| Partner Network US - ICP4 Sponsors - Set/26 | paused | 5 (`8b242e64…`, `55a209e9…`, `a021a9d4…`, `b0f4af15…`, `58ddedad…`) — ficam |
| Partner Network US - ICP1 Board - Set/26 | paused | 1 (`626c2891…`) — fica |
| Partner Network US - ICP3 Tech Leaders - Set/26 | paused | 1 (`71dcdfb3…`) — fica |
| Partner Network US - ICP6 Ecossistema - Set/26 | paused | 1 (`896c3cff…`) — fica |

**As 4:** passo seguinte = `linkedin_message` sort_order 2, `days 0`, prompt `li-networking-br-us(-tiago)-msg-ai-v1` (modo `ai`,
`openai/gpt-4o-mini`), `pt-BR`, sem `profile_analysis`; convite aceito, 1ª mensagem enviada em 23/11, nenhuma resposta; lead sem
`do_not_contact`/`hard_bounced`/`unsubscribed`, sem supressão do LinkedIn; contas `7b-p6wn7…` (Tiago) e `SxEfOKhc…` (Rodrigo)
ativas.

⚠️ **Dois fatos para a decisão (não mudam o arquivo):**
- A cadência é convite → mensagem 1 → mensagem 2 → fim, as duas mensagens com `days 0`: a 2ª foi feita para sair **minutos
  depois** da 1ª. Reprocessada agora, ela chega **~4 semanas depois** da 1ª (23/11 → dezembro), gerada pelo mesmo prompt.
- **Cada uma das 4 pessoas também está na outra campanha Networking** (outro remetente): 3 já receberam lá convite + as duas
  mensagens em set–out (matrículas `completed`) e 1 recebeu só um convite que expirou sem aceite (`expired`,
  `invite_not_accepted_30d`). Nenhuma respondeu em nenhuma. Reprocessar = mais uma mensagem da Luby para gente que já teve 3
  toques de outra pessoa da Luby sem responder.

**Contexto que muda a leitura desses fatos** (review C, MI3, conferido pelo revisor nos prompts e nas campanhas):
- **A mensagem que falta é a principal.** A mensagem 1 foi o template de "obrigado" (`…-thanks-tpl-v1`, 18–21 caracteres); a 2
  é a de IA (`…-msg-ai-v1`), a que entra no assunto. Hoje as 4 só receberam o "obrigado" e nunca a abordagem.
- **O prompt da mensagem 2 diz que ela é "enviada logo após a conexão ser aceita".** O aceite foi entre 21 e 23/11: gerada
  agora, ela pode soar como se a conexão fosse de agora, 4 semanas depois.
- **Estar nas duas campanhas é o normal delas:** 331 das 392 (Rodrigo) e das 398 (Tiago) matrículas são de pessoas que estão
  nas duas. As 4 não são exceção; para 3 delas, a mensagem que falta é a mesma abordagem que o outro CTO já mandou em set/out.
- **24 e 25/12 contam como dia útil** (o motor não tem feriado): aplicado nesta semana, pode sair na semana do Natal.
- Alternativa: deixar as 4 em `error`, e a cadência delas termina no "obrigado".

**Caminho de volta** (lido do `ob_tick` vivo `066a986c…` e da `gen-li-copy` v49):
1. O tick só pega matrícula `active`/`waiting` com `next_run_at <= now()`; o `next_step_id` das 4 já é o passo que falhou.
2. Antes de gerar a copy ele aplica o backstop `li_outbox.attempts >= 6 → error 'li_max_attempts'`: **`attempts` precisa voltar a
   0**, senão a matrícula volta a erro no 1º tick. A v49 não soma falha da conta (K13.2).
3. A copy é gerada quando o passo do LinkedIn não está `copy_ready` e o `body_text` está vazio (qualquer status; a `gen-li-copy`
   não confere o status). O passo volta a `pending` sem `error_reason` (o estado que o tick cria); `llm_raw_output` não é tocado.
4. Depois, sozinho: tick do LinkedIn (minuto ímpar, seg–sex) → janela da conta (`ob_li_in_window`) → `gen-li-copy` → tick
   seguinte: `ob_li_budget` (mensagens do dia) + token bucket `ob_li_reserve_action` → `unipile-push` `message`.

**O arquivo** `motor/alertas_14f_reprocessar_4_networking.sql` (**`60fb6b57a1b1b278c40c1ce49b555181`**, 9.849 bytes, LF, 0 CR) e
o rollback `motor/alertas_14f_reprocessar_4_networking_rollback.sql` (**`79a1d94e8ce42a73c6bb028eee726e7d`**, 6.543 bytes, LF,
0 CR) — versões depois da review C (antes: `d4267bc8…` e `74169654…`).
Canal: `execute_sql` (dado, não esquema; sem DELETE). Guarda: exatamente as 4; `error`/`li_max_attempts`; campanha `active` e
uma das duas Networking; passo `linkedin_message`; `attempts >= 6`; passo sem texto, `failed` com motivo LLM ou `pending` sem
motivo (o que o rollback deixa ao desfazer uma copy); lead sem bloqueio nem supressão; conta ativa; **sem resposta em lugar
nenhum** — `ob_enrollments.replied_at`, `li_outbox.replied_at` de qualquer `li_outbox` da pessoa (matrículas dela ou o mesmo
`provider_id`) e `messages_received` das matrículas dela (review C, O1: `ob_stop_on_reply` ignora matrícula em `error`, então
só `li_outbox`/`messages_received` provam) — qualquer falha aborta sem gravar. Cada UPDATE confere 4 linhas, e os de `li_outbox`
e `ob_enrollments` repetem `replied_at is null` (MI1). Grava uma `ob_activities` `enrollment_reprocessed` (`system`) por matrícula.

**O rollback** (review C, M1) trava as 4 (`for update`) e **aborta, sem gravar, se houver chamada em voo**: requisição na fila do
pg_net (`net.http_request_queue`) citando o `li_outbox` dela, ou `next_run_at` nos próximos 6 min (o tick marca +3 min ao mandar
gerar e +5 min ao mandar enviar; o pg_net drena ~2 min depois e a `unipile-push` não confere a matrícula). Nesse caso: esperar
~10 min e rodar de novo. Também aborta se algum passo estiver `sent`. Quando passa: passo ainda sem copy → `failed` "LLM sem
campo util" (o estado de 23/11); passo `copy_ready` → **`pending` sem texto** (`body_text`/`char_count` nulos), para uma
reativação futura gerar de novo em vez de mandar a copy velha e para o 14f poder rodar outra vez. `li_outbox.first_message`
fica com a copy gerada (documentado: sem efeito, o tick gera de novo antes de enviar). Grava `enrollment_reprocess_reverted`; as
linhas de atividade não são apagadas.

**Ensaio** (21:32:24 UTC, um bloco com os dois arquivos colados, `md5(texto)` = `md5sum` dos dois, terminando em `raise
exception`): antes `error|li_max_attempts|att=6|failed`; **depois `active`, `next_run_at` = agora, `attempts=0`, passo
`pending`**, 4 atividades; `ob_tick(true, 200, false, '{linkedin}')` antes **processed 0 / would_send 0** e depois **processed 4
/ would_send 4** (as 4 chegam ao "gerar a copy", dentro da janela, sem erro); depois o rollback no mesmo bloco → estado
**idêntico ao de antes, exceto `updated_at`** (o gatilho `moddatetime` de `li_outbox`/`li_outbox_steps`; `error_at` e o md5 do
`llm_raw_output` iguais). Conferido depois: as 4 seguem `error`, 0 atividades `enrollment_reprocess%`.

**Ensaio 2, com os arquivos corrigidos** (22:03:26 UTC, um bloco que termina em `raise exception`, montado por Python a partir
dos bytes do disco; `md5(texto)` = `60fb6b57…` e `79a1d94e…`):
- ida: as 4 `active`, `attempts=0`, passo `pending`; `ob_tick(true, 200, false, '{linkedin}')` **processed 89 → 93, would_send 0
  → 4** (as 89 são outras matrículas esperando: `waiting` 89 nos dois);
- **A — o cenário da review** (copy gravada, `copy_ready`, texto de fixture, `next_run_at` +5 min): o rollback **abortou**,
  "chamada em voo (fila do pg_net=f, next_run_at em 300 s): esperar ~10 min e rodar de novo", nas 4;
- **A2** (copy gravada, `next_run_at` no passado, uma requisição na fila citando o `li_outbox` de uma — para `127.0.0.1:9`,
  desfeita com o bloco, nunca saiu): **abortou** só por ela, "fila do pg_net=t";
- **B** (copy gravada, nada em voo): o rollback **limpou** — as 4 `error`/`li_max_attempts`, `error_at` original, `attempts=6`,
  passo **`pending` sem texto**; e o 14f rodou de novo em cima disso (B2): as 4 `active`, dry-run would_send 4;
- **C** (rollback logo depois da ida): igual ao de antes sem `updated_at` = **t**; com `updated_at` = f;
- fila do pg_net 0 → 0. Conferido depois: as 4 em `error`, 0 atividades `enrollment_reprocess%`, nada de `ensaio-14f` na fila
  nem em `net._http_response`.

**Quando sairia.** Contas do mercado `us`, janela 9–19 `America/New_York`, seg–sex (sem calendário de feriado: 24 e 25/12
contam como dia útil). Às 21:30 UTC de 21/12 (16:30 ET) as duas estavam na janela, com 40 de 40 mensagens do dia livres e balde
de até 2 (Tiago) / 3 (Rodrigo) ações, recarga 18/h; nenhuma outra matrícula de LinkedIn vencida no momento (dry-run: 0). Aplicado dentro da janela: a copy no 1º tick ímpar (≤ 2 min) e o envio no tick seguinte;
no Tiago a 3ª mensagem espera ~3,3 min por uma ficha. **As 4 sairiam em ~5–10 min.** Aplicado depois das 00:00 UTC (19:00 ET),
o tick só adia de 45 em 45 min e elas saem na abertura seguinte, 9:00 ET (14:00 UTC) do próximo dia útil.

**Custo.** Saldo na sonda às 21:34 UTC: **US$ 42,51** (`total_usage` 147,488251; subiu US$ 0,0002 desde 17:08, uso de outras chaves da organização). Média medida desses dois
prompts com `usage.cost`: **US$ 0,000237 por mensagem** (246 gerações, máx. US$ 0,000286) → **4 × ≈ US$ 0,001**. A sonda não
gasta.

**Decisão (Karime, 21/12/2026): deixar as 4 como estão — não aplicado.** As 4 seguem `error`/`li_max_attempts`; a cadência
delas termina no "obrigado". Os dois arquivos ficam no repo como receita, caso um dia se queira reativar (vale o que segue).

**Para aplicar algum dia.** Reativar matrícula de gente real é decisão da Karime: aplicar só com o "sim" dela (com os fatos e o contexto
acima na mesa), dentro da janela (9–19 ET, seg–sex). Depois de aplicar: conferir em ~10 min `li_outbox_steps` (`copy_ready` → `sent`), as 4 linhas `ok` em
`ob_ia_chamadas` (a 1ª linha real da `gen-li-copy`) e nenhuma matrícula de volta a `error`.

### O que ficou aberto

- **13.8:** decidida em 21/12 — não reprocessar (as 4 ficam em `error`).
  As 8 das Partner Network ficam até as campanhas voltarem (mesmo caminho, outro arquivo; os prompts delas são Sonnet 4.6).
- A 1ª linha real de cada edge em `ob_ia_chamadas` (0 às 21:40 de 21/12).
- Contagem das passageiras no resumo diário (K13.5): `alertas_14c_resumo_diario_PROPOSTA.sql`, não aplicada.
- Índice parcial de `email_outbox` para `ob_openrouter_esperando()` (DDL em tabela viva, decisão da Karime).
- Proposta K13.2 na `ob-profile-insights` (esperar em vez de seguir sem o resumo) — decisão da Karime.
- O4: corte por `max_tokens` (inclusive no `ob-cx-ai` com raciocínio) é passageiro e não avisa — tarefa seguinte.
- Sem freio em `ob-eng-scan-posts`/`ob-li-engage`/`ob-cx-ai`; `gen-li-copy-preview` fora do bloco comum.
- `openrouter-credits-alert` (edge fora do repo): aposentar ou manter — Karime.
- `cold-call/023` caso 17 fixa o md5 inteiro do detector e do motivo (cai por construção a cada patch).
- Histerese no fechamento do saldo; custo do detector inteiro (média 10 s, máx. 28,1 s de 30 s).
- O cabeçalho da suíte da 14e cita só 18/34/66 como quedas da 14d (são 18/29/34/56/66); não alterado para não mudar o md5
  provado.

## Critérios de sucesso

Marcados em 21/12/2026 (etapa C); `[x]` só no que foi verificado, com a prova ao lado.

- [x] Reprodução: com o registro e os ramos novos, 21/10 e 23/11 teriam aberto `openrouter_config:sem_credito` 🔴 na
  primeira falha, com a edge e o modelo no texto. (Reprodução da 14c, transação desfeita.)
- [x] Nenhuma falha do OpenRouter grava mais "LLM sem campo útil" quando o corpo traz `error` (no topo **ou** em
  `choices[0].error`), e nenhum conteúdo parcial (`finish_reason` `error`/`length`) vira copy. (Harness 482/482 e mutantes da
  etapa A; ainda sem falha real depois do deploy.)
- [x] Um 403 por conteúdo ou sem sinal nunca vira falha da conta (não prende a pessoa nem freia o modelo para os outros).
  (Harness, M1 da etapa A.)
- [x] Na falha, nada que venha do prompt é gravado (`llm_raw_output` só com códigos). (Harness, O1/X5.)
- [x] A sonda grava de hora em hora; desligá-la abre `openrouter_sonda_parada` em até 3 h. (Duas linhas por hora em
  `ob_ia_saldo` de 17:08 a 21:34 de 21/12; a abertura em 3 h pelas suítes 14c/14d.)
- [x] 🟢 só com chamada bem-sucedida depois da abertura; sem ela, ⚪. (Suítes 14c/14d/14e e mutantes do motivo.)
- [x] Uma falha de configuração não fecha ⚪ por falta de chamada (fim de semana) enquanto houver mensagem esperando com o
  código (14d, M2). (Suíte 14d 35–39.)
- [x] `pedido_recusado` só avisa a partir de 2 pessoas e tem 🟢 alcançável (14d, MI4); 🔴 do saldo pelo ritmo só com 3+ dias de
  leitura (14d, MI3). (Suíte 14d.)
- [x] A seção de configuração e o motivo crescem linearmente, sem varrer os `ok` da retenção (14d, M1). (Bench da 14d.)
- [x] md5: publicado = espelho em todas as edges tocadas; `statements[1]` = arquivo em cada migração; o detector fora dos
  ramos novos e o `ob_tick` intactos. (Edges da A/B2 conferidas por bytes; `ob-li-engage`/`ob-cx-ai` pelo download do
  orquestrador; 21/12 21:40: detector `b6a79aac…` 18 peças, `ob_tick` `066a986c…`.)
- [x] Nenhum texto de lead, prompt ou resposta no registro, nos logs ou no Discord. (Harness varre o gravado e o log; o texto dos
  avisos é montado só de códigos e contagens; nenhum aviso `openrouter_*` postado até agora.)

## Testes da tarefa

- Suíte do banco (`alertas_14_*.test.sql`), rodada do arquivo pelo envelope de md5, placar por `query_logs`.
- Mutantes dos ramos novos e do motivo.
- Harness das edges (Node, com `fetch` falso para o OpenRouter e o supabase-js), salvo com a saída.
- Ensaio da sonda contra o OpenRouter real (uma chamada) e o rollback ensaiado numa transação desfeita.

## Decisões da Karime — aprovadas em 21/12/2026 ("Sim, as seis": todas como recomendado)

| # | Decisão | Aprovado |
|---|---|---|
| **K13.1** | Os limites do aviso de saldo | Por **dias de consumo**, com piso em dólar: 🟡 quando o saldo cobre menos de 7 dias do gasto médio, 🔴 menos de 2 dias ou menos de US$ 5. Os números finais saem da medição da 13.1 |
| **K13.2** | Falha de configuração (sem crédito, chave, modelo) continua levando a matrícula a erro? | **Não:** o passo espera e volta sozinho quando o crédito voltar; o alerta 🔴 avisa |
| **K13.3** | Escopo: só o caminho de envio ou todas as edges | **Todas**, em dois lotes: primeiro `gen-li-copy` e `gen-email-copy` (onde houve perda), depois as outras |
| **K13.4** | A sonda precisa de chave de gestão? | Decidir depois da 13.1: se `/credits` responder com a chave atual, nada a fazer; se der 403, criar uma chave de gestão (gesto seu, na conta do OpenRouter) ou ficar só com o aviso na falha |
| **K13.5** | Avisar também falhas passageiras em excesso (429/5xx)? | **Não agora:** elas se resolvem sozinhas; entram no resumo diário com a contagem |
| **K13.6** | As 12 pessoas paradas em erro desde 21/10 e 23/11 | Reprocessar só as 4 das campanhas **ativas** (Networking — Tiago e Rodrigo); as 8 das Partner Network pausadas ficam até a campanha voltar |

Fora desta tarefa: recarga automática na conta do OpenRouter (configuração da conta, gesto da Karime) e trocar de
provedor.

## Arquivos relevantes

- `fase2/edge-functions/gen-li-copy/index.ts`, `fase2/edge-functions/gen-email-copy/index.ts`,
  `fase2/edge-functions/ob-profile-insights/index.ts`
- Etapa B2: `fase2/edge-functions/openrouter-falhas-b2.harness.mjs` (+ `.saida.txt`), `openrouter-falhas-b2.mutantes.py`
  (+ `.saida.txt`), `openrouter-falhas-b2.suites-antigas.saida.txt`; rollbacks `ob-profile-insights.v23.rollback.ts`,
  `ob-eng-scan-posts.v19.rollback.ts`, `ob-li-engage/index.v21.rollback.ts`, `ob-cx-ai.v18.rollback.ts`
- `engajamento/edge-functions/ob-li-engage/index.ts`, `engajamento/edge-functions/ob-eng-scan-posts/index.ts`
- `conexoes/edge-functions/ob-cx-ai/index.ts` (o classificador de referência)
- `motor/` (espelho do detector e do motivo), `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `CREDENCIAIS.md` (raiz do repo)

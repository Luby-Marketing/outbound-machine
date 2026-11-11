# Tarefa 9.0: Endereço da exceção `entrega_recente` só no 2º bounce (decisão K4 da Karime, 09/11)

**Status:** no ar — observação pendente. Regra publicada em 09/11/2026 20:20:36 UTC (`alertas_09_endereco_2o_bounce`);
**10 endereços tirados da supressão às 20:24:17 UTC** (`alertas_09b_tirar_supressao_1_bounce`); rodadas do cron 127 às 20:30, 20:40 e 20:50 e do cron 38 às 20:30 e 20:45 sem erro, sem transição e sem nada postado.
A observação acompanha a da 7.0 (09/11 a 20/11).

## Visão geral

A higiene de 10 min (4.0) suprime o domínio inteiro no bounce `invalido_dominio`, exceto nos casos do RF-13. Numa das
exceções, `entrega_recente` (o domínio recebeu e-mail nos 30 dias antes do bounce ou depois dele), ela suprimia o
**endereço** já no 1º bounce. O review da 4.0 (M2) mostrou que, nesses domínios, a falha costuma ser do domínio
(intermitência ou região de envio), não da caixa: em `mt.gov`, 1 dos 4 endereços que voltaram recebeu e-mail depois do
próprio bounce; em `flushingbank.com`, 1 de 1. Suprimir no 1º bounce perde para sempre, em todas as campanhas, endereço
que funciona.

Decisão da Karime (K4, 09/11/2026, opção b): **o endereço só é suprimido no 2º bounce `invalido_dominio` dele**, e os que
estão suprimidos hoje só por essa exceção, com um bounce, saem da supressão.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato do motor, item 13).
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- Na exceção `entrega_recente`, suprimir o endereço só no 2º envio com bounce `invalido_dominio` dele, numa janela
  definida e justificada pela medida; as outras exceções e a supressão do domínio inteiro não mudam.
- A mesma regra na rotina e na carga; o 1º bounce encontrado pela rodada seguinte, com o cursor andando.
- Tirar da supressão as linhas que a regra nova não teria gravado, com cópia antes e conferência por id, contagem e md5.
- Nenhum endereço nem nome de lead em arquivo, retorno ou log (LGPD).
- Não mexer em crons, status de campanha, matrículas ou remetentes; não postar no Discord nem chamar a edge.
- Rematrícula é decisão da Karime: só levantar e relatar.
</requirements>

## Subtarefas

- [x] 9.1 Levantamento: as supressões da exceção, bounces por endereço, domínios, o que cada uma bloqueou.
- [x] 9.2 Janela pela medida; funções puras; patches âncora-aborta da rotina e das duas cargas.
- [x] 9.3 Suíte `alertas_09_*`, mutantes, suíte 04 atualizada; reprodução desde o início da higiene.
- [x] 9.4 Publicar a regra; tirar as 10 linhas; conferir as rodadas seguintes dos crons 127 e 38.
- [x] 9.5 Rollback repetível testado; docs.

## O que os dados mostraram (9.1)

**12 linhas** em `ob_suppression` vieram da exceção `entrega_recente` (`origem='dominio_morto_endereco'`,
`detalhe->>'excecao'='entrega_recente'`): **9 da carga** de 06/11 16:22:57 (a 4.0 falava em 9; o "6 de entrega recente"
do ensaio das 16:20 contava domínios) e **3 da rotina** (06/11 16:30, 07/11 02:10 e 09:20). Todas com bounce `Transient`.

| Domínio | Linhas | Envios com bounce `invalido_dominio` | Entregas ao próprio endereço | Regra nova |
|---|---|---|---|---|
| mt.gov | 6 (4 carga, 2 rotina) | 1 cada | 6–8 cada, até 22/10–04/11 (uma recebeu em 04/11, depois do bounce de 29/10) | **sai** |
| bitsofstock.com | 1 (rotina) | 1 | 10, a última em 04/11 | **sai** |
| cerebrae.com | 1 (carga) | 1 (03/09) | 7, até 23/10 (depois do bounce) | **sai** |
| conceptcompany.com | 1 (carga) | 1 | 8, até 26/10 | **sai** |
| tcrest.com | 1 (carga) | 1 (28/08), mais 5 de outra categoria (`ContentRejected`/`General`, `Transient`) | 4, até 09/10 | **sai** |
| acante.ai | 1 (carga) | **2** (31/10 e 03/11, 3 dias) | 7, até 20/10 | **fica** |
| flushingbank.com | 1 (carga) | **2** (20/10 e 22/10, 2 dias) | **1, em 23/10 — depois dos dois bounces** | **fica** |

**O que bloquearam.** O motor não para matrícula por supressão: no envio, o `ob_tick` pula o passo de e-mail
(`step_skipped`, `no_email_or_suppressed`) e a cadência segue. Desde que cada supressão nasceu:

- **6 e-mails não enviados**, todos na campanha *AI Legacy Modernization - Sem Porte - US - Out/26* (`bf7ff8f9`,
  ativa): mt.gov 4 (`37da0b3d`, `4c653bb9`, `b2460c5c`, `cd1885a3`), bitsofstock.com 1, cerebrae.com 1. Todos das 10
  que saem; as 2 que ficam não bloquearam nada.
- **5 dessas matrículas fecharam** (`completed`) porque o passo pulado era o último e-mail: as de `37da0b3d`, `4c653bb9`,
  `b2460c5c`, `9388416d` (bitsofstock) e `730c9038` (cerebrae). **1 segue viva:** a de `cd1885a3` (mt.gov), `waiting`,
  matrícula `6b328383…`, com o passo 4 (o 3º e-mail, `en-US`) para **10/11 12:00 UTC**.
- Os leads não têm `hard_bounced`, `do_not_contact` nem `unsubscribed`. Os outros leads das 10 têm só matrículas
  `completed` (inclusive na *Teste Wagner Signals* e na *Webinar Legacy to AI-Ready*).

**O que acontece agora com cada uma (nenhuma ação tomada).**

- **Próximo tick:** só a matrícula `6b328383…` (mt.gov) volta a enviar: em 10/11 a partir das 12:00 UTC o 3º e-mail
  sai em vez de ser pulado. Se ele voltar com bounce `invalido_dominio`, é o 2º envio do endereço em 30 dias (o 1º foi
  em 07/11 02:01) e a rotina suprime o endereço na rodada seguinte.
- **As 5 matrículas `completed`:** nada acontece; o e-mail pulado não é refeito. Voltar a falar com essas pessoas é
  rematrícula — decisão da Karime.
- **Próxima carga:** o `ob_load_campaign` não lê `ob_suppression` (só `do_not_contact`, `hard_bounced`,
  `unsubscribed` do lead), então a supressão nunca barrou carga. A diferença é no envio: um desses leads carregado numa
  campanha nova agora recebe o e-mail.

**A janela (medida).** No `email_events` (que guarda tudo desde 21/05/2026), 271 endereços tiveram bounce
`invalido_dominio`; 107 tiveram um 2º envio com o mesmo bounce. O intervalo entre o 1º e o 2º: ≤ 7 dias em 78, ≤ 14 em 94,
≤ 30 em **106** e 68 dias no último. Nos domínios com entrega recente (34 endereços), os 22 com 2º bounce o tiveram em
**≤ 7 dias** — 7, 14, 30, 60, 90 ou 365 dias suprimiriam os mesmos 22. Nenhum endereço recebeu entrega **entre** o 1º e
o 2º bounce. **Escolhido: 30 dias** — a janela da própria exceção (entrega nos 30 dias antes do bounce), cobre 99% dos
pares e não junta duas intermitências isoladas meses depois numa supressão permanente. Um lugar só:
`ob_email_endereco_limites()`.

**Duplicata.** Nenhum envio tem dois eventos de bounce hoje (699 eventos = 699 envios), mas a regra conta **envios
distintos** (`provider_message_id`; sem ele, o id do evento), para um evento repetido do alimentador não contar como 2º.

## O que foi feito (9.2)

**Migração `alertas_09_endereco_2o_bounce`** (`20261109202036`, aplicada às 20:20:36 UTC). `statements[1]` md5
**`13f3e947a45009a3cf7c228a5826fe1a`** (21.719 bytes) = `motor/alertas_09_endereco_2o_bounce.sql` (LF). Guarda no início
(aborta se a rotina, as duas cargas, a regra do domínio, a leitura de eventos, a fonte `email`, o motivo, o detector ou o
`ob_tick` não estiverem no md5 de partida, ou se as funções novas já existirem); patches âncora-aborta com prova reversa;
conferência no fim (md5 de 5 corpos novos e de 11 intocados, grants).

| Função | Antes | Depois | O quê |
|---|---|---|---|
| `ob_email_endereco_limites()` | — | **`3e66b5324b3ac08b286cea00316edd08`** | nova, `immutable`, `search_path=''`: o único lugar dos limites (2 envios, 30 dias) |
| `ob_email_endereco_decisao(text, integer)` | — | **`d4efedc13fd96fe755ee7dfb30adb2ec`** | nova, `immutable`, pura: `aguardar_2o_bounce` (exceção `entrega_recente` com menos de 2) ou `suprimir_endereco` (o resto) |
| `ob_email_higiene_tick(boolean, timestamptz, timestamptz)` | `b556affc…` | **`8a16d92034aca0baaa772a962f2591c2`** | 6 trocas: lê os bounces `invalido_dominio` dos endereços da rodada desde 30 dias antes do mais antigo dela (o 1º bounce de uma rodada anterior entra, com o cursor já adiante); conta os envios distintos em `[ts − 30 dias, ts]` até o evento; aguarda ou suprime; `bounces_endereco` no detalhe e na lista; `enderecos_aguardando_2o_bounce` no retorno |
| `ob_email_higiene_carga(timestamptz, boolean)` | `a8bffb70…` | **`14722782d1a2901f782906ce88cdd868`** | 6 trocas (as mesmas nas duas): CTE `endb` com a mesma conta dentro da janela da carga; grava só o endereço que a regra suprime; `enderecos_aguardando_2o_bounce` no resumo; o mapa por endereço sai do retorno (LGPD) |
| `ob_email_higiene_carga(timestamptz, boolean, text[])` | `e0106b0a…` | **`94458aa89f0c9cf6633d1499246a29cc`** | idem |
| `ob_email_excecao_dominio` (4 e 3 args) · `ob_email_higiene_eventos_v2` · `_vigia` · `ob_email_ultima_entrega` · `ob_desfazer_supressao_dominio` · `ob_email_health_alerts` · `ob_email_events_parado` · `ob_alert_motivo` · `ob_engine_alerts` · `ob_tick` | `4d8c726e` · `16416f15` · `8da6fbf1` · `c0c5cbec` · `dcafc4bc` · `3a75f470` · `561c2823` · `252f5a92` · `2fd40e72` · `85efb7fe` · `066a986c` | iguais | conferidos pela migração e pela suíte |

As duas funções novas só têm `EXECUTE` para `service_role` (e o dono). A assinatura de `ob_email_excecao_dominio` não
mudou: ela segue dizendo **por que o domínio** não é suprimido; a decisão sobre o **endereço** é a função nova.

**O 1º bounce fica registrado no `email_events`**, que a rotina já relia (90 dias, para a regra da região, A1). Não há
cópia nova do endereço: o 1º bounce sai na `lista` do **retorno** da rodada como `aguardar_2o_bounce`, com o `event_id`,
o domínio e a contagem. ⚠️ Esse retorno não fica em lugar nenhum (review ME2): o pg_cron guarda `"1 row"`, e
`ultimo_resultado` guarda só o contador **da última rodada**, sobrescrito a cada 10 min. Quem está aguardando agora só se
sabe recalculando pelo `email_events` (consulta em *Pendências → Observação*). Custo medido ao vivo: rotina em ensaio
sobre 3,2 dias (23 eventos) em **0,35–0,39 s** a quente (review: 0,38 s a quente, 2,17 s a frio).

**Migração `alertas_09b_tirar_supressao_1_bounce`** (`20261109202417`, aplicada às 20:24:17 UTC). `statements[1]` md5
**`d453af88a0ecd9141e754afa4f6a7bb9`** (8.525 bytes) = `motor/alertas_09b_tirar_supressao_1_bounce.sql`.

- **Caminho:** o que existia, `ob_desfazer_supressao_dominio`, só desfaz domínio; `ob_suppression` não tem coluna de lote
  nem de status (o `ob_is_suppressed` lê a existência da linha). Então: tabela nova de lote
  **`ob_email_supressao_desfeita`** (`lote`, `supressao_id`, `desfeito_em`, `motivo`, `linha jsonb`; RLS ligada; nenhum
  privilégio para `public`/`anon`/`authenticated`; `service_role` só `select, insert`), as 10 linhas inteiras copiadas
  para ela (`to_jsonb`) e só então o `DELETE` em `ob_suppression`. **O `apply_migration` aceitou o `DELETE`** (era a dúvida).
- **Conferência antes de tirar:** a regra recalculada sobre todo o histórico dá exatamente os 10 ids que saem e os 2 que
  ficam; md5 do conteúdo das 10 linhas = **`bc73aed82eccac42b92c145a320d2120`** (medido antes); a cópia e o `DELETE`
  contam 10 cada; depois, restam 2 linhas `entrega_recente` e a cópia bate com o md5.
- **Conferência depois (20:24:32):** 2 linhas `entrega_recente` (`18030982…` flushingbank.com, `5b92d646…` acante.ai),
  10 linhas no lote `k4_2026-11-09` com md5 `bc73aed8…`, `relacl` `{postgres=arwdDxtm/postgres,service_role=ar/postgres}`.

## Reprodução (desde o início da higiene)

`motor/alertas_09_endereco_2o_bounce.reproducao.sql` (md5 `804e601f79c9ea503ad5accaec93b656`), rodada às 20:04:36 UTC
**antes de publicar**, com a migração na mesma transação (`query_logs`: `[ARQUIVO 9.0 pre mig md5=13f3e947… rep
md5=804e601f…] REPRO 9.0 …`). As 12 supressões são escondidas na transação (o valor trocado, desfeito no `raise`) para a
rotina decidir de novo; a rotina de hoje e a nova rodam em ensaio de 06/11 16:21:57.978333 (o cursor da carga) a 09/11
20:02; a carga é refeita pelos endereços que gravou, na janela dela (08/08 14:08 → 06/11 16:21:57).

| | Regra de hoje | Regra nova |
|---|---|---|
| Rotina (23 eventos, 3 dias) | 3 endereços suprimidos (`entrega_recente`: bitsofstock.com, mt.gov ×2) | **0** — os 3 aguardam o 2º bounce (1 envio cada) |
| Rotina, o resto (20 eventos) | 15 de outra categoria, 3 domínios já suprimidos, 2 endereços já suprimidos (`revisado_manual`) | **igual, evento a evento** |
| Carga de 06/11 (9 endereços `entrega_recente`) | 9 suprimidos | **2** (acante.ai e flushingbank.com, 2 envios em 3 e 2 dias); 7 aguardariam |
| **Total** | **12** | **2** (as que ficaram); **10 a menos** |

Nenhum domínio muda (a regra do domínio é a mesma); nenhuma outra exceção muda; nenhuma supressão a mais. Nenhum `@` no
retorno.

## Suíte e mutantes (9.3)

**Suíte** `motor/alertas_09_endereco_2o_bounce.test.sql` (23 asserções; md5 **`3da2088d92f6c1e8723d4d7c83e5c5b5`**,
30.504 bytes, desde o review; até então `a05ec506…`, 29.333 B). Fixtures em `email_events` numa janela limpa de 2 s, mais bounces de histórico (antes do cursor) e uma
entrega que põe o domínio na exceção. Cobre: md5, atributos e grants; 11 peças intocadas; limites; a tabela da decisão
(nulo = 0; as outras exceções no 1º); **1 bounce não suprime** (a1); **2 bounces suprimem** (a2, com o 1º de 10 dias
antes); **bounce em outro endereço do mesmo domínio não conta** (a3); **borda da janela** — exatamente 30 dias conta
(a4), 30 dias e 1 ms não (a5); o mesmo envio repetido conta 1 (a6); dois envios na mesma rodada (a7: o 1º aguarda, o 2º
suprime); **o 1º bounce numa rodada e o 2º na seguinte, com o cursor já depois do 1º** (a8); bounce de outra categoria não
conta (a10); endereço já suprimido à mão; `gmail.com` e `so_regiao_sa` seguem no 1º; o domínio nunca inteiro; releitura
idempotente; as duas cargas (ensaio e real) gravam só os de 2 envios; LGPD (retornos, `ultimo_resultado`, detalhe).

| Rodada | Quando (`query_logs`) | Placar |
|---|---|---|
| antes de publicar (migração + suíte na mesma transação) | 20:08:15 | **23/23** (`[ARQUIVO 9.0 suite-pre mig md5=13f3e947… sui md5=a05ec506…] PLACAR alertas_09: … "passaram": 23 …`) |
| depois de publicar (do arquivo, `a05ec506…`, 29.333 B) | 21:04:58 | **23/23** (`[ARQUIVO 9.0 9.0-09-pos … md5=a05ec506…] PLACAR alertas_09: … "passaram": 23 …`) |
| depois do review, 1ª tentativa (C01 `= 7` sobre o resumo; `22a8ffcb…`, 29.969 B) | 21:41:01 | 22/23 — só a C01 (`15`): o resumo da carga é **global**, conta os 8 reais da janela (mt.gov 6, bitsofstock.com, conceptcompany.com) |
| depois do review (C01 = diferença para a base tirada antes das fixtures = 7; L01 com as duas cargas reais; do arquivo, `3da2088d…`, 30.504 B) | 21:52:30 | **23/23** (`[ARQUIVO 9.0 suite-pos-review … md5=3da2088d… bytes=30504] PLACAR alertas_09: … "passaram": 23 …`, 16,6 s) |

A 1ª rodada (20:04:36) caiu fora de asserção: `text || "char"` na P02 (`provolatile` é `"char"`); corrigido com `::text`.

**Mutantes** (`motor/alertas_09_endereco_2o_bounce.mutantes.py`, md5 `85bc2a5799caa4e49ff71f57f6413a84`; a P01, md5,
cai com qualquer mutante de corpo — "pego" é cair outra). A chamada do MCP cai por tempo em ~60 s e cada mutante leva
~3,6 s. **Errata (review MI3):** a 1ª rodada **não parou no M12** — só a resposta do MCP caiu; no servidor ela terminou, e
o `query_logs` tem o `MUTANTES alertas_09 …` final às **20:15:23** com M0–G3 (os mesmos resultados da tabela); a 2ª
rodada (M0 e M13–G3) terminou às 20:18:51 e bate com a 1ª. O runner rodava só contra o estado **de antes** (a guarda da
migração exige `b556affc…`): desde o review ele embute `motor/alertas_09_rollback.sql` e o roda na mesma subtransação
antes de cada migração mutante, para rodar contra o publicado (ver *Correções do review* na `9_task_review.md`).
**Rodada contra o publicado, depois do review (22:22:36–22:22:44 UTC, `query_logs` `MUTANTES alertas_09 · mig md5=13f3e947… ·
suite md5=3da2088d… · rollback md5=d84d4a39…`), parcial — M0, M2 e G1:** M0 nenhuma; **M2 agora cai também na C01** (a C01
exata do MI1; antes só C03/C04 em diante pegavam), além de C03, C04, D01, D02, I01, T02–T06, U01, U02 e P01; G1 aborta na
guarda. Os outros 17 não foram rodados de novo (as trocas e a migração são as mesmas da 1ª rodada; a suíte só ganhou a
base da C01 e o `@` das cargas reais na L01).

| Mutante | Caíram (além da P01) |
|---|---|
| M0 sem mutação (nas duas rodadas) | nenhuma |
| M1 mínimo 1 (o 1º já suprime) | U01, U02, C01, C03, C04, D01, D02, I01, T02–T06 |
| M2 mínimo 3 | U01, U02, C03, C04, D01, D02, I01, T02–T06 |
| M3 rotina: borda da janela exclusiva | D01, D02, I01, T02, T03, T04, T06 |
| M4 janela de 31 dias | U01, C03, C04, D01, D02, I01, T02, T03, T04, T06 |
| M5 rotina: o mesmo envio repetido conta 2 | D01, D02, I01, T02, T03, T04, T06 |
| M6 rotina: conta os bounces do domínio | D01, D02, I01, T02–T06 |
| M7 rotina: conta os bounces posteriores ao evento | D01, D02, T02, T04, T06 |
| M8 o 2º bounce para todas as exceções | U02, C03, C04, I01, T05, T06 |
| M9 rotina ignora a decisão (regra antiga) | D01, D02, I01, T02–T06 |
| M10 rotina conta bounce de outra categoria | D01, D02, I01, T02, T03, T04, T06 |
| M11 rotina não relê antes da rodada (o 1º bounce de rodada anterior se perde) | D01, D02, I01, T02–T06 |
| M12 carga grava todos os endereços (regra antiga) | C03, C04 |
| M13 carga: o mapa por endereço sai no retorno (LGPD) | C02 |
| M14 carga: o mesmo envio repetido conta 2 | C03, C04 |
| M15 rotina não conta os que aguardam | D01, I01, T04 |
| M16 carga: borda da janela exclusiva | C03, C04 |
| G1 (guarda) estado de partida da rotina diferente | a migração aborta na guarda: "mudou (esperado …efd)" |
| G2 (guarda) âncora da rotina deformada | o patch aborta: "âncora 1 não aparece exatamente 1 vez" |
| G3 (guarda) M1 com a conferência ligada | a migração aborta na conferência: limites com md5 `341d0080…` |

**16/16 de comportamento mortos por asserção, 3/3 recusados pela migração.**

**Suítes vizinhas.** Só a 04 prende os corpos que mudaram (P01: rotina e as duas cargas). Atualizados os md5 e as
asserções que esperavam o endereço `entrega_recente` suprimido no 1º bounce (C07, D01, D03, T01, T02, T04, I02; comentário
"9.0"); 59 asserções, como antes. As 02, 03, 06 e 08b não prendem nenhuma função desta tarefa (conferido por busca) e não
foram rodadas de novo.

| Suíte | md5 do arquivo (LF) | Placar | Hora (`query_logs`) |
|---|---|---|---|
| 04 `alertas_04_higiene_email.test.sql` | `a1375645be4acdf66b77e1697895b544` (61.749 B) | **59/59** | 21:25:26 (uma tentativa anterior, às 20:52:21, chegou truncada: `42601` de parse, nada executou) |
| 04, com o cabeçalho do review (MI5: "rodar junto com a 09") | `f420ad6535dfa248027f663c592be079` (62.260 B) | **59/59** | 22:05:55 (`[ARQUIVO 9.0 suite-pos-review … md5=f420ad65… bytes=62260] PLACAR … "passaram": 59 …`, 21,8 s) |

## Rollback

`motor/alertas_09_rollback.sql` (md5 **`d84d4a399d68eeabb33ad8214d1d5b9f`**, 16.320 bytes, desde o review; antes
`b90b98ce…`, 13.908 B): (1) recoloca as 10 linhas do
lote `k4_2026-11-09` a partir de `ob_email_supressao_desfeita` (`jsonb_populate_record`, mesmo id e data, `on conflict do
nothing`); (2) troca inversa nos 3 corpos, só se estiverem no md5 da 9.0 (no antigo, pula; num terceiro, aborta), com
prova pelo md5 antigo; (3) as 2 funções novas renomeadas com `_rb09_<relógio>` e fechadas, depois de nenhum corpo as
chamar; **(4) (review ME1) o cursor da higiene volta para 09/11 20:19:00 UTC, id zero** — o fim da leitura da última
rodada com o corpo antigo (cron 127 de 20:20:00.16, `v_ate` = início − 1 min); voltar só a 20:20:36 deixaria de fora o
que foi gravado entre 20:19:00 e 20:20:36 e que a 1ª rodada nova (20:30) julgou. Sem esse passo, o endereço que a 9.0
deixou como `aguardar_2o_bounce` (e que a regra antiga suprimiria) ficaria atrás do cursor, sem supressão, para sempre.
A releitura é idempotente (I01 da 09, I02 da 04). Só volta se o cursor estiver adiante do ponto (par `created_at, id`).
A tabela do lote fica. **LGPD:** a linha de um titular que pediu exclusão sai do lote **antes** de qualquer rollback (o
passo 1 recoloca tudo o que estiver lá); canal e ordem no runbook.

**Teste depois do review (ME1), 21:34:57–21:35:01 UTC** (`query_logs`: `[ARQUIVO 9.0 rollback-teste
alertas_09_rollback.teste.sql md5=f95fe28a… · alertas_09_rollback.sql md5=d84d4a39…] ROLLBACK 9.0 …`), numa transação
desfeita: uma fixture (1º bounce `entrega_recente` de um endereço fictício, 5 min antes) e uma rodada **real** da rotina
da 9.0 → `aguardar_2o_bounce:entrega_recente:1`, sem supressão, cursor depois dela; então o rollback **duas vezes**: nas
duas, rotina `b556affc`, cargas `a8bffb70`/`e0106b0a`, 0 funções novas no nome, 2 renomeadas `_rb09_` sem `EXECUTE`,
**10/10 do lote de volta**, 12 linhas `entrega_recente`, **cursor no ponto**, e a rodada real seguinte com o corpo antigo
lê `de=2026-11-09T20:19:00` — na 1ª a fixture sai **`suprimir_endereco`** (suprimida), na 2ª
**`endereco_ja_suprimido`** (idempotente); ensaio de 3 dias `ok` sem a chave nova; e uma 3ª execução com o cursor já
antes do ponto (20:10:00) **não o mexe**. A 1ª tentativa (21:32:41) caiu fora de asserção: o cabeçalho do teste citava o
marcador do envelope, e o `replace` o trocou também no comentário (`42601`); corrigido no texto do cabeçalho.

**Teste anterior (antes do review) às 20:31 numa transação desfeita, duas vezes seguidas** (envelope com o arquivo, md5 `b90b98ce…`; teste `motor/alertas_09_rollback.teste.sql`, md5 `129536f8da97be4990e5a6664c2af55f`): nas duas rodadas, rotina `b556affc`, cargas `a8bffb70`/`e0106b0a`, 0 funções novas no nome de produção, 2 renomeadas `_rb09_` sem `EXECUTE` para `service_role`, **10/10 linhas do lote de volta** (`to_jsonb` igual ao guardado), 12 linhas `entrega_recente`, rotina em ensaio com o corpo antigo `ok` e sem a chave `enderecos_aguardando_2o_bounce`. Desfeito; o vivo seguiu na 9.0.

## Publicação e as rodadas seguintes (9.4)

- `apply_migration` da regra às **20:20:36 UTC** e da saída às **20:24:17 UTC** (fora de :00/:15/:30/:45 ±2 e de
  12:00–12:10). A rodada do cron 127 de **20:20:00** ainda rodou com o corpo antigo (terminou às 20:20:00.23, 0 eventos).
- **Cron 127 às 20:30, 20:40 e 20:50:** `succeeded`, já com o corpo novo (`ultimo_resultado` traz `enderecos_aguardando_2o_bounce: 0`); 20:30 e 20:40 sem evento, 20:50 com 1 bounce de outra categoria (`outros_bounces: 1`), cursor movido. **Cron 38 às 20:30 e 20:45:** `succeeded`, edge **200**, `fontes.engine.ok` e `fontes.email.ok`, **0 transições**; nenhuma linha em `ob_alert_log` desde 20:00; `ob_alert_fonte_rodada`: `engine` 1 aberto (o de antes), `email` 0. Depois da 09b: 2 linhas `entrega_recente` em `ob_suppression`, 10 no lote.

## Desvios

1. **A regra relê o `email_events` em vez de gravar o 1º bounce numa tabela própria.** Gravar exigiria guardar o
   endereço num lugar novo (LGPD) e mais um ponto a limpar num pedido de exclusão; o `email_events` já guarda tudo desde
   21/05 e a rotina já o relia (90 dias, A1). Se um dia o `email_events` passar a ser expurgado, a janela de 30 dias tem
   de caber no que sobra.
2. **A carga conta só dentro da janela dela** (como a regra da região): um 1º bounce anterior a `p_desde` não entra. A
   rotina não tem esse limite (lê 30 dias antes do bounce mais antigo da rodada).
3. **`ob_email_supressao_desfeita` guarda o endereço** — é o que deixa o rollback recolocar a supressão. RLS, só
   `service_role` lê; registrado no runbook para a exclusão por pedido do titular.
4. **Lista da rodada:** as entradas `suprimir_endereco` ganharam `bounces_endereco` (também nas outras exceções, com o
   valor que tiverem); a 04 não lia esse campo.

## Pendências e decisões abertas (Karime)

- **Rematrícula (não feita).** 6 e-mails foram pulados por essas supressões, todos na *AI Legacy Modernization - Sem
  Porte - US - Out/26*; 5 matrículas fecharam por isso (mt.gov 3, bitsofstock.com 1, cerebrae.com 1). Voltar a falar
  com elas é decisão sua — **K9.2 decidida (Karime, 11/11): não rematricular**; voltam a receber se entrarem numa
  campanha nova. A 6ª (mt.gov, `6b328383…`) segue viva e manda o 3º e-mail em 10/11 a partir das 12:00 UTC.
  **K9.1 decidida (Karime, 10/11): "Pode sair".** O tick das 12:02 UTC pôs o e-mail (passo 4) na fila de envio; às
  12:47 ele ainda esperava a vez da caixa, junto com outros 24 do mesmo tick. Conferir na observação se voltou bounce
  `invalido_dominio` e se a rotina suprimiu o endereço (é o 2º envio dele em 30 dias).
- **`flushingbank.com` ficou suprimido com 2 bounces em 2 dias, mas recebeu e-mail no dia seguinte ao 2º** (23/10).
  Com a regra (b), esse endereço que funciona fica bloqueado para sempre. Uma variante — "uma entrega ao próprio
  endereço depois do bounce zera a contagem" — o soltaria; não há outro caso assim nos dados (0 endereços com entrega
  entre o 1º e o 2º bounce). **K9.3 decidida (Karime, 11/11): manter suprimido** (opção a; nenhuma matrícula viva).
- **`tcrest.com`** saiu da supressão, mas o endereço tem 5 bounces de outra categoria (`ContentRejected`/`General`,
  `Transient`) que a higiene não trata; com a supressão fora, ele volta a receber se for carregado de novo.
  **K9.4 decidida (Karime, 11/11): nada agora**; se ele aparecer numa lista nova, supressão manual (`reason='manual'`).
- **Rodadas do arquivo:** feitas — 09 23/23 às 21:04:58 e 04 59/59 às 21:25:26 (do arquivo, depois de publicar); e de
  novo depois das correções do review (tabela *Suíte e mutantes*).
- **Prazo do lote `k4_2026-11-09` (K9.5 decidida, Karime, 11/11): apagar o lote em 20/11, ao fim da observação, se a
  K4 ficar** — pelo SQL Editor, gesto dela (o comando vai pronto). Até lá, num pedido de exclusão, a linha do titular sai
  do lote antes de qualquer rollback (runbook, *Tirados em lote*).
- **Observação real** até 20/11, junto com a da 7.0. ⚠️ As duas primeiras consultas abaixo **não medem** a pergunta da
  observação (quem aguarda recebe depois ou vira 2º bounce?): a 1ª mostra só a última rodada; a 2ª, só as supressões
  novas. A 3ª (review ME2) recalcula pelo `email_events`, por domínio e sem endereço; testada às 21:32 UTC: mt.gov 6
  aguardando (1 recebeu depois), bitsofstock.com 1, conceptcompany.com 1; 0 viraram 2º bounce (cerebrae.com e tcrest.com
  têm o bounce fora dos 30 dias). Consultas:

  ```sql
  -- o que a rotina decidiu na última rodada (sem endereço)
  select ultima_rodada_em, ultimo_resultado -> 'enderecos_aguardando_2o_bounce' as aguardando,
         ultimo_resultado -> 'enderecos' as enderecos, ultimo_resultado -> 'excecoes' as excecoes
    from ob_email_higiene_cursor where nome = 'principal';
  -- supressões por endereço gravadas no 2º bounce desde 09/11
  select created_at, detalhe ->> 'dominio' as dominio, detalhe ->> 'bounces_endereco' as bounces
    from ob_suppression where origem = 'dominio_morto_endereco' and detalhe ->> 'excecao' = 'entrega_recente'
     and created_at > '2026-11-09 20:20' order by created_at;
  -- quem aguarda o 2º bounce, quem recebeu depois e quem virou 2º bounce desde a 9.0 (por domínio, sem endereço)
  with ev as materialized (
    select e.endereco, e.dominio, e.ts, coalesce(e.provider_message_id, e.event_id::text) as envio
      from public.ob_email_higiene_eventos_v2(now() - interval '60 days', null, now() - interval '1 minute', 1000000) e
     where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.endereco is not null),
  b as materialized (
    select u.endereco, u.dominio, u.ult,
           (select count(distinct v.envio) from ev v where v.endereco = u.endereco and v.ts >= u.ult - interval '30 days') as n30
      from (select endereco, dominio, max(ts) as ult from ev group by 1, 2) u),
  ent as materialized (
    select lower(btrim(x.email_to)) as endereco, max(x.created_at) as ult_entrega
      from email_events x where x.event_type = 'email.delivered' and x.created_at > now() - interval '60 days' group by 1),
  c as (
    select b.*, ent.ult_entrega,
           public.ob_is_suppressed(b.endereco, 'email') as sup_end, public.ob_is_suppressed(b.dominio, 'domain') as sup_dom
      from b left join ent on ent.endereco = b.endereco)
  select dominio,
         count(*) filter (where n30 = 1 and ult > now() - interval '30 days' and not sup_end and not sup_dom) as aguardando,
         count(*) filter (where n30 = 1 and ult > now() - interval '30 days' and not sup_end and not sup_dom
                            and ult_entrega > ult) as aguardando_receberam_depois,
         count(*) filter (where n30 >= 2 and ult > '2026-11-09 20:20:36+00') as viraram_2o_bounce,
         count(*) filter (where n30 >= 2 and ult > '2026-11-09 20:20:36+00' and sup_end) as viraram_e_suprimidos,
         max(ult) filter (where n30 = 1 and not sup_end and not sup_dom) as ultimo_bounce
    from c
   group by 1
  having count(*) filter (where n30 = 1 and ult > now() - interval '30 days' and not sup_end and not sup_dom) > 0
      or count(*) filter (where n30 >= 2 and ult > '2026-11-09 20:20:36+00') > 0
   order by 2 desc, 1;
  ```
- **Limites conhecidos (review MI4, MI6):**
  - bounces isolados a mais de 30 dias nunca suprimem: endereço morto num domínio que segue recebendo, tocado por
    campanhas de um e-mail só com mais de 30 dias entre elas, dá um bounce por campanha para sempre — cerebrae.com
    (bounce em 03/09) e tcrest.com (28/08) já estão assim. Raro pelos dados (1 dos 107 pares passou de 30 dias, com 68);
  - a janela mede `email_events.created_at`, a hora de **gravação**: um backfill do alimentador (como o de 08/10) encurta
    o intervalo aparente — só pode levar a suprimir antes, nunca depois;
  - tcrest.com tem ainda 5 bounces `bloqueio` (`ContentRejected`, 10/08–11/09) que a higiene não lê (K9.4).
- **Errata (review MI7):** o comentário de `alertas_09b_tirar_supressao_1_bounce.sql` diz "4 domínios"; são **5** (mt.gov,
  bitsofstock.com, cerebrae.com, conceptcompany.com, tcrest.com). O arquivo **não** é corrigido: ele tem de continuar
  byte a byte igual ao `statements[1]` publicado (md5 `d453af88…`).

## Critérios de sucesso

- 1 bounce não suprime; 2 suprimem; outro endereço do domínio não conta; borda da janela: ✅ (suíte, T02/T03/D02).
- O 1º bounce encontrado depois de o cursor passar: ✅ (T04/T05; mutante M11 morto).
- Saíram exatamente as 10, por id, contagem e md5, com cópia antes: ✅ (09b e conferência).
- Detector do motor, `ob_tick`, fonte `email`, motivo, crons, campanhas, matrículas, remetentes e edge intocados: ✅ (md5
  na migração e na P03; nenhum `cron.alter_job`/`schedule`; nenhuma linha de `ob_enrollments` tocada).

## Testes da tarefa

- [x] Unitários: limites e decisão (U01, U02).
- [x] Integração: rotina (ensaio, duas rodadas reais, releitura) e as duas cargas; 23/23 antes de publicar; 16 mutantes
  + 3 de guarda.
- [x] Suíte 09 depois de publicar (23/23, 21:04:58) e suíte 04 editada (59/59, 21:25:26), do arquivo; de novo depois do
  review (tabela *Suíte e mutantes*).
- [ ] E2E: observação real até 20/11 — **pendente**.

## Arquivos relevantes

- novos: `motor/alertas_09_endereco_2o_bounce.sql`, `.test.sql`, `.mutantes.py`, `.reproducao.sql`,
  `motor/alertas_09b_tirar_supressao_1_bounce.sql`, `motor/alertas_09_rollback.sql`, `motor/alertas_09_rollback.teste.sql`
- suíte atualizada: `motor/alertas_04_higiene_email.test.sql`
- docs: `fase2/ALERTAS-MOTOR-RUNBOOK.md` (higiene), `INDEX.md`, `techspec.md`, `tasks.md`, `qa_report.md` (§7 item 5),
  `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`

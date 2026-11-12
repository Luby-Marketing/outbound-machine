# Tarefa 8.0: Aviso "email_events parado" (o alimentador externo da fonte `email`)

**Status:** no ar — observação pendente. 8.0 publicada em 09/11/2026 13:50:41 UTC (`alertas_08_email_events_parado`);
**8.0b (regra "evento sem par", decisão K8.1) publicada às 18:49:40 UTC** (`alertas_08b_evento_sem_par`; ver a seção 8.0b
no fim); rodadas das 19:00, 19:15 e 19:30 sem transição; a observação acompanha a da 7.0, de 09/11 a 20/11.

## Visão geral

A fonte `email` dos avisos lê a tabela `email_events`: os avisos de bounce (`resend_conta_bounce`, `bounce_invalido:*`,
`bounce_bloqueio:*`) e a higiene de 10 min (`ob_email_higiene_eventos_v2`: supressão de domínio morto e aviso de
reclamação de spam). Essa tabela **não** é gravada pelo motor: quem grava é um sistema externo da Karime (cliente
`axios`, `rpc/ingest_email_event_v1`). O nosso `resend-webhook` grava a `outbound_events` com os mesmos eventos do
Resend. Se o sistema externo para, tudo o que lê o `email_events` fica cego **sem aviso nenhum** — já aconteceu em
08/10, de 03:36 a 19:36 UTC.

Decisão da Karime (K3, 09/11/2026): o alimentador é dela e fica; abre um aviso quando a `outbound_events` recebe
eventos e a `email_events` fica 1 hora sem nenhum.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato do motor, item 13).
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- Chave `email_events_parado` na fonte `email` (`ob_email_health_alerts`), 🟡 `warn` com `notify`, título e texto em
  pt-BR para leiga: o que parou, desde quando, o que fica cego, o que fazer. Sem endereço, sem nome de lead (LGPD).
- Abre quando, em `[p_agora − 60 min, p_agora)`, a `outbound_events` (resend/e-mail) teve ≥ N eventos e a
  `email_events` nenhum, em qualquer dia e hora. N calibrado para não abrir de madrugada por volume baixo.
- Retém até a `email_events` voltar a receber.
- Fecha 🟢 em `ob_alert_motivo` com a hora do primeiro evento depois da abertura; ⚪ no resto.
- Limites num lugar só (função `immutable`).
- Reprodução de 60 dias (aberturas, duração, 08/10 tem de abrir, explicar qualquer outra, custo).
- Não mexer em `ob_engine_alerts`, `ob_tick`, crons de tick, campanhas, matrículas ou remetentes; a edge
  `ob-engine-alert` não muda.
</requirements>

## Subtarefas

- [x] 8.1 Conferir nos dados os dois canos (tipos de evento, atraso, volume por hora) e calibrar N.
- [x] 8.2 Funções novas (`ob_email_events_parado_limites`, `ob_email_events_parado`) e patches âncora-aborta da fonte
  `email` e do motivo.
- [x] 8.3 Suíte, mutantes, reprodução de 60 dias e rollback.
- [x] 8.4 Publicar e conferir a rodada seguinte do cron 38.
- [x] 8.5 Docs: runbook, INDEX, contrato do motor (item 13), `CLAUDE.md`, `tasks.md`, `qa_report.md` (K3 decidida).

## O que os dados mostraram (8.1)

**Os dois canos recebem a mesma coisa.** Em 60 dias (10/09 → 09/11), por tipo, `email_events` × `outbound_events`
(`provider='resend'`, `channel='email'`): `bounced` 1.231 × 1.231, `clicked` 465 × 465, `delivery_delayed` 3.385 × 3.385,
`opened` 28.387 × 28.387, `suppressed` 23 × 23; `sent` 48.873 × 45.856, `delivered` 48.026 × 45.010 e `received`
3.500 × 483 — a diferença é o warm-up até 28/09 (o `ingest_outbound_event` descarta o warm-up; o alimentador não). Nos
últimos 30 dias, `sent` 22.755 × 22.755 e `received` 222 × 221. O `email_events` nunca tem menos que o `outbound_events`.
Tipos no `email_events` desde maio: `email.sent`, `delivered`, `opened`, `received`, `delivery_delayed`, `clicked`,
`bounced`, `suppressed`, `complained` (9). O `outbound_events` também tem `unipile`/`linkedin` e `lemlist`, fora da conta.

**Atraso entre eles.** A 1ª medida (7 dias, 02–09/11, 14.399 eventos: p50 0,5 s, p99,9 4,9 s, máximo 9 s) **não vale
para os 60 dias** (review MI1). Refeita nos dois sentidos, 10/09 → 09/11, 126.119 pares pela mesma chave
(`email_events.dedupe_key = 'resend:' || provider_event_id`; nenhum evento do nosso cano sem par):

| Sentido | p50 | máximo | acima de 60 s | acima de 30 min |
|---|---|---|---|---|
| o `email_events` depois do nosso | 0,6 s | **20 h 06 min** (08/10) | 3.243 | 2.943 |
| o nosso depois do `email_events` | 0,07 s | **1 min 56 s** | 3 | 0 |

Os atrasos longos do `email_events` são todos de três falhas do alimentador: **08/10** (parado de 03:36 a 19:36),
**16/10** (sexta; vazio de 15:58:06 a 16:44:44, 176 eventos no nosso cano, 157 com mais de 1 min e até 3 h 01 min de
atraso) e **29/10** (até 45 min, com o resto fluindo). A regra publicada pega só a 1ª (ver o review, ME1 — decisão
K8.1 da Karime). Fora da janela, em **24/07**, quem atrasou foi sobretudo o **nosso** webhook: até 8 h 27 min no dia
(retentativas do Svix depois de o `resend-webhook` falhar), e o alimentador até 2 h 46 min.

**08/10:** último evento do alimentador às **03:36:30**, primeiro de volta às **19:36:40** (16 h). No buraco o nosso
webhook recebeu 2.860 eventos; depois o alimentador gravou ~2.800 com `event_ts` do buraco.

**Volume do nosso cano numa janela de 60 min** (pontos de 15 min, 09/09 → 09/11): dia útil 12–24 h UTC, mediana
111–275 e ≥ 10 em 92–100% dos pontos; dia útil 0–12 h, mediana 3–6 e ≥ 10 em 8–40%; fim de semana, mediana 0–3 e ≥ 10
em 0–10%.

**Calibração de N** (pontos com o `email_events` vazio e ≥ N eventos no nosso cano na mesma hora, de 03/06 a 09/11):

| N | dias que abririam | 08/10 abriria às |
|---|---|---|
| 1 | 24/07, 19/08, 08/10 | 04:45 |
| 2 | 24/07, 08/10 | 04:45 |
| 3 | 24/07, 08/10 | 07:00 |
| 4 · 5 · 6 | só 08/10 | 07:00 · 09:00 · 09:15 |
| **7–12** (publicado **10**) | só 08/10 | **11:15** |

24/07 (18:15 e 21:45–22:00) e 19/08 (08:15) **não eram parada**: as janelas tinham 1 a 3 eventos (6 no total). Em 24/07
o **nosso** webhook recebeu 4 deles de 12 min a 8 h 27 min depois do alimentador (102 min no `opened` das 18:01), e o
alimentador recebeu o 5º 14 min depois do nosso; em 19/08 o alimentador gravou 36 min depois (review MI1). Com poucos
eventos na hora, um atraso assim basta para abrir. Daí "não abrir de madrugada por volume baixo": com N = 10 a folga é de
~3× sobre o pior falso visto (3 eventos).

**Custo de N em atraso para avisar uma parada real** (simulação: 1.296 instantes de parada, de hora em hora, 09/09 →
01/11; o nosso cano segue como foi; primeiro ponto de 15 min em que a chave abriria):

| N | atraso médio | máximo | dia útil (médio / máx.) | fim de semana (médio / máx.) | sem aviso |
|---|---|---|---|---|---|
| 1 | 1,5 h | 16,3 h | 1,2 / 9,3 h | 2,3 / 16,3 h | 0 |
| 3 | 2,7 h | 23,3 h | 1,4 / 10,0 h | 5,7 / 23,3 h | 0 |
| 5 | 5,5 h | 46,3 h | 2,1 / 33,5 h | 13,5 / 46,3 h | 0 |
| **10** | **9,7 h** | **61,3 h** | **3,2 / 61,3 h** | **25,3 / 60,3 h** | **0** |
| 20 | 12,9 h | 63,8 h | 4,6 / 63,8 h | 32,8 / 61,3 h | 0 |
| 50 | 14,2 h | 69,3 h | 6,4 / 69,3 h | 32,9 / 61,3 h | 0 |

O atraso longo é o da parada na sexta à noite ou no fim de semana, avisada quando o envio volta na segunda — que é
quando a cegueira importa (os bounces dos envios novos). Em 08/10, N = 10 avisa às 11:15 UTC (8h15 de Brasília), antes do
expediente; N = 5 avisaria às 09:00.

## O que foi feito (8.2)

**Migração `alertas_08_email_events_parado`** (`20261109135041`, aplicada às 13:50:41 UTC). `statements[1]` md5
**`65902317f1e6a5495c672375a5afc6ef`** (17.950 caracteres, 18.116 bytes) = `motor/alertas_08_email_events_parado.sql`
(18.116 bytes, LF). Guarda no início: aborta se `ob_email_health_alerts`, `ob_alert_motivo`, `ob_engine_alerts`,
`ob_tick`, `ob_email_respostas_mudas` ou `ob_email_respostas_limites` não estiverem no md5 da 06b, se as funções novas
já existirem ou se já houver estado da chave. Conferência no fim: md5 dos 4 corpos novos e de 11 peças intocadas, e os
grants.

| Função | Antes | Depois | O quê |
|---|---|---|---|
| `ob_email_events_parado_limites()` | — | **`eab72f0c25305ec45c09711b9a66da55`** | nova, `immutable`, `search_path=''`: o **único lugar dos limites** (60 min, 10 eventos) |
| `ob_email_events_parado(timestamptz, boolean)` | — | **`5fa3d882c669012e9aef0ce1b3852ca7`** | nova, `stable`, invoker, `search_path=public`: a chave. Último evento do `email_events` por varredura solta no índice `idx_email_events_type_time` (um tipo por vez); contagem do nosso cano pelo `idx_outbound_events_prov`. `p_aberta` = retenção |
| `ob_email_health_alerts(timestamptz, jsonb, jsonb)` | `83fc5bdffe3994e22f2315292b1a38b4` | **`561c28239bde84ace02390aacea854d9`** | patch âncora-aborta: a chave depois da sonda de respostas, com `p_aberta = v_abertos ? 'email_events_parado'` |
| `ob_alert_motivo(text, text, timestamptz)` | `d7e585e96624d038f5efa6e23bf0b688` | **`87067e8b48407d3a179c6b0c13827d6a`** | patch âncora-aborta: 🟢 "O alimentador voltou a gravar os eventos de e-mail (o primeiro em DD/MM às HH:MI UTC). Os eventos atrasados entram e os avisos de bounce se atualizam sozinhos." com evento depois de `opened_at`; senão ⚪ "Encerrado sem prova de solução: nenhum evento de e-mail foi gravado no email_events desde o aviso." |
| `ob_engine_alerts()` · `ob_tick(…)` | `85efb7fe…` · `066a986c…` | iguais | não tocados |
| `ob_email_respostas_mudas` · `_limites` · `ob_motor_limite_sem_envio` · `ob_alert_reconcile_v2` · `_aplicar` · `ob_alert_reconcile_email` · `ob_email_higiene_eventos_v2` · `ob_email_higiene_vigia` · `ob_alert_digest` | `7a813236` · `449fc410` · `ee20aee4` · `10357d91` · `f6338b6f` · `7730e9fe` · `8da6fbf1` · `c0c5cbec` · `d4773d05` | iguais | conferidos pela migração |

As duas funções novas só têm `EXECUTE` para `service_role` (e o dono). Fonte `email` e motivo seguem `security definer`,
`stable`, `search_path=public`, fechados para `anon`/`authenticated`.

**O aviso** (🟡 `warn`, `notify`). Título: "Eventos de e-mail pararam de chegar aos avisos de bounce". Texto (4 linhas;
o de 08/10 na reprodução):
> O sistema externo que grava os eventos do Resend na tabela email_events não grava nada desde 08/10 às 03:36 UTC (há 7 h
> 38 min), enquanto o nosso webhook do Resend segue recebendo: 105 evento(s) na última hora.
> Enquanto ele estiver parado, ficam sem dados os avisos de bounce (da conta e por campanha), a supressão automática de
> domínio morto e o aviso de reclamação de spam — e nenhum deles avisa sozinho. Os envios e o registro das respostas não
> dependem dele.
> O que fazer: conferir se o sistema externo que grava o email_events está no ar e se o webhook do Resend para ele está
> ativo. Quando ele voltar, os eventos atrasados entram e os avisos de bounce se atualizam sozinhos.
> O aviso fecha quando o email_events voltar a receber eventos.

Na retenção sem volume, a 1ª linha termina em "O nosso webhook do Resend também não recebeu nada na última hora (normal
fora do horário de envio)." Sem endereço, sem nome de lead, sem identificador de evento (asserção 06).

**Edge `ob-engine-alert`: não muda.** Ela posta as transições de cada fonte sem olhar a chave (`FONTES` = `engine`/
`email`; título e detalhe vêm da RPC). Conferido: versão de plataforma 22, `updated_at` 06/11 12:13:35 UTC, sem
republicação; espelho `motor/edge-functions/ob-engine-alert/index.ts` (`21c49e7b…`) sem lista de chaves.

## Reprodução de 60 dias (obrigatória)

`motor/alertas_08_email_events_parado.reproducao.sql` (md5 `b6428a2623ba52d8318f2d2a18751ae1`, 3.367 bytes): a função a
cada 15 min (o passo do cron 38) de **09/09 00:00 a 09/11 13:30 UTC** (5.911 pontos), estado simulado com retenção, e o
fechamento pelo `ob_alert_motivo`. Rodada às 13:34:03 UTC com a migração na mesma transação (`query_logs`:
`[ARQUIVO 8.0 repro-pre … md5=65902317… · …reproducao.sql md5=b6428a26…] REPRO 8.0 email_events_parado: 1 abertura(s) em
5911 pontos`):

- **1 abertura em 60 dias: 08/10 às 11:15 UTC**, fechada às **19:45 UTC** (8,50 h), 🟢 "O alimentador voltou a gravar os
  eventos de e-mail (o primeiro em 08/10 às 19:36 UTC)…". Nenhuma outra; nada aberto no fim.
- Por que 11:15 e não antes: o alimentador parou às 03:36, mas de madrugada o nosso cano teve 1 a 6 eventos por hora
  (abaixo de 10); às 11:15 a janela já tinha 105.
- **Custo:** 3,5 s para os 5.911 pontos = **0,59 ms por ponto**. Ao vivo, a varredura do último evento custa **7,6 ms** a
  frio (`explain analyze`, 191 buffers, 10 leituras de índice); com o alimentador parado, soma a contagem de 1 h no nosso
  cano (**~32 ms** a frio, 370 linhas). A fonte `email` inteira, às 13:51, rodou em 101 ms. Nenhum índice novo.

## Suíte e mutantes (8.3)

**Suíte** `motor/alertas_08_email_events_parado.test.sql` (38 asserções; md5 do arquivo
**`fae610313bb4e2b86a179252961e528e`**, 25.512 bytes). Fixtures em março de 2032 no `email_events` (tipos `email.zzt8…`)
e no `outbound_events`. Cobre: limites (60/10, `immutable`); bordas da janela do nosso cano (o evento em
`p_agora − 60 min` conta, o em `p_agora` não; 9 não abre, 10 abre) e do `email_events` (evento em exatamente
`p_agora − 60 min` segura); outros canos (`unipile`, `lemlist`, `resend` fora do e-mail) não contam; um tipo de evento
novo no `email_events` basta; domingo 03:00 abre; retenção sem volume e o fim dela quando o `email_events` volta; texto
(o que parou, desde quando, o que fica cego, o que fazer, 4 linhas, LGPD); `p_agora` nulo; a fonte `email` com a chave
1 vez e a retenção pelo `p_abertos`; reconcile de ponta a ponta (abre 🟡 com notify sem mexer nas outras chaves, retém
pelo estado, fecha 🟢 com a hora do 1º evento, estado limpo); motivo 🟢/⚪ e o ramo vizinho intacto; prova reversa da
fonte (`83fc5bdf`) e do motivo (`d7e585e9`); a fonte de antes, numa cópia temporária, dá as mesmas linhas fora da chave
nova, agora e em 2032; md5 de 12 corpos; atributos e grants; crons.

| Rodada | Quando (`query_logs`) | Placar | Prova |
|---|---|---|---|
| antes de publicar (migração + suíte na mesma transação) | 13:39:30 | **38/38** | `[ARQUIVO 8.0 suite-pre alertas_08_email_events_parado.sql md5=65902317… · …test.sql md5=fae61031…] PLACAR alertas_08: 38/38 ok` |
| depois de publicar (envelope do arquivo) | 13:52:27 | **38/38** | `[ARQUIVO 8.0 suite-pos alertas_08_email_events_parado.test.sql md5=fae610313bb4e2b86a179252961e528e bytes=25512] PLACAR alertas_08: 38/38 ok` |

A 1ª rodada (13:36:34, arquivo `29931073…`) caiu inteira fora de asserção: `row(v_r.*)::text` num `record` de função
("record type has not been registered"); trocado por `format` antes da rodada que vale.

**Mutantes** (`motor/alertas_08_email_events_parado.mutantes.py`; runner único sobre o texto da migração, 13:49:16 UTC,
`query_logs` `MUTANTES alertas_08 · mig md5=65902317… · suite md5=fae61031…`). Os de comportamento rodam a migração sem a
seção 3 (a conferência abortaria antes da suíte); a 34 (md5) cai com qualquer um por construção — "pego" é cair outra:

| Mutante | Caíram (além da 34) |
|---|---|
| M0 sem mutação | nenhuma (38/38) |
| M1 janela do nosso cano aberta embaixo (`>`) | 03, 04, 05, 06, 08, 20, 22–25 |
| M2 janela do nosso cano fechada em cima (`<=`) | 09 |
| M3 borda do `email_events` estrita | 10 |
| M4 sem retenção | 16, 17, 18, 21, 24, 25 |
| M5 mínimo estrito | 03–06, 08, 10, 13, 15, 20, 22–25 |
| M6 sem o filtro de canal | 12 |
| M7 sem o filtro de provider | 11, 12 |
| M8 `email_events` lido só pelo `email.sent` | 04, 10, 14, 17, 18, 25, 26 |
| M9 motivo 🟢 sem prova (evento antes da abertura) | 25, 27, 28, 31 |
| M10 fonte `email` sem a retenção pelo estado | 21, 24, 25, 30, 32 |
| M11 fonte `email` sem a chave | 20–25, 30 |
| M12 severidade 🔴 | 03, 22, 23 |
| M13 retenção que não acaba quando o `email_events` volta | 18, 25, 26 |
| M14 janela de 2 h | 01, 03–06, 08, 10, 18 |
| G1 (guarda) estado de partida da fonte diferente | a migração aborta na guarda: "mudou (esperado …b5)" |
| G2 (guarda) âncora deformada (um espaço a menos) | a migração aborta na **conferência**: fonte `email` com md5 `dc3866d6…` (esperado `561c2823…`) — ver *Desvios* 3 |
| G3 (guarda) M5 com a conferência ligada | a migração aborta na conferência: `ob_email_events_parado` com md5 `3220fbcf…` |

**14/14 de comportamento mortos por asserção, 3/3 recusados pela migração.**

**Suítes que prendiam md5 que mudou** (atualizados só os esperados, com comentário "09/11 (tarefa 8.0)"): 02 P01
(motivo), 03 P01 (fonte e motivo), 04 P01 (fonte), 06 39 (fonte e motivo). Rodadas de novo **do arquivo** depois de
publicar, uma por vez, fora dos minutos do cron 38 (`query_logs`, `%ARQUIVO 8.0 alertas_%`; md5 conferido com `md5sum`):

| Suíte | md5 do arquivo (LF) | Placar | Hora |
|---|---|---|---|
| 06 `alertas_06_sonda_respostas.test.sql` | `2f79f3bcfd831568fa41d223ac7b1e89` (24.496 B) | **48/48** | 14:05:35 |
| 04 `alertas_04_higiene_email.test.sql` | `d7f8fac378ab4579cffb63cdce9bd939` (61.508 B) | **59/59** | 14:09:18 |
| 02 `alertas_02_reconcile_v2.test.sql` | `b3c294ab2b22970d08650417f7e1f11c` (67.715 B) | **127/127** | 14:22:40 |
| 03 `alertas_03_fonte_email_bounce.test.sql` | `87d62b1e43031cb386dd3b0adde255bd` (66.231 B) | **69/69** (modo pós) | 14:37:47 |

## Rollback

`motor/alertas_08_rollback.sql` (1ª versão `b1b1cb2a…`, 7.572 bytes; **repetível desde o review MI4: `b38587edae29b5e2a523ef1316480c43`, 8.281 bytes** — sufixo `_rb08_<relógio>` no nome, `create or replace` do patch temporário e a prova reversa contando cada trecho; ciclo rollback → reaplica → rollback testado às 15:04:28 numa transação desfeita, ver o review): âncora no md5 da 8.0, troca
inversa nos dois corpos (→ `83fc5bdf` / `d7e585e9`) e as duas funções novas **renomeadas** (`…_rollback_08`) e fechadas
(sem `EXECUTE` para `service_role`) — o `apply_migration` recusa `DROP`, e o nome livre deixa a 8.0 reaplicável.
**Testado às 13:53:05** num `do` que termina em `raise`: voltou a `83fc5bdf` / `d7e585e9`, renomeadas com
`acl={postgres=X/postgres}`, fonte `email` rodando com as 2 chaves do ICP B, e o motivo da chave caindo em "A condição
deixou de aparecer, sem prova de solução." (o que a rodada seguinte postaria se a chave estivesse aberta). Desfeito; o
vivo seguiu na 8.0.

## Publicação e a rodada seguinte (8.4)

- `apply_migration` às **13:50:41 UTC** (fora de :00/:15/:30/:45 ±2 e de 12:00–12:10). Logo depois (13:51):
  `ob_email_events_parado(now())` vazio (último evento do alimentador às 13:48:08; 172 no nosso cano na última hora);
  fonte `email` com as mesmas 2 chaves.
- **Rodadas do cron 38 às 14:00, 14:15 e 14:30:** `succeeded`, edge **200**, `fontes.engine.ok` e `fontes.email.ok`,
  **0 transições**, nada postado; nenhuma linha em `ob_alert_log` desde 13:50; `ob_alert_fonte_rodada` `email` às
  14:30:16 com 2 abertos e 0 transições. Estado igual ao de antes: `campaign_stale` da Talent Pool US offer (🔴) e as duas
  do ICP B (`bounce_invalido`/`bounce_bloqueio`, 🟡). **`email_events_parado` não abriu** — o alimentador está gravando.
- A migração `alertas_06c_desagendar_warmup_tick` (`20261109131833`, 13:18) ficou entre a 06b e esta; ela não toca função.

## Desvios

1. **Janela de 60 min nos dois lados, sem faixa de horário**, como pedido ("qualquer dia e hora"). O "não abrir de
   madrugada" sai do mínimo de eventos (10), não do relógio.
2. **O último evento do `email_events` por varredura solta** (um tipo por vez, pelo índice de tipo e hora): a tabela (600
   MB) não tem índice só em `created_at`, e criar um numa tabela gravada pelo sistema externo, dentro da migração (sem
   `CONCURRENTLY`), travaria as gravações dele. Qualquer tipo conta, inclusive um que ainda não existe (asserção 14).
3. **A guarda de âncora conta substring.** Uma âncora deformada que ainda é substring do corpo (G2: um espaço a menos)
   passa pela contagem e pela prova reversa; quem a pega é a conferência do md5 gravado no fim. É o mesmo desenho das
   tarefas anteriores (`_a06b_patch`), que também têm a conferência final; registrado para o review.
4. **Retenção sem saída se o alimentador for aposentado.** Só fecha com evento novo, e o reconcile manual não serve (a
   condição de abertura segue valendo e a chave reabre na rodada seguinte; review ME2): o caminho é o
   `alertas_08_rollback.sql` (runbook, *Aposentar o alimentador*).

## Pendências e decisões abertas

- **Observação real**, junto com a da 7.0 (09/11 a 20/11). Critério: nenhuma abertura indevida; se abrir, conferir se o
  alimentador parou de fato:

  ```sql
  -- 1) transições da chave
  select ts, transition, severity, left(detail, 200) as detalhe, motivo_classe, motivo
    from ob_alert_log where alert_key = 'email_events_parado' order by ts;
  ```

  2) **Os dois canos evento a evento** (review ME3: a versão anterior comparava todos os tipos do nosso cano com só o
  `email.sent` do alimentador e dava "parada" em 39 horas de 60 dias com ele gravando):

  ```sql
  -- os dois canos evento a evento, pela mesma chave (email_events.dedupe_key = 'resend:' || provider_event_id):
  -- por hora, quantos eventos do nosso cano o alimentador não gravou em até 30 min. Vazio = ele gravou tudo a tempo.
  -- Os últimos 30 min ficam de fora (o par ainda pode estar a caminho). ~3 s para 7 dias.
  select date_trunc('hour', o.created_at) as hora, count(*) as nosso_webhook,
         count(*) filter (where e.id is null) as sem_par,
         count(*) filter (where e.id is null or e.created_at > o.created_at + interval '30 minutes') as faltou_30min
    from outbound_events o
    left join email_events e on e.dedupe_key = 'resend:' || o.provider_event_id
   where o.provider = 'resend' and o.channel = 'email'
     and o.created_at >= now() - interval '7 days' and o.created_at < now() - interval '30 minutes'
   group by 1
  having count(*) filter (where e.id is null or e.created_at > o.created_at + interval '30 minutes') > 0
   order by 1;
  ```

  Em 60 dias (10/09 → 09/11 13 h) ela marca só **08/10** (03–06 h e 08–19 h, todas as horas com evento no nosso cano; 333 de 333 às 11 h), **16/10** (15 h: 3 de 293;
  16 h: 130 de 212) e **29/10** (13 h: 16 de 220) — as três falhas do alimentador — e **nenhuma** das 39 horas falsas da
  versão anterior. Das 47 horas da anterior, as 8 de 08/10 (11 h a 18 h) são falha real e a nova marca as 8. `sem_par`
  deu 0 em todas (o alimentador gravou tudo depois).
- **Decisão da Karime (aberta): o mínimo N.** Publicado 10 (folga de ~3× sobre o falso de julho; 08/10 às 11:15 UTC; atraso
  médio 9,7 h, 3,2 h em dia útil). N = 5 avisaria o 08/10 às 09:00 e uma parada em dia útil em 2,1 h em média, com a
  folga caindo para ~1,7×. Trocar é só o corpo de `ob_email_events_parado_limites()`.
- **Fora do escopo:** a morte do **nosso** `resend-webhook` (o `outbound_events` parar) não abre esta chave (o mínimo não
  fecha). Hoje nada vigia esse cano; a sonda de respostas lê o `email-inbound`, não ele.

## Critérios de sucesso

- 08/10 abre: ✅ às 11:15 UTC (fecha 🟢 às 19:45, com a hora da volta, 19:36).
- Nenhuma outra abertura em 60 dias: ✅ (e nenhuma desde 03/06 com N ≥ 4).
- Detector do motor, `ob_tick`, crons, campanhas, matrículas, remetentes e edge intocados: ✅ md5 (asserção 34 e a
  conferência da migração), `cron.job` (37) e a edge v22 sem republicação.
- Rodada real depois de publicar sem abrir com o alimentador gravando: ✅ 14:00, 14:15 e 14:30.

## Testes da tarefa

- [x] Unitários: bordas da janela, do mínimo e da retenção; qualquer dia e hora; texto e LGPD (asserções 01–19).
- [x] Integração: fonte `email` + reconcile v2 + motivo (20–33), 38/38 antes e depois de publicar; 14 mutantes + 3 de
  guarda; suítes 02/03/04/06 de novo do arquivo.
- [ ] E2E: observação real até 20/11 sem abertura indevida — **pendente**.

## Arquivos relevantes

- novos: `motor/alertas_08_email_events_parado.sql`, `.test.sql`, `.mutantes.py`, `.reproducao.sql`,
  `motor/alertas_08_rollback.sql`
- suítes com md5 atualizado: `motor/alertas_02_reconcile_v2.test.sql`, `alertas_03_fonte_email_bounce.test.sql`,
  `alertas_04_higiene_email.test.sql`, `alertas_06_sonda_respostas.test.sql`
- docs: `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `INDEX.md`,
  `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` (item 13), `CLAUDE.md` (raiz),
  `tasks.md`, `qa_report.md`

## 8.0b — regra "evento sem par" (decisão K8.1 da Karime, 09/11; review ME1, MI2, MI3)

**Status:** no ar desde 09/11 18:49:40 UTC (migração `alertas_08b_evento_sem_par` `20261109184940`, `statements[1]` md5
**`860d1671c5a9abb40b34f9731529c05b`** (23.678 bytes) = `motor/alertas_08b_evento_sem_par.sql`). **Rodadas do cron 38 às 19:00, 19:15 e 19:30:** `succeeded`, edge **200**, as duas fontes ok, **0 transições**, nada postado; nenhuma linha em `ob_alert_log` desde 18:49; `email_events_parado` não abriu (0 eventos sem par agora). Estado: só o `campaign_stale` da Talent Pool US offer (as duas chaves do ICP B fecharam ⚪ às 18:15, antes da 8.0b, por volume abaixo de 200 envios).

**A regra.** Abre 🟡 quando **3 ou mais** eventos do nosso cano (`outbound_events`, resend/e-mail), recebidos nas
**últimas 24 h** e há **mais de 30 min**, não têm o par no `email_events` pela mesma chave
(`email_events.dedupe_key = 'resend:' || provider_event_id`, índice único `uq_email_events_dedupe_key`, que já existia: nenhum
índice novo). Retém enquanto restar **1** sem par; fecha quando não restar nenhum. O nosso webhook atrasado não conta: o
par do alimentador já existe (24/07). Os três números moram em `ob_email_events_parado_limites()` (immutable), e o texto e
o motivo os leem de lá.

**Por que 24 h de busca** (a janela em que se procuram os candidatos). Ela tem de cobrir uma parada que comece no fim
de semana: desde 10/08, todo intervalo de 24 h teve **≥ 4 eventos** no nosso cano (o mínimo; 48 h: ≥ 24) e o maior buraco
entre dois eventos foi de **16,3 h** (dom 27/09 16:53 → seg 28/09 09:10). Com 24 h, uma parada no sábado acumula os 3 sem
par ainda no fim de semana e a retenção não cai por falta de evento (o buraco é menor que 23,5 h). Antes de agosto (o
volume de junho/julho) houve buracos de até 74 h; hoje não. 48 h dobraria o custo (até ~12.500 candidatos por rodada).

**Texto (MI2, MI3).** Exemplo de 08/10 (reprodução): "N evento(s) do Resend que o nosso webhook recebeu nas últimas 24 h
não foram gravados na tabela email_events pelo sistema externo depois de 30 min (o mais antigo é de DD/MM às HH:MI UTC).
Ele não grava nada desde DD/MM às HH:MI UTC: a parada é total." — ou, se ele segue gravando outros, "…(o último em …):
a falha é parcial, com eventos perdidos ou atrasados." Os números vêm dos limites (asserção 35); saiu o "normal fora do
horário de envio". As outras 3 linhas (o que fica cego, o que fazer, quando fecha) ficam, com o "quando fecha" lendo as
24 h dos limites.

**Fechamento.** 🟢 "Os eventos que faltavam voltaram a ser gravados no email_events (o primeiro par chegou em DD/MM às
HH:MI UTC)." — o primeiro par gravado **depois da abertura** para um evento que já estava sem par nela. ⚪ "Encerrado sem
prova de solução: os eventos sem par saíram da janela de 24 h sem o par chegar ao email_events." Um par atrasado que
chegou **antes** da abertura não prova nada (asserção 24, mutante M10).

**Alimentador aposentado (ME2).** Com ele desligado, os eventos do nosso cano seguem sem par: a chave fica aberta e o
reconcile manual a reabriria na rodada seguinte. O caminho segue o do runbook: `alertas_08b_rollback.sql` e depois
`alertas_08_rollback.sql` (tiram a chave da fonte) e trocar a fonte dos avisos de bounce e da higiene.

| Função | Antes (8.0) | Depois (8.0b) | O quê |
|---|---|---|---|
| `ob_email_events_parado(timestamptz, boolean)` | `5fa3d882…` | **`252f5a92d85d73dbb2e41be766fd5ae2`** | patch âncora-aborta do corpo inteiro (a âncora é o corpo da 8.0; prova reversa) |
| `ob_email_events_parado_limites()` | `eab72f0c…` (60 min, 10) | **`1df3d105e00683703d5b08a2bcc41f18`** (3, 30 min, 24 h) | o tipo de retorno mudou: a da 8.0 foi **renomeada** para `ob_email_events_parado_limites_v08` e fechada (só o dono), e a nova criada (o MCP recusa `DROP`) |
| `ob_alert_motivo(text, text, timestamptz)` | `87067e8b…` | **`2fd40e72c50afa2d8a3a50eb718d4724`** | patch âncora-aborta: 2 variáveis e o ramo da chave |
| `ob_email_health_alerts` · `ob_engine_alerts` · `ob_tick` | `561c2823` · `85efb7fe` · `066a986c` | iguais | a fonte chama a mesma assinatura |

**Reprodução de 03/06 até 09/11 18:00** (`motor/alertas_08b_evento_sem_par.reproducao.sql`, md5
`0bfb5a056942eb2dd72d9e0b73c89bfe`; 15.337 pontos de 15 min, estado simulado, motivo pelo `ob_alert_motivo`; rodada às
18:06–18:09 com a migração na mesma transação; `query_logs` `[ARQUIVO 8.0 08b-repro … md5=860d1671… · …reproducao.sql
md5=0bfb5a05…] REPRO 8.0b`). **3 aberturas, as três falhas do alimentador, e nada mais:**

| Abre | Fecha | Aberta | Máx. sem par | Fecha como |
|---|---|---|---|---|
| **qui 08/10 05:30** | sex 09/10 07:30 | **26,0 h** | 2.624 | 🟢 primeiro par em 08/10 às 20:18 |
| **sex 16/10 16:30** | sex 16/10 19:15 | **2,75 h** | 65 | 🟢 primeiro par em 16/10 às 18:19 |
| **qui 29/10 14:00** | qui 29/10 14:30 | **0,5 h** | 8 | 🟢 primeiro par em 29/10 às 14:01 |

- 08/10 abre às **05:30**, não às 07:30 que o review previa: a janela de 24 h acumula os sem par desde a parada (03:36),
  enquanto o review contava só `[t − 90, t − 30 min)`. São 2 h depois da parada, contra 7 h 39 min da regra da 8.0. Fica
  aberta até o último par do backfill (o alimentador regravou eventos com até 20 h de atraso até 09/10 ~07:15).
- 24/07 (o nosso webhook atrasado) **não abre**: no máximo 2 eventos do alimentador ficaram sem par ao mesmo tempo (17:45–
  18:15). 19/08 (1 evento, 36 min) não abre.
- **Conferência com a função publicada** em 157 pontos (todos os com ≥ 1 sem par, o anterior a cada um e uma quarta 15:00
  por semana): **0 diferenças** entre a função e a simulação.

**Custo (pior caso medido, a frio).** A função faz uma busca no índice único por candidato: 24 h no pico desde agosto
(04/09 12:00, **6.485 candidatos**, todos com par) = **1,63 s** com 4.221 leituras de disco; com o alimentador parado
(08/10 19:00, 3.705 candidatos) = **1,51 s**. A quente, a mesma conta de hoje (1.693 candidatos) leva **12 ms**. Mais
7,6 ms da varredura do último evento do `email_events`, só quando abre. Fica longe dos 8 s do `authenticator` (a RPC da
fonte `email` ainda tem `statement_timeout=30s` próprio). O motivo faz a mesma conta uma vez, no fechamento.

**Suíte** `motor/alertas_08b_evento_sem_par.test.sql` (36 asserções; md5 **`d434de8c0cebfd5ca643cea8818b4663`**, 34.029
bytes; substitui a da 8.0, que testava a regra antiga e cai por construção desde a 8.0b). Cobre: limites; abrir e o texto
(quantos, desde quando, total × parcial, 4 linhas, LGPD, sem "normal"); bordas dos 30 min, do par gravado em `p_agora` e
das 24 h; sábado de madrugada; o nosso webhook atrasado não acusa; outros canos e pares em 20 min não contam; retenção
com 1 e o fim dela; fonte `email` e reconcile de ponta a ponta (abre, retém, fecha 🟢 com a hora do 1º par); motivo ⚪ com
um par atrasado de antes da abertura e 🟢 com o de depois; prova reversa dos dois corpos; md5 de 11 corpos (a limites da
8.0 guardada); atributos e grants; os números do texto lidos dos limites no corpo vivo.

| Rodada | Quando (`query_logs`) | Placar |
|---|---|---|
| antes de publicar (migração + suíte, 1ª versão `6addc7ed…`) | 18:04–18:07 | 36/36 |
| antes de publicar (migração + suíte reforçada `d434de8c…`) | 18:36:57 | **36/36** |
| depois de publicar (do arquivo) | 18:52:39 | **36/36** (`[ARQUIVO 8.0 08b-pos alertas_08b_evento_sem_par.test.sql md5=d434de8c… bytes=34029]`) |

A 1ª tentativa (17:51:55) caiu fora de asserção: `if v_n < case … then 1 else … end then` — o PL/pgSQL corta a condição
do `IF` no primeiro `THEN`, mesmo dentro do `CASE` ("syntax error at end of input"); corrigido com parênteses.

**Mutantes** (`motor/alertas_08b_evento_sem_par.mutantes.py`; a 30, md5, e a 28/29, prova reversa, caem com qualquer
mutante de corpo — "pego" é cair outra): 

| Mutante | Caíram (além de 28/29/30) |
|---|---|
| M0 sem mutação | nenhuma (36/36) |
| M1 borda dos 30 min inclusiva | 08 |
| M2 borda das 24 h exclusiva | 10 |
| M3 par gravado em `p_agora` já vale | 09 |
| M4 par gravado depois de `p_agora` vale | 09, 11, 16–21 |
| M5 sem retenção | 06, 09, 10, 17, 20, 21 |
| M6 mínimo estrito | 02–05, 08–11, 15–21 |
| M7 sem o filtro de canal | 13, 14, 15 |
| M8 sem o filtro de provider | 13, 14, 15 |
| M9 par anterior ao nosso evento não vale (o nosso webhook atrasado acusaria o alimentador) | 12, 13, 14, 15 |
| M10 motivo 🟢 sem prova (par de antes da abertura) | 24, 25 |
| M11 números fixos no texto (MI2) | 35 |
| M12 severidade 🔴 | 02, 18, 19 |
| M13 parada total × parcial invertida | 03, 15 |
| M14 mínimo 4 | 01–05, 08, 09, 11, 15, 16, 18–21 |
| G1 (guarda) estado de partida diferente | a migração aborta na guarda |
| G2 (guarda) âncora do motivo que não existe | o patch aborta: "âncora 1 não aparece exatamente 1 vez" |
| G3 (guarda) M6 com a conferência ligada | a migração aborta na conferência (`34468a88…` × `252f5a92…`) |

**14/14 de comportamento mortos por asserção, 3/3 recusados pela migração** (rodada às 18:40:13, `query_logs`
`MUTANTES alertas_08b · mig md5=860d1671… · suite md5=d434de8c…`). Na 1ª rodada (18:22, suíte `6addc7ed…`) M10 e M11 só
caíam pela prova reversa: a 24 passou a ter um par atrasado de antes da abertura e a 35 passou a ler o corpo vivo.

**Rollback** `motor/alertas_08b_rollback.sql` (md5 **`f044fa517e8b3f4bc46a01da6da5c611`**, 18.338 bytes): âncora no md5
da 8.0b, troca inversa nos dois corpos (→ `5fa3d882` / `87067e8b`), a limites da 8.0b renomeada com o sufixo
`_rb08b_<relógio>` e a da 8.0 de volta ao nome e ao `EXECUTE`. **Testado duas vezes numa transação desfeita** às 18:24:35
(`query_logs` `[ARQUIVO 8.0b rollback-2x alertas_08b_rollback.sql md5=f044fa51…]`): 8.0b → 1º rollback
(`5fa3d882`/`eab72f0c`/`87067e8b`, 1 `_rb08b_`) → reaplica (`252f5a92`/`1df3d105`/`2fd40e72`) → 2º rollback (de novo os da
8.0, 2 `_rb08b_`), fonte `email` intacta (`561c2823`) e rodando nos quatro passos. Para voltar também da 8.0, depois dele,
`alertas_08_rollback.sql`.

**Suítes vizinhas** (md5 do motivo atualizado nas que o prendem: 02 P01, 03 P01, 06 39; a 04 só prende a fonte, que não
mudou), do arquivo depois de publicar: 

| Suíte | md5 do arquivo (LF) | Placar | Hora (`query_logs`) |
|---|---|---|---|
| 06 `alertas_06_sonda_respostas.test.sql` | `682a12f4fc8109302e47211a881cfbb1` (24.564 B) | **48/48** | 18:54:27 |
| 04 `alertas_04_higiene_email.test.sql` (não mudou) | `d7f8fac378ab4579cffb63cdce9bd939` (61.508 B) | **59/59** | 19:07:22 |
| 02 `alertas_02_reconcile_v2.test.sql` | `7bc34444eef0437beb5ac8773ba7478b` (67.813 B) | **127/127** | 19:22:22 |
| 03 `alertas_03_fonte_email_bounce.test.sql` | `53b9a0a450b89864ef19bf73ddec43a5` (66.299 B) | **69/69** (modo pós) | 19:36:51 |

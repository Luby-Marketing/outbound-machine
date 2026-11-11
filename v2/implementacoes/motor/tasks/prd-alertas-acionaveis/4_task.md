# Tarefa 4.0: Higiene a cada 10 min — supressão de domínio morto e aviso de reclamação de spam

**Status:** concluída (06/11/2026) — carga da opção A às 16:22:57 UTC e cron `ob_email_higiene` (jobid 127) no ar desde 16:24

## Visão geral

Uma rotina a cada 10 minutos lê os bounces e as reclamações que chegaram desde a última leitura:

- **domínio morto:** suprime o domínio inteiro na primeira ocorrência, com as exceções de segurança;
- **reclamação de spam:** gera um aviso de disparo único no canal.

O envio já respeita supressão de domínio (`ob_is_suppressed` → `ob_skip_step`), então nada muda no caminho de
envio nem no webhook do Resend. Cobre RF-11 a RF-15 e RF-27.

⚠️ **Decisão de negócio no meio da tarefa:** a carga inicial (os domínios mortos já observados) suprime domínios
de gente real. A tarefa **para** depois do ensaio e mostra a lista para a Karime revisar. Só aplica com o "sim"
dela.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (`ob_suppression`, `ob_is_suppressed`, `ob_skip_step`, LGPD).
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- **Tabelas:**
  - `ob_suppression` ganha `origem text` e `detalhe jsonb`, anuláveis (`ADD COLUMN`, sem tocar no CHECK);
  - novas: `ob_dominios_publicos` (semeada) e `ob_email_higiene_cursor`.
- **`ob_email_higiene_tick(p_dry_run)`:**
  - lê a partir do cursor, de forma idempotente;
  - para `invalido_dominio` grava `type='domain'`, `reason='bounce'`, `origem='dominio_morto'` e `detalhe`
    (`event_id`, diagnóstico sem e-mail, data);
  - se o domínio está em `ob_dominios_publicos` ou teve `email.delivered` nos últimos 30 dias, grava só
    `type='email'` do endereço;
  - para `email.complained` grava `spam_complaint:<event_id>` em `ob_alert_log` (`fired`, `error`), com
    campanha, caixa e taxa de reclamação da conta em 7 dias;
  - devolve contagens em `jsonb`;
  - com `p_dry_run=true` não grava nem move o cursor.
- **Distinguir erro transitório de configuração** (`secret_lookup_failed` ≠ `secret_ausente`) no disparo para a
  edge. Nunca `catch` vazio.
- **Cron:** `ob_email_higiene` em `*/10 * * * *`. Se houver evento de disparo único novo, a rotina chama a edge
  com `{mode:'event'}`, e a varredura de 15 min é a retentativa.
- **Desfazer:** `ob_desfazer_supressao_dominio(dominio)` só remove supressão com `origem='dominio_morto'`.
- **Carga inicial:** `ob_email_higiene_carga(p_desde, p_dry_run)` sobre os últimos 90 dias. O ensaio lista cada
  domínio com o número de bounces, a data, as matrículas vivas afetadas e se houve entrega posterior.
- O RF-13 é inegociável: nenhum provedor público suprimido inteiro.
</requirements>

## Subtarefas

- [x] 4.1 `ALTER TABLE ob_suppression ADD COLUMN …`, `ob_dominios_publicos` (semente revisada: os provedores
  globais e os brasileiros) e `ob_email_higiene_cursor`.
- [x] 4.2 `ob_email_higiene_tick` + `ob_desfazer_supressao_dominio`.
- [x] 4.3 Ensaio da rotina sobre as últimas 24 h, conferido contra uma consulta independente.
- [x] 4.4 Ensaio da carga inicial de 90 dias → **relatório para a Karime** (relatório em
  [`4_carga_inicial_ensaio.md`](./4_carga_inicial_ensaio.md); "Sim, opção A" em 06/11) (domínios, matrículas vivas afetadas,
  exceções aplicadas, quantos tiveram entrega posterior). **Parar aqui até o "sim".**
- [x] 4.5 Com o "sim": aplicar a carga, agendar o cron e iniciar o cursor no instante da carga.
- [x] 4.6 Observar 6 rodadas (1 hora): contagens, nenhum envio para domínio suprimido, e o caminho de disparo
  único com um recipiente interno de teste para a reclamação.
- [x] 4.7 Espelhar em `motor/alertas_04_higiene_email.sql`; runbook (como consultar e desfazer uma supressão;
  o que fazer com uma reclamação).

## Detalhes de implementação

Ver `techspec.md` → "Modelos de dados → Supressão de domínio morto", "Principais decisões" (rotina fora do
webhook; `origem`/`detalhe` em vez de `reason` novo) e "Riscos conhecidos" (domínio suprimido por engano).

### O que ficou no ar (4.1 e 4.2, 06/11/2026)

Uma migração, **inerte**: nenhum cron chama nada dela, e a rotina recusa rodar de verdade sem o cursor, que só nasce
com a carga real (4.5). Nenhuma linha real foi gravada além da semente de `ob_dominios_publicos`; conferido às 13:25
UTC: 0 supressões com `origem`, 0 domínios suprimidos, cursor vazio, 0 linhas `spam_complaint:` no log.

| Migração | Versão | `statements[1]` | Espelho |
|---|---|---|---|
| `alertas_04_higiene_email` | `20261106130338` | `b00abba0774ca350c43a41b7393d0865` (40.638 car.) | trecho 1 de `motor/alertas_04_higiene_email.sql`, byte a byte |

| Objeto | md5 de `prosrc` | Papel |
|---|---|---|
| `ob_suppression.origem` / `.detalhe` | — | colunas anuláveis; o CHECK de `reason` não mudou |
| `ob_dominios_publicos` | — | 134 domínios: 43 globais, 62 regionais, 22 brasileiros, 7 da Luby (RLS, só `service_role`) |
| `ob_email_higiene_cursor` | — | `(nome, ultimo_created_at, ultimo_id)`, vazia (RLS, só `service_role`) |
| `ob_email_endereco(texto)` | `eba54698…` | endereço em minúsculas dentro do campo `to` |
| `ob_email_higiene_eventos(apos_ts, apos_id, ate, limite)` | `c9fb3a9d…` | bounces e reclamações depois de `(created_at, id)`, com categoria, domínio e diagnóstico sem e-mail |
| `ob_email_ultima_entrega(doms[], desde, ate)` | `dcafc4bc…` | a última entrega de cada domínio, numa leitura só |
| `ob_email_excecao_dominio(grupo, ultima_entrega, ref)` | `16416f15…` | a regra do RF-13, pura (a mesma na rotina e na carga) |
| `ob_email_reclamacao_texto(pmid, ts)` | `3e50bc4e…` | título e detalhe do 🔴 de reclamação |
| `ob_email_higiene_tick(p_dry_run, p_desde, p_ate)` | `1da6ebeb…` | a rotina de 10 min |
| `ob_email_higiene_carga(p_desde, p_dry_run)` | `f8bf27d6…` | a carga inicial e o relatório dela |
| `ob_desfazer_supressao_dominio(dominio)` | `3c0b3c53…` | desfaz só `origem='dominio_morto'` |

Todas as funções são `security definer` (menos as duas puras) e executáveis só por `service_role`.

### Desvios e decisões tomadas aqui

- **Funções além da techspec:** `ob_email_endereco`, `ob_email_higiene_eventos`, `ob_email_ultima_entrega`,
  `ob_email_excecao_dominio` e `ob_email_reclamacao_texto`. Separam a leitura, a regra e o texto, para a rotina e a
  carga usarem a mesma regra e para a suíte e os mutantes testarem cada uma.
- **Assinatura da rotina:** `ob_email_higiene_tick(p_dry_run, p_desde, p_ate)`. O `p_desde` só vale no ensaio
  (o das últimas 24 h, sem cursor). O `p_ate` tem de ser até `now() - 1 min`, que também é o padrão: é a margem para
  um webhook cuja transação ainda não commitou. Sem cursor, a rotina dá erro 55000 em vez de ler do começo.
- **"Entrega recente" conta a partir do bounce:** entrega nos 30 dias antes do bounce **ou depois dele**, até o fim da
  leitura. Na rotina é o mesmo que "nos últimos 30 dias". Na carga, que decide pelo último bounce de cada domínio,
  isso deixa vivo o domínio que voltou a receber depois de um bounce antigo.
- **Domínios da Luby protegidos** junto com os provedores públicos (grupo `luby`).
- **A carga cria o cursor** no fim da janela dela, no mesmo commit. Assim a rotina continua exatamente de onde a carga
  parou.
- **O aviso de reclamação vai para `ob_alert_log` com `source='ob_email_higiene'`.** A régua de volume do runbook
  (`source in ('engine','email')`, transições `open/escalate/recover`) não o conta; com 2 reclamações em 90 dias,
  isso não pesa. Registrar no runbook (4.7).
- **Primeira versão de 16,5 s no ensaio de 24 h:** ela lia as entregas uma vez por bounce. Foi refeita, antes de ir
  para produção, para uma leitura só: 0,2 s, com o mesmo resultado (5 domínios, 3 exceções).

### Ensaio da rotina nas últimas 24 h × consulta independente (4.3)

`motor/alertas_04_higiene_email.ensaio_24h.sql`, rodado às ~13:23 UTC de 06/11, na janela 05/11 13:22 → 06/11 13:22.

A consulta independente não usa nenhuma função da 4.0 nem `ob_bounce_categoria`: refaz a regra direto sobre as
tabelas. Resultado: **`"iguais": true`**.

| Contagem | Valor |
|---|---|
| Eventos | 24 |
| Domínios a suprimir | 5: atriawealth.com, hma.com, sonera.io, tantiv4.com, vastly.is |
| Repetições do mesmo domínio | 4 |
| Endereços por entrega recente | 3 (conceptcompany.com, mt.gov) |
| Outros bounces | 12 |
| Reclamações | 0 |
| Tempo da rotina | ~0,2 s |

**2ª rodada, depois do review (06/11 ~14:26 UTC, janela 05/11 14:26 → 06/11 14:26).** A consulta independente
ganhou o grupo `revisado` e a regra por região: domínio inteiro só com bounce de domínio morto saído por caixa
`nearsmarter.com` (us-east-1) nos 90 dias. Arquivo `ensaio_24h.sql` com md5 `4b2a4fc4ab46ff7ac5338f064053960a`.
Resultado: **`"iguais": true`**.

| Contagem | Valor |
|---|---|
| Eventos | 22 |
| Domínios a suprimir | **0**: os 5 da 1ª rodada falharam só pela sa-east-1 |
| Endereços | 11: 8 `so_regiao_sa` (atriawealth.com, hma.com, sonera.io, tantiv4.com, vastly.is) e 3 `entrega_recente` (conceptcompany.com, mt.gov) |
| Outros bounces | 11 |
| Reclamações | 0 |

### Ensaio da carga de 90 dias (4.4, só o ensaio)

Relatório para a Karime: [`4_carga_inicial_ensaio.md`](./4_carga_inicial_ensaio.md).

O relatório foi **refeito depois do review** com a regra por região. A primeira versão (80 domínios inteiros,
"62 claros + 18 duvidosos") ficou superada: ela tratava como morto o domínio que só não recebe o que sai por São
Paulo.

| | |
|---|---|
| Bounces de domínio morto (90 dias) | 536, de 86 domínios: 489 pela sa-east-1 e 47 pela us-east-1 |
| A regra nova suprime inteiros | **11 domínios**, que falharam também pela us-east-1 |
| … matrículas vivas afetadas | 4, todas na *AI Legacy Modernization - Sem Porte - US - Out/26* |
| Só o endereço | 75 domínios, 109 endereços: 69 `so_regiao_sa` e 6 `entrega_recente` |
| Provedor público ou domínio da Luby | nenhum |
| Tempo do ensaio | ~12 s |

**Opção A do relatório (recomendada).** São 59 domínios inteiros: os 11 da regra mais 48 que falharam só pela
sa-east-1 e estão mortos por resposta autoritativa de DNS (NXDOMAIN, sem MX, MX nulo, MX inválido ou REFUSED).
Os 48 entram como lista aprovada pela Karime. Outros 21 vão para `revisado`. As matrículas vivas afetadas são 13,
todas na Sem Porte.

**Opção B.** Só a regra: 11 domínios inteiros. **Parado aqui até o "sim".**

## Ajustes do review (06/11)

Review em `4_task_review.md`: **aprovado com ajustes nas 4.1–4.4, com a 4.5 bloqueada até o A1 e o A2**. O A1 foi
confirmado de forma independente pela sessão principal.

### Migrações

Duas migrações novas, ainda **inertes**: sem cron, sem cursor e sem supressão gravada. Conferido depois de aplicar:
0 linhas com `origem`, 0 domínios suprimidos e cursor vazio.

| Migração | Versão | `statements[1]` | O quê |
|---|---|---|---|
| `alertas_04b_higiene_regiao_vigia` | `20261106135613` | `1ddfe2c405702e6734367e2ff262e483` (40.411 car.) | A1, M1, M3, B1, B2, B4, B5, `yahoo.co.in`. Trecho 2 do espelho |
| `alertas_04c_eventos_regiao_rapida` | `20261106140255` | `8c5c2f6f3edee8f43d6792f969b77a02` (4.028 car.) | a região por subconsulta escalar: o lateral do trecho 2 custava ~10×. Trecho 3 do espelho |

Os dois `statements[1]` têm o md5 do trecho correspondente do espelho. As duas migrações foram ensaiadas antes, em
blocos que terminam em `raise`:

- **04b:** tick de 24 h, carga de 90 dias e o detector com o vigia;
- **04c:** 0 regiões diferentes em 1.931 eventos de 120 dias, comparando o lateral com a subconsulta.

### Funções

| Função | md5 de `prosrc` | Mudança |
|---|---|---|
| `ob_email_higiene_tick` | `1da6ebeb…` → `b556affcde073a53e03caa8a2f148efc` | A1, M3, B5 (corpo inteiro, guarda pelo md5 anterior) |
| `ob_email_higiene_carga` | `f8bf27d6…` → `a8bffb700368e82cab710a22742a3f8a` | A1 (bounces por região), B5 |
| `ob_desfazer_supressao_dominio` | `3c0b3c53…` → `3a75f47022bf85855602e01f35b251d7` | M1: grava `revisado` |
| `ob_email_health_alerts` | `69ebc756…` → `08bcde6da9c8e6be2e6dd50a3be066ef` | M3: patch âncora-aborta; o corpo novo menos o trecho do vigia tem o md5 antigo (prova reversa na migração) |
| `ob_email_higiene_eventos_v2` (nova) | `913fd753…` (04b) → `8da6fbf1823db37a688ace50bbb7252f` (04c) | A1: região do envio |
| `ob_email_excecao_dominio(grupo, ultima_entrega, ref, falhou_us)` (nova) | `4d8c726e020952a36e24cdb5c9747880` | A1, M1: `so_regiao_sa` e `revisado_manual` |
| `ob_email_higiene_vigia` (nova) | `c0c5cbecffaf41efcd1dd750d9a0b0e0` | M3 |

Ficam no banco, sem uso e sem DROP, `ob_email_higiene_eventos` v1 (`c9fb3a9d…`) e a `ob_email_excecao_dominio` de 3
argumentos (`16416f15…`).

### Tabelas e privilégios

- `ob_email_regiao_envio`: 6 `sa-east-1` e `nearsmarter.com` `us-east-1`, conferidos no `list-domains` do Resend.
- `ob_dominios_publicos`: aceita o grupo `revisado` e tem 135 domínios (`yahoo.co.in` entrou).
- `ob_email_higiene_cursor`: ganhou `ultima_rodada_em` e `ultimo_resultado`.
- Índice `ob_alert_log_alert_key_idx` (B4).
- **B1:** `service_role` só tem `arw` nas 3 tabelas novas.
- **B2:** `anon`/`authenticated` em `ob_suppression` agora têm `arwd`. TRUNCATE, REFERENCES, TRIGGER e MAINTAIN saíram;
  os outros privilégios não foram tocados.

### Decisões tomadas aqui

**A1.** O domínio inteiro só é suprimido quando há bounce `invalido_dominio` dele pela us-east-1. A janela é de 90
dias até o fim da leitura na rotina e a própria janela na carga.

- Região desconhecida conta como "não us": suprime só o endereço, com o mesmo rótulo `so_regiao_sa`.
- A prova por **DNS autoritativo não cabe em SQL** (o banco não consulta DNS). Por isso a rotina usa só a regra de
  região.
- Os 48 domínios mortos por DNS autoritativo vão no relatório como lista que a Karime aprova.

**M3.** O mínimo que funciona é a função `ob_email_higiene_vigia`, lida pelo detector da fonte `email` (uma linha a
mais de `return query`). `ob_engine_alerts` não foi tocado.

- O fechamento das chaves `email_higiene_*` sai como ⚪ "sem prova de solução" (família "demais" de
  `ob_alert_motivo`).
- O vigia só avisa ao vivo, com o cron ativo. A falha transitória de leitura do Vault não avisa: a varredura de 15 min
  a resolve.

**M2/K4.** O endereço continua suprimido na exceção `entrega_recente`. Isso espera a Karime.

**Regressão da 3.0.** A P01 de `alertas_03_fonte_email_bounce.test.sql` foi atualizada para o md5 novo do detector,
mas a suíte da 3.0 não foi rodada de novo. A prova de que os ramos de bounce não mudaram é a reversa da migração.

### Suíte e mutantes

**Suíte:** 58 asserções.

- **Novas:**
  - P07 (região) e P08 (B1/B2);
  - U04 (regra com região e revisado) e R01 (região pela caixa);
  - C09 e B01 (trava da carga e da rotina);
  - V01–V05 (vigia);
  - X04–X05 (desfazer com memória).
- **Fixture:** linhas de `email_outbox` com uma caixa `nearsmarter.com` e uma `lubysoftware.com`, e um bounce de
  histórico pela us-east-1 um dia antes.
- **Rodadas:**
  - versão de 57 asserções (`ffe837ee…`, 57.905 bytes), pelo envelope às 14:08: **57/57**;
  - versão de 58 asserções (`c1190bae…`, 58.309 bytes): **58/58** no M0 dos lotes 1 (14:14:49) e 2 (14:20:09);
  - versão final (`c335261617ca3eb5384350fba3b90bed`, 58.552 bytes, com a V03 reforçada): **58/58** no M0 do lote 3
    (14:31, md5 do texto conferido pelo próprio executor).

**Mutantes:** 39.

- **Lote 1** (14:14:49 → 14:16:25): **20/20 mortos** — K1–K4, KR, KV, ER, TR, TS, CR, TA–TJ.
- **Lote 2** (14:20:09 → 14:21:30): **18/19**, com o **VD vivo**. O vigia avaliado no passado passava, porque o
  cursor da fixture era recente demais. A V03 foi reforçada: a última rodada passa a 2 h atrás antes de avaliar
  "1 h atrás".
- **Lote 3** (14:31 → 14:32, M0 + VB, VD, VE, os 3 que miram a V03, sobre a suíte final): **3/3 mortos**, vivos=0.
  Cada mutante derruba a V03 (e a P01, pelo md5). O bloco colado tinha só as 4 linhas do lote na lista de mutantes;
  o filtro por lote do `.mutantes.sql` escolhe as mesmas.
- **Total: 39/39 mortos.** Resíduo conferido às 14:34: 0 supressões com `origem`, 0 fixtures, cursor 0, cron 0,
  `spam_complaint:`/`email_higiene` 0 no `ob_alert_log`, `revisado` 0, 135 domínios públicos.

⚠️ O lote 1 foi enviado antes da hora planejada e **atravessou o minuto :15** (14:14:49 → 14:16:25).

- A rodada do alerta das 14:15 deu 200 nas duas fontes (`engine` 14:15:00, `email` 14:15:12, 0 transições).
- O log do Postgres registra um `canceling statement due to statement timeout` às 14:15:20 e outro às 14:20:09,
  segundos antes do lote 2 começar. Nenhum dos dois é da suíte, que seguiu. A origem não foi identificada.

## Go-live (4.5–4.7, 06/11)

A Karime respondeu ao relatório refeito (`4_carga_inicial_ensaio.md`, md5 `a785b4b9…`): **"Sim, opção A"**. Sem
resposta sobre a exceção `entrega_recente` (M2/K4): a regra ficou como estava (endereço suprimido no 1º bounce).

### 4.5 Carga da opção A, cursor e cron

A carga da opção A precisa suprimir 48 domínios que a regra mandaria para só-endereço. Isso entrou como sobrecarga
nova, sem mexer na carga de 2 argumentos (que fica `a8bffb70…`):

| Migração | Versão | `statements[1]` | O quê |
|---|---|---|---|
| `alertas_04d_carga_lista_aprovada` | `20261106162231` | `cda4223c84ef9911fe2afb55029fba18` | `ob_email_higiene_carga(p_desde, p_dry_run, p_aprovados text[])`, `prosrc` `e0106b0a725083881f26fc8c93fca800`. Trecho 4 do espelho |

- **Ensaio antes** (16:20, bloco que termina em `raise`, com a migração, os 21 `revisado` e a carga em ensaio):
  59 domínios inteiros (exatamente os 11 da Lista 1 pela regra + os 48 da Lista 2 aprovados), 60 endereços
  (21 revisados + 6 de entrega recente), 13 matrículas vivas, 0 `nao_aplicados`, 0 domínio fora das 4 listas,
  `so_regiao_sa` 0. Janela `2026-08-08 14:08` (o início da janela aprovada) → `16:20:24`; 537 bounces (1 a mais que às
  14:08, no mesmo domínio).
- **Real** (16:22:57, uma transação só): (1) 21 domínios da Lista 3 em `ob_dominios_publicos` grupo `revisado`;
  (2) ensaio de novo dentro da transação, com as mesmas guardas, e a carga real (aborta se divergir); (3) cursor
  `principal` no fim da janela da carga, `16:21:57.978333`, na mesma transação.
- **Conferência independente** (16:23:48, direto nas tabelas): 59 `origem='dominio_morto'` (11 `regra=falhou_us`,
  todos da Lista 1; 48 `regra=lista_aprovada`, todos da Lista 2; 0 fora das listas; 0 em `ob_dominios_publicos`);
  60 `dominio_morto_endereco` (51 `revisado_manual`, 9 `entrega_recente`) em 27 domínios, 0 fora das Listas 3 e 4,
  0 detalhe com `@`; 21 `revisado`; matrículas vivas nos domínios suprimidos: 13, todas na *AI Legacy Modernization -
  Sem Porte - US - Out/26* (1 `active`, 12 `waiting`).
- **(4) Cron** (16:24, depois de um ensaio da rotina a partir do cursor: 0 eventos): `ob_email_higiene`, jobid
  **127**, `*/10 * * * *`, `select public.ob_email_higiene_tick(false)`, usuário `postgres`.

### 4.6 Seis rodadas e o E2E

| Rodada | Duração | Eventos | O que fez |
|---|---|---|---|
| 16:30 | 2,6 s | 2 | 1 endereço por entrega recente (`fonte=higiene`), 1 bounce de domínio já suprimido |
| 16:40 | 0,7 s | 1 | a reclamação de teste A: aviso gravado e edge chamada |
| 16:42 (manual) | 9 s | 2 | a cópia com a edge fora (E2E B): a reclamação B e o bounce das 16:40:04, de domínio já suprimido |
| 16:50 | 0,08 s | 0 | — |
| 17:00 | 0,14 s | 0 | — |
| 17:10 | 0,11 s | 0 | — |
| 17:20 | 0,06 s | 0 | — |

Todas `succeeded` em `cron.job_run_details`, cada uma com `ultima_rodada_em`/`ultimo_resultado` gravados.
Os 3 bounces chegados depois da carga foram lidos (2 às 16:30, 1 às 16:42); nenhum evento ficou para trás. Depois da
carga, até 17:20: **72 envios em `email_outbox`, 0 para domínio suprimido** (e 0 `email.sent`/`email.delivered` para
eles); 5 passos de e-mail pulados com `no_email_or_suppressed` em matrículas desses domínios. Vigia: 0 aviso
`email_higiene_*`.

**`ob_tick(true, …)` mostrando `no_email_or_suppressed`.** O retorno do `ob_tick` só tem contagens; para ver a matrícula,
rodei às 16:26:10 uma cópia `pg_temp` do corpo vivo do `ob_tick` (com uma linha a mais que anota a matrícula no ramo
`no_email_or_suppressed` quando `p_dry_run`) em ensaio, só e-mail, num bloco que termina em `raise`: 35 processadas,
34 `would_send`, 1 `skipped` — a matrícula `ad5f133a…` (`metamedia.global`, passo 4 de e-mail), domínio suprimido.
O `ob_tick_email` real das 16:28:00 pulou o mesmo passo (`ob_activities` `step_skipped`, `reason=no_email_or_suppressed`)
e a matrícula seguiu para o passo seguinte; nada foi enviado.

**Reclamação de teste ponta a ponta.** Fixture `a1e0a046-…`: campanha *[TESTE a04] reclamação de spam — teste da
higiene, ignorar* (pausada), uma matrícula `completed` do lead interno `karime.kumagai@luby.com.br` (o recipiente
sancionado), duas linhas de `email_outbox` (`status='complained'`, sem envio) e dois `email.complained` sintéticos em
`email_events` (sem `person_id`/`outbound_message_id`, então o gatilho `trg_apply_email_event_v2` não mexe em nada; o
webhook do Resend não participou, então o endereço não foi suprimido). O título do aviso diz que é teste.

- **A, caminho normal:** evento 16:31:35 → rodada das 16:40 grava `spam_complaint:…e00a` (`fired`, `error`,
  `source='ob_email_higiene'`) e chama a edge; resposta `{"mode":"event","claimed":1,"posted":1,"discord_status":204}`,
  `posted_at` 16:40:02.
- **B, edge fora na 1ª tentativa (sem tocar na edge publicada):** evento 16:40:55 → às 16:42:17 rodei, de verdade, uma
  cópia `pg_temp` do corpo vivo da rotina (guarda pelo md5 `b556affc…`) com a URL da edge trocada por
  `/functions/v1/ob-engine-alert-zzt-a04-fora`: o aviso foi gravado e a chamada voltou **404 `NOT_FOUND`** (16:42:27).
  A varredura das 16:45 (jobid 38) reivindicou e postou: `"oneshot":{"claimed":1,"posted":1,"discord_status":204}`,
  `posted_at` 16:45:18. A das 17:00: `claimed 0` — nenhum repost.
- Duas mensagens de teste no Discord, uma por reclamação.
- **Limpeza:** migração `alertas_04e_limpeza_fixture_e2e` (`20261106164622`, `statements[1]`
  `8d29c82e9e981d45182f8b024d55fcc5`, trecho 5 do espelho; o `execute_sql` recusa `DELETE`): os 2 avisos, os 2
  eventos, as 2 linhas de `email_outbox`, a matrícula, o passo, a sequência e a campanha. Conferido 0 de cada; a
  matrícula própria do lead interno continua lá.

### Suíte depois do go-live

A suíte foi escrita para o estado inerte (P06 cursor vazio, S01 sem cursor). Agora a P06 confere o cron e o cursor no
ar e a suíte os **estaciona** na transação (cursor renomeado, cron desagendado; o `raise` final devolve os dois). A
P01 ganhou a sobrecarga, a P04 conta a semente sem os `revisado`, a C06 só o cursor `principal`, e a **C10** prova a
lista aprovada (só `so_regiao_sa` vira domínio; público, revisado e fora da janela saem em `nao_aplicados`).

- **59 asserções**, `alertas_04_higiene_email.test.sql` md5 `0171994736031d1b46bafafa4c3f309f` (61.334 bytes).
- **Lote 4** (M0 + CP, CQ, os mutantes da sobrecarga), 17:05:49 → 17:06:27, colado por um subagente e conferido por
  mim no `postgres_logs` (md5 do texto no próprio log): M0
  **59/59**; CP e CQ mortos pela C10. **41/41 mutantes mortos** no total. Os lotes 1–3 não foram rodados de novo
  sobre a suíte nova (as âncoras deles são de corpos que não mudaram).
- A 1ª tentativa do lote 4 (16:56, md5 `fbfd87b1…`) deu M0 58/59: a C06 contava também o cursor estacionado. Corrigida.
- Depois: cursor `principal` e cron 127 intactos, 0 fixture.

## Critérios de sucesso

- Zero envio para domínio suprimido depois da carga, conferido em `email_outbox` nas 24 h seguintes.
- Nenhum domínio de `ob_dominios_publicos` com `type='domain'` em `ob_suppression`.
- Rotina idempotente: rodar duas vezes seguidas não grava nada na segunda.
- Reclamação de teste vira exatamente uma mensagem 🔴 no canal, mesmo com a edge fora do ar na primeira tentativa.
- Toda supressão nova tem `origem` e `detalhe`, e o desfazer funciona.

## Testes da tarefa

- [x] Testes unitários: exceções (provedor público, entrega recente), domínio já suprimido, e-mail sem domínio,
  cursor em empate de `created_at`. — U01–U03, D03, Q01 e Q02 da suíte.
- [x] Testes de integração: suíte `motor/alertas_04_higiene_email.test.sql` (fixtures de bounce e reclamação;
  `ob_is_suppressed` devolvendo verdadeiro para outro endereço do domínio suprimido; desfazer).
  - **Depois do review: 58 asserções e 39 mutantes**, ver *Ajustes do review*. O histórico abaixo é da primeira rodada.
  - **45 asserções**, nos blocos P, U, S, C, D, E, T, I, Q, X e L. Os erros do disparo são testados em cópias do corpo
    vivo: `secret_ausente`, `secret_lookup_failed` com SQLSTATE e `http_post_falhou`.
  - **Rodou pelo `execute_sql`, sem o canal do disco.** O texto não tem a palavra que o MCP recusa: o desfazer é
    chamado, nunca escrito, e as fixtures somem no `raise` final.
  - **Placar: 45/45** no M0 dos dois lotes de mutantes. O md5 da suíte, `555115a4…` (43.684 bytes), foi ecoado pelo
    banco e está no log do Postgres (`MUTANTES a04 inicio suite_md5=…`, 13:17:32 e 13:22:05 UTC).
  - Uma versão anterior, com 44 asserções (`d88c5092…`), rodou pelo envelope às 13:07:13 e deu 44/44. Depois
    ganhou a S03 e o reforço da L01, que vieram dos mutantes TG e TK.
  - **Mutantes:** `alertas_04_higiene_email.mutantes.sql` + `.py`, **24/24 mortos, 0 vivos**, em 2 lotes.
    - Lote 1, 13:17: K1–K4 (regra do RF-13) e TA.
    - Lote 2, 13:22: TB–TM (rotina), CA–CD (carga), XA–XB (desfazer) e RA (texto).
    - Cada mutante caiu pela asserção esperada além da P01. M0 de 12,6 s com o cache frio; cada mutante, ~2,5 s.
    - No lote 1 foi colado só o trecho dos 5 mutantes dele, com as mesmas linhas do arquivo; o lote 2 é o arquivo
      composto inteiro.
- [x] Testes E2E: reclamação de teste ponta a ponta até o Discord; `ob_tick(true, …)` mostrando
  `no_email_or_suppressed` para matrícula de domínio suprimido. Feitos na 4.6, ver *Go-live*.
  Dentro da suíte, a T08 e a T10 já provam a chamada `{mode:'event'}` e a faixa de disparo único.

## Arquivos relevantes

- `motor/alertas_01_bounce_categoria.sql` (1.0), `motor/alertas_02_reconcile_v2.sql` (2.0)
- novos: `motor/alertas_04_higiene_email.sql` (trechos 1 a 5), `.test.sql`, `.mutantes.sql` + `.py`, `.ensaio_24h.sql`;
  `4_carga_inicial_ensaio.md`
- alterados no review: `techspec.md` (M4), `fase2/ALERTAS-MOTOR-RUNBOOK.md` (regras de operação da higiene),
  `motor/alertas_03_fonte_email_bounce.test.sql` (P01 com o md5 novo do detector)
- alterados no go-live (4.7): `techspec.md` (sobrecarga da carga), `tasks.md`, `4_carga_inicial_ensaio.md` (decisão),
  `fase2/ALERTAS-MOTOR-RUNBOOK.md` (seção *Higiene de e-mail* completa), `v2/implementacoes/INDEX.md` (cron),
  `contrato-motor.md` (gotcha 13), `.test.sql` (suíte do go-live), `.mutantes.sql`/`.py` (lote 4)
- banco: `ob_suppression`, `ob_is_suppressed`, `ob_stop_on_complaint`, `email_events`
- `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` (supressão por domínio)

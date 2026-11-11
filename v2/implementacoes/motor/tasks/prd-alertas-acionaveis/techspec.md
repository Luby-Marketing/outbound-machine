# Especificação técnica

> Feature: alertas acionáveis · PRD: [`prd.md`](./prd.md) · Diagnóstico e decisões: [`contexto-e-decisoes.md`](./contexto-e-decisoes.md)
> Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`). Estado de partida: detector `ob_engine_alerts` md5 `e3d4dba6…`
> (19 ramos), `ob_alert_reconcile` md5 `7f28879…`, edge `ob-engine-alert` v17, wrapper com `statement_timeout=30s`.

## Resumo executivo

O pipeline atual (cron 38 → edge `ob-engine-alert` → `ob_alert_reconcile` → Discord) continua sendo o único
caminho até o Discord. O vigia de bounce, que hoje posta por fora, e as travas, que hoje não postam, passam a
entrar nele. O pipeline ganha:

- **uma segunda fonte de condições, `email`**, num detector separado (`ob_email_health_alerts`): conta Resend,
  bounce por categoria por campanha e sonda de respostas. Fica separado para não pesar o detector do motor, que já
  leva ~8 s no pico;
- **um reconcile v2** que escala de amarelo para vermelho, fecha com motivo ("resolvido" ou "encerrado") e anota o
  status visto de cada campanha (é o relógio da reativação);
- **um canal genérico de eventos de disparo único**, que generaliza a faixa 2 do engajamento, para as
  reclamações de spam;
- **um modo `digest` na edge**, para o resumo diário.

As regras de campanha parada passam a contar **horas de envio**, a interseção da janela da campanha com os dias
em que os ticks de fato rodam, lidos do próprio `cron.job`. Uma rotina de higiene a cada 10 minutos suprime
domínios mortos e registra reclamações. As travas, o vigia antigo e o alerta do warm-up são desligados, não
apagados (o rollback é religar).

Toda função viva alterada segue o padrão do repo: patch âncora-aborta sobre o corpo vivo com md5 conferido, ou
função nova `_v2` quando muda o tipo de retorno. Assim nenhum `DROP` é necessário (o `apply_migration` recusa).

## Arquitetura do sistema

### Visão dos componentes

| Componente | Novo/alterado | Responsabilidade |
|---|---|---|
| `ob_bounce_categoria(type, subtype, diag)` | novo, `immutable` | Classifica um bounce em `invalido_inexistente`, `invalido_dominio`, `bloqueio` ou `outro`, pelas regras de `contexto-e-decisoes.md`. Fonte única para conta, campanha e supressão |
| `ob_email_bounces(p_desde, p_ate)` | novo | Eventos `email.bounced` do intervalo com categoria, domínio do destinatário, `campaign_id` e caixa (join `email_outbox.resend_email_id = email_events.provider_message_id`) |
| `ob_email_health_alerts(p_agora)` | novo | Detector da fonte `email`: `resend_conta_bounce`, `bounce_invalido:<cid>`, `bounce_bloqueio:<cid>`, `email_respostas_mudas`. Recebe `p_agora` para permitir a reprodução histórica |
| `ob_motor_dias_envio(p_canal)` | novo | Dias da semana (UTC) em que o tick do canal roda, lidos do 5º campo de `cron.job.schedule` (`ob_tick_email` / `ob_tick_linkedin`); aceita `*`, `a-b` e listas. Se não conseguir ler, usa seg–sex e emite `raise warning` |
| `ob_motor_horas_envio(p_campaign_id, p_desde, p_ate)` | novo | Horas em que a campanha estava na janela (`timezone`, `active_days`, `start_hour`–`end_hour`) **e** o tick de algum canal dela rodava. Em fatias de 15 min, com lookback máximo de 7 dias |
| `ob_campaign_status_visto` | tabela nova | `campaign_id`, `status`, `desde`, `visto_em`. Mantida pelo reconcile v2 da fonte `engine` a cada rodada; `desde` muda quando o status muda. Semeada com `coalesce(updated_at, created_at)` |
| `ob_engine_alerts()` | alterado (patch âncora-aborta) | Ramos 5 (`sender_stuck`), 8 (`campaign_stale`) e 14 (`campaign_starved`) reescritos; ramos 6 (`webhook_silent:email_inbound`) e 9 (`resend_down`) removidos. Os demais ficam byte a byte iguais, com md5 conferido por recorte |
| `ob_alert_reconcile_v2(p_source)` | novo | O reconcile atual mais: transição `escalate` quando a severidade sobe; `recover` com `motivo_classe` (`resolvido`/`encerrado`) e `motivo` de `ob_alert_motivo()`; upkeep de `ob_campaign_status_visto`; fontes aposentadas (`ob_bounce_watch`, `warmup`) com conjunto vazio e `notify=false` |
| `ob_alert_motivo(alert_key, source, opened_at)` | novo | Calcula a classe e o motivo do fechamento, por família de chave (ver Modelos de dados). Roda antes do `DELETE` do estado |
| `ob_alert_reconcile_engine_v2()` / `ob_alert_reconcile_email()` | novos wrappers | RPCs que a edge chama, cada um com `statement_timeout=30s` próprio |
| `ob_alert_oneshot_claim()` / `_unclaim(ids)` | novos | Generalizam `ob_eng_lifecycle_claim`/`_unclaim` para os prefixos `eng_lifecycle:` e `spam_complaint:`. As antigas ficam, sem uso |
| `ob_alert_digest(p_dias)` | novo | Alertas abertos há mais de `p_dias` (padrão 3), de todas as fontes, mais a idade da última rodada boa de cada fonte |
| `ob_email_higiene_tick(p_dry_run, p_desde, p_ate)` | novo | Lê, a partir de um cursor, os `email.bounced` e `email.complained` novos. Suprime domínio morto (só quando a us-east-1 também falhou: review A1) e grava os eventos `spam_complaint:<event_id>` em `ob_alert_log` (`transition='fired'`, `severity='error'`, `source='ob_email_higiene'`); se houver evento novo, faz `net.http_post` para a edge com `{mode:'event'}`. `p_desde` só no ensaio; `p_ate` ≤ `now() - 1 min` (padrão). Toda rodada real grava `ultima_rodada_em`/`ultimo_resultado` e segura `pg_advisory_xact_lock(hashtext('ob_email_higiene'))` |
| `ob_email_higiene_carga(p_desde, p_dry_run)` | novo | Carga inicial (RF-15): relatório por domínio (ensaio) ou supressões + criação do cursor no fim da janela (real, com a mesma trava da rotina) |
| `ob_email_higiene_carga(p_desde, p_dry_run, p_aprovados text[])` | novo (4.5) | A mesma carga com a lista de domínios que a Karime aprovou suprimir inteiros (mortos por DNS autoritativo): só converte `so_endereco:so_regiao_sa`; o resto sai em `aprovados.nao_aplicados`. Usada uma vez, na carga de 06/11 16:22:57 (opção A) |
| `ob_email_higiene_eventos_v2(apos_ts, apos_id, ate, limite)` | novo | Os eventos depois de `(created_at, id)`, com categoria, endereço, domínio, diagnóstico sem e-mail e **região do envio** (`ob_email_regiao_envio` pelo domínio da caixa). A v1 sem região fica no banco, sem uso |
| `ob_email_ultima_entrega(dominios[], desde, ate)` | novo | Última `email.delivered` de cada domínio, numa leitura só |
| `ob_email_excecao_dominio(grupo, ultima_entrega, ref, falhou_us)` | novo, `immutable` | A regra do RF-13 (a mesma na rotina e na carga): `dominio_luby`, `revisado_manual`, `provedor_publico`, `entrega_recente`, `so_regiao_sa` (nenhum bounce de domínio morto pela us-east-1) ou nulo = suprimir o domínio. A versão de 3 argumentos fica, sem uso |
| `ob_email_endereco_limites()` / `ob_email_endereco_decisao(excecao, bounces)` | novos (tarefa 9.0, K4), `immutable` | A decisão sobre o **endereço** quando o domínio fica de fora: na exceção `entrega_recente`, `aguardar_2o_bounce` com menos de 2 envios com bounce `invalido_dominio` do endereço em `[ts − 30 dias, ts]` e `suprimir_endereco` a partir do 2º; nas outras exceções, `suprimir_endereco` no 1º. A rotina e as duas cargas contam os envios distintos (`provider_message_id`) e chamam a decisão; a rotina relê os bounces dos endereços da rodada desde 30 dias antes do mais antigo (o 1º fica no `email_events`). Retorno da rotina e resumo da carga ganham `enderecos_aguardando_2o_bounce`; detalhe da supressão, `bounces_endereco` |
| `ob_email_endereco(texto)` / `ob_email_reclamacao_texto(pmid, ts)` | novos | Endereço dentro do campo `to`; título e detalhe do 🔴 de reclamação (campanha, caixa, taxa da conta em 7 dias) |
| `ob_email_higiene_vigia(p_agora)` | novo | Lido pelo detector da fonte `email` (patch âncora-aborta, prova reversa do md5): `email_higiene_parada` (sem rodada real há 30 min com o cron ativo) e `email_higiene_disparo` (credencial ausente). Só ao vivo |
| `ob_email_higiene_cursor` | tabela nova | `nome`, `ultimo_created_at`, `ultimo_id`, `ultima_rodada_em`, `ultimo_resultado`; idempotência e vigia da rotina |
| `ob_email_regiao_envio` | tabela nova | Região do Resend de cada domínio de envio (6 `sa-east-1`, `nearsmarter.com` `us-east-1`) |
| `ob_dominios_publicos` | tabela nova | Lista semeada de provedores públicos (gmail.com, outlook.com, hotmail.com, yahoo.com, icloud.com, aol.com, proton.me, uol.com.br, bol.com.br, terra.com.br…) |
| `ob_suppression` | alterado | Colunas novas, anuláveis: `origem text` e `detalhe jsonb`. Dá para desfazer sem mexer no CHECK de `reason` (usa `reason='bounce'`, `origem='dominio_morto'`) |
| `ob_desfazer_supressao_dominio(dominio)` | novo | Remove a supressão de um domínio quando `origem='dominio_morto'` |
| Edge `ob-engine-alert` v18 | alterada | Chama as duas RPCs em sequência, isoladas; desenha `escalate` e os fechamentos 🟢/⚪; modo `digest`; faixa de disparo único genérica |
| Crons | novos e desligados | Novos: `ob_email_higiene` (`*/10 * * * *`) e `ob_alert_digest` (`0 12 * * 1-5`, 9h BRT). Desligados: 37, 48, 49, 51, 52 e 62 |

**Fluxo.** A cada 15 min a edge chama `ob_alert_reconcile_engine_v2()` e depois `ob_alert_reconcile_email()`.
Cada uma devolve transições (`open`, `escalate`, `recover`) com severidade, título, detalhe, motivo e classe; a
edge posta as que têm `notify=true` e desfaz o que o Discord recusar. A cada 10 min a rotina de higiene suprime
domínios e gera eventos de reclamação, entregues pela faixa de disparo único. Às 12:00 UTC dos dias úteis o
modo `digest` posta o resumo.

## Design de implementação

### Principais interfaces

```sql
ob_bounce_categoria(p_type text, p_subtype text, p_diag text) returns text           -- immutable
ob_email_bounces(p_desde timestamptz, p_ate timestamptz default now())
  returns table (event_id uuid, ts timestamptz, categoria text, dominio text, campaign_id uuid, caixa text)
ob_email_health_alerts(p_agora timestamptz default now())
  returns table (alert_key text, severity text, title text, detail text, notify boolean)
ob_motor_horas_envio(p_campaign_id uuid, p_desde timestamptz, p_ate timestamptz default now()) returns numeric
ob_alert_reconcile_v2(p_source text)
  returns table (transition text, alert_key text, severity text, severity_antes text,
                 title text, detail text, notify boolean, motivo_classe text, motivo text)
ob_alert_digest(p_dias int default 3) returns table (alert_key text, severity text, title text, detail text,
                 aberto_ha interval, source text)
ob_email_higiene_tick(p_dry_run boolean default true, p_desde timestamptz default null,
                      p_ate timestamptz default null) returns jsonb   -- {dominios, enderecos, excecoes, reclamacoes, disparo, lista, ...}
ob_email_higiene_carga(p_desde timestamptz, p_dry_run boolean default true) returns jsonb   -- {resumo, dominios, gravado}
ob_desfazer_supressao_dominio(p_dominio text) returns jsonb   -- só origem='dominio_morto'; grava o domínio como 'revisado'
```

Edge v18:

```ts
POST {}                → reconcile engine_v2 → postar → reconcile email → postar → faixa de disparo único
POST {mode:"event"}    → só a faixa de disparo único (ob_alert_oneshot_claim)
POST {mode:"digest"}   → ob_alert_digest(3) → 1 embed (descrição ≤ 4096 caracteres; corta com "+N")
POST {test:true}       → igual a hoje
```

### Modelos de dados

**Chaves novas:** `resend_conta_bounce` · `bounce_invalido:<campaign_id>` · `bounce_bloqueio:<campaign_id>` ·
`email_respostas_mudas` · `spam_complaint:<event_id>` (disparo único).

**Limites (PRD):**
- conta: 7 dias corridos, todos os `email.sent`/`email.bounced` da conta; `warn` acima de 3%, `error` acima de 3,5%;
- campanha: 7 dias, mínimo de 200 `email.sent` da campanha;
  - inválido: `warn` a partir de 2%, `error` a partir de 3%;
  - bloqueio: `warn` a partir de 1%, `error` a partir de 2%.

Duas severidades, `warn` e `error`; `warning` e `critical` deixam de ser gravados.

**Sonda de respostas (valores iniciais, calibrados na tarefa pela reprodução de 60 dias):** dia útil em UTC,
entre 14h e 23h UTC; zero `email.received` nas últimas 24 h; e pelo menos 400 `email.sent` nas 48 h anteriores
a essas 24 h. Meta: no máximo um alarme falso por mês.

> **Calibrado na 6.0 (06/11): valores iniciais mantidos, fontes trocadas no review.** A resposta é a linha de
> `messages_received` (canal e-mail) que o `email-inbound` grava ao registrar a resposta e tirar a pessoa da cadência
> (`reply_at` = hora de chegada); o envio é o do próprio motor (`email_outbox.sent_at`). **Não** o `email_events`:
> ele não é alimentado pelo `resend-webhook`, e sim por um cliente externo (`axios`, `rpc/ingest_email_event_v1`), que
> parou de ~03h a ~19h UTC em 08/10 com os nossos canos em dia — a "abertura verdadeira" da 1ª reprodução (que lia o
> `email_events`) era esse alimentador, não o recebimento. Com as fontes próprias a reprodução de 60 dias dá **0
> aberturas** (taxa de resposta 0,976% dos envios; maior silêncio em dia útil na faixa: 12,8 h), e a simulação de morte
> do `messages_received` em 745 instantes avisa todas em até 7 dias (máximo 101 h). Limites num lugar só:
> `ob_email_respostas_limites()`; os números de 1.000/1.200 envios e de 12/16 h estão no `6_task.md` (decisão da
> Karime). Fecha 🟢 só com resposta depois de `opened_at`; aberta, fica emitida até chegar resposta (retenção pela
> chave no estado da fonte `email`).

**Regra nova do `campaign_stale` (ramo 8):**
- campanha `active`;
- existe matrícula viva cujo próximo passo é de envio (`email` e `linkedin_*`, exceto `end`, `wait` e
  `condition`) com `next_run_at <= now() + 15 min`;
- relógio = `greatest(last_dispatch_at, desde do status 'active' em ob_campaign_status_visto)`;
- abre quando `ob_motor_horas_envio(relógio, now()) ≥ end_hour − start_hour` (uma janela inteira de envio sem
  enviar).

> **Decisão K1 da Karime (06/11/2026): o limite é "uma janela + 1 h"** (`ob_motor_limite_sem_envio(janela)` =
> `janela + 1`, migração `alertas_05c_limite_janela_mais_1h`, 20:56 UTC). Com "uma janela", a campanha de um lote
> por dia na abertura da janela ficava com margem igual à duração do lote (review M1 da 5.0). Desde o ajuste A1 o
> relógio é **por tipo de envio pendente** (`greatest(último envio do tipo, desde do status 'active')`). Reprodução de
> 30 dias: 1,23–1,55 aberturas por dia útil (1,27–1,86 com "uma janela"); **a meta de ≤ 1 por dia útil não foi
> atingida** e fica para a medição de 2 semanas da 7.0. Ver `5_task.md`, *Decisão K1*.

Isso cobre o laço de reagendamento (Auto Lenders), ignora a cadência que só espera, e não conta fim de semana
nem madrugada.

**Regra nova do `campaign_starved` (ramo 14):**
- os predicados de hoje;
- `ob_motor_horas_envio(início da janela de hoje, now()) ≥ 3`;
- relógio da reativação, como no ramo 8;
- **retenção:** se a chave já está aberta, a campanha segue `active` e não houve envio real desde `opened_at`, o
  ramo continua emitindo a chave fora das horas de envio. Assim ela não "recupera" quando a janela fecha.

**`sender_stuck` (ramo 5):** conta só matrícula viva de campanha `active`. O detalhe nomeia até 3 campanhas
afetadas.

**Classes de fechamento (`ob_alert_motivo`):**

| Família | 🟢 resolvido | ⚪ encerrado |
|---|---|---|
| `campaign_stale` / `campaign_starved` | envio real depois de `opened_at` | campanha pausada, arquivada ou encerrada; fila suspensa à espera do remetente (`paused_sender`, com quantas pessoas, conferida antes de "cadência terminou"); sem matrícula viva ("cadência terminou"); sem envio pendente; janela fechou |
| `sender_stuck` | remetente reativado | fila suspensa à espera do remetente (`paused_sender`, com quantas pessoas, conferida antes de "a fila terminou"); fila encerrada; campanhas pausadas |
| `bounce_*`, `resend_conta_bounce` | taxa abaixo do limite | menos de 200 envios na janela; campanha fora de `active` |
| `cold_call_enrich` | os pedidos da janela saíram de `pending` (o retorno do Apollo chegou) | pedido passou de 7 dias sem retorno ("encerrado sem solução"); ainda há pedido pendente ("sem prova de solução": a checagem pode ter falhado) |
| `webhook_silent:*` | evento novo depois de `opened_at` (`unipile`: `li_webhook_raw`; `email_inbound`: resposta no `warmup_log`) | nenhum evento novo desde o aviso ("sem prova de solução") |
| `li_account_down` | conta ativa e envio real (convite ou mensagem) depois de `opened_at` | conta desativada; conta removida; nenhum envio desde o aviso ("sem prova de solução") |
| `eng_error` | reação com sucesso (`li_post_reacted`) depois de `opened_at` | nenhuma reação com sucesso desde o aviso ("sem prova de solução") |
| `li_engage_error` | visita, curtida ou comentário `done` depois de `opened_at` (fora a pré-conferência) | nenhuma ação de engajamento deu certo desde o aviso ("sem prova de solução") |
| `email_respostas_mudas` | respostas voltaram | — |
| demais | — | "A condição deixou de aparecer, sem prova de solução." |

> **Mudou na review da 2.0 (06/11, achados M2 e M3).** A versão anterior desta tabela fechava "demais" como 🟢
> "condição normalizada". Só que o alerta some do detector também quando a condição para de ser medida (conta
> desligada, campanha sem fila), e isso postava 🟢 sem prova de que algo foi resolvido. Agora 🟢 exige prova
> positiva lida no banco (um envio, um evento, uma reação depois de `opened_at`); sem ela, ⚪. O `paused_sender`
> passou a ser dito antes de "a fila terminou" ou "a cadência terminou", porque quem espera um remetente
> desligado não terminou nada.

**Supressão de domínio morto:**
- só bounces de categoria `invalido_dominio`;
- grava `ob_suppression(type='domain', value=<domínio>, reason='bounce', origem='dominio_morto',
  detalhe={event_id, diag, ts})`;
- **exceções:** nesses casos grava só `type='email'` do endereço, com a exceção no `detalhe`:
  - domínio em `ob_dominios_publicos` (grupos público, `luby` e `revisado`);
  - `email.delivered` nos 30 dias antes do bounce ou depois dele;
  - **nenhum bounce de domínio morto do domínio pela us-east-1** (`so_regiao_sa`, review A1 da 4.0). Os
    domínios `lubysoftware.*`/`luby.*` saem pela sa-east-1, e vários domínios americanos não respondem DNS ao
    Brasil.
- **desfazer** (`ob_desfazer_supressao_dominio`) remove só `origem='dominio_morto'` e grava o domínio como
  `revisado` na mesma transação, para o próximo bounce não o suprimir de novo (review M1).
- **trava única:** rotina e carga em modo real seguram `pg_advisory_xact_lock(hashtext('ob_email_higiene'))`
  (review B5).
- **vigia:** `ultima_rodada_em`/`ultimo_resultado` no cursor; o detector da fonte `email` emite
  `email_higiene_parada` e `email_higiene_disparo` (review M3).

O envio já respeita isso sem mudança: `ob_tick` chama `ob_is_suppressed(email,'email')`, que consulta também
`type='domain'`, e pula o passo (`ob_skip_step … 'no_email_or_suppressed'`).

### Endpoints da API

Só a edge `ob-engine-alert` (gate `x-li-secret`), com os modos acima. Nenhum endpoint público novo.

## Pontos de integração

- **Discord** (mesmo webhook, `OB_ENGINE_ALERT_DISCORD_WEBHOOK`):
  - até 10 embeds por mensagem, descrição de até 4.096 caracteres, total de 6.000 por mensagem;
  - o resumo é um embed só, cortado com "+N alertas";
  - o desfazer parcial da v17 continua; para `escalate` recusado, a edge devolve `severity_antes` ao estado,
    para a escalada sair de novo no ciclo seguinte.
- **Resend:** só leitura de `email_events`. ⚠️ **Corrigido em 06/11 (review da 6.0):** o `email_events` **não** é
  alimentado pelo `resend-webhook` (que grava o `outbound_events`), e sim por um cliente externo (`axios/1.13.5`, fora
  do Supabase, via `rpc/ingest_email_event_v1`). A fonte `email` de bounce (3.0) depende dele; de quem é e se fica é
  decisão pendente da Karime, e uma chave `email_events_parado` fica como proposta. A sonda de respostas (6.0) não lê
  mais o `email_events`. Nada muda no webhook nem no envio.
- **PostgREST:** cada wrapper com `statement_timeout=30s` próprio, que vale para chamada por supabase-js
  (documentado pelo Supabase). supabase-js não lança em erro de PostgREST: a edge confere `error`. Erro em uma
  fonte não impede a outra, e a resposta da edge diz qual fonte falhou.
- **pg_net:** a higiene dispara `{mode:'event'}` como o ciclo de vida faz hoje. Se falhar, a varredura de
  15 min reenvia, porque o claim é idempotente.

## Abordagem de testes

### Testes unitários

- `ob_bounce_categoria`: tabela de casos com os diagnósticos reais de 30 dias (os 20 mais frequentes de
  `contexto-e-decisoes.md`), 100% classificados como esperado.
- `ob_motor_dias_envio` e `ob_motor_horas_envio`:
  - sábado e domingo com tick `1-5`;
  - domingo 19h–22h em NY, que é segunda em UTC;
  - campanha 7 dias contra 5 dias;
  - virada de horário de verão;
  - lookback de 7 dias.
- `ob_alert_motivo`: um caso por linha da tabela de classes.
- Edge: estender `engajamento/ob-engine-alert.unit.test.mjs` (webhook simulado) com os casos:
  - `escalate`;
  - fechamento 🟢/⚪;
  - `digest` vazio e com mais de 4.096 caracteres;
  - falha isolada de uma fonte;
  - desfazer de `escalate`;
  - faixa de disparo único com os dois prefixos.

### Testes de integração

O padrão do repo: `do $suite$ … raise exception 'PLACAR …'`, em transação que aborta, com fixtures e zero
resíduo. Uma suíte por tarefa:

- bounce por categoria, com abrir, escalar e fechar com motivo;
- conta Resend;
- calendário, com os 3 falsos positivos documentados (sábado, TP email esperando `end`, reativação) e o
  verdadeiro positivo (laço de reagendamento);
- `sender_stuck` com campanha pausada;
- higiene: domínio morto, exceção pública, exceção por entrega recente, reclamação e cursor idempotente;
- prova de que os ramos não tocados do detector mantêm o md5 (recorte).

### Testes E2E

Sem frontend, então sem Playwright.

- **Reprodução histórica:** `ob_email_health_alerts(p_agora)` e o resumo avaliados a cada 15 min sobre os 30 dias
  anteriores. Contagem de transições por dia útil contra a meta de no máximo 4. Para as regras de calendário, que
  dependem de estado de matrícula que não tem histórico, a reprodução é aproximada: as aberturas reais de
  `ob_alert_log` passam pelos filtros novos.
- **Ao vivo:** 2 rodadas reais com `{test:true}`, um recipiente interno de teste para o caminho de disparo único,
  e observação de 2 semanas.

## Sequenciamento do desenvolvimento

### Ordem de construção

Bounce e conta primeiro (decisão de 05/11):

1. **Base:** `ob_bounce_categoria`, `ob_email_bounces`. Tudo o que vem depois depende deles.
2. **Reconcile v2 e edge v18:** escalada, motivo, wrappers, disparo único genérico, `digest` (já com o resumo
   ativo). As fontes novas precisam disso para postar.
3. **Fonte `email`:** conta Resend e bounce por categoria. Desliga o vigia (51) e as travas (48, 49, 52, 62) no
   mesmo passo, para não haver duas vozes sobre bounce.
4. **Higiene:** supressão de domínio morto (com a carga inicial revisada) e reclamação de spam.
5. **Calendário:** `ob_campaign_status_visto`, `ob_motor_*` e o patch dos ramos 5, 8 e 14.
6. **Sonda de respostas:** remove os ramos 6 e 9 e desliga o cron 37.
7. **Reprodução, observação e fechamento:** runbook, INDEX e contrato.

### Dependências técnicas

- Detector com folga de tempo: medir o custo de `ob_email_health_alerts` e dos ramos novos no pico, antes de
  publicar (orçamento: fonte `email` **≤ 2 s no p95 e nenhuma falha por tempo** — critério da decisão K3 da Karime,
  06/11, no lugar de "≤ 2 s em toda rodada"; a medição de 2 semanas fica para a 7.0 — e detector do motor sem piora
  no pico).
- A 3 desliga o vigia e as travas, então só sobe com a 2 no ar.
- A 5 depende da 2, que mantém `ob_campaign_status_visto`.

## Monitoramento e observabilidade

- **Saúde do próprio pipeline:** a resposta da edge traz o status por fonte. `ob_alert_digest` informa há quanto
  tempo cada fonte não tem uma rodada boa, e mostra um aviso se passar de 1 h.
- **Custos:** `pg_stat_statements` para os dois wrappers, com consulta pronta no runbook.
- **Volume:** consulta pronta de transições por dia e família em `ob_alert_log`, para conferir a meta de 4 por
  dia útil nas 2 semanas.
- **Higiene:** o retorno `jsonb` de `ob_email_higiene_tick` traz as contagens (domínios, endereços,
  reclamações). Os erros são distintos e nunca engolidos: `secret_lookup_failed` (transitório) ≠ `secret_ausente`
  (config), lição do CLAUDE.md.
- Não há Prometheus/Grafana no projeto; o Discord e as consultas do runbook são a interface.

## Considerações técnicas

### Principais decisões

- **Fonte `email` separada do detector do motor:** o detector já beira 8 s no pico. Separar isola tempo e
  falha, e a edge chama as duas em sequência. Descartado: novos ramos no `union all`.
- **Funções `_v2` e wrappers novos em vez de `CREATE OR REPLACE`** onde o tipo de retorno muda: evita `DROP`, que
  o `apply_migration` recusa. O rollback é reimplantar a edge v17, que usa as funções antigas, intactas.
- **Relógio da reativação anotado pelo próprio pipeline** (decisão de 05/11), com precisão de 15 min. Descartado:
  gatilho em `ob_campaigns` (tabela viva do envio).
- **Higiene a cada 10 min, fora do webhook** (decisão de 05/11). O pior caso é um envio a mais em 10 min.
  Descartado: alterar a edge `resend-webhook`.
- **Dias de envio lidos do `cron.job`:** se alguém mudar o tick para rodar no fim de semana, o alerta acompanha
  sem mudança de código. Descartado: valor fixo.
- **Retenção do `starved` pelo próprio estado:** o ramo lê `ob_alert_state` para não fechar quando a janela
  fecha. Isso cria a única dependência do detector no estado, documentada no ramo.
- **`ob_suppression` com `origem`/`detalhe`** em vez de um `reason` novo: não mexe no CHECK e permite desfazer.

### Riscos conhecidos

- **Custo de `ob_motor_horas_envio`:** 27 campanhas × até 672 fatias. Se passar de ~300 ms no pico, trocar por
  cálculo por dia (interseção de intervalos) em vez de fatias.
- **Domínio suprimido por engano** (servidor fora por mais de 14 h): mitigado pelas exceções do RF-13, pela
  carga inicial revisada e pelo `ob_desfazer_supressao_dominio`. A tarefa mede quantos domínios a carga pegaria e
  quantos teriam entrega posterior.
- **Classificação por texto de diagnóstico:** muda se o Resend mudar as mensagens. Bounce não reconhecido cai em
  `outro`, que não alimenta limite. O resumo mostra a fração `outro` da semana para detectar a deriva.
- **Reprodução aproximada nas regras de calendário:** a meta de volume é confirmada na observação de 2 semanas,
  não só na reprodução.
- **Limpeza do estado legado exige `DELETE`:** feita pelo reconcile v2 com fonte aposentada, que remove dentro da
  função. O `execute_sql` do MCP recusa texto com `DELETE`.

### Conformidade com rules

O repo não tem `.claude/rules`. Valem as convenções do `CLAUDE.md`:
- tudo pelo MCP no `pbvjsixlqnuzcnqahbxu`, com dry-run antes de mutar;
- segredos no Vault;
- espelhar cada função e edge publicada nos `.sql`/`.ts` do repo;
- as lições sobre `catch` vazio, supabase-js e drenagem do pg_net.

### Conformidade com skills

- `outbound-campaigns:motor-outbound-base`: `references/contrato-motor.md` (tipos de passo, verdade de envio,
  gotchas) e a regra de linguagem com o usuário, nos textos das mensagens.
- `supabase-postgres-best-practices`: índices e custo das consultas novas, estrutura das tabelas.
- Agente `.claude/agents/task-reviewer.md`: review de cada tarefa.

### Arquivos relevantes e dependentes

- `v2/implementacoes/motor/ob_engine_alerts_campanha_parada.sql` (detector vivo, base do patch) e `.test.sql`
- `v2/implementacoes/fase2/ob_alert_reconcile_unified.sql` (reconcile atual)
- `v2/implementacoes/fase2/ob_engine_alert_reconcile_statement_timeout.sql`
- `v2/implementacoes/fase2/ob-engine-alert.index.ts` (snapshot antigo; a v17 viva é a base da v18)
- `v2/implementacoes/engajamento/012_ob_eng_alerts.sql` (claim/unclaim do ciclo de vida) e
  `engajamento/ob-engine-alert.unit.test.mjs`
- `v2/implementacoes/cold-call/014_ob_cold_call_enrich_execucoes_alerta.sql` (ramo 19)
- `v2/implementacoes/fase2/ALERTAS-MOTOR-RUNBOOK.md`, `v2/implementacoes/INDEX.md`
- `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`
- Banco: `ob_engine_alerts`, `ob_alert_reconcile`, `ob_eng_lifecycle_claim`, `ob_bounce_watch`,
  `ob_bounce_guard(_since)`, `ob_is_suppressed`, `ob_stop_on_bounce`, `ob_campaign_health`, `ob_sender_health`,
  `ob_in_window`, `email_events`, `email_outbox`, `ob_suppression`, `cron.job`

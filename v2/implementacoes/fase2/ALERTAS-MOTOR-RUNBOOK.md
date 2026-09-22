# Alertas de saúde do MOTOR ob_* (heartbeat) — RUNBOOK

> **🟢 NO AR desde 28/07/2026.** Notifica no **Discord** quando o motor `ob_*` tem problema, no
> modelo **"caiu → voltou"**: só posta na **abertura** de uma condição e na **recuperação** dela
> (nunca repete a cada ciclo). Card Trello: **Luby outbound machine** (`6a4291269e0f9913ae714dea`).
> Supabase *nearsmart* `pbvjsixlqnuzcnqahbxu`. Canal: env `DISCORD_WEBHOOK_URL` (geral/BR).
> Não confundir com os alertas do **warm-up** (`warmup-alert`/`warmup_health_alerts`), que são separados.
>
> **Atualizado em 2026-09-10 (tarefa 8.0 do engajamento):** o mesmo pipeline passou a cobrir as
> **rotinas de engajamento** (`ob_eng_*`), em duas faixas — as 3 condições `eng_*` de saúde/erro
> (abaixo) e uma faixa nova de **ciclo de vida** (one-shot). Sem cron novo e sem edge nova.
>
> **Atualizado em 2026-09-14 (tarefa 4.0 de `prd-fila-justa-tick`):** entrou a 14ª condição,
> **`campaign_starved`** — a "parada silenciosa" do envio outbound: campanha ativa, DENTRO da
> janela, com fila vencida e caps livres que mesmo assim não envia nada há ≥3h. É o complemento
> **rápido e em-janela** do `campaign_stale` (>26h). Sem cron, edge ou segredo novos — pega carona
> no mesmo pipeline. Definição viva: `../motor/ob_engine_alerts_campanha_parada.sql`.
>
> **Atualizado em 2026-09-21 (tarefa 8.0 de `prd-comentarios-linkedin`):** entraram as condições
> **15 a 18**, que cobrem os **passos de engajamento da CADÊNCIA** (visitar, curtir e comentar) —
> `li_engage_error`, `li_comment_uncertain`, `li_comment_watch` e `li_engage_sem_progresso`.
> **São 18 condições.** Sem cron, edge ou segredo novos. As 14 anteriores ficaram **byte a byte
> iguais**: a migration lê o corpo vivo, confere o md5 e anexa os ramos novos; recortando os ramos
> 15-18 volta o md5 de antes (`b1671827…` → `b8a9f22c…`). Definição viva, agora com 18:
> `../motor/ob_engine_alerts_campanha_parada.sql`.
> ⚠️ **Enquanto nenhuma campanha tiver a chave `li_engagement_steps` ligada, as quatro são inertes**
> — não há o que medir. Elas passam a valer na piloto (tarefa 10.0).
>
> **No mesmo dia, o review da 8.0 corrigiu as condições 15 e 18** (migration `033`, corpo `b8a9f22c…`
> → `684c0890…`; as condições 1-14, 16 e 17 são **recortadas do corpo vivo** e não foram tocadas —
> a faixa 16+17 é conferida por md5 `651633b9…` antes de aplicar). O que mudou: a **18** abria no
> instante em que a matrícula *chegava* ao passo e passou a medir o relógio da **campanha**; a **15**
> era cega ao limite (a trava do dia impede um segundo 429 no mesmo dia) e diluía comentário em visita
> — agora a recusa abre na 1ª e a taxa é por ação. Ver as duas notas "Por que…" abaixo da tabela.

## Como funciona
1. Cron **`ob_engine_alert`** (jobid 38, `*/15 * * * *`) chama a edge **`ob-engine-alert`** (gate `x-li-secret`).
2. A edge chama a RPC **`ob_engine_alert_reconcile()`**, que:
   - roda o detector **`ob_engine_alerts()`** (conjunto de problemas AGORA; 0 linhas = saudável),
   - faz o **diff** contra `ob_alert_state` (o que já estava aberto),
   - devolve só as **transições** (`open` / `recover`), atualiza o estado e loga em `ob_alert_log`.
3. A edge posta no Discord só as transições com **`notify=true`** (embed vermelho=erro / amarelo=warn / verde=recuperado).
4. **Em seguida, no mesmo ciclo,** a edge varre os eventos de **ciclo de vida** do engajamento que
   ainda não chegaram ao Discord (`ob_eng_lifecycle_claim()`) e posta os pendentes — é a
   **retentativa** da faixa 2. Ver a seção *Ciclo de vida* abaixo.

**Robustez:** se o Discord falhar na hora de uma abertura, a edge desfaz aquela abertura no `ob_alert_state`
para ela **reabrir** no próximo ciclo (não perde alerta). Na faixa 2 a simetria é exata: a edge
*reivindica* o evento antes de postar e, se o Discord recusar, chama `ob_eng_lifecycle_unclaim()` —
o evento volta para a fila e sai no ciclo seguinte. Dois detalhes que o review da 8.0 acrescentou: o
`fetch` **lança** em falha de rede (que é como o Discord costuma cair visto de uma edge), então ele
roda dentro de `try/catch` com timeout de 15s — sem isso o throw matava a request antes do desfazer, e
o evento ficava com `posted_at` carimbado sem embed nenhum. E o desfazer é **parcial por lote de 10**:
o que o Discord já aceitou fica postado, senão o ciclo seguinte duplicaria esses embeds. Quando o POST das transições falha, a edge **não
tenta** a faixa 2 no mesmo ciclo (o Discord acabou de recusar; reivindicar para devolver seria churn).

## Condições (18) e o que notifica

| # | alert_key | Notifica? | Dispara quando |
|---|---|---|---|
| 1 | `send_error:linkedin` | ❌ registra | enrollments em `error` (conta LI) nas últimas 2h |
| 2 | `send_error:email` | ❌ registra | enrollments em `error` (sender e-mail) nas últimas 2h |
| 3 | `email_bounce` | ❌ registra | enrollments em `bounced` nas últimas 2h |
| 4 | `li_account_down:<conta>` | 🔴 sim | `ob_sender_health` flag `disconnected_recent` (conta Unipile caiu) |
| 5 | `sender_stuck:<canal>:<conta>` | 🟡 sim | `ob_sender_health` flag `inactive_with_queue` (sender off com fila) |
| 6 | `webhook_silent:email_inbound` | 🔴 sim | warm-up **enviando** (open<45min) mas **0 respostas** processadas há 2h |
| 7 | `webhook_silent:unipile` | 🔴 sim | `li_webhook_raw` sem evento há >6h (com campanha LI ativa, janela útil) |
| 8 | `campaign_stale:<id>` | 🔴 sim | campanha ativa com `flow_flag='stale_gt_26h'` (sem dispatch há >26h) |
| 9 | `resend_down` | 🔴 sim | ≥2 falhas de envio de warm-up (via Resend) em 30min |
| 10 | `batch_stuck` | 🔴 sim | ≥1 linha em `email_outbox.status='batching'` há >45min, em dia útil (cron `ob_drain_email` / edge `email-push-batch`) |
| 11 | `eng_account_down:<conta>` | 🔴 sim | conta de rotina **ativa** com alvo `active` esperando por ela e um de **três** defeitos: PAUSADA em `li_senders`, DESCONECTADA nas 24h, ou com o **balde de leitura morto** (`read_tokens < 1` e `read_tokens_refilled_at` nulo — nesse estado ela nunca varre) |
| 12 | `eng_error:<rotina>` | 🔴 sim | **taxa** de falha de reação ≥30% com ≥5 tentativas nas últimas 2h, **agregada por rotina**, lida do append-only `ob_eng_events` e **ignorando os no-op do RF-15** (`payload->>'noop'` não nulo) |
| 13 | `eng_stale:<rotina>` | 🔴 sim | rotina `active` há >4h, janela da **mesma** conta aberta **agora e** há ≥4h hoje, publicação aprovada e nunca tentada esperando, cota do dia sobrando — e **nenhuma reação há 4h** |
| 14 | `campaign_starved:<id>` | 🔴 sim | campanha `active`, **dentro da janela da campanha** (`ob_in_window`), com **fila vencida** (`overdue_15m>0`) que já espera **há ≥3h** (`next_run_soonest`), **0 envio real há ≥3h** (`ob_campaign_health.last_dispatch_at` — `ob_activities` `li_invite_sent`/`li_message_sent`/`email_sent`, **nunca** o `dispatched` do tick) e **algum sender com fila e folga de cap** (`ob_sender_health`) |
| 15 | `li_engage_error:<conta>` | 🔴 sim | **taxa** de falha ≥30% com ≥5 tentativas nas últimas 2h, medida **por (conta, AÇÃO)** e agregada numa linha por conta; lida do append-only `ob_activities`. Conta como falha o `li_engage_failed` **sem** `payload.noop`. **Além disso, abre na 1ª ocorrência, sem limiar,** quando a conta **recusa** (`li_engage_deferred` com `payload.conta_recusou`: 429, 401/403, 4xx de `type` novo) — porque cada recusa já esgota a cota do dia daquela ação. O 4xx de `type` desconhecido traz status, `type` e corpo no embed |
| 16 | `li_comment_uncertain:<conta>` | 🔴 sim | comentário em `uncertain` há **>1h** sem reconciliar, ancorado em `payload.incerto_desde` (**nunca** `updated_at`, que o `reconcile_miss` reescreve a cada busca) |
| 17 | `li_comment_watch:<conta>` | 🔴 sim | a leitura das respostas parou. **Quatro sinais:** checagem vencida há >2h com a janela da conta aberta há ≥2h; **3+ despachos com ZERO leitura provada**; aviso de resposta pendente há >1h; agenda encerrada como `sem_leitura_provada` nas últimas 24h |
| 18 | `li_engage_sem_progresso:<id>` | 🔴 sim | **a campanha não grava NADA no registro há >3h** (`ob_li_engagements`, `created_at`/`updated_at`) **e** tem ao menos uma matrícula `active`/`waiting` em passo de **curtir ou comentar**, com a janela da conta aberta há ≥2h e **nenhuma linha no ledger** para (matrícula, passo). Exige que a campanha já tenha gravado ao menos uma linha alguma vez |

**As condições 15-18 valem para os passos de engajamento da CADÊNCIA** (`ob_li_engagements`), não para
a rotina v1 (`ob_eng_*`, condições 11-13). São subsistemas diferentes, com ledgers diferentes.
**Enquanto a chave `li_engagement_steps` estiver desligada em toda campanha, as quatro são inertes.**

**Por que a 17 tem o sinal "3+ despachos sem leitura provada", e não só "checagem vencida".** O
`watch_dispatched` **avança a agenda no disparo** (contrato #151): se a edge devolve 502 ou o `pg_net`
não entrega, a checagem é consumida e reagendada — ela **nunca fica vencida**. Sem esse segundo sinal o
alerta pegaria só "nada roda" (segredo sumido, cron desligado) e seria cego para "roda mas nada volta".
Era exatamente o buraco m7 do review da 6.0: o `ob_li_comment_watch` devolve `{ok:false,
motivo:'secret_ausente'}` e só faz `raise warning`, e o `cron.job_run_details` marca `succeeded` do
mesmo jeito — **a falha não chegava a ninguém**.

**Por que a 18 não olha `next_run_at`, nem o relógio da MATRÍCULA.** O tick **reagenda** a matrícula a
cada 2-15 min quando o `prepare` devolve no-op, então a fila nunca fica "vencida" e nem a 14
(`campaign_starved`) nem a 8 (`campaign_stale`) abrem. É o buraco M2 do review da 5.0 (decisão 10a):
sem a 18, a chave do OpenRouter ficar sem crédito **para a campanha em silêncio, para sempre**.
Mas a primeira versão ancorava no **último evento da matrícula** e isso abria no instante em que ela
*chegava* ao passo: numa cadência `convite → espera 3 dias → comentar`, ao entrar no passo o último
evento é o convite de 3 dias atrás e ainda não existe linha (o preparo é assíncrono) — 🔴 dizendo
"parada há 72h" para uma matrícula que chegou há segundos. **Subir o limiar não resolvia** (com uma
espera de 3 dias a âncora já nasce velha) e `ob_enrollments` não guarda quando a matrícula entrou no
passo. A âncora certa é **o relógio da CAMPANHA**: a falha que a 18 persegue é sistêmica e para a
campanha inteira, então "há quanto tempo esta campanha não grava nada" é um relógio que existe e é
verdadeiro. Uma matrícula que chega ao passo numa campanha saudável não abre nada, porque a campanha
acabou de gravar.
⚠️ **Limite conhecido e deliberado:** campanha que **nunca** gravou uma linha (quebrada desde o minuto
zero) não abre por aqui — ela aparece com o registro vazio no resumo de ativação e no status. Num canal
🔴 vale mais errar para menos (#85) do que abrir em toda campanha recém-ativada.

**A condição 14 (`campaign_starved`) é o complemento rápido da 8 (`campaign_stale`).** A 8 só acorda
com **>26h** sem dispatch — no dia seguinte. A 14 pega **no mesmo dia, dentro da janela**, quando a
fila está vencida e os caps livres mas nada sai há **≥3h** (limiar decidido pela Karime). "Toda 1º
grau" **não** dispara sem guarda explícita: o `ob_tick` pula o convite de 1º grau e **avança** a
matrícula, então uma audiência toda 1º grau **drena** e nunca vira backlog vencido há 3h; só abriria se
o tick estivesse realmente parado — e aí é alerta legítimo (nomear a campanha deixa o operador descartar).
**Limitação conhecida (M3):** uma campanha em *busy-loop* — matrículas reagendadas a cada poucos minutos
(ex.: um passo que fica adiando) — mantém `next_run_soonest` no futuro e **não** é pega pela 14; nesse caso
só a 8 (`campaign_stale`, >26h) cobre. É de propósito: a 14 vigia a fila **parada**, não a que gira sem sair.

**Falhas de envio individuais (1-3) NÃO notificam** (pedido da Karime — lotariam o Discord). Ficam
**registradas** em `ob_alert_state`/`ob_alert_log` e, na origem, em `ob_enrollments` (`status`, `error_at`, `error_reason`).
O mesmo valor vale para **reação**: falha individual não posta nada — só o agregado da condição 12.
Notificação *por reação* está **fora do escopo** pelo PRD do engajamento.

**A condição 10 já estava no banco e não estava neste documento** (achado da 8.0): o runbook dizia 9
condições e `ob_engine_alerts()` tinha 10. Conferir a definição viva antes de confiar na tabela.

### Por que as 3 condições do engajamento erram para MENOS
Este canal é 🔴. Alarme falso não é barulho — é perda de confiança no canal, e depois do terceiro
"não era nada" ninguém abre. No engajamento o silêncio **legítimo** é o caso comum (RF-15: "sem ação
não é erro"): lead que não publica, teto do dia consumido (RF-07 *adia*), janela fechada, alvo
exaurido. Por isso:

- **`eng_account_down` não é redundante com a 4.** A condição 4 exige `flag='disconnected_recent'`, e
  esse flag do `ob_sender_health` só existe quando `li_senders.active = true`. Conta **pausada** cai em
  `'inactive'`; e a 5 (`inactive_with_queue`) conta fila em `ob_enrollments`, que rotina de engajamento
  **não tem** (ela é standalone). Antes da 11, pausar um sender deixava a rotina muda para sempre, sem
  um único alerta. Para uma conta desconectada as duas disparam — overlap deliberado: a 4 diz "a conta
  caiu", a 11 diz "a rotina X está cega e N leads esperam". O **terceiro** motivo (balde morto) é o
  que fecha o buraco de uma conta **recém-adicionada**: `read_tokens` e `read_tokens_refilled_at` são
  nullable e sem default, e o `ob_li_reserve_read` só escreve quando o saldo já é ≥1 — sendo ele o
  único escritor do `refilled_at`. Conta nova fica com saldo 0 **para sempre**: nunca varre, nunca
  reage, e antes disto nada alertava (ela está `active` e conectada, e o `eng_stale` exige fila
  aprovada, que só existe se a varredura rodou).
- **`eng_error` vem de `ob_eng_events`, não do ledger.** O ledger é reescrito no retry, então um
  `failed` que virou `reacted` desaparece dele. O piso de 5 tentativas existe para matar o "1 de 1 =
  100%". **Não confundir com a meta do PRD** (falha < 5%): aquela se mede na rotina inteira
  (`ob_eng_health.failure_pct`, que o `ob_eng_status` devolve); esta é operacional, em 2h, e existe
  para apontar conta restrita ou segredo quebrado. E **no-op do RF-15 não é falha**: a `unipile-push`
  devolve 200 em `account_unavailable`/`post_not_found` mas grava `failed` no ledger — sem o filtro por
  `payload->>'noop'`, conta desconectada daria 100% e um lead que apagou os posts abriria 🔴 sem
  defeito nenhum.
- **`eng_stale` é a sentinela de morte silenciosa** — cron desagendado, edge quebrada, segredo
  trocado, balde de leitura nunca semeado. Nenhum desses dá erro em lugar nenhum. Ela só abre com
  trabalho **comprovadamente** na fila; o predicado é de propósito mais estrito que o do
  `ob_eng_tick`, e o `detail` aponta conta com o balde morto. **Mas ela não vigia a varredura**, e isso
  é estrutural: a fila que ela exige é PRODUZIDA pela varredura, então uma varredura que nunca roda
  deixa a fila vazia e a condição muda. Quem cobre esse lado é a 11 (terceiro motivo) — uma condição
  que depende do produto de uma etapa não pode vigiar aquela etapa.

## A sacada: o warm-up é a sonda end-to-end do e-mail
O loop do warm-up manda via Resend o tempo todo e recebe de volta pelo `email-inbound` (Resend Receiving).
O `warmup_log` registra os dois lados — `open`=envio, `reply`=processado pelo email-inbound. Por isso os
sinais de **webhook inbound mudo** (6) e **Resend com falha** (9) saem **sem editar o `email-inbound`**
(edge crítico). Único edge tocado: **`warmup-send` v3**, que passou a carimbar `sent_at` nas FALHAS
(pra o `resend_down` contar falhas com timestamp).

**Gotcha:** "sem envio de warm-up há X min" NÃO serve pra `resend_down` — o warm-up cumpre a cota diária
e para de propósito. Por isso o `resend_down` conta **falhas**, não ausência de sucesso.

## Faixa 2 — ciclo de vida da rotina de engajamento (one-shot)

Começar, pausar, parar e encerrar uma rotina **não são problemas, são decisões** — não têm "abriu" e
"recuperou". Então não passam pelo reconcile: saem **uma vez**, em embed **azul**, no ato do gesto.

| Evento | `alert_key` | Quem grava | Posta? |
|---|---|---|---|
| iniciar | `eng_lifecycle:activated:<rotina>` | `ob_eng_activate` | ▶️ sim |
| pausar | `eng_lifecycle:paused:<rotina>` | `ob_eng_stop` (modo `pausar`) | ⏸️ sim |
| parar | `eng_lifecycle:stopped:<rotina>` | `ob_eng_stop` (modo `encerrar`) | ⏹️ sim |
| encerrar por duração | `eng_lifecycle:completed:<rotina>` | `ob_eng_tick` (RF-13) | 🏁 sim |
| editar | `eng_lifecycle:edited:<rotina>` | os três `ob_eng_edit_*` | **não** — é auditoria |

**`edited` não posta, e isso é decisão explícita:** ele sai em toda edição de duração, reação, teto,
conta e lead; postar viraria spam a cada ajuste. A lista de quem posta vive em **um lugar só**,
`ob_eng_lifecycle_notifiable()` — lida tanto por quem dispara quanto por quem varre.

**Como chega lá:** `ob_eng_lifecycle_log()` grava a linha em `ob_alert_log` (`transition='fired'`,
`severity='info'`) e, se o evento for notificável, dispara `net.http_post` para a edge com
`{"mode":"event"}`. O corpo **não carrega o evento** — a edge lê as linhas pendentes do próprio
`ob_alert_log`, então o embed nunca pode divergir da auditoria.

- **A auditoria nunca depende do Discord.** O insert acontece sempre; webhook fora do ar só deixa
  `posted_at` NULL, e o ciclo de 15 min reenvia. Falha ao enfileirar também não derruba o gesto — um
  pause tem de pausar de qualquer jeito (o aviso vai para o log do Postgres).
- **`ob_alert_log.posted_at` só significa algo para estas linhas.** Outros subsistemas (`ob_bounce_watch`,
  `ob_bounce_guard`) também gravam `transition='fired'` nesta tabela e ficam com `posted_at` NULL de
  propósito — quem posta aquelas é outro código. É por isso que a claim filtra por
  `alert_key like 'eng_lifecycle:%'` e **nunca** por `transition='fired'` sozinho.
- **Eventos com mais de 24h não são entregues.** Um "rotina pausada" que chega três dias depois não é
  alerta, é confusão; se o Discord passar o dia fora, esses eventos ficam só na auditoria.

## Comandos
- **Testar o canal:** `POST /functions/v1/ob-engine-alert` body `{"test":true}` (header `x-li-secret`).
  ⚠️ **posta de verdade** no canal.
- **Ver problemas agora:** `select * from ob_engine_alerts();`
- **Ver abertos:** `select * from ob_alert_state order by opened_at;`
- **Histórico (caiu/voltou):** `select ts, transition, alert_key, detail from ob_alert_log order by ts desc limit 50;`
- **Ciclo de vida pendente de Discord:**
  ```sql
  select id, ts, alert_key, title from ob_alert_log
   where transition='fired' and posted_at is null
     and starts_with(alert_key,'eng_lifecycle:') order by ts;
  ```
  (`edited` aparece aqui para sempre — é auditoria, não fila.)
- **Forçar o reenvio do ciclo de vida:** `POST /functions/v1/ob-engine-alert` body `{"mode":"event"}`.
  É idempotente: posta só o que ainda não foi postado.
- **Pausar os alertas:** `select cron.unschedule('ob_engine_alert');`
- **Parar o acompanhamento das respostas a comentários** (tarefa 6.0 de `prd-comentarios-linkedin`; **não é alerta
  de saúde**, mas é o outro cron que avisa no Discord): `select cron.unschedule('ob_li_comment_watch');`. Não pausa
  campanha nem apaga nada; as respostas deixam de ser lidas e avisadas até reagendar pelo
  `engajamento/030_ob_li_comment_watch_cron.sql`. **O cron não olha a chave `li_engagement_steps`:** desligá-la não
  para a leitura. De uma conta só: `li_senders.active = false` (as checagens dela ficam devidas, e o aviso pendente sai
  sem o texto). Ver o que ele faria agora, sem ler nada: `select public.ob_li_comment_watch(50, true);` — o dry-run
  também confere o segredo (`ok:false` com `secret_ausente` se o `LI_PUSH_SECRET` sumir do Vault), mas não vê outra
  execução em curso nem linha travada. Avisos que ainda vão sair e os abandonados (prazo de 3 dias ou opt-out):
  ```sql
  select id, unipile_account_id, lead_replied_at, payload->>'aviso_falhas' as falhas,
         payload->>'aviso_abandonado' as abandonado from ob_li_engagements
   where action='comment' and status='done' and lead_replied_at is not null and reply_notified_at is null;
  ```
  Última checagem que terminou sem leitura provada (edge fora do ar, segredo trocado ou sem tempo nas três tentativas):
  ```sql
  select id, unipile_account_id, done_at, payload->>'watch_despachos' as despachos from ob_li_engagements
   where action='comment' and payload->>'watch_encerrado' = 'sem_leitura_provada';
  ```
  Desde 2026-09-21 **isso tem alerta automático**: a condição 17 (`li_comment_watch`), que pega tanto "nada roda"
  quanto "roda mas nada volta". Ver *O que fazer em cada alerta dos passos novos*, abaixo.
- **Mudar de canal:** setar env `OB_ENGINE_ALERT_DISCORD_WEBHOOK` na edge (default = `DISCORD_WEBHOOK_URL`).
- **Ajustar limiares:** editar `ob_engine_alerts()` (as 2h de "webhook mudo", >26h de campanha stale, ≥2 falhas do Resend,
  os ≥5/30% do `eng_error`, as 4h do `eng_stale`, as **3h do `campaign_starved`**, etc.).
  ⚠️ O detector é um `union all` único — **acrescentar/editar condição = reescrever a função inteira**.
  A definição viva a partir da 8.0 é `../motor/ob_engine_alerts_campanha_parada.sql` (**18 condições**).
  O jeito seguro de acrescentar a 19ª é o da `engajamento/032`: **patch âncora-aborta**, que lê o corpo
  vivo, confere o md5, recorta o `;` terminador e anexa o ramo novo — assim as anteriores ficam
  byte a byte iguais por construção, e a migration **aborta sozinha** se outra frente tiver mexido.

## O que fazer em cada alerta dos passos novos (15-18)

Todos são por **conta** (15-17) ou por **campanha** (18), e todos **recuperam sozinhos** quando a causa some.

| Alerta | Primeira coisa a olhar | Ação |
|---|---|---|
| `li_engage_error:<conta>` | O `detail` traz a taxa **de cada ação** (`visit 0/12 · comment 3/5 <<`); o `<<` marca a que estourou. Se vier **"A CONTA RECUSOU"**, houve 429/401/403 — e **aquela ação já está travada até a virada do dia nessa conta**. Se vier **"RESPOSTA NOVA DA UNIPILE"**, é um `type` que o motor não conhece: **leia o status, o `type` e o corpo no embed**, é para isso que ele abre na 1ª | `type` novo → virar contrato (`engajamento/README.md`) e classificá-lo na decisão 4. 429 → é ritmo: baixar `daily_comment_cap`/`daily_step_like_cap`/`daily_visit_cap` da conta. 401/403 → reconectar a conta na Unipile. Taxa alta numa ação só, sem recusa → olhar o motivo em `ex:` (texto reprovado pelo validador é bug de quem enfileirou) |
| `li_comment_uncertain:<conta>` | `select id, post_url, payload->>'incerto_desde', payload->>'reconcile_buscas' from ob_li_engagements where status='uncertain';` | O `reconcile` tenta 3 buscas em 1h e então desiste (`failed`). **A vaga do post fica queimada de propósito** (RF-27). Se o comentário tiver saído, ele está público e **não** está na lista de remoção — conferir o post à mão e, se preciso, remover manualmente |
| `li_comment_watch:<conta>` | O `detail` diz **qual** dos quatro sinais disparou | "checagem vencida" → conferir `select cron.job_run_details` do `ob_li_comment_watch` e rodar `select public.ob_li_comment_watch(50, true)` (o dry-run acusa `secret_ausente`). "sem leitura provada" → a edge `ob-li-engage` está respondendo? ver `net._http_response`. "aviso pendente" → o `discord_webhook_url` do mercado da conta está preenchido? |
| `li_engage_sem_progresso:<campanha>` | **A campanha inteira parou de gravar no registro** e há matrícula parada em curtir/comentar. O preparo está devolvendo no-op. Três causas prováveis: **barreira de IA fora do ar** (chave do OpenRouter sem crédito), **balde de leitura vazio** na conta, **conta indisponível na leitura** | Conferir a chave do OpenRouter primeiro (é a causa que não deixa rastro nenhum). Balde: `select unipile_account_id, read_tokens, read_tokens_refilled_at from li_senders;`. Última escrita da campanha: `select max(greatest(created_at, updated_at)) from ob_li_engagements where campaign_id = '<ID>';`. Enquanto não resolver, **pausar a campanha** evita o giro |

## Parada de emergência dos passos de engajamento

Na ordem, do mais contido para o mais amplo:

```sql
-- 1) parar UMA campanha (o gesto normal; não apaga nada, o que já saiu continua público)
update ob_campaigns set status='paused' where id='<CAMPAIGN_ID>';

-- 2) parar só os COMENTÁRIOS de uma conta (alavanca manual, NÃO expira)
update li_senders set daily_comment_cap = 0 where unipile_account_id = '<CONTA>';
--    idem para visita e curtida: daily_visit_cap / daily_step_like_cap

-- 3) parar a leitura das respostas (some o aviso de resposta no Discord)
select cron.unschedule('ob_li_comment_watch');
```

⚠️ **NUNCA desligue a chave `li_engagement_steps` de uma campanha no ar.** Não é uma pausa: o `ob_tick`
volta a tratar os passos novos como `linkedin_step_deferred`, ou seja, **pula o passo e AVANÇA a
matrícula**. O lead perde o toque em silêncio e não há como voltar atrás. Para parar, use o item 1.

⚠️ Zerar `daily_comment_cap` é diferente da **trava do dia** automática: a trava esgota só a cota
daquele dia em `li_sender_engagement_usage` e zera sozinha na virada no fuso da conta; o teto zerado
**não expira** e só volta quando alguém o restaura. Antes de mexer no teto de uma conta, **liste toda
campanha que a usa** — a conta é compartilhada.

## Peças / fontes (repo `v2/implementacoes/`)
- `fase2/ob_engine_alerts.sql` — tabelas `ob_alert_state`/`ob_alert_log` + histórico das condições. ⚠️ **o detector ali é o de 9 condições, de 29/07: NÃO reaplique** (apagaria 9 condições vivas). O detector vivo é o do `motor/ob_engine_alerts_campanha_parada.sql` (18 condições, a partir da 8.0).
- `motor/ob_engine_alerts_campanha_parada.sql` — **detector vivo (18 condições)**, o espelho do `prosrc` (md5 **`684c0890…`**). `motor/ob_engine_alerts_campanha_parada.test.sql` — 14 asserções da `campaign_starved` (banco, transação que aborta).
- `engajamento/032_ob_engine_alerts_li_engage.sql` — o **patch âncora-aborta** que levou de 14 a 18 condições (`b1671827…` → `b8a9f22c…`). `…032_….test.sql` — 45 asserções. ⚠️ **superado pela `033` nas condições 15 e 18**; não reaplique sozinho.
- `engajamento/033_ob_engine_alerts_li_engage_v2_review.sql` — a correção do review (`b8a9f22c…` → `684c0890…`): recorta 1-14 e 16-17 do corpo vivo e reescreve só a 15 e a 18. `…033_….test.sql` — **50 asserções**, com a regressão do C1 (matrícula recém-chegada ao passo não abre), do M1 (uma recusa abre) e do M2 (taxa por ação).
- `fase2/ob_alert_reconcile_unified.sql` — o reconcile genérico por `source` (motor + warm-up).
- `fase2/ob-engine-alert.index.ts` — edge **v6**: transições + modo de evento (`{"mode":"event"}`) + varredura de retentativa.
- `fase2/warmup-send.index.ts` — v3 (carimba `sent_at` nas falhas).
- `engajamento/012_ob_eng_alerts.sql` — as 3 condições `eng_*`, `posted_at`, a whitelist e claim/unclaim.
- `engajamento/012_ob_eng_alerts.test.sql` — 60 asserções (banco) · `engajamento/ob-engine-alert.unit.test.mjs` — 32 (edge, webhook mockado).
- Reusa views existentes: `ob_sender_health`, `ob_campaign_health` (Fase 1 de métricas) e `ob_eng_health` (engajamento).

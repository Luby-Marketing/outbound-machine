# Review: Task 6.0 - Leitura das respostas aos comentários

**Revisor**: AI Code Reviewer
**Data**: 2026-09-17
**Arquivo da task**: 6_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A tarefa entrega duas migrations aplicadas e iguais aos arquivos, uma edge nova e as suítes:

- **`029`**: template `discord_template_comment` em `br`/`us`, índice dos avisos pendentes, escritor único **v3**
  (agenda na transição `done` de comentário e sete transições de acompanhamento) e a função do cron
  `ob_li_comment_watch(p_batch, p_dry_run)`;
- **`030`**: o cron `ob_li_comment_watch` em `37 * * * *`, com a medição do dreno do `pg_net` no cabeçalho;
- **edge `ob-li-engage` v5**: a ação `watch` (autoria, leitura provada, entrega única no Discord);
- suítes `029` (40), `019` (50), `020` (14), `024` (53), `027` (25), Node 158 e 57 mutantes.

**O que se sustenta, e conferi de forma independente:**

- **Espelho honesto.** `statements` das duas migrations = arquivos, byte a byte. Edge publicada (v5) = `index.ts`,
  byte a byte. Corpos normalizados, atributos e ACL das funções iguais aos declarados.
- **O escritor v3 preserva a máquina de estados.** O diff contra a `024` só acrescenta o bloco (F), a agenda (E), os
  carimbos novos e a truncagem por lista. A truncagem nova é equivalente à antiga, e nenhum chamador vivo passava
  `watch_until`/`next_watch_at` no patch.
- **Entrega única bem feita.** Reivindica antes do POST, desfaz só o que falhou, não reivindica os seguintes. `fetch` com
  `try/catch` e timeout, `allowed_mentions` vazio, render de uma passada e corte sem partir emoji.
- **LGPD.** O texto da resposta não aparece no ledger, nos eventos, nos logs nem no corpo da resposta:
  - li o código;
  - conferi as respostas das duas sondas em `net._http_response`, que só têm ids, booleanos e tamanhos;
  - os logs das funções não têm nada da sonda nem da `watch`.
- **Não é resposta da campanha.** Nenhum leitor, em nenhum schema, conta `li_comment_reply_received`. Todos filtram por
  lista positiva, e o único leitor externo visto nos logs da API em 24 h também.
- **Dry-run = real, inclusive com recarga do balde** (E5), que a suíte não exercita.

**O que ficou é um problema maior e sete menores, nenhum alcançável hoje (ledger vazio, chave desligada).**

- **M1.** A última checagem só é repetida quando a edge **está viva, lê e falha na Unipile**. Nos outros casos ninguém
  lê de novo:
  - o `pg_net` não entrega;
  - a edge está fora do ar;
  - estoura o orçamento de tempo;
  - outro item do lote grita 401/403;
  - dá exceção de banco.

  O ledger fica igual ao de "lido e sem resposta" (E1). A resposta dos últimos dias some sem rastro, e a métrica
  principal do PRD perde a auditoria.

M1 é **pré-requisito da piloto (10.0)** e, no mínimo a parte de observabilidade, da 7.0 (o status mostra as respostas).

### Conferência dos fatos (leituras via MCP; experimentos só em bloco que termina com `raise exception`)

| Fato conferido | Como | Resultado |
|---|---|---|
| Migrations = arquivos | `md5(array_to_string(statements))` × md5 local | ✅ `ob_li_comment_watch_v1` (`20260917133238`) `1c2803fd…` (54.082 bytes); `ob_li_comment_watch_cron_v1` (`20260917135304`) `0ac61576…`. Arquivos LF, 0 CR |
| Funções vivas | `pg_proc` | ✅ escritor `2d472761…`, cron `4b1ad135…` (normalizados); `security definer`, `volatile`, `search_path=public, pg_temp`, ACL `{postgres, service_role}` |
| Edge publicada | `list_edge_functions` + `get_edge_function` salvo em arquivo, comparação de bytes | ✅ v5, 112.384 bytes, `f6c9de00…` = `index.ts` |
| Diff escritor v2 → v3 | `awk` do corpo na `024` e na `029` + `diff` | ✅ máquina de estados intacta; truncagem por `jsonb_object_agg` dos carimbos = a antiga com `jsonb_strip_nulls` (só difere em nulo aninhado dentro de carimbo, que `ultimo_adiamento` já não tem) |
| Chamadores de `watch_until`/`next_watch_at` no patch | `Grep` no repo inteiro | ✅ nenhum (a edge só lê; a `026` não cita) |
| CHECKs do ledger | `pg_constraint` | ✅ comentário `done` exige `comment_id`, texto e idioma; conta `NOT NULL` com FK `RESTRICT` para `li_senders`. Por isso o ramo `not_found` do dry-run é inalcançável |
| `ob_li_reserve_read` × projeção do dry-run | `prosrc` | ✅ mesma fórmula; E5 (0,5 token + 1 min de recarga, 2 checagens) deu dry = real |
| Estado | contagens | ✅ ledger 0; `li_comment_reply_received` 0; chave em 0 campanha; fila do `pg_net` vazia; template `7a9b51ae…` em `br` e `us`; `us` 10 contas (9 ativas), `br` 3 (0 ativas) |
| Cron | `cron.job` + `cron.job_run_details` | ✅ jobid 64, `37 * * * *`, `select public.ob_li_comment_watch(50, false)`, ativo. ⚠️ **nenhuma execução** até 14:35 (criado 13:53). A primeira, às **14:37:00**, saiu `succeeded` em 55 ms (`1 row`), sem chamada à edge e com o ledger vazio — ver m5 |
| Placares | logs do Postgres (`PLACAR`/`ARQUIVO md5`) | ✅ `029` 40/40 às 13:35:31 (`beaa705d…`), `020` 14/14 13:36:19, `019` 50/50 13:38:15, `024` 53/53 13:41:08, `027` 25/25 13:58:54 (depois do cron agendado); md5 dos arquivos locais batem. Primeira aplicação da `029` às 13:29:44 abortou (registrado) |
| Node | `node ob-li-engage.unit.test.mjs` e `node ob-li-engage.mutantes.mjs` | ✅ 158/158 e 57/57 |
| Sondas (LGPD) | forma de `net._http_response` 65251 e 65325, sem ler texto | ✅ só ids, datas, booleanos e tamanhos: `resposta_do_lead {id, date, thread_id_igual_ao_comentario}`, `aviso {tamanho 386, placeholders_crus 0, tem_…}`; v2 `204` em `br` e `us`, 539 caracteres, `template_do_banco true`; 2 leituras Unipile em cada |
| Leitores de `ob_activities` | `pg_proc` + `pg_get_viewdef` em **todos** os schemas; logs da API (`edge_logs`, 24 h) | ✅ todos com lista positiva (`in`/`= any`); `ob_lead_history_v` sem filtro (histórico). Só uma leitura externa pela API (`event_type=in.(enrollment_stopped_reply,reply_rec…)`). Plugin `outbound-campaigns` não lê `ob_activities` |
| Medição do dreno | `function_edge_logs` 24 h, início = fim − `execution_time_ms`, por minuto mod 10 | ✅ `unipile-push` só em :x5 e :x9, `ob-eng-scan-posts` só em :x9, nada de cron em :x6–:x8. As 4 chamadas de `gen-li-copy` em :x6 (16/09 20:36) são `curl` manual |
| **Experimentos do review** | um bloco `do … raise exception` às 14:29 UTC, com mercados, contas, campanha pausada e matrícula `_rv6`; `ob_li_comment_watch` real e dry-run; 0 resíduo | **E1** última checagem despachada e nunca lida = linha idêntica à lida sem resposta; **E2** aviso de conta inativa sai da fila em 3 dias sem marca; **E3** aviso com comentário sumido reserva leitura de novo; **E4** cabeça de fila; **E5** dry = real com recarga |

Resultado bruto dos experimentos (ids encurtados):

```
RUN1 dry =  {avisos 1, checagens 3, candidatas 6, conta_indisponivel 1, sem_token_de_leitura 1, chamadas 2}
RUN1 real = {avisos 1, checagens 3, candidatas 6, conta_indisponivel 1, sem_token_de_leitura 1, chamadas 2}  dry=real? t
fila: [r_gone, r_final, r_ok] | [r_ref1]
E1 r_final: next=null replied=null gone=null payload={"http": 201, "watch_leituras": 1}
E1 lido x nunca lido indistinguiveis? t
E1 depois (dry, mesmo relogio): checagens 0, avisos 1 (r_gone de novo)
E2 3 dias depois (dry): conta_indisponivel 0 | linha: replied=t notified=f encerrado=f
E4 lote 50 (real): {avisos 1, fora_da_janela 49, candidatas 50, checagens 0} | checagem da conta aberta continua devida? t
E4 lote 60 (dry):  {avisos 1, fora_da_janela 50, candidatas 53, checagens 1}
```

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/engajamento/029_ob_li_comment_watch.sql` | ⚠️ Problemas | 5 (M1, m1, m2, m6, m7) |
| `v2/implementacoes/engajamento/030_ob_li_comment_watch_cron.sql` | ✅ OK | 0 (nota em m5) |
| `v2/implementacoes/engajamento/edge-functions/ob-li-engage/index.ts` (ação `watch`) | ⚠️ Problemas | 3 (M1, m1, m3) |
| `v2/implementacoes/engajamento/029_ob_li_comment_watch.test.sql` | ⚠️ Problemas | 1 (m4) |
| `v2/implementacoes/engajamento/ob-li-engage.unit.test.mjs` (119–136, 116a/b, 117b) | ⚠️ Problemas | 1 (m4) |
| `v2/implementacoes/engajamento/ob-li-engage.mutantes.mjs` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/ob-li-engage.watch-bodies.json` | ✅ OK | 0 |
| `019`/`020`/`024`/`027` `.test.sql` (asserções 23, 14, 27, 24) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/README.md` (#151–#156, "Rodar os testes da 6.0") | ⚠️ Problemas | 3 (M1, m2, m5) |
| `v2/implementacoes/engajamento/tasks/prd-comentarios-linkedin/6_task.md` | ⚠️ Problemas | 1 (m5) |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 1 (m5) |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `engajamento/CLAUDE.md`, `techspec.md`, `tasks.md` | ✅ OK | 0 |
| Banco: `ob_li_comment_watch_v1`, `ob_li_comment_watch_cron_v1`; edge `ob-li-engage` v5 | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. A última checagem só se repete quando a edge viva lê e falha. Em qualquer outra falha o acompanhamento termina
sem leitura, e o ledger não distingue isso de "lido, sem resposta".**
`029_ob_li_comment_watch.sql:264-277` (a agenda avança no disparo) e `:279-291` (`watch_retry` só com `next_watch_at`
nulo); `index.ts:1629-1639` (`nao_lido_erro_global`, `orcamento_de_tempo`, `erro`: sem retentativa) e `:1689` (a
única chamada de `retryFinalCheck`); `README.md:2851-2853` (#151).

A decisão 1 troca "leitura provada" por "leitura despachada". Para as checagens do meio, isso é inofensivo: a seguinte
relê a thread inteira. Para a **última**, o próprio #151 diz o custo: "sem isso, uma falha na leitura dos 14 dias
perderia a resposta dos últimos 4". O remédio, porém, só cobre **uma** classe de falha: a Unipile responde sem leitura
provada dentro de uma edge que está rodando (`settleUnreadThread`). Continuam sem nova leitura:

1. o `pg_net` não entrega (timeout, rede, 5xx do gateway, 546 de recurso, erro de boot da edge);
2. a edge publicada quebrada, ou um segredo `LI_PUSH_SECRET` diferente entre o Vault e a env (401 para todas as
   chamadas);
3. `orcamento_de_tempo`: os itens depois de 100 s;
4. `nao_lido_erro_global`: os itens depois de um 401/403 de **outro** item do lote;
5. exceção em `watchOne` (`must()` do PostgREST em `loadWatchContext`, `reply_received` que falha): vira `erro`;
6. o próprio `watch_retry` que falha (só `console.error`).

**E1** reproduz o estado: duas últimas checagens despachadas pelo cron real; uma "lida sem resposta" (a edge não grava
nada nesse caso, `index.ts:1671`) e outra nunca lida. As duas linhas são **idênticas**
(`next=null`, `payload={"http":201,"watch_leituras":1}`), e o dry-run seguinte não as vê em fila nenhuma.

**Cenário:** uma publicação quebrada da edge (ou um `LI_PUSH_SECRET` trocado só de um lado) fica no ar por um dia.
- Todas as checagens desse dia são despachadas, reservam leitura e avançam a agenda.
- Para os comentários cuja leitura dos 14 dias caiu nesse dia, a resposta entre o dia 10 e o 14 nunca é detectada nem
  avisada.
- `watch_leituras` diz que houve leitura.
- A taxa de resposta ao comentário, **métrica principal do PRD**, cai em silêncio, e não há como reconstruir quais
  comentários ficaram sem leitura.

Nenhum alerta existente ou planejado olha a `watch` (ver m7).

Correção sugerida (inverter o padrão só na última checagem, no molde do claim/unclaim do aviso):

```sql
-- watch_dispatched: sem proximo horario, a ultima leitura fica "reivindicada" com retentativa provisoria
when 'watch_dispatched' then
  ...
  else
    select min(v_row.done_at + o) into v_new.next_watch_at
      from unnest(c_watch_offsets) o where v_row.done_at + o > v_now;
    if v_new.next_watch_at is null
       and coalesce((v_payload->>'watch_retentativas')::int, 0) < c_watch_max_retries then
      v_new.next_watch_at := v_now + c_watch_retry_gap;           -- so a leitura provada apaga
      v_payload := v_payload || jsonb_build_object(
        'watch_retentativas', coalesce((v_payload->>'watch_retentativas')::int, 0) + 1);
    end if;
    v_payload := v_payload || jsonb_build_object('watch_despachos', ...);
  end if;

-- nova transicao, chamada pela edge depois de leitura PROVADA sem resposta do lead
when 'watch_read' then
  v_payload := v_payload || jsonb_build_object(
    'watch_leituras_provadas', coalesce((v_payload->>'watch_leituras_provadas')::int, 0) + 1,
    'watch_ultima_leitura_provada', to_jsonb(v_now));
  if not exists (select 1 from unnest(c_watch_offsets) o where v_row.done_at + o > v_now) then
    v_new.next_watch_at := null;                                   -- a ultima foi lida de verdade
  end if;
```

- **Na edge:** `watch_read` depois de `sem_resposta_do_lead`. O `watch_retry` sai, e `reply_received` e `comment_gone`
  já encerram.
- **Nos contadores:** renomear `watch_leituras` para `watch_despachos` (#151, comentário da coluna).
- **Custo:** uma RPC por leitura provada sem resposta.
- **Testes:**
  - na `029`, "última despachada e nunca lida continua devida em +1 h";
  - na Node, `orcamento_de_tempo`, grito de outro item e exceção, cada um com a última checagem;
  - um mutante que apague a retentativa provisória.

**Correção mínima, se a Karime preferir não mexer no escritor agora:**
- a edge chama `retryFinalCheck` também nos ramos `orcamento_de_tempo`, `nao_lido_erro_global` e `erro` (cobre as
  classes 3 a 5);
- registrar no #151 que as classes 1, 2 e 6 perdem a resposta;
- carimbar a leitura provada, para a 7.0 separar "sem resposta" de "não lido".

### 🟢 Problemas Minor

**m1. Aviso pendente: conta inativa perde o aviso em silêncio, e comentário sumido é relido a cada retentativa.**
`029:824-835` (fila a); `029:896-906` (reserva devolve `inactive`); `index.ts:1467-1474` (`watchMode` ignora
`comment_gone_at` no `notify`); `README.md:2912-2918` (#154).

- **E2:** resposta registrada numa conta que depois vira `active=false` (o que se faz justamente quando o LinkedIn
  restringe a conta). O cron conta `conta_indisponivel` por 3 dias e depois a linha sai da fila com
  `replied=t notified=f`, sem carimbo de desistência nem alerta. Uma resposta real do lead nunca chega ao time. O aviso
  não precisa da conta para sair: o caminho "sem o texto" já existe (`REPLY_TEXT_UNAVAILABLE`, teste 136).
- **E3:** resposta registrada e depois `comment_gone`. Enquanto o Discord recusar, cada retentativa **reserva uma
  leitura** e relê uma thread que já se sabe sumida, até 3 dias (~27 leituras úteis por aviso). O texto não será relido
  de qualquer jeito.
- **Rajada no Discord:** as chamadas de todas as contas drenam no mesmo segundo do :37 e postam no mesmo webhook do
  mercado. O limite do Discord por webhook é de poucos pedidos por segundo. Um 429 vira `reply_unclaim` e mais uma
  leitura na hora seguinte.

Correção:

- `notify` com `comment_gone_at` preenchido posta direto, sem ler;
- na fila (a), conta inativa depois de N horas (ou no último ciclo antes dos 3 dias) passa a avisar sem o texto, em vez
  de sumir;
- carimbar `aviso_abandonado` quando a janela de 3 dias vencer;
- espaçar os POSTs ao Discord dentro da edge.

**m2. O lote conta o que não age, e o `LIMIT` vem antes dos filtros: cabeça de fila. Na cota padrão de comentário, a
agenda não cabe em 5 leituras por conta por execução.**
`029:835` e `:847` (`limit $3` antes da janela e do limite por conta); `029:855-858` (`candidatas` conta todo item);
`README.md:2867-2869` (#152).

- **E4:** 49 checagens vencidas antes, numa conta de janela fechada, mais 1 aviso, enchem o lote de 50; a checagem
  devida da conta **aberta** não é lida (`checagens 0`). Com lote 60 ela sai. Na prática: às 12:37 UTC só `br` está
  aberto (9:37 em São Paulo, 8:37 em Nova York), e às 21:37 UTC só `us`. Depois de um fim de semana, as vencidas do
  mercado fechado ocupam o lote do mercado aberto.
- **Capacidade (simulação no scratchpad, uma conta, janela 9–18 seg–sex, cron no :37, agenda da `029`):**

  | comentários/dia útil | leituras por comentário | atraso médio | sem a leitura dos 14 dias (expira) |
  |---|---|---|---|
  | 4 | 7,5 | 7,9 h | 0% |
  | 6 | 7,2 | 11,2 h | 0% |
  | **8** (`daily_comment_cap` padrão) | **5,7** | **30,8 h** | **1,9%** |

  Os avisos pendentes disputam as mesmas 5 vagas. Nada disso está no #152, e a piloto não mede.

Correção:

- filtrar no SQL antes do `LIMIT`: janela da conta, conta ativa e `row_number() over (partition by conta) <= 5`;
- ou contar para o lote só o que reservou, com teto de varredura separado;
- registrar a capacidade no #152 e medir na piloto: atraso de `next_watch_at` e `watch_expired`.

**m3. O orçamento de tempo da `watch` não reserva tempo para a entrega, e um 429 da Unipile não para o lote da conta.**
(PLAUSÍVEL, por leitura de código.) `index.ts:88` e `:1630` (orçamento checado só antes de cada item); `:1482-1491`
(uma leitura pode levar 5 páginas × 20 s); `:1709-1742` (até 5 reivindicações + POSTs de 15 s depois das leituras).

- **Pior caso:** um item começa aos 99 s e leva 100 s, depois vêm 5 avisos de 15 s, e a execução chega a ~280 s. Cabe
  no teto de parede do plano pago da Supabase (400 s), não no do Free (150 s), e não conferi o plano. Onde não couber,
  a execução morre **entre** `reply_claim` e o POST, e o aviso se perde para sempre. É o limite do #82, mais provável
  aqui do que na `ob-engine-alert`, que não lê nada antes de postar. O orçamento de 100 s também deixa de valer como
  garantia: ele é conferido antes de cada item, não durante.
- **429:** um `limite_429` na leitura de um item vira `leitura_nao_provada`, e os itens seguintes da **mesma conta**
  continuam batendo na Unipile.

Correção:

- antes de cada `reply_claim`, exigir `elapsedMs + DISCORD_TIMEOUT_MS` dentro de um teto; sem folga, deixar o aviso
  pendente (a retentativa relê);
- tratar 429 como "para o lote desta conta", sem grito global.

**m4. Testes que passam por um motivo mais estreito que o título, e lacunas.**

- **Asserção 30 da `029`** (`:415-432`): o regex `event_type\s*(not\s+)?(like|ilike|similar|~)` só pega padrão logo
  depois do nome. Ficam de fora:
  - `<>`, `!=` e `not in` (uma lista negativa conta o evento novo);
  - padrão sobre expressão (`lower(event_type) like`, `split_part(event_type, …)`, `right(event_type, 8)`);
  - funções fora de `public`;
  - leitores pela API.

  A conclusão vale hoje (conferi em todos os schemas e nos logs da API), mas a asserção não pegaria um leitor novo com
  lista negativa. Melhor inverter: todo leitor de `ob_activities` usa lista positiva ou está numa lista de exceções
  nomeada (`ob_lead_history_v`).
- **Bloco G, `watch_so_terceiros`:** zero chamadas, então passa por construção.
- **Asserções 17 e 19:** toda conta sintética tem `read_tokens_refilled_at = now()`, então o termo de recarga da projeção
  nunca é exercitado. O E5 mostra que ele está certo; falta a asserção.
- **A 19 compara contadores globais.** Com linhas reais no ledger, uma linha travada por uma escrita concorrente da edge
  é pulada no real (`skip locked`) e contada no dry-run: a asserção fica instável depois da piloto.
- **Cabeçalho da `029`** (`:16-19`): manda evitar só o minuto 37. Com linhas reais, o modo real chama
  `ob_li_reserve_read` nas contas **reais** e segura o `UPDATE` de `li_senders` até o rollback, e a reserva do
  `ob_tick_linkedin` (:x5) e do `ob_eng_tick` (:x9) espera. A suíte rodou às 13:35:31, no minuto do tick. Inofensivo
  hoje (ledger vazio).
- **Sem teste:**
  - `secret_ausente` e `secret_lookup_failed` ("nenhuma reserva antes do segredo");
  - trava consultiva;
  - `nao_devida`;
  - na Node: `orcamento_de_tempo`, grito de outro item com a última checagem, `erro`, e `notify` com comentário sumido e
    Discord falhando.
- **Mutantes:** não há runner de mutantes para a `029` (o padrão M0 + mutantes da `026`). Mutantes que as asserções
  atuais não matam: tirar a checagem do segredo antes da reserva, tirar a trava consultiva, tirar o termo de recarga do
  dry-run.

**m5. Docs que afirmam mais do que o banco mostra.**

- **`6_task.md:115`:** "cron agendado, com execuções `succeeded`" foi marcado `[x]` antes de haver execução. O job 64
  foi criado às 13:53 e `cron.job_run_details` estava vazio até 14:35. A primeira execução (14:37:00, `succeeded`,
  55 ms) foi conferida por este review; falta registrá-la no `6_task.md`. Com o ledger vazio, ela prova só que a função
  roda pelo cron, e não o caminho com leitura.
- **`INDEX.md:307`:** "**Inerte enquanto a chave estiver desligada:** quem a chama é o `ob_li_engage_step`". Desde a 6.0
  o cron chama a edge **sem olhar a chave** (decisão 3). Depois que a piloto ligar e desligar a chave, a edge continua
  lendo e postando no Discord.
- **`INDEX.md:78`:** ainda diz "Edge publicada (v4) … só o `ob_li_engage_step` a chama" e não lista a 6.0 entre as
  concluídas.
- **#151 e comentário de `next_watch_at`:** "cada uma soma `payload.watch_leituras`" chama de leitura o que é
  **despacho** (E1).
- **#152:** "dry-run e real dão os mesmos contadores no mesmo retrato". Vale só sem linha travada por outra transação. E
  o dry-run não confere o segredo nem a trava, então o "ver o que ele faria agora" do runbook mostra chamadas mesmo com o
  `LI_PUSH_SECRET` ausente no Vault.
- **`030:18`:** "nenhuma chamada a edge de LinkedIn entre :x5:12 e :x9:00" vale para o tráfego **de cron**. Nos logs há
  `gen-li-copy` às 20:36:12–21 de 16/09, por `curl` manual. Trocar para "de cron".

**m6. Decisão não registrada: o acompanhamento ignora opt-out.**
`029:754-756` (não olha status nem chave). O PRD trata opt-out como "duro, no lead" (linha 89). Se o lead pedir "não
contatar" depois do comentário, a `watch` continua lendo a thread dele e **postando o texto da resposta** no Discord por
até 14 dias.

Ler não é contato, e a decisão 3 pode valer aqui também. Mas é tratamento de dado pessoal de quem pediu parada, e a
regra de minimização do PRD (linha 154) pede que isso seja uma decisão escrita da Karime, não um efeito colateral.
Correção: registrar em `tasks.md` e no #152. Se a decisão for parar, `ob_lead_opt_out(array[lead])` na fila (b) encerra
com `watch_expired` e um motivo.

**m7. As falhas do acompanhamento não chegam a ninguém.**
`029:810-813` (`ok:false` com `raise warning`: o job fica `succeeded`); `index.ts:1643-1647` (502 só em
`net._http_response`); runbook (`ALERTAS-MOTOR-RUNBOOK.md:168-176`, só uma consulta manual dos avisos pendentes).
Nenhuma condição de `ob_engine_alerts`, nem as planejadas na 8.0 (`li_engage_error`, `li_comment_uncertain`), olha:

- a `watch` respondendo 502;
- o segredo ausente;
- aviso pendente há mais de uma hora;
- última checagem despachada sem leitura provada (M1).

É a lição do CLAUDE.md sobre falha transitória que vira diagnóstico errado, agora sem diagnóstico nenhum. Correção:
levar à 8.0 uma condição `li_comment_watch` com esses quatro sinais, que saem das tabelas atuais mais o carimbo da
correção do M1.

## ✅ Destaques Positivos

- **Espelho exato e guarda completa.**
  - A guarda aceita só o md5 normalizado da v2 ou da v3 e confere atributos (`prosecdef`, volatilidade,
    `search_path`, retorno).
  - A prova roda depois dos grants e confere ACL, md5 das duas funções e template.
  - A primeira aplicação abortou no `unknown || "char"` sem mudar nada, e isso está registrado.
- **O escritor continua único, e a agenda é dele.** `watch_until`/`next_watch_at` saíram do patch com mensagem
  própria. As sete transições aceitam só as chaves que precisam: o texto da resposta não entra nem por engano
  (asserção 12). O horário da resposta fica entre `done_at` e agora. Todo "não se aplica" é no-op com motivo.
- **Entrega única melhor que o molde.**
  - Reivindica antes, desfaz só o que falhou e não reivindica os seguintes.
  - `fetch` com `try/catch` e `AbortSignal.timeout`.
  - `allowed_mentions: {parse: []}`, que o padrão das respostas não tem.
  - Render de uma passada (um `{campaign}` escrito pelo lead não vira placeholder).
  - Corte final em 1990 sem partir emoji; o mutante que escapou virou teste.
- **LGPD levada a sério e provada.** O texto só existe em memória e no POST. A suíte Node procura o marcador em
  escritas, banco falso, logs e corpo da resposta. As sondas devolveram só ids, booleanos e tamanhos, o que conferi em
  `net._http_response`.
- **Leitura provada, com a mesma regra da pré-conferência.**
  - Todas as páginas até `cursor` nulo, com `200` e `items` em array, e "não provada" nunca vira "sem resposta".
  - Terceiro e a própria conta ficam de fora, e lead = conta não conta.
  - Com várias respostas, vale a registrada e, sem ela, a primeira pela data e depois pelo id.
- **Dry-run honesto e acumulado por conta.** Corrige o que o #149 deixou na 5.0. O E5 mostra que a projeção bate com o
  `ob_li_reserve_read` inclusive com recarga.
- **Segredo antes de qualquer reserva, com `secret_ausente` separado de `secret_lookup_failed:<sqlstate>`, e trava
  consultiva** contra duas execuções.
- **Medição do dreno com dado, não com a lição antiga.** Conferi nos logs: tráfego de cron para edges de LinkedIn só
  em :x5 e :x9. O cabeçalho da `030` também avisa que a medida precisa se repetir na piloto.
- **Suítes que atravessam o caminho real.**
  - A `029` roda o cron real numa transação desfeita.
  - A id enfileirada alimenta o escritor com os corpos **capturados** da edge (#108), e o bloco G reexecuta os seis
    cenários.
  - A Node 117b amarra o JSON embutido ao capturado.
  - A `027` reprova um segundo cron que chegue à edge.
- **Sondas de trechos verbatim**, provados como substring do `index.ts` v5, com guarda que só deixava GET na Unipile e
  POST nos dois webhooks lidos do banco, e o aviso real só depois da autorização registrada.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do subsistema (guarda + prova dentro da migration, comentários pt-BR sem acento, blindagem #117, escritor único #16, espelho arquivo = banco) | ✅ |
| plpgsql/Postgres (travas, `skip locked`, trava consultiva, dry-run) | ⚠️ (m2 lote e `LIMIT` antes do filtro) |
| Agenda e retentativas × RF-39 | ⚠️ (M1 última checagem sem prova de leitura) |
| Contratos #35, #55, #61, #82, #91, #92, #95, #108, #117 | ✅ (#82 com o limite agravado em m3) |
| Observabilidade (eventos, alertas, runbook) | ⚠️ (M1, m7) |
| REST/HTTP (Unipile, Discord, `pg_net`, `x-li-secret`) | ⚠️ (m1 rajada no webhook; m3 orçamento e 429) |
| LGPD | ✅ (m6 decisão de opt-out a registrar) |
| React | N/A |
| Testes (md5 do arquivo, corpos capturados, Node, mutantes) | ⚠️ (m4) |
| Documentação (README #151–#156, `6_task.md`, `INDEX.md`) | ⚠️ (m5) |

## Recomendações

1. **M1 (antes da piloto; observabilidade antes da 7.0).** Última checagem com retentativa provisória e transição
   `watch_read` para a leitura provada. Renomear `watch_leituras` para `watch_despachos`. Testes na `029` e na Node, e
   um mutante. Se a Karime preferir o caminho mínimo: `retryFinalCheck` nos três ramos da edge, o carimbo da leitura
   provada e o registro das classes que perdem a resposta.
2. **m7 (escopo da 8.0).** Condição `li_comment_watch` no detector: 502 da `watch`, segredo ausente, aviso pendente
   > 1 h e última checagem sem prova.
3. **m1 e m2.**
   - Aviso sem leitura quando o comentário sumiu ou a conta caiu.
   - Carimbo de aviso abandonado.
   - Filtro de janela, conta ativa e limite por conta antes do `LIMIT`.
   - Capacidade registrada no #152 e medida na piloto.
4. **m3.** Folga de tempo antes de cada `reply_claim`; 429 para o lote da conta.
5. **m6.** Decisão escrita sobre opt-out durante o acompanhamento.
6. **m4.** Asserção 30 invertida (lista positiva ou exceção nomeada); recarga nas 17/19; testes dos ramos sem
   cobertura; cabeçalho da `029` com os minutos :x5/:x9; runner de mutantes da `029`.
7. **m5.** `6_task.md:115` com a execução de 14:37:00; `INDEX.md:78` e `:307`; #151, #152 e `030:18`.

Nenhum desses passos exige janela de manutenção: o ledger está vazio e a chave está desligada em toda campanha.

## Veredito

**APROVADO COM OBSERVAÇÕES**, com **M1 como pré-requisito da piloto (10.0)**.

O objetivo da tarefa foi cumprido e provado de forma independente:

- banco e edge iguais aos arquivos;
- escritor v3 sem regressão na máquina de estados;
- resposta de terceiro ignorada e resposta do lead registrada só com ids e horário;
- aviso com entrega única e o texto fora de qualquer persistência;
- nenhum leitor tratando a resposta ao comentário como resposta da campanha;
- dry-run igual ao real;
- suítes rodadas dos arquivos, com os placares nos logs do Postgres.

O problema maior é de **garantia de leitura**, não de segurança do ato público nem de LGPD. A agenda avança no disparo,
e só uma das seis formas de a última leitura não acontecer ganha retentativa. Na piloto, uma edge fora do ar no dia
errado apagaria respostas reais sem deixar rastro, justamente na métrica que a piloto existe para medir.

Próximo passo: decidir com a Karime entre a correção completa e a mínima do M1, e registrar m6. Levar m7 ao escopo da
8.0. Corrigir os docs de m5.

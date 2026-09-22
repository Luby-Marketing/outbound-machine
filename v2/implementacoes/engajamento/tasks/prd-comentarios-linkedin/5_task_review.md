# Review: Task 5.0 - Passo na cadência: `ob_li_engage_step`, ramo do `ob_tick` e `ob_campaign_health`

**Revisor**: AI Code Reviewer
**Data**: 2026-09-17
**Arquivo da task**: 5_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A tarefa entrega três migrations aplicadas e iguais aos arquivos:

- **`026`**: a máquina de estados `ob_li_engage_step` e os calendários da conta (`ob_li_next_window_open`,
  `ob_li_business_days_after`);
- **`027`**: o patch do ramo de engajamento do `ob_tick`, com âncora que aborta e prova dentro da migration;
- **`028`**: `ob_campaign_health.last_dispatch_at` passando a contar os três passos concluídos.

Vêm junto seis suítes (`026`, mutantes, `027`, paridade, `028` e três asserções reescritas em `019`/`024`/`020`) e os
contratos #143–#150.

**O que se sustenta, e conferi de forma independente:**

- **Produção idêntica.** O corpo fora do ramo é byte a byte o de antes. A prova por "trocar o ramo novo de volta dá o md5
  bruto `a81f149a…`" é exata: o `pg_get_functiondef` preserva o `prosrc`, e a troca é única. A chave está `false` nas 32
  campanhas e nenhuma sequência tem passo de engajamento. Os crons rodaram sem erro com o corpo novo, e nenhuma matrícula
  foi para `error` desde o patch.
- **RF-27, comentário nunca repetido.** O desvio "`queued` nunca vira `uncertain`" está bem justificado. Li a edge: ela
  só chama o provedor depois de reivindicar a linha (`queued → in_flight`). E só devolve para `queued` antes do provedor,
  ou com uma recusa (429, 401/403, 4xx desconhecido), que a pré-conferência provada cobre no próximo POST. Dois disparos
  da mesma linha se resolvem na reivindicação.
- **RF-21, teto e conta.** Cada disparo reserva antes, e a edge nunca age sem uma linha disparada e reivindicada. Então
  os atos no provedor nunca passam das reservas, e a conta é sempre a da matrícula.
- **Dry-run sem escrita e sem `pg_net`.** As projeções das reservas batem com o corpo real de `ob_li_reserve_read` e de
  `ob_li_reserve_engagement`, lidos no banco.
- **A view não regride:** é igual linha a linha para as 32 campanhas.

**O que ficou são dois problemas maiores, nenhum alcançável hoje (chave desligada), e oito menores.**

- **M1.** Uma visita que termina `failed` não encerra o passo. O tick cria outra linha de visita, e o ciclo não
  acaba (experimento E1). Com o 4xx de `type` desconhecido, isso trava as visitas da conta um dia sim, outro também.
- **M2.** Um preparo que devolve no-op (conta indisponível na leitura, barreira de IA fora, balde de leitura vazio) não
  deixa rastro. O passo gira para sempre sem desistência, e nenhum detector vê. O `campaign_starved` exige fila parada há
  3 h, e o tick reagenda a matrícula a cada 2–10 min.

M1 é **pré-requisito da piloto (10.0)**. M2 pede uma decisão registrada antes da 8.0.

### Conferência dos fatos (leituras via MCP; experimentos só em bloco que termina com `raise exception`)

| Fato conferido | Como | Resultado |
|---|---|---|
| Migrations = arquivos | `md5(array_to_string(statements))` × `md5sum` local | ✅ `9ade4052…` (33.988 bytes), `fe9a33c7…` (14.389), `b675062c…` (6.557). Arquivos em LF e ASCII puro |
| `ob_tick` vivo | `prosrc` inteiro salvo no scratchpad e lido das linhas 1 a 930 | ✅ bruto `c2445bab…`, normalizado `aab0265b…`, 53.370 caracteres, 0 CR; `search_path=public`, `volatile`, ACL `{postgres=X, service_role=X}` |
| Fora do ramo, byte a byte | leitura da `027` (guarda, `execute replace(pg_get_functiondef…)`, prova por troca reversa) | ✅ a troca é única e o `prosrc` é preservado, então "revertido = `a81f149a…`" prova o corpo exato de antes (47.699 caracteres, o mesmo da `prd-fila-justa-tick`) |
| Funções da `026` | `pg_proc` | ✅ `security definer`, `search_path=public, pg_temp`, `EXECUTE` só para `service_role`; `stable`/`stable`/`volatile` |
| View | `pg_get_viewdef` + `relacl` + seção 2 de `fase2/ob_metrics_health_views.sql` | ✅ `1baf6c76…`; o `REVOKE`/`GRANT` é o mesmo da definição de antes |
| Estado | contagens diretas | ✅ 32 campanhas, 0 com a chave; 0 passo de engajamento; último `ob_steps.created_at` = 2026-09-15 12:48:25; ledger, uso, fila da `ob-li-engage` e eventos de engajamento vazios; 0 resíduo `_t2*`/`_rv5` |
| Crons depois do patch | `cron.job_run_details` | ✅ `ob_tick_linkedin` às 01:25 (0,45 s), 01:35 (0,30 s), 01:45 (0,55 s) e 01:55 (0,39 s), todos `succeeded`; 18 `ob_tick_email` `succeeded` desde 01:22; **0 matrícula em `error`** desde 01:22 |
| Placares | logs do Postgres (`ARQUIVO md5`/`PLACAR`) | ✅ `026` 47/47 (22:00:36), `020` 13/13 (22:22:31), paridade 5/7 (01:25:58, md5 `a1af0c63…`, versão anterior) e 7/7 (01:27:59, `dd78738c…`), `027` 24/24 (01:32:30), `028` 9/9 (01:33:26), `019` 50/50, `024` 52/52 e `campaign_starved` 14/14. Ensaios: `027` 22:11:57, `028` 22:17:55, paridade 22:21:25; o `unknown \|\| "char"` aparece às 22:09:03 |
| md5 dos arquivos de suíte | `md5sum` local × `5_task.md` | ✅ os oito batem |
| Mutantes | log das 22:26:54 | ✅ 8 abaixo de 47/47 (M5 derruba a suíte com `transicao invalida ready -> in_flight`). ⚠️ a coluna "falharam" saiu `-` nos oito (m6) |
| Fixtures = corpos da edge | patches inline da `026`/`027` × `ob-li-engage.ledger-bodies.json` | ✅ iguais (`visit_done`, `like_done`, `comment_done`, `like_conta_indisponivel`, `comment_timeout_uncertain`, …) |
| Projeções do dry-run | `prosrc` de `ob_li_reserve_read` e corpo da `019` | ✅ mesma regra; só divergiriam com `active` ou teto nulo, e as colunas são `NOT NULL` |
| `ob_lead_opt_out` | `pg_proc` | ✅ SQL `stable`, só leitura |
| Edge `ob-li-engage` | `index.ts` (execução, `deferForAccount`, `prepare`, `readFailure`) + `list_edge_functions` | ✅ publicada **v4**; age só depois de `claimRow`. ⚠️ visita com 4xx desconhecido 2× → `failed` (M1); preparo sem ledger no no-op (M2) |
| Detector | trecho das condições 8 e 14 de `ob_engine_alerts` | ✅ `campaign_stale` só abre com `stale_gt_26h`; ⚠️ `campaign_starved` exige `overdue_15m > 0` e `next_run_soonest < now()-3h` (M2, m5) |
| FKs para a matrícula | `pg_constraint` | ⚠️ `ob_activities.enrollment_id` e `ob_li_engagements.enrollment_id` → `ob_enrollments` (m1) |
| **Experimentos do review** | um bloco `do … raise exception` com mercado, contas, campanha pausada e matrículas `_rv5`, por volta de 01:55 UTC; sem `ob_tick`, 0 resíduo depois | **E1** visita que falhou redispara com linha nova; **E2** opt-out deixa comentário `in_flight` órfão; **E3** devolução transitória queima o teto de comentário (abaixo) |

Resultado bruto dos experimentos:

```
E1 visita: chamadas=dispatched/dispatched/dispatched linhas=2 status=queued,failed:li_engage:422_desconhecido next_step_ainda_visita=t reservas_visita=3
E2 opt-out: chamadas=dispatched/skipped linha=in_flight matricula_next=end status_matricula=active
E3 teto 2: chamadas=dispatched/dispatched/skipped_cap linhas_comentario=1 reserved_count=2 status=queued attempts=4
```

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/engajamento/026_ob_li_engage_step.sql` | ⚠️ Problemas | 5 (M1, M2, m1, m2, m3) |
| `v2/implementacoes/engajamento/026_ob_li_engage_step.test.sql` | ⚠️ Problemas | 1 (m6: caminhos de corrida e visita `failed` sem teste) |
| `v2/implementacoes/engajamento/026_ob_li_engage_step.mutantes.py` | ⚠️ Problemas | 1 (m6) |
| `v2/implementacoes/engajamento/027_ob_tick_ramo_engajamento.sql` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/027_ob_tick_ramo_engajamento.test.sql` | ⚠️ Problemas | 1 (m6: asserção 13 não separa a precedência do idioma) |
| `v2/implementacoes/engajamento/027_ob_tick_ramo_engajamento.paridade.test.sql` | ⚠️ Problemas | 2 (m4, m8) |
| `v2/implementacoes/engajamento/028_ob_campaign_health_engajamento.sql` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/028_ob_campaign_health_engajamento.test.sql` | ⚠️ Problemas | 1 (m5) |
| `v2/implementacoes/engajamento/019_ob_li_engagement_funcoes.test.sql` (asserção 43) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/024_ob_li_engage_adiamento.test.sql` (asserção 23) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/020_ob_li_funcoes_blindagem.test.sql` (asserção 13) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/README.md` (#143–#150, "Rodar os testes da 5.0") | ⚠️ Problemas | 3 (m2, m3, m5) |
| `v2/implementacoes/engajamento/tasks/prd-comentarios-linkedin/5_task.md` | ⚠️ Problemas | 2 (m2, m4) |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 1 (m7) |
| `v2/implementacoes/engajamento/CLAUDE.md`, `tasks.md`, notas em `fase2/ob_metrics_health_views.sql` e `motor/ob_engine_alerts_campanha_parada.sql` | ✅ OK | 0 |
| Banco: `ob_li_engage_step_v1`, `ob_tick_ramo_engajamento_v1`, `ob_campaign_health_engajamento_v1` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. Visita `failed` não encerra o passo: o tick cria outra linha de visita, e o ciclo não acaba.**
`026_ob_li_engage_step.sql:335-360` (só `done` e `skipped` encerram) e `:447-450` (sem linha aberta, visita vira
`visit_new`).

Para curtida e comentário, uma linha `failed` é "post tentado": o `prepare` da edge conta até 3 e pula
(`index.ts:1420-1423`). A visita não tem post nem contador, e o índice de vaga da visita não cobre `failed`. A edge grava
visita `failed` num caso: **4xx de `type` desconhecido pela segunda vez** na mesma linha (`index.ts:400-402` e
`:1098-1108`, decisões 5 e 6). É o caso do limite de perfil, que a techspec reconhece nunca ter sido observado, e de um
identificador que a Unipile recusa com 400/422.

**E1** reproduz o ciclo com os patches reais da edge:

1. visita disparada;
2. 1º 4xx → `requeue` com `adiamento` `422_desconhecido` e trava do dia;
3. no dia seguinte, redisparo;
4. 2º 4xx → `failed`;
5. o tick seguinte devolve `dispatched` de novo, com uma **linha nova** `queued`.

Ao fim, a matrícula continua na visita e há 3 reservas de visita.

**Cenário de falha em produção:**

- **Dia N:** a linha 1 leva o 1º 4xx → requeue e trava das **visitas da conta inteira** pelo resto do dia.
- **Dia N+1:** a linha 1 leva o 2º 4xx → `failed`, sem trava. Cinco minutos depois, a linha 2 reserva, dispara, leva o
  1º 4xx e trava a conta de novo.
- **Dali em diante:** o padrão se repete todo dia, para sempre.

A desistência da decisão 4 nunca chega, porque ela conta por linha e cada linha vive menos de 3 dias úteis. O efeito:

- **uma matrícula presa** na visita, sem chegar ao convite ou à mensagem seguintes;
- **as visitas de todas as outras matrículas da conta** travadas quase o dia todo;
- **um alerta por dia:** a 8.0, como especificada, abre alerta na primeira ocorrência de cada linha.

Com o limite de perfil de verdade, isso vale para toda matrícula da conta.

Correção: tratar visita `failed` como terminal para o passo, logo depois do bloco `skipped`. A visita não tem "próximo
post".

```sql
select * into v_row from public.ob_li_engagements e
 where e.enrollment_id = p_enr.id and e.step_id = p_step.id
   and e.action = 'visit' and e.status = 'failed'
 order by e.updated_at desc limit 1;
if found then
  if not v_dry then
    perform public.ob_skip_step(p_enr.id, p_step.id, coalesce(v_row.reason, 'li_engage:visita_falhou'));
  end if;
  return 'skipped';
end if;
```

Faltam também:

- a asserção com o corpo real (capturar `visit_4xx_desconhecido_duas_vezes` em `ob-li-engage.ledger-bodies.json`);
- um mutante que remova o bloco;
- uma linha no #144 (tabela, entre as linhas 3 e 4).

A decisão entre pular na primeira `failed` e permitir N linhas é da Karime. O que não pode ficar é sem limite.

**M2. Preparo em no-op não tem desistência nem rastro, e nenhum detector vê o passo girando.**
`026_ob_li_engage_step.sql:203-205` e `:636-637`; edge `index.ts:1488-1497` (`readFailure`) e `:1549-1553` (barreira
indisponível); `README.md:2744-2745` e `5_task.md:213-215` (limite registrado).

O limite está registrado ("tenta de novo a cada 10 min sem prazo; o custo fica limitado pelo balde de leitura;
candidato a alerta na 8.0"). O registro, porém, subestima o efeito em três pontos.

1. **É justamente o caminho comum do problema que a decisão 4 quis fechar.** Curtida e comentário começam sem linha. Com
   a conta desconectada, o `lookup` ou a listagem devolvem `account_unavailable`, e o `prepare` sai em no-op antes de
   existir `ready`. A desistência por 3 dias úteis só alcança a janela estreita entre o `ready` e a execução. A frase do
   requisito ("sem esse limite, uma conta desconectada deixa a matrícula parada indefinidamente") continua verdadeira
   para esses dois passos.
2. **Nenhum detector de hoje, nem a 8.0 como especificada, enxerga o giro.**
   - O `campaign_starved` exige `overdue_15m > 0` e `next_run_soonest < now() - 3h`. O tick reagenda a matrícula a cada
     2, 10 ou 15 min, então a fila nunca envelhece 3 h.
   - O `campaign_stale` só abre com `stale_gt_26h`: uma campanha que nunca concluiu passo fica `never_dispatched` e não
     abre nunca.
   - O `eng_account_down` olha só alvos de rotina v1.
   - O `li_engage_error` da 8.0 conta `li_engage_failed` e `li_engage_deferred`, e o no-op não grava nenhum dos dois.

   **Cenário:** a chave do OpenRouter perde crédito na piloto. Todo preparo de curtida e comentário devolve
   `barreira_indisponivel` (só `console.warn`), a campanha para em silêncio, e nada abre no Discord.
3. **O controle positivo da `028`** (asserção 06) usa `next_run_at = now() - 4h`, um estado que matrícula de engajamento
   não atinge com o tick rodando (m5). O teste prova que o detector lê a view, mas não que ele pegaria esse tipo de
   parada.

Correção: registrar no `tasks.md` uma decisão da Karime antes da 8.0, com prazo e dono. Três caminhos baratos:

- **(a)** A 8.0 ganha uma condição "passo de engajamento sem progresso": matrícula ativa, chave ligada, dentro da janela
  da conta, `next_step_id` de engajamento, e nenhuma linha do ledger criada ou atualizada para (matrícula, passo) em X h.
  Isso sai só das tabelas atuais.
- **(b)** O tick grava, uma vez por passo, um evento `li_engage_prepare_started` (#130 atualizado), e a desistência de 3
  dias úteis passa a contar dele quando não há linha.
- **(c)** O `prepare` com no-op de conta ou barreira passa a devolver um `requeue` sem linha, via evento. Isso mexe no
  escritor e custa mais.

Em qualquer caso:

- o #150 deve dizer, com todas as letras, que a matrícula fica parada sem alerta;
- a 8.0 precisa de um teste com o fixture alcançável: matrícula reagendada pelo tick, não `next_run_at` de 4 h atrás.

### 🟢 Problemas Minor

**m1. Ordem de travas invertida entre o tick e a edge: um deadlock raro manda a matrícula para `error`.** (PLAUSÍVEL,
por leitura de código; não reproduzível numa sessão só.)
Envolve três trechos:

- o laço do `ob_tick`, com `FOR UPDATE OF e SKIP LOCKED` (linha 137 do corpo vivo);
- a `026`, que depois do prelúdio trava as linhas do passo (`026:295-299`);
- o escritor da `024`, que trava a linha (`:278`) e só depois insere em `ob_activities` (`:474-488`, `:494-513`). A FK
  `ob_activities.enrollment_id` pede `FOR KEY SHARE` na matrícula.

**Cenário:**

1. A edge grava `done`, `failed`, `uncertain` ou `requeue` com adiamento numa linha X da matrícula E: trava X.
2. No mesmo instante, um tick pega E (`FOR UPDATE`) e pede X: espera a edge.
3. A edge pede `KEY SHARE` em E: espera o tick.

O detector de deadlock costuma abortar quem esperou primeiro, que é o tick. O `EXCEPTION WHEN OTHERS` do laço grava
`status='error'`, `error_reason='deadlock detected'` e `next_run_at=NULL`, e a matrícula para até alguém mexer à mão.
Exige que E esteja devida enquanto a edge escreve, o que com `+5 min` e ticks de 10 em 10 min só acontece com o `pg_net`
atrasado alguns minutos. O mesmo vale com a linha de `li_sender_engagement_usage` que o tick trava na primeira reserva da
conta. Correção barata, que remove a espera e com ela o ciclo:

```sql
if not v_dry then
  begin
    perform 1 from public.ob_li_engagements e
     where e.enrollment_id = p_enr.id and e.step_id = p_step.id
       for update nowait;
  exception when lock_not_available then
    update public.ob_enrollments set next_run_at = v_now + c_poll where id = p_enr.id;
    return 'waiting';
  end;
end if;
```

O comentário "a reivindicação da edge espera o tick terminar" continua valendo.

**m2. O opt-out deixa um comentário `in_flight` órfão, fora da lista de limites.**
`026:301-333`; `README.md:2746-2747`; `5_task.md:216-217`.

**E2:** um comentário `ready` é disparado, a edge o reivindica (`in_flight`), e o lead pede para parar. O tick seguinte
devolve `skipped`, e a matrícula vai para o passo seguinte (`end`) com a linha ainda `in_flight`.

Só o próprio passo transforma `in_flight` velho em `uncertain`. Depois do pulo ninguém mais olha a linha, e o
`li_comment_uncertain` planejado para a 8.0 não a enxerga. Se a edge morreu depois do POST, um comentário possivelmente
publicado fica sem `done`, sem `uncertain` e sem entrar na lista de remoção do RF-41. O mesmo vale quando a matrícula sai
por resposta (`parar ao responder`).

Correção:

- acrescentar ao #150 e ao `5_task.md` "comentário `in_flight` órfão";
- a 8.0 olhar `in_flight` velho sem matrícula no passo.

De passagem, o registro atual cita "pausa" como causa de órfão. Pausar não tira a matrícula do passo: o `reconcile`
volta na reativação, e só o alerta de 1 h dispara no meio.

**m3. Linha devolvida sem ato no provedor gasta uma cota nova a cada redisparo.**
`026:626-634` (redisparo `row`) e `:565-567` (reserva); `README.md:2687` (#145 diz "com nova reserva", sem o custo).

**E3:** teto de comentário 2. Um comentário pronto é disparado; a edge devolve por leitura transitória (`requeue` com
`li_engage:transitorio:http_500`, sem adiamento), duas vezes. O terceiro tick devolve `skipped_cap`:
`reserved_count=2`, uma linha só, nada publicado e `attempts=4`.

A conta de `greatest(ledger, reservas)` conta a linha uma vez no ledger, mas cada redisparo soma uma reserva. Uma
listagem de comentários instável (5xx) come os 8 comentários do dia sem publicar nenhum. O mesmo vale para a curtida e
para a devolução por reconferência antes do POST. É coerente com "a reserva não volta" (#67), mas a edge **sabe** que
nada saiu nesses casos: devolveu antes do provedor.

Correção, com decisão da Karime:

- **ou** registrar o custo no #145 e no #150;
- **ou** não reservar de novo quando a linha devolvida não tem `adiamento` e já foi reservada no mesmo dia da conta.

O ritmo não sofre, porque nenhum ato saiu. Vale também explicar que `attempts` soma os `requeue` do tick e os da edge,
então não é número de tentativas no provedor.

**m4. A asserção 07 da paridade não consegue falhar, e o `5_task.md` marca `[x]` num item cujo fato é o oposto.**
`027_ob_tick_ramo_engajamento.paridade.test.sql:202-209`; `5_task.md:117-118` e `:230`.

- **Primeira parte:** `v_lote` é "fila real + 10", medida no mesmo retrato `repeatable read`. Então
  `processed antes = v_lote - 10` vale por construção.
- **Terceira parte:** `least(cron_depois,100) - least(cron_antes,100) <= 10` é sempre verdadeira, porque só entram 10
  matrículas.
- **O que sobra de teste:** "as 10 da piloto entram no lote".

O nome ("sem tirar vaga das reais") e o item da tarefa ("sem tirar vaga das campanhas reais", marcado `[x]`) afirmam o
que o próprio registro desmente: no lote 100 do cron, a piloto toma 10 vagas (#150). A decisão de trocar a meta por um
limite registrado é razoável, mas tem de aparecer como troca. Correção:

- renomear a 07 para "registra quantas vagas do lote do cron a piloto ocupa", ou fazê-la afirmar o número medido;
- no `5_task.md`, `[~]` ou uma nota "virou limite registrado (#150)".

**m5. A view passa a mascarar convite e mensagem parados em cadência mista, e o controle positivo da `028` usa um
estado inalcançável.**
`028_ob_campaign_health_engajamento.sql:72-73`; `028_ob_campaign_health_engajamento.test.sql:145-151` e `:161-176`;
`README.md:2719-2730`.

O `last_dispatch_at` é por campanha. Numa cadência "visitar → convidar → mensagem", visitas de leads novos mantêm o
`last_dispatch_at` fresco enquanto o convite está quebrado (unipile-push falhando, cota semanal). Com isso,
`campaign_stale` e `campaign_starved` deixam de abrir. A asserção 08 **consagra** isso ("convite há 30h e visita há 1h
não abre"). Pode ser a decisão certa, mas é uma troca, e o #148 não a nomeia. A asserção 06 prova o `campaign_starved`
com `next_run_at` de 4 h atrás, que o tick nunca deixa uma matrícula de engajamento atingir (M2). Correção:

- registrar a troca no #148, com o exemplo da cadência mista;
- levar à 8.0 uma sentinela por tipo de envio;
- anotar na 06 que o fixture é de fila sem tick, não de passo girando.

**m6. Lacunas nas suítes e nos mutantes.**

- **Diagnóstico dos mutantes quebrado.** O log das 22:26:54 mostra `falharam: -` nos oito mutantes
  (`026_ob_li_engage_step.mutantes.py:86-88`), então o registro não diz **qual** asserção matou cada um. "8/8" prova só
  placar abaixo de 47. O M5 morreu por transição inválida, não pela asserção 46.
- **Caminhos sem teste na `026`:**
  - visita `failed` (M1);
  - os dois `exception when unique_violation` de corrida (`026:603-607` e `:616-623`), inclusive "descarta o post e
    volta em 2 min com a cota gasta";
  - a desistência num mercado de segunda a sexta atravessando o fim de semana (só a função isolada, na 03).
- **Mutantes que não existem:** inverter `claimed_at >= despachado_em` (`026:397-398`) e contar a desistência por
  matrícula em vez de por linha (`026:408-412`).
- **Asserção 13 da `027`** (`:280-282`): o passo de comentário da sequência também é pt-BR, então ela não separa "idioma
  da mensagem primeiro" de "idioma do passo de comentário primeiro". Basta a mensagem em `en-US` e o comentário em
  `pt-BR`, para uma visita.

**m7. `INDEX.md` com a linha da edge desatualizada.**
`INDEX.md:300`: "`ob-li-engage` (v2) … **Inerte:** só a 5.0 vai chamá-la … (v2, md5 `6658d301…`)". A edge publicada é
a **v4** (`list_edge_functions`), e o próprio texto da 4.0 no `INDEX.md` diz v4. `INDEX.md:78` ainda diz "ninguém a
chama até a 5.0", no mesmo parágrafo que registra a 5.0 concluída. Correção: v4 com o md5 atual e "inerte enquanto a
chave estiver desligada".

**m8. A paridade segura travas na fila viva inteira, e o cabeçalho não avisa.**
`027_ob_tick_ramo_engajamento.paridade.test.sql:6-12` e `:87-111`. O dry-run do `ob_tick` também faz
`FOR UPDATE OF e SKIP LOCKED`. Em `repeatable read`, a suíte trava até o `rollback`:

- toda matrícula LinkedIn devida (lote 1.000.000);
- 200 de e-mail;
- 300 de todos os canais.

Um cron que caia nesse intervalo **pula** essas matrículas. Não há dupla entrega, só atraso de 2 a 10 min. A execução
5/7 terminou às 01:25:58, dentro do minuto 25 do cron do LinkedIn (que rodou às 01:25:00, em 0,45 s; não há sinal de
sobreposição), e o `ob_tick_email` roda em todo minuto par. Correção: dizer no cabeçalho "trava a fila devida até o
rollback; rode num minuto ímpar que não termine em 5, e depressa".

## ✅ Destaques Positivos

- **O patch do `ob_tick` é o mais bem guardado do motor até aqui.**
  - **Guarda** pelo md5 normalizado e pelos atributos, dono e ACL; checa também que a `026` existe.
  - **Âncora única**, conferida no `prosrc` e na definição inteira.
  - **Prova por troca reversa** até o md5 **bruto** de antes, com atributos de novo e um dry-run de lote 1.
  - **Ensaio numa transação desfeita**, que pegou o `unknown || "char"` às 22:09:03 sem mudar nada.
  - A escolha de **copiar** o prelúdio, em vez de estender o `WHEN` do convite, é a certa: o caminho das campanhas no ar
    fica byte a byte igual. As três diferenças estão escritas no próprio ramo.
- **Chave desligada antes do prelúdio (decisão 2).** Sem isso, uma campanha no ar com passo de visita esquecido passaria
  a criar `li_outbox` e a adiar por janela. É o tipo de regressão silenciosa que o RF-44 existe para evitar.
- **O desvio "`queued` nunca vira `uncertain`" melhora a spec.** Seguir a spec queimaria o post de todo comentário cuja
  campanha fosse pausada com a chamada no `pg_net`. O carimbo `despachado_em` separa "devolvida" de "pendente", e continua
  funcionando quando a edge substitui o `payload`: sem carimbo, a linha reivindicada conta como devolvida, que é o certo.
- **Dry-run honesto.** Não escreve nem chama o `pg_net`, e o `md5` do estado antes e depois (ledger, matrícula,
  eventos, uso, balde de leitura, fila) vale em cada asserção. A asserção 47 fecha a conta: um pedido por `dispatched`
  real. O que ele **não** promete está escrito (#149).
- **Calendário da conta de verdade.** Teto adia para a abertura seguinte **da conta**, pulando o fim de semana, e a
  desistência conta dias úteis **da conta**, no mesmo horário local. As duas funções levantam `22023` para conta
  inexistente, estão blindadas e têm asserção própria.
- **Segredo lido antes de qualquer reserva, com `secret_ausente` separado de `secret_lookup_failed:<sqlstate>`.** É a
  lição do poller IMAP aplicada sem ninguém pedir.
- **Suítes que atravessam o caminho real.**
  - A `027` roda o `ob_tick` **real** numa transação desfeita, depois de provar na 01 que o `net.http_post` desfeito some
    da fila.
  - O corpo enfileirado vira as chamadas do escritor com os patches **capturados** da edge (conferi contra o JSON).
  - A paridade reconstrói o corpo de antes do corpo vivo, com o md5 conferido, em `repeatable read`.
  - A `028` compara a view nova com a de antes nos dois sentidos, num statement só, com canário.
- **Registro honesto:** o 5/7 da paridade está no log, no `5_task.md` e no #150, com a causa. A negação do classificador
  de segurança também está registrada, sem contorno.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do subsistema (guarda + prova dentro da migration, comentários pt-BR sem acento, blindagem #117, escritor único #16) | ✅ |
| plpgsql/Postgres (travas, subtransações, `unique_violation`, dry-run) | ⚠️ (m1 ordem de travas) |
| Máquina de estados × techspec e decisões 1–10 | ⚠️ (M1 visita `failed`; M2 preparo sem prazo) |
| Contratos #16, #51, #55, #57, #61, #67, #84, #111, #129, #130 | ✅ |
| Observabilidade (detector, eventos append-only) | ⚠️ (M2, m2, m5) |
| REST/HTTP (`pg_net`, `x-li-secret`, timeout) | ✅ |
| React | N/A |
| Testes (guarda de contagem, md5 do arquivo, fixtures da edge, mutantes) | ⚠️ (m4, m6) |
| Documentação (README #143–#150, `5_task.md`, `INDEX.md`) | ⚠️ (m2, m3, m4, m5, m7) |

## Recomendações

1. **M1 (antes da piloto).** Visita `failed` encerra o passo: bloco novo na `026`, asserção com corpo capturado,
   mutante e linha no #144. A `026` sai por `create or replace` com guarda por md5 normalizado, e a `027` não muda.
   Rodar de novo do arquivo a `026` e a `027`.
2. **M2 (decisão antes da 8.0).** Escolher entre (a) condição "passo sem progresso" na 8.0, (b) evento de início de
   preparo com desistência, ou (c) `requeue` sem linha. Registrar no `tasks.md` e reescrever o #150 dizendo que hoje a
   matrícula para sem alerta.
3. **m1.** `for update nowait` com `waiting` na trava das linhas do passo, e o #144 atualizado.
4. **m2 e m3.** Registrar o comentário `in_flight` órfão e o custo de cota das devoluções; decidir com a Karime se a
   devolução sem `adiamento` reaproveita a reserva do dia.
5. **m6.** Consertar o extrator de "falharam" do runner; testes de visita `failed`, das duas corridas de
   `unique_violation`, da desistência atravessando fim de semana e da precedência do idioma; mutantes de
   `v_returned` e da desistência por linha.
6. **m4, m5, m7 e m8.** Renomear a 07 da paridade e ajustar o `[x]`; nomear no #148 a troca da cadência mista; linha da
   edge no `INDEX.md`; aviso de travas no cabeçalho da paridade.

Nenhum desses passos exige janela de manutenção: a chave está desligada, e nada chama a edge.

## Veredito

**APROVADO COM OBSERVAÇÕES**, com **M1 como pré-requisito da piloto** e **M2 como decisão antes da 8.0**.

O objetivo da tarefa foi cumprido e provado de forma independente:

- a produção está idêntica: corpo fora do ramo byte a byte, view igual linha a linha, crons sem erro, zero matrícula em
  `error`;
- o ramo só age com a chave ligada;
- a máquina de estados garante que comentário não se repete no mesmo post, que o teto não é ultrapassado e que a conta
  não troca;
- o dry-run não escreve;
- as suítes rodaram dos arquivos, com os placares nos logs do Postgres.

Os dois problemas maiores são de **terminação**, e não de segurança do ato público:

- a visita que falha não termina (M1);
- o preparo em no-op gira sem prazo e sem ninguém ver (M2).

Nenhum dos dois é alcançável hoje. O M1, porém, derrubaria as visitas de uma conta inteira na piloto, e o M2 deixaria a
piloto parada em silêncio se a IA ou a conta caírem.

Próximo passo: corrigir o M1 e rodar de novo do arquivo a `026` e a `027`. Levar o M2 e o m3 à Karime e registrar as
decisões. Tratar os menores e só então marcar a 5.0 como `[x]` no `tasks.md`.

## Tratamento (2026-09-17)

Detalhe por achado em `5_task.md`, seção "Review". Resumo:

- **M1 corrigido.** `ob_li_engage_step_v2_review` (o `026` inteiro de novo, `statements` = arquivo `c2c7175f…`, corpo
  normalizado `5f478824…`): visita `failed` encerra o passo com o motivo da linha. Corpo real capturado na suíte Node
  (112b, `visit_4xx_desconhecido_duas_vezes`; Node 137/137, 40/40 mutantes), cenário novo na `024` (53/53), asserção 48
  da `026` e mutante M11.
- **M2 registrado, não corrigido:** #150 reescrito ("a matrícula para sem alerta") e decisão 10 pendente com a Karime
  antes da 8.0, com a opção (a) recomendada. Nota na asserção 06 da `028`.
- **m1 corrigido:** `FOR UPDATE NOWAIT` nas linhas do passo e nas linhas de uso da ação, com `waiting`. A corrida da
  primeira reserva do dia continua registrada no #144; `NOWAIT` fica sem teste (duas sessões).
- **m2, m3 e m5 registrados** (#150, #145 + decisão 11 pendente, #148).
- **m4 corrigido:** a asserção 07 da paridade prova que a piloto entra inteira e registra as reais que saem do lote do
  cron; o item da tarefa virou limite registrado.
- **m6 corrigido:** extrator do runner, M0 sem mutação, M9–M11; asserções 49 e 50 (corridas com colisão injetada), 51
  (desistência por linha, mata o M10) e 25 da `027` (precedência do idioma). Não entrou: a desistência atravessando fim
  de semana numa linha real (com `now()` fixo, não é determinística em todo dia da semana).
- **m7 e m8 corrigidos** (`INDEX.md`; cabeçalho da paridade).

Placar do arquivo depois do tratamento: `026` M0 51/51 e 11/11 mutantes (`74d21b36…`), `027` 25/25 (`32804798…`),
paridade 7/7 (`7ea12795…`), `028` 9/9 (`ad90f92b…`), `024` 53/53 (`bf969edc…`). Sem resíduo; 359 execuções dos crons do
`ob_tick` desde o patch sem falha e sem matrícula em `error`.

# Review: Task 8.0 - Alerta por pedido sem retorno e fecho de quem o Apollo omitiu

**Revisor**: AI Code Reviewer
**Data**: 2026-11-16 (banco lido entre ~13:45 e ~14:10 UTC)
**Arquivo da task**: 08_task.md
**Status**: APROVADO COM OBSERVAÇÕES

> Review adaptado: o repositório não é TypeScript e não tem build nem runner. O objeto é a migração `022` (arquivo e banco), o rollback `022_rollback_*`, a suíte `023`, e os documentos tocados (`README.md` e `CLAUDE.md` da feature, `contexto-e-decisoes.md` D42 e item 20, `tasks.md`, `INDEX.md`, `ALERTAS-MOTOR-RUNBOOK.md`). Também li quem consome a tabela: `ob_cold_call_queue` (`021`), a consulta `011`, a skill `lista-cold-call` (`mensagens-cold-call.md`, `receitas-cold-call.md`), a suíte `016`, e a edge `ob-cold-call-phone-webhook` e a `ob_cold_call_phone_apply` (`018`), para os furos de corrida e de retorno atrasado. Tudo sem commit (worktree `fix/cold-call-alerta-pedido-sem-retorno`).
>
> **Como refiz:** o banco `pbvjsixlqnuzcnqahbxu` foi lido **só por leitura** (`execute_sql` com `select`, `query_logs`). **Não rodei a suíte `023`** (ela escreve, ainda que dentro de um bloco desfeito): o placar dela eu conferi pelo `raise` que ficou em `postgres_logs`. Os md5 dos corpos foram recalculados por mim, do disco (LF, com a quebra inicial do `$function$`) e do `pg_proc`. Nenhuma linha de pessoa foi lida: só contagens, idades, estados e o formato dos logs da edge (que só têm contagens). Não chamei edge, Apollo nem Discord.

## Resumo

A tarefa faz o que o dono aprovou, e o que não podia mudar não mudou. Refiz as provas de publicado = arquivo. Elas fecham:

- `md5(statements[1])` da versão `20261116132625` é `264d6afa…`, o mesmo do arquivo (10.684 bytes, LF).
- Os corpos vivos de `ob_cold_call_enrich_alerts` (`d6f3b404…`) e `ob_cold_call_enrich_fecha_omitidos` (`8db3644f…`) são o texto do arquivo.
- O trecho dos ramos 2 e 3 dá `6d312256…` na `017` e na `022`, calculado por mim.
- `ob_cold_call_phone_apply` = `018` (`69303fa5…`), `ob_cold_call_enrich_candidates` = `017` (`ae187638…`), e o rollback recria exatamente a `017` (`ecc63749…`).
- `ob_engine_alerts` (`85efb7fe…`) e `ob_alert_motivo` (`87741e39…`) estão nos valores que as migrações do motor de 06–11/11 já registravam.
- O placar **20 de 20** da `023` está em `postgres_logs` (13:27:40), com o md5 do texto executado = md5 do arquivo (`6a3ab1d2…`).
- Os 11 fechados estão todos em pedidos com 4 a 9 linhas resolvidas pelo retorno. Nenhum tinha chance real de retorno (ver "Os 11 fechados").

Os achados não são de dado errado nem de segurança. São de **observabilidade**: a mudança tirou o único vigia que havia para pendentes que não são pedido inteiro, e a consulta para onde o alerta aponta ficou desatualizada.

- **M1:** o cron do fecho não tem vigia. Além disso, o fecho grava como `apollo_omitiu` também uma falha **nossa**: o erro por linha em `ob_cold_call_phone_apply` é engolido, a edge responde 202 e o Apollo não reenvia. É a lição do `CLAUDE.md` sobre fallback silencioso e diagnóstico errado.
- **M2:** a consulta `011` conta os omitidos como "Apollo sem telefone", a taxa cai de 96,5% para 94,1%, e não existe lugar nenhum que mostre os omitidos.
- **Minors:** a `016` agora falha 3 casos se for rodada; o rollback "confere" só em comentário; dois cabeçalhos de documento não chegaram à 8.0; a prova de retorno aceita qualquer `found`/`not_found`; um pedido de uma só pessoa omitida dá alerta falso de "webhook parado"; mais alguns detalhes de texto.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `cold-call/022_ob_cold_call_pedido_sem_retorno.sql` | ⚠️ Problemas | M1, m4, m5 — texto = aplicado; lógica certa para a regra aprovada |
| Banco: `schema_migrations`, `pg_proc`, `cron.job` 147, `ob_alert_log`, `ob_cold_call_phone_enrich` | ✅ OK | 0 — provas refeitas |
| `cold-call/022_rollback_ob_cold_call_pedido_sem_retorno.sql` | ⚠️ Problemas | m2 |
| `cold-call/023_ob_cold_call_pedido_sem_retorno.test.sql` | ⚠️ Problemas | m6 (lacunas de cobertura) |
| `cold-call/016_ob_cold_call_enrich_alertas.test.sql` (não tocado) | ⚠️ Problemas | m1 |
| `cold-call/011_ob_cold_call_enrich_acompanhamento.sql` (não tocado) | ⚠️ Problemas | M2 |
| `cold-call/README.md` | ⚠️ Problemas | m2, m8 |
| `cold-call/CLAUDE.md` | ⚠️ Problemas | m3 |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | m3 |
| `tasks/prd-cold-call/contexto-e-decisoes.md` (D42, item 20) | ✅ OK | 0 |
| `tasks/prd-cold-call/tasks.md` | ✅ OK | 0 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ✅ OK | 0 — as duas linhas dizem a verdade sobre o 🟢 e o ⚪ |
| `lista-cold-call` (mensagens e receitas) | ✅ OK | 0 — ver "Efeito em quem lê", nota sobre o texto |

## Verificação independente

### 1. Publicado = arquivo

| Objeto | Disco (calculado por mim) | Banco | |
|---|---|---|---|
| migração `022`, `statements[1]` | `264d6afad160da831bf748d0b4330589` (`md5sum`, LF, 10.684 B) | `264d6afad160da831bf748d0b4330589`, 1 statement, 10.684 | ✅ |
| `ob_cold_call_enrich_alerts()` | `d6f3b40491e723c92e683c48947790dc` (4.109 B) | idem, `s`, `security definer`, `search_path=public`, ACL `postgres`+`service_role` | ✅ |
| trecho `  -- 2) as duas…` até o fim | `6d312256…` na `017` **e** na `022` | — | ✅ ramos 2/3 byte a byte |
| `ob_cold_call_enrich_fecha_omitidos(boolean)` | `8db3644f60293185e3a8ab8ef55e1373` (2.763 B) | idem, `v`, `security definer`; `anon`/`authenticated` sem `execute`, `service_role` com | ✅ |
| `ob_cold_call_phone_apply` | `018`: `69303fa5…` | `69303fa5…` | ✅ intacta |
| `ob_cold_call_enrich_candidates` | `017`: `ae187638…` | `ae187638…` | ✅ intacta |
| `ob_engine_alerts()` | registrado em `motor/alertas_08*_*.sql` e `alertas_09_*.sql` como "antes" | `85efb7fe…` | ✅ intocada |
| `ob_alert_motivo` | registrado na `alertas_08b_*.test.sql` (asserção 30) | `87741e39…` | ✅ intocada |
| rollback: corpo da `017` | `ecc63749…` = corpo da `017` | — | ✅ |
| README, tabela de migrações (md5 sem espaços) | `056f934e…` recalculado | — | ✅ |
| suíte `023` | `6a3ab1d2…` (`md5sum`) | `postgres_logs` 13:27:40: `SUITE md5_023=6a3ab1d2… :: SUITE_023 20 de 20 OK` | ✅ |
| ensaio antes de aplicar | — | `postgres_logs` 13:24:58: `md5_022=264d6afa…`, `SUITE_023 19 de 20` (a versão anterior da suíte, `e1d9a66e…`) | ✅ bate com o relato |
| cron 147 | `41 * * * *`, `select public.ob_cold_call_enrich_fecha_omitidos(false)`, `postgres`, ativo | 1ª rodada 13:41:00, `succeeded`, 122 ms | ✅ |

### 2. Os 11 fechados

| | |
|---|---|
| Hoje na tabela | 412 `found` · 15 `not_found` · 11 `not_found`/`apollo_omitiu` · 0 `pending` |
| Pedidos com omitido | 8: tamanho 10, 10, 10, 10, 5, 10, 8, 8. Resolvidas pelo retorno (`found`/`not_found` sem `apollo_omitiu`): 9, 7, 8, 9, 4, 9, 7, 7 |
| `attempted_at` dentro de cada pedido | um só valor em todos os 43 pedidos (0 com mais de um, 0 com espalhamento > 1 min) |
| Tempo do retorno das linhas irmãs | ≤ 11 s em 7 pedidos; 1 min 55 s no de 30/10. Máximo geral 4 min 44 s (22/10, pedido de 2 pessoas, conferido no log) |
| Idade dos omitidos no fecho | 72 h a 780 h |
| Logs da edge nos dias dos pedidos (15/10, 22/10, 30/10, 13/11) | toda entrega com `descartadas` 0 e `desconhecidos` 0: o Apollo mandou N−1 pessoas no corpo; não foi id trocado. 13/11: entregas de 10 e 7 às 13:17:22–23, e **nenhuma** outra entrega da edge de 13/11 14:30 a 16/11 13:17 |

**Algum tinha chance real de retorno?** Não. Um retorno atrasado **antes** de hoje teria resolvido a linha (`ob_cold_call_phone_apply` resolve qualquer `pending` pelo `apollo_person_id`). Elas ainda estavam `pending` às 13:26, então nenhum chegou em 3 a 32 dias. Um retorno **depois** de 3 a 32 dias não tem precedente: o pior visto foi 4,7 min.

### 3. Lógica, borda a borda

**Ramo 1** (`bool_and(status='pending')` por `coalesce('req:'||apollo_request_id,'pk:'||pk)`):

- **Pedido com linha `error`/`no_match`:** não acontece por construção. Só a tentativa `pending` grava `apollo_request_id`; `error` (inclusive "em voo") e `no_match` vêm de `tentativa`, que grava o id que a edge manda (nulo nesses casos). No banco: 0 linhas com `apollo_request_id` em `error`, `no_match` ou `pending`; 0 com id e sem `apollo_person_id`; 0 `apollo_person_id` repetido. Se um dia aparecer, o pedido sai do alerta e do fecho ao mesmo tempo (ver m4).
- **Uma linha `pending` e outra só `apollo_omitiu` (caso G):** fica fora do alerta e fora do fecho, em silêncio. Isso é **inalcançável hoje**. O fecho fecha todos os omitidos de um pedido no mesmo `UPDATE`, e todo pedido tem um `attempted_at` só. O único jeito de chegar lá seria alguém mexer à mão. O vigia proposto em M1 cobre o caso.
- **Linha sem `apollo_request_id`:** vira pedido próprio e abre o alerta depois de 2 h. É conservador e está certo, porque nunca é fechada.
- **Pedido no limite de 7 dias:** `min`/`max` do `attempted_at` são o mesmo instante em todos os pedidos, então não existe pedido "parcialmente" na janela.
- **Pedido de uma pessoa só, omitida:** é um pedido inteiro sem retorno. Abre o alerta "o webhook pode ter parado" com o webhook saudável, e a linha fica `pending` 90 dias. Há 2 pedidos de 1 pessoa e 4 de 2 em 43; a omissão medida é 11/385 ≈ 2,9% por pessoa. É consequência direta da regra (a) aprovada, por isso está nas decisões, não nos defeitos (ver D4).

**Fecho:**

- **Prova de retorno:** `exists` de outra linha do mesmo pedido em `found`/`not_found` sem `apollo_omitiu`. Hoje as únicas escritas dessas linhas são o webhook e o próprio fecho; um fecho manual futuro sem `error_reason` contaria como prova (m4).
- **Corrida com o webhook:** o `UPDATE` não usa `SKIP LOCKED`. Ele espera a trava e reavalia `status='pending'` na versão nova, então um retorno que chegou antes ganha. Isso é correto, e o caso EPQ do `CLAUDE.md` não se aplica: o predicado está no próprio `UPDATE`, não num subselect. Há uma única ordem possível de deadlock, que só existe com retorno atrasado (> 1 h) chegando no minuto :41 (m5).
- **Retorno atrasado:** `ja_resolvido`, e a edge responde 202, então o número se perde. O relato registra isso honestamente e a asserção 12 o prova.
- **Idempotência:** a 2ª execução devolve 0 (asserção 11). Cada linha só muda de `pending` para `not_found`.
- **Permissões:** `revoke … from public, anon, authenticated` mais `grant … service_role`. A ACL viva é `{postgres=X, service_role=X}`. `search_path=public` sem `pg_temp` é o padrão de todas as funções da feature, e só `service_role` executa; não abro achado por isso.

**Cron:**

- **Minuto 41:** nenhum job declara o 41 literal. O `ob_tick_linkedin` (`1-59/2`) roda no 41 de dia útil, mas não toca esta tabela e o fecho não usa `pg_net`, então não há colisão.
- **Encadeamento:** a busca diária roda às 13:17, o fecho pega os omitidos às 14:41 (84 min depois), e o alerta do pedido inteiro abre na rodada das 15:30.
- **Se falhar:** `cron.job_run_details` fica `failed` e ninguém fica sabendo. Ver M1.

### 4. Efeito em quem lê a tabela

| Leitor | Antes do fecho | Agora | Avaliação |
|---|---|---|---|
| `ob_cold_call_queue.phone_status` (`021`, l. 155–156) | `pendente` ("busca em andamento", por 3 a 32 dias) | `nao_encontrado` ("a busca não encontrou"); 10 pessoas na fila hoje | Aceitável: o dono aprovou `not_found`, e o texto da skill ("a busca não encontrou") é menos falso que "em andamento" depois de semanas. Não diz que o Apollo não respondeu |
| `ob_cold_call_enrich_candidates` | `pending` → `pendente`, 90 dias desde `attempted_at` | `not_found` → `tentado_no_prazo`, mesmos 90 dias desde o mesmo `attempted_at` | ✅ conferido nas l. 84–89 da `017` |
| `011` §1 | `apollo_sem_telefone` 15, taxa 96,5% | `apollo_sem_telefone` **26** (11 omitidos), `taxa_sucesso_pct` **94,1%**; o §2 só lista `status='error'` | ❌ M2 |
| `016` | 20/20 | 3 casos esperam `pendente_48h` (l. 42–45, 98, 137) | m1 |
| Medidas de "tempo de retorno" (`resolved_at − attempted_at`) | só retornos reais | os 11 entram com 72–780 h se não forem excluídos | m7 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

#### M1 — O fecho não tem vigia, e um erro nosso vira "o Apollo omitiu" em silêncio

**Onde:** `022` (ramo 1 com `having bool_and(c.status = 'pending')` e o predicado do fecho), mais `018` (`ob_cold_call_phone_apply`, `exception when others` por linha) e `ob-cold-call-phone-webhook/index.ts` l. 152–165 (responde 202 quando `data.erros` > 0).

**Prova:** antes da `022`, **qualquer** `pending` de 48 h a 7 dias abria o alerta. Esse alerta era a única coisa que via a pessoa que não voltou. Depois da `022`:

- o ramo 1 só vê pedido inteiro;
- o fecho transforma em `apollo_omitiu` qualquer `pending` de mais de 1 h com uma irmã resolvida;
- o `ob_engine_alerts()` não tem ramo que leia o `cron.job_run_details` do job 147. Os ramos que leem `job_run_details` vigiam a consequência de outras filas, não este job.

**Cenário 1 (falha nossa rotulada como do Apollo):** o Apollo entrega as 8 pessoas de um pedido. Para uma delas, `ob_cold_call_phone_apply` lança no `update people` (uma constraint, um `statement_timeout`, ou o deadlock de m5). A exceção é engolida no bloco da linha e o motivo vai para `erros`. A edge responde 202 e só registra o `webhook_com_erros` no log, então o Apollo não reenvia. Às :41 da hora seguinte, a linha vira `not_found` / `apollo_omitiu`. Antes, ela abriria `pendente_48h` em 2 dias, e alguém iria olhar. Agora, ninguém fica sabendo, e o rótulo afirma uma causa que não foi provada. O telefone, que o Apollo cobrou, se perde por 90 dias. Até hoje todas as entregas no log têm `erros` 0: o cenário não aconteceu, mas nada o avisaria.

**Cenário 2 (o cron para):** o job 147 é desagendado por engano, ou passa a falhar (uma coluna renomeada, permissão). Os omitidos voltam a ficar `pending` para sempre. Ninguém é avisado, porque não são pedido inteiro, e a fila mostra "busca em andamento" de novo, exatamente o que a tarefa queria acabar.

**Correção sugerida (só na função da feature, sem tocar no motor):** um ramo a mais em `ob_cold_call_enrich_alerts()`, nível `warn`, para pendentes que o fecho já devia ter fechado:

```sql
-- 1b) omitido que o fecho ja devia ter fechado (o cron ob_cold_call_enrich_omitidos parou ou falha)
select count(*)::int into v_n
  from ob_cold_call_phone_enrich c
 where c.status = 'pending'
   and c.apollo_request_id is not null
   and c.attempted_at < now() - interval '3 hours'
   and exists (select 1 from ob_cold_call_phone_enrich o
                where o.apollo_request_id = c.apollo_request_id and o.pk <> c.pk
                  and o.status in ('found', 'not_found'));
if v_n > 0 then
  alert_key := 'cold_call_enrich:fecho_omitidos_parado'; severity := 'warn'; ...
```

Este ramo também cobre o caso G. Para o cenário 1, a correção mínima é registrar o motivo de verdade:

- separar `apollo_omitiu` (o pedido voltou sem a pessoa) de um rótulo neutro como `sem_retorno_no_pedido`; ou
- contar, no resumo diário, quantos foram fechados nas últimas 24 h, para uma alta de omissões aparecer.

Distinguir "o Apollo não mandou" de "mandou e nós falhamos" exige que `ob_cold_call_phone_apply` ou a edge deixem marca na linha. Isso mexe em função que produção chama: é decisão da dona (D3).

#### M2 — A consulta `011` ficou errada sobre os omitidos, e nada os mostra

**Onde:** `011_ob_cold_call_enrich_acompanhamento.sql` §1 l. 8–9, 19, 22, 27–28, e §2 l. 34–37 (o arquivo não foi tocado).

**Prova (contagens de agora):** `apollo_sem_telefone` = 26, dos quais 11 `apollo_omitiu`. `taxa_sucesso_pct` = 94,1, contra 96,5 sem os omitidos. O §2 ("erros por motivo") filtra `status = 'error'`, então `apollo_omitiu` não aparece em nenhuma das 4 consultas. O comentário da l. 8 ainda diz "`pendentes_48h` > 0 por dois dias seguidos = o webhook não está chegando".

**Cenário:** o texto do alerta novo manda abrir "a consulta de acompanhamento 011". Quem abre vê 26 "Apollo sem telefone" e uma taxa 2,4 pontos menor, e conclui que a base piorou. A taxa de omissão do Apollo, que é o sinal que a D42 passou a esconder do alerta, não aparece em lugar nenhum.

**Correção sugerida:**

```sql
  count(*) filter (where status = 'not_found' and error_reason is distinct from 'apollo_omitiu') as apollo_sem_telefone,
  count(*) filter (where status = 'not_found' and error_reason = 'apollo_omitiu')               as apollo_omitiu_do_retorno,
  ...
  round(100.0 * count(*) filter (where status = 'found')
        / nullif(count(*) filter (where status in ('found', 'no_match')
                                     or (status = 'not_found' and error_reason is distinct from 'apollo_omitiu')), 0), 1) as taxa_sucesso_pct,
```

e trocar o comentário das l. 8–9 pela regra nova (pedido inteiro pendente de mais de 2 h = webhook parado). É só um arquivo de consultas: não há migração nem risco.

### 🟢 Problemas Minor

#### m1 — A `016` falha 3 casos se for rodada, e o aviso está só no README

**Onde:** `016_ob_cold_call_enrich_alertas.test.sql` l. 42–45, 98, 137 (esperam `pendente_48h`). O cabeçalho do arquivo não diz nada. **Cenário:** quem mexer nos ramos 2 ou 3 no futuro e rodar a `016`, que é a única suíte com os limites deles (execução morta, `checagem_falhou` sem derrubar o motor, `ob_cold_call_enrich_start`), vê 17/20 e não sabe se quebrou algo. **Correção:** trocar os 3 casos para a chave nova (o 2 com um pedido inteiro de 3 h, o de l. 98 e o de l. 137 só pelo nome), ou pelo menos pôr no cabeçalho "desde a `022`, os casos 2, (l. 98) e (l. 137) esperam a regra antiga; rodar a `023` para o ramo 1".

#### m2 — O rollback "confere o corpo vivo" só num comentário

**Onde:** `022_rollback_*.sql` l. 6–8, e o README ("confere antes que o vivo é `d6f3b404…`"). O arquivo pede para conferir à mão; não há guarda que aborte. **Cenário:** alguém muda o ramo 1 numa `024` e depois roda este rollback. Ele apaga a `024` em silêncio. **Correção:** um `do $$ … if md5(prosrc) <> 'd6f3b40491e723c92e683c48947790dc' then raise exception … $$;` logo depois do `begin`, como fazem os rollbacks do motor (`motor/alertas_06_rollback.sql`).

#### m3 — Dois cabeçalhos de documento não chegaram à 8.0

- `cold-call/CLAUDE.md`, linha de `tasks/prd-cold-call/`: "`01_task.md`…`07_task.md` e os reviews". Deveria ser `08_task.md`.
- `INDEX.md`, parágrafo "Lista de ligação por engajamento": "tarefas 1.0 a 7.0 de `cold-call/tasks/prd-cold-call/`". A contagem de migrações (17) e a lista com a `_022` estão certas.

#### m4 — A prova de retorno é o estado, não um retorno

**Onde:** `022`, `exists (… o.status in ('found','not_found') and o.error_reason is distinct from 'apollo_omitiu')`. **Cenário:** a dona decide fechar à mão um pedido parado, como na D31 (`update … set status='not_found'` sem `error_reason`), em 3 das 5 linhas. As outras 2 viram `apollo_omitiu` na hora seguinte, sem o Apollo ter devolvido nada. **Correção barata:** exigir que a prova tenha voltado como retorno de verdade, por exemplo `and o.resolved_at < o.attempted_at + interval '1 hour'` (o pior retorno visto foi 4,7 min), ou documentar no README que um fecho à mão tem que gravar um `error_reason`.

#### m5 — Deadlock possível entre o fecho e um retorno atrasado, e a vítima pode ser o webhook

**Onde:** `022` (`UPDATE` em lote) × `018` (`for update` pessoa a pessoa, dentro de um bloco com `exception when others`). **Cenário:** um retorno atrasado (> 1 h) de duas pessoas, B e C, chega às :41:00 junto com o fecho. O webhook trava B e o fecho trava C; depois cada um espera pela linha do outro. Se a vítima for o webhook, a exceção 40P01 é engolida no bloco da linha C, vai para `erros`, e a edge responde 202. A linha C é então fechada como `apollo_omitiu`, e o número que acabou de chegar se perde. O relato diz que "o cron tenta de novo", o que só vale se a vítima for o fecho. A probabilidade é ínfima (retorno de mais de 1 h nunca visto, e coincidir com o segundo :41). **Correção:** registrar o caso no README como variante do risco 2; se M1 ganhar o rótulo neutro, ele cobre isto também.

#### m6 — Lacunas da `023`

- Não há caso de pedido de **uma** pessoa omitida (abre o alerta: ver D4). Vale fixar o comportamento.
- A asserção 20 só procura o 41 literal. O `ob_tick_linkedin` (`1-59/2`) roda no 41; o texto "nenhum outro cron declara o minuto 41" é verdade ao pé da letra, mas promete mais do que prova.
- Não há caso de prova feita por fecho manual (m4) nem de linha `pending` com irmã `apollo_omitiu` mais outra `pending` (G com 3 linhas).

#### m7 — `resolved_at = now()` contamina medidas de tempo de retorno

A medida da própria tarefa (`resolved_at − attempted_at` em 374 linhas: mediana 9,4 s, máximo 284 s) só vale se excluir `apollo_omitiu`. Refeita hoje sem esse filtro, ela daria um máximo de 780 h. **Correção:** uma linha no README, junto da medida dos limites: "excluir `error_reason = 'apollo_omitiu'`".

#### m8 — Detalhes de texto

- README, "Os limites": "avisa ainda na manhã da execução das 13:17 UTC (entre 15:17 e 15:30)". 15:30 UTC é 12:30 em Brasília; "no mesmo dia" é mais exato.
- README e 08_task, "Segundo escritor": diz que a tentativa "anula `apollo_request_id`". Ela grava o id que a edge manda (nulo fora do `pending`). O efeito é o mesmo, mas a frase confunde.

## Item 5 — O 🟢 das 13:30 e o ⚪ da chave nova

**O que saiu:** `ob_alert_log` id 12591, 16/11 13:30:03, `recover` de `cold_call_enrich:pendente_48h`, classe `resolvido`, motivo "O retorno do Apollo chegou para os pedidos pendentes.", postado às 13:30:04. **É falso:** nenhum retorno chegou, os pedidos saíram de `pending` pelo fecho. O executor tinha razão em que não existia saída sem mudar o motor:

- sem o fecho, a `022` sozinha deixaria a linha de 13/11 `pending` na janela de 48 h a 7 dias, e o motivo seria "Encerrado sem prova de solução: ainda há pedido de telefone pendente; a checagem do cold call pode ter falhado", que também é falso;
- só o fecho, sem a `022`, cairia no mesmo 🟢.

Escolher o falso que não manda ninguém procurar defeito foi razoável, e está registrado no runbook. **Falta uma coisa:** quem leu o Discord às 13:30 acha que o Apollo devolveu o pedido. Vale a dona avisar no canal (sugestão de texto: "o 🟢 de 13:30 do cold call não foi retorno do Apollo: a pessoa que o Apollo deixou de fora passou a ser fechada sozinha, regra nova de 16/11").

**O ⚪ da chave nova:** "A condição deixou de aparecer, sem prova de solução." nunca mente. Mas sai igual para o webhook que voltou, para o pedido que passou de 7 dias e para a checagem que falhou, então não serve para decidir nada.

**Proposta de ramo próprio, avaliada:** a direção do executor está certa. Para ser à prova dos casos que a `pendente_48h` já tinha, o ramo precisa de **três** saídas, não de duas:

```sql
elsif p_alert_key = 'cold_call_enrich:pedido_sem_retorno' then
  if exists (  -- o webhook voltou a receber: uma linha da janela do alerta resolvida pelo retorno depois do aviso
       select 1 from ob_cold_call_phone_enrich c
        where c.attempted_at >  p_opened_at - interval '7 days'
          and c.attempted_at <= p_opened_at - interval '2 hours'
          and c.status in ('found', 'not_found')
          and c.error_reason is distinct from 'apollo_omitiu'
          and c.resolved_at > p_opened_at) then
    classe := 'resolvido';
    motivo := 'O retorno do Apollo chegou para um pedido que estava sem retorno.';
  elsif exists (  -- passou de 7 dias ainda pendente (RF-22, como na pendente_48h)
       select 1 from ob_cold_call_phone_enrich c
        where c.status = 'pending'
          and c.attempted_at <= now() - interval '7 days'
          and c.attempted_at >  p_opened_at - interval '7 days') then
    classe := 'encerrado';
    motivo := 'Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno do Apollo.';
  elsif exists (  -- ainda ha pedido inteiro pendente na janela: o alerta sumiu sem o pedido sair (checagem_falhou)
       select 1 from ob_cold_call_phone_enrich c
        where c.status = 'pending'
          and c.attempted_at <= now() - interval '2 hours'
          and c.attempted_at >  now() - interval '7 days') then
    classe := 'encerrado';
    motivo := 'Encerrado sem prova de solução: ainda há pedido de telefone sem retorno; a checagem do cold call pode ter falhado.';
  else
    classe := 'encerrado';
    motivo := 'O pedido saiu de pendente sem retorno do Apollo (fechado à mão ou buscado de novo).';
  end if;
```

Cuidados:

1. A 1ª condição não pode exigir `apollo_request_id`, porque a linha sem id também abre o alerta.
2. A 3ª condição é a que faltava na proposta: sem ela, um `checagem_falhou` fecharia a chave com um 🟢 ou ⚪ enganoso, o mesmo furo que o review M3 da `alertas_02` fechou para a `pendente_48h`.
3. Um retorno atrasado que caia **no meio** do pedido (1 de 3 volta) faz o fecho fechar os outros 2 uma hora depois. O 🟢 continua verdadeiro nesse caso.
4. `ob_alert_motivo` é função do motor (24 KB, montada por patches âncora-aborta), e tem suíte de mutantes (`motor/alertas_02_reconcile_v2.mutantes.sql`). O ramo novo entra como patch que recorta o corpo vivo, e com mutantes nas 4 saídas.
5. O ramo antigo da `pendente_48h` fica morto, mas inofensivo: só seria chamado se a chave voltasse pelo rollback.

**Decisão da dona** (mudança no motor).

## ✅ Destaques Positivos

- **Ramos 2 e 3 gerados a partir do texto da `017`**, não reescritos: o md5 do trecho é o mesmo e pode ser conferido por qualquer um.
- **Cada aplicação tem prova no log:** o ensaio (13:24:58) e o placar final (13:27:40) estão em `postgres_logs` com o md5 do texto executado. A tentativa que falhou (19/20) também ficou registrada, e o relato a conta.
- **O fecho não mexe no que não devia:** `attempted_at`, `attempts`, `credits_est` e os ids ficam como estavam. A impressão digital `78ecf3e8…` antes e depois prova isso, e a equivalência do prazo de 90 dias foi conferida na `017` (`pending` e `not_found` caem no mesmo `attempted_at > now() − 90 d`).
- **Dry-run verdadeiro por padrão, inclusive com `null`.** A função devolve só contagens, nenhum identificador, e só `service_role` executa (ACL conferida).
- **A chave foi renomeada em vez de reaproveitada**, com o efeito no estado explicado (o cron 38 fecha a antiga).
- **Os limites saíram de medida:** p90 de 89 s e máximo de 284 s, que eu refiz (máximo 4 min 44 s).
- **O executor contou o risco do 🟢 das 13:30 antes de alguém perguntar**, e deixou o runbook dizendo a verdade.
- **O cron é só SQL**, num minuto livre de jobs horários, e a 1ª rodada foi conferida.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL da feature: nomes em português no domínio, comentário de por quê, `security definer` + `search_path`) | ✅ |
| TypeScript/Node.js | — (não há TS na tarefa) |
| REST/HTTP | — |
| Logging / alertas (lição "fallback silencioso" do `CLAUDE.md`) | ⚠️ M1 |
| Dry-run antes de mutar produção | ✅ (simulação 13:26:31, real 13:26:35, os mesmos números) |
| Publicado = arquivo | ✅ |
| Testes | ⚠️ `023` 20/20 do arquivo; `016` quebrada para o ramo 1 (m1); lacunas m6 |
| Documentação coerente com o banco | ⚠️ M2 (011), m3 |
| LGPD (nada de pessoa em log, resposta ou documento) | ✅ |

## Recomendações

1. **M1:** o ramo `fecho_omitidos_parado` em `ob_cold_call_enrich_alerts()`, numa `024` com a suíte, sem tocar no motor. É o que devolve o vigia que a `pendente_48h` fazia.
2. **M2:** corrigir a `011` (omitidos em coluna própria, taxa sem eles, comentário da regra nova). Sem migração.
3. **m1:** ajustar os 3 casos da `016` à chave nova, ou marcar o cabeçalho.
4. **m2:** guarda md5 que aborta no rollback.
5. **m3, m7, m8:** acertos de texto.
6. Levar para a dona as decisões abaixo, e avisar no canal sobre o 🟢 das 13:30.

## O que precisa de decisão da dona

| # | Decisão | Proposta |
|---|---|---|
| D1 | Ramo próprio de `cold_call_enrich:pedido_sem_retorno` em `ob_alert_motivo` (motor) | as 4 saídas do item 5, por patch âncora-aborta com mutantes |
| D2 | Avisar no Discord que o 🟢 de 13:30 do cold call não foi retorno do Apollo | sim, uma linha |
| D3 | Rótulo e retorno atrasado: manter `apollo_omitiu` (afirma a causa) ou usar um neutro; e se `ob_cold_call_phone_apply` deve aceitar um webhook para linha `not_found`/`apollo_omitiu` (reabre e grava o número em vez de `ja_resolvido`) | rótulo neutro agora (só a função da `022`); a reabertura mexe em função que produção chama, proposta à parte |
| D4 | Pedido de **uma** pessoa omitida abre o alerta "webhook pode ter parado" (2 de 43 pedidos têm 1 pessoa; ~2,9% de omissão por pessoa) | aceitar, ou refinar: não abrir se outro pedido da **mesma execução** voltou depois dele |
| D5 | Limiar de 2 h do alerta (escolha do executor, não estava no pedido; antes era 48 h) | confirmar: 2 h é 25× o pior retorno visto, e avisa no mesmo dia |
| D6 | Pedido inteiro sem retorno continua `pending` por 90 dias depois que o alerta fecha aos 7 dias (pendência 3) | manter, ou fechar como `not_found` aos 7 dias com rótulo próprio |
| D7 | Commit da tarefa (worktree sem commit) | depois de M2 e m1–m3, que são só arquivo |

## Veredito

**APROVADO COM OBSERVAÇÕES.** O que foi aplicado está certo para a regra aprovada. O texto publicado é o arquivo, os vizinhos estão intactos, os 11 fechados eram de fato omissões sem chance de retorno, e a suíte passou do arquivo.

Não há nada a desfazer. Os dois Major não são bloqueantes para o que está no ar, mas convém tratá-los logo:

- **M1** é a falta de vigia sobre o próprio fecho, e o rótulo que pode esconder uma falha nossa;
- **M2** é a consulta do runbook contando errado.

Próximos passos: M2 e m1–m3 no arquivo; M1 numa migração pequena com suíte, se a dona aprovar; e as decisões D1–D7.

## O que não foi verificado

- Não rodei a `023` nem o ensaio do rollback: o placar e o ensaio foram conferidos por `postgres_logs`.
- Logs da edge só nos dias de 4 dos 5 lotes com omissão; 16/10 não foi aberto.
- O cenário de deadlock (m5) e o de erro por linha (M1, cenário 1) são raciocínio sobre o código, não reprodução: exigiriam duas sessões e escrita.
- Fora do escopo, uma observação: o log de acesso da edge `ob-cold-call-phone-webhook` grava o caminho completo da URL, e o token do webhook vai no caminho (desenho da tarefa 4.0). Quem lê os logs do projeto vê o token. Não copiei o valor aqui. Vale a dona avaliar se a leitura dos logs é restrita o bastante, ou rodar o token de tempos em tempos.

# Review: Task 4.0 - Enriquecimento de telefone — recebimento, disparo, piloto e cron

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14
**Arquivo da task**: 04_task.md
**Status**: MUDANÇAS SOLICITADAS

> Review adaptado (CLAUDE.md §3 e §6): não há build, runner nem Git neste workspace. O objeto do review são as migrações `007`, `010`, `012`–`015`, as duas edges, as três suítes, as consultas `011` e os quatro documentos alterados em `outbound_machine` (conferidos com `git status`/`git diff`; tudo da tarefa ainda está fora de commit). O banco `pbvjsixlqnuzcnqahbxu` foi lido **só por leitura**: corpos e permissões das funções, `cron.job`, `supabase_migrations.schema_migrations`, contagens das tabelas da feature, datas (não valores) do Vault e logs das edges **sem a URL** (só horário, status, agente e as linhas de contagem que as edges escrevem). Não rodei as suítes `009`/`016` (gravam e desfazem), não chamei as edges nem o Apollo e não li nenhum telefone, e-mail ou segredo. A suíte `008` eu rodei: **43 de 43**.

## Resumo

O que está no ar é o que está no repositório, e isso está provado de ponta a ponta: o md5 de cada um dos seis arquivos de migração é **idêntico byte a byte** ao texto gravado em `schema_migrations`; o md5 do corpo vivo de cada uma das cinco funções da feature bate com o corpo do arquivo vigente (`010`, `013`, `014`, `007`); o corpo de `ob_engine_alerts()` sem o ramo 19 ainda tem o md5 da `engajamento/033` (`684c0890…`); o cron 74 tem o corpo, o horário e o teto descritos; as edges estão em `verify_jwt=false`, nas versões citadas, e o código publicado é o espelhado. Permissões conferidas: as cinco funções só executam para `service_role`; as duas tabelas têm RLS e nenhum `select`/`insert` para `anon`/`authenticated`. O resultado de negócio também confere: a fila tem 298 pessoas, 107 com telefone, 4 pendentes, 3 sem número e 184 ainda não buscadas — os números do registro.

A engenharia é cuidadosa: falha fechada nas duas portas, transitório e configuração separados e registrados de jeito diferente, logs só com contagens (conferido nos logs reais das duas edges), teto calculado no pior caso e em série, a emenda no motor com trava de md5 e um teste que prova o resto do corpo intacto, e o segredo trocado assim que vazou.

Peço mudanças por quatro pontos major. Dois tocam em dinheiro e em telefone perdido, um no alerta que o dono pediu e um num ponto legal:

1. **A tentativa é gravada depois do `ob_enrich_apply`, e o webhook chega em ~1,7 s.** No lote, o webhook de um bloco foi processado 1,7 s depois de a linha `pending` daquele bloco existir. Se a gravação atrasar um pouco mais, a pessoa vira `desconhecido`, a edge responde 202 (o Apollo não repete), o telefone pago se perde e a linha fica `pending` por 90 dias.
2. **Há caminhos em que o Apollo cobra e nada fica registrado**, e a pessoa é enviada de novo no dia seguinte: tempo esgotado (25 s) ou 5xx tratados como transitório "sem marcar ninguém", falha ao gravar a tentativa, a edge morta pelo limite de tempo da plataforma, e duas execuções ao mesmo tempo (não há trava; a resposta convida a "reinvocar").
3. **O alerta de 48 h vai abrir em 16/10 por causa dos 4 pendentes e não fecha mais** (o pendente não expira), e o reconciliador só avisa na abertura: a partir daí, um webhook parado de verdade não gera aviso novo.
4. **Celular na lista de não-ligar ganha de um número direto limpo**, e a marca não é guardada nem chega à planilha. O registro diz "só perde a preferência", o que só vale entre dois celulares.

Nada precisa ser desfeito. As correções 1 e 3 são pequenas; a 4 depende do dono.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `cold-call/007_ob_cold_call_enrich_rpcs.sql` | ✅ OK | 0 (corpos substituídos por `010` e `013`; `ob_cold_call_webhook_token` e coluna nova vigentes) |
| `cold-call/010_ob_cold_call_enrich_candidates_desempenho.sql` | ⚠️ Problemas | 1 minor (m6) |
| `cold-call/012_ob_cold_call_enrich_candidates_timeout.sql` | ✅ OK | 0 — `proconfig` vivo tem `statement_timeout=60s` |
| `cold-call/013_ob_cold_call_phone_apply_dnc.sql` | ⚠️ Problemas | 1 major (M4), 1 minor (m5) |
| `cold-call/014_ob_cold_call_enrich_execucoes_alerta.sql` | ⚠️ Problemas | 1 major (M3), 1 minor (m9) |
| `cold-call/015_ob_cold_call_enrich_daily_cron.sql` | ✅ OK | 0 — job 74 vivo igual ao arquivo |
| `edge-functions/ob-cold-call-enrich/index.ts` (v2) | ⚠️ Problemas | 2 major (M1, M2), 3 minor (m3, m4, m7) |
| `edge-functions/ob-cold-call-phone-webhook/index.ts` (v1) | ⚠️ Problemas | parte de M1 (202 para `desconhecido`) |
| `cold-call/008_edges.unit.test.mjs` | ✅ OK | 43/43 rodado nesta review; lacunas em m10 |
| `cold-call/009_ob_cold_call_enrich.test.sql` | ⚠️ Problemas | 1 minor (m1 contagem), lacunas em m10 |
| `cold-call/016_ob_cold_call_enrich_alertas.test.sql` | ✅ OK | lacuna em m10 |
| `cold-call/011_ob_cold_call_enrich_acompanhamento.sql` | ⚠️ Problemas | 1 minor (m5) |
| `CREDENCIAIS.md`, `v2/implementacoes/INDEX.md`, `cold-call/CLAUDE.md`, `cold-call/README.md` | ⚠️ Problemas | 1 minor (m8) |
| `04_task.md` (registro) | ⚠️ Problemas | 1 minor (m2) |
| Banco (estado no ar) | ✅ OK | 0 — tudo bate com os arquivos |

## Requisitos da tarefa, um a um

### Bloco `<requirements>`

| Requisito | Situação | Evidência |
|---|---|---|
| Depende da 1.0; só consome a view | Atende | `ob_cold_call_enrich_candidates` lê `ob_cold_call_queue` + `ob_leads`; nada da régua é lido nem escrito |
| Reusa `ob_enrich_apply` sem alteração; não usa `ob-enrich-leads` | Atende | A edge chama a RPC com `reused`/`matched`/`no_match`; li a função viva: não toca em `phones` (zero ocorrências) |
| Telefone em `people.phones` só se vazio | Atende | `013:168-169` (`update … where nullif(btrim(p.phones),'') is null`); teste 27 da `009` por md5 |
| `dry_run` verdadeiro por padrão | Atende | RPC (`coalesce(p_dry_run, true)`) e edge (`body.dry_run !== false`; string `"false"` também vira simulação) |
| Teto de créditos, faixa mais quente primeiro | Atende por execução; ver M2 | Pior caso de 9 por pessoa, em série; lote: 394 cobrados para teto de 450. Ordem `pts_30d desc, last_signal_at desc` (teste 2) |
| `verify_jwt=false`, falha fechada nas duas portas | Atende | Conferido em `list_edge_functions`; sem segredo → 403/401; token comparado em tempo constante |
| Segredos fora de arquivo; `CREDENCIAIS.md` só com o nome | Atende | `git diff` mostra só o nome e o procedimento de troca |
| Transitório × configuração; nenhum `catch` vazio | Atende em parte | Bem separado no token, nas RPCs e no Apollo. Um `catch` com recaída silenciosa (m3) e a classificação "transitório" de um tempo esgotado depois de o Apollo cobrar (M2) |
| Logs sem telefone, e-mail ou payload | Atende | Conferido nos logs reais (`function_logs`): só contagens e nomes de campos. Ver m11 sobre `SQLERRM` |
| 🚦 Piloto, lote e cron com "sim" do dono | Atende | Registrado na seção "Os sim do dono" |

### Subtarefas

| Subtarefa | Situação | Observação |
|---|---|---|
| 4.1 `ob_cold_call_phone_apply` | Atende, com M1 e M4 | Idempotente por estado (`status <> 'pending'` → `ja_resolvido`) |
| 4.2 webhook e segredo | Atende, com M1 | Segredo no Vault, trocado às 14:38:36; nenhum webhook do Apollo chegou depois (logs: os 6 do Apollo são das 14:18–14:23) |
| 4.3 `ob_cold_call_enrich_candidates` | Atende | 11,5 s → ~1 s; `statement_timeout` só nesta função |
| 4.4 `ob-cold-call-enrich` | Atende, com M2 | Ver também m2: a v2 nunca fez uma execução real |
| 4.5 simulação | Atende | Feita na v1 (sem escrita). Na v2 a simulação grava uma linha em `ob_cold_call_enrich_runs` (há uma, das 14:35) |
| 4.6 webhook simulado | Atende | Logs: dois 401 e dois 202 de `pg_net` às 14:02–14:14; linha de teste ausente hoje (nenhuma linha de controle fora da fila) |
| 4.7 piloto | Atende | 2 casadas, webhook em ~17 s, 2 gravadas em `people` |
| 4.8 lote | Atende | 5 webhooks; 46 de 50; 4 pendentes (3 de um bloco, 1 de outro — confere com os horários) |
| 4.9 cron | Atende em parte | Agendado e ativo; o critério "primeira execução com sucesso" é de amanhã (declarado) |
| 4.10 consultas e alerta | Atende, com M3 | |
| 4.11 testes | Atende | Ver m1 e m10 |
| 4.12 espelho | Atende | md5 byte a byte |

### Critérios de sucesso

| Critério | Situação |
|---|---|
| Simulação sem crédito e contagens iguais às da RPC | Atende |
| Piloto: 2 pessoas de aguardando a telefone na view | Atende (2 `gravados_people` no log do webhook) |
| Reentrega não muda nada; token errado recusado | Atende (teste 23 da `009`; 401 nos logs) |
| Nenhuma execução passa do teto | Atende por execução; não há teto diário (M2) |
| Primeira execução agendada com sucesso | **Pendente** (15/10) |
| Consulta de pendentes > 48 h, taxa e créditos do ciclo | Atende, com m5 |
| Nenhum telefone existente sobrescrito | Atende pelo código e pelo teste; ninguém caiu em `people_ja_tinha` nos logs do lote |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

#### M1 — A tentativa é gravada depois do `ob_enrich_apply`; o webhook pode chegar antes e o telefone pago se perde

**Onde:** `ob-cold-call-enrich/index.ts:373-384` (ordem: `ob_enrich_apply` do bloco, depois `ob_cold_call_phone_apply` com as tentativas); `013:198-201` (`desconhecido`); `ob-cold-call-phone-webhook/index.ts:13` e `:165` (202 para desconhecido, "para o Apollo não insistir").

**Evidência medida:** no lote, as linhas do segundo bloco têm `attempted_at` às 14:22:59; o webhook desse bloco (10 pessoas, 9 com número) foi aplicado às 14:23:00.705. A folga foi de ~1,7 s. Hoje deu certo (todos os webhooks do lote com `desconhecidos: 0`), mas a folga é menor que a variação de qualquer chamada ao banco nesta feature.

**Cenário:** o Apollo responde ao `bulk_match`; `ob_enrich_apply` cria `targets`/`people` para 10 pessoas e demora 2–3 s (banco carregado, o tick do motor rodando); o webhook chega nesse meio-tempo; `ob_cold_call_phone_apply` não acha nenhuma linha com aquele `apollo_person_id` → `desconhecido` → 202. O Apollo não reenvia. Depois a edge grava `pending`. Resultado: o celular foi cobrado (8 créditos), o número não está em lugar nenhum, a pessoa fica `pending` e só volta a ser buscada em 90 dias (pagando de novo), e o alerta de 48 h abre.

**Correção sugerida (poucas linhas):** gravar as tentativas **antes** do `ob_enrich_apply`. A RPC já resolve o resto: se o webhook chegar antes de a pessoa existir, o número vai para a reserva, que a view lê; se chegar depois, vai para `people.phones`.

```ts
// dentro do laço de blocos, logo depois de montar `tentativas` e `apply`
const t = await deps.rpc("ob_cold_call_phone_apply", { p_rows: tentativas, p_dry_run: false });
if (t.error) { /* mesmo tratamento de hoje: erro_gravacao e break */ }
if (apply.length > 0) {
  const { data, error } = await deps.rpc("ob_enrich_apply", { p_rows: apply, p_dry_run: false });
  // ...
}
```

Com a ordem invertida, a linha nasce com `pk = lead_id` e o webhook troca para `people_id` (`013:186-189`), o que já está testado (casos 21 e 28). Para fechar de vez, considerar guardar o `desconhecido` em vez de descartá-lo (uma tabela de entrada com `apollo_person_id` e o número, lida pela tentativa ao abrir) — protege também os casos de M2.

#### M2 — Caminhos em que o Apollo cobra e nada fica registrado: a pessoa vai de novo no dia seguinte

**Onde:** `ob-cold-call-enrich/index.ts:81-95` (aborto em 25 s vira `ApolloError("transitorio")`), `:296-299` ("para sem marcar ninguém"), `:384-393` (`erro_gravacao`: comentário "o Apollo já cobrou"), `:285` e `:29` (orçamento de 115 s checado só antes de cada bloco), `:135` em diante (nenhuma trava contra execução simultânea), `:418` (`reinvocar`).

**Cenários:**

1. **Tempo esgotado ou 5xx depois de o Apollo processar.** O pedido saiu, o Apollo casou e começou a revelar; a resposta não voltou em 25 s (ou voltou 502 do balanceador). A edge trata como transitório e não marca ninguém. No dia seguinte as mesmas 10 pessoas são candidatas de novo: até 90 créditos pagos duas vezes. E os webhooks do primeiro pedido chegam como `desconhecido` (M1).
2. **Falha ao gravar a tentativa** (`erro_gravacao`). A edge para, o que está certo, mas não deixa marca: amanhã reenvia o mesmo bloco. O alerta "erro duas vezes" só dispara depois do segundo gasto.
3. **Morte pelo limite da plataforma.** Um bloco que começa aos 114 s com o Apollo lento termina perto de 140 s, mais as duas RPCs. Se a edge for encerrada entre a resposta e a gravação, cai no caso 2 sem nem registrar a execução.
4. **Duas execuções ao mesmo tempo** (o cron e uma chamada à mão, ou a reinvocação que a própria resposta sugere enquanto a primeira ainda roda). As duas leem os mesmos candidatos antes de qualquer `pending` e mandam as mesmas pessoas ao Apollo. O teto é por execução, então cada uma respeita o seu e o total dobra.

**Correção sugerida:**

- Antes de chamar o Apollo, marcar o bloco como "em voo" pela própria RPC (por exemplo `status = 'error'`, `error_reason = 'apollo_em_voo'`, que já fica fora por 7 dias) e trocar para `pending`/`no_match` depois da resposta. Se nada voltar, a pessoa espera 7 dias em vez de ser cobrada amanhã.
- Trava por execução: `pg_try_advisory_xact_lock` não serve pela API (cada RPC é uma transação), então uma linha de "execução em andamento" em `ob_cold_call_enrich_runs` aberta no início e fechada no fim, recusando (409) uma segunda execução com a primeira aberta há menos de 5 minutos.
- Opcional: teto diário no banco (soma de `creditos_max` das execuções reais do dia) para que "até 450 por dia", como está escrito no `INDEX.md`, seja verdade mesmo com reinvocação.

#### M3 — O alerta de 48 h vai travar aberto pelos 4 pendentes e deixa de avisar o caso para o qual existe

**Onde:** `014:95-106` (conta qualquer `pending` com mais de 48 h, sem limite de idade); `ob_alert_reconcile` (lido no banco: notifica só na abertura e no fechamento; depois só atualiza `detail` em silêncio); `010:89-90` (pendente fica fora por 90 dias); README, pendências 1 e 3.

**Cenário:** os 4 pendentes do lote têm `attempted_at` entre 14:22:56 e 14:23:09 de 14/10. Por volta de 16/10 14:23 o reconciliador abre `cold_call_enrich:pendente_48h` e manda um aviso. Nada muda o estado dessas 4 linhas (o pendente não expira), então o alerta fica aberto até elas serem tentadas de novo, em ~12/01. Se nesse intervalo o webhook parar de verdade (token trocado com pedidos em voo, a edge quebrada numa publicação), dezenas de novos pendentes só mudam o número dentro do `detail` — não há aviso novo. O alerta que o dono pediu vira ruído permanente e esconde a falha real.

**Correção sugerida:** dar fim ao pendente. Duas opções, e a escolha é do dono porque uma delas gasta crédito:

- (sem custo) depois de 48 h sem webhook, a própria checagem diária fecha a linha como `error` com `error_reason = 'webhook_nao_chegou'`; o alerta conta só os pendentes que **viraram** erro nas últimas 24 h, então abre e fecha sozinho;
- (com custo) o mesmo, mas `error` volta em 7 dias — buscar de novo custa até 9 créditos por pessoa.

Em qualquer caso, a contagem do alerta deveria olhar uma janela (ex.: pendentes entre 48 h e 7 dias) para que o caso antigo não esconda o novo. A pergunta ao dono, com números: "4 pessoas pagas não receberam o número; esperar 90 dias e pagar de novo (até 36 créditos), ou tentar em 7 dias (os mesmos 36 créditos, mais cedo), ou desistir delas?".

#### M4 — Celular na lista de não-ligar ganha de um número direto limpo, e a marca não chega a lugar nenhum

**Onde:** `013:128-135` — a ordem é validade → **tipo** → não-ligar → confiança → posição. README, contrato 6, e registro, pendência 2 ("hoje só perde a preferência").

**Cenário:** o Apollo devolve um celular válido com `dnc_status_cd = 'found'` e um número `work_direct` válido sem marca. O celular vence (tipo vem antes), vai para `people.phones` e para a planilha sem nenhuma indicação; quem liga não tem como saber. O teste 35 só prova o desempate entre **dois celulares**; nenhum caso compara celular marcado com fixo limpo. E como só o número escolhido é guardado, nem dá para descobrir depois quais dos 107 números estão na lista: a marca não é persistida.

A TechSpec ("Riscos conhecidos", Legal) diz que nos EUA "celular é o ponto sensível". A decisão de descartar ou marcar é do dono, como o registro diz; o defeito é a frase que descreve o comportamento e a falta de rastro.

**Correção sugerida:** no mínimo, gravar a marca (coluna `phone_dnc boolean` em `ob_cold_call_phone_enrich`, preenchida no webhook) e corrigir o texto do README/registro para "o número marcado só perde para outro do mesmo tipo". Se o dono quiser rebaixar de vez, subir a linha `(lower(coalesce(n->>'dnc_status_cd','')) = 'found')` para antes do `case` de tipo e acrescentar o caso "celular marcado × direto limpo" à `009`. Levar a marca para a coluna `atencao` da planilha é uma mudança da skill (tarefa 5.0 ou nova decisão).

### 🟢 Problemas Minor

#### m1 — A suíte `009` produz 35 linhas, não 36

O registro (`04_task.md`, "Testes") e o README dizem **36 de 36**. Contando os casos do arquivo: números distintos passados a `pg_temp.ce` são 34 (1–8, 10–14, 20–35, 40–44; o 41 aparece duas vezes porque um dos dois ramos do `begin/exception` roda), mais a linha 90 do rollback: 35. Ou o número do registro está errado, ou a execução registrada foi de outra versão do arquivo. Corrigir o número (ou dizer qual linha a mais apareceu).

#### m2 — A edge v2 nunca fez uma execução real; o cron de amanhã é a primeira, sem supervisão

`list_edge_functions`: `ob-cold-call-enrich` v1 publicada às 14:01:30 UTC, v2 às 14:33:52. O piloto (14:17) e o lote (14:23) rodaram na **v1**; a única execução da v2 é a simulação das 14:35. O que a v2 acrescentou (registro da execução, leitura do `request_id` de 64 bits pelo texto da resposta, log de formato) só foi exercitado por teste unitário. O registro não diz isso. Também: o bloco "Testes de integração" está marcado `[x]` e inclui "primeira execução agendada (4.9)", que ainda não aconteceu. Recomendo acompanhar a execução de 15/10 (consultas 3 e 1 da `011`, e o log `apollo_resposta_formato`) e só então marcar a 4.9.

#### m3 — `catch` com recaída silenciosa no corpo do disparo

`ob-cold-call-enrich/index.ts:147-151`: qualquer corpo que não seja JSON válido vira `{}` e a execução segue como simulação, com 200. O efeito é seguro (simula), mas um corpo truncado como `{"dry_run": false, "limit": 50` responde "deu certo, simulei" — exatamente o "silent fallback" que o `CLAUDE.md` do motor pede para evitar. Distinguir corpo vazio (padrões) de corpo inválido (400).

#### m4 — `retry_days` sem piso reabre pendentes e gasta de novo

`ob-cold-call-enrich/index.ts:126,131` aceitam `retry_days: 0`. Com 0, `010:89-95` deixa de excluir `pending`, `not_found` e `no_match`, e a mesma pessoa vai ao Apollo de novo no mesmo dia. Exige o segredo, mas é um parâmetro que gasta crédito sem aviso. Sugestão: piso de 7 (o mesmo do erro) ou 400 abaixo disso.

#### m5 — `credits_est` acumula entre tentativas; a consulta do ciclo soma o que não é do ciclo

`013:100` soma `credits_est` a cada nova tentativa da mesma linha, e `011:24` filtra o ciclo por `attempted_at` (a data da **última** tentativa). Quem for tentado de novo daqui a 90 dias leva os créditos da tentativa anterior para o ciclo novo. Hoje não afeta (todas as linhas têm `attempts = 1`). Também: `+8` só quando o número **escolhido** é celular (`013:191`), o que o README já chama de estimativa por baixo. Sugestão: guardar o crédito da tentativa atual separado do acumulado, ou documentar na consulta.

#### m6 — Duplicidade só por `coalesce(e-mail, LinkedIn)`

`010:111` agrupa por `coalesce(n_email, n_li, pk)`. Dois leads da mesma pessoa com e-mails diferentes e o mesmo LinkedIn caem em grupos diferentes, vão os dois ao Apollo no mesmo bloco, o Apollo devolve o mesmo `id` e as duas linhas de controle recebem o mesmo `apollo_person_id`. O webhook trata (o laço de `013:141-196` fecha as duas), mas o casamento é cobrado duas vezes e o `+8` é somado nas duas. Hoje não há nenhum `apollo_person_id` repetido (conferido). Sugestão: segunda partição por `n_li`, ou desduplicar pelo `id` do Apollo antes de abrir a tentativa.

#### m7 — `x-ob-secret` comparado com `!==`

`ob-cold-call-enrich/index.ts:144`. O webhook usa `safeEqual`; o disparo, não. É o padrão das outras edges do motor e o risco prático é baixo, mas a função já existe no arquivo vizinho.

#### m8 — Documentação desatualizada depois da entrega

- `INDEX.md:84` (linha "Alertas de saúde do motor") ainda diz **18 condições** e aponta `motor/ob_engine_alerts_campanha_parada.sql` como "detector vivo". Quem reaplicar esse arquivo remove o ramo 19 sem perceber. O comentário da própria função no banco também diz "18 condições".
- `INDEX.md:81` (linha do cold call) ainda diz que `ob_cold_call_phone_enrich` está **vazia** (tem 72 linhas) e manda "mover antes da tarefa 4.0" — o mesmo em `cold-call/CLAUDE.md:58`. O registro explica por que não moveu; o texto deveria dizer que a decisão está com o dono.
- O comentário da edge (`index.ts:194`, "projeta, não grava") e o registro da 4.5 ("nenhuma escrita") valem para a v1; na v2 a simulação grava uma linha em `ob_cold_call_enrich_runs`.
- O `git diff` do `INDEX.md` e do `CREDENCIAIS.md` mistura mudanças de outra feature (`conexoes/`, `APIFY_API_TOKEN`). Não é defeito desta tarefa, mas o commit precisa separar.

#### m9 — O rollback de `ob_engine_alerts()` não é executável como está

`014:17-19` e o README mandam "reaplicar o corpo de md5 `684c0890…` (engajamento/033)". Nenhum arquivo guarda esse corpo inteiro: a `033` também é uma emenda sobre o corpo anterior. Sugestão: um bloco `do $$ … $$` simétrico ao da `014`, que confere o md5 vivo `e3d4dba64da9901519fe4bf9e8af90ee`, corta o texto do ramo 19 e reaplica.

#### m10 — O que os testes não cobrem

- O cenário de M1 (webhook antes da tentativa) e os de M2 (tempo esgotado depois de cobrar; duas execuções).
- `celular marcado × fixo limpo` (M4).
- O ramo `checagem_falhou` de `ob_cold_call_enrich_alerts()` (`014:146-152`): é ele que protege o motor, e nenhum caso o força.
- A tentativa `found` por religação (`credits_est = 0`) só é testada na edge, com a RPC simulada; na `009` ela não aparece.
- Os casos "reentrega" e "desconhecido" da `008` só provam que o handler repassa o que a RPC simulada devolve; a prova real é a da `009` (23 e 24). Está correto, mas o registro apresenta os dois como cobertura do handler.

#### m11 — `SQLERRM` atravessa até a resposta HTTP e os logs

`ob-cold-call-enrich/index.ts:258,274,380,394` copiam o `erro` das RPCs para a resposta (que o `pg_net` guarda em `net._http_response`), e o webhook loga os `motivos` (`:163`). Hoje nenhuma das mensagens possíveis carrega dado pessoal (`ob_enrich_apply` não lida com telefone; os erros de conversão citam id ou posição), mas não há trava. Sugestão: devolver só um código (`erro_rpc`) e manter o texto no log de nível `error`, já sem dados.

## ✅ Destaques Positivos

- **Espelho honesto, provado byte a byte**: seis migrações com o mesmo md5 do texto aplicado; cinco corpos de função iguais aos arquivos vigentes; cron e edges iguais ao descrito.
- **Emenda segura no motor**: `014` só emenda se o corpo vivo tiver o md5 esperado, mantém atributos, permissões e comentário, e a `016` (caso 11) prova que o resto do corpo é o da `033`. A função nova nunca lança, e as três chaves de alerta são distintas (o reconciliador não aceita chave repetida).
- **Dinheiro tratado como dinheiro**: `dry_run` por padrão em todas as camadas, teto pelo pior caso, chamadas em série, configuração conferida antes de gastar, parada ao falhar a gravação, trava contra `max_credits` com dígito a mais.
- **Erros separados por natureza**: token ausente × falha ao ler; 401/403 × 429/5xx × outros 4xx; cada um com nível de log e código de saída próprios, como pede a lição do `CLAUDE.md` do motor.
- **Privacidade conferida na prática**: os logs reais das duas edges só têm contagens; o webhook repassa à RPC só os sete campos do número; a RPC nunca devolve telefone (caso 43).
- **Testes que rodam o código de produção**: a `008` importa o próprio `index.ts` no Node 24, sem cópia. Rodei: 43/43.
- **Desempenho medido e resolvido** (11,5 s → ~1 s, saída idêntica) e o limite de 8 s da API contornado só para esta função.
- **Registro franco**: os achados da execução (não-ligar, `request_id`, segredo exposto) estão escritos com a correção, e o segredo foi trocado no mesmo dia.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Convenções do `outbound_machine/CLAUDE.md` (MCP, Vault, falha fechada, `dry_run`, espelho) | ✅ |
| Lição "nenhum `catch` vazio / transitório × configuração" | ⚠️ (m3; M2 cenário 1) |
| Lição do `pg_net` (minuto do cron × drenagem) | ✅ (citada no `015`; o teto é por execução) |
| Não tocar no motor | ⚠️ exceção declarada e bem feita (`ob_engine_alerts`), documentação a acertar (m8) |
| SQL (`snake_case`, `security definer`, `search_path` fixo, `execute` só `service_role`, RLS) | ✅ |
| Edges (Deno, dependências injetadas, padrão `apollo-visitor-webhook`) | ✅ |
| REST/HTTP (códigos e contrato da TechSpec) | ✅ |
| Logging (sem dado pessoal; níveis por tipo de erro) | ✅ (m11 como prevenção) |
| Testes | ⚠️ (m1, m10) |
| Aderência à TechSpec (desvios declarados) | ✅ — os quatro desvios estão escritos e justificados |

## Recomendações

1. **M1** — inverter a ordem (tentativa antes do `ob_enrich_apply`). É a correção mais barata e tira o risco de perder número pago. Fazer antes ou logo depois do cron de 15/10.
2. **M3** — dar fim ao pendente e limitar a janela do alerta **antes de 16/10 ~14:23**, quando os 4 pendentes abrem o alerta; levar ao dono a pergunta dos 4 (esperar 90 dias, tentar em 7, ou desistir).
3. **M2** — marcar o bloco "em voo" antes de chamar o Apollo e impedir duas execuções simultâneas; avaliar o teto diário no banco.
4. **M4** — gravar a marca de não-ligar e corrigir a frase do README/registro; levar a decisão de descartar ou marcar ao dono.
5. Acompanhar a execução de 15/10 (m2) e só então marcar a 4.9 e o critério correspondente.
6. Acertar o placar da `009` (m1) e a documentação (m8, m9).
7. Itens restantes (m3–m7, m10, m11) quando a edge for republicada.

## Veredito

**MUDANÇAS SOLICITADAS** — o equivalente a "aprovado com ressalvas que precisam ser fechadas", não a "reprovado": nada precisa ser desfeito e o cron pode rodar amanhã. O que está no ar está correto, protegido e igual ao repositório; o teto foi respeitado e nenhum telefone foi sobrescrito. Os quatro pontos major são riscos de operação contínua: perder um número pago (M1), pagar duas vezes pela mesma pessoa (M2), um alerta que para de avisar a partir de 16/10 (M3) e uma ligação para um celular na lista de não-ligar sem que quem liga saiba (M4). M1 e M3 são pequenos e têm prazo; M2 e M4 pedem uma conversa com o dono.

## O que não foi verificado

- Não rodei as suítes `009` e `016` (gravam e desfazem); conferi os arquivos e contei os casos.
- Não chamei as edges, o Apollo nem a rota `webhook_result`; nada sobre o formato real da resposta além do que os logs de contagem mostram.
- Não comparei o código publicado das edges byte a byte com o arquivo (li os dois e são iguais à vista; o md5 local bate com o do README).
- Não li valores de `people.phones`, da reserva nem do Vault; o "nada sobrescrito" no lote vem do código, dos testes e do log do webhook (`people_ja_tinha: 0`), não de uma comparação de antes e depois.
- Do relatório de segurança do Supabase li só as linhas que citam objetos `cold_call`: as três tabelas da feature aparecem como "RLS sem policies" (intencional) e a view legada `cold_call_queue` como `SECURITY DEFINER` (fora desta tarefa).
- A primeira execução agendada (15/10) ainda não aconteceu.

## Tratamento do review (14/10/2026)

Feito na mesma sessão, antes da primeira execução agendada. Migração `017_ob_cold_call_enrich_review.sql` (md5 do texto igual ao aplicado, `c4a690f5…`), edge `ob-cold-call-enrich` v3 e as três suítes ampliadas e rodadas de novo, do arquivo.

| Achado | Tratamento | Prova |
|---|---|---|
| **M1** tentativa depois do `ob_enrich_apply` | A tentativa passou a ser gravada logo depois da resposta do Apollo, **antes** de criar a pessoa. A janela caiu para uma chamada ao banco. O `desconhecido` continua respondendo 202 (o número se perde se o webhook ganhar a corrida): guardar órfãos fica como melhoria, registrada no README. | `008`: "ordem por bloco = marca em voo → Apollo → tentativa → ob_enrich_apply" |
| **M2** Apollo cobra e nada fica registrado; execuções simultâneas | (a) **em voo**: cada bloco é marcado `error`/`apollo_em_voo` antes da chamada; sem resposta, a pessoa espera 7 dias (não é reenviada no dia seguinte). (b) `ob_cold_call_enrich_start`: uma execução **real** por vez (409), com trava `pg_advisory_xact_lock`. (c) **Teto diário** (450 por padrão, soma de pior caso das execuções reais do dia; `teto_diario` explícito para lote extra). (d) Sem conseguir marcar em voo, a edge não chama o Apollo. | `008` (em voo, 409, teto diário, marca falha → 0 chamadas); `016` casos 15–18; produção: 409 com execução aberta, nada gasto |
| **M3** alerta de 48 h travado | Janela de 48 h a 7 dias: o caso antigo fecha sozinho e não esconde um novo. Execução real aberta há mais de 10 min conta como erro no alerta de "duas execuções". A pergunta dos 4 pendentes (esperar, tentar em 7 dias ou desistir) foi para o dono. | `016` casos 2 (47 h × 49 h × 8 dias) e 14 |
| **M4** celular na lista de não-ligar ganha de direto limpo | A marca de não-ligar passou para **antes** do tipo na escolha, e a marca do número escolhido fica gravada em `phone_dnc`. Levar a marca à planilha (ou descartar o número) é decisão do dono e mudança da skill. | `009` casos 36 (celular marcado × direto limpo) e 37 (só há número marcado → grava e marca) |
| m1 placar da `009` | Corrigido no registro e no README: **41 linhas** (40 casos + rollback) depois dos casos novos. | — |
| m2 v2 nunca rodou de verdade | Dito no registro e no README: a **v3** também não fez execução real; a primeira é o cron de 15/10. O critério 4.9 fica pendente até lá. | — |
| m3 corpo inválido virava simulação | Corpo vazio = padrões; corpo que não é JSON = 400. | `008` |
| m4 `retry_days` sem piso | A edge recusa menos de 7. | `008`; produção: 400 |
| m5 `credits_est` | Documentado na consulta `011` como estimativa por baixo; o número oficial é o do Apollo. | — |
| m6 duplicidade só por `coalesce` | Segunda partição pelo LinkedIn normalizado. Saída da RPC idêntica antes e depois (hoje não há caso). | md5 da saída de `ob_cold_call_enrich_candidates` antes/depois da `017` |
| m7 `x-ob-secret` com `!==` | Comparação em tempo constante, como no webhook. | `008` |
| m8 documentação | `INDEX.md` (19 condições, aviso de que reaplicar arquivo antigo apaga o ramo 19, tabela não está mais vazia, mudança do plano com o dono), comentário de `ob_engine_alerts()` no banco, `cold-call/CLAUDE.md`, comentários da edge. O `git diff` misturado com a feature `conexoes` fica para quem for commitar (não commito, por regra). | — |
| m9 rollback do ramo 19 | `014_rollback_ob_engine_alerts.sql`: confere o md5 vivo, corta o ramo, confere que o resultado é o corpo da 033 e só então reaplica. Os dois md5 foram conferidos por leitura. | consulta de leitura em 14/10 |
| m10 lacunas | Acrescentados: celular marcado × fixo limpo; `checagem_falhou` (a tabela some dentro da subtransação e `ob_engine_alerts()` segue respondendo); `found` por religação na `009` (caso montado com pessoa `ZZ-TESTE`); ordem do M1 e os cenários do M2 na `008`. Continua sem teste: `duplicado` real e a corrida em produção. | `009` casos 45–46; `016` caso 19 |
| m11 `SQLERRM` na resposta | A resposta leva só códigos (`erro_rpc`, `erro_linha`); o texto do banco fica no log de erro. | `008` ("sem texto do banco na resposta") |

Placar depois do tratamento: `008` **49/49**; `009` **41 linhas OK** (40 casos + rollback); `016` **20 linhas OK** (19 casos + rollback). Nos dois arquivos SQL, uma rodada intermediária teve um esperado errado meu (o caso 14 da `009` contava pendentes absolutos e já havia 4 reais; o 19 da `016` não previa que a condição já aberta continua na saída junto do aviso) — corrigi o esperado e rodei o arquivo inteiro de novo.

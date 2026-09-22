# Review: Task 3.0 - Opt-out com dono único e refatoração do v1 (janela de manutenção 1)

**Revisor**: AI Code Reviewer
**Data**: 2026-09-16
**Arquivo da task**: 3_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A tarefa cria `ob_lead_opt_out(uuid[]) returns setof uuid`, o dono único de "pediu para parar", com as quatro fontes do
#35 e sem prioridade de motivo. A `ob_eng_lead_suppression` da rotina do v1, que está no ar, passa a chamar o dono no
lugar do predicado próprio. O patch foi aplicado numa janela de manutenção, com as duas rotinas reais pausadas das
12:46:19 às 13:05:12 UTC.

**Não achei nenhum caso em que o corpo novo e o antigo difiram, e as afirmações de fato do `3_task.md` se sustentam.**
Conferi cada uma de forma independente: pelo banco, pelos `statements` das migrations e pelos logs do Postgres, sem
depender da transcrição. O que ficou são observações menores:

- uma guarda de teste que não discrimina o `type='email'`, provada por mutante (m1);
- a guarda da migration, que confere o corpo e não os atributos (m2);
- duas propriedades do dono que sustentam o tick e não estão escritas em lugar nenhum (m3);
- imprecisões de registro (m5, m6 e m8).

Nada disso afeta produção hoje.

**A equivalência vale para todo lead, e a prova é mais forte do que a registrada:**

- A cópia congelada da `022` é igual **byte a byte** ao corpo gravado pela migration `ob_eng_lead_suppression_v1`, com
  md5 bruto `d0c3490c…` e 3.121 caracteres. Não é igual só pelo md5 normalizado, como a asserção 01 mostra.
- O resultado da supressão sobre os 744 leads das rotinas e sobre os 25.483 leads reais **ainda reproduz os hashes da
  captura das 12:35** (`5b1ed20d…` e `d23ccf40…`). Descobri a fórmula e recalculei agora, com o patch no ar.
- Uma sonda com ids duplicados, elemento `NULL`, id inexistente, array vazio e `NULL`, feita num único statement
  (mesmo snapshot), deu diferença zero.
- Pela semântica, as duas versões são equivalentes:
  - a CTE `base` do dono usa o mesmo predicado (`id = any`) sobre a PK;
  - o `union` do dono deduplica, então o `left join parou` não multiplica linha;
  - as duas funções são `stable`, e a interna usa o snapshot da externa;
  - as duas são `security definer` do mesmo dono (`postgres`), com tudo qualificado por `public.`.

**Desvio registrado, não defeito.** A tarefa pedia pausa fora da janela comercial. A pausa entrou 5 minutos nela
(13:00–13:05), por decisão explícita da Karime, e isso está registrado. Na prática, nenhum tick caiu dentro da janela
com as rotinas pausadas: os ticks foram às 12:49 e às 12:59, e o próximo, às 13:09, já pegou as rotinas religadas.

### Conferência dos fatos (leituras via MCP; toda escrita em transação desfeita por `raise`)

| Fato conferido | Como | Resultado |
|---|---|---|
| Suíte `021` rodada do arquivo salvo | envelope `execute v_src` com `md5(v_src)` impresso | ✅ `md5=cd69e968f8b8f4deaf8d9747ce01ad34` len 18050 = arquivo · **32/32** |
| Suíte `022` rodada do arquivo salvo | idem | ✅ `md5=16fc3e2b5a732188a75a2444bbf63b90` len 20576 = arquivo · **14/14** (11: 744 leads, 1 suprimido, diferença 0; 12: diferença 0) |
| Suíte `020` rodada do arquivo salvo | idem | ✅ `md5=818f9e258ca7802eca29b2aa0b8b4970` len 9545 = arquivo · **11/11** |
| Suíte `019` rodada do arquivo salvo | idem | ✅ `md5=95359a923b94bd43beaa1213579adda7` len 26404 = arquivo · **50/50** |
| Suítes 008–014 e 016 na janela | logs do Postgres (`PLACAR`/`ARQUIVO md5`) | ✅ as 8 aparecem entre 12:52:20 e 13:04:43, com os md5 da tabela do README (= versão LF do `HEAD`) e os placares registrados |
| Ensaios antes da janela | logs | ✅ `ENSAIO 021` às 12:33:17 (migration aplicada às 12:33:48) e `ENSAIO 022` às 12:41:55, os dois em rollback |
| Arquivo = banco (#111) | `drift.py` local × `pg_proc` normalizado | ✅ `ob_eng_lead_suppression` `b9fc8491…` (022), `ob_lead_opt_out` `6364d204…` (021), `ob_eng_load_targets` `a5fe76d3…` e `ob_eng_tick` `747aa370…` inalterados |
| `022` = migration aplicada | md5 do arquivo × `statements` de `ob_eng_lead_suppression_opt_out_v1` | ✅ **byte a byte** (`a0428f06…`, 8304) |
| `021` = migration aplicada | diff do `statements` | ✅ só o comentário do cabeçalho difere ("asercao 26" → "28" + 2 linhas "APLICADO…"), como o `3_task.md` declara |
| Corpo de antes = `009` | `statements` de `ob_eng_lead_suppression_v1` | ✅ nmd5 `679718…`; depois só houve `ob_eng_lead_suppression_comment_fix` (só comentário); nenhum `alter function` mexeu em atributo |
| Recorte "fora do predicado" | recalculado em Python sobre `009` e `022` | ✅ os dois dão `656c58f6…`; a região removida é exatamente `sup` + `parou` (+ a coluna `opt_out`) |
| Chamadores | `pg_proc.prosrc` + `pg_views` | ✅ só o `ob_eng_tick` chama a supressão (a menção em `ob_li_record_engagement` é comentário); ninguém chama o dono ainda, fora a supressão |
| "Cada fonte sozinha" é mesmo sozinha | `pg_trigger` em `ob_leads`/`ob_enrollments`/`ob_activities`/`ob_suppression`/`messages_received` | ✅ nenhum trigger (só `block_company` tem um, de `last_update`); nenhuma fixture liga uma segunda fonte em cascata |
| Contagens 34 × 33 × 140 | `ob_lead_opt_out` e supressão sobre todos os leads | ✅ 25.483 leads; o dono dá 34, a supressão dá 140 (33 opt-out, 97 responderam, 10 bloqueados); o 34º aparece como `empresa_bloqueada`; 0 dos 34 é alvo de rotina |
| Janela: pausa e retorno | `ob_alert_log` | ✅ `eng_lifecycle:paused` ×2 com `ts` 12:46:19 e `posted_at` 12:46:20; `activated` ×2 com `ts` e `posted_at` 13:05:12 |
| "Nenhuma reação saiu na janela" | `ob_eng_actions`, `ob_eng_events`, `ob_eng_targets` | ✅ 0 linha criada, atualizada ou reagida entre 12:46:19 e 13:05:13; última ação antes da pausa em 15/09 21:59; primeiras depois da volta às 13:09:01 (2 curtidas, Tiago 76 → 78) |
| Ticks durante a pausa | `cron.job_run_details` jobid 59 | ✅ 12:49 e 12:59 `succeeded`; 13:09 e 13:19 `succeeded` com o corpo novo em uso real |
| Resumo religado | `ob_eng_routines`, `ob_eng_accounts`, `li_senders` | ✅ 368 e 370 alvos, `linkedin_like`, 20 dias, `starts_at` intacto (12/09), fim 02/10 00:27 e 00:26, triagem ligada, 3 por pessoa e 1 por dia, teto 80 nas duas contas |
| Blindagem (#117) | `pg_proc` | ✅ dono: `sql`, `stable`, `security definer`, `search_path=public, pg_temp`, ACL `{postgres, service_role}`; supressão: atributos e ACL iguais aos da `v1` |
| Security Advisor | `get_advisors(security)`, saída inteira (79.702 caracteres) lida | ✅ zero menção a `ob_eng*`, `ob_li_*` ou `ob_lead_opt_out` |
| Chave da cadência | `ob_campaigns` | ✅ 0 campanha com `li_engagement_steps = true` |
| Sem resíduo | contagens diretas depois das minhas execuções | ✅ nenhum lead, campanha, empresa, supressão, conta, mercado, rotina ou função sintética |
| Custo do corpo novo (informativo) | sonda cronometrada, antigo × novo | lote de 100 (o tick usa `batch 50`, até 100 leads): 5–14 ms × 5–6 ms · 744 leads: 69 × 33 ms · 25.483 leads: 401 × 987 ms (o dono lê `ob_leads` de novo). Irrelevante para o tick, e coerente com o motivo do #53 para não refatorar a `008` |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/engajamento/021_ob_lead_opt_out.sql` | ✅ OK | 1 (m3, só documentação) |
| `v2/implementacoes/engajamento/021_ob_lead_opt_out.test.sql` | ⚠️ Problemas | 2 (m1, m7) |
| `v2/implementacoes/engajamento/022_ob_eng_lead_suppression_opt_out.sql` | ⚠️ Problemas | 1 (m2) |
| `v2/implementacoes/engajamento/022_ob_eng_lead_suppression_opt_out.test.sql` | ⚠️ Problemas | 2 (m5, m6) |
| `v2/implementacoes/engajamento/020_ob_li_funcoes_blindagem.test.sql` (asserção 11 e escopo) | ⚠️ Problemas | 1 (m4) |
| `v2/implementacoes/engajamento/009_ob_eng_tick.sql` (nota de corpo superado) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/README.md` (#130 nota, #131–#133, "Rodar os testes da 3.0") | ⚠️ Problemas | 5 (m3, m5, m6, m8d, m8e) |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 1 (m8b) |
| `v2/implementacoes/engajamento/tasks/prd-comentarios-linkedin/3_task.md` | ⚠️ Problemas | 3 (m5, m6, m8d) |
| `v2/implementacoes/engajamento/tasks/prd-comentarios-linkedin/tasks.md` (não alterado) | ⚠️ Problemas | 1 (m8a) |
| `v2/implementacoes/engajamento/CLAUDE.md` (não alterado pela 3.0) | ⚠️ Problemas | 1 (m8c) |
| Banco: `ob_lead_opt_out_v1`, `ob_eng_lead_suppression_opt_out_v1` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

Nenhum problema major encontrado.

### 🟢 Problemas Minor

**m1. As asserções 16 e 17 da `021` não guardam o `s.type = 'email'` da fonte 4.**
`021_ob_lead_opt_out.test.sql:110-114` (fixtures) e `:172-175` (asserções).

As duas fixtures usam `value` que **nunca** é igual ao e-mail normalizado do lead: uma URL do LinkedIn e o domínio
`t21dom.invalid`. Por isso passam com ou sem o filtro de tipo. Elas provam que ninguém acrescentou uma fonte por
LinkedIn ou por domínio (o "sem mais"), e isso vale. Mas nenhuma asserção prova o `type='email'` que a tabela do #131
declara.

Provei com uma sonda desfeita, usando um mutante do dono **sem** o filtro de tipo:

- com as fixtures no estilo da `021`, o mutante **não** devolve os leads, e as asserções passariam;
- com uma fixture discriminante (`('domain', '<e-mail do lead>', 'unsubscribe')`), o dono devolve `f` e o mutante
  devolve `t`.

O risco prático é baixo. A mutação deixa a função mais restritiva, e hoje `ob_suppression` só tem linhas `email`, todas
normalizadas. Ainda assim, é contrato sem guarda. Correção: um lead 24 com a fixture discriminante.

```sql
-- 24: linha de tipo NAO-email cujo value e o e-mail do lead: o tipo e parte da fonte
update public.ob_leads set email = '_t21_24@t21.invalid' where id = v_l[24];
insert into public.ob_suppression (type, value, reason) values ('domain', '_t21_24@t21.invalid', 'unsubscribe');
...
insert into _t21_res values ('33 ob_suppression so conta por type=email, mesmo com value igual ao e-mail',
  not pg_temp._t21_volta(array[v_l[24]], v_l[24]), null);
```

Isso também pede `generate_series(1, 24)`, `c_total := 33`, e manter o lead 24 fora do `v_esperado` da 24.

**m2. A guarda e a prova da migration `022` conferem só o `prosrc`.**
`022_ob_eng_lead_suppression_opt_out.sql:48-56` e `:134-154`.

O `create or replace` regrava `security definer`, `set search_path to 'public'` e `stable` a partir do arquivo. Se
alguém tivesse mudado um atributo por fora (um `alter function … set search_path`, por exemplo), a guarda passaria,
porque o corpo seria o mesmo, e o patch **apagaria a mudança em silêncio**. É o risco do #84, só que do lado dos
atributos.

Hoje não houve divergência: conferi que só `ob_eng_lead_suppression_v1` e `…_comment_fix` tocaram a função, e os
atributos batem. A asserção 05 da `022` confere os atributos **depois**, contra os valores esperados. Mas a garantia de
que "a migration inteira volta atrás" não cobre isso. Correção barata:

```sql
select md5(...), p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid)
  into v_nmd5, v_secdef, v_volatile, v_config, v_result
  from pg_proc p where p.oid = 'public.ob_eng_lead_suppression(uuid[])'::regprocedure;
if not (v_secdef and v_volatile = 's' and v_config = array['search_path=public']
        and v_result = 'TABLE(lead_id uuid, motivo text)') then
  raise exception 'ob_eng_lead_suppression_opt_out: atributos vivos divergiram (%, %, %, %)',
    v_secdef, v_volatile, v_config, v_result;
end if;
```

Vale a mesma checagem na prova, e vale registrar no molde do #132, que a 5.0 (`ob_tick`) e a 8.0 vão copiar.

**m3. Duas propriedades do dono sustentam o tick, e nenhuma está escrita.**
`021_ob_lead_opt_out.sql:44-45` e README #131.

- **Sem dependência registrada.** `pg_depend` sobre `ob_lead_opt_out` dá 0, porque corpo `language sql` com
  `$…$` não cria dependência. Um `drop function public.ob_lead_opt_out(uuid[])` ou um rename passam sem erro, e o
  próximo `ob_eng_tick` aborta. O tick não tem nenhum `exception when`, então falha fechado, mas **o motor inteiro
  para** a cada 10 minutos. O passo da 5.0 vai herdar o mesmo. A asserção 11 da `020` só acusa isso quando alguém roda
  a suíte. `begin atomic` criaria a dependência, mas deixaria o `prosrc` vazio e quebraria o `drift.py` (#111). Então
  a correção pragmática é documentar.
- **Uma linha por lead.** O tick faz `create unique index on tmp_eng_supp (lead_id)` sobre o retorno da supressão. Se
  o dono passar a devolver duplicata (um `union all`, por exemplo), o `left join parou` duplica a linha, o índice
  falha e o tick aborta. As asserções 22 e 26 da `021` são o que guarda isso, e hoje nada diz que elas são
  load-bearing.

Correção: um parágrafo no #131 ("renomear ou dropar exige mexer nos consumidores no mesmo passo; o dono devolve
exatamente uma linha por lead, porque o tick cria índice único sobre o retorno da supressão"). No cabeçalho da `021`,
basta citar as asserções 22 e 26 como guarda disso.

**m4. A `020` inclui o dono pela assinatura exata, e não pelo nome.**
`020_ob_li_funcoes_blindagem.test.sql:39` e `:64`.

`to_regprocedure('public.ob_lead_opt_out(uuid[])')` deixa de fora qualquer sobrecarga futura, como um
`ob_lead_opt_out(uuid)` de conveniência na 5.0. Essa sobrecarga nasceria **fora** da guarda, contra o princípio do
próprio arquivo ("a função que a 4.0, a 5.0 ou a 6.0 criarem já nasce dentro da guarda"). Correção:

```sql
select array_agg(p.oid) into v_escopo
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and (p.proname like 'ob\_li\_%' or p.proname = 'ob_lead_opt_out');
```

A checagem nominal de `v_optout` nas asserções 01 e 11 continua como está.

**m5. "No mesmo instante" é mais forte do que o comparador entrega.**
`022_ob_eng_lead_suppression_opt_out.test.sql:20-21` e `:67-79`, `README.md:2244`, `3_task.md:134`.

`_t22_diff` roda **dois** `EXECUTE`, e em READ COMMITTED cada um tem snapshot próprio. Se o tick de e-mail ou o webhook
de resposta fizer commit entre os dois, aparece diferença falsa. A suíte fica vermelha à toa, mas nunca verde por
engano. A frase deveria dizer isso. A alternativa é comparar num statement só, ao custo de rodar cada função duas
vezes:

```sql
execute format($q$
  select count(*)::int from (
    (select lead_id, motivo from %1$s($1) except all select lead_id, motivo from %2$s($1))
    union all
    (select lead_id, motivo from %2$s($1) except all select lead_id, motivo from %1$s($1))) d
$q$, p_a, p_b) into v using p_ids;
```

**m6. A asserção 12 da `022` conta os leads sintéticos junto.**
`022_ob_eng_lead_suppression_opt_out.test.sql:309-314`.

A asserção roda depois do cenário sintético. O detalhe impresso é `leads=25499` (os 25.483 reais mais os 16
sintéticos), e `por_motivo` sai 38/100/15, com as 13 linhas sintéticas somadas. O `README.md:2245` e o
`3_task.md:54` dizem "os 25.483 leads" como se fossem os da comparação. Os números 25.483/140 vêm da captura das 12:35,
que eu reproduzi. A asserção 11 também não exige `suprimidos > 0`: hoje é 1, e com 0 seria zero contra zero.

Correção: `v_ids := array(select l.id from public.ob_leads l where l.id <> all (v_s));` na 12, e ajustar a frase do
README.

**m7. Variável declarada e nunca usada.**
`021_ob_lead_opt_out.test.sql:41` declara `v_lote uuid[]`. Remover.

**m8. Registros desalinhados.**

- **a.** `tasks.md:18` ainda está `[ ] 3.0`, enquanto o `3_task.md` diz "concluída" e o `INDEX.md:78` diz "prontas".
  Marcar depois de tratar este review, com o resumo no padrão da 1.0 e da 2.0.
- **b.** `INDEX.md:78` diz "`017`–`022` aplicadas", mas a `020` é só suíte. As migrations são `017`, `018`, `019`,
  `ob_li_review_2_0`, `021` e `022`.
- **c.** `engajamento/CLAUDE.md:27` ainda diz que `prd-comentarios-linkedin` está "specced, not built", e a linha 32
  diz "(001–016)". Desde a 2.0 há migrations aplicadas, e a 3.0 **mudou uma função viva do v1**. Quem abrir esse
  arquivo primeiro não vai saber disso.
- **d.** A `015` aparece como "recusa no SETUP" (`3_task.md:169`, `README.md:2281`). Não achei nos logs do Postgres de
  2026-09-16 nenhuma execução da `015`: nem `SETUP:`, nem `AMBIENTE IMPROPRIO`, nem `PLACAR 10.2`. As outras 12
  execuções da tarefa aparecem todas, com md5. A conclusão "não executável" está certa (conferi as 3 contas `br`
  inativas). O texto deveria dizer "não rodada: pré-condição conferida por consulta", ou anexar o md5 da tentativa.
- **e.** Opcional: o #53 (`README.md:743`) ainda descreve a supressão como quem "encoda os mesmos predicados". Uma nota
  "(desde a 3.0 o opt-out vem do dono, #131)", como a que a 3.0 pôs no #130, evita ler um contrato superado.

## ✅ Destaques Positivos

- **A cópia congelada é o método certo, e foi feita com rigor.** Ela prova a equivalência de resultado no mesmo lote,
  em todos os leads, e não por hash de dois instantes. É igual byte a byte ao corpo da migration original, e o canário
  (mutante `opt_out` → `ja_respondeu`, diferença 10) prova que o comparador enxerga.
- **O arquivo `022` é a própria migration** (md5 igual ao `statements`). Guarda, corpo inteiro e prova rodam numa
  transação só. O recorte "fora do predicado" é honesto: recalculei dos dois lados, e o que ele apaga é exatamente
  `sup` e `parou`. O corpo inteiro fica fixado pelo md5, então o recorte não esconde nada.
- **Ensaio antes da janela**, com migration e suíte numa transação desfeita (12:41:55), e aplicação real só com as
  rotinas pausadas. A janela só executou o que já tinha passado.
- **A janela foi conduzida pelo gesto normal**, com simulação antes de pausar e de religar, conferência do `pg_net` e
  captura do resumo por consulta. Essa última veio de uma observação que merece o contrato #133: `ob_eng_activate(id,
  true)` numa rotina ativa devolve `ja_estava` sem o resumo. Os horários conferem com `ob_alert_log`, com
  `cron.job_run_details` e com os logs.
- **As fixtures de "cada fonte sozinha" são mesmo sozinhas.** Não há trigger em cascata nas tabelas de origem, e a
  asserção 18 (e-mail em branco contra valor vazio na lista) discrimina o `nullif`. Sem ele, ela reprova.
- **A 21 da `021` documenta em teste por que o dono existe**: o motivo único esconde o opt-out atrás do bloqueio. O
  achado real (1 dos 34 leads com opt-out aparece só como `empresa_bloqueada`) foi medido e registrado para a 5.0.
- **Honestidade de registro.** A divergência de comentário entre o arquivo `021` e o texto aplicado foi declarada. O
  defeito de compilação pego no ensaio (`returning … into v_enr[i]`) também foi registrado, com a causa.
- **O par simétrico (#53) foi respeitado.** A `008` ficou intocada de propósito. A 28 da `021` e a 13 da `022` usam
  contagem esperada, não zero contra zero, e a 06 da `022` fixa onde o predicado de quatro fontes pode morar.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (convenções SQL do subsistema: comentários pt ASCII, constantes nomeadas para md5, `do $bloco$` rotulado) | ✅ |
| Contratos do subsistema (#35, #41, #53, #84, #111, #117) | ✅ |
| Segurança operacional (janela #60/#69, dry-run antes de mutar, rotinas religadas com o mesmo resumo) | ✅ |
| TypeScript/Node.js | N/A |
| REST/HTTP | N/A |
| Logging | N/A |
| React | N/A |
| Testes | ⚠️ (m1, m5, m6: guardas que passam por motivo mais fraco que o declarado; nenhuma dá falso verde hoje) |

## Recomendações

1. **m1:** acrescentar à `021` a fixture discriminante de `type` e rodar a suíte do arquivo de novo (33/33).
2. **m2:** pôr os atributos na guarda e na prova da `022`, e no molde do #132, antes que a 5.0 o copie para o
   `ob_tick`.
3. **m3:** registrar no #131 as duas propriedades que sustentam o tick (existir com esse nome e assinatura; uma linha
   por lead).
4. **m4:** incluir o dono no escopo da `020` pelo nome, para cobrir sobrecargas.
5. **m5 e m6:** ajustar o texto de "mesmo instante" e tirar os sintéticos da asserção 12 (ou corrigir "25.483" no
   README).
6. **m7:** remover a variável `v_lote`.
7. **m8:** marcar a 3.0 em `tasks.md`, corrigir o INDEX ("aplicadas"), atualizar o `engajamento/CLAUDE.md` e reescrever
   a linha da `015`.

Os itens 1, 2, 4, 6 e o m6 mudam arquivos de suíte ou de migration. O item 2 muda só o arquivo `022` (a migration já
aplicada não precisa ser reaplicada). Depois, as suítes alteradas precisam rodar de novo **do arquivo**, com o md5
registrado (#90/#110). Nenhuma delas exige janela: a `020`, a `021` e a `022` rodam com rotina no ar.

## Veredito

**APROVADO COM OBSERVAÇÕES.**

O objetivo da tarefa foi cumprido e provado:

- **O dono é único.** As quatro fontes, sem mais nem menos, estão no dono, e o predicado só existe nele e na cópia
  registrada da carga.
- **A supressão do v1 dá o mesmo resultado para todo lead.** Provei de três jeitos independentes: pela cópia congelada
  igual byte a byte, pelos hashes das 12:35 reproduzidos agora e por uma sonda com duplicatas e `NULL`.
- **A blindagem está no lugar.**
- **A janela foi conduzida sem nenhuma reação**, com as rotinas religadas no mesmo estado.

Os achados são todos menores: guardas de teste mais fracas do que o texto diz, uma guarda de migration que não olha
atributos, propriedades implícitas do dono e desalinhamentos de registro. Nenhum afeta produção hoje, e nenhum bloqueia
a 4.0.

Próximo passo: tratar m1–m8 (m8a por último, ao marcar a tarefa), rodar de novo do arquivo as suítes que mudarem, e só
então fechar a 3.0 em `tasks.md`.

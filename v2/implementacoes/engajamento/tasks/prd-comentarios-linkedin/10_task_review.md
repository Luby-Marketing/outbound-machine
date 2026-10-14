# Review: Task 10.0 - E2E, go-live, piloto e publicação do plugin (parte entregue)

**Revisor**: AI Code Reviewer
**Data**: 2026-09-22
**Arquivo da task**: `10_task.md`
**Escopo revisado**: 10.1, 10.3, 10.5 e a parte entregue da 10.2 (+ a correção da asserção 28 da `017` e as
decisões A1/A3). As subtarefas 10.4, 10.6, 10.7 e 10.8 estão **fora do escopo deste review** por decisão
declarada e correta — ver § "As ausências".
**Status**: **APROVADO COM OBSERVAÇÕES**

---

## Resumo

A entrega faz o que se propõe e **a cadeia de evidência é real e reproduzível**. Reconferi no banco
(`pbvjsixlqnuzcnqahbxu`, somente leitura) e nos arquivos, e **nenhum número do relato ou do `GO-LIVE` se
provou falso**. Em particular:

- O **`035` rodou do arquivo que está no disco**: o log do Postgres tem
  `[ARQUIVO md5 035] 69d84c3608257bed04a5b4577576993c bytes=48926` às **18:57:07 UTC** e
  `PLACAR 035 … 48/48 PASS` às **18:57:09 UTC**; o `md5sum` do arquivo hoje dá exatamente esse hash e esse
  tamanho. O placar é atribuível aos bytes salvos, que é o padrão #90/#110.
- O log também mostra as **6 rodadas** (44.664 → 45.637 → 45.691 → 45.842 → 46.078 → 48.926 bytes) e a lista
  de falhas da penúltima (41/48). **Auditei as 7 correções uma a uma: nenhuma afrouxou garantia de produto** —
  quatro corrigiram uma expectativa errada sobre o contador de um tick **global**, uma corrigiu o cenário (faltava
  um tick para executar o `end`), e **duas ficaram mais fortes** (a 24 passou a fixar o nome do CHECK; a 33 passou
  a testar os dois lados da agenda).
- A dúvida do `>= 1` **não é folga**: o `ob_tick` seleciona com `LIMIT p_batch_size` e itera o resultado; com
  `p_batch_size = 1` processa **no máximo uma** matrícula (o próprio log da rodada 41/48 mostra `processed: 1`),
  então todo contador vale 0 ou 1 e `>= 1` é idêntico a `= 1`.
- Os 13 itens do checklist do `GO-LIVE` conferem contra o banco, inclusive **edge publicada = snapshot byte a
  byte** (baixei a v7 e comparei: 136.417 bytes, `2ddb879d…` nos dois lados) e **espelho vivo do
  `ob_engine_alerts`** (extraí o corpo do arquivo e o md5 deu `684c0890f6a635647255adead89ef2ef`, igual ao
  `prosrc`).
- Rodei as **6 suítes Node** dos arquivos agora: 182/182, 79/79 mutantes pegos, 56/56, 56/56, 67/67, 32/32 —
  exatamente o quadro de §1.2.

O que encontrei são **4 problemas major e 13 minor, todos em teste e documentação** — nenhum em produto, nenhum
capaz de atrasar a piloto. O padrão comum dos major é o mesmo de reviews anteriores desta feature: **uma asserção
cujo título afirma mais do que o corpo prova**. Três delas passariam mesmo com o defeito que dizem vigiar.

---

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `v2/implementacoes/engajamento/035_e2e_passos_engajamento.test.sql` | ⚠️ Problemas | 3 major, 7 minor |
| `v2/implementacoes/engajamento/GO-LIVE-comentarios-linkedin.md` | ⚠️ Problemas | 1 major, 4 minor |
| `v2/implementacoes/engajamento/017_ob_li_engagements_schema.test.sql` (asserção 28) | ✅ OK | 0 — correção certa, ver 🟢 M-6 |
| `v2/implementacoes/engajamento/032_ob_engine_alerts_li_engage.test.sql` (decisão A3) | ⚠️ Problemas | 1 minor (marcador ausente) |
| `tasks/prd-comentarios-linkedin/10_task.md` (§ "Resultado parcial") | ✅ OK | 0 — relato confere com o banco e com os logs |

---

## O que eu reconferi, e deu certo

Registro primeiro o que **está certo**, para que o que vem depois seja lido no tamanho que tem.

| Afirmação | Como reconferi | Resultado |
|---|---|---|
| `035` = 48/48, do arquivo, `69d84c36…`, 48.926 bytes | `query_logs` (`%PLACAR 035%`, `%ARQUIVO md5%`) + `md5sum` do disco | ✅ idêntico |
| `017` 55/56 → **56/56** com `9c8d3438…` | log 17:52:35 (55/56, falha nomeando `family_class_check`) e 18:12:30 (56/56, md5 = arquivo atual) | ✅ |
| `027` = **24/25**, falha só na asserção 24 | log 17:49:18 | ✅ a suíte está certa; o banco divergiu |
| `033` = **50/50** contra `684c0890…` | log 17:57:44 `SUITE 033 ENCERRADA COM ROLLBACK (placar 50/50)` | ✅ |
| `032` = **40/44** | log 17:53:43 | ✅ |
| `008` 72/72 e `016` 10/10 do v1 | logs 18:34:02 e 18:30:15, md5 `3477d021…` / `05334d31…` | ✅ (bytes do log = arquivo com CRLF→LF, coerente com #116) |
| 6 suítes Node | **rodei agora**, dos arquivos | ✅ 182/79/56/56/67/32 |
| Chave desligada em 32 campanhas; 0 passo novo; 3 tabelas vazias | `execute_sql` | ✅ exatamente 32 / 0 / 0 / 0 / 0 |
| Tetos 30/15/8 nas 13 contas; balde 20 com recarga 60/h nas 9 ativas | `execute_sql` | ✅ um único trio distinto |
| Edge `ob-li-engage` v7 publicada = snapshot | baixei por `get_edge_function` e comparei bytes | ✅ 136.417 / `2ddb879d4f799df9e340aa2ea3ffd117` nos dois |
| `ob_engine_alerts` = espelho vivo, byte a byte | extraí o corpo do `.sql` entre `as $function$…$function$` | ✅ `684c0890f6a635647255adead89ef2ef` = `md5(prosrc)`; 17 `union all` |
| `ob_tick` = patch da 5.0 | `md5(prosrc)` e o normalizado do #111 | ✅ `c2445bab…` bruto, `aab0265b…` normalizado |
| Arquivo = banco nas funções | rodei o `drift.py` do #111 e a consulta-espelho | ✅ **todas** as funções com snapshot batem (ver 🟢 M-9 sobre a contagem) |
| Cron da leitura: jobid 64, `37 * * * *` | `cron.job` | ✅ |
| Sonda `ob-li-engage-probe` ainda publicada | `list_edge_functions` | ✅ ACTIVE v7 |
| **A1**: `ob_tick_linkedin` em `*/2 * * * 1-5` | `cron.job` jobid 33 | ✅ |
| **A1**: derivou em **18/09 às 20:32 UTC** | primeira execução do jobid 33 em minuto fora de `5,15,…,55`: `2026-09-18 20:32:00.147882+00` | ✅ ao segundo |
| **A1**: volume diário igual, janela comprimida | `ob_activities`/`li_invite_sent`, 14 dias | ✅ 52–57 convites antes, 55 depois; span 90–490 min → **62 e 72 min** |
| **A1**: espaçamento 3/5/15 min por conta | `prosrc` de `ob_li_reserve_engagement` | ✅ literal no corpo vivo |
| **§3.2**: matrículas por conta | a própria consulta do doc | ✅ 4.342 / 152 / 101 / 84–37 (Tiago 223 hoje, ver 🟢 M-12) |
| **§1.2**: `008` passou "com 1 de margem" | 9 contas ativas, 7 ociosas, exige 6 | ✅ |

Sobre a **"maior rajada em 10 min de 5 para 13"**: confere com **balde fixo de 10 min** em dias de volume
comparável (14/09 = 5, 17/09 = 5, 18/09 = 8 → 21/09 = 11, 22/09 = 13). Com **janela deslizante** de 10 min o
pré-deriva já chegava a 14 (16/09 e 18/09) e a 24 (15/09, dia atípico de 126 convites). Ou seja: o número está
certo para a métrica usada, mas **é sensível à métrica**. Vale uma nota de rodapé no doc, não é achado.

---

## Problemas Encontrados

### 🔴 Problemas Críticos

**Nenhum problema crítico encontrado.** Nada foi publicado, nenhuma migration foi aplicada, nenhuma campanha
mudou e a feature segue inerte — reconferido no banco. A suíte `035` roda em transação que aborta e prova, na
asserção 01 e antes de tudo, que `net.http_post` é transacional, parando ali se não for.

---

### 🟡 Problemas Major

#### M-1 — A asserção 36 (RF-40) não prova a metade negativa: os três eventos que ela proíbe não existem no motor

**Arquivo**: `035_e2e_passos_engajamento.test.sql:626-633`

```sql
select count(*) into v_n from public.ob_activities a
 where a.enrollment_id = v_e_unc and a.event_type in ('reply_received','email_replied','li_reply_received');
...
insert into _t35_res values ('36 RF-40: a resposta ao comentario NAO e resposta da campanha - nenhum evento de resposta e a matricula segue',
  v_n = 0 and v_enr.status <> 'replied' and exists (... 'li_comment_reply_received'), ...);
```

**Por que é real.** Reconferi no banco: `ob_activities` tem **27 `event_type` distintos** e **nenhum dos três
nomes da lista está entre eles**. Os eventos que o motor realmente escreve quando um lead responde a uma campanha
são **`enrollment_stopped_reply`** (79 linhas) e **`reply_received_no_stop`** (27 linhas). `reply_received` no
repositório é **nome de transição** de `ob_li_record_engagement` (`029:203,349`), nunca um `event_type`;
`email_replied` e `li_message_replied` só aparecem em `002_unified_sequence.sql`, que é o **rascunho superado**,
e têm 0 linhas. Portanto `v_n = 0` é **vacuamente verdadeiro**: se o caminho de resposta ao comentário passasse a
gravar `enrollment_stopped_reply`, a asserção continuaria verde. O que a salva hoje é o segundo conjunto,
`v_enr.status <> 'replied'` — esse é guarda de verdade, porque `'replied'` é valor válido do CHECK de
`ob_enrollments.status`.

Isso importa porque a asserção 36 é **a única** que vigia a promessa mais delicada do RF-40 ("não conta como
resposta para a campanha, que segue") dentro do E2E.

**O que fazer.** Trocar a lista pelos nomes vivos e, de preferência, medir o delta em vez de uma lista fixa:

```sql
-- antes do bloco de resposta
select count(*) into v_q0 from public.ob_activities where enrollment_id = v_e_unc;
-- depois
select jsonb_object_agg(event_type, n) into v_j from (
  select event_type, count(*) n from public.ob_activities
   where enrollment_id = v_e_unc group by 1) x;
-- asserção: o ÚNICO evento novo é li_comment_reply_received
```

ou, no mínimo:
`a.event_type in ('enrollment_stopped_reply','reply_received_no_stop')`.

---

#### M-2 — A asserção 45 diz "teto lido da conta (não um número fixo)" e usa exatamente os números fixos

**Arquivo**: `035_e2e_passos_engajamento.test.sql:179, 697-701`

```sql
values (c_a, '_t35 conta A', c_mkt, true, 'ACoT35A', 50, 50, 60, now(), 30, 15,  8, 80),
...
insert into _t35_res values ('45 RF-43: cota por conta E por tipo, com o teto lido da conta (nao um numero fixo)',
  (v_j#>>'{visita,teto}')::int = 30 and (v_j#>>'{curtida,teto}')::int = 15
  and (v_j#>>'{comentario,teto}')::int = 8 ...);
```

**Por que é real.** A conta sintética `_t35_a` nasce com **30 / 15 / 8** — os mesmos valores que as 13 contas de
produção carregam hoje (reconferido: um único trio distinto no banco) e os mesmos que o RF-21 e o `CLAUDE.md`
citam. Se `ob_li_engagement_status` tivesse os tetos **codificados**, a asserção passaria identicamente. Ela é
tautológica em relação ao que seu próprio título afirma. A única conta com teto fora do padrão do cenário é
`_t35_teto` (comentário 0), e a asserção 45 não olha para ela.

**O que fazer.** Dar à conta A tetos deliberadamente improváveis e fixá-los:

```sql
values (c_a, '_t35 conta A', c_mkt, true, 'ACoT35A', 50, 50, 60, now(), 23, 11,  6, 80),
...
  (v_j#>>'{visita,teto}')::int = 23 and (v_j#>>'{curtida,teto}')::int = 11
  and (v_j#>>'{comentario,teto}')::int = 6
```

(atenção: mudar o teto de comentário para 6 não afeta nada mais do cenário — o máximo que a conta A usa é 2.)

---

#### M-3 — A asserção 35 (LGPD) não consegue falhar

**Arquivo**: `035_e2e_passos_engajamento.test.sql:621-624`

```sql
insert into _t35_res values ('35 resposta do lead: grava SO id e horario (LGPD - o texto da resposta nunca entra no banco)',
  v_row.lead_replied_at is not null and v_row.reply_comment_id = '7512000000000000001'
  and row(v_row.*)::text not like '%reply_text%', ...);
```

**Por que é real.** `row(v_row.*)::text` renderiza os **valores** da linha, não os nomes das colunas — sai
`(uuid,comment,uuid,…)`. A condição só dispararia se algum **valor armazenado** contivesse literalmente a
cadeia `reply_text`. A afirmação que ela quer sustentar ("o texto da resposta nunca entra no banco") é uma
afirmação **sobre o esquema**. Ela é verdadeira — conferi as 30 colunas de `ob_li_engagements` e nenhuma é
`reply_text` — mas **a asserção não a estabelece**. É o mesmo padrão do achado "proxy de coluna" do review da
7.0.

**O que fazer.** Afirmar contra o catálogo, como a `020` já faz para blindagem:

```sql
select count(*) into v_n from information_schema.columns
 where table_schema='public' and table_name='ob_li_engagements'
   and column_name ~ '(text|body|conteudo|content)' and column_name <> 'comment_text';
-- asserção: v_n = 0  (só o NOSSO comentário é texto guardado)
```

---

#### M-4 — O `GO-LIVE` (B3 / A1) afirma que a curtida não acelera; ela acelera, pela mesma conta que diz que a visita acelera

**Arquivo**: `GO-LIVE-comentarios-linkedin.md:124` (e `10_task.md:144`)

> "Para os passos novos o freio é outro — o espaçamento por conta de **3/5/15 min** — então **comentário e
> curtida não aceleram**; a **visita** sim (3 min de espaçamento contra os 10 min do cron antigo)"

**Por que é real.** Conferi no corpo vivo de `ob_li_reserve_engagement`: o espaçamento é **por (conta, ação)** —
`visit 3 min`, `like 5 min`, `comment 15 min`. E `now()` em plpgsql é o **timestamp da transação**, então dentro
de um mesmo tick a segunda reserva da mesma conta/ação sempre é recusada: **no máximo uma ação por conta, por
tipo, por execução do cron**. Logo o teto de ritmo é `max(espaçamento, período do cron)`:

| Ação | Espaçamento | Cron `5,15,…,55` (10 min) | Cron `*/2` | Efeito |
|---|---|---|---|---|
| visita | 3 min | 1 a cada **10 min** | 1 a cada **3 min** | ≈ **3,3×** — o doc diz isso |
| **curtida** | **5 min** | 1 a cada **10 min** | 1 a cada **5 min** | **2×** — o doc diz que *não* acelera |
| comentário | 15 min | 1 a cada 20 min (15 caindo na grade de 10) | 1 a cada 16 min | 1,25× — aqui "não acelera" é essencialmente certo |

A regra que o próprio doc aplica à visita ("3 min de espaçamento contra os 10 min do cron antigo") vale igual
para a curtida: **5 < 10**. O volume diário não muda (os tetos 30/15/8 continuam), mas a **densidade de rajada**
dobra — e é justamente densidade o que a restrição do PRD trata ("o LinkedIn soma as curtidas da conta, de rotina
e de campanha: 80 + 15 = 95/dia"), nas mesmas contas de onde a rotina do v1 curte pelo cron dela, que não mudou
(`9,19,…,59`, jobid 59, conferido).

**A conclusão de A1 não cai.** Para a piloto (3 a 5 leads, `daily_comment_cap` 5) o período do cron nunca é a
restrição que morde — 5 comentários com 15 min de espaçamento saem em ~1 h com qualquer dos dois crons; 5 visitas,
em 15 min em vez de 50. **A piloto pode rodar.** O problema é que essa frase é exatamente a que seria copiada para
o `CLAUDE.md` da raiz, para a `027` e para o contrato do plugin se a Karime escolher "aceitar a deriva" — e lá
ela estaria errada.

**O que fazer.** Reescrever a célula B3:

> "…o freio é o espaçamento por conta (3/5/15 min). **Visita e curtida aceleram** (3 e 5 min contra os 10 min do
> cron antigo — até 3,3× e 2× o ritmo máximo por conta), **o comentário praticamente não**, porque o freio dele
> (15 min) já era maior que o cron. O **volume diário** não muda em nenhum dos três: quem o limita é o teto
> 30/15/8. O que muda é a densidade — relevante para a soma de curtidas com a rotina do v1 (80 + 15 = 95/dia),
> que agora chega mais concentrada."

---

### 🟢 Problemas Minor

#### M-5 — O E2E declara um mercado fechado e nunca o usa: a janela não é exercitada

`035:47,174` — `c_mkt_f` (`_t35_fechado`, `active=false`) é declarado, inserido e **não aparece em nenhuma
asserção** (grep: 2 ocorrências, ambas declarações). O cabeçalho o chama de "o contraponto"; ele é fixture morta.
Consequência real: **nenhuma asserção prova que um passo de engajamento é recusado/adiado fora da janela** — e
"100% dos passos dentro da janela" é um dos critérios de seguir da piloto (§3.5) e tem consulta própria (§5.4).
A janela está coberta na `026` (51/51), então não é buraco de produto; é buraco da cobertura que o E2E anuncia.
**Fazer**: usar `c_mkt_f` em uma asserção (conta no mercado fechado → o passo adia e `next_run_at` vai para a
próxima abertura) ou remover a fixture.

#### M-6 — Curtida **pulada** não está na matriz pedida pela 10.0

A 10.0 pede "visita, curtida e comentário **concluídos, pulados e `uncertain`**". O `035` entrega: visita
concluída (18) e pulada (13); curtida concluída (21) e **nenhuma pulada**; comentário concluído (23), pulado
(11, 12) e `uncertain` (27). A ausência de `uncertain` para visita e curtida é **defensável por desenho** — o
`uncertain` existe porque um POST de comentário pode ter chegado, e repetir visita/curtida é inócuo — mas
**curtida pulada é caminho real**: o RF-33 diz que "duro no post impede curtida e comentário naquela
publicação", e é essa asserção que provaria que a triagem própria do passo de curtida roda. **Fazer**: uma
matrícula a mais, com o passo de curtida recebendo `discarded`/`skipped` com `family='tema_sensivel'`.

#### M-7 — A asserção 16 ("a conta NUNCA troca") não pode falhar neste cenário

`035:400-405`. Todas as matrículas `_t35` estão fixadas em `c_a`, menos `v_e_cap` (`c_teto`) — e a asserção 14
já provou que `v_e_cap` não tem linha `queued/in_flight/done`. Além disso o cenário **não cria
`ob_campaign_senders`**, então não existe segunda conta para a qual o passo pudesse trocar. A metade
comportamental (`dispatched = 1`) é real; `trocadas = 0` é vazia. O conteúdo de fato do RF-21 já está na 14 (no
teto, adia e **mantém** `c_teto`). **Fazer**: registrar duas contas na campanha, ou tirar o conjunto e o título.

#### M-8 — A asserção 10 nunca prova que a empresa está de fato bloqueada

`035:287-296`. Ela insere `block_company('_T35 Cliente Ativo SA','cliente',true)` e afirma que o passo aconteceu
assim mesmo. Se a fixture **não casasse** (`name_norm` é coluna `GENERATED` = `norm_name(company_name)`, e
`norm_name` remove o sufixo societário), a asserção passaria pelo motivo errado. Ela casa — conferi:
`norm_name('_T35 Cliente Ativo SA')` = `t35 cliente ativo`, o mesmo da empresa do lead — mas a suíte não checa.
A metade do `position('block_company' in prosrc) = 0` compensa em parte (é sonda de texto-fonte, não de
comportamento). **Fazer**: acrescentar a premissa, no espírito da asserção 01, que aborta quando a premissa
falha — `public.is_blocked(...)` tem de dar verdadeiro **antes** de a ausência de barreira significar alguma
coisa.

#### M-9 — A asserção 30 aceita qualquer `23505`, enquanto a irmã 24 fixa o nome

`035:573-574` — `v_txt like '23505/%'`. A `ob_li_engagements` tem **quatro índices únicos**
(`uidx_ob_li_eng_comment_slot`, `_like_slot`, `_step_pending_slot`, `_visit_slot`) mais a PK. Hoje só o
`comment_slot` pode disparar para aquela linha (conferi os predicados parciais), mas a asserção ficaria verde com
qualquer um. É o contrato #109 aplicado de forma inconsistente dentro do mesmo arquivo — a asserção 24, seis
linhas antes, fixa `23514/ob_li_engagements_comment_done_check`. **Fazer**:
`v_txt = '23505/uidx_ob_li_eng_comment_slot'`.

#### M-10 — A asserção 23 diz "idioma do PASSO" mas o idioma vem da fixture

`035:473-497`. O patch `ready` é montado à mão com `post_language='en', comment_language='pt-BR'`; o escritor
apenas persiste o que recebeu. A asserção prova **persistência**, não a decisão de idioma — que mora na edge e
está coberta pela suíte Node ("comentário no idioma do passo, também sobre post em outra língua", techspec
§ Testes unitários; 182/182 rodado agora). O título afirma mais do que o corpo prova. **Fazer**: retitular, ou
ler o idioma de `ob_steps.content->>'language'` na própria asserção, para que uma divergência passo↔ledger
reprove.

#### M-11 — A asserção 37 executa ela mesma o encerramento que o título atribui ao opt-out

`035:635-641`. O título é "opt-out depois do comentário **ENCERRA** o acompanhamento (decisão 12)", mas a suíte
chama `ob_li_record_engagement(v_id,'watch_expired','{"motivo":"opt_out"}')`. Isso prova que o escritor aceita a
transição e zera `next_watch_at`; **não** prova que marcar `do_not_contact` *causa* o encerramento. O elo causal
está em `ob_li_comment_watch` e é coberto pela `029` (47/47). **Fazer**: retitular, ou chamar
`ob_li_comment_watch(…, true)` e afirmar que ele classifica a linha como encerrada.

#### M-12 — Quatro `>=` que poderiam ser exatos (estes, ao contrário dos contadores do tick, escondem algo)

`035:674` (`visita.passos_pulados >= 2`), `700` (`comentario.usado >= 2`), `707` (`posts_analisados >= 3`),
`714` (`resumo_ativacao.passos >= 3`). Não são contadores do tick — são saídas de status cujo valor exato é
derivável da fixture. O `>= 2` de `passos_pulados`, por exemplo, esconde se o pulo por opt-out grava linha no
ledger ou só evento. Risco baixo, mas o padrão do próprio arquivo em todo o resto é igualdade.

#### M-13 — O item 7 do checklist conta 13 `ob_li_*`; o repositório tem espelho para 12

`GO-LIVE-comentarios-linkedin.md:25` — "14/14 … nas 13 `ob_li_*` e em `ob_lead_opt_out`". O banco tem **14**
funções `ob_li_*`, e **`ob_li_budget` e `ob_li_in_window` não têm `create or replace function` em lugar
nenhum do repositório** (`grep -rn "function.*ob_li_budget\|function.*ob_li_in_window" --include=*.sql .` volta
vazio). Rodei o `drift.py` do #111 e a consulta-espelho: **todas as que têm arquivo batem** — 9 em
`engajamento/`, 3 em `fase2/`, mais `ob_lead_opt_out`, total **13 comparadas**, não 14. Ou seja: o item é
verdadeiro no que afirma (nada divergiu) e **impreciso na contagem**, e esconde que há **duas funções vivas do
motor sem espelho no repo**. **Fazer**: corrigir a contagem e listar as duas como "sem espelho", ou snapshotá-las.

#### M-14 — A `032` não carrega no próprio arquivo a marca de superada, e o cabeçalho dela aponta para um log que não existe

A decisão A3 (**não corrigir a `032`**) está **certa**: verifiquei que a `033` se declara sucessora no cabeçalho
("SUPERSEDE a suite da 032"), repete as **mesmas provas estruturais** — 17 `union all` (01), md5 do corpo vivo
`684c0890…` (02), âncoras das condições 15/16/18 (03), **a prova reversa de volta a `b1671827…`, o corpo de 14
condições** (04) e a blindagem #117 (05) — e acrescenta as três asserções nascidas do review (14/15, 17/18, 40),
fechando 50/50 contra o corpo atual. **Nenhuma cobertura se perde.** Consertar a `032` seria reescrevê-la na
`033`.

O que falta é o **marcador**: a `032` fica na pasta com 40/44 e **nada no arquivo** diz por quê. A decisão está
registrada no `GO-LIVE` (§1.2 e B5) e no `10_task.md`, mas **não** no `CLAUDE.md` da feature — a linha 32 de lá
registra que a `033` supera as condições 15/18 da **migration** `032`, não que a **suíte** `032` está morta.
Este repositório já tem a lição escrita ("uma suíte que o esquema ultrapassou falha alto — ou passa pelo motivo
errado"); quem rodar a regressão amanhã vai ter de redescobrir isto. Pior: o cabeçalho da `032` promete que
"o placar sai … também nos logs do Postgres (`%PLACAR 032%`)" e **isso é falso** — conferi, `%PLACAR 032%` não
devolve nada; o placar dela é o texto da exceção `SUITE 032 ENCERRADA COM ROLLBACK (placar 40/44)`.
**Fazer**: três linhas no topo da `032` (`⚠️ SUPERADA PELA 033 — fixa o corpo b8a9f22c…, morto desde
2026-09-21; mantida como registro histórico. NÃO É REGRESSÃO.`) e uma linha no `CLAUDE.md` da feature.

*Da mesma família, menor:* a `033` imprime o placar com `raise notice`, e este projeto tem
`log_min_messages = warning` — exatamente a armadilha que o §1.2 do `GO-LIVE` documenta. O 50/50 dela **está**
no log, mas só porque o `raise exception` terminal carrega o número; o `PLACAR 033` em si é invisível.

#### M-15 — A consulta §5.6 mede um proxy do critério que enuncia

`GO-LIVE:329-331` — "0 passo novo em campanha anterior à feature" é medido como linhas do ledger em campanha
`where not c.li_engagement_steps`, isto é, "campanha cuja chave está **hoje** desligada". Não é a mesma
afirmação: uma campanha anterior à feature cuja chave alguém tivesse ligado não apareceria, e as linhas da
própria piloto passariam a contar se a chave dela fosse desligada depois (o que o §4 avisa que **não para nada**,
só pula). `ob_campaigns` **tem `created_at`** — conferi. **Fazer**: `where c.created_at < timestamptz
'2026-09-13'` como critério literal, mantendo a chave como segunda coluna de diagnóstico.

#### M-16 — Dois números de §3.2 envelheceram ou arredondaram

- Alon Lubieniecki: o doc diz "**6** do Partner Network US"; a consulta devolve **7** campanhas — as seis ICP1–ICP6
  mais `[SUBSTITUIDA] Partner Network US - Ago/26 [archived]`.
- Tiago Lopes: doc **225**, banco **223** — deriva normal de campanha viva no mesmo dia, coberta pelo aviso
  "Reconfira antes de usar" do topo. Registro só para completude.

#### M-17 — Vale dizer no cabeçalho do `035` que ele disputa linhas de produção

O `035` chama `ob_tick(false, 1, …)` em **modo real** cerca de 25 vezes. Quando a matrícula sintética não é a
cabeça da fila — o caso claro é a asserção 38, em que a campanha já está pausada e o log da rodada 41/48 mostra
`processed: 1, dispatched: 1`, ou seja, **o tick pegou uma matrícula de produção** — a suíte toma `FOR UPDATE`
em linhas reais e faz um despacho real, tudo desfeito no rollback (a asserção 01 prova que `net.http_post` some).
Nada escapa. Mas enquanto a suíte roda, o `ob_tick_linkedin` vivo — **agora a cada 2 minutos** — vai
`SKIP LOCKED` nessas linhas. O cabeçalho avisa para não rodar junto de outras suítes de tick; deveria avisar
também que ele **não é livre de contenção com produção**, e que o bom momento é fora da janela de envio.

---

## ✅ Destaques Positivos

1. **A prova de que o placar veio do arquivo salvo está completa, e eu consegui refazê-la do zero.** O envelope
   `[ARQUIVO md5 …]` com `raise warning` mais a exceção terminal deixam, no log do Postgres, o par
   (bytes rodados, placar) — e o `md5sum` do disco fecha com ele. É o padrão #90/#110 aplicado sem atalho, e a
   §1.2 ainda documenta a razão de `raise warning` em vez de `notice`.
2. **A asserção 01 é o modelo certo de premissa.** Ela prova que `net.http_post` é transacional **antes de
   qualquer outra coisa** e, se falhar, **aborta a suíte com mensagem própria** em vez de registrar uma falha e
   seguir. É o que M-8 deveria imitar.
3. **As igualdades de JSON inteiro (17, 19, 20, 22, 28) são a parte mais forte do arquivo.**
   `v_body = jsonb_build_object('action','visit','engagement_id',v_row.id)` reprova chave a mais, chave a menos
   e valor trocado — nada de `->>` conveniente. Se o tick parar de mandar `engagement_id`, quem quebra é esta
   suíte, não a produção.
4. **As seis rodadas melhoraram o teste, não o placar.** A 24 saiu de comparar `left(sqlerrm,140)` — que
   **cortava o nome da constraint no meio** (`…violates check constraint "ob_li_engagements_comm`) — para fixar
   `ob_li_engagements_comment_done_check`; a 33 saiu de afirmar um comportamento que o produto não tem para
   testar **os dois lados** da agenda (no-op no despacho adiantado, avanço no despacho devido — e o
   `checagem_nao_devida` é no-op deliberado, documentado em `029:301` e já coberto pela asserção 04 da `029`);
   a 25 ganhou o segundo tick em vez de afrouxar `status='completed'`.
5. **A asserção 05 escolhe a campanha certa para o ciclo de mão única.** Ela usa uma campanha descartável de 1
   lead porque desligar a chave da piloto seria irreversível e derrubaria o resto da suíte — e o comentário
   explica isso. É o tipo de decisão que normalmente vira um bug silencioso três meses depois.
6. **A asserção 06 fixa o furo #128 em vez de escondê-lo.** O passo de comentário criado *depois* da chave escapa
   do trigger, e a suíte **afirma que escapa** e que quem acusa é o status. Isso é o oposto de maquiar — é
   exatamente o achado do review da 9.0 ("a única ordem que o banco aceita é falsa") virando teste.
7. **A asserção 48 mede produção de dentro da transação.** RF-44 verificado por consulta, não por memória, e
   com o `escape` de `_` correto no `like`.
8. **A asserção 42 usa `bool_and`, não `bool_or`.** O review da 7.0 pegou um `bool_or` apagando reprovação; aqui
   a lista de remoção manual é verificada com o quantificador certo.
9. **O `GO-LIVE` não suaviza as próprias ressalvas.** Ele registra que a `008` passou com 1 conta de margem (9
   ativas, 7 ociosas, exige 6 — conferi) e que **as asserções 21 e 71 dela são tautológicas hoje** porque todas
   as contas do pool são `us`. Documentar a própria tautologia é raro e é o comportamento certo.
10. **A parada de emergência corrige o erro mais perigoso do operador**: "não desligue a chave de uma campanha no
    ar — isso **pula** os passos e **avança a matrícula**". É o que a asserção 40 prova, e o que a decisão de
    mão única (05) torna irreversível.
11. **A correção da asserção 28 da `017` (A2) conserta sem enfraquecer** — ver a seção seguinte.
12. **O relato da 10.2 diz o que não rodou e por quê**, e a §1.2 lista as sete suítes do v1 em "não executadas"
    em vez de omiti-las. Reconferi: `Engagement Networking - Rodrigo - Set/26` e `- Tiago - Set/26` estão
    **`active`** com `ends_at = 2026-10-02`, o que é exatamente o bloqueio do contrato #60.

---

## A correção da asserção 28 da `017` (achado A2): está certa e não enfraquece

**A avaliação do relato está correta, e o teste ficou mais preciso, não mais permissivo.**

Os CHECKs vivos de `ob_li_post_screenings`, lidos do banco:

```
verdict_check         CHECK (verdict = ANY (ARRAY['ok','duro','leve']))
family_verdict_check  CHECK ((verdict = 'ok') = (family IS NULL))
family_class_check    CHECK ((verdict = 'ok') OR ((verdict = 'duro') = (family = 'tema_sensivel')))   -- da 025
family_check          CHECK (family IS NULL OR family = ANY (ARRAY['tema_sensivel','nao_avaliavel','contexto_post']))
```

Com a fixture nova, `verdict='talvez'` + `family='nao_avaliavel'`:

| CHECK | Avaliação | Resultado |
|---|---|---|
| `verdict_check` | `'talvez'` fora da lista | **falha** ← o alvo |
| `family_class_check` | `false OR (false = false)` | passa |
| `family_verdict_check` | `false = false` | passa |
| `family_check` | `nao_avaliavel` está na lista | passa |

**Só o CHECK alvo dispara** — a asserção deixou de depender de qual constraint o Postgres reporta primeiro.
(O motivo do problema original, que vale registrar: o Postgres avalia CHECKs em **ordem de nome** —
`RelationBuildTupleDesc` ordena o vetor por `ccnamecmp` —, e `…family_class_check` vem antes de
`…verdict_check`, por isso a `025` passou a "roubar" o erro da asserção escrita em 16/09.)

**Não enfraquece**: se `verdict_check` fosse removido ou alargado para aceitar `'talvez'`, o `INSERT` passaria e
`_t17_falha` devolveria `'NAO FALHOU'` — a asserção reprova. E **nada ficou órfão**: `family_class_check` tem
cobertura dedicada em `023_eng_comment_prompts.test.sql:334-335`, com dois casos.

**Uma ressalva de forma, herdada e não introduzida por esta correção**: a asserção **29** (`duro` + `opt_out`)
espera `family_check`, mas **dois** CHECKs falham nesse insert (`family_check` **e** `family_class_check`, porque
`(verdict='duro') = (family='tema_sensivel')` dá `true = false`). Ela passa hoje só porque
`…family_check` ordena antes de `…family_class_check`. É a mesma armadilha #109 a uma constraint de distância —
vale usar `family='contexto_post'` lá, para que só `family_class_check` fique… ou aceitar as duas alternativas no
`like`.

---

## Cobertura: o que a 10.0 pediu do E2E × o que a `035` entrega

| O que a 10.0 exige | Onde | Veredito |
|---|---|---|
| campanha criada **pausada** → passos → chave → leads | 02–08 | ✅ e com as **três** recusas do trigger (sem idioma, campanha ativa, com matrícula) |
| **sem publicações** | 11 | ✅ (o `exists` do ledger é auto-referente, mas `next_step_id` é real) |
| **nenhum post elegível** | 12 | ✅ |
| **perfil não encontrado** | 13 | ✅ inclusive o "não volta a tentar" (M1 da 5.0) |
| **conta no teto** | 14 | ✅ a mais forte do arquivo: `skipped_cap`, fila intocada, conta mantida, nada no ledger |
| **opt-out** | 09 | ✅ |
| **cliente ativo mantido na entrada** | 10 | ⚠️ passa, mas sem provar que o bloqueio se aplicaria — 🟢 M-8 |
| ativar → **ticks com relógio fixo** | mercado 0–24h, todos os dias | ✅ resultado independe da hora — mas a janela **nunca é exercitada**, 🟢 M-5 |
| visita/curtida/comentário **concluídos** | 18, 21, 23 | ✅ |
| … **pulados** | 13 (visita), 11 e 12 (comentário) | ⚠️ **falta curtida pulada**, 🟢 M-6 |
| … **`uncertain`** | 27 | ✅ para comentário (o único onde o produto o produz) |
| **resposta lida** | 32–37 | ✅ agenda, no-op, leitura provada, resposta, opt-out (37 com título largo, 🟢 M-11) |
| **status e métricas** | 41–47 | ✅ volume, lista de remoção, pulados/descartes, respostas, cotas, as 2 metas do PRD |
| **pausa interrompe só o futuro** | 38, 39 | ✅ e bem enquadrado: mede a **campanha**, não o contador global |
| Arquivo = banco (#111), edge = snapshot | fora da suíte, §1 do `GO-LIVE` | ✅ reconferido por mim |

**Além do pedido** (e valioso): 01 (premissa transacional, com aborto), 05 (mão única completa), 06 (#128), 24
(rastreabilidade pelo CHECK), 29/30/31 (RF-26 × RF-27, a vaga por ação), 40 (chave desligada **pula**, não para),
48 (inércia RF-44 de dentro da transação).

---

## As ausências: a justificativa está correta

| Ausente | Justificativa do relato | Veredito |
|---|---|---|
| **10.2, `009`–`015` do v1** | recusam rodar com rotina `active` (#60); Rodrigo e Tiago ativas até 02/10 | ✅ **confirmado no banco**: as duas rotinas estão `active`, `ends_at = 2026-10-02 00:2x UTC`. `008` e `016` de fato não exigem janela e rodaram (72/72 e 10/10). Janela de manutenção é **decisão humana**, não lacuna técnica |
| **10.4 (roteiro humano)** | é conversa de pessoa com o plugin local | ✅ e é o único teste que mostra se a pessoa **entende a irreversibilidade** — o B2 do `GO-LIVE` diz isso com todas as letras. Nenhuma suíte substitui |
| **10.6–10.8 (piloto e PR)** | exigem autorização explícita: baixar teto, ativar (publica comentário **irreversível**) e mergear | ✅ correto e obrigatório. O RF-45 e a §3.3 fazem do "sim" o passo 7 |

Registro que **isso é o comportamento certo**, não escopo faltando: parar antes do ato irreversível é o desenho
da feature inteira.

---

## Conformidade com Padrões

| Padrão | Status |
|---|---|
| Padrões de código do projeto (`CLAUDE.md` raiz + da feature) | ✅ tudo pelo MCP no `pbvjsixlqnuzcnqahbxu`; nada aplicado; suíte em transação que aborta (#48/#51); sem CSV inline; sem segredo em arquivo |
| Convenções SQL/plpgsql da pasta | ✅ prefixo sintético `_t35`, guarda de contagem, `ok` NULL contando como falha, helpers em `pg_temp`, molde da `014` seguido |
| TypeScript / Node.js | ✅ nenhum código novo; as 6 suítes Node rodadas dos arquivos, verdes |
| REST / HTTP | n/a — nenhuma edge alterada; a v7 publicada = snapshot, byte a byte |
| Logging / observabilidade | ⚠️ o padrão `raise warning` é respeitado no envelope, mas a `033` imprime o placar com `raise notice`, que este projeto descarta (🟢 M-14) |
| React | n/a |
| Testes | ⚠️ verdes e do arquivo, com 3 asserções que passam por motivo errado (🟡 M-1, M-2, M-3) e 4 mais fracas do que o título (🟢 M-7, M-8, M-10, M-11) |
| Documentação (pt-BR, molde, número com data) | ✅ o `GO-LIVE` segue a estrutura do `GO-LIVE.md` do v1 e cada número tem data e consulta de reconferência; ⚠️ uma afirmação técnica errada (🟡 M-4) e 3 imprecisões (🟢 M-13, M-15, M-16) |

---

## Recomendações

**Antes da piloto (10.6)** — baratas e todas em teste/doc:

1. **M-4**: corrigir a frase do B3 sobre a curtida. É a que vai para o `CLAUDE.md`, a `027` e o contrato do
   plugin se a deriva do cron for aceita. *(5 minutos, edição de texto.)*
2. **M-1**: trocar a lista de `event_type` da asserção 36 pelos nomes vivos
   (`enrollment_stopped_reply`, `reply_received_no_stop`). É a guarda do RF-40. *(1 linha.)*
3. **M-2**: dar tetos improváveis (23/11/6) à conta A e fixá-los na asserção 45. *(2 linhas.)*
4. **M-3**: trocar o `row(...)::text not like '%reply_text%'` por uma checagem de catálogo. *(3 linhas.)*
5. **M-14**: cabeçalho de "SUPERADA" na `032` e uma linha no `CLAUDE.md` da feature. Sem isso, o próximo a rodar
   a regressão vai gastar uma hora redescobrindo o 40/44. *(3 linhas.)*

**Antes de fechar a 10.2** (quando a janela de manutenção for autorizada):

6. Rodar `009`–`015` com as rotinas pausadas, **e reexecutar a `035` depois** — ela é a única que costura o
   `ob_tick` real, e `022` mexeu em função viva do v1.
7. **M-13**: acertar a contagem do item 7 e decidir o que fazer com `ob_li_budget` e `ob_li_in_window`, que
   estão vivas sem espelho no repo.

**Antes do PR do plugin (10.8)**, ou logo depois:

8. **M-5** e **M-6**: fechar a janela (usar o `_t35_fechado`) e a curtida pulada. São os dois buracos reais de
   cobertura do E2E, e a janela é critério de seguir da piloto.
9. **M-9**, **M-10**, **M-11**, **M-7**, **M-8**: pinos e títulos. Baratos, e evitam que o próximo review
   reencontre o mesmo padrão.
10. **M-15**: `§5.6` por `created_at`, que é o critério literal.
11. **M-17**: uma linha no cabeçalho do `035` sobre contenção com produção.
12. **M-12** e **M-16**: exatidão nos `>=` de status e nos dois números de §3.2.

**Fora da 10.0, para a Karime decidir (A1):** devolver `ob_tick_linkedin` a `5,15,25,35,45,55` ou aceitar e
atualizar `CLAUDE.md`, a asserção 24 da `027` e o contrato do plugin. **Recomendo devolver**: a deriva não trouxe
benefício medido (o volume diário é o mesmo — 52–57 antes, 55 depois) e custou o espalhamento que protege as
contas (span de 90–490 min para 62–72 min). Se for aceitar, a frase corrigida de M-4 é o que precisa ser escrito.

---

## Veredito

**APROVADO COM OBSERVAÇÕES.**

O que foi entregue está certo e é verificável: reconferi **todos** os números do `GO-LIVE` e do relato contra o
banco e os logs e **não achei um só que não se sustente**. A suíte `035` afirma, na esmagadora maioria, o que o
produto faz — e as seis rodadas até o 48/48 **não afrouxaram nada**; corrigiram expectativas erradas sobre um
tick global e, em dois casos, deixaram a asserção mais forte. O `>= 1` dos contadores do tick não é folga: com
lote 1 ele é literalmente `= 1`.

O que precisa de conserto são **três asserções que passariam com o defeito que dizem vigiar** (36, 45, 35) e
**uma frase técnica errada no `GO-LIVE`** (a curtida acelera tanto quanto a visita, pela mesma conta). Nada disso
bloqueia a piloto — a conclusão de A1 de que ela pode rodar **se sustenta**, porque com 3 a 5 leads e teto 5 o
período do cron nunca é o que morde. Mas os quatro devem ser corrigidos **antes** de o texto de A1 virar contrato
e antes de a piloto ser medida pelos critérios do §3.5, já que um deles (RF-40) é justamente o que a asserção 36
deveria estar guardando.

As decisões A2 (corrigir a `017`) e A3 (declarar a `032` superada) estão **corretas**, com a única ressalva de
que a `032` precisa dizer isso dentro dela mesma.

**Próximos passos, em ordem:** (1) as cinco correções de "antes da piloto"; (2) decisão da Karime sobre o cron;
(3) 10.4, o roteiro humano; (4) janela de manutenção para `009`–`015`, com a `035` reexecutada depois; (5)
10.6–10.8, só com autorização explícita.

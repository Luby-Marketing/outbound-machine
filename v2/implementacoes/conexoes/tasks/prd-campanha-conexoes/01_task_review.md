# Review: Task 1.0 - Esquema `ob_cx_*`, catálogo de ofertas e rodada (inerte)

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14
**Arquivo da task**: 01_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A 1.0 entrega o que foi pedido: 9 tabelas com prefixo `ob_cx_` (mais o catálogo `ob_offers_luby`), o gatilho
`ob_cx_rounds_guard`, a view `ob_cx_round_status` e as três RPCs com `dry_run` padrão `true`. Os requisitos
nominais da tarefa estão todos lá: `triada` na lista de fases, a unique do par `(round_id, public_identifier)`, o
índice único parcial do cartão aprovado, `language NOT NULL` com CHECK, `offer_snapshot NOT NULL` com as chaves
exigidas e `id = offer_id`, `copy_slug_prefix` gerado sem hífen e com UNIQUE, `lead_id ON DELETE SET NULL`, RLS e
grants. **Nenhum bug de correção crítico** nas RPCs, no gatilho ou na view.

Reconferido no banco (só leitura, 14/10):

- `md5(prosrc)` das 4 funções é **igual** ao corpo dos snapshots: guard `fad1627e…`, upsert `dae82dc8…`,
  disable `646baa55…`, create `5d30f5d8…`.
- O md5 em disco das 3 suítes (LF) é igual ao do registro, e o `query_logs` mostra o placar saindo **desse** byte:
  004 `282c4ec2…` 34/34 (19:28, depois de uma 1ª rodada que pegou o `MAINTAIN`), 005 `5f0e83bc…` 20/20 (20:14,
  depois de uma 1ª rodada que pegou o `22P02`), 006 `35bbc9cf…` 12/12 (20:16).
- Estado do banco: 0 rodada, 0 evento, 0 item, 0 voz, 0 rede, 0 perfil. A única linha é a oferta
  `modernizacao-de-legado` v1 (10 sinais, 4 contraindicações).
- As 4 migrations estão em `schema_migrations`, na ordem certa. O Security Advisor não cita nenhum objeto
  `ob_cx_*`/`ob_offers_luby`. Os números do `contrato-motor.md` (15 contas: 11 `us` + 4 `br`; ativas 9 `us` + 1 `br`)
  conferem com o banco.

As observações apontam para frente. O esquema ainda não segura o RF-32 com duas rodadas abertas da mesma oferta.
Faltam colunas que a 3.0, a 5.0 e a 6.0 vão precisar. E o critério de apagamento foi provado só pelo catálogo,
embora a tarefa já esteja anunciada como concluída.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/004_ob_cx_schema.sql` | ⚠️ Problemas | 8 (0 crítico, 2 major, 6 minor) |
| `v2/implementacoes/conexoes/005_ob_offers_luby_rounds.sql` | ⚠️ Problemas | 5 (0 crítico, 1 major, 4 minor) |
| `v2/implementacoes/conexoes/004_ob_cx_schema.test.sql` | ⚠️ Problemas | 1 minor |
| `v2/implementacoes/conexoes/005_ob_offers_luby_rounds.test.sql` | ⚠️ Problemas | 1 minor |
| `v2/implementacoes/conexoes/006_ob_cx_blindagem.test.sql` | ✅ OK | 0 |
| `v2/implementacoes/conexoes/004_ob_cx_schema.apagamento.test.sql` | ⚠️ Problemas | 1 major (não rodada) |
| `v2/implementacoes/conexoes/README.md` | ⚠️ Problemas | 2 minor |
| `v2/implementacoes/conexoes/CLAUDE.md` | ⚠️ Problemas | 1 minor |
| `v2/implementacoes/INDEX.md` | ✅ OK | 0 |
| `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. RF-32 com rodadas simultâneas: duas rodadas abertas da mesma oferta passam a mesma pessoa** —
`005_ob_offers_luby_rounds.sql:277-279` (e `004_ob_cx_schema.sql:121-211`).
`ob_cx_round_create` conta as rodadas abertas da conta (`rodadas_abertas_da_conta`), mas não recusa nada. O corte da
decisão 11 (`ja_abordado_nesta_oferta`, na 4.0) só enxerga rodadas **anteriores** com item `carregado`. Um caso
concreto: Karime e Alon abrem, na mesma semana, uma rodada de `modernizacao-de-legado` cada um, com conexões em
comum. As duas fazem a triagem antes de qualquer carga, então a pessoa em comum passa nas duas e recebe a mesma
oferta duas vezes. O RF-32 diz "a mesma pessoa não entra duas vezes na mesma oferta", e o esquema não tem âncora
para impedir isso: nem unique, nem trava, nem regra escrita em contrato.
**Correção sugerida** (uma das duas, registrada como CX-NN antes da 4.0):
```sql
-- (a) na 1.0: uma rodada aberta por oferta (todas as contas)
create unique index uidx_ob_cx_rounds_one_open_per_offer
  on public.ob_cx_rounds (offer_id) where phase not in ('ativada','abortada');
-- (b) na 4.0/7.0: o corte olha também itens de rodadas ABERTAS da mesma offer_id
--     em status ('aprovado','copy_pronto','carregado'), e a 7.0 reconfere na carga
--     sob lock (select ... for update nas rodadas da oferta).
```

**M2. Critério de sucesso "apagar a rodada / apagar o lead" provado só pelo catálogo, com a tarefa já anunciada
como concluída** — `004_ob_cx_schema.apagamento.test.sql` (não rodada); `conexoes/CLAUDE.md:29-33`;
`v2/implementacoes/INDEX.md` (linha da feature, "Tarefa 1.0 concluída").
As asserções 27–29 da `004` provam as ações de FK pelo catálogo, e a 28 (fecho da cascata) é uma boa prova
estrutural. Mas a `01_task` pede comportamento ("apagar a rodada apaga seus filhos **sem 23503**; apagar um lead
**não derruba** a linha histórica"). A suíte que prova isso existe e ainda não rodou. O `README` marca ⏳; o
`CLAUDE.md` e o `INDEX.md` já dizem "concluída".
**Correção:** rodar a `004…apagamento` pelo SQL Editor, conferir `%PLACAR 004a%` + md5 `04f98adf8beaff94eccedcf6e3a9548f`
em `query_logs` e só então marcar a 1.0 em `tasks.md`. Até lá, escrever "concluída, pendente a suíte de apagamento".

**M3. O esquema não guarda o que a 3.0, a 5.0 e a 6.0 precisam gravar** — `004_ob_cx_schema.sql:318-357` e
`:459-513`.
A tarefa se apresenta como "o armazenamento da feature inteira", mas faltam peças que as próximas tarefas exigem
pelo próprio texto:
- **3.0** — "Run FAILED/ABORTED deixa os itens `sem_dado` com motivo" e "colher o mesmo run duas vezes não
  duplica". Nada liga um run às pessoas e empresas que ele pediu: `ob_cx_enrich_runs` não tem a entrada, e
  `ob_cx_round_items` não aponta para o run. Sem isso, o `poll` de um run falho não sabe quem marcar.
- **3.0/5.0** — "um teto só" para Apify e OpenRouter. O custo da Apify tem ledger (`ob_cx_enrich_runs.cost_usd`);
  o do OpenRouter não tem onde morar, além de somar em `spent_usd`. A `ob_cx_cost_daily` da 3.0 não consegue
  auditar a parte de IA.
- **5.0** — o carimbo igual/editada/removida (a única forma de medir "≥ 60% sem ajuste") não tem coluna.
- **6.0** — o "md5 por texto no momento da aprovação" não tem coluna. Pode ir dentro de `copy` jsonb, mas isso
  precisa virar contrato antes, para a 9.0 comparar com o lugar certo.

São tabelas da feature, então um `ALTER` depois é barato e não toca nada vivo. Mas cada tarefa vai reabrir o
esquema, e o CX-22 diz que quem escrever nas fases "escreve dentro disso".
**Correção sugerida:** acrescentar já (ou registrar em contrato com a tarefa dona):
```sql
alter table public.ob_cx_enrich_runs add column input_keys text[] not null default '{}';   -- public_identifier ou company_slug pedidos
alter table public.ob_cx_round_items add column review1_stamp text
  check (review1_stamp is null or review1_stamp in ('igual','editada','removida'));
-- 6.0: copy = {"t1": {"text": "...", "md5": "..."}} ou coluna copy_md5 jsonb - decidir e registrar
```

### 🟢 Problemas Minor

**m1. O gatilho da rodada não impõe a ordem das fases e não congela `campaign_id`, `id` nem `phase_changed_at`** —
`004_ob_cx_schema.sql:238-272`.
Qualquer transição não terminal passa: `campanha_pausada → criada`, `criada → ativada` (com voz e campanha). Em
`campanha_pausada`, `campaign_id` pode ser trocado, e a primeira campanha (pausada, com leads) perde o elo de
rastreio. `phase_changed_at` pode ser gravado à mão sem troca de fase, o que falseia a "idade da fase" da view.
**Sugestão:** um mapa de transições permitidas no gatilho (para frente, mais `abortada` de qualquer fase não
terminal, mais as voltas que a skill precisa — ex.: `copy → voz`), e `campaign_id` imutável depois de preenchido:
```sql
if old.campaign_id is not null and new.campaign_id is distinct from old.campaign_id then
  raise exception 'campanha_congelada: ...' using errcode = '22023';
end if;
if new.phase is not distinct from old.phase then
  new.phase_changed_at := old.phase_changed_at;
end if;
```

**m2. Cartão aprovado pode ter o conteúdo editado sem nova aprovação, e a rodada aceita voz de outra conta ou em
rascunho** — `004_ob_cx_schema.sql:84-108` e `:260-265`.
Um `UPDATE ob_cx_voices SET card = …` num cartão `aprovado` mantém `approved_at`/`approved_by`. O "gesto humano
uma vez" (RF-23) passa a valer para um texto que ninguém aprovou. O gatilho da rodada também não confere se
`voice_id` é da mesma `unipile_account_id` nem se está `aprovado`. A RPC da 6.0 pode cobrir isso, mas a tabela
nasce sem a mesma guarda que `ob_cx_rounds` ganhou.
**Sugestão:** gatilho em `ob_cx_voices` que recuse mudar `card` com `status = 'aprovado'` e, na guarda da rodada,
`exists (select 1 from ob_cx_voices v where v.id = new.voice_id and v.unipile_account_id = new.unipile_account_id and v.status = 'aprovado')`.

**m3. `public_identifier` sem forma canônica** — `004_ob_cx_schema.sql:302-303, 388-389, 504-505`.
O motor normaliza LinkedIn em minúsculas (`ob_norm_linkedin` faz `lower(btrim(...))`). Já `ob_cx_network`,
`ob_cx_profiles` e `ob_cx_round_items` aceitam `JoaoSilva` e `joaosilva` como chaves diferentes. A Unipile (2.0) e a
Apify (3.0) podem devolver caixas diferentes, e aí o cache não casa (paga-se de novo, contra o RF-11) e a 4.0 não
acha o lead.
**Sugestão:** `check (public_identifier = lower(public_identifier))` nas três tabelas, ou um contrato CX-NN dizendo
que o escritor normaliza.

**m4. A trava LGPD por tamanho só cobre os jsonb** — `004_ob_cx_schema.sql:374-378, 89`.
`title`, `company_name`, `location` (perfis), `name`/`hq_location` (empresas) e `ob_cx_voices.card` não têm teto.
Um "sobre" cru caberia em `title`. **Sugestão:** `char_length(...) <= 300` nos textos e um teto em `card::text`,
como já existe em `source`.

**m5. `p_dry_run => NULL` não escreve nada, mas devolve resultado de escrita** — `005_ob_offers_luby_rounds.sql:109, 172, 281, 311`.
`if not p_dry_run` com NULL é falso, então nada é gravado. Mesmo assim, `ob_cx_round_create` devolve
`'fase': 'criada'` (`case when p_dry_run then null else 'criada'`), e o upsert devolve `acao = 'criada'` com
`dry_run: null`. Uma chamada PostgREST com `"p_dry_run": null` faria a skill relatar uma rodada que não existe. O
erro é para o lado seguro, mas o relato fica errado.
**Sugestão:** `if p_dry_run is null then raise exception 'dry_run_obrigatorio: ...' using errcode='22023'; end if;`
nas três funções (e uma asserção na `005`).

**m6. Validação do teto: sem limite superior e sem arredondamento** — `005_ob_offers_luby_rounds.sql:249-251`.
`p_budget_usd = 0.001` passa no `> 0` da RPC, vira `0.00` no `numeric(10,2)` e estoura o CHECK com 23514 cru, sem
o código estável do CX-23. Um teto de `1500` (erro de digitação) é aceito sem aviso, e ele é o único teto da
rodada (M13). **Sugestão:** `if round(p_budget_usd, 2) <= 0 or p_budget_usd > <teto máximo fixado com a dona>
then raise 'teto_invalido…'`.

**m7. Default lido de `pg_attrdef` é frágil** — `005_ob_offers_luby_rounds.sql:260-265`.
O `::numeric`/`::integer` sobre o texto do default funciona com `15` e `70`. Mas se um dia o default for uma
expressão com cast (`15.00::numeric(10,2)`), vira 22P02; se for removido, vira NULL e depois 23502 no insert. A
razão do desenho (mostrar o default em `dry_run`) é boa. **Sugestão:** cobrir com uma asserção que recuse
`adbin` que não seja constante, ou guardar os defaults numa função `ob_cx_round_defaults()` que a DDL e a RPC usem.

**m8. `p_offer_id` não é normalizado em `ob_cx_round_create`, e o upsert normaliza** —
`005_ob_offers_luby_rounds.sql:46` × `:241`.
O upsert grava `lower(btrim(p_id))`; a criação busca `where id = p_offer_id` cru. Com `' Modernizacao-de-Legado'`, a
oferta é cadastrada, mas a rodada responde `oferta_inexistente`. **Sugestão:** a mesma normalização nas duas.

**m9. FKs novas instalam gatilhos internos nas tabelas vivas** — `004_ob_cx_schema.sql:203-210, 511-512`; `README.md:45` (CX-25).
`RI_ConstraintTrigger_a_*` agora existem em `ob_leads`, `ob_campaigns` e `li_senders` (conferido no `pg_trigger`).
Hoje não há efeito, porque não há nenhuma linha que as referencie. Mas a frase "`statements` só cita objetos
`ob_cx_*`" não prova "nenhum objeto vivo alterado": a criação das FKs pegou `SHARE ROW EXCLUSIVE` nas três tabelas
vivas, e todo `DELETE` em `ob_leads` passa a fazer uma busca em `ob_cx_round_items` (indexada pelo parcial
`idx_ob_cx_round_items_lead`, ok). **Sugestão:** registrar isso no CX-25 em uma linha.

**m10. Asserções que passam por construção** — `005_ob_offers_luby_rounds.test.sql:202-205` (15) e `:213-229` (16).
O `offer_snapshot`/`voice_snapshot` é uma cópia, e nada escreve na rodada ao editar a oferta ou aprovar outra voz.
As duas passariam mesmo sem o gatilho. A prova real do congelamento está nas asserções 17 e 19 da `004`, e é isso
que o `README` deveria citar para o RF-14 e o RF-23. Vale também o "mutante": derrubar o gatilho numa transação e
ver a 17/19 da `004` falhar.

**m11. Cobertura dos CHECKs: 30 de 56 pelo nome** — `004_ob_cx_schema.test.sql`.
Todos os que a `01_task` lista nominalmente estão cobertos. Ficam de fora, entre outros:
`ob_cx_events_phase_check` (lista de fases **duplicada** em `004_ob_cx_schema.sql:540-542`, que tem de andar junto
com a da rodada), `ob_cx_enrich_runs_status/kind/charge`, `ob_cx_companies_url/slug`, `ob_cx_voices_status/source`
e `ob_cx_rounds_spent/created_by/voice_snapshot`. **Sugestão:** uma asserção que compare as duas listas de fase
(`pg_get_constraintdef` de `ob_cx_rounds_phase_check` = de `ob_cx_events_phase_check`), mais um caso por CHECK de
`ob_cx_enrich_runs` (a 3.0 depende deles).

**m12. Docs** —
- `conexoes/README.md:55`: há uma linha em branco **dentro** da tabela de Dívidas. As três últimas linhas (LGPD,
  `ob_copy_fixa_status`, `MAINTAIN`) saem do markdown como texto solto, e a dívida de LGPD é justamente a mais
  importante.
- `conexoes/CLAUDE.md:22`: ainda diz "a construção não começou", e a linha 29 diz "Tarefa 1.0 concluída".
- `conexoes/CLAUDE.md:166`: "14 em `li_senders`, 10 ativas" (13/10); hoje são 15, como o próprio CX-17 registra.

**m13. Retomada da listagem sem lugar para o cursor** — `004_ob_cx_schema.sql:121-211`.
A 2.0 pede "grava progresso a cada página … continua de onde parou" (RF-03), mas não há coluna de cursor. Reler
do zero é idempotente e leva ~4 s, então talvez nem precise. **Sugestão:** decidir na 2.0 e registrar (cursor em
`ob_cx_events.data` ou "relistar do zero" como contrato).

**Observação (não é problema):** os nomes de coluna e os códigos de erro em português (`resolve`, `para_quem`,
`sinais`, `motivo`, `oferta_incompleta`…) fogem da regra geral "código em inglês", mas seguem o techspec e o padrão
do motor (a skill lê o código do erro). É um desvio consciente.

## ✅ Destaques Positivos

- **`copy_slug_prefix` como coluna GERADA**, com CHECK e UNIQUE. Não há como gravar o prefixo com hífen nem um valor
  divergente, e a colisão de 8 hex foi pensada (asserção 11 com um uuid construído para colidir).
- **Gatilho `ob_cx_rounds_guard`** congelando conta, oferta, `offer_snapshot`, idioma e lote, com fases terminais e
  com a voz congelada na janela certa. É o que torna o RF-14 e o RF-23 verdade no banco, e não só na RPC.
- **`offer_snapshot` com `?&` das chaves e `offer_snapshot->>'id' = offer_id`**, o que impede uma rodada com o
  retrato de outra oferta.
- **Asserções pelo nome da constraint E pelo SQLSTATE**, com os campos vizinhos preenchidos (a lição do "CHECK
  vizinho"). As asserções 28 (fecho recursivo da cascata) e 29 (nenhum CHECK cita `lead_id`) são provas de
  catálogo bem pensadas.
- **A asserção 31 pegou um furo real**: o `MAINTAIN` do PG17 vem no `ALL`. Ele foi corrigido e registrado (CX-24),
  com a dívida do motor escrita em vez de escondida.
- **006 por prefixo, com canários** (função sem SET, função certa, trigger, tabela e view em `pg_temp`). As tabelas
  e funções da 2.0–7.0 já nascem dentro da guarda.
- **Paridade do `ob_tick` na mesma transação** (CX-25), com o motivo de não comparar "antes × depois" em momentos
  diferentes registrado (o tick real mudou a fila entre as leituras).
- **`oferta_incompleta` lista todos os campos que faltam de uma vez**, e o bug do `text[] || 'literal'` foi achado
  pela suíte (1ª rodada, `22P02`) e corrigido com uma migration nomeada.
- **Contratos com prova** (CX-17…CX-25) e a dívida de LGPD ("apagar o lead não é esquecer a pessoa") escrita
  explicitamente.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (nomes em pt-BR por decisão do techspec) |
| TypeScript/Node.js | — (não se aplica: só SQL) |
| SQL / Postgres (skill `supabase-postgres-best-practices`) | ⚠️ (m1, m3, m4, m5) |
| REST/HTTP | — (não se aplica) |
| Logging / trilha (`ob_cx_events`) | ✅ |
| Blindagem (RLS, grants, `search_path`, `EXECUTE`) | ✅ |
| LGPD | ⚠️ (m4; esquecimento é dívida registrada) |
| React | — (não se aplica) |
| Testes | ⚠️ (M2, m10, m11) |

## Recomendações

1. Rodar a `004_ob_cx_schema.apagamento.test.sql` pelo SQL Editor e conferir placar + md5 em `query_logs` antes de
   marcar a 1.0 em `tasks.md` (M2).
2. Decidir e registrar como CX-NN a defesa do RF-32 contra rodadas simultâneas da mesma oferta, antes de começar a
   4.0 (M1).
3. Fechar as colunas de que a 3.0/5.0/6.0 dependem (entrada do run, ledger de custo de IA, carimbo da revisão 1,
   md5 do texto aprovado), ou registrar quem as cria (M3).
4. Endurecer a guarda: transições de fase, `campaign_id` imutável, `phase_changed_at` só pela guarda, guarda do
   cartão aprovado e coerência voz × conta (m1, m2).
5. Fixar a forma canônica de `public_identifier` antes da 2.0 gravar a primeira linha (m3).
6. Recusar `p_dry_run` nulo e normalizar `p_offer_id` nas RPCs; teto com limite superior (m5, m6, m8).
7. Corrigir a tabela quebrada do `README.md` e as duas linhas desatualizadas do `CLAUDE.md` (m12).

## Veredito

**APROVADO COM OBSERVAÇÕES.** O esquema está correto, blindado e inerte (zero rodada, nada chama as peças, corpos
publicados iguais aos snapshots, placares auditados pelo md5 do byte que rodou). Nada do que foi achado quebra
produção. Para **fechar** a 1.0 falta só a suíte de apagamento pelo SQL Editor (M2). O M1 e o M3 não bloqueiam a
1.0, mas têm de virar contrato ou migration **antes** da tarefa que depende deles (M1 antes da 4.0; M3 antes da
3.0/5.0/6.0). Os minors podem entrar numa `_v2` da 1.0 ou junto da 2.0, desde que a forma canônica do
`public_identifier` (m3) seja decidida antes de a 2.0 gravar a rede.

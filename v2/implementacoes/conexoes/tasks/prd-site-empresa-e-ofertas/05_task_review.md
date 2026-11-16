# Review: Task 5.0 - Ligação à leitura dos perfis e à triagem

**Revisor**: AI Code Reviewer
**Data**: 2026-10-22 (UTC)
**Arquivo da task**: 05_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 5.0 liga a leitura do site à etapa 5 e à triagem, e o que foi conferido bate com o registro:

- **Migrations = arquivos.** As cinco (`045`, `045b`, `045c`, `046`, `047`) estão em `schema_migrations` com o mesmo md5 do
  disco.
- **Corpos = arquivos.** As 14 funções tocadas têm `md5(prosrc)` igual ao corpo extraído dos arquivos.
- **Prova reversa refeita.** Diffei os corpos de antes (os arquivos `041d`/`042e`/`044c`/`012`/`016`/`025a`, cujos md5 são
  exatamente os "de antes" do registro) contra os de agora. Cada diff tem só as trocas anunciadas.
- **Edge publicada = arquivo.** `ob-cx-site` **v11**, 110.799 bytes, md5 `702484e6…`, `verify_jwt=false`.
- **Suítes.** Todas rodaram do byte salvo (os md5 do `query_logs` batem com o `md5sum` do disco, uma tentativa cada, sem
  rodada vermelha escondida). A `043` eu rodei de novo: **82/82**.
- **Cron.** Está como a tarefa pede: `35 * * * *`, só o kick, sem condição própria.
- **Produção agora.** Com as 9 rodadas abortadas, o cron não faz nada e não custa nada.

O núcleo é bom:

- a regra única da espera (`ob_cx_site_pendencia`) serve à triagem e aos dois planos;
- a entrada na fila pela claim é o que torna possível a rede já lida;
- o "sim" com tudo reaproveitado grava a autorização uma vez só;
- o preso do site sai do saldo da Apify (a `045` caso 08 prova os dois lados);
- o corte `empresa_concorrente` vem na prioridade certa, com `motivo_detalhe` sem nome;
- a integração achou e corrigiu o `sem_tempo` que parava a cadeia.

**Por que MUDANÇAS SOLICITADAS.** Três problemas Major. Os três são sobre a mesma promessa da tarefa: "a triagem espera os
sites", e a fila anda sem ação humana.

1. **A triagem segue sem ler site nenhum quando o "sim" não foi dado** (M1). A skill que o time usa hoje (0.7.0) manda fazer
   exatamente isso numa rede já lida. A espera só existe depois da autorização. Antes dela, `pendentes` conta só o job em
   voo, e a triagem roda a partir de `listada`. A `013` caso 16 afirma esse comportamento como correto. O efeito é que o
   único corte automático da feature (RF-13) fica de fora sem ninguém ver.
2. **O teto que acaba no meio da leitura trava a triagem sem dizer por quê** (M2). A claim para e grava
   `site_teto_insuficiente`, e o `has_work` dorme. Mas a pendência só reconhece parada por crédito ou configuração. A
   triagem então diz "N leitura(s) de site pendente(s) - termine o enriquecimento", e nada vai terminar. Não existe RPC
   para subir o teto, e a saída real (`ob_cx_site_cancel`) não é nomeada. Isso é o RF-22 com o "para" e sem o "pergunta".
   A reserva por job (US$ 0,145 no deep) é o dobro da estimativa (0,075), então um teto que "cabe" no plano pode emperrar
   nos últimos deeps.
3. **O `sem_tempo` sem custo não tem mais fim** (M3, reproduzido no código publicado). Com a `045c`, essa devolução nunca
   conta. Um `deep` que não cabe nem como **primeiro** job do poll (`Crawl-delay` de 20 s mais um `robots.txt` de ≥ 16 s, o
   que dá dois saltos lentos — a edge segue até 5, de 8 s cada) volta `retentar/sem_tempo` sem custo em todo poll. O
   resultado é `kick: sem_progresso` e uma tentativa por hora, para sempre. A triagem fica presa e nada diz o motivo. Antes
   da `045c`, a 5ª devolução fechava o job (com o rótulo errado, mas fechava). A probabilidade é baixa e o custo é zero, mas
   a liveness da fila e a da triagem dependem disso.

Nenhum dos três é crítico: não há rodada aberta, o cron hoje não chama a edge, e nenhum perde dinheiro. Mas M1 precisa de
correção antes de qualquer rodada real com a skill atual, e M2/M3 antes da 9.0 (rede inteira, 452 empresas com site).

### Reconferido no banco, na edge, no cron e nos logs (só leitura; 22/10, 14:47–15:30 UTC)

- **Migrations = arquivos.** `md5(array_to_string(statements, E'\n'))` contra o `md5sum` do disco, sem CR:

  | Migration | Hora (UTC) | md5 | Bytes | Arquivo |
  |---|---|---|---|---|
  | `ob_cx_site_v5b_cron` | 21/10 23:08:28 | `74961dbc…` | 2.721 | `046` |
  | `ob_cx_site_v5a_etapa5` | 21/10 23:28:49 | `71aeb769…` | 52.340 | `045` |
  | `ob_cx_site_v5a2_rf14_rede` | 21/10 23:30:51 | `6a9ded44…` | 36.375 | `045b` |
  | `ob_cx_site_v5c_triagem` | 21/10 23:32:07 | `f733218f…` | 22.967 | `047` |
  | `ob_cx_site_v5d_sem_tempo` | 22/10 13:53:29 | `fb0970ad…` | 27.796 | `045c` |

- **Corpos = arquivos** (`md5(prosrc)` × corpo `$…$` extraído por regex, sem CR):

  | Função | md5 |
  |---|---|
  | `homes_faltando` | `85c0e648…` |
  | `pendencia` | `3262addc…` |
  | `has_work` | `688038f2…` |
  | `claim` | `54c9920a…` |
  | `site_plan` | `85398b58…` |
  | `enrich_plan` | `694b66ca…` |
  | `enrich_has_work` | `4e536883…` |
  | `enrich_reserve` | `08eed0ae…` |
  | `decisao_erro` | `1657a34e…` |
  | `apply` (v7) | `8cc8a5ea…` |
  | `screen_verdicts` | `7923b85c…` |
  | `screen` | `c2d11cae…` |
  | `motivo_legivel` | `a9157bd9…` |

  O kick `f6c63aa2…` não mudou. Atributos: as 2 funções novas são `stable`, não-definer, com `search_path` fixo e ACL só
  `postgres`. As RPCs mudadas mantêm definer, `search_path`, `lock_timeout` e `service_role`.
- **A prova reversa, refeita por diff de corpo.** Os arquivos de antes têm exatamente os md5 "de antes" do registro:
  `fdf8a987` (has_work), `312cbd67` (claim), `7ac4d2b0` (site_plan), `dd14ec87` (decisao_erro), `ed087b8e` (apply v5),
  `b7ec5bfc` (enrich_plan), `4c7b8593` (enrich_has_work), `b9dd8da6` (enrich_reserve), `53c04f71` (screen), `bf725cdd`
  (verdicts), `640566a5` (motivo_legivel). Cada diff tem só as trocas anunciadas:
  - **has_work:** a linha `homes_faltando`.
  - **claim:** o bloco que cria as homes e `homes_criadas`.
  - **site_plan:** `pendencia` e `completo`.
  - **enrich_plan:** `site`, `site_usd`, a soma, os `reservado_*` e `enriquecimento_completo`.
  - **enrich_has_work:** `− ob_cx_site_reservado`.
  - **enrich_reserve:** o ramo `so_site` e `+ site_reservado`.
  - **decisao_erro:** tira a regra "nao de potencial cliente".
  - **apply v5→v6:** o RF-14 com a rede. **v6→v7:** os 2 trechos do `sem_tempo`.
  - **verdicts:** a CTE `cc`, o `when`, o `join` e o detalhe.
  - **screen:** a pendência, o 4º número e `nao_bom`/`site`.
  - **motivo_legivel:** uma linha.
- **Edge publicada = arquivo.** O `get_edge_function` foi salvo em arquivo e comparado em Python: **v11**, ACTIVE,
  `verify_jwt=false`, `index.ts` **110.799 bytes, `702484e6…`**, idêntico ao disco. O diff v9 → v11 (o `git diff` do
  arquivo) tem só três coisas: a rede do RF-14 (`bomAlvoIncoerente` sem a regra, `aprofundar` com potencial cliente),
  `semTempoSemCusto` e o `sem_progresso`.
- **Suítes do arquivo** (`query_logs`, `%PLACAR%`/`%ARQUIVO md5%`, 21/10 20:00 – 22/10 14:55; cada `ARQUIVO` tem o seu
  `PLACAR`; os md5 batem com o `md5sum` de hoje):

  | Suíte | Hora (UTC) | md5 | Placar |
  |---|---|---|---|
  | `045_ob_cx_site_etapa5.test.sql` | 22/10 14:05 | `b1422e4c…` (33.734 B) | **13/13** (a 1ª versão, 12/12 às 00:02, antes da `045c`) |
  | `013_ob_cx_screen.test.sql` | 22/10 00:05 | `41481083…` | **19/19** |
  | `015_ob_cx_screen_vivo.test.sql` | 00:03 | `ab4094af…` | **5/5** |
  | `014_ob_cx_screen_paridade.test.sql` | 00:04 | `8fb3ce7d…` | **6/6** (2.381 leads, 0 divergência) |
  | `009_ob_cx_enrich_apply.test.sql` | 00:03 | `00becd9e…` | **29/29** |
  | `010_ob_cx_enrich_cron.test.sql` | 00:04 | `7dbdcf9f…` | **7/7** |
  | `006_ob_cx_blindagem.test.sql` | 00:04 | `a01cdab4…` | **12/12** |
  | `040_ob_cx_site.test.sql` | 14:11 | `35dd3187…` | **36/36** |
  | `042_ob_cx_site_decisao.test.sql` | 14:06 | `ffe274ff…` | **19/19** |
  | `044_ob_cx_site_resumo.test.sql` | 14:09 | `cf11c060…` | **12/12** |

- **Node, rodado por mim** (Node 24.19, contra o `index.ts` = publicado): `043_ob_cx_site.unit.test.mjs` **82/82**.
  `043_ob_cx_site.mutantes.mjs`: **127 de 127** pegos, com o M0 antes (6 min).
- **Integração conferida no banco** (só forma):
  - rodada `aaadb23a`: `spent_usd` 0,6879 = soma de `ob_cx_site_calls`. Por fonte, os mesmos números do registro: scrape 25
    chamadas (11 créditos), batch 9 (57,75), home 24 chamadas (13 ok) por US$ 0,3844, deep 7 por US$ 0,2343;
  - jobs: 17 homes `feito`, 4 `reaproveitado`, 7 deeps `feito`;
  - itens: 14 `listado`, 7 `suprimido/empresa_concorrente`;
  - eventos: `enriquecimento_autorizado` (`so_site`) 23:50:41, dois `site_configuracao` 00:35, `site_retomado` 13:33:35
    (ator humano), `triagem_concluida` 14:38:41, `rodada_abortada` 14:38:56;
  - as 9 respostas do `poll` em `net._http_response` (278025…278269) têm 499–536 bytes, só chaves de contador, e os
    `processados`/`kick` batem com a tabela do registro. As de 23:35 e 00:35 (276070/276144) **já saíram** do
    `net._http_response`: o pg_net guarda 6 h. Hoje elas só se conferem em `function_edge_logs` (POST 200 em 1.804 ms e
    8.306 ms; m2).
- **O cron, todas as execuções.** Em `cron.job_run_details` do job 78 há **16** execuções, não 4, todas `succeeded`:
  - **12** delas (01:35 → 12:35), com a rodada parada pelo 402, **não chamaram a edge**. `function_edge_logs` tem 11 POSTs
    da `ob-cx-site` na janela, nenhum entre 00:36 e 13:33. Ou seja, a parada custa zero, e isso está provado ao vivo;
  - **as 15 dos dias úteis** rodaram lado a lado com o `ob_tick_linkedin` no mesmo minuto 35 (início com ms de diferença),
    sem erro. O kick leva 0,26–0,40 s, ou 0,04 s quando devolve `worker_em_voo`, e o tick não mudou de perfil (0,26–0,67
    s; 13:35 e 14:35 mais longos com a fila viva).

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `045_ob_cx_site_etapa5.sql` (homes_faltando, pendencia, has_work, claim, plano do site, plano/has_work/reserva da etapa 5) | ⚠️ Problemas | 4 (M1, M2, m3, m4) |
| `045b_ob_cx_site_rf14_rede.sql` (validador v3, apply v6) | ✅ OK | 0 |
| `045c_ob_cx_site_sem_tempo.sql` (apply v7) | ⚠️ Problemas | 1 (M3) |
| `046_ob_cx_site_cron.sql` | ✅ OK | 0 |
| `047_ob_cx_screen_concorrente.sql` (verdicts, screen, motivo_legivel) | ⚠️ Problemas | 3 (M1, M2, m5) |
| `edge-functions/ob-cx-site/index.ts` (v11) | ⚠️ Problemas | 1 (M3: a guarda só impede o encadeamento) |
| `045_ob_cx_site_etapa5.test.sql` (13/13) | ✅ OK | 0 (não cobre M2/M3 — natural, são lacunas de código) |
| `013_ob_cx_screen.test.sql` (19/19) | ⚠️ Problemas | 1 (o caso 16 afirma o M1 como contrato) |
| `015`/`014`/`009`/`010`/`040`/`042`/`044`/`006` (ajustes de md5 e de contagem) | ✅ OK | 0 |
| `043_ob_cx_site.unit.test.mjs` (82/82) / `.mutantes.mjs` (127/127) | ✅ OK | 0 |
| `tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-5-0.md` | ⚠️ Problemas | 1 (m2) |
| `conexoes/README.md` (CX-127…CX-136, CX-12, Dívidas), `conexoes/CLAUDE.md`, `INDEX.md`, `techspec.md`, `tasks.md` | ⚠️ Problemas | 2 (M1: "nunca segue sem os sites" só vale depois do "sim"; m1) |
| `05_task.md` / `06`–`09_task.md` (o que herdam; a 9.0 de então é hoje a `13_task.md`) | ❌ Faltando | 1 (m1) |
| `plugins/.../campanha-conexoes` (0.7.0, viva — não é desta tarefa, mas é quem a usa) | ⚠️ Exposta | M1, m4 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. As 9 rodadas estão `abortada`: o cron não chama a edge, nenhuma reserva está presa e
nenhum achado perde dinheiro nem toca campanha viva hoje.

### 🟡 Problemas Major

**M1. A triagem segue sem ler os sites quando o "sim" não foi dado, e a skill viva manda pular o "sim" numa rede já lida.
O único corte automático (RF-13) some sem aviso.**

`045_ob_cx_site_etapa5.sql:116` (`ob_cx_site_pendencia`):

```sql
'pendentes', case when c.em_leitura then c.abertos + c.homes + c.deeps else c.em_voo_vivo end)
```

`047_ob_cx_screen_concorrente.sql:245`: a triagem aceita `listada`, `enriquecendo` e `triada`. Na linha 271, a espera é só
`pendentes > 0`.

Sem nenhum evento de autorização, `em_leitura` é falso, `pendentes` conta só o job em voo com lease válido (sempre 0, porque
nenhum foi criado), e a triagem passa. Nas pessoas cuja empresa não tem leitura válida no cache, ela passa **sem corte de
concorrente**. A suíte afirma isso como contrato: `013_ob_cx_screen.test.sql:540–544`, caso 16 ("sem o 'sim' não há leitura
e passa").

E é o caminho que a skill em produção ensina:

- `plugins/outbound-campaigns/skills/campanha-conexoes/references/receitas-conexoes.md:77`:
  `| listada | §4 enriquecer (ou §5 direto, se o plan disser a_buscar = 0) |`
- `.../campanha-conexoes/SKILL.md:103`: "Se já estiver tudo lido (`a_buscar = 0`), pule para a 6 dizendo isso."

A integração da própria 5.0 é o exemplo. Foram 21 pessoas com perfil e empresa no cache. Se a skill tivesse seguido a
receita, a triagem teria rodado de `listada` sem ler nenhum dos 17 sites, e 5 dos 7 concorrentes (os lidos na rodada)
teriam passado. O CX-128 corrigiu o `start` para esse caso, mas nada obriga a chamar o `start`. O README (Dívidas, "Até 1 h…")
diz que a triagem "nunca segue sem os sites", e isso só é verdade depois do "sim".

*Correção sugerida.* Uma linha a mais na regra única, sem mexer no que está certo. O "sim" **cancelado** continua não segurando,
porque isso é decisão explícita.

```sql
-- ob_cx_site_pendencia: rodada que NUNCA recebeu o "sim" (nenhum evento de autorizacao) e tem empresa com site sem
-- leitura valida -> 'nao_autorizada' = N (as homes que a claim criaria), e a triagem recusa
'nao_autorizada', case when not exists (select 1 from public.ob_cx_events e where e.round_id = c.id
                                          and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado'))
                       then (select count(distinct p.company_slug) from public.ob_cx_round_items it
                               join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
                               join public.ob_cx_companies co on co.company_slug = p.company_slug
                               left join public.ob_cx_sites s on s.company_slug = p.company_slug
                              where it.round_id = c.id and it.status = 'listado'
                                and nullif(btrim(coalesce(co.website,'')),'') is not null
                                and not coalesce(s.valido_ate > now(), false)) else 0 end
```

`ob_cx_screen` recusa com `leitura_do_site_nao_autorizada: N empresa(s) com site sem leitura - autorize a etapa 5 (start)`.
O `start` de uma rede já lida só autoriza o site (CX-128) e não paga Apify. A `013` caso 16 passa a exigir a recusa. E a 8.0
**tira** o "§5 direto" da receita e da `SKILL.md` (o `start` é sempre chamado; com `a_buscar = 0` ele só autoriza o site).
Tem de entrar como "Herdado do review da 5.0" na `08_task.md`.

---

**M2. O teto que acaba no meio da leitura trava a triagem com uma mensagem que não diz o motivo nem a saída (RF-22: "para e
pergunta", sem o "pergunta").**

- `045_ob_cx_site_etapa5.sql:304` (claim): `if v_res > v_saldo then … v_semsaldo …`. O job fica `pendente` e a linha 372 grava
  `site_teto_insuficiente` uma vez. O `has_work` dorme (`ob_cx_site_teto_avisado`).
- `045_ob_cx_site_etapa5.sql:111`: `'parada', c.em_leitura and not c.ativa`. O `ativa` (`ob_cx_site_rodada_ativa`) só vê
  `site_credito_esgotado`/`site_configuracao`. **Teto não é parada.**
- `047_ob_cx_screen_concorrente.sql:271–279`: a recusa diz `…, N leitura(s) de site pendente(s) - termine o enriquecimento
  antes da triagem`, sem o complemento "a leitura do site parou", que só sai com `parada`.
- Não há RPC que suba `budget_usd`. Conferi em `pg_proc`: nenhuma função do prefixo escreve `budget_usd`, e a skill (§4) diz
  que "o teto é fixado na criação". A única saída é `ob_cx_site_cancel`, que a mensagem não nomeia.

Isso acontece mesmo com `cabe_no_teto = true`. O plano compara a **estimativa** com o saldo (home US$ 0,012, deep 0,075),
mas a claim só entrega com a **reserva** dentro do saldo (home 0,032, **deep 0,145**), e com duas faixas podem ser duas
reservas ao mesmo tempo.

Ilustração com os números da integração e a base `historico` de hoje (29 decisões ≥ `historico_minimo` 20; fração
aprofundada 11/29 = 0,379):

- a estimativa das 17 homes seria 17 × 0,012 + 7 × 0,075 = **US$ 0,729**, contra o real de 0,688;
- com um teto de US$ 0,75, o plano diria "cabe";
- perto do fim, gasto ≈ 0,60 mais um deep em voo (0,145 preso) deixa um saldo < 0,145 para o próximo deep;
- os últimos deeps ficam `pendente` e a triagem fica recusando com "termine o enriquecimento".

*Correção sugerida.*

1. `ob_cx_site_pendencia` ganha `sem_saldo` (`teto_avisado` e jobs pendentes cuja reserva não cabe) e `parou_por =
   'site_teto_insuficiente'`.
2. A mensagem da triagem nomeia a parada e a saída: `(a leitura do site parou: o teto da rodada acabou - cancelar o resto da
   leitura do site ou criar a rodada com teto maior)`.
3. O `cabe_no_teto` do plano soma a margem da reserva (`simultaneas × (deep_reserva − deep_estimado)`, hoje 2 × 0,07), ou
   a skill propõe o teto com essa margem.
4. Registrar na `08_task.md` a pergunta do RF-22 (as duas saídas, em linguagem de negócio).
5. Um caso na `045`/`013` com o teto esgotado.

---

**M3. Com a `045c`, o `retentar/sem_tempo` sem custo nunca termina: um deep que não cabe nem como 1º job do poll volta para
sempre (uma vez por hora), e a triagem da rodada espera para sempre.**

`045c_ob_cx_site_sem_tempo.sql:380` e `:395`:

```sql
elsif v_mot = 'sem_tempo' then
  null;                                   -- nao conta devolucao
...
v_prox := case when v_total = 0 and v_mot = 'sem_tempo' then null      -- sem recuo
```

A premissa do comentário é que o job "chegou tarde demais", e que "o poll seguinte o pega com o tempo inteiro". Ela não vale
para todo deep:

- a home do deep só é paga se a vez dela couber antes de `prazo − (DEEP_FIM_MS + 2 × intervalo + CHAMADA_MIN_MS + atraso)`;
- com `Crawl-delay` 20 s isso é ≈ **12–16 s depois do início do poll**;
- o `robots.txt` direto (`buscarRobots`, `index.ts:996`) segue até `MAX_REDIRECTS = 5` saltos, cada um com até
  `ROBOTS_MS = 8 s`.

**Reproduzido no `index.ts` publicado (v11)**, com o harness da `043` copiado para o scratchpad. O deep é o 1º e único job do
poll, com `Crawl-delay` 20 e o `robots.txt` levando o tempo da tabela:

| `Crawl-delay` | robots (s) | Desfecho | Custo | Chamadas ao provedor | `kick` |
|---|---|---|---|---|---|
| 20 | 0 / 6 / 9 / 12 | `concluido` | 3–4 itens | 2–3 | `sem_trabalho` |
| 20 | **16 / 20 / 25 / 30** | **`retentar/sem_tempo`** | **0** | **0** | **`sem_progresso`** |

Com o `apply` v7, esse retorno não conta e não recua. O job fica `pendente` com `proxima_em = null`, o `has_work` fica
verdadeiro, e o cron das :35 chama a edge, que devolve de novo, **toda hora, sem fim**. A guarda da v11 (`index.ts:1647`)
impede o laço de encadeamento, mas não a repetição pelo cron.

A pendência da rodada nunca zera, e a triagem recusa com "1 leitura(s) de site pendente(s)" para sempre, sem motivo. Antes
da `045c`, a 5ª devolução fechava o job como `falhou/provedor_indisponivel`: o diagnóstico era errado (o achado CX-135), mas
o job **terminava**.

A probabilidade é baixa (`Crawl-delay` alto mais `robots.txt` com redirecionamentos lentos) e o custo é zero. Só que a
consequência é a rodada inteira presa até alguém cancelar o site, e a 9.0 tem 452 empresas.

*Correção sugerida.* Separar "tarde" de "não cabe".

- **(a)** A edge manda `sem_tempo` só quando o job **não** foi o 1º da faixa e cabia no início. Para o 1º job, manda
  `sem_tempo_no_inicio`, que o `apply` conta como devolução com recuo (termina em `liberacoes_max`, ou fecha
  `falhou/nao_cabe_no_poll`, que é o nome certo).
- **(b)** Ou o `apply` limita o `sem_tempo` sem custo por job (coluna ou contador em `motivo`, ex.: 3 seguidos → conta).

Mais um caso na `043` (o deep 1º do poll com robots de 16 s, contra (a)) e um na `045`.

### 🟢 Problemas Minor

**m1. O que a 6.0–9.0 herdam desta tarefa está só no README (Dívidas), não nos `0N_task.md`.**

As reviews anteriores registraram "Herdado do review da N" em cada tarefa seguinte, e é lá que o executor de cada uma lê. Faltam:

- **`08_task.md`:**
  - o M1 (tirar o "§5 direto"; sempre chamar o `start`);
  - o kick logo depois do `start` (até 1 h de espera sem ele);
  - a RPC/pergunta de **retomar** a leitura parada (o `site_retomado` foi gravado por `INSERT` à mão);
  - a pergunta do teto do M2;
  - ler `completo` **junto** de `autorizado`/`site.pendencia` (antes do "sim", `completo = true`);
  - o rótulo "Custo máximo" da mensagem `CUSTO-E-TEMPO-PERFIS`, que hoje soma uma estimativa (m4);
  - o `start` com `limite`, que não soma o site.
- **`07_task.md`:** o `site.nao_e_bom_alvo` da triagem é **só a home** (o bom alvo final é da decisão 14).
- **`09_task.md` (hoje `13_task.md`):** o `saida_cortada` em 10 de 24 (`MAX_TOKENS_IA`, jev → `gemini-3.8-flash`) e a calibração de
  `ob_cx_site_parametros()` (m4).

Também: os checkboxes da `05_task.md` não foram marcados com a evidência (a 4.0 marcou cada subtarefa com o número), e
`tasks.md` não marca a 5.0.

**m2. O registro da integração diz "as quatro execuções" do cron, e foram 16.**

As 12 omitidas (01:35–12:35) são justamente a prova de que **a parada não custa nada**: zero POST à edge com a rodada parada
(`function_edge_logs`). Vale escrever isso.

As respostas 276070 (purga ociosa) e 276144 (o 402) citadas no `INTEGRACAO-site-5-0.md` já não existem em
`net._http_response`, porque o pg_net guarda 6 h. Registrar o TTL junto do método ("só forma em `net._http_response`"),
e que, passadas 6 h, a prova fica em `function_edge_logs`.

**m3. O evento `enriquecimento_autorizado` pode dizer `so_site: true` num "sim" que também pagou a Apify.**

`045_ob_cx_site_etapa5.sql:873–897`: o ramo roda na chamada com `v_n = 0`. A edge chama `profile` antes de `company`. Com
os perfis no cache e alguma empresa a buscar, a chamada de perfil grava `so_site: true`, e a de empresa reserva o run (sem
gravar outro evento, porque a autorização já existe). O dado da trilha fica errado. Não muda comportamento.

*Correção:* gravar o `so_site` só se `ob_cx_enrich_candidates(p_round_id, 'company')` também estiver vazio, ou deixar a
autorização `so_site` só para a chamada `company` (a última do `start`).

**m4. A linha do site é estimativa, mas entra em `total_pior_caso_usd`, e a skill viva a mostra como "Custo máximo".**

`mensagens-conexoes.md:124` diz `| Custo máximo | US$ {total_pior_caso_usd} |`. Desde a 5.0 esse número inclui
`site_usd`, que é estimativa (o m4 da 2.0: "nunca o número como garantia"). Os parâmetros já divergem do medido nas duas
integrações:

| | Parâmetro | Medido |
|---|---|---|
| IA da home | `ia_estimada_usd` 0,01 (a meta) | mediana ≈ 0,018 (−45%) |
| Deep | 0,075 | 0,043–0,047 |

Hoje um erro compensa o outro, mas não por desenho.

A linha do site também não tem a espera do cron (até 60 min), como a da Apify tem (`mais_espera_do_cron_ate_min: 20`).

*Correção:* `site.mais_espera_do_cron_ate_min: 60` no plano. Na 8.0, separar "custo máximo da leitura dos perfis" e
"estimativa da leitura dos sites". Na 9.0, calibrar `ia_estimada_usd` com o medido.

**m5. O único corte automático não tem piso de confiança, e o `motivo_detalhe` não guarda a confiança.**

`047_ob_cx_screen_concorrente.sql:172` corta com `decisao.concorrente.valor = 'sim'` em qualquer confiança do bom alvo. O
campo `concorrente` não tem confiança própria. O deep, que poderia virar a decisão, é excluído para concorrente (`aprofundar
= !ehConcorrente && …`), e a triagem só lê a home.

Hoje as 7 decisões de concorrente válidas são `alta`. Mas, se vier um concorrente de confiança `baixa`, ele sai da planilha
sem ninguém ver a dúvida.

*Correção (decisão da dona):* guardar `confianca` no `motivo_detalhe` (`{fonte, lido_em, confianca}`), para a lista "ficou
de fora" da 7.0 mostrar; ou cortar só com `alta`/`media` e marcar o resto.

## ✅ Destaques Positivos

- **A regra única da espera.** `ob_cx_site_pendencia` é usada pela triagem, pelo `completo` do plano do site e pelo do plano
  da etapa 5. A `045` caso 05 prova que a chave `pendencia` do plano é a mesma da função. Isso fecha o m4 da 2.0 sem duplicar
  regra.
- **A entrada pela claim, e o porquê escrito.** Com a rede já lida a colheita não roda, então pela colheita a fila nunca
  nasceria. A claim cria as homes com `on conflict do nothing`, fecha a leitura válida como `reaproveitado` e cria o deep que
  falta no mesmo laço. O `has_work` usa a mesma regra (caso 02).
- **O "sim" com tudo reaproveitado** grava a autorização uma vez só (caso 07: três chamadas, um evento). A colheita
  (`auto`) nunca autoriza, e rodada sem empresa com site não muda de fase.
- **O preso do site no saldo da Apify, dos dois lados.** A reserva recusa, o plano mostra, o `has_work` dorme e acorda quando
  o preso sai (caso 08). A suíte confere a linha de base viva antes.
- **O corte de concorrente** está na prioridade pedida (bloqueada > concorrente > opt-out, `013` caso 19). Leitura vencida
  não corta. O `motivo_detalhe` é `{fonte: site, lido_em}`, sem nome (a suíte confere com regex). "Não é bom alvo" e a rede
  do RF-14 passam e são só contados.
- **A rede do RF-14** foi feita nos três lugares (validador, `apply` e espelho na edge), com paridade nos 43 casos e o "não"
  de quem **não** é potencial cliente continuando recusado (caso 10).
- **A integração mediu e corrigiu.** O `sem_tempo` que devolvia 6 deeps em 3 s e parava a cadeia foi achado ao vivo,
  corrigido no mesmo dia (`045c` + v11) e coberto por suíte e mutante (81, 82). O disjuntor do 402 parou sem pagar,
  confirmado ao vivo. A purga ociosa funcionou no 1º minuto 35.
- **O cron é exatamente o pedido:** `35 * * * *`, só o kick, sem condição própria. Com a rodada parada, 12 execuções sem
  nenhuma chamada à edge. Sem trabalho, ele nem lê o Vault.
- **O executor separou o que não é dele:** a `ob_stop_on_reply` e o `ob_tick` (outra frente) ficaram fora, com a foto antes
  e depois.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (plpgsql do motor: `dry_run`, um escritor, `lock_timeout`, sem DROP/TRUNCATE) | ✅ |
| TypeScript/Node.js (edge fina, `try/finally`, LGPD só contadores) | ✅ |
| Supabase/cron/pg_net (minuto pelo provedor e pela tabela, CX-12; kick sem condição; um worker) | ✅ |
| Logging (eventos e respostas só com códigos e contadores) | ✅ |
| Regras da feature (função viva só com prova reversa; nada fora do prefixo `ob_cx_`) | ✅ |
| Aderência ao PRD (RF-07 "o mesmo sim"; RF-13; RF-22 "para e pergunta") | ⚠️ (M1, M2) |
| Testes (do arquivo, md5 conferido; 82/82; 127/127 mutantes) | ⚠️ (o 16 da `013` fixa o M1; nenhum caso de teto esgotado nem de deep que nunca cabe) |

## O que dos critérios de sucesso NÃO foi cumprido

- **"Um 'sim' só autoriza perfis e sites":** cumprido, mas a triagem não exige o "sim" (M1). Sem ele, os sites não são lidos
  e o corte some.
- **"A fila esvazia sem ação humana (cron + encadeamento)":** cumprido em parte. Ao vivo houve três gestos à mão (o
  `site_retomado`, o poll de verificação e o kick das 13:45). Depois da v11, só um poll foi observado (14:35, os 3 últimos
  deeps). E há dois estados em que a fila nunca esvazia: teto (M2) e deep que não cabe (M3).
- **"Concorrente sai com o motivo escrito; nenhum outro corte novo":** cumprido.

## O que a 6.0/7.0/8.0/9.0 herdam (para o Tratamento registrar nos `0N_task.md`)

- **8.0:**
  - sempre `start` (M1);
  - kick depois do `start`;
  - retomar a leitura parada (RPC ou receita);
  - a pergunta do teto (M2);
  - `completo` junto de `autorizado`;
  - "Custo máximo" × estimativa (m4);
  - `limite` sem o site.
- **7.0:** a coluna "bom alvo" usa o bom alvo final (decisão 14). O `site.nao_e_bom_alvo` da triagem é só a home. A
  `confianca` do concorrente na lista "ficou de fora", se a dona quiser (m5).
- **9.0:** `saida_cortada` 10/24 (`MAX_TOKENS_IA`); calibrar `ia_estimada_usd`; teto da rodada com a margem da reserva (M2);
  o TTL de 6 h do `net._http_response` na auditoria (m2).

## Efeito em produção agora (o cron ligado, nenhuma rodada aberta)

| Item | Estado |
|---|---|
| Rodadas | 9, todas `abortada` |
| `ob_cx_site_has_work()` | falso |
| `ob_cx_site_purga_lista` | vazia (198 objetos, todos de leitura válida) |
| Worker | solto |
| Presumidos abertos | 0 |
| `ob_cx_enrich_has_work()` | falso |

Daí, a cada hora o kick devolve `sem_trabalho` em ~0,3 s, sem ler o Vault e sem chamar a edge. **Custo zero.**

- **A próxima chamada sozinha** vem com um `ob_cx_site_reler`, ou quando um resumo de 90 dias vencer (a partir de ~19/01):
  aí o kick chama a edge com `purga: true`, que é o relógio da LGPD funcionando.
- **O risco real é a skill 0.7.0, que já está com o time.** Uma rodada nova:
  - com algo a buscar, o `start` passa a autorizar uma leitura paga de sites que a conversa não mostra (a linha do RF-07
    só chega na 8.0);
  - sem nada a buscar, a receita pula o site inteiro (M1).
- Enquanto a 8.0 não sai, vale dizer ao time que não rode `/gerar-campanha-conexoes` em rede real. É a mesma ressalva da 1.0
  ("não pontuar rodada real antes da 6.0").

## Recomendações

1. **M1:** a pendência e a triagem exigem o "sim" quando há empresa com site sem leitura válida; a `013` caso 16 passa a
   exigir a recusa; a 8.0 tira o "§5 direto".
2. **M2:** pendência com `sem_saldo`/`parou_por` de teto; mensagem com a saída; `cabe_no_teto` com a margem da reserva; um
   caso de teto esgotado.
3. **M3:** separar o `sem_tempo` tardio (não conta) do que não cabe no início do poll (conta e termina); um caso na
   `043`/`045` com o deep 1º do poll e o robots lento.
4. **m1:** escrever os blocos "Herdado do review da 5.0" nas tarefas 7.0, 8.0 e 9.0, e marcar a `05_task.md` com a
   evidência.
5. **m2–m5:** corrigir o registro (16 execuções, o TTL do pg_net); o `so_site` só quando nada for pago; separar estimativa de
   máximo na fala; decidir com a dona o piso de confiança do concorrente.
6. Antes de qualquer rodada real, dizer ao time que não use a skill 0.7.0 até a 8.0.

## Veredito

**MUDANÇAS SOLICITADAS.** O trabalho entregue é sólido e foi provado como a feature exige:

- md5 de migrations, corpos e edge;
- prova reversa conferida por diff;
- suítes do byte salvo;
- integração com a forma das respostas;
- o cron ao vivo, inclusive parado sem custo.

Mas a promessa central da tarefa, "a triagem espera os sites" com a fila andando sozinha, tem três buracos: a triagem sem o
"sim" (M1), o teto que trava sem dizer (M2) e o deep que nunca termina (M3).

São correções pequenas, todas em funções da própria feature (`ob_cx_site_pendencia`, `ob_cx_screen`, o `apply`, a edge),
sem tocar em nada vivo do motor. M1 tem de entrar antes de qualquer rodada real; M2 e M3, antes da 9.0. Depois disso, e com
os contratos registrados nas tarefas seguintes (m1), a 5.0 fecha.

## Tratamento (22/10/2026, executor — decisões da sessão principal)

**Banco — duas migrations novas** (nenhum objeto removido, nenhuma tabela esvaziada; só funções do prefixo `ob_cx_`):

- **`ob_cx_site_v5e_review`** ([`045d`](../../045d_ob_cx_site_review_5_0.sql), 15:30:49 UTC, `24e9b94f…`, 66.078 bytes) — a fila e
  os planos: `ob_cx_site_parametros`, `ob_cx_site_pendencia`, `ob_cx_site_plan`, `ob_cx_enrich_plan`, `ob_cx_enrich_reserve` e o
  `ob_cx_site_apply` **v8**;
- **`ob_cx_site_v5f_triagem_review`** ([`047b`](../../047b_ob_cx_screen_review_5_0.sql), 15:32:03 UTC, `245a5f72…`, 22.449 bytes)
  — `ob_cx_screen` e `ob_cx_screen_verdicts`.

md5 de `schema_migrations` = arquivo nas duas. **As 8 funções vivas com a prova reversa no banco** (uma consulta que desfaz, no
`prosrc` publicado, as trocas do gerador — cada uma aparece uma vez no corpo de antes — e tira o md5):

| Função | Antes | Agora | Desfeito |
|---|---|---|---|
| `ob_cx_site_parametros` | `a61db04e…` | `0727bd6c…` | `a61db04e…` ✅ |
| `ob_cx_site_pendencia` | `3262addc…` | `67f498b7…` | `3262addc…` ✅ |
| `ob_cx_site_plan` | `85398b58…` | `a909f20a…` | `85398b58…` ✅ |
| `ob_cx_enrich_plan` | `694b66ca…` | `b1806ff5…` | `694b66ca…` ✅ |
| `ob_cx_enrich_reserve` | `08eed0ae…` | `0aec3bb5…` | `08eed0ae…` ✅ |
| `ob_cx_site_apply` (v7 → **v8**) | `8cc8a5ea…` | `2ae5fdf1…` | `8cc8a5ea…` ✅ |
| `ob_cx_screen` | `c2d11cae…` | `a407552c…` | `c2d11cae…` ✅ |
| `ob_cx_screen_verdicts` | `7923b85c…` | `b3ab575d…` | `7923b85c…` ✅ |

Os "antes" foram conferidos no banco imediatamente antes de aplicar. O kick (`f6c63aa2…`) e o `has_work` (`688038f2…`) **não
mudaram**. Atributos iguais aos de antes (definer, `search_path`, `lock_timeout`, volatilidade, ACL — conferidos no `pg_proc`).
**Estado atual: `045` + `045b` + `045d` (a fila e os planos; o `apply` é a v8) e `047` + `047b` (a triagem).**

**Edge `ob-cx-site` v12** — 15:42 UTC, **112.243 bytes**, `b6ff37de…`, publicada pelo MCP (por subagente) e **publicado = arquivo
por bytes** (`get_edge_function` salvo em arquivo: 112.243 / `b6ff37de…` nos dois), `verify_jwt=false`, ACTIVE. O diff v11 → v12 tem
só o M3 (a marca do job, o `sem_tempo_no_inicio`, a faixa que segue, a guarda `sem_progresso` fora).

**Suítes** (SQL do arquivo pelo envelope; placar conferido por mim em `query_logs`, `%ARQUIVO md5%`/`%PLACAR%`, com o md5 do arquivo
enviado = o do disco; **uma tentativa cada** — a `044` foi interrompida na 1ª transcrição, antes de chegar ao banco, e rodou na 2ª):

| Suíte | Hora (UTC) | md5 | Placar |
|---|---|---|---|
| `045_ob_cx_site_etapa5.test.sql` | 15:52 | `b578928a…` (49.347 B) | **17/17** (13 + 14–17 do review) |
| `013_ob_cx_screen.test.sql` | 15:55 | `46b0dba8…` (51.044 B) | **19/19** |
| `040_ob_cx_site.test.sql` | 16:01 | `bbb54b78…` (93.864 B) | **36/36** (kick vivo `f6c63aa2…`) |
| `042_ob_cx_site_decisao.test.sql` | 16:03 | `84b12ce3…` | **19/19** |
| `009_ob_cx_enrich_apply.test.sql` | 16:06 | `659987e2…` | **29/29** |
| `010_ob_cx_enrich_cron.test.sql` | 16:07 | `7dbdcf9f…` (sem mudança) | **7/7** |
| `014_ob_cx_screen_paridade.test.sql` | 16:08 | `8fb3ce7d…` (sem mudança) | **6/6** (2.381 leads, 0 divergência) |
| `015_ob_cx_screen_vivo.test.sql` | 16:09 | `ab4094af…` (sem mudança) | **5/5** |
| `006_ob_cx_blindagem.test.sql` | 16:09 | `a01cdab4…` (sem mudança) | **12/12** |
| `044_ob_cx_site_resumo.test.sql` | 16:13 | `117d8cd6…` | **12/12** |
| `043_ob_cx_site.unit.test.mjs` (Node 24, contra o `index.ts` = v12) | — | `e6f699bf…` | **84/84** |
| `043_ob_cx_site.mutantes.mjs` | — | `2ff95972…` | **131 de 131** pegos (M0 antes) |

### Achado → feito → prova

| Achado | O que foi feito | Prova |
|---|---|---|
| **M1** a triagem segue sem ler os sites quando o "sim" não foi dado | `ob_cx_site_pendencia` ganhou **`nao_autorizada`**: rodada **sem nenhum** evento de autorização (nem `enriquecimento_autorizado` nem `_cancelado`) conta as empresas distintas das pessoas listadas com site no cadastro e sem leitura válida (a sugestão do review, como estava). `ob_cx_screen` recusa **`leitura_do_site_nao_autorizada: N empresa(s) com site sem leitura valida e a leitura do site nunca foi autorizada - dar o "sim" da etapa 5 (o start; com os perfis ja lidos ele so autoriza os sites e nao paga a Apify) antes da triagem`**, depois da `enriquecimento_incompleto`. O "sim" cancelado segue liberando (decisão explícita); a rede já lida passa sem o "sim". O `completo` do plano do site (e o da etapa 5) só vale com `nao_autorizada` zerada. A `013` caso 16 passou a **exigir** a recusa (texto inteiro); a R1 da `013` (nunca autorizada) ganhou as leituras válidas das suas empresas com site — é a "rede já lida", que passa — e a R9 do caso 19, o "sim" cancelado (a concv vencida não segura). Registrado na `08_task.md`: o "§5 direto" sai da receita (`receitas-conexoes.md:77`) e da `SKILL.md:103` — o `start` é sempre chamado, e a recusa nova é traduzida. CX-137 | `045` **14** (sem o "sim": `nao_autorizada` 1 com duas pessoas da mesma empresa, a leitura válida e a pessoa não listada fora, `pendentes` 0, os dois `completo` falsos e o `enriquecimento_completo` verdadeiro; o cancelado zera; a R1 com o "sim", 0); `013` **16** e **19** |
| **M2** o teto que acaba no meio trava a triagem sem dizer por quê | A pendência ganhou **`sem_saldo`** (com o aviso da claim dado — `ob_cx_site_teto_avisado` — e job `pendente` cuja reserva não cabe no saldo) e a parada **`parou_por = 'site_teto_insuficiente'`** (a rodada segue `ativa`). A recusa da triagem: ` (a leitura do site parou: o teto da rodada acabou com N leitura(s) sem saldo - cancelar o resto da leitura do site (ob_cx_site_cancel) para triar sem elas, ou criar uma rodada nova com teto maior)`. O plano do site ganhou **`orcamento.margem_reserva_usd`** = `least(2, deeps) × (0,145 − 0,075) + least(2 − deeps, homes) × (0,032 − 0,020)` e **`cabe_no_teto` = estimativa + margem ≤ saldo**; o plano da etapa 5, `custo_projetado.site_margem_reserva_usd` **dentro do `total_pior_caso_usd`** (o que o `start` da `ob-cx-enrich` compara com o saldo) e do `cabe_no_teto`. A pergunta do RF-22 com as duas saídas em linguagem de negócio e o teto proposto com a margem: `08_task.md`. Não existe RPC que suba o teto (Dívidas). CX-138, CX-139 | `045` **15** — (a) 2 empresas a ler: a margem exata e, com o teto entre a estimativa e a estimativa + margem, os dois planos dizem que **não cabe**; (b) teto 0,05: a claim cria 2 homes, entrega 1 e avisa; `sem_saldo` 1 / parada / `site_teto_insuficiente`; o retorno pago (0,0305) tira o aviso; a 2ª claim avisa de novo, `has_work` dorme; a recusa com o texto inteiro; o `ob_cx_site_cancel` libera. `045` 06, `040` 09 (a margem no `orcamento`), `009` 01 |
| **M3** o `sem_tempo` sem custo não tem mais fim | **Edge v12:** cada job leva uma marca (quando começou); quando a vez do provedor falta (`c4Scrape`), a edge confere se faltaria **também com o poll inteiro** (o tempo do próprio job até ali contra `limite − t0`) e, se sim, manda **`sem_tempo_no_inicio`** — a faixa segue (o job recua); o tardio continua `sem_tempo` e para a faixa. Escolhi a "vez com o poll inteiro" no lugar do "1º job da faixa" da sugestão: com 2 faixas, o 1º job da 2ª pode ficar sem vez porque a 1ª a reservou (o caso 56: a 4ª faixa) — isso é tarde, não "não cabe". A guarda `sem_progresso` saiu (inalcançável: o 1º job de cada faixa cabe, conta, ou cedeu a vez a quem pagou) e o mutante dela também. **`apply` v8** (sugestão (a) **e** (b)): `sem_tempo_no_inicio` conta devolução **e recua**; só o 1º `sem_tempo` tardio **seguido** do job não conta — o 2º seguido (a claim, por `created_at`, põe o job devolvido primeiro no poll seguinte) **conta e recua**, a rede para os caminhos que a edge não classifica (endereço e robots que gastam o poll); na 5ª, **`falhou/nao_cabe_no_poll`**. CX-140 | `043` **82** (reescrito: o deep 1º do poll com ritmo 1/min = `sem_tempo_no_inicio` sem custo, a faixa pega o 2º, o kick é chamado), **83** (o **cenário do revisor**: deep 1º e único, `Crawl-delay` 20 s, robots em 16 s por dois saltos de 8 s = `sem_tempo_no_inicio`, 0 custo, 0 chamada ao provedor; em 0 e 12 s lê e aprofunda), **84** (a home 1ª que gasta 80 s no robots e nos saltos do endereço); 56, 70, 75, 77 e 81 seguem `sem_tempo` (tardios); 5 mutantes novos pegos; `045` **16** (no início: conta e recua; na 5ª, `nao_cabe_no_poll`; tardio: o 1º não conta, o 2º seguido conta e recua, o 5º fecha) e 13 sem mudança |
| **m1** o que a 6.0–9.0 herdam só estava no README | Blocos **"Herdado do review da 5.0"** na `06_task.md` (quem chega à nota já passou pelo site — "lido" ≠ "decidido"; o concorrente já saiu; a rede do RF-14 entra no bom alvo final), `07_task.md` (o `nao_e_bom_alvo` da triagem é só a home; a confiança do concorrente na lista "ficou de fora"), `08_task.md` (o "sim" sempre; o kick depois do `start`; retomar a leitura parada; a pergunta do teto; `completo` com `autorizado`/`pendencia`; "Custo máximo" × estimativa; `start` com `limite`; não rodar em rede real até a 8.0) e `09_task.md`, hoje `13_task.md` (`saida_cortada` 10/24; calibrar os parâmetros; o teto com a margem; `nao_cabe_no_poll`; o TTL de 6 h). A `05_task.md` marcada com a evidência e o `**Status:**`; `tasks.md` com `[x] 5.0` | — |
| **m2** "as quatro execuções" | `INTEGRACAO-site-5-0.md`: **16** execuções, as 12 com a rodada parada **sem nenhum POST à edge** (`function_edge_logs`: 11 na janela, nenhum entre 00:36 e 13:33 — a parada custa zero), o kick e o tick lado a lado; e o **TTL de 6 h** do `net._http_response` junto do método (276070/276144 já tinham saído; depois disso a prova é o `function_edge_logs`, POST 200 em 1.804 e 8.306 ms) | — |
| **m3** `so_site: true` num "sim" que pagou a Apify | `ob_cx_enrich_reserve`: o ramo `v_n = 0` só grava a autorização `so_site` quando `ob_cx_enrich_candidates(p_round_id, 'company')` também está vazio (ou na chamada `company`); com empresa a buscar, quem autoriza é a reserva do run de empresa do mesmo `start`, sem `so_site`. CX-141 | `045` **17** (perfil simulado e gravando: sem `autoriza_site` e sem evento; a de empresa reserva 1 item e grava a autorização sem `so_site`, a fase vai a `enriquecendo`); `045` 07 sem mudança |
| **m4** a linha do site é estimativa e a skill a chama de "Custo máximo" | `ob_cx_site_parametros().home.ia_estimada_usd` **0,018** (a mediana medida; era a meta, 0,01): a estimativa por empresa vai a **0,020**; a reserva e o deep não mudam (o deep medido abaixo da estimativa fica para a 9.0, Dívidas). O plano do site diz **`mais_espera_do_cron_ate_min: 60`**. Na `08_task.md`: separar "custo máximo da leitura dos perfis" de "estimativa da leitura dos sites" e avisar a espera de até 1 h do cron se a skill não chamar o kick. CX-141 | `045` 15 e 17; `040` 07, 09, 31 (0,012 → 0,020) |
| **m5** o corte sem piso de confiança e sem a confiança registrada | O `motivo_detalhe` do `empresa_concorrente` passou a **`{fonte: 'site', lido_em, confianca}`** (a do bom alvo — o campo `concorrente` não tem a sua). **O piso não entrou** (decisão da dona, levada pela sessão principal): registrado como **ponto aberto** nas Dívidas e na `07_task.md`. CX-142 | `013` **19** (o detalhe exato com `confianca: alta`; ainda sem nome) |

**Ressalvas que ficam (não são código desta tarefa):**

- **A skill 0.7.0 com o time** manda pular o "sim" numa rede já lida e não traduz a recusa nova — falha fechada (a triagem não segue
  sem os sites), mas a conversa ficaria sem saída. **Não rodar `/gerar-campanha-conexoes` em rede real até a 8.0** (README, Dívidas;
  `08_task.md`). Sugiro que a sessão principal diga isso ao time.
- **Nenhuma rodada nova ao vivo:** as correções do review estão provadas nas suítes (o cenário do M3 é o caso 83 da `043`, contra o
  `index.ts` publicado). A 9.0 (rede inteira) é a primeira rodada real com elas.
- **Produção agora:** 0 rodadas abertas; `ob_cx_site_has_work()` e `ob_cx_enrich_has_work()` falsos; os 4 crons `ob_cx_*` como antes
  (o `ob_cx_site_poll` segue `35 * * * *`, só o kick). Nada fora do prefixo `ob_cx_` foi tocado; os arquivos da frente do motor
  (`CLAUDE.md` da raiz, `contrato-motor.md`, `motor/*`, as linhas do `ob_tick` no `INDEX.md`) não foram editados. Sem commit.

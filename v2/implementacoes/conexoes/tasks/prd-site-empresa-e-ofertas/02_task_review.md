# Review: Task 2.0 - Estrutura da leitura do site, inerte

**Revisor**: AI Code Reviewer
**Data**: 2026-10-21 (UTC)
**Arquivo da task**: 02_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 2.0 entrega a estrutura que a tarefa pede, e ela está de fato **inerte**: zero linha nas três tabelas, zero objeto no
bucket, nenhum cron, nenhum evento `site_*`. O que foi entregue:

- **`ob_cx_sites`**, o cache por empresa. `valido_ate` é coluna gerada (leitura + 90 dias) e o RF-11 está num CHECK:
  só existe decisão com site `lido`.
- **`ob_cx_site_jobs`**, a fila. O lease (`claim_id` + `lease_ate` + `reservado_usd`) vale junto ou não vale, e os
  CHECKs limitam as tentativas pagas a 2 e as devoluções a 5.
- **`ob_cx_site_calls`**, o custo por chamada. O `service_role` só lê as três tabelas.
- **O bucket `cx-sites`**: privado, sem policy, 5 MiB, só `text/markdown`.
- **13 funções** (`plan`, `claim` com `SKIP LOCKED`, `apply` escritor único, `has_work`, `kick` sem cron) e o ramo novo
  de `ob_cx_cost_daily`.
- A suíte `040` com 29/29.

O acabamento é bom. Escritor único é regra da estrutura. O texto de página não entra por chave desconhecida. Repetir a
mesma aplicação (replay) e perder o lease são casos distintos graças ao `p_claim_id`. O kick separa `secret_lookup_failed`
de `secret_ausente`, e a suíte prova isso numa cópia do corpo vivo.

**Por que MUDANÇAS SOLICITADAS mesmo sendo inerte.** A tarefa existe para entregar lease, reaproveitamento por 90 dias e
reserva × saldo, e a 3.0, a 4.0 e a 5.0 vão se apoiar exatamente nisso. Rodei cenários reais das funções publicadas, em
blocos que desfazem tudo, e quatro deles falham fora do caminho feliz:

1. **Reaproveitar a home não cria o aprofundamento que faltou** (M1, provado). O cache não guarda a decisão de
   aprofundar. Se a rodada que leu a home é cancelada antes do deep, ou se o deep esgota as tentativas, a empresa fica
   **90 dias sem resumo** em todas as rodadas. O `has_work` dá falso, então ninguém percebe.
2. **Lease vencido solta a reserva de uma tentativa que o próprio código presume paga** (M2). É o mesmo buraco do M3 da
   3.0: o teto deixa de ser teto exatamente quando a edge morre.
3. **O plano diz "custo 0, cabe no teto" numa rede nova** (M3, provado). Esse é o caso principal da feature: a primeira
   rodada de uma conta. Com 800 pessoas sem perfil, `custo_pior_caso_usd = 0` e `cabe_no_teto = true`, enquanto
   `custo_desconhecidas_pior_caso_usd = 69,60`. A suíte fixa esse comportamento.
4. **`has_work` verdadeiro com claim vazia** (M4, provado). Uma empresa fica presa como "em voo" por um job morto de
   rodada cancelada. Resultado: o kick chama a edge para nada a cada ciclo, e a outra rodada nunca termina os sites.

Há ainda **M5**: a lista fechada de situações não tem o `bloqueado` (anti-robô/WAF, `403 blocked`) que a techspec manda a
3.0 gravar. Mudar o CHECK depois exige `DROP CONSTRAINT`, que o conector recusa.

Tudo isso se corrige agora, com tabela vazia e funções que ninguém chama, por `create or replace` e uma migração curta.
Os itens que exigem `DROP CONSTRAINT` passam pelo SQL Editor.

### Reconferido no banco (só leitura e blocos desfeitos, 21/10 ~04:50–05:10 UTC)

- **Migrations = arquivos.** Em `schema_migrations`:
  - `ob_cx_site_v1a_schema` (`20261021042155`) tem `md5(statements)` = `b9fca181…` (15.683 bytes);
  - `ob_cx_site_v1b_funcoes` (`20261021042506`) tem `f13ed67d…` (57.448 bytes).

  Os dois batem com o `md5sum` do disco, que está em LF. Nenhuma outra migration entre a `039d` (03:22) e a `040`.
- **13 corpos = arquivo.** Extraí os corpos `$$…$$` da `041` por regex (Python, sem CR) e comparei com `md5(prosrc)`. Os
  13 batem, e são os mesmos md5 fixados em `c_md5` da suíte. A `041` só cria esses 13 nomes, todos novos, mais a view.
  A `040` só cria tabelas novas, triggers nas tabelas novas e o bucket. A única coisa viva redefinida é
  `ob_cx_cost_daily`, e os dois ramos antigos são **texto idêntico** ao da `009`.
- **ACLs.**
  - Tabelas: `postgres=arwdDxtm`, `authenticated=r`, `service_role=r`. O `anon` não tem nada.
  - A sequência de `ob_cx_site_calls` só tem `postgres`.
  - RPCs: ACL `{postgres, service_role}`, `SECURITY DEFINER`, `search_path=public, pg_temp`.
  - Ajudantes: ACL `{postgres}`.
  - A `ob_cx_site_domain`, que aparece no prefixo, é da `013` (triagem) e não pertence a esta tarefa.
  - `ob_cx_cost_daily` continua `security_invoker` e sem `anon`.
- **Bucket.** A linha `cx-sites` tem `public=false`, `file_size_limit=5242880` e `allowed_mime_types={text/markdown}`.
  Há RLS em `storage.objects`, com 17 policies, todas presas a outros buckets nomeados (`offer-cvs`,
  `linkedin-ghostwriter-*`, `job-descriptions`).
- **Inerte.** `ob_cx_sites`, `ob_cx_site_jobs` e `ob_cx_site_calls` estão vazias, `storage.objects` do `cx-sites` também.
  `cron.job` não tem nada de `cx_site` e não existe evento `site_*`.
- **Security Advisor**: não cita nenhum objeto novo.
- **Postgres 17.6**, o que viabiliza o `ALTER COLUMN … SET EXPRESSION` da decisão dos 7 dias (abaixo).
- **Placares do byte que rodou** (`query_logs`, `%PLACAR%`/`%ARQUIVO md5%`, md5 conferido com o disco sem CR):

  | Suíte | md5 | Bytes | Placar | Hora (UTC) |
  |---|---|---|---|---|
  | `040` (1ª tentativa) | `921f63e4…` | 65.975 | `syntax error at end of input` | 04:29 |
  | **`040`** | **`0cd09043…`** | **66.101** | **29/29** | 04:37 (depois da `041`, 04:25) |
  | `009` | `aa3b7304…` | 41.702 | 29/29 | 04:44 |
  | `006` | `a01cdab4…` | 10.725 | 12/12 | 04:45 |

- **"Nada vivo mudou" (2.5).** Os md5 agregados do README (`03d63f67…` para os 35 corpos e `e550bafb…` para as 481
  funções) não podem ser refeitos agora, porque o "antes" não ficou guardado. Mas a prova estrutural fecha. As duas
  migrations não redefinem nenhuma função existente. Na única view redefinida, os ramos antigos têm o mesmo texto.
  E `schema_migrations` não tem nada entre a 1.0 e a 2.0.
- **Experimentos** (cinco cenários, em dois blocos `do $x$ … raise exception` que desfazem tudo, sem `DELETE`, fixture
  `zzr02*` e conta `t-cx-rev02-*`). Ver M1, M3, M4, m1 e a decisão dos 7 dias.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/040_ob_cx_site_schema.sql` | ⚠️ Problemas | 2 (M5, decisão dos 7 dias) |
| `v2/implementacoes/conexoes/041_ob_cx_site_funcoes.sql` | ⚠️ Problemas | 8 (M1, M2, M3, M4, m1, m2, m3, m4) |
| `v2/implementacoes/conexoes/040_ob_cx_site.test.sql` | ⚠️ Problemas | 3 (M3 fixado no caso 08, m5, m6) |
| `v2/implementacoes/conexoes/009_ob_cx_enrich_apply.sql` (nota de estado da view) | ✅ OK | 0 |
| `v2/implementacoes/conexoes/README.md` (CX-87–CX-95, dívidas, desvios) | ⚠️ Problemas | 2 (CX-90 sem a ressalva do M3; CX-87 "toda situação 90 dias", ver decisão) |
| `v2/implementacoes/conexoes/CLAUDE.md`, `v2/implementacoes/INDEX.md` | ✅ OK | 0 |
| `tasks/prd-site-empresa-e-ofertas/techspec.md` (bloco "implementado (041…)") | ⚠️ Problemas | 1 (M5 nasce aqui: "bloqueado" fora da lista de situações) |
| `tasks/prd-site-empresa-e-ofertas/tasks.md`, `02_task.md` | ⚠️ | 2.0 e subtarefas sem marcar (coerente com "review pendente") |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Nada é chamado, nenhuma linha existe e nenhum dinheiro corre.

### 🟡 Problemas Major

**M1. Reaproveitar a home não cria o aprofundamento que faltou. Uma empresa pode ficar 90 dias sem resumo, e o
`has_work` dá falso** — `041:418-426` (`reaproveitar` só fecha o job), `041:877-882` (o `deep` só nasce no `apply` da
home, na rodada que leu) e `040:29-79` (o cache não guarda `aprofundar`).

O RF-14 (quem aprofunda) é decidido pela edge **uma vez**, na leitura da home, e vira só um job `deep` **da rodada que
leu**. O cache não guarda essa decisão. Quando outra rodada encontra a home válida, a claim fecha o job como
`reaproveitado` e não pergunta se o aprofundamento existe. Provei com as funções publicadas (bloco desfeito, C1):

1. A rodada A lê a home de X com `aprofundar: true`. Nasce o `deep` da A.
2. A rodada A é cancelada antes do deep (`enriquecimento_cancelado`).
3. A rodada B pede a home de X. A claim responde `reaproveitados: 1`.

Estado final:

```
C1_jobs_X:  deep A pendente (rodada inativa, nunca mais anda) · home A feito · home B feito/reaproveitado
C1_cache_X: situacao lido, decisao sim, resumo NAO, valido por 90 dias
C1_has_work: false
```

O mesmo acontece quando o deep da A esgota as 2 tentativas (`falhou/tentativas_esgotadas`) ou quando a A é abortada. Em
todos os casos, o RF-16 (resumo e ganchos) e o uso do site na nota e na mensagem (RF-18/RF-20) somem em silêncio por 90
dias **para toda rodada**. Nenhum evento registra isso.

**Correção sugerida:**

- Guardar a decisão em `ob_cx_sites`:

  ```sql
  alter table public.ob_cx_sites add column aprofundar boolean not null default false;
  alter table public.ob_cx_sites add constraint ob_cx_sites_aprofundar_check check (not aprofundar or decisao is not null);
  ```

  O `apply` da home grava `aprofundar = v_aprof`.
- No caminho `reaproveitar` da home, dentro da claim, criar o `deep` desta rodada quando três condições valem juntas:
  - `s.aprofundar and s.aprofundado_em is null`;
  - não existe `deep` da mesma empresa `pendente`/`em_voo` numa rodada **ativa**;
  - o comando é `insert … on conflict (round_id, company_slug, etapa) do nothing`.

  O `has_work` já conta `reaproveitar` como trabalho, então nada muda lá.
- Deep esgotado numa rodada não impede a próxima rodada de tentar: é um novo "sim".
- **Teste:** o cenário C1, com a asserção "B ganha o seu `deep` pendente".

**M2. Lease vencido solta a reserva de uma tentativa que o código presume paga. O teto deixa de valer justamente quando
a edge morre** — `041:462-465` e `:481-483` (a reentrega troca a reserva antiga pela nova) e `041:436-441` (`esgotar`
zera `reservado_usd`).

A regra escrita é "lease que expirou: presume-se que gastou" (`041:30`), e a contagem de tentativas segue essa regra
(`tentativas + 1`). **O dinheiro não segue:**

- na reentrega, o saldo devolve a reserva antiga do próprio job (`+ coalesce(v_job.reservado_usd, 0)`) e prende só a
  nova;
- no `esgotar`, a reserva vai a nulo.

Se a edge morreu sem chamar o `apply` (parede de tempo, deploy no meio, queda), o que ela gastou não está em
`spent_usd` nem preso. A soma deixa de bater com o teto. O limite do vazamento é uma reserva por job: US$ 0,032 na home e
US$ 0,145 no deep. No caso patológico em que a edge morre sempre, as 452 empresas da rede da dona podem vazar até
**452 × 0,145 ≈ US$ 65** contra um teto de US$ 15. Esse caso já aconteceu uma vez nesta feature: na 3.0, o orçamento de
tempo somava 170 s contra uma parede de 150 s (M4 do review da 3.0). É o mesmo desenho do M3 da 3.0, em que o
`inicio_incerto` soltava o teto de um run em voo, e lá foi classificado como Major.

**Correção sugerida:** a reserva de um claim vencido vira um **presumido**, que só sai quando o `apply` atrasado daquele
claim liquida o custo real.

- Criar a tabela

  ```sql
  create table ob_cx_site_presumidos (
    claim_id uuid primary key, job_id uuid, round_id uuid, usd numeric(10,4), liquidado_em timestamptz
  );
  ```

  ou, mais simples, guardar `presumido_usd` + `presumido_claim` no próprio job.
- Na reentrega e no `esgotar`, gravar `(claim antigo, reserva antiga)`.
- `ob_cx_site_reservado` passa a somar os presumidos não liquidados da rodada.
- O caminho `claim_perdido` do `apply` liquida o presumido daquele `claim_id`: troca a presunção pelo custo real.
- O presumido cai sozinho quando a rodada sai de `enriquecendo`.
- **Teste:** um lease que vence mantém o saldo com a reserva antiga; o `claim_perdido` com custo real a solta e soma
  `spent_usd`; um `esgotar` também mantém o presumido.

**M3. O plano diz "custo 0, cabe no teto" numa rede nova, que é a primeira rodada de qualquer conta. A suíte fixa isso**
— `041:240-266` (`a_ler` só conta empresas de quem **já tem perfil**), `041:291` (o resto vai para
`custo_desconhecidas_pior_caso_usd`), `041:335` (`cabe_no_teto` compara só `v_custo`) e `040.test:342-346`.

O RF-22 pede o custo do site **antes do "sim"**. A techspec fixa o contrato
`{a_ler, reuso, aprofundar_estimado, custo_pior_caso_usd, tempo_estimado_s}`. No momento do "sim" (fase `listada`), uma
rede nova ainda não tem nenhum perfil colhido, então nenhuma empresa é conhecida. Provei (bloco desfeito, C4):

| Rodada | `a_ler` | `custo_pior_caso_usd` | `custo_desconhecidas_pior_caso_usd` | `cabe_no_teto` | `tempo_estimado_s` |
|---|---|---|---|---|---|
| 800 pessoas sem perfil (rede nova) | **0** | **0** | 69,60 | **true** | 0 |
| a rede da Karime (itens da `e57624d3`, perfis no cache) | 452 | 39,32 | 0,087 | false | 12.430 |

Os problemas, em ordem de gravidade:

- **Um consumidor que segue a techspec (a 5.0 e a skill) lê US$ 0 e "cabe".** O custo verdadeiro está numa chave que a
  techspec não conhece, e o `cabe_no_teto` ignora essa chave.
- **A estimativa das desconhecidas conta 1 empresa por pessoa**, todas aprofundadas. Na rede real, 811 pessoas viraram
  483 empresas (0,6 por pessoa), então o número sai ~1,7× acima do pior caso realista.
- **O tempo das desconhecidas é zero.**
- **A suíte (caso 08) congela o comportamento.** Ela afirma `cabe_no_teto = true` com
  `custo_desconhecidas_pior_caso_usd > 0`.

**Correção sugerida:**

- `custo_pior_caso_usd` (o nome da techspec) passa a ser o **total**: conhecidas + desconhecidas.
- A estimativa das desconhecidas usa, quando há histórico, a razão
  `count(distinct company_slug) / count(*)` de `ob_cx_profiles` com empresa. Sem histórico, fica 1 empresa por pessoa.
  O detalhe vai em `custo_conhecidas_usd`/`custo_desconhecidas_usd`.
- `cabe_no_teto` compara o total.
- `tempo_estimado_s` inclui as desconhecidas.
- O CX-90 do README ganha a ressalva.
- **Teste:** o caso 08 passa a afirmar `cabe_no_teto = false` quando só as desconhecidas estouram, e entra o cenário C4
  com rodada sem perfil.

**M4. `has_work` verdadeiro com claim vazia: um job morto de rodada inativa trava a empresa para todas as rodadas, e o
kick chama a edge para nada** — `041:453-460` (a regra "mesma empresa em voo" não olha o vencimento do lease nem se a
rodada está ativa), `041:952-955` (o `has_work` não aplica essa regra) e `041:988-990` (o kick só olha lease **válido**).

A sequência (bloco desfeito, C2):

1. O job de Y da rodada C é entregue.
2. A edge morre e a rodada C é cancelada. O job fica `em_voo` com o lease vencido, e a claim não o vê mais porque só
   percorre rodadas ativas.
3. A rodada B pede Y.

```
C2_has_work: true          C2_worker_em_voo_valido: false   (o kick chamaria a edge)
C2_claim1: entregues 0, mesma_empresa_em_voo 1               C2_claim2: igual
C2_reservado_C: 0,032      (presa enquanto C existir)
```

As consequências:

- O cron (`:35`, que chega com a 5.0) e o kick encadeado chamam a `ob-cx-site` a cada ciclo para uma claim vazia. Se a
  3.0 calcular `reinvocar` pelo `has_work`, isso vira **laço apertado de edge**.
- A rodada B **nunca termina os sites**. Com a 5.0 (a triagem espera os sites), B fica parada em `enriquecendo` para
  sempre.

O mesmo vale para uma rodada que sai de `enriquecendo` com job em voo e para a parada por configuração de outra rodada.

**Correção sugerida:**

- Na claim, a regra "ocupada" passa a contar só lease **válido**:

  ```sql
  … and o.status = 'em_voo' and o.lease_ate > now() …
  ```

  Um job morto de rodada inativa deixa de travar a empresa. Se aquela rodada voltar, o job dela cai em `reaproveitar`.
- O `has_work` usa a **mesma** regra de "ocupada", para os dois nunca divergirem.
- Opcional: a claim varre os `em_voo` vencidos de rodada inativa (`cancelado`, motivo `rodada_inativa`, reserva solta,
  ou presumida pelo M2).
- **Teste:** o cenário C2, com a asserção "B entregue" e "`has_work` = (claim entregaria ou fecharia algo)" nas
  fixtures da suíte.

**M5. A lista fechada de situações não tem o "bloqueado" (anti-robô/WAF) que a techspec manda a 3.0 gravar. Mudar
depois exige `DROP CONSTRAINT`** — `040:53-55` (`ob_cx_sites_situacao_check`), `041:575-576` (`c_situ`) e
`041:817-820` (eventos). A origem é a `techspec.md`, § "Pontos de integração": `403 blocked/login-wall` →
`bloqueado`/`so_login`.

O RF-09 (item 1) e o RF-11 nomeiam "bloqueado" como uma situação da leitura. A techspec manda a 3.0 traduzir o
`403 blocked` do crawl4ai em `bloqueado`. Só que a lista que a 2.0 copiou da própria techspec tem `bloqueado_robots`,
`so_login` e `robots_inalcancavel`, e nenhum `bloqueado`. A 3.0 vai ter de escolher entre três saídas ruins:

- gravar `bloqueado_robots`, o que diz à dona que o `robots.txt` proibiu quando foi um anti-robô;
- gravar `fora_do_ar`, que é outra natureza;
- abrir a constraint.

É exatamente o "diagnóstico errado permanente" que o `CLAUDE.md` manda evitar. Abrir a constraint exige
`ALTER TABLE … DROP CONSTRAINT`, que o `apply_migration` recusa ("declined", ver a memória do projeto). Por isso é mais
barato decidir **antes da 3.0**, com a tabela vazia.

**Correção sugerida:**

- Pelo SQL Editor (gesto da dona), na mesma migração da decisão dos 7 dias:

  ```sql
  alter table public.ob_cx_sites drop constraint ob_cx_sites_situacao_check,
    add constraint ob_cx_sites_situacao_check check (situacao in (…, 'bloqueado'));
  ```

- `c_situ` e o mapa de eventos (`bloqueado` → `site_bloqueado`) via `create or replace`.
- Decidir a validade do `bloqueado`: anti-robô costuma ser intermitente, então provavelmente vale a validade curta.
- A techspec ganha a situação na lista de modelos.
- Para não haver lista duplicada, o `apply` pode ler a lista do próprio CHECK ou de uma função imutável
  `ob_cx_site_situacoes()`, no molde de `ob_cx_setores()`.

### 🟢 Problemas Minor

**m1. O resumo de uma leitura antiga pode ser gravado sobre a leitura nova** — `041:822-831` (o `apply` do deep só
confere "cache válido, lido e com decisão"). Também `041:453-457`: a regra "ocupada" é por **empresa e etapa**, então
home e deep da mesma empresa voam juntos.

Provado (bloco desfeito, C3):

1. O deep de Z (leitura 1) está em voo.
2. A leitura vence.
3. Outra rodada relê a home: ela é entregue com o deep em voo e grava a leitura 2.
4. O deep velho aplica e fica `feito`.

Resultado: `decisao {"leitura": 2}` com `resumo {"da_leitura": 1}`. Só acontece perto do vencimento (90 dias), então é
raro, mas a consequência é uma decisão de uma leitura pendurada no resumo de outra.

**Correção:** a claim já devolve `site.lido_em` no deep. O `apply` do deep passa a exigir esse carimbo
(`p_resultado.lido_em`, chave nova na lista fechada) igual ao do cache. Se for diferente, o job vai a
`cancelado/leitura_trocada` e o custo é gravado. Outra saída: a regra "ocupada" passa a valer por **empresa**, qualquer
etapa.

**m2. Reler a home zera o `storage_prefix` anterior. O Markdown velho fica órfão no bucket** — `041:868-876`
(`storage_prefix = excluded.storage_prefix`, nulo na home).

O critério da 4.0 é "nenhum objeto no bucket sem o registro em `ob_cx_sites`; expirado removido". Se a purga partir de
`ob_cx_sites.storage_prefix` das linhas vencidas, ela já não acha o prefixo da leitura anterior depois da releitura.

**Correção:** registrar no `04_task.md` que a purga lista por `<company_slug>/` e remove tudo o que for ≠ do prefixo
atual (ou nada, se a leitura atual não é válida). Outra saída: o `apply` da home move o prefixo antigo para
`storage_prefix_anterior` até a purga.

**m3. "Um worker por vez" é verificar-e-agir sem trava, e o lease de 180 s não tem relação garantida com a vida da edge**
— `041:988-990`, `041:354-355`.

Dois problemas:

- **Dois kicks no mesmo minuto.** O kick encadeado no fim de um `poll` só vira edge quando o `pg_net` esvazia a fila.
  O `CLAUDE.md` mediu isso: "~2 minutos depois, 17 chamadas no mesmo segundo". Nesse intervalo não há job em voo, então
  o cron `:35` da 5.0 também chama. Resultado: duas edges, até 4 leituras simultâneas no plano gratuito (2), `429`, e
  `liberacoes` gastas. Na 5ª devolução o job vai a `falhou/provedor_indisponivel` sem ser culpa da empresa.
- **Lease menor que a parede.** O projeto é Pro, com parede de 400 s (techspec, decisão 6). Uma edge que passe de 180 s
  vê o seu lease vencer em vida, e outra edge pode reentregar o mesmo job (tentativa contada, trabalho pago em dobro).

**Correção:**

- Uma linha de "lease do worker" (`ob_cx_site_worker(lease_ate)`), que o kick pega com
  `update … where lease_ate < now()`. Ela substitui o `exists` da linha 988.
- Registrar no `03_task.md` que `p_lease_s` ≥ orçamento da edge + a maior chamada.

**m4. O "pior caso" do plano conta 1 tentativa e a IA estimada** — `041:89-100`, `041:290`. A reserva e o limite
admitem 2 tentativas pagas (mais uma presumida), e a reserva usa a IA **máxima**. O número segue o texto da tarefa
("créditos × 0,001 + IA estimada"), mas o rótulo "pior caso" promete mais do que entrega: o teto real permitido por
empresa é o dobro. Para a rede da dona, sem histórico, o tempo projetado é de 12.430 s (3,5 h), contra ~60 min medidos na
sonda.

**Correção:** chamar de `custo_projetado_usd` ou documentar a base no CX-90, e mostrar a reserva por empresa ao lado. O
tempo deveria usar a proporção da sonda quando não há histórico.

**m5. A suíte `040` só roda com a fila viva vazia, e deixa de rodar a partir da 5.0** — `040.test:133-144` (o caso 01
aborta se houver job `pendente`/`em_voo`). Além disso, as claims da suíte são **globais**: com a fila viva cheia, elas
tomariam lease de jobs reais dentro do bloco, com os contadores afirmados (`entregues = 2`…) errados e travas
`SKIP LOCKED` em linhas vivas. A 5.0 exige suítes verdes "de novo" depois de ligar a fila.

**Correção:**

- Escopar as asserções às linhas da fixture (contar `entregues` por `company_slug like 'zzt40%'`).
- Dar à claim um filtro de teste (`p_rounds uuid[] default null`), ou rodar a `040` num branch a partir da 5.0.
- Trocar o caso 01 por "kick sem trabalho" num estado da fixture.

**m6. Lacunas de teste.** Faltam os cenários C1, C2, C3, M2 e C4; nenhum está na suíte. O caso 03 confere as policies do
bucket por uma expressão regular que só exige **existir** `bucket_id = '…'` na expressão. Uma policy
`bucket_id = 'x' OR true` passaria. Basta exigir a expressão inteira:

```sql
pg_get_expr(...) ~ '^\(bucket_id = ''[^'']+''::text\)$'
```

O `SKIP LOCKED` é provado pelo texto do corpo: dívida declarada, aceitável na 2.0, e a integração da 3.0 deveria rodar
dois `poll` simultâneos.

**m7. `decisao` e `resumo` são jsonb livres até 16/32 KB: a guarda de LGPD só vale no primeiro nível do `p_resultado`**
— `040:56-63`, `041:636-640`.

O `apply` recusa chave desconhecida em `p_resultado`, o que é ótimo. Mas aceita qualquer objeto dentro de `decisao` e
`resumo`. Por exemplo, `{"markdown": "<a página inteira>"}` com até 16 KB, ou um gancho com o nome de uma pessoa da
página de equipe. A techspec diz "nome de página de equipe nunca vira contato".

**Correção (3.0/4.0):** um validador imutável `ob_cx_site_decisao_ok(jsonb)` / `_resumo_ok(jsonb)`, no molde dos
validadores da 1.0, chamado pelo `apply` **e** por CHECK. Ele fecha:

- as chaves (os 11 campos do RF-09; ofertas e ganchos);
- o tamanho de cada trecho de evidência (≤ ~300 caracteres);
- os ganchos, que exigem `url` http(s).

### Dívidas declaradas — conferidas

| Dívida (README) | Conferido |
|---|---|
| O enriquecimento não desconta a reserva do site (5.0) | Confirmado: `ob_cx_enrich_reservado` só soma `ob_cx_enrich_runs`. O lado do site desconta a Apify (caso 25). Inerte hoje (0 jobs). |
| Ninguém escreve `site_retomado` nem cancela jobs | Confirmado: só a suíte insere `site_retomado`. ⚠️ O cancelamento que vier na 3.0/5.0 tem de travar **job → rodada**, na ordem do `apply` (`041:35`), ou abre deadlock com ele. E o M4 mostra o que sobra de um cancelamento com job em voo. |
| `SKIP LOCKED` provado pelo corpo, não por 2 sessões | Confirmado (caso 29). Aceitável na 2.0; ver m6. |
| Pior caso da rede inteira passa do teto padrão (~US$ 39 × 15) | Confirmado pelo plano real: **US$ 39,32** para 452 empresas. Mas ver M3: numa rede nova, o mesmo plano diz US$ 0. |

### Decisão da sessão principal — falha passageira vale 7 dias (registro, não achado)

**O código suporta parametrizar, numa migração de uma linha.** Os três leitores (`ob_cx_site_destino`,
`ob_cx_site_plan` e o `apply` do deep) usam **só** `valido_ate`. Nenhum tem 90 dias fixo: o "90" aparece só em
comentário e na expressão da coluna. No Postgres 17.6, a coluna gerada aceita troca de expressão sem `DROP`. Provei num
bloco desfeito:

```sql
alter table public.ob_cx_sites alter column valido_ate set expression as
  (((lido_em at time zone 'UTC')
    + case when situacao in ('fora_do_ar','robots_inalcancavel') then interval '7 days' else interval '90 days' end)
   at time zone 'UTC');
-- resultado: {"lido": 90, "fora_do_ar": 7, "robots_inalcancavel": 7}
```

- **Escrever os números literais na expressão**, não chamar `ob_cx_site_parametros()`. A função é `IMMUTABLE`, e uma
  coluna `STORED` não se recalcula quando ela mudar. Isso daria uma validade velha em silêncio.
- **Decisão pendente, a levar à dona:** dois casos têm a mesma natureza passageira e hoje também ficam 90 dias.
  - `lido` sem decisão (`motivo = 'decisao_indisponivel'`: o jev falhou duas vezes);
  - o `bloqueado` (anti-robô) do M5.

  Para cobrir o primeiro, a expressão ganha `or (situacao = 'lido' and decisao is null)`.
- A suíte continua verde. O caso 02 confere `+90` em duas linhas `lido`, e o caso 22 confere
  `so_vagas_de_terceiros` válido. Falta uma asserção nova: `fora_do_ar` com `valido_ate = lido_em + 7 dias`. O CX-87
  ("toda situação vale 90 dias") precisa ser reescrito.

## ✅ Destaques Positivos

- **O escritor único é estrutural.** O `service_role` só lê as três tabelas (`revoke … maintain` incluído, a armadilha do
  PG 17) e a sequência do identity está fechada. Só as RPCs `SECURITY DEFINER` escrevem.
- **RF-11 no banco, em duas camadas.** O CHECK `ob_cx_sites_decisao_check` e o `decisao_sem_leitura` do `apply` impedem
  que uma falha vire "não é bom alvo". O defeito da sonda (bom alvo sobre a página de vagas) não cabe na tabela.
- **O contrato edge × banco é fechado nos dois níveis de cima.** Chave desconhecida em `p_resultado` e em cada item de
  `p_custo` é recusada. O caso 12 prova `texto` e `markdown` barrados. Custo do crawl4ai sem crédito é recusado
  ("desconhecido não é zero"), e o cobrado arredonda para cima. A lição do M2 da 3.0 foi aplicada.
- **`p_claim_id` resolve o que a techspec não previa.** Repetir a aplicação (replay) não faz nada. O lease perdido grava
  o custo pago uma vez e não grava o resultado. Os dois são provados (casos 15 e 16).
- **Kick no molde certo.** O segredo é travado, `sem_trabalho` sai sem ler o Vault, e `secret_lookup_failed` ×
  `secret_ausente` são provados. O primeiro é provado numa cópia do corpo vivo com uma view que erra **no filtro** (a
  armadilha que a memória registra). O `net.http_post` some no rollback.
- **Aviso de teto uma vez só** (`site_teto_insuficiente`), com o `has_work` dormindo depois. Isso corrige o M6 da 3.0
  ("empresa sem saldo trava em silêncio").
- **Suíte de bom rigor.** Os CHECKs são isolados pelo nome, contando a ordem `ccnamecmp`. O retrato do `dry_run` é
  escopado à fixture. As chaves dos eventos são afirmadas (só contadores). O placar sai no `raise exception` e o md5 do
  arquivo está em `query_logs`.
- **Documentação honesta.** CX-87–CX-95, os seis desvios da techspec nomeados, as dívidas com dono, o estado da view
  anotado na `009`, e o `INDEX.md`/`CLAUDE.md` atualizados.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (CLAUDE.md: MCP só em `pbvjsixlqnuzcnqahbxu`, `dry_run` padrão `true` por último, sem `DROP`/`TRUNCATE`, segredo no Vault) | ✅ |
| TypeScript/Node.js | N/A (sem edge nesta tarefa) |
| Supabase/Postgres (RLS, grants, `search_path`, índices, `SKIP LOCKED`, Storage) | ⚠️ (M4, m3) |
| Logging/LGPD (eventos e custo só com contadores) | ⚠️ (m7 — dentro de `decisao`/`resumo`) |
| Dinheiro/teto (RF-22) | ⚠️ (M2, M3) |
| Testes | ⚠️ (29/29 verdes; M3 fixado, m5, m6) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério | Situação |
|---|---|
| A suíte prova lease, idempotência, limite de tentativas, reaproveitamento por 90 dias e reserva × saldo | Prova nos caminhos felizes. **Não** cobre a reserva depois do lease vencido (M2) nem o reaproveitamento com deep faltando (M1). |
| `dry_run` não escreve; `has_work` falso sem trabalho; o kick não chama nada sem trabalho | ✅ Mas o inverso falha: existe `has_work` **verdadeiro sem trabalho entregável** (M4). |
| Nenhum cron novo e nenhuma função viva alterada (md5) | ✅ (estrutural + md5 do executor; ver "Reconferido"). |
| Os requisitos do `02_task.md` | `ob_cx_site_plan` "custo pior caso" ⚠️ (M3); o resto ✅. |

## Recomendações

1. **M4 e M1 primeiro.** São duas mudanças por `create or replace` na claim e no `has_work`, mais uma coluna nova
   (`aprofundar`) com o `apply` gravando nela. Os cenários C1/C2 entram na `040`.
2. **M2:** o presumido do claim vencido, liquidado pelo `claim_perdido`. Uma tabela ou duas colunas, mais
   `ob_cx_site_reservado` somando.
3. **M3:** `custo_pior_caso_usd` = total, `cabe_no_teto` sobre o total, e a razão empresas/pessoa do cache. O caso 08
   corrigido e o C4 na suíte.
4. **M5 + decisão dos 7 dias numa migração só, pelo SQL Editor** (por causa do `DROP CONSTRAINT`), com a dona decidindo
   a validade de `bloqueado` e de `decisao_indisponivel`.
5. **m1, m3:** carimbo `lido_em` no deep e o lease do worker. Registrar no `03_task.md`/`04_task.md` o `p_lease_s` e a
   purga por prefixo de empresa (m2).
6. **m5, m7:** escopo da suíte antes da 5.0. O validador de `decisao`/`resumo` na 3.0/4.0.
7. **Para a 5.0** (registrar no `05_task.md`):
   - `completo: true` do plano também vale para rodada **sem nenhum job** (antes da colheita), então a espera da
     triagem não pode usar só esse campo;
   - o cancelamento tem de travar job → rodada.
8. Depois do tratamento, rodar de novo `040`, `006` e `009` pelo envelope e marcar a 2.0 no `tasks.md`.

## Veredito

**MUDANÇAS SOLICITADAS.** Nada está quebrado em produção: a estrutura é inerte, a blindagem confere no banco, os 13
corpos e as duas migrations são o arquivo, e a suíte passou do byte salvo. Mas a 2.0 é a fundação que a 3.0
(`apply`/situações), a 4.0 (deep/Storage) e a 5.0 (plano/`has_work`/fila) vão usar sem reabrir.

Quatro defeitos de comportamento foram reproduzidos nas funções publicadas:

- M1: empresa sem aprofundamento por 90 dias;
- M2: teto que vaza quando a edge morre;
- M3: custo zero na rede nova;
- M4: laço de `has_work` e rodada que nunca termina.

O M5 é um furo de contrato que fica mais caro a cada tarefa. Com a tabela vazia e ninguém chamando, a correção custa
`create or replace` e uma migração curta (a parte de `DROP CONSTRAINT` pelo SQL Editor). Próximo passo: tratar M1–M5 e
registrar a decisão dos 7 dias, com os cenários C1–C4 na suíte. Rodar `040`/`006`/`009` de novo e só então liberar a 3.0.

## Tratamento (21/10/2026, executor — decisões da sessão principal)

Três migrations, uma por natureza:

- **`ob_cx_site_v2a_review_schema`** ([`041b`](../../041b_ob_cx_site_review_schema.sql), 05:15:20 UTC, `21e7f786…`, 8.523 bytes) — o
  esquema, sem DROP;
- **`ob_cx_site_v2b_situacao`** ([`041c`](../../041c_ob_cx_site_review_situacao.sql), 05:15:26, `aac4e45a…`, 799 bytes) — a única com
  `DROP CONSTRAINT`, aplicada sozinha. **O conector aceitou**, então não foi preciso deixar SQL para a dona;
- **`ob_cx_site_v2c_review_funcoes`** ([`041d`](../../041d_ob_cx_site_review_funcoes.sql), 05:18:06, `8d4cf1b3…`, 56.723 bytes) — as
  funções. **O estado atual das funções é `041` + `041d`.**

md5 de `schema_migrations` = arquivo nas três. Os 11 corpos novos ou trocados conferem por md5 de `prosrc` com o arquivo:

| Função | md5 |
|---|---|
| `situacoes` | `5fb2d9b5…` |
| `parametros` | `a61db04e…` |
| `reservado` | `abb9fa32…` |
| `ocupada` | `66ebf6f0…` |
| `deeps_faltando` | `46769865…` |
| `claim` | `312cbd67…` |
| `has_work` | `fdf8a987…` |
| `apply` | `863744df…` |
| `plan` | `7ac4d2b0…` |
| `kick` | `1c6c82a6…` |
| `worker_release` | `b718e27c…` |

Os outros 8 continuam iguais. Entre eles estão as v1 renomeadas: `ob_cx_site_claim_v1_obsoleta` = `8a2a3793…` e
`ob_cx_site_has_work_v1_obsoleta` = `5511c01d…`. Estão fechadas para todos os papéis e devem ser **apagadas pelo SQL Editor**: o conector
recusa remover função. A suíte fixa os 19 corpos.

**Security Advisor:** nenhum lint cita `ob_cx_site*` nem `cx-sites`.

**Nada vivo mudou.** O "antes" foi guardado desta vez (05:07:40 UTC) e o "depois" tirado às 05:54:13. Os valores são idênticos nas duas
fotos:

| O que foi medido | md5 / contagem |
|---|---|
| Os 35 corpos que a etapa 5, a triagem e o `ob_tick` leem | `03d63f673e93b234dff2f96fca596a41` |
| Todas as outras funções (fora do prefixo `ob_cx_site_`) | `e550bafb33f8181eeae33e5738262697` |
| `ob_cx_round_status` | `96f2d250…` |
| `ob_cx_cost_daily` (o tratamento não a tocou) | `3b1cc1d2…` |
| `cron.job` | `37ffa93c…`, 50 jobs |

O prefixo do site passou de 14 para 20 funções: as 6 novas mais a `ob_cx_site_domain`, que é da `013`.

**Inerte depois de tudo:**

- zero linha em `ob_cx_sites`, `_jobs`, `_calls` e `_presumidos`;
- o lease do worker livre;
- nenhum evento `site_*`;
- nenhum objeto no bucket;
- nenhum cron `cx_site`.

| Achado | O que foi feito | Prova (`040`, 36/36) |
|---|---|---|
| **M1** (reaproveitar a home não cria o deep que faltou) | Coluna `ob_cx_sites.aprofundar` + `ob_cx_sites_aprofundar_check` (`not aprofundar or decisao is not null`), gravada pelo `apply` da home. `ob_cx_site_deeps_faltando(p_rounds)` lista as rodadas que precisam do deep: rodada **ativa** com a home `feito`, cache válido com `aprofundar` e sem resumo. Ficam de fora as empresas que já têm um `deep` andando (pendente em rodada ativa, ou em voo com lease válido/de rodada ativa) e as rodadas que já têm um `deep` para a empresa — o deep que esgotou **nesta** rodada não se repete nela, e outra rodada é um novo "sim". **A claim cria** esse `deep` depois do lote (`on conflict do nothing`, contador `aprofundamentos_criados`), e o `has_work` o enxerga. CX-88 e CX-99 | **27** (C1: a rodada A lê X com `aprofundar` e é cancelada; a B reaproveita a home e **ganha o seu `deep` pendente**; `has_work` verdadeiro), 02, 04 (CHECK isolado), 14 (`aprofundar` sem decisão recusado), 16 (gravado no cache) |
| **M2** (lease vencido solta a reserva presumida paga) | Tabela **`ob_cx_site_presumidos`**. Em todo caminho da claim que mexe num job `em_voo` de lease vencido (reentregue, esgotado, reaproveitado, sem home), a reserva daquele `claim_id` vira presumido. `ob_cx_site_reservado` soma os presumidos abertos, então a reserva não volta ao saldo. O `claim_perdido` do `apply` atrasado **do mesmo claim** liquida o presumido (`liquidado_usd` = custo real, zero se não gastou) e o evento traz `presumido_liquidado`. O plano mostra `presumido_site_usd`. A sugestão "o presumido cai sozinho quando a rodada sai de `enriquecendo`" **não** foi seguida: por decisão, ele só sai pelo custo real. O caso em que a edge morreu de vez está em Dívidas. CX-93 e CX-97 | **18** (reentrega: o reservado vai a 0,032 do job + 0,032 presumido + 0,145 do deep; o `claim_perdido` liquida 0,0005 uma vez e o reservado cai para 0,177; repetir é `replay`), **19** (esgotar pelo lease: presumido `esgotado` de 0,032 **continua** no reservado), **20** (deep feito: só o presumido fica) |
| **M3** (o plano diz "custo 0, cabe" na rede nova) | `custo_pior_caso_usd`, `a_ler`, `aprofundar_estimado` e `tempo_estimado_s` passam a ser o **total**: conhecidas + desconhecidas. As desconhecidas são as empresas a colher mais as pessoas sem perfil × a razão `count(distinct company_slug)/count(*)` de `ob_cx_profiles` com empresa, com **piso 0,5** (a rede da dona deu ~0,6). Sem histórico (< 20 perfis com empresa) vale 1 por pessoa. O detalhe fica em `custo_conhecidas_usd`/`custo_desconhecidas_usd`, e **`cabe_no_teto` compara o total**. O antigo caso 08 (que fixava o defeito) saiu. O caso 09 recalcula as fórmulas a partir do cache vivo, então não depende do estado do banco. CX-90 reescrito | **09** (o plano da fixture: total, razão, tempo, estimativa × reserva, só leitura), **31** (C4: 2.600 pessoas sem perfil; `a_ler` e custo das desconhecidas, **não zero**; `cabe_no_teto = false` quando só elas estouram US$ 15 — vale com qualquer cache vivo) |
| **M4** (`has_work` verdadeiro com claim vazia) | `ob_cx_site_ocupada(empresa, etapa, job)` considera a empresa ocupada **só com lease válido** (`lease_ate > now()`). É a mesma função na claim e no `has_work`, que passou a aplicar a regra inteira da claim: entregaria (não ocupada, reserva que cabe ou ainda sem aviso), fecharia ou criaria um deep. A varredura opcional dos `em_voo` mortos de rodada inativa **não** foi feita: está em Dívidas e na `05_task.md` (o cancelamento fecha) | **28** (C2: o job de Y fica em voo vencido numa rodada cancelada; a rodada B pede Y: `ocupada` falso, `has_work` verdadeiro **e a claim entrega**, `mesma_empresa_em_voo = 0`), 24 (duas rodadas vivas: só uma em voo), 35 |
| **M5** (falta `bloqueado`) | `ob_cx_site_situacoes()` (imutável, no molde de `ob_cx_setores()`) com **`bloqueado`**. O CHECK passou a ler a função pela `041c` (`DROP CONSTRAINT` aceito). O `apply` lê a mesma lista, e `bloqueado` gera o evento `site_bloqueado`. Validade de 7 dias (decisão abaixo). Techspec atualizada (§ "Principais interfaces" e "Modelos de dados") | **02** (o CHECK lê a função; a lista inteira), 04 (situação desconhecida isolada), **30** (`bloqueado` gravado, `site_bloqueado`, `valido_ate` = agora + 7 dias) |
| **Decisão: 7 dias para falha passageira** | `ALTER COLUMN valido_ate SET EXPRESSION` com **números literais**: 7 dias para `fora_do_ar`, `robots_inalcancavel`, `bloqueado` e `lido` sem decisão (`decisao_indisponivel`), 90 para o resto. Registrado como contrato: **CX-96** (mudar = migration nova com `SET EXPRESSION`; nunca chamar a função de parâmetros numa coluna `STORED`). CX-87 reescrito ("toda situação 90 dias" saiu) e a dívida marcada ✅ | **08** (`bloqueado_robots` 90, `fora_do_ar` 7, `robots_inalcancavel` 7, `bloqueado` 7, `lido` sem decisão 7, `lido` com decisão 90, `sem_site` 90), 02, 16, 24, 30 |
| **m1** (resumo de leitura antiga sobre a nova) | Chave nova **`lido_em`** em `p_resultado`. O deep concluído a **exige** igual ao do cache: diferente vai a `cancelado/leitura_trocada`, com o custo gravado e o resumo não; mandada na home, ou ilegível, é `resultado_invalido`. CX-92 e CX-99 | **29** (C3: o deep sai com a leitura 1, outra rodada relê a home, e o deep velho vira `cancelado/leitura_trocada` com o custo gravado; o cache fica com a decisão 2 **sem** resumo), **20** (sem `lido_em` recusado; com o carimbo da claim grava), 14 |
| **m2** (o prefixo antigo fica órfão) | Registrado na [`04_task.md`](04_task.md): a purga lista por `<company_slug>/` e remove o que não for o prefixo atual. Também em CX-95 e em Dívidas | doc |
| **m3** (um worker por vez sem trava; lease < parede) | Tabela **`ob_cx_site_worker`**, de uma linha. A claim gravando toma o lease num `UPDATE` atômico (livre, vencido ou do próprio worker) **antes** de entregar e o renova a cada chamada; quem não o tem recebe lote vazio (`worker_ocupado`). O kick só chama com o lease do worker livre (`worker_em_voo`). Nova RPC `ob_cx_site_worker_release`, que solta só o próprio. Os números: **lease 420 s** (worker e jobs) contra a **parede de 400 s** do Pro, com o `poll` orçando **~100 s**. Registrado na [`03_task.md`](03_task.md) (`p_lease_s` ≥ orçamento + maior chamada; `worker_id` por execução; release antes do kick; dois `poll` simultâneos na integração). CX-98 | **13** (outro worker: lote vazio, e o `dry_run` o vê ocupado; o `release` em `dry_run` não solta, e solta só o do próprio; solto, o outro toma), **12** (lease de 420 s no worker e no job), **34** (kick → `worker_em_voo` com o lease válido; solto, chama) |
| **m4** ("pior caso" promete mais do que entrega) | A chave `custo_base` diz o que é **estimativa** (créditos no máximo + IA pela meta do PRD, uma tentativa) e qual é o **limite** (o teto, pela reserva). `por_empresa_usd` passou a ter `home_estimado`/`deep_estimado` × `home_reserva`/`deep_reserva` e `tentativas_pagas_max`. O nome `custo_pior_caso_usd` ficou, porque é o da techspec. Como a 5.0 mostra isso na conversa está registrado na [`05_task.md`](05_task.md). O tempo sem histórico segue pelo pior caso, com o rótulo | 09 (`custo_base`, `por_empresa_usd`) |
| **m5** (suíte só roda com a fila viva vazia) | A claim e o `has_work` ganharam `p_rounds uuid[] default null`, e a suíte passa **sempre** as rodadas da fixture. O kick é exercitado numa cópia do corpo vivo com só o `has_work` escopado (o md5 do corpo vivo sai no placar). O lease do worker vivo é tomado dentro da transação: uma claim viva no intervalo cai no `lock_timeout` de 5 s e o poll seguinte tenta de novo. O caso 01 virou "kick sem trabalho" na fixture. Registrado na `05_task.md` | 01, 34, 35 e todas as claims da suíte |
| **m6** (lacunas de teste; regex fraca) | Entraram C1 (27), C2 (28), C3 (29), M2 (18–20) e C4 (31), além de `bloqueado` (30), validade (08) e worker (13). Caso **03**: toda expressão de policy de `storage.objects` tem de ser **exatamente** `(bucket_id = '<outro>'::text)`, e a própria regex é testada contra `… OR true` (recusa) e a forma certa (aceita). As 16 policies de hoje passam. O `SKIP LOCKED` continua provado pelo corpo (36); os dois `poll` simultâneos ficaram na `03_task.md` | 03, 36 |
| **m7** (`decisao`/`resumo` livres) | Registrado na [`03_task.md`](03_task.md) (`ob_cx_site_decisao_ok`) e na [`04_task.md`](04_task.md) (`ob_cx_site_resumo_ok`): validadores imutáveis chamados pelo `apply` **e** por CHECK novo (`add constraint`), com chaves fechadas, trecho ≤ ~300 caracteres e gancho com `url` http(s). Também em Dívidas | doc |
| **Recomendação 7** (para a 5.0) | Registrado na [`05_task.md`](05_task.md): `completo: true` também vale para rodada sem jobs; o cancelamento trava job → rodada e fecha os `em_voo`; a reserva do site (com presumidos) entra no saldo do enriquecimento; o cron chama o kick com o worker | doc |

**Placares depois do tratamento** (`query_logs`, `%ARQUIVO md5%`/`%PLACAR%`; md5 = `md5sum` do disco em LF):

| Suíte | md5 | Placar | Hora (UTC) |
|---|---|---|---|
| `040` (reescrita) | `22fa735cb1c6bd39e485ea8589a998ec` (87.100 bytes) | **36/36** | 05:50:19 |
| `009` | `aa3b7304…` | **29/29** | 05:53:08 |
| `006` | `a01cdab4…` | **12/12** | 05:53:49 |

A `040` precisou de duas tentativas antes de passar:

- **05:39 — `6e389ef0…`, parou no caso 13.** O erro era da suíte. Ela chamava `ob_cx_site_worker_release` (que grava) e conferia a linha
  do worker **no mesmo `if`**. As subconsultas de um comando leem o retrato do início dele, então a conferência via o lease ainda tomado.
  Cada chamada que grava foi para um comando próprio; o mesmo valeu para três claims que estavam dentro de `if`.
- **05:44 — o envio chegou cortado ao banco** (`unterminated dollar-quoted string`). Nada executou.

A `009` e a `006` rodaram de primeira, com o mesmo md5 do arquivo da 1ª rodada. O banco ficou sem resto de teste.

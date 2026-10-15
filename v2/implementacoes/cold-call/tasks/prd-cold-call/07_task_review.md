# Review: Task 7.0 - O que o Apollo já trouxe, na lista (setor e funcionários da empresa)

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14 (banco lido em 15/10, ~02:10–02:40 UTC)
**Arquivo da task**: 07_task.md
**Status**: APROVADO COM OBSERVAÇÕES

> Review adaptado (CLAUDE.md da feature, "Como testar"): o repositório não é TypeScript e não tem build nem runner. O objeto do review é a migração `021` (arquivo e banco), a consulta do `§1` das receitas, as referências da skill (`csv-cold-call.md`, `mensagens-cold-call.md`, `painel-template.html`), o README e o `plugin.json` do plugin (0.6.1), `plugins/CLAUDE.md`, o gerador e a página de `03_testes/`, o `confere_csv.py` e os documentos do plano tocados (`README.md` da feature, `CLAUDE.md` da feature, `techspec.md`, `INDEX.md` nas partes de cold call, `tasks.md`, D40/D41). Tudo está fora de commit (`git status`: `021_*.sql`, `07_task.md` e `saida/cab-21.html` não rastreados; o resto modificado). As alterações de outras frentes (conexões, copy fixa em `criar-campanha-outbound/SKILL.md`, `sql-receitas.md`, `contrato-motor.md`, `CREDENCIAIS.md`, `v2/README.md`, `ANALISE-comparativa-lemlist.md`, e D39 em `contexto-e-decisoes.md`) **não** foram revisadas.
>
> **O que eu refiz, e como:** o banco `pbvjsixlqnuzcnqahbxu` foi lido **só por leitura**. As provas que precisavam de DDL temporário rodaram dentro de blocos `do $$ … raise exception … $$`, que desfazem tudo; o resultado veio na mensagem do erro. A consulta do `§1` foi rodada **como está no arquivo**: o texto extraído do `receitas-cold-call.md` entrou num envelope que devolve o md5 do texto executado (calculado pelo Postgres, igual ao do disco) e só contagens e impressões digitais. O gerador de `03_testes/` rodou numa cópia na área temporária, e a página de testes rodou no Edge sem tela pelo runner Playwright. Plantei também um defeito numa cópia do modelo. **Nenhuma linha de pessoa foi lida para este review nem copiada para ele.** Não gravei nada no banco, não chamei edge nem o Apollo e não abri as planilhas e os painéis reais.

## Resumo

A tarefa entrega o contrato que o dono fixou (D40), e a parte que não podia mudar não mudou. Refiz a prova principal do zero, contra o **texto aplicado** da `020` (`statements[1]` da versão `20261014204006`). A `020` recriada como view temporária tem `viewdef` `4847ce08…`, o registrado. Comparada com a view no ar **num só comando**, ela dá 290 × 290 linhas, 290 casadas por `pk`, `except all` 0 e 0 nas 35 colunas, e o mesmo md5 dos dois lados nas 31 da régua e nas 35. O corpo aplicado da `021` é **exatamente** o corpo da `020` com as duas inserções, montado no servidor (`b21 = replace(replace(b20, …))` verdadeiro). A diferença entre os dois é só o cabeçalho de comentário. A trava D37 das colunas novas usa a **mesma** expressão `me.mesma_empresa` da `020`, por construção.

O contrato das 23 colunas está igual nos seis lugares que o leem ou escrevem: consulta, painel, gerador, `csv-cold-call.md` (numeração 1–23), `confere_csv.py` e o cabeçalho que o banco devolve. O md5 é `ac0c61d9…` em todos. A consulta do `§1`, rodada como está, devolve:

- 290 linhas, todas com 23 campos;
- as impressões digitais conferidas: `md5_do_arquivo` `68cb19b7…`, o mesmo do registro, e `md5_dos_pks`, ambos recalculados;
- setor em 248 linhas e funcionários nas mesmas 248, nunca um sem o outro;
- as faixas iguais às do registro, 0 com hífen e 0 campos com cara de fórmula sem proteção.

As faixas estão certas nos limites (testei de 0 e negativo a 10.001). O painel passou de novo em **50/50** e **253/253**, e a `saida/` regenerada é idêntica à do repositório. Um defeito plantado (setor por `innerHTML`) foi acusado por 5 testes. Também provei que a asserção **112 pega a falta da trava**: com três mutantes da view, ela dá 21 violações em cada um.

Os achados são de texto e de cobertura, não de dado nem de segurança:

- **Nenhum Major.**
- **Minors:** o registro vivo (`README.md` da feature) ainda tem a tabela de migrações sem a `021` e uma linha "corpo vigente da view = `020`". Vários cabeçalhos de estado não citam a 7.0. O `csv-cold-call.md` diz "quatro consequências" sobre cinco itens. O teste "faixa sem hífen" da página é tautológico, e o mapeamento das faixas no `§1` não tem teste no repositório. A 112 é espelho da expressão da view. A tarefa e o `tasks.md` dão a 7.0 por concluída e citam este review antes de ele existir.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `cold-call/021_ob_cold_call_setor_funcionarios.sql` | ✅ OK | 0 — texto aplicado byte a byte; diff contra a `020` = 2 inserções |
| Banco: `ob_cold_call_queue` (viva) e `schema_migrations` | ✅ OK | 0 — prova refeita (ver Destaques) |
| `cold-call/README.md` (Migração 021, contrato 9, tabela de testes, rollback) | ⚠️ Problemas | m1, m2 |
| `cold-call/005_ob_cold_call_fila.test.sql` (111 e 112) | ⚠️ Problemas | m5 (sugestão) |
| `v2/implementacoes/INDEX.md` (só cold call) | ⚠️ Problemas | m2 |
| `lista-cold-call/references/receitas-cold-call.md` (§1) | ✅ OK | 0 — rodada como está; m4 é falta de teste, não defeito |
| `lista-cold-call/references/csv-cold-call.md` | ⚠️ Problemas | m3 |
| `lista-cold-call/references/mensagens-cold-call.md` | ✅ OK | 0 |
| `lista-cold-call/references/painel-template.html` | ✅ OK | 0 — md5 `de5bd656…` = `saida/modelo.html` |
| `plugins/outbound-campaigns/README.md`, `.claude-plugin/plugin.json`, `plugins/CLAUDE.md` | ✅ OK | 0 — 0.6.1 nos três lugares; marketplace sem mudança (a descrição não fala de colunas) |
| `03_testes/` (`gera_ficticio.py`, `testes.html`, `README.md`, `saida/`) | ⚠️ Problemas | m4 |
| `qa_evidencias/scripts/confere_csv.py` | ✅ OK | 0 |
| `techspec.md` (linha do CSV) | ✅ OK | 0 |
| `cold-call/CLAUDE.md` | ⚠️ Problemas | m2 |
| `07_task.md`, `tasks.md`, `contexto-e-decisoes.md` (D40, D41) | ⚠️ Problemas | m2, m6 |

## Requisitos da tarefa, um a um

### Contrato (D40)

| Item do contrato | Situação | Evidência |
|---|---|---|
| View: as 35 colunas na mesma ordem e duas no fim, `company_industry` (`text`) e `company_headcount` (`integer`) | **Atende** | `pg_attribute`: 37 colunas, a lista exata da 111; `viewdef` `a751f4c5…`; `reloptions` `{security_invoker=true}`; `relacl` `{postgres=arwdDxtm/postgres,service_role=r/postgres}`; comentário md5 `a6efae26…` |
| As duas obedecem à mesma trava de `company_domain` e `company_linkedin_url` (D37) | **Atende** | Mesma expressão (`case when me.mesma_empresa …`) do mesmo `lateral`; mutantes confirmam que a ausência seria vista (ver Destaques) |
| Régua intacta: md5 das 31 colunas igual antes e depois, no mesmo comando | **Atende — provado de novo** | Contra a `020` recriada do texto aplicado (ver Destaques) |
| CSV: 21 colunas na mesma ordem e duas no fim (23) | **Atende** | Cabeçalho md5 `ac0c61d9…` igual em seis lugares |
| Faixas do LinkedIn com "a", nunca hífen; sem número, em branco | **Atende** | Teste de limites da expressão do `§1`: nulo, −5 e 0 → branco; 1/10 → `1 a 10`; 11/50 → `11 a 50`; … 10.000 → `5.001 a 10.000`; 10.001 → `mais de 10.000`. Na lista real: 0 com hífen |
| Painel aceita só o cabeçalho novo e recusa o de 21; campos novos só texto | **Atende** | 253/253; `cab-21` e `cab-19` recusados; `el(…)` usa `textContent`; mutante com `innerHTML` acusado por 5 testes |
| Publicação: modelo, consulta e migração juntos; versão 0.6.1 ou 0.7.0 | Atende, com a amarra registrada | 0.6.1 nos três lugares. A `021` já está no ar e não quebra a 0.6.0 publicada: a consulta da 0.6.0 lê colunas por nome, e as duas RPCs que leem a view são plpgsql e não leem as colunas novas |

### Critérios de sucesso

| Critério | Situação |
|---|---|
| Régua intacta (md5 das 31 e `except all` 0/0) | **Atende** |
| As 35 colunas atuais iguais em nome, ordem, tipo e valor | **Atende** (nome/ordem/tipo por `pg_attribute`; valor por `except all` e md5 das 35) |
| Coluna de empresa só da mesma empresa, com contagem por regra registrada | **Atende**: 280 com cadastro; 258 da mesma empresa (237 pelo nome, 21 só pelo domínio); 22 barradas; setor 248 e funcionários 248, contra 269 sem a trava. Bate com o registro |
| Planilha com o cabeçalho novo, conferida contra o banco; painel com as mesmas pessoas, cabeçalho antigo recusado, nada virando link ou fórmula | Atende no que dá para refazer sem abrir os arquivos reais: `§1` refeito (md5 do arquivo = `68cb19b7…`, o do registro), 0 campos de fórmula sem proteção, 0 setores com apóstrofo; painel pelos testes fictícios |
| Nenhuma linha de pessoa real no repositório | Atende: `git status` não mostra CSV/HTML de lista fora dos ignorados; o `07_task.md` e o README só têm contagens e hashes |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

Nenhum problema major encontrado.

### 🟢 Problemas Minor

#### m1 — O registro vivo ainda diz que o corpo vigente da view é o da `020`, e a `021` não está na tabela de migrações

**Onde:** `cold-call/README.md:174-186` (tabela "Migrações e espelhos" da seção da tarefa 4.0) e `:188`.

- A tabela termina na `020`. A `021` não tem linha, então falta o md5 "sem espaços" que é a convenção da tabela. Medido: `bb9c4e3ca050cdd68f36e023c471057b`, igual no arquivo e em `statements[1]`.
- `:188` diz "**Corpo vigente (desde a `020`):** `ob_cold_call_queue` = `020`". O mesmo arquivo, na `:31`, já diz `021`. É exatamente o "vigente = `020`" que não devia sobrar, e está no arquivo que o `CLAUDE.md` chama de "o registro vivo".

**Correção sugerida:**

```markdown
| `021_ob_cold_call_setor_funcionarios.sql` | `ob_cold_call_021_setor_funcionarios` | 20261015014134 | `bb9c4e3ca050cdd68f36e023c471057b` |

**Corpo vigente (desde a `021`):** `ob_cold_call_queue` = `021` (ver [Migração 021](#migração-021-14102026)); …
```

#### m2 — Cabeçalhos de estado que não chegaram à 7.0

Nenhum destes muda comportamento. Mas todos são os textos que uma sessão nova lê primeiro:

- `cold-call/CLAUDE.md:8`: "pelas tarefas 1.0, 4.0 e 6.0". Faltam o bugfix (`020`) e a 7.0 (`021`).
- `cold-call/CLAUDE.md:63`: "decisões D1–D36", "`01_task.md`…`06_task.md`". Hoje são D41 e `07_task.md`.
- `cold-call/CLAUDE.md:68-75` ("Estado do pipeline"): não cita a 7.0 nem a 0.6.1 pendente de publicação.
- `cold-call/CLAUDE.md:138`: "`plugin.json` na **0.6.0**". A árvore está na 0.6.1, sem commit. Vale uma frase: "0.6.1 na árvore de trabalho, a publicar junto com a `021`".
- `cold-call/README.md:3`: "pelas **tarefas 1.0 e 4.0**". Já estava no m6 do review da 6.0 e continua.
- `contexto-e-decisoes.md:3`: "decisões D12 a D36 … tarefas 1.0 a 6.0". Também não há item de handoff da 7.0: o último é o 19.
- `INDEX.md:191`: "tarefas 1.0 a 5.0", na mesma frase que já lista a `_021` da tarefa 7.0. Já estava no m6 da 6.0.

As menções a "21 colunas" que sobraram são todas históricas e podem ficar: D35, `CLAUDE.md:69` (a frase sobre a 6.0), o histórico do `03_testes/README.md` e `qa_evidencias/rodadas/r3.md`. O "21" do rollback do README (`:440`, "a consulta de 21 colunas … da 0.6.0") está certo.

#### m3 — `csv-cold-call.md` anuncia "quatro consequências" e lista cinco

`csv-cold-call.md:103`: "Quatro consequências:". O bloco agora tem cinco itens:

1. mudou coluna;
2. apóstrofo;
3. Top 50;
4. site e LinkedIn;
5. o novo "Setor e funcionários da empresa são sempre texto".

Trocar por "Cinco consequências" ou tirar o número.

#### m4 — A faixa de funcionários não tem teste no repositório; o teste "nunca têm hífen" da página é tautológico

- `testes.html` ("as faixas de funcionários da planilha nunca têm hífen") filtra `P`, que é o `esperado.json` produzido pelo **próprio gerador** a partir da lista `FAIXAS_FUNCIONARIOS` escrita à mão. O teste não passa pelo modelo nem pela consulta, então nunca falha. E nem poderia: o gerador planta `'<b>51 a 200</b>'` e `'javascript:alert(1)'` de propósito nessa coluna.
- O que transforma número em faixa é o `case` do `§1` (`receitas-cold-call.md:75-84`), e nada no repositório o exercita. A suíte `005` (112) confere o número cru, `company_headcount`, e o `confere_csv.py` só confere que a faixa está na lista. Um `<= 100` no lugar de `<= 50` passaria pelos dois.
- O mapeamento está **certo**: testei 19 valores, de nulo, −5 e 0 até 10.001 e `2^31−1`, todos nos limites, contra o texto do arquivo.

**Sugestão** (barata): no `confere_csv.py`, ou num bloco de leitura da suíte, cruzar a faixa da planilha com `company_headcount` da view por `pk`. Ou guardar o `case` como uma asserção do bloco 2 sobre valores fixos:

```sql
union all select 113, 'faixa de funcionarios do §1: limites (1/10/11/50/.../10001), nulo/zero/negativo em branco',
  (select count(*) from (values (null::int,null::text),(0,null),(-1,null),(1,'1 a 10'),(10,'1 a 10'),(11,'11 a 50'),
          (50,'11 a 50'),(51,'51 a 200'),(10000,'5.001 a 10.000'),(10001,'mais de 10.000')) v(h, esperado)
    where <o case do §1 sobre v.h> is distinct from v.esperado)
```

A desvantagem é ter o `case` em dois lugares. Por isso o cruzamento por `pk` no `confere_csv.py` é melhor: ele já lê a planilha real.

Na mesma linha, o teste "o de 21 colunas está entre os recusados" (`testes.html:406`) só confere que o **gerador** pôs `cab-21` na lista. A recusa de fato é coberta pelo laço genérico dos recusados, então aqui não falta nada, só o nome do teste promete mais do que ele faz.

#### m5 — A 112 é espelho da expressão da view (sugestão)

A 112 (`005:233-242`) recalcula `mesma` com o **mesmo texto** do `lateral me` da view. Ela pega o que importa nesta tarefa: falta de trava ou trava diferente (provado, ver Destaques). Mas não pega um erro que esteja **nas duas** cópias, e vai falhar se a D37 for revista só na view. Isso é aceitável e coerente com a 111, que também congela o contrato. Vale uma linha no comentário da asserção: "espelho da trava da `020`: mudou lá, mude aqui". Assim quem revisar a D37 sabe que a falha da 112 é esperada.

#### m6 — A tarefa se dá por revisada antes do review

`07_task.md:3` ("review do `task-reviewer` em [`07_task_review.md`]") e `tasks.md:11` (`[x]`) foram escritos antes deste arquivo existir. Na 6.0, o `tasks.md` ficou em `[ ]` até o review ("coerente com 'em revisão'"). Agora que o review existe e não pede mudança bloqueante, o texto fica verdadeiro. Fica o registro para as próximas: marcar `[x]` e citar o review **depois** dele.

## ✅ Destaques Positivos

- **A prova da régua se sustenta, e eu a refiz do texto aplicado da `020`.** Tudo saiu de dois blocos desfeitos por exceção:
  - `statements[1]` da `20261014204006` tem md5 `d831e61a…` (17.097 bytes), igual ao arquivo `020`. O md5 sem espaços, `86207ec6…`, é o da tabela.
  - O corpo dele (do `create or replace view` ao fim), recriado como view temporária, dá `viewdef` **`4847ce08…`**, o registrado.
  - O corpo aplicado da `021` (md5 `663ed8e4…`) é **igual** ao corpo da `020` com as duas inserções aplicadas no servidor. Cada âncora aparece uma vez. Os 1.669 bytes antes do `create` são só o cabeçalho de comentário. Recriado como temporária, ele dá `viewdef` `a751f4c5…`, o da view no ar.
  - Num só comando (o mesmo `now()`): 290 × 290, `pk` único, 290 casadas, `except all` **0 e 0** nas 35 colunas. O md5 das 31 da régua é `e8b8fb7e…` e o das 35 é `c2a8343e…`, **iguais dos dois lados**. Os valores diferem dos do registro (`241c3d2d…`, `5afe0f40…`) porque serializei as linhas de outro jeito, e a fila mudou de minuto. O que prova é a igualdade no mesmo comando.
  - `md5(statements[1])` da `021` é `15729816…` (17.421 bytes), igual ao arquivo.
- **A trava D37 é a mesma, e a 112 a fiscaliza de verdade.** Rodei a 112 sobre a view viva e sobre três mutantes, montados no servidor a partir do texto aplicado da `021`:

  | Variante da view | Violações da 112 |
  |---|---|
  | viva | **0** |
  | setor e funcionários **sem** trava | **21** |
  | trava **só pelo nome** (sem o domínio) | **21** |
  | trava só no setor, funcionários sem trava | **21** |

  O "pelo menos 21" do README se confirma.
- **A contagem por regra confere.**
  - 280 pessoas com cadastro de empresa, 258 `mesma_empresa` (237 pelo nome, 21 só pelo domínio) e 22 barradas.
  - Das 22 barradas, 14 dão `false` e 8 dão `null`: o nome difere e o `in (…)` do domínio tem um elemento nulo. A view trata `null` como "não é a mesma", e a 112 também. É o lado seguro.
  - Setor e funcionários: 248 e 248, sempre os mesmos. Sem a trava seriam 269 e 269.
  - Funcionários entre 1 e 98.000, nenhum zero ou negativo; 10 pessoas exatamente num limite de faixa.
  - Setor: 54 valores distintos, até 36 caracteres, todos ASCII; 0 começando por caractere de fórmula, 0 com `<`/`>`, 0 com quebra de linha, 0 com aspas ou ponto e vírgula, 2 com vírgula e 1 com maiúscula.
- **A consulta do `§1` roda como está e fecha.** O texto extraído do arquivo (10.704 caracteres) chegou ao banco com md5 `80c633f3…`, igual ao do disco. O retorno:
  - 17 de resumo, 1 cabeçalho, 290 linhas, 1 `pks` e 5 de painel;
  - 290 linhas com 22 separadores fora de aspas;
  - `md5_do_arquivo` e `md5_dos_pks` informados = recalculados. O do arquivo é `68cb19b7…`, o mesmo das duas rodadas reais do registro, então os dados não mudaram desde então;
  - faixas de funcionários `1 a 10` 7 · `11 a 50` 33 · `51 a 200` 65 · `201 a 500` 36 · `501 a 1.000` 17 · `1.001 a 5.000` 76 · `5.001 a 10.000` 4 · `mais de 10.000` 10 · em branco 42, idênticas ao registro;
  - 0 faixas com hífen, 0 setores com apóstrofo, 0 campos de fórmula sem proteção;
  - 3 telefones com apóstrofo: os ramais do item 2 de "Para o dono decidir", já conhecidos.

  A regra do telefone (`u.i = 12`) continua apontando para `c.phone`: as colunas novas são a 22 e a 23.
- **O contrato de 23 colunas é um só.** O md5 `ac0c61d9…` do cabeçalho é igual:
  - no `COLUNAS` do painel;
  - no `COLUNAS` do gerador;
  - na tabela do `csv-cold-call.md` (numeração 1–23 contínua);
  - no `CAB` do `confere_csv.py`;
  - no `cab` das receitas;
  - no cabeçalho que o banco devolveu.
- **Painel reproduzido e com defeito plantado.** 50/50 na montagem e 253/253 no navegador, na cópia regenerada. A `saida/` regenerada é idêntica, arquivo a arquivo, à do repositório (14 arquivos), então os testes rodaram sobre o modelo atual (`de5bd656…`). Plantei o setor por `innerHTML` numa cópia do modelo: **5 falhas**, o mesmo número que o `03_testes/README.md` dá para "setor tratado como HTML". Os casos hostis do gerador são bons: `=HYPERLINK(...)`, `<script>`, `<img onerror>`, URL, `;` e aspas, nome sem espaço e `javascript:` nos funcionários.
- **Migração mínima e reversível.** O diff `020` → `021` tem só as duas inserções. O rollback está certo e foi conferido por partes:
  - a ordem: skill antes, e `drop` + `create`, porque `create or replace` não remove coluna;
  - a "linha 23 ao fim" da `020` é o `create or replace view`;
  - o `comment` do rollback tem md5 `a6efae26…`, o do comentário vivo;
  - o `public` tem `pg_default_acl` para tabelas, o que justifica o `revoke`;
  - nenhuma view depende desta, e nenhuma função em SQL a cita (as duas que citam são plpgsql e não leem as colunas novas).
- **Afirmações do "Registro da execução" que conferi e se sustentam:**
  - md5 do arquivo e de `statements[1]`;
  - 35 → 37 colunas;
  - régua e 35 colunas iguais;
  - contagem por regra (258/237/21/22/248/269);
  - faixas;
  - os 26/26 da suíte. O log do Postgres de 15/10 01:44:11 UTC tem `BLOCO2 {"md5": "a2780c86…", "passaram": 26, "assercoes": 26, "falhas": []}`, e `a2780c86…` é o md5 das linhas 131–243 do arquivo, com a quebra final;
  - 50/50 e 253/253;
  - os 5 testes do defeito de `innerHTML`;
  - `ob_cold_call_deliveries` com 0 linhas;
  - `md5_do_arquivo` `68cb19b7…`;
  - `ob_cold_call_enrich_candidates` sem leitura das colunas novas.
- **Bom juízo de escopo.** A tarefa explica por que **não** mexe em quem já tinha cadastro (`temPeople`): o risco de religar o lead a outro cadastro para ganhar 1 LinkedIn e 1 país. Ela deixa ao dono as escolhas que são dele (tradução do setor, ramal) e registra a amarra de publicação nos três lugares certos (`07_task`, `INDEX.md`, README).

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Convenções do `outbound_machine/CLAUDE.md` (MCP no projeto certo, espelho = aplicado, sem commit, sem tocar o motor) | ✅ — só a view mudou; nenhum objeto do motor |
| Não negociáveis da feature (régua intacta, skill não recalcula, consulta não se escreve de memória, nada publicado) | ✅ — a faixa é montada na consulta das receitas, não pelo modelo |
| SQL (trava, nulos, faixas, proteção de fórmula e aspas) | ✅ |
| Segurança do painel (texto, nada de fora, recusa do cabeçalho antigo) | ✅ |
| Privacidade (nenhuma linha de pessoa no repositório) | ✅ |
| Coerência entre os textos da skill | ⚠️ m3 |
| Coerência dos documentos do plano | ⚠️ m1, m2, m6 |
| Testes | ⚠️ — prova da régua refeita, 112 com mutantes, `§1` por hash, 50/50 e 253/253 reproduzidos; m4 e m5 são lacunas de cobertura |
| TypeScript, REST/HTTP, Logging, React | Não se aplica |

## Recomendações

1. **m1:** pôr a linha da `021` na tabela de migrações do README (md5 sem espaços `bb9c4e3c…`) e trocar a `:188` para "corpo vigente (desde a `021`) … = `021`". É o item que mais importa, porque está no registro vivo.
2. **m2 e m3:** um passe de texto antes do commit. Nos cabeçalhos de estado: `CLAUDE.md:8/63/68/138`, `README.md:3`, `contexto-e-decisoes.md:3` mais um item de handoff da 7.0, e `INDEX.md:191`. No `csv-cold-call.md:103`, "cinco consequências".
3. **m4:** dar ao `confere_csv.py` o cruzamento faixa × `company_headcount` por `pk` (ou uma asserção de limites) e renomear/retirar o teste tautológico do hífen na página.
4. **m5:** uma linha no comentário da 112 dizendo que ela espelha a trava da `020`.
5. **m6:** daqui em diante, marcar `[x]` e citar o review depois que ele existe.
6. Os três itens de "Para o dono decidir" (setor em inglês, telefone com ramal, publicação conjunta) continuam com o dono. A publicação é o mais urgente: a `021` já está no ar, e a 0.6.0 publicada continua funcionando (conferido). Mas a 0.6.1 só faz sentido se modelo, consulta e migração saírem juntos.

## Veredito

**APROVADO COM OBSERVAÇÕES.** O que precisava ser provado está provado, por leitura e contra o texto aplicado:

- a régua e as 35 colunas são as mesmas da `020`;
- a `021` é a `020` com duas inserções;
- setor e funcionários só aparecem quando o cadastro é a mesma empresa, e a suíte pega a falta dessa trava;
- a planilha de 23 colunas bate com o banco, com faixas certas e sem hífen;
- o painel mostra os campos novos só como texto e recusa o cabeçalho de 21.

Não há achado bloqueante. Os minors são texto (m1, m2, m3, m6) e cobertura (m4, m5), e podem ser fechados no mesmo passe antes do commit. O m1 vem primeiro.

## O que não foi verificado

- **As duas rodadas reais da skill** (planilha e painel, "não" no registro). Não refiz nenhuma: uma rodada gera a lista com dado pessoal. Conferi que o `md5_do_arquivo` que a consulta devolve hoje é o mesmo `68cb19b7…` do registro. O `md5_do_painel` (`c3455d55…`) leva a hora da leitura e não se reproduz.
- **O painel real** (290 pessoas, 248 linhas de setor, sem rolagem lateral a 375 px, sem erro no console). Não abri o arquivo, por instrução. A largura de celular e o contraste da linha nova foram reproduzidos só nos testes fictícios.
- **O DDL exato na view real, desfeito por `raise exception`, antes de aplicar** (registro, tabela "Prova"). Não refiz. Conferi o estado final: 37 colunas, `reloptions`, `relacl`, comentário e `viewdef`.
- **Os outros seis defeitos plantados** do `03_testes/README.md`. Replantei só o de `innerHTML`, com o mesmo número de falhas.
- **Os blocos 1, 3 e 4 da suíte**: não rodados, como na execução. A régua foi provada pelo md5 das 31 colunas, e o bloco 3 não lê as colunas novas.
- **Tempo da leitura**: não medi. As duas colunas novas saem do mesmo `lateral` já existente, sem junção nova.

## Tratamento do review (14/10/2026, sessão que executou a tarefa)

| Achado | O que foi feito |
|---|---|
| m1 | `cold-call/README.md`: a `021` entrou na tabela de migrações (md5 sem espaços `bb9c4e3ca050cdd68f36e023c471057b`, calculado do arquivo do mesmo jeito que o da `020`, que bate com o registrado) e o "Corpo vigente" passou a `021` |
| m2 | Cabeçalhos de estado atualizados: `cold-call/CLAUDE.md` (tarefas, D1–D41, `01…07_task`, estado do pipeline, 0.6.1 na árvore de trabalho), `README.md:3`, `contexto-e-decisoes.md:3`, `INDEX.md` ("tarefas 1.0 a 7.0") |
| m3 | `csv-cold-call.md`: "Cinco consequências" |
| m4 | O gerador de `03_testes/` passou a conferir a faixa de funcionários **na consulta do §1** (limites, rótulos, branco sem número, sem hífen); três mutações da consulta acusadas. A conferência tautológica saiu da página de testes. Placar: montagem 51/51, navegador 252/252 |
| m5 | Nota nas observações do topo da suíte `005` (fora dos blocos, para não mudar o texto que rodou): a 112 repete a expressão da trava e não pega um erro presente nas duas cópias. O bloco 2 continua byte a byte o rodado (`a2780c86…`), agora nas linhas 133–245 (referências atualizadas no README e na `07_task.md`) |
| m6 | Resolvido com este artefato: `07_task.md` e `tasks.md` citam este review, que agora existe |


# Review: Task 6.0 - Lista mais completa e régua à vista

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14
**Arquivo da task**: 06_task.md
**Status**: APROVADO COM RESSALVAS

> Review adaptado (CLAUDE.md da feature, "Como testar"): o repositório não é TypeScript e não tem build nem runner. O objeto do review é a migração `019` (arquivo e banco), a skill `lista-cold-call` (`SKILL.md`, as três referências de texto, o comando, o README do plugin), o modelo do painel com os testes de `03_testes/` e os documentos do plano. Tudo está fora de commit (`git status`: `cold-call/`, `lista-cold-call/` e `commands/cold-call.md` não rastreados; README do plugin e `INDEX.md` modificados). As alterações de outras frentes (copy fixa em `criar-campanha-outbound/SKILL.md`, `sql-receitas.md`, `contrato-motor.md`, conexões) **não** foram revisadas.
>
> **O que eu refiz, e como:** o banco `pbvjsixlqnuzcnqahbxu` foi lido **só por leitura**. A prova da régua foi refeita num bloco `do $$ … raise exception … $$`, que desfaz tudo: a view da `018` recriada como temporária a partir de `statements[1]` da versão `20261014152110` (caracteres 914 a 12.874) e comparada com a view no ar **num só comando**. A consulta do `§1` das receitas foi rodada **como está no arquivo**, embrulhada numa consulta que devolve só contagens e impressões digitais. O gerador de `03_testes/` rodou numa cópia na área temporária (o repositório não foi tocado), e a página de testes rodou no navegador do app pela configuração `testes-painel-cold-call`, parada no fim. **Nenhuma linha de pessoa foi lida para este review nem copiada para ele.** Não gravei nada no banco, não chamei edge nem o Apollo, e não abri os dois arquivos da lista real na raiz do repositório.

## Resumo

A tarefa entrega o que o dono pediu, e a parte que não podia mudar não mudou. **A régua está intacta**, e eu consegui provar isso de novo por leitura: a view no ar e a `018` recriada do texto aplicado têm as mesmas 290 pessoas, as 31 colunas que não podiam mudar têm o mesmo md5 dos dois lados (`4864a873…`), e o `except all` dá 0 nos dois sentidos. Cargo e LinkedIn da pessoa só mudaram onde a `018` dava vazio: 0 trocas, 9 cargos e 80 LinkedIns preenchidos. O arquivo `019` é o texto aplicado byte a byte (`9459aabb…`), e o diff contra a `018` tem só os quatro trechos esperados.

O contrato das 21 colunas está igual nos cinco lugares que o leem ou escrevem: consulta, painel, gerador de testes, `csv-cold-call.md` e cabeçalho (md5 `64164280…` em todos). A consulta do `§1` devolve 290 linhas com 21 campos cada, e as três impressões digitais recalculadas batem com as que ela informa. Os 290 sites são domínio puro, os 142 LinkedIns de empresa estão em `linkedin.com` e nenhum campo novo começa com caractere de fórmula. O painel passou de novo em **49/49** e **231/231**, e as funções de link resistiram a 35 casos hostis que testei por fora. O bloco `COMO-PONTUA` está certo contra a régua e contra o contrato nulo × zero, e não sobrou nenhum resto da instrução "antes da leitura".

As ressalvas são de coerência de dado e de texto, não de segurança nem de régua:

1. **Major (M1):** a regra "campanha primeiro" vale campo a campo, não empresa a empresa. Quando o cadastro do Apollo aponta a pessoa para **outra** empresa, a linha mostra a empresa e o e-mail da campanha com o site ou o LinkedIn de outra empresa, sem aviso. Hoje são **4 linhas de 290**.
2. **Minors:** a lista de exceções do `COMO-PONTUA` diverge entre `SKILL.md`, `mensagens` e `06_task`; `csv-cold-call.md` diz `https://…` onde a fila traz 142 de 142 em `http://`; o contrato 9 diz "nunca troca" para uma expressão que normaliza; e há documentos que ainda descrevem o estado de antes da 6.0.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `cold-call/019_ob_cold_call_lista_completa_campos.sql` | ⚠️ Problemas | M1, m3 |
| Banco: `ob_cold_call_queue` (viva) e `schema_migrations` | ✅ OK | 0 — prova refeita (ver Destaques) |
| `cold-call/README.md` (seção "Migração 019", contrato 9, tabela de migrações, rollback) | ⚠️ Problemas | M1 (contrato 9), m3, m6, m8 |
| `v2/implementacoes/INDEX.md` (só as partes de cold call) | ⚠️ Problemas | m6 |
| `lista-cold-call/SKILL.md` | ⚠️ Problemas | m1 |
| `lista-cold-call/references/mensagens-cold-call.md` | ✅ OK | 0 — `COMO-PONTUA` conferido contra a régua e a view |
| `lista-cold-call/references/receitas-cold-call.md` (§1) | ✅ OK | 0 — rodada como está: 21 campos, 3 impressões digitais batem |
| `lista-cold-call/references/csv-cold-call.md` | ⚠️ Problemas | M1 (texto da origem), m2 |
| `lista-cold-call/references/painel-template.html` | ✅ OK | 0 — m5 e m7 são sugestões |
| `commands/cold-call.md` | ✅ OK | 0 |
| `plugins/outbound-campaigns/README.md` (partes de cold call) | ⚠️ Problemas | m5 |
| `03_testes/` (`gera_ficticio.py`, `testes.html`, `README.md`, `saida/`) | ✅ OK | 0 — 49/49 e 231/231 reproduzidos; `saida/` idêntica à regenerada |
| `06_task.md` | ⚠️ Problemas | m1, m6 |
| `tasks.md` | ✅ OK | 0 — 6.0 em `[ ]`, coerente com "em revisão" |
| `contexto-e-decisoes.md` (D34–D36) | ⚠️ Problemas | m6 |
| `techspec.md` | ⚠️ Problemas | m6 |
| `cold-call/CLAUDE.md` | ⚠️ Problemas | m6 |
| `.gitignore` (`cold-call-*.html`) | ✅ OK | 0 |
| `cold-call-geral-2026-10-14.csv` / `.html` (raiz, dado pessoal) | ✅ OK | 0 — ignorados pelo git; não abertos |

## Requisitos da tarefa, um a um

### Contrato fixado antes de dividir o trabalho

| Item do contrato | Situação | Evidência |
|---|---|---|
| View: colunas atuais na mesma ordem; `title` = lead → `people.role` | Atende | 33 primeiras colunas iguais (nome, ordem e tipo, `ncol` 33 → 35). `title`: 0 trocados, 281 iguais, 9 preenchidos |
| `linkedin_url` = lead → `variables` → `people.linkedin_page` | Atende, com m3 | 0 trocados, 89 iguais, 80 preenchidos, 121 seguem vazios. A expressão normaliza o valor do lead (m3), com 0 casos hoje |
| `company_domain` só o domínio, na ordem lead → `targets.domain` → `targets.url` → e-mail não gratuito | Atende, com M1 | 290 de 290 em `nome.tld`: 244 do lead, 23 de `targets.domain`, 0 de `targets.url`, 23 do e-mail. Lista de gratuitos com o mesmo conteúdo das duas funções (16 domínios, mesma ordem) |
| `company_linkedin_url` lead → `targets.linkedin_page` | Atende, com M1 | 142: 31 do lead, 111 do cadastro, 142 em `http://www.linkedin.com/` |
| "Dado da campanha primeiro, o do cadastro só preenche vazio" | Atende ao pé da letra; **não por empresa** (M1) | Nenhum valor não vazio do lead foi trocado. Mas o cadastro pode ser de outra empresa |
| A régua não muda | **Atende — provado de novo** | Ver Destaques |
| CSV: 19 colunas na mesma ordem e duas no fim (21) | Atende | Cabeçalho md5 `64164280…` igual na consulta, no painel, no gerador e no `csv-cold-call.md` (a numeração 1–21 da tabela confere) |
| Painel aceita 21 e mostra site e LinkedIn da empresa como links seguros | Atende | 231/231; 35 casos hostis extras (ver Destaques) |
| Skill: `COMO-PONTUA` como primeira coisa de cada geração (exceto mercado inválido); o resumo não repete | Atende, com m1 | `SKILL.md` passo 3; `mensagens` §`COMO-PONTUA` e §`RESUMO`. As exceções divergem entre os textos (m1) |

### Critérios de sucesso

| Critério | Situação |
|---|---|
| Colunas de pontuação idênticas antes e depois | **Atende** (md5 das 31 colunas e também das colunas só de pontuação, `1df10b96…`, iguais dos dois lados) |
| Cargo e LinkedIn da pessoa só mudam onde estavam vazios | Atende hoje (0 trocas). Pelo código, um LinkedIn de lead sem esquema ou com espaço mudaria (m3) |
| Planilha com 21 colunas conferida contra o banco; painel com as mesmas pessoas e os links novos, sem executar nada | Atende: §1 refeito por contagem e hash; a planilha entregue tem o md5 de conteúdo `cbec682e`, igual ao registro, e foi conferida sem abrir o arquivo |
| A primeira resposta traz a régua com as três janelas | Atende no texto da skill. As três rodadas reais não deixaram artefato que eu pudesse auditar (ver "O que não foi verificado") |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

#### M1 — Site e LinkedIn da empresa podem ser de outra empresa, na mesma linha da empresa da campanha, sem aviso

**Onde:** `019_ob_cold_call_lista_completa_campos.sql:295-309` (o `cad`); `cold-call/README.md:43` (contrato 9) e `:280-283`; `csv-cold-call.md:53-56`; D35.

**O mecanismo:** a precedência é decidida **campo a campo**. O site usa o domínio do lead e, se ele estiver vazio, o de `targets`, que entra por `people.company_id`, isto é, a empresa em que o Apollo diz que a pessoa está **hoje**. O domínio do e-mail da campanha só entra **depois** do cadastro. O LinkedIn da empresa vem do cadastro sempre que o lead não tem um, sem conferir se o cadastro é a mesma empresa do site mostrado ou da coluna `empresa`. Nada na linha avisa quando as fontes discordam.

**Evidência (contagens, por leitura, 290 pessoas):**

| | Valor |
|---|---|
| Pessoas com empresa no cadastro (`targets`) | 118 |
| … com cadastro que **parece outra empresa** (nome normalizado diferente do lead **e** domínio do cadastro diferente do e-mail corporativo e do domínio do lead) | **4** |
| … dessas, recebem o **site** dessa outra empresa | 2 |
| … dessas, recebem o **LinkedIn** dessa outra empresa | 3 |
| Sites vindos do cadastro com domínio diferente do e-mail corporativo da pessoa | 3 de 23 |
| LinkedIns de empresa vindos do cadastro com domínio do cadastro diferente do e-mail corporativo | 12 de 111 |
| Linhas em que o LinkedIn da empresa vem do cadastro e o site mostrado (de outra fonte) é de outro domínio | 4 |

**Cenário:** a planilha mostra, na mesma linha, a empresa X e o e-mail `@x.com` (da campanha) com o site ou o LinkedIn de Y (a empresa atual da pessoa no Apollo, ou um homônimo). Antes de ligar, quem liga abre "o site da empresa" para se preparar e começa a conversa falando da empresa errada. A frase "dado da campanha primeiro" do contrato 9 e da D35 é verdadeira campo a campo. Por empresa, não é: o domínio do e-mail é dado da campanha e perde para o cadastro.

**Correção sugerida** (é migração nova, `020`, e revê a D35, então a decisão é do dono): usar o cadastro da empresa **só quando ele concorda com o lead**. Assim, quem trocou de empresa fica com o site do e-mail e sem LinkedIn de empresa, em vez de ficar com o de outra empresa:

```sql
-- dentro do cad: o cadastro da empresa só vale se for a mesma empresa do lead
cross join lateral (
  select t.id is not null
     and (norm_name(t.name) = norm_name(l.company)
          or coalesce(ob_norm_domain(t.domain), ob_norm_domain(t.url))
             in (ob_norm_domain(l.variables->>'domain'),
                 nullif(split_part(ob_norm_email(l.email), '@', 2), ''))) as mesma_empresa
) me
-- ... ob_norm_domain(case when me.mesma_empresa then t.domain end),
--     ob_norm_domain(case when me.mesma_empresa then t.url end), ...
-- ... nullif(btrim(case when me.mesma_empresa then t.linkedin_page end), '') ...
```

A alternativa mínima, sem migração, é dizer o fato no `csv-cold-call.md` e no `ENTREGA-CSV` ("site e LinkedIn da empresa podem ser da empresa atual da pessoa, quando ela trocou de emprego") e levá-lo ao dono com os números acima. A prova da `019` (md5 das 31 colunas, num só comando) serve para a `020` sem mudança.

### 🟢 Problemas Minor

#### m1 — As exceções do `COMO-PONTUA` estão escritas de três jeitos

- `SKILL.md:64-66`: o `ARGUMENTO-INVALIDO` "é a **única** mensagem que vem antes do `COMO-PONTUA`". Lido junto com o passo 3 ("em **toda** geração"), isso sugere que o `FILA-INDISPONIVEL` vem **depois** do bloco. A tabela de casos de borda (`SKILL.md:181`) não diz nada.
- `mensagens-cold-call.md:57-58`: o `ARGUMENTO-INVALIDO` e o `FILA-INDISPONIVEL` "saem **sem** ele".
- `06_task.md:30`: "exceto mercado inválido".

O texto certo é o de `mensagens`: mostrar a régua acima de "não consegui ler a fila" só alonga uma mensagem de erro. Sugestão: em `SKILL.md:181`, escrever "`FILA-INDISPONIVEL`, sem o `COMO-PONTUA` — e **pare**". Em `SKILL.md:65-66`, trocar por "É, com o erro de leitura, a única mensagem que sai sem o `COMO-PONTUA`". Alinhar também o `06_task.md:30`.

#### m2 — `csv-cold-call.md` promete `https://` no LinkedIn da empresa; a fila entrega `http://`

`csv-cold-call.md:46`: `linkedin_empresa` tem como valores "`https://…`". A fila traz **142 de 142** em `http://www.linkedin.com/...` (o formato do Apollo, mantido de propósito: `README.md:298`). O `https` só existe no `href` do painel. Este arquivo é o que a skill usa para "explicar ao usuário e conferir o resultado". Sugestão: "endereço completo, como veio (hoje `http://www.linkedin.com/...`, o formato do Apollo); no painel, o link sai em `https`".

#### m3 — "Nunca troca um valor não vazio do lead" não vale para a expressão do LinkedIn da pessoa

`019_…sql:17-21` e `:291-292`; `README.md:43`. A expressão apara as pontas de `ob_leads.linkedin_url` e põe `https://` quando falta esquema. Isso **normaliza** um valor não vazio do lead (a própria `019`, nas linhas 19 a 21, diz que "espaços nas pontas saem"). Hoje são 0 casos (refeito: 0 valores do lead com espaço ou sem esquema), então o critério de sucesso "só muda onde estava vazio" vale **pelo dado, não pelo código**. Duas saídas: (a) corrigir o texto do contrato 9 ("o valor do lead só é normalizado: pontas aparadas, `https://` quando falta esquema; nunca é trocado por outro"); ou (b) na próxima migração da view, devolver o do lead como veio, como já é feito com o cargo:

```sql
case when nullif(btrim(l.linkedin_url), '') is not null then l.linkedin_url
     else <a expressão atual sobre variables/people> end as linkedin_url
```

#### m4 — A lista de provedores gratuitos tem três cópias e lacunas conhecidas

O conteúdo é idêntico ao de `ob_enrich_candidates` e `ob_cold_call_enrich_candidates` (conferido: 16 domínios, mesma ordem; o md5 da declaração muda só por `CONSTANT`/`ARRAY` em maiúsculas numa delas). Faltam provedores comuns no Brasil (`hotmail.com.br`, `outlook.com.br`, `live.com.br`, `ig.com.br`, `globo.com`) e nos EUA (`ymail.com`, `comcast.net`, `att.net`…). Hoje há **0** e-mails da fila nos 16 e 0 em 47 provedores que testei fora da lista, então o risco é futuro: um e-mail `@hotmail.com.br` viraria "site da empresa". O registro já diz "mudou lá, mude nos três lugares" (`06_task.md:92`). Sugestão para depois: uma função imutável `ob_free_email_domains()` usada pelos três. Como ela tocaria `ob_enrich_candidates`, de outra feature, a decisão é do dono.

#### m5 — A correção "clique automático também não conta" não chegou a dois textos

O `COMO-PONTUA` foi corrigido (`06_task.md:70`), mas:

- `plugins/outbound-campaigns/README.md:57-58` fala só das "aberturas automáticas dos filtros de segurança" e deixa de fora o clique e a Apple;
- `painel-template.html:178` ("Como ler esta lista") também só fala das aberturas.

O README é texto e pode mudar já. O painel muda o md5 do modelo (`a7347c29…`) e pede `03_testes/` de novo (regra do `CLAUDE.md` da feature): pode esperar a próxima mudança no modelo.

#### m6 — Documentos que ainda descrevem o estado de antes da 6.0

- `06_task.md:3`: "**Status:** em execução".
- `06_task.md:66`: "**todos os LinkedIns vêm em `http://`**". No LinkedIn da pessoa são 166 de 169 (3 em `https`); no da empresa, 142 de 142. O item 1 de "Para o dono decidir" já dá o número certo.
- `techspec.md:101`: "as mesmas **19 colunas**". O parágrafo é vivo (já foi revisto por D28 e D29), não histórico.
- `cold-call/CLAUDE.md:8` ("pelas tarefas 1.0 e 4.0"), `:61` ("D1–D33", "`01_task.md`…`05_task.md`") e `:66-67` ("As cinco tarefas do plano estão executadas", sem a 6.0).
- `cold-call/README.md:3` ("pelas **tarefas 1.0 e 4.0**") e `:5` (o parágrafo de estado não cita a `019`, que só aparece no fim do arquivo).
- `INDEX.md:188`: "tarefas 1.0 a 5.0", na mesma frase que já lista a `_019`.
- `contexto-e-decisoes.md:3`: "decisões D12 a D33", "tarefas 1.0 a 5.0". Também não há item de handoff da 6.0: o último, o 18, é da 5.0.

Os "19 colunas" de registros históricos (`02_task.md:89`, `04_task.md:144`, `05_task.md:96` e `:115`, D23 e D32, `README.md:225`) podem ficar como estão.

#### m7 — O LinkedIn da pessoa, no painel, continua com a conferência larga e agora recebe dado do cadastro

`painel-template.html:327-334` (de antes desta tarefa) aceita usuário e senha na URL (`https://user:pw@www.linkedin.com/...` vira link), qualquer `*.linkedin.com`, e mantém `http`. Não é injeção: o `href` é atribuído por propriedade e o resto da página usa `textContent`. Mas a `019` passou a mandar por esse caminho 80 valores novos, vindos das `variables` e de `people`. Hoje os 169 estão em `linkedin.com` (166 em `http://`), então nada quebra. Já está no item 1 de "Para o dono decidir". Se o dono escolher uniformizar, vale aproveitar a troca e exigir também "sem usuário, sem senha, sem porta", como já faz `enderecoLinkedinEmpresa`.

#### m8 — O rollback da `019` diz "voltar a skill" sem dizer que o painel vai junto

`README.md:335` e `019_…sql:26-27`. A ordem está certa: primeiro a skill, depois a view. Mas o modelo do painel **recusa** o cabeçalho de 19, então voltar só as receitas faria todo painel novo ser recusado. Sugestão: "Antes, voltar a skill inteira, juntos: `receitas §1`, `csv-cold-call.md`, `painel-template.html` e `03_testes/`". É o mesmo par do item 5 de "Para o dono decidir", visto do lado da volta.

## ✅ Destaques Positivos

- **A prova da régua se sustenta, e eu a refiz do zero, por leitura.** Os resultados:
  - `md5(statements[1])` da `018` é `37be3f13…`, igual ao arquivo.
  - O trecho 914–12.874 começa em `with camp as` e termina em `) hs`, com md5 `8af04cbf…`, o mesmo do trecho tirado do arquivo local.
  - Recriado como view temporária, ele dá `pg_get_viewdef(…, true)` = `bb07c3bd…`, o da `018`. A view no ar dá `648eb4bc…`, o registrado.
  - Num só comando: 290 × 290 linhas, 290 casadas por `pk`, `pk` único, `except all` 0 e 0, md5 das 31 colunas `4864a873…` dos dois lados.
  - `title`: 0 trocados e 9 preenchidos. `linkedin_url`: 0 trocados e 80 preenchidos.
  - O bloco terminou em exceção, e nenhuma view temporária ficou.
  - Os números batem com os do registro, descontada a pessoa que saiu da fila (291 → 290).
- **A migração é exatamente o que diz ser.** O diff entre o corpo da view na `018` (linhas 11–250) e na `019` (41–310) tem só quatro trechos: as duas colunas trocadas para `cad`, as duas colunas novas no fim, o `left join targets` e o `cad`. O arquivo é o texto aplicado byte a byte: md5 bruto `9459aabb…` e md5 sem espaços `9ef80d92…`, como no README. `reloptions`, `relacl` e comentário estão iguais, e `targets` entra pela chave primária.
- **Quem lê a view não foi afetado.** `ob_cold_call_enrich_candidates` e `ob_cold_call_register_delivery` são as únicas funções que citam a view. Elas leem `pk`, `lead_id`, `people_id`, `faixa`, `pts_30d`, `last_signal_at`, `phone` e `market`, nenhuma coluna alterada. Nenhuma view depende desta.
- **O rollback está certo e foi conferido por partes.** O comentário do rollback tem o mesmo md5 do comentário vivo (`a6efae26…`). O `pg_default_acl` do `public` dá tudo a `anon` e `authenticated`, o que justifica o `revoke`. As linhas 11 a 250 da `018` são exatamente o bloco da view.
- **O contrato das 21 colunas fecha em cinco lugares.** O §1, rodado como está no arquivo, devolve:
  - 17 linhas de resumo, 1 cabeçalho, 290 linhas, 1 `pks` e 5 de painel;
  - 21 campos em todas as linhas;
  - `md5_do_arquivo`, `md5_dos_pks` e `md5_do_painel` iguais aos recalculados;
  - site em 290 (todos domínio puro) e LinkedIn da empresa em 142;
  - cargo em 290, LinkedIn da pessoa em 169 e telefone em 107;
  - 0 campos com apóstrofo de proteção.

  A regra de fórmula `u.i = 12` continua apontando para o telefone: a posição 12 do array é `c.phone`, e as colunas novas são 20 e 21.
- **O painel é seguro do jeito que a tarefa pediu.** 49/49 na montagem e 231/231 no navegador, reproduzidos. A `saida/` do repositório é idêntica, arquivo a arquivo, à que eu regenerei, então os testes rodaram sobre o modelo atual (`a7347c29…`). Testei ainda 35 casos hostis direto nas funções do modelo:
  - **Site:** homóglifo cirílico, ponto final, porta, `//`, `#`, rótulo com hífen na ponta e endereço numérico viram texto; Punycode e maiúsculas viram link limpo.
  - **LinkedIn da empresa:** `www.linkedin.com.`, `%2e`, subdomínio de país, aspas e `<`, `∕` Unicode e `@` depois do domínio viram texto ou ficam presos a `linkedin.com`. `http` e `HTTP` saem em `https`, e `:80`/`:443` padrão são aceitos sem porta no link.

  Único ponto de atenção, não defeito: `linkedin.com/redir/redirect?url=…` vira link, porque fica em `linkedin.com`, que mostra a própria tela de aviso.
- **O conserto do `COMO-PONTUA` ficou bem amarrado.** O passo 3 do `SKILL.md` põe o bloco na primeira resposta **depois** da leitura. O `mensagens` avisa para não depender de escrever o bloco antes de chamar a leitura, com o motivo (a rodada que falhou). Não sobrou nenhum "antes de disparar a leitura" no plugin. O texto do bloco confere com a régua (2 / +1 / +1 / 3 / 2 só com abertura, filtro de 5 min e Apple, cortes 5/4/3/até 2) e com a view: "em branco" é `pts_14d`/`pts_7d` nulo, que é `na_14`/`na_7` falso; "zero" é sinal sem ponto; o aceite nas janelas curtas exige abertura na mesma janela.
- **Dado pessoal bem guardado.** `cold-call-geral-2026-10-14.csv` e `.html` estão na raiz e são ignorados pelo git (`.gitignore:12` `*.csv`; `.gitignore:17` `cold-call-*.html`, novo nesta leva). Não abri nenhum dos dois. A planilha tem 291 linhas (cabeçalho e 290 pessoas), e o md5 do conteúdo, calculado como a skill calcula, é `cbec682e`, o mesmo do registro.
- **Registro franco.** O `06_task.md` declara a falha da primeira versão do bloco numa rodada real, e "Para o dono decidir" lista o `http://`, as cópias da régua e da lista de gratuitos, a chave `do not call` e a amarra de publicação.

### Um fato novo para o dono (item 4 de "Para o dono decidir")

A chave `do not call` das `variables` aparece em 31 pessoas da fila, e o valor é **falso nas 31** (contagem por categoria, sem ler linha). Hoje, então, ela não esconde nenhum "não ligar". O item pode ser fechado com esse número, ou virar uma regra que avise quando o valor for verdadeiro.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Convenções do `outbound_machine/CLAUDE.md` (MCP no projeto certo, espelho = aplicado, não commitar, não tocar o motor) | ✅ — só a view mudou; nenhuma tabela nem objeto do motor |
| Não negociáveis da feature (régua intacta, skill não recalcula, consulta não se escreve de memória, nada publicado) | ✅ |
| SQL (precedência, nulos, normalização, segurança da view) | ⚠️ M1, m3, m4 |
| Regra de UX (`como-falar-com-usuario.md`) nos textos novos | ✅ — `COMO-PONTUA` sem jargão, decisões à vista |
| Coerência entre os textos da skill | ⚠️ m1, m2 |
| Segurança do painel (links, texto, nada de fora) | ✅ |
| Privacidade (arquivos com dado pessoal) | ✅ |
| Coerência dos documentos do plano | ⚠️ m5, m6, m8 |
| Testes | ✅ — prova da régua refeita; §1 conferido por hash; 49/49 e 231/231 reproduzidos |
| TypeScript, REST/HTTP, Logging, React | Não se aplica |

## Recomendações

1. **M1:** levar ao dono, com os números (4 linhas de 290; 3 de 23 sites e 12 de 111 LinkedIns do cadastro com domínio diferente do e-mail corporativo), a escolha entre (a) a `020` com a trava "o cadastro só vale se for a mesma empresa" e (b) só avisar no `csv-cold-call.md`/`ENTREGA-CSV`. Até lá, corrigir a frase do contrato 9 e do `csv-cold-call.md`: a precedência é por campo.
2. **m1 e m2:** alinhar as exceções do `COMO-PONTUA` (`SKILL.md:65-66` e `:181`, `06_task.md:30`) e o valor do `linkedin_empresa` em `csv-cold-call.md:46`. São texto, antes do commit.
3. **m3:** escolher entre corrigir o texto do contrato 9 e devolver o LinkedIn do lead byte a byte na próxima migração da view.
4. **m6 e m8:** um passe de texto nos documentos do plano (status do `06_task`, "19 colunas" do `techspec:101`, faixas de tarefas e decisões no `CLAUDE.md`, no `README.md`, no `INDEX.md` e no `contexto`, item de handoff da 6.0, rollback com o painel).
5. **m5:** README do plugin já. O texto do painel, na próxima mudança do modelo, com `03_testes/` de novo.
6. **m4 e m7:** guardar para quando o dono decidir os itens 1 e 3 de "Para o dono decidir".
7. Fechar o item 4 de "Para o dono decidir" com o fato acima (31 de 31 com `do not call` falso).

## Veredito

**APROVADO COM RESSALVAS.** O que precisava ser provado está provado, e por leitura: a régua é a mesma, a view é o arquivo, nada trocou o que o lead já tinha, a planilha de 21 colunas bate com o banco e o painel trata o dado novo como texto ou como link seguro. A ressalva que importa é de coerência de dado (M1): em poucas linhas, o site ou o LinkedIn "da empresa" é de outra empresa, e a lista não avisa. Ela não bloqueia o uso da lista, mas o dono deve decidir antes do commit se ela fica, com um aviso, ou se é corrigida com uma `020`. Os minors são texto e podem ser fechados no mesmo passe.

## O que não foi verificado

- **As rodadas reais da skill** (`/cold-call`, `us`, `br`, "os dois mercados"): não há artefato do texto que as sessões escreveram, e eu não refiz nenhuma, porque uma rodada gera a lista com dado pessoal. A posição do `COMO-PONTUA` "no topo da primeira resposta" foi conferida no texto da skill, não numa sessão.
- **O painel real** (290 links de site, 142 de LinkedIn da empresa, 169 da pessoa): não abri o arquivo, por instrução. Conferi só que está ignorado e o hash da planilha.
- **Os nove defeitos plantados** do `03_testes/README.md`: não os replantei. Reproduzi o placar com o modelo real e testei casos hostis por fora.
- **Teclado de verdade, temas e 375 px**: não refiz (conferência manual do `03_testes`).
- **O `create or replace` exato dentro do bloco desfeito** (registro, "O DDL, no mesmo bloco"): não refiz. Conferi o estado final (35 colunas, `reloptions`, `relacl`, comentário, `viewdef`).
- **Tempo:** uma única medida, com `explain analyze`: 9,0 s, dentro da variação já registrada para a view sob carga (de ~1 s a ~13 s). Os nós novos (`targets_pkey`, 290 voltas) são desprezíveis no plano, mas não comparei antes × depois.
- As contagens deste review são de 290 pessoas. O registro da tarefa foi feito com 291, e a fila mudou sozinha entre as duas leituras.

# Review: Task 2.0 - Skill `/cold-call` no plugin — resumo, CSV e registro da lista

**Revisor**: AI Code Reviewer
**Data**: 2026-10-13
**Arquivo da task**: 02_task.md
**Status**: MUDANÇAS SOLICITADAS

> Review adaptado (CLAUDE.md §3 e §6): não há Git, TypeScript, build nem runner. O objeto do review são os cinco arquivos de prompt e SQL em `outbound_machine/plugins/outbound-campaigns/` (`skills/cold-call/SKILL.md`, as três `references/` e `commands/cold-call.md`), as saídas salvas das rodadas `claude -p` (pastas `t1`…`t4`, `g1`…`g6` do scratchpad) e o banco `nearsmart` (`pbvjsixlqnuzcnqahbxu`), **somente por leitura**. Não rodei `claude -p` de novo; a RPC só foi chamada com o último argumento `true`. Nenhuma linha dos CSVs gerados foi copiada para cá: só contagens.

## Resumo

O miolo da entrega é bom e está provado: a consulta única do `§1` devolve resumo, linhas e identificadores de uma só leitura; os totais batem com a fila (conferi de novo agora, na mesma instrução: 302 pessoas, 0 / 32 / 16 / 254 em 30 dias, 121 com sinal em 14 e 82 em 7, 41 com telefone, 1 com aviso de HubSpot — idênticos par a par); a ordenação é a da TechSpec (zero posições diferentes); o escape do CSV está correto nos casos que montei à mão (aspas dobradas, separador, quebra de linha, fórmula); os três CSVs salvos passam nas 22 conferências do contrato e têm o `md5` igual ao que o banco calculou; recusar não grava, o "sim" sem nome pergunta o nome, e o registro gravou 302 de 302. Pelo caminho do comando (`/cold-call`, `/cold-call br`, `/cold-call us`) a skill faz o que a tarefa pede, sem vazar termo interno.

Peço mudanças por um defeito que as rodadas de gatilho registraram e que passou despercebido, e por três pontos major:

1. **Crítico — pelo gatilho em linguagem natural o `SKILL.md` não é carregado.** A skill e o comando têm o mesmo nome (`outbound-campaigns:cold-call`). Quando o modelo aciona a skill pela ferramenta `Skill`, recebe o texto de `commands/cold-call.md` (840 caracteres, "Invoque a skill cold-call…"), não o `SKILL.md`. Aconteceu em 4 de 4 rodadas em que o acionamento foi pelo modelo (`g1`, `g2`, `g6`, `t4-1`). As três frases "que devem disparar" escolheram a skill certa e nunca leram as travas, o fluxo nem o caminho das receitas.
2. **Major — os identificadores do registro passam pelas mãos do modelo sem conferência**, e um identificador copiado errado aparece para o operador como "pessoa que saiu da fila".
3. **Major — a coluna `atencao` e a contagem "com ponto de atenção" divergem entre a consulta e as mensagens** (quatro tipos de aviso na consulta, três no resumo, dois na entrega), e a inclusão do telefone ali é desvio da TechSpec ainda sem decisão do dono.
4. **Major — lacunas de teste**: o texto editado depois das rodadas não foi exercitado, o teste de gatilho só provou a escolha da skill, e o E2E com alguém do Marketing não foi feito.

O ciclo de correção é curto: renomear um dos dois (skill ou comando), acrescentar uma impressão digital dos identificadores, alinhar três blocos de mensagem e repetir duas ou três rodadas baratas.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `plugins/outbound-campaigns/skills/cold-call/SKILL.md` | ❌ Crítico | 1 crítico (nome), 5 minor |
| `plugins/outbound-campaigns/commands/cold-call.md` | ❌ Crítico | 1 crítico (o mesmo) |
| `plugins/outbound-campaigns/skills/cold-call/references/receitas-cold-call.md` | ⚠️ Problemas | 1 major, 5 minor |
| `plugins/outbound-campaigns/skills/cold-call/references/mensagens-cold-call.md` | ⚠️ Problemas | 1 major, 4 minor |
| `plugins/outbound-campaigns/skills/cold-call/references/csv-cold-call.md` | ⚠️ Problemas | 3 minor |
| Rodadas salvas (`t1`…`t4`, `g1`…`g6`) | ⚠️ Problemas | 1 major (cobertura) |
| Banco `pbvjsixlqnuzcnqahbxu` (estado no ar) | ✅ OK | 0 — `ob_cold_call_deliveries` e `ob_cold_call_phone_enrich` com 0 linhas |

## Requisitos da tarefa, um a um

### Bloco `<requirements>`

| Requisito | Situação | Evidência |
|---|---|---|
| Depende da 1.0 concluída | Atende | View e RPC no ar (`006` vigente); a consulta do `§1` e a RPC em conferência rodaram agora sem erro |
| Skill fina; sem caminho relativo entre skills | Atende | `SKILL.md` com 136 linhas; nenhum `../` nos cinco arquivos; a regra de linguagem é citada pelo nome da skill-base, como em `bloqueio-empresas` |
| Carrega `motor-outbound-base` primeiro e segue a regra de linguagem | **Atende em parte** | Pelo comando: carregou a base em `t1`, `t2`, `t3`, `t3b`, `t4-2` e o texto ao usuário saiu sem termo interno. Pelo gatilho do modelo: o `SKILL.md` não chega (C1); em `t4-1` a base nem foi carregada, e em `g1`/`g2`/`g6` o texto final citou "Supabase", `execute_sql`, o nome da ferramenta e "Apollo" |
| Uma única consulta de leitura, colunas explícitas, sempre no projeto | Atende | CTE `fila` com 24 colunas nomeadas; `t1`, `t3`, `t3b`: uma leitura cada. Em `t2` houve duas chamadas, mas a primeira foi recusada por permissão antes de chegar ao banco (m7) |
| Todas as faixas; sem telefone aparece em branco | Atende | CSVs: 302 linhas, 261 com telefone em branco, 41 preenchidos; faixas 32 / 16 / 254 |
| Única escrita é a RPC, só depois do "sim" | Atende | `t1-2` ("não"): zero ferramenta chamada. `t3-2` ("sim" sem nome): zero ferramenta. `t3-3`: duas chamadas da RPC, `true` e depois `false`. Nenhum `insert`/`update`/`delete` em nenhuma rodada. Tabela em 0 agora |
| Nunca inventa o nome | Atende, com ressalva | `t3-2` respondeu só com a pergunta do bloco `QUEM-OPERA`. Ressalva: os três textos que tratam do nome não dizem a mesma coisa (m3) |
| Nunca chama o Apollo | Atende | Nenhuma chamada em nenhuma rodada; trava 4 |
| Arquivo na pasta da sessão; não sugere link | Atende | Arquivo gravado na pasta de trabalho de cada rodada; bloco de dado pessoal presente em todas as entregas. O `.gitignore` do `outbound_machine` já ignora `*.csv` (conferido com `git check-ignore`) |

### Subtarefas

| Subtarefa | Situação | Observação |
|---|---|---|
| 2.1 `SKILL.md`: descrição, gatilhos, fluxo | **Atende em parte** | Conteúdo bom; inalcançável pelo gatilho do modelo (C1). Descrição: ver "Qualidade da `description`" |
| 2.2 `references/`: consulta, contrato, mensagens | **Atende em parte** | Consulta correta; M1 (identificadores) e M2 (mensagens × consulta) |
| 2.3 `commands/cold-call.md` com argumento `br`/`us` | **Atende em parte** | O arquivo existe e segue o padrão de `bloqueio.md`, mas é ele que sombreia a skill (C1) |
| 2.4 Resumo: faixa × janela, mercado, novas, subiram, com telefone, aguardando, com nota | Atende | Todas as medidas presentes nas rodadas. Falta só a porcentagem com telefone que a TechSpec cita em "Monitoramento" (m9) |
| 2.5 Avisos fixos | Atende | Os dois, inteiros, em `t1`, `t3` e `t3b` (inclusive com `antigas` = 0) |
| 2.6 CSV conforme o contrato | Atende, com um desvio | Nome, UTF-8 com BOM, 19 colunas na ordem, uma linha por pessoa. Desvio: separador `;` (ver decisão 1) |
| 2.7 Registro: pergunta, nome, rótulo, RPC | Atende, com M1 | Fluxo exercitado de ponta a ponta em `t3` |
| 2.8 Casos de borda | **Atende em parte** | Exercitados: mercado vazio (`t2`) e argumento inválido (`t4`). Só por leitura: fila vazia, fila inexistente, sem permissão de escrita, rótulo repetido, arquivo com o mesmo nome |
| 2.9 Rodar os testes | **Atende em parte** | M3 |

### Critérios de sucesso

| Critério | Situação | Evidência |
|---|---|---|
| `/cold-call`, `br` e `us` funcionam; totais iguais aos da view | Atende | Rodadas + minha conferência direta na mesma instrução do `§1` (todas as 15 medidas iguais) |
| CSV segue o contrato | Atende | `confere_csv_contrato.py` nos três arquivos: tudo OK; `md5` do arquivo = `md5_do_arquivo` do banco nas três rodadas |
| Recusar não grava; aceitar grava exatamente as entregues | Atende, com M1 | `solicitados` 302 = `na_fila` 302 = `registrados` 302, `fora_da_fila` vazio. A igualdade pessoa a pessoa não é conferível depois da remoção do lote de teste |
| Na geração seguinte, antigo com a data | Atende | `t3b`: 302 `antigo`, todas com `primeira_entrega` em formato de data e `faixa_anterior` preenchida |
| Nenhuma mensagem expõe termo interno | **Atende em parte** | Limpo nas rodadas por comando. Com termo interno nas três rodadas de gatilho (consequência de C1 somada à permissão negada do teste) |
| Status, bloqueio e criação não disparam esta skill | Atende | `g3` → `status-campanha-outbound`, `g4` → `bloqueio-empresas`, `g5` → `criar-campanha-outbound` |

## Problemas Encontrados

### 🔴 Problemas Críticos

#### C1 — Skill e comando com o mesmo nome: pelo gatilho do modelo chega o comando, não o `SKILL.md`

**Arquivos**: `skills/cold-call/SKILL.md`, linha 2 (`name: cold-call`); `commands/cold-call.md`, linha 6 ("Invoque a skill **cold-call**…").

Os dois são registrados como `outbound-campaigns:cold-call`. Quando o modelo decide usar a skill (frase em linguagem natural), a ferramenta `Skill` devolve o corpo do **comando**. O contraste está nas próprias rodadas:

| Rodada | Chamada | O que voltou |
|---|---|---|
| `g3` | `Skill("outbound-campaigns:status-campanha-outbound")` | 13.059 caracteres, começando por "Base directory for this skill: …" (o `SKILL.md`) |
| `g1`, `g2`, `g6`, `t4-1` | `Skill("outbound-campaigns:cold-call")` | 840 a 862 caracteres, começando por "Invoque a skill **cold-call** (plugin `outbound-campaigns`)…" (o comando), sem diretório-base |
| `g6` | segunda tentativa, `Skill("cold-call")` | `Unknown skill: cold-call. Did you mean outbound-campaigns:cold-call?` |

O comando manda invocar a skill, e invocar a skill devolve o comando. O agente fica sem as quatro travas, sem o fluxo, sem o nome dos três arquivos de referência e sem saber onde eles estão.

**Cenário concreto.** O operador escreve "quem ligar hoje no BR?" (`g2`). O agente recebe o texto do comando, procura a pasta da skill no disco (duas buscas), carrega a base e, sem a receita, vai ao catálogo do banco procurar funções e relações com cara de fila (`pg_proc`, `pg_class` — foi o que `g1`, `g2` e `g6` tentaram). Nas rodadas isso parou na permissão negada. Numa sessão em que o banco responde, o caminho natural dali é montar uma consulta própria sobre o que encontrar: lista sem a ordem do contrato, sem o escape, sem a conferência do arquivo, sem os blocos de mensagem. É exatamente o "montar a lista por outro caminho" que o `SKILL.md` proíbe — só que o agente não leu a proibição. O texto do comando segura o pior (cita o "sim", o nome e o link público), não o resto.

Consequência para a leitura dos testes: "3 frases que devem disparar caíram em `cold-call`" é verdade para a **escolha**, mas nenhuma das três carregou a skill. E `t4-1` (resposta fora do bloco `ARGUMENTO-INVALIDO`, sem carregar a base) é o mesmo defeito, não variação do modelo.

Pelo comando digitado (`/cold-call us`) o `SKILL.md` chega: `t1`, `t3`, `t3b` e `t4-2` leram as referências direto pelo caminho certo e usaram os blocos canônicos.

**Correção proposta** — desfazer a colisão, como o resto do plugin faz (`/bloqueio` → `bloqueio-empresas`, `/campanha-status` → `status-campanha-outbound`):

- **Opção A (recomendada):** manter o comando `/cold-call` e renomear a skill, por exemplo `skills/lista-ligacao-cold-call/` com `name: lista-ligacao-cold-call`; ajustar a linha 6 do comando para o nome novo. Pede um ajuste de caminho na TechSpec ("Visão dos componentes", "Arquivos relevantes") e no `CLAUDE.md` §1, que hoje citam `skills/cold-call/`.
- **Opção B:** apagar `commands/cold-call.md` e deixar a própria skill atender `/cold-call` (acrescentar `argument-hint: "[br|us]"` ao frontmatter). Mantém os caminhos, mas reinterpreta a subtarefa 2.3.

Depois, repetir **uma** frase de gatilho com leitura da pasta do plugin liberada e conferir que o resultado da ferramenta `Skill` começa por "Base directory for this skill".

Fora do escopo, para o dono: `engajamento` tem a mesma estrutura (skill e comando homônimos) e provavelmente o mesmo defeito. Não testei.

### 🟡 Problemas Major

#### M1 — Os identificadores do registro não têm conferência; erro de cópia vira "saiu da fila"

**Arquivos**: `receitas-cold-call.md`, linha 142 (parte `pks`), linhas 256–275 (`§3`); `mensagens-cold-call.md`, linhas 133–136 (`FORA-DA-FILA`); `SKILL.md`, linhas 109–110.

O arquivo é conferido por `md5` porque "a cópia passa pelas suas mãos". Os identificadores passam pelas mesmas mãos — o agente cola 302 identificadores (11,4 mil caracteres) no SQL, **duas vezes** — e a única conferência é `solicitados = pessoas_na_lista`, que pega falta ou sobra, não troca.

**Cenário concreto, reproduzido agora em conferência** (três identificadores reais, o último com um caractere trocado): a RPC devolveu `solicitados: 3`, `na_fila: 2`, um item em `fora_da_fila`. Pela tabela do `§3`, `solicitados` bate, então segue; `fora_da_fila` "não impede o registro; conte e avise". O operador lê "1 pessoa da planilha ficou fora do registro: saiu da fila… é esperado, não é erro" — e a pessoa, que foi entregue, volta como **nova** na próxima lista. Falha o critério "aceitar grava exatamente as pessoas entregues", em silêncio. (Com identificador duplicado a RPC devolveu `solicitados: 2`: esse caso a regra atual pega.)

Em `t3-3` o próprio agente percebeu o buraco e improvisou a defesa: calculou o `md5` do texto colado, comparou com o do arquivo de apoio e só gravou com a igualdade. Funcionou; falta virar receita.

**Correção proposta.** No `§1`, mais uma linha de resumo com a impressão digital da lista inteira de identificadores:

```sql
union all select 25, 'md5_dos_pks: ' || md5('{' || coalesce((select string_agg(l.pk, ',' order by l.n) from linhas l), '') || '}')
```

No `§3`, as duas chamadas condicionadas a ela:

```sql
with a as (select '<pks>'::text as t)
select md5(a.t) = '<md5_dos_pks>' as pks_conferem,
       case when md5(a.t) = '<md5_dos_pks>'
            then ob_cold_call_register_delivery(a.t::text[], '<rotulo da lista>', 'csv', '<nome de quem opera>', true) end as r
  from a;
```

`pks_conferem` falso = copiado errado: refazer a partir da parte `pks`, não gravar. Na leitura em partes (`§4`), a junção das partes é conferida contra a mesma chave. Atualizar a tabela "O que volta" (16 linhas de resumo, não 15) e o trecho do `§2` que manda trazer "só as 15 linhas".

#### M2 — `atencao`: a consulta conta quatro tipos de aviso, o resumo mostra três e a entrega cita dois

**Arquivos**: `receitas-cold-call.md`, linhas 42–46 e 131–132; `mensagens-cold-call.md`, linhas 57–58 (`RESUMO`) e 95–96 (`ENTREGA-CSV`); `csv-cold-call.md`, linhas 61–66.

A consulta junta em `atencao` bloqueio, HubSpot, mercado a confirmar e "telefone não encontrado na busca", e `com_ponto_de_atencao` conta os quatro. O bloco `RESUMO` só tem lugar para os três primeiros; o `ENTREGA-CSV` descreve a coluna como "empresa na lista de bloqueio, conversa comercial já registrada".

**Cenário concreto.** Hoje não aparece: a tabela de controle está vazia, 0 pessoas com `nao_encontrado`. Depois do primeiro ciclo da 4.0, se a busca não achar 100 das 261 pessoas sem telefone, o resumo sai "Com ponto de atenção: 101 (0 de empresa na lista de bloqueio, 1 com conversa comercial já registrada, 0 com mercado a confirmar)". 101 que não fecha com 1. E a única pessoa com negócio aberto some entre cem avisos de telefone, na coluna que existe para ela.

**Correção mínima (sem decisão do dono):** alinhar os três arquivos ao que a consulta faz — quarta parcela no `RESUMO` ("{telefone_nao_encontrado} com telefone que a busca não encontrou") e os quatro tipos no `ENTREGA-CSV`.

**Decisão a levar ao dono** (é desvio do contrato; ver decisão 3 abaixo): onde mora a situação do telefone por pessoa.

#### M3 — Cobertura: o que mudou depois das rodadas não foi exercitado, e o gatilho só provou a escolha

**Onde**: subtarefa 2.9 e "Testes da tarefa" de `02_task.md`.

1. **Texto novo sem rodada**: a subseção "Gravar" do `§2` e a frase do passo 4 do `SKILL.md` foram escritas depois das rodadas. Conferi que o SQL do `§1` usado em `t1`, `t2`, `t3` e `t3b` é idêntico ao do arquivo atual (comparação normalizada), então o que ficou sem prova é só o texto de instrução — que promove a caminho principal o que os agentes já tinham feito por conta própria nas três rodadas. Risco baixo, mas é o caminho de todo dia.
2. **Gatilhos**: provam a escolha, não o carregamento (C1).
3. **E2E** ("uma geração completa… lida por alguém do Marketing"): não feito. É ele que fecha as decisões 1, 5 e 7 (como o Excel de quem opera abre o `;`, o telefone e as datas).
4. **Só por leitura**: `FILA-VAZIA`, `FILA-INDISPONIVEL`, `SEM-PERMISSAO-DE-ESCRITA`, `JA-REGISTRADA`, `FORA-DA-FILA`, `ARQUIVO-NAO-CONFERE`, arquivo com o mesmo nome, leitura em partes com partes de verdade, caminho "sem terminal".
5. **Ramos com incidência zero nos dados**: mercado BR com gente, `market_ambiguo`, nota de bloqueio, `pendente`/`nao_encontrado`, antigo que subiu de faixa, campo com aspas (0 na fila; só 1 campo com `;`). O escape eu provei com casos sintéticos; o resto do texto de `atencao` e do resumo nesses ramos, não.
6. Caixas de `02_task.md` e de `tasks.md` seguem desmarcadas.

**Correção proposta**: depois de C1 e M1, duas rodadas — uma frase de gatilho (carregamento) e um `/cold-call us` completo com registro num lote de teste (texto novo do `§2` + `md5_dos_pks`); e a leitura da planilha por uma pessoa do Marketing, no Excel dela, olhando telefone, datas e acentos.

### 🟢 Problemas Minor

#### m1 — Separador `;` não está escrito na TechSpec

**Arquivo**: `csv-cold-call.md`, linha 14; TechSpec, "Modelos de dados › CSV". O desvio é defensável (decisão 1), mas hoje só o reference da skill sabe dele. A 3.0, a 5.0 e o "modo importar" da fase 2 leem a TechSpec e vão supor vírgula. **Correção**: uma linha na TechSpec ("separador `;`; aspas só quando o campo contém `;` ou aspas").

#### m2 — Coluna do telefone: fora da neutralização, e sujeita à conversão do Excel

**Arquivo**: `receitas-cold-call.md`, linha 77; `csv-cold-call.md`, linhas 73–74.

- **Fórmula.** A coluna 12 é isenta por inteiro. No caso sintético, um telefone `=HYPERLINK("http://x";"y")` saiu sem apóstrofo. Incidência hoje: zero em `people.phones` começando por `=`, `@` ou `-` (8.956 telefones), então é defesa em profundidade. **Correção**: isentar só o que tem cara de telefone.

  ```sql
  select case when l.b ~ '^[=+@-]'
               and not (u.i = 12 and l.b ~ '^\+[0-9(][0-9 ().-]*$')
              then '''' || l.b else l.b end as t
  ```

  (Não rodei esta expressão no banco; é proposta.)

- **Conversão.** Os 41 telefones da fila hoje têm todos o formato `+9 999-999-9999` (com espaço), que a planilha tende a manter como texto. Em `people.phones` há 72 só com dígitos (com ou sem `+`), que o Excel abre como número (some o `+`; com 12 dígitos ou mais vira notação científica), e 67 só com dígitos e hífens (com ou sem `+` na frente; não separei os dois grupos), formato que, começando por `+`, o Excel calcula como conta e mostra um número negativo. Nenhum está na fila hoje. O formato que a 4.0 gravar decide se isso vira regra ou exceção: vale pedir à 4.0 que grave com espaço depois do código do país, e conferir no E2E. O argumento "abre direto com dois cliques" só vale se o telefone sobreviver aos dois cliques.

#### m3 — Três textos sobre o nome de quem opera, três regras

**Arquivos**: `SKILL.md`, linhas 39–41 (trava 2: "dito por ela nesta conversa") e 103 (passo 6.1: "se o nome ainda não foi dito nesta conversa"); `mensagens-cold-call.md`, linhas 122–123 ("nem um nome que apareceu em outra parte da conversa").

**Cenário.** O usuário abre com "a Paula do comercial pediu a lista dos EUA". No "sim", um agente seguindo o 6.1 ao pé da letra considera que "o nome já foi dito" e registra por "Paula" — que não é quem opera. **Correção** no 6.1: "Se quem está operando ainda não disse **o próprio** nome nesta conversa, pergunte (`QUEM-OPERA`). Nome de terceiro citado na conversa não serve."

#### m4 — Lista "Nunca diga" proíbe palavras que os blocos canônicos usam

**Arquivo**: `mensagens-cold-call.md`, linha 20 ("coluna", "consulta") contra as linhas 49, 93, 95, 208, 214 e 220 ("as colunas de 14 e 7 dias", "a coluna **atencao**", "painel de consulta", "filtrar a coluna **faixa**"). O sentido é "coluna do banco" e "consulta ao banco". **Correção**: qualificar a linha 20 ("coluna/consulta **do banco**; coluna da planilha pode").

#### m5 — `FORA-DA-FILA` afirma uma causa que pode ser falsa

**Arquivo**: `mensagens-cold-call.md`, linhas 135–136 ("o último sinal delas passou dos 30 dias"); `receitas-cold-call.md`, linhas 272 e 275.

A pessoa também sai da fila se **respondeu** à cadência, pediu para sair ou teve o e-mail devolvido entre a leitura e o registro. Dizer a quem liga que "o sinal passou dos 30 dias" de alguém que acabou de responder é o contrário do que aconteceu. **Correção**: "saíram da fila entre a geração e agora (o sinal passou dos 30 dias, ou a pessoa respondeu ou pediu para sair)". E dizer no `§3` que o `fora_da_fila` e o `registrados` a relatar são os da **segunda** chamada; hoje a tabela diz que `registrados` "tem de ser igual" ao `a_registrar` da conferência, sem dizer o que fazer se alguém sair entre as duas.

#### m6 — Conferência do arquivo: regrava antes de saber se bateu; falha não fecha a porta do registro

**Arquivos**: `receitas-cold-call.md`, linhas 219–237; `SKILL.md`, linhas 84–87 e 119–127.

- Os dois scripts **regravam** o arquivo e só depois imprimem o `md5`, que é calculado sobre o texto em memória, não sobre o arquivo regravado. Testei os dois em arquivos sintéticos: quando a codificação de origem está errada (ANSI), o arquivo que fica no disco é o estragado, já com BOM e cara de pronto. O fluxo manda regravar, então o dano é contido. **Correção**: regravar só quando bater, ou recalcular a partir do arquivo relido.
- A tabela de casos de borda diz "sem pergunta de registro" para mercado vazio e fila vazia, mas não para `ARQUIVO-NAO-CONFERE`. Um agente literal pode emendar a pergunta de registro numa lista que não foi entregue. **Correção**: acrescentar a linha.

#### m7 — Duas conexões de banco; nenhuma instrução para confirmar o projeto

**Arquivo**: `SKILL.md`, linha 30.

As sessões de teste tinham duas conexões Supabase. Em `t2-1` o agente mandou a consulta primeiro para a que **não recebe** identificador de projeto, sem conferir para onde ela aponta (parou na permissão). Se essa conexão apontar para outro projeto, a resposta é "a relação não existe" e o operador recebe `FILA-INDISPONIVEL` com a fila no ar. **Correção**: "Se houver mais de uma conexão, use a que aceita o identificador do projeto; se a conexão for presa a um projeto, confirme que é o `pbvjsixlqnuzcnqahbxu` antes de ler".

#### m8 — Sem saída para "não consegui abrir as referências"

**Arquivo**: `SKILL.md`, linhas 30–32. A consulta e as mensagens moram só nas referências. Se elas não abrirem, não há instrução: nas rodadas `g`, o agente foi sondar o catálogo do banco. **Correção**: uma linha — "Sem conseguir abrir `receitas-cold-call.md`, pare e diga que a lista não pôde ser gerada; não escreva a consulta de memória".

#### m9 — Resumo sem a porcentagem com telefone

**Arquivos**: `receitas-cold-call.md`, linha 129; `mensagens-cold-call.md`, linha 55. A TechSpec ("Monitoramento") e o PRD (métricas) pedem "% da lista com telefone"; o resumo dá só a contagem, e a regra "não refaça porcentagem" impede o agente de calcular. **Correção**: devolver a porcentagem pronta na linha 21 do resumo.

#### m10 — Datas `DD/MM/AAAA` e a data do registro

**Arquivos**: `receitas-cold-call.md`, linhas 62 e 70; `mensagens-cold-call.md`, linha 127. Ver decisão 7. À parte: o `{data}` do `REGISTRO-FEITO` vem do `delivered_at` em UTC e é convertido para Brasília de cabeça pelo agente (em `t3-3` acertou). Perto da meia-noite UTC a data muda. **Correção**: no `§3`, devolver também `to_char((r->>'delivered_at')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI')`.

#### m11 — Pontos soltos do fluxo de registro

- **Rótulo com apóstrofo** (`receitas-cold-call.md`, linhas 259–261): a regra "apóstrofo vira dois" está só no nome; o rótulo escolhido pelo usuário entra no mesmo SQL.
- **Duas leituras na mesma conversa** (`receitas-cold-call.md`, linhas 282–283): "a lista lida nesta conversa" fica ambígua quando houve uma prévia às 9h e outra geração às 11h. Dizer: os identificadores são os da **última planilha entregue**.
- **Autorização adiantada** ("gera e já registra, sou a Fulana"): o `SKILL.md` não diz se isso vale como "sim". Recomendo dizer que não: a pergunta vem depois da entrega, com os números à vista.
- **Recorte por campanha** ("só os da campanha X"): não está entre os pedidos não atendidos (`mensagens-cold-call.md`, linhas 199–220), e é o pedido mais provável de quem vem do status.

#### m12 — Aviso de horário de ligação para os EUA

A TechSpec ("Riscos conhecidos", item legal) fala em discagem manual e 8h–21h locais para celular nos EUA. A skill não diz nada disso. Não é requisito da 2.0 (a 2.5 lista dois avisos); fica como pergunta ao dono se entra como terceiro aviso na lista US.

## Decisões atacadas (resposta ponto a ponto)

1. **Separador `;` — mantida, com registro.** O argumento que sustenta é o separador de lista do Windows em pt-BR: é ele que faz o Excel de quem opera abrir em colunas. O argumento da vírgula no `motivo` é fraco (aspas resolvem; e medi 295 de 302, não 297). O custo é real e está documentado no `csv-cold-call.md`: Excel em inglês abre tudo numa coluna. Falta escrever na TechSpec (m1) e confirmar no E2E. Não deveria ser vírgula.
2. **Linhas prontas + `md5` — sólida; não achei falso acerto.** O `md5` cobre exatamente o que o banco montou; testei os dois scripts (PowerShell 5.1 e Python 3.12) em seis arquivos sintéticos: LF sem BOM, CRLF com BOM e duas quebras finais batem; ANSI e CR solto não batem (erro verdadeiro). Falso erro só num caso recuperável: arquivo em UTF-16 passa no PowerShell e falha no Python. O que o `md5` **não** cobre: os números do resumo (15 linhas, risco pequeno), os identificadores (M1) e o arquivo depois de regravado (m6).
3. **`atencao` com mercado e telefone — metade defensável, metade desvio a decidir.** "Mercado a confirmar" é aviso de verdade antes de ligar (qual operador liga) e cabe no espírito da coluna. "Telefone não encontrado" não é ponto de atenção para quem liga — ninguém liga para quem não tem número — e infla a coluna e a contagem que a TechSpec define como "quantas com nota" (M2). Além disso cumpre o RF-04 e a D20 só pela metade: "aguardando" (`pendente`) e "ainda não buscado" continuam indistinguíveis por pessoa. A contradição é da própria TechSpec (a decisão 6 manda mostrar a situação; o contrato do CSV não tem onde). **Pergunta ao dono, com números:** hoje 0 pessoas levam esse aviso; depois da 4.0, até 261 (as sem telefone) podem levar. Opções: (a) vigésima coluna `situacao_telefone` com os quatro estados, e `atencao` volta a ser só o que muda a decisão de ligar; (b) fica como está, com as mensagens alinhadas. Recomendo (a).
4. **Faixas de 14 e 7 dias recalculadas — correta.** A régua define a faixa por janela (§5 e §7 usam os mesmos cortes em qualquer `:janela`), e a view só expõe a de 30. Os nulos ficam de fora da contagem (`count(*) filter` com comparação nula) e em branco no CSV; os números batem com a contagem direta. O custo é a régua escrita em dois lugares, e o texto já avisa. Alternativa mais limpa, sem urgência: a view expor `faixa_14d` e `faixa_7d`.
5. **Neutralização de fórmula — correta, com a exceção larga demais.** O apóstrofo é a mitigação padrão; tabulação e quebra inicial são removidas antes; campo que precisa de aspas e de apóstrofo sai certo. Incidência hoje: zero campo de texto começando por `=`, `+`, `-` ou `@`. O furo é a coluna 12 inteira isenta (m2).
6. **Conferência depois do "sim" — correta, e é a única ordem possível.** A RPC exige o nome de quem opera até para conferir; conferir antes do "sim" obrigaria a inventar um nome. A pergunta já mostra o número certo, que vem da leitura.
7. **Datas `DD/MM/AAAA` em Brasília — aceitável, com um risco do mesmo tipo do `;`.** O nome do arquivo e o rótulo saem em `AAAA-MM-DD`, como a TechSpec pede. Dentro da planilha, `DD/MM/AAAA` é o que o Excel pt-BR lê como data. Em planilha com localidade americana, `05/10/2026` vira 10 de maio sem aviso e `13/10/2026` fica como texto. É a mesma aposta do separador (quem abre está em pt-BR); se a lista US for aberta por alguém com Excel em inglês, as duas quebram juntas. `AAAA-MM-DD` não teria esse problema. Decisão do dono, junto com a do E2E.

## Defeitos procurados na consulta e não encontrados

- **Escape**: `Ana "Nina" Souza` → `"Ana ""Nina"" Souza"`; `Acme; Filial` → entre aspas; vírgula não ganha aspas; quebra de linha e tabulação viram espaço; espaços das pontas saem; 19 campos em toda linha (302 de 302).
- **Ordenação**: zero posições diferentes entre a numeração da consulta e a da TechSpec; o desempate final por `pk` só torna a ordem determinística (zero empates hoje até `last_signal_at`).
- **Nulos em `pts_7d`/`pts_14d`**: fora da contagem por faixa, em branco no arquivo, `pessoas_com_sinal` = `count` não nulo.
- **Fila vazia e `de`/`ate`**: com `ate = 0` voltaram as 15 linhas de resumo, o cabeçalho, nenhuma linha, `pks` = `{}` e "0 a 0 de 302"; o `md5` continua sendo o da lista inteira. Mercado sem ninguém (`t2`): zeros em tudo e `fila_inteira` com o total do outro.
- **Totais × view**: iguais nas 15 medidas, na mesma instrução.

## Qualidade da `description` como gatilho

- **O que funciona**: 3 de 3 positivos e 3 de 3 negativos escolheram a skill certa. A descrição ancora em "ligar" e nomeia as quatro vizinhas pelo que não é.
- **Ressalva de fundo**: com a colisão de nomes (C1) não dá para afirmar qual texto o modelo viu na lista — o do `SKILL.md` ou o do comando.
- **Falso negativo provável**: "leads quentes", "quem engajou com as campanhas", "lista para o SDR", "telefones dos leads engajados" — nenhuma tem "ligar" e duas têm "engajou", que puxa para `engajamento`.
- **Falso positivo provável**: "quem abriu os e-mails da campanha X" (a descrição abre com "quem abriu e-mail de verdade"; `status-campanha-outbound` fala em "quantos… abriram") e "quem eu devo aquecer?" (faixa "aquecer" × "aquecer os leads no LinkedIn" de `engajamento`). Em ambos a skill responde com a lista do mercado inteiro, sem recorte por campanha (m11).
- **Tamanho**: 991 caracteres, perto do limite usual de 1.024. A 3.0 vai acrescentar "ou painel": cortar antes de somar.
- **Para a 5.0**: as outras skills não apontam de volta ("para a lista de ligação, use…"), e a descrição de `motor-outbound-base` lista quem a carrega sem citar esta.

## ✅ Destaques Positivos

- **Uma leitura para tudo.** Resumo, linhas e identificadores saem da mesma CTE materializada; por construção não há como o resumo divergir do arquivo. É a melhor decisão da entrega.
- **A conferência por `md5` funciona de verdade**: três rodadas, três igualdades entre banco e arquivo, e os dois scripts se comportam certo nas codificações que testei.
- **Travas com o porquê.** Cada proibição vem com a consequência concreta ("um dígito trocado num telefone é uma ligação para a pessoa errada"). É o que fez os agentes acertarem nos casos não previstos: em `t3-3`, o agente avisou sozinho que o registro de teste era real e não podia ser desfeito dali.
- **Becos sem saída com saída**: os sete pedidos não atendidos têm resposta pronta na mesma frase, sem termo interno.
- **`FILA-INDISPONIVEL` proíbe o atalho e explica por quê** (lista inflada por robô "com cara de lista certa").
- **Os dois avisos fixos** saem mesmo com zero antigos e zero avisos de HubSpot, que é quando mais importam.
- **Contrato do CSV respeitado**: 19 colunas na ordem da TechSpec, telefone sem apóstrofo, em branco aceito, "em branco não é zero" explicado ao usuário.
- **Estilo coerente com o plugin**: "Antes de começar", travas numeradas, tabela de casos de borda, "O que esta skill NÃO faz", referências por assunto — o mesmo esqueleto de `bloqueio-empresas` e `engajamento`.
- **Nada ficou no banco**: as duas tabelas de apoio estão com 0 linhas.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL e prompt: nomes, comentários, uma responsabilidade por arquivo) | ✅ |
| TypeScript/Node.js | Não se aplica (CLAUDE.md §3 e §6) |
| REST/HTTP | Não se aplica |
| Logging | Não se aplica |
| React | Não se aplica |
| Regra de linguagem (`como-falar-com-usuario.md`) | ⚠️ (limpo pelo comando; com termo interno pelo gatilho — C1; m4) |
| Contrato da skill na TechSpec ("Principais interfaces") | ⚠️ (ordem e assinatura corretas; `;` e `atencao` são desvios a registrar — m1, M2) |
| Única escrita = RPC, depois do "sim" | ✅ (M1 na exatidão do que é gravado) |
| Dado pessoal (pasta da sessão, sem link) | ✅ |
| Padrão do plugin (skill × comando) | ❌ (nome igual — C1) |
| Testes | ⚠️ (M3) |

## Recomendações

1. **Desfazer a colisão de nomes** (C1) e repetir uma frase de gatilho conferindo que o `SKILL.md` chega.
2. **`md5_dos_pks`** no resumo e nas duas chamadas do `§3` (M1); tratar `fora_da_fila` como saída da fila só depois dessa conferência.
3. **Alinhar `RESUMO` e `ENTREGA-CSV` à consulta** (M2) e levar ao dono a pergunta da situação do telefone (decisão 3), com os números: 0 hoje, até 261 depois da 4.0.
4. **Uma rodada completa com registro em lote de teste** depois dos itens 1 e 2, cobrindo o texto novo do `§2`; e o **E2E com uma pessoa do Marketing**, no Excel dela (M3).
5. **Registrar na TechSpec** o `;`, o formato de data dentro da planilha e, se o dono aprovar, a mudança de `atencao` (m1, decisão 7).
6. **Ajustes de texto**, numa passada só: m3 (nome), m4 (coluna/consulta), m5 (causa do fora da fila), m6 (linha na tabela de bordas), m7 (qual conexão), m8 (referência que não abre), m11.
7. **Na consulta**: isenção do telefone só para o que tem cara de telefone (m2), porcentagem com telefone (m9), data do registro já convertida (m10).
8. **Para a 4.0**: gravar o telefone com espaço depois do código do país (m2). **Para a 5.0**: apontar as outras skills para esta e conferir `engajamento`, que tem a mesma colisão de nomes.

## Veredito

**MUDANÇAS SOLICITADAS.** O que foi construído está certo onde foi testado: pelo comando, a skill lê uma vez, resume com os números da fila, entrega um CSV que bate byte a byte com o banco, não grava sem o "sim" e não inventa o nome. O bloqueio é de alcance, não de conteúdo: pela porta da linguagem natural — que a tarefa lista entre os testes e que é como o Marketing fala — o `SKILL.md` não é carregado, e o agente fica com um resumo de 840 caracteres e a tentação de improvisar a consulta. Isso, mais a conferência que falta nos identificadores, precisa estar resolvido antes de marcar a 2.0.

Próximos passos, na ordem: C1 → M1 → M2 (texto) → as duas rodadas de M3 → marcar as caixas. A pergunta ao dono sobre a situação do telefone e o E2E com o Marketing podem correr em paralelo; nenhuma das duas impede começar a 3.0, que herda a mesma consulta.

## O que não foi verificado

- **Nenhuma rodada nova de `claude -p`** (por instrução). Tudo sobre comportamento de agente vem das saídas salvas. Em particular: o que acontece depois de C1 numa sessão **com** permissão de leitura e de banco (se o agente acha o `SKILL.md` sozinho ou improvisa) é dedução, não observação.
- **O texto novo** do `§2` ("Gravar") e a frase do passo 4 do `SKILL.md`: só leitura.
- **Os prompts das rodadas** não ficam no stream salvo: não vi a redação exata das frases de gatilho nem das respostas "não", "sim" e do nome. Que o comando digitado carrega o `SKILL.md` (e não o comando) é inferência — as rodadas leram as três referências pelo caminho certo, sem busca, e usaram os blocos canônicos.
- **Qual descrição o modelo vê** na lista de skills quando há colisão de nomes.
- **As 302 linhas gravadas em `t3-3`**: o lote de teste foi removido; conferi o retorno da RPC no stream (302 / 302 / 302, `fora_da_fila` vazio) e que a tabela está em 0 agora. A identidade pessoa a pessoa não é mais conferível.
- **Abertura real da planilha** em Excel (pt-BR e inglês) e Google Planilhas: separador, acentos, telefone com `+`, datas. O que digo sobre o Excel manter `+9 999-999-9999` como texto e converter os outros formatos é conhecimento do produto, não teste.
- **Consulta inteira**: rodei o `§1` com `ate = 0` (resumo, cabeçalho, sem linhas) para não trazer dado pessoal; não medi o tempo da leitura completa. O escape foi provado com valores sintéticos na mesma expressão, não com as linhas reais.
- **Ramos com incidência zero**: mercado BR com gente, `market_ambiguo`, nota de bloqueio, `pendente` e `nao_encontrado`, antigo que subiu de faixa, campo com aspas.
- **Casos de borda só por leitura**: fila vazia e inexistente, sem permissão de escrita, rótulo repetido, fora da fila, arquivo que não confere, arquivo com o mesmo nome, leitura em partes com mais de uma parte, caminho "sem terminal".
- **Scripts de conferência**: testados em PowerShell 5.1 e Python 3.12 no Windows, com arquivos sintéticos. PowerShell 7, macOS e Linux, não. Os arquivos sintéticos ficaram em `scratchpad/review-2-0/` (sem dado pessoal).
- **`engajamento`** com a mesma colisão de nomes: não testado.
- **Memória do agente**: não atualizada, por instrução de não editar nenhum arquivo além deste.


---

## Tratamento dos achados (13/10/2026, por quem executou a tarefa)

Correções aplicadas nos arquivos do plugin e conferidas numa segunda leva de rodadas reais (registro em [02_task.md](02_task.md), "Registro da execução"). Os dois lotes de teste foram removidos; `ob_cold_call_deliveries` está em 0.

| Achado | O que foi feito |
|---|---|
| **C1** — skill e comando com o mesmo nome | **Corrigido** (opção A): a skill passou a `skills/lista-cold-call/` (`name: lista-cold-call`); o comando `/cold-call` ficou. Confirmei o defeito nas minhas próprias saídas antes de mexer. Reteste: 4 frases em linguagem natural carregaram o `SKILL.md` ("Base directory for this skill") e depois a skill-base; `/cold-call us` também. Caminhos atualizados na TechSpec, no `03_task.md` e no `CLAUDE.md`. |
| **M1** — identificadores sem conferência | **Corrigido**: linha `md5_dos_pks` no resumo e as duas chamadas do `§3` condicionadas a ela. Testado no banco em modo de conferência (um caractere trocado → a função não é chamada) e numa rodada completa (302 gravadas). `FORA-DA-FILA` só vale depois dessa conferência. |
| **M2** — `atencao` divergente entre arquivos | **Corrigido pelo lado conservador**: "telefone não encontrado" **saiu** da coluna `atencao`, que ficou com as duas notas da TechSpec mais "mercado a confirmar". Consulta, `RESUMO`, `ENTREGA-CSV` e contrato agora dizem a mesma coisa. A situação do telefone por pessoa fica como **pergunta ao dono** (abaixo). |
| **M3** — cobertura | **Parcial**: segunda leva rodou o texto novo do `§2`, o `md5_dos_pks` e o carregamento por gatilho. Caixas marcadas em `02_task.md` e `tasks.md`. O dono deu a planilha como validada em 13/10/2026. **Seguem sem rodada** os ramos com incidência zero. |
| **m1** — `;` fora da TechSpec | **Corrigido**: nota "Definido na tarefa 2.0" em "Modelos de dados › CSV", marcada como a confirmar com o dono. |
| **m2** — telefone e fórmula | **Corrigido** na consulta: a coluna do telefone só escapa da neutralização se tiver cara de telefone (testado com 11 valores sintéticos). A conversão de telefone pelo Excel fica para o E2E e para a 4.0 (formato em que o número é gravado). |
| **m3** — três regras para o nome | **Corrigido**: o passo 6.1 pede o **próprio** nome de quem opera; nome de terceiro não serve. |
| **m4** — "coluna" e "consulta" proibidas | **Corrigido**: a linha passou a dizer "do banco"; coluna da planilha pode. |
| **m5** — causa do fora da fila | **Corrigido**: a mensagem cita as três causas; o `§3` manda relatar os números da chamada que gravou. |
| **m6** — conferência do arquivo | **Corrigido**: os dois scripts recebem a impressão digital esperada e só regravam o arquivo quando ela bate; `ARQUIVO-NAO-CONFERE` entrou na tabela de bordas, sem pergunta de registro. |
| **m7** — duas conexões de banco | **Corrigido**: instrução no "Antes de começar". |
| **m8** — referência que não abre | **Corrigido**: pare e diga; a consulta não se escreve de memória. |
| **m9** — porcentagem com telefone | **Corrigido**: vem pronta no resumo (14% hoje). |
| **m10** — data do registro | **Corrigido**: `registrado_em` já em horário de Brasília. O formato `DD/MM/AAAA` dentro da planilha fica como está, a confirmar no E2E junto com o `;`. |
| **m11** — pontos soltos | **Corrigido**: apóstrofo no rótulo, "última planilha entregue", autorização adiantada não vale como "sim", recorte por campanha entre os pedidos não atendidos. |
| **m12** — horário de ligação nos EUA | **Sem mudança**, por decisão do dono (D24): não entra como aviso. |
| Descrição perto do limite | **Corrigido**: 911 caracteres; ganhou "leads quentes" e "BDR/SDR"; perdeu a abertura "quem abriu e-mail". |
| `engajamento` com a mesma colisão | **Fora do escopo**: confirmado de passagem (duas rodadas chamaram `outbound-campaigns:engajamento` e receberam o texto do comando). Sinalizado ao dono. |

### Perguntas ao dono que este review deixou

**Respondidas pelo dono em 13/10/2026** (D22 a D24 em [contexto-e-decisoes.md](contexto-e-decisoes.md)): 1 — fica `;`. 2 — não, sem coluna nova. 3 — fica `DD/MM/AAAA`. 4 — não precisa. Nenhuma das respostas pediu mudança no que foi entregue.

1. **Separador da planilha.** Hoje sai `;`, que é o que o Excel em português abre com dois cliques; em Excel em inglês abre tudo numa coluna só. Fica `;`?
2. **Situação do telefone por pessoa.** Hoje a planilha só mostra se há número ou não; as 261 pessoas sem telefone são iguais entre si na planilha, e o resumo é que diz quantas estão em cada situação. Depois que a busca rodar (tarefa 4.0), vale uma 20ª coluna dizendo, pessoa a pessoa, "busca em andamento", "não encontrado" ou "ainda não buscado"? Muda o contrato da TechSpec.
3. **Datas dentro da planilha** em `DD/MM/AAAA`: mesma aposta do `;` (quem abre está em pt-BR).
4. **Aviso de horário de ligação** para a lista dos EUA (a TechSpec cita 8h–21h locais para celular): entra como terceiro aviso fixo?

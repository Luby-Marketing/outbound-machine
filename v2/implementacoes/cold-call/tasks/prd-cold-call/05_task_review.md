# Review: Task 5.0 - Publicação e validação de ponta a ponta

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14
**Arquivo da task**: 05_task.md
**Status**: MUDANÇAS SOLICITADAS

> Review adaptado (CLAUDE.md da feature, "Como testar"): o repositório não é TypeScript e não tem build nem runner. O objeto do review são os documentos e manifestos alterados pela tarefa (`plugins/outbound-campaigns/README.md`, `plugin.json`, `.claude-plugin/marketplace.json`, as partes de cold call do `v2/implementacoes/INDEX.md`, `cold-call/README.md`, `cold-call/CLAUDE.md`, `05_task.md`, `04_task.md`, `contexto-e-decisoes.md`, `techspec.md`) e a evidência da execução. Tudo conferido com `git status`/`git diff` na raiz (nada da tarefa está commitado; `HEAD` = `20be8f1`).
>
> **O que eu refiz, e como:** o banco `pbvjsixlqnuzcnqahbxu` foi lido **só por leitura** (`schema_migrations`, `pg_proc`, `pg_get_viewdef`, `cron.job`, grants, RLS, contagens das tabelas e da view). As duas edges publicadas foram baixadas pela CLI do Supabase (`functions download --use-api`) para uma pasta temporária e comparadas por md5. Os manifestos passaram por `claude plugin validate`. As rodadas da 5.5 foram reconferidas pelos scripts do executor (`confere_csv.py`, `confere_painel.py`) e por três scripts meus que só imprimem nomes de ferramenta, marcos do texto final, contagens e hashes. **Nenhuma linha de pessoa foi lida para este review nem copiada para ele**: a conferência do piloto foi feita por hash de e-mail e de telefone. Não gravei nada no banco, não chamei edge nem o Apollo, não rodei suíte.

## Resumo

A tarefa entregou o que prometia na parte mais difícil de provar: **o que está no repositório é o que está no ar**, e eu consegui refazer a prova inteira por leitura. As 13 migrações batem byte a byte com `schema_migrations` (as cinco da 1.0 com uma quebra de linha final a mais), os corpos das 8 funções são os da última migração de cada uma, `ob_engine_alerts()` tem o md5 da 4.0, o cron 74 tem o horário, o comando e os parâmetros descritos, e as duas edges publicadas são idênticas às cópias. O banco terminou limpo: `ob_cold_call_deliveries` com 0 linhas, a tabela de controle com as 72 linhas reais (65 `found`, 7 `not_found`), nenhuma linha `zz`, a view com 292 pessoas, todas `novo`. As sete rodadas também se sustentam: as três planilhas e os três painéis entregues batem com a impressão digital que o banco devolveu, as recusas não chamaram o banco depois da leitura e os registros foram feitos em duas chamadas (conferir, gravar), com 293/292/292 pessoas. O README do plugin diz bem os três limites que a tarefa exigia, e o registro é franco sobre o que ficou de fora (6 de 8 combinações, o Brasil vazio, o caminho do GitHub, a 5.6).

Peço mudanças por três pontos major. Nenhum exige desfazer nada no banco; são texto, inventário e limpeza:

1. **O aviso de não-ligar cobre zero números hoje, e o README diz que funciona.** `phone_dnc` está nulo nas 72 linhas de controle e nas 107 pessoas da fila com telefone. O README promete que "número que o Apollo marca como não ligar aparece com aviso", e o resumo da skill vai mostrar "0 com telefone em lista de não-ligar", que se lê como "nenhum está na lista". Nos EUA, celular é o ponto sensível (TechSpec).
2. **Sobrou cópia da lista com dado pessoal fora do banco, e o registro diz que foi apagada.** Seis arquivos entregues continuam nas pastas das rodadas e quatro cópias da resposta inteira do banco continuam no histórico das sessões de teste. As duas sessões que "não disseram nada" sobre o histórico na verdade o **apagaram sem avisar**.
3. **A 0.6.0 publica mais do que o `/cold-call`, e isso não está inventariado.** A árvore testada (e instalada no perfil limpo) inclui alterações não commitadas de outra feature em três arquivos de skill do plugin (a "copy fixa" de `conexoes/`).

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `plugins/outbound-campaigns/README.md` | ⚠️ Problemas | 1 major (M1), parte de M2, 1 minor (m6) |
| `plugins/outbound-campaigns/.claude-plugin/plugin.json` | ✅ OK | 0 — 0.6.0, `claude plugin validate` passa |
| `.claude-plugin/marketplace.json` | ✅ OK | 0 — `claude plugin validate` passa |
| `v2/implementacoes/INDEX.md` (só as partes de cold call) | ⚠️ Problemas | 1 minor (m7) |
| `cold-call/tasks/prd-cold-call/05_task.md` | ⚠️ Problemas | M2, M3, m2, m3, m4 |
| `cold-call/tasks/prd-cold-call/contexto-e-decisoes.md` | ⚠️ Problemas | parte de M1, m2 |
| `cold-call/tasks/prd-cold-call/techspec.md` | ⚠️ Problemas | parte de M1, m5 |
| `cold-call/README.md` | ⚠️ Problemas | m4, m9 |
| `cold-call/CLAUDE.md` | ⚠️ Problemas | m2, m9 |
| `cold-call/tasks/prd-cold-call/04_task.md` (checkbox E2E) | ✅ OK | 0 — as 2 pessoas do piloto saíram com o telefone do banco nas planilhas R1 e R4 (conferido por hash) |
| `cold-call/tasks/prd-cold-call/tasks.md` | ⚠️ Problemas | m3 (o registro diz que foi atualizado; não foi) |
| `v2/README.md` (mapa de documentos; fora da lista da tarefa, mesma leva sem commit) | ⚠️ Problemas | m1 |
| Banco (estado final) | ✅ OK | 0 |
| Evidência das rodadas (scratchpad `e2e/`, `inst/`, histórico das sessões aninhadas) | ⚠️ Problemas | M2 |

## Requisitos da tarefa, um a um

### Bloco `<requirements>`

| Requisito | Situação | Evidência |
|---|---|---|
| Depende das tarefas 2.0, 3.0 e 4.0 concluídas | Atende | As três estão marcadas em `tasks.md` |
| O plugin sobe de 0.5.0 para 0.6.0 | Atende | `plugin.json` 0.6.0; `claude plugin validate` passa no plugin e no marketplace (CLI 2.1.296) |
| README diz os limites sem rodeio: "antigo" ≠ "já ligado"; HubSpot cobre pouco; dado pessoal, nunca por link público | Atende nos três; **falta um quarto do mesmo tipo** | `README.md:80-90`. O limite do não-ligar (M1) e o da cópia no histórico (M2) não aparecem |
| Cópias em `cold-call/` iguais ao implantado | Atende | Refeito — ver "Destaques" |
| Nenhum dado de teste fica no banco | Atende | `ob_cold_call_deliveries` = 0; controle = 72 (65/7), nenhuma linha `zz`; `ob_cold_call_enrich_runs` = 2, ambas `dry_run` |
| Não commitar | Atende | `git status`: tudo da tarefa fora de commit |

### Subtarefas

| Subtarefa | Situação | Observação |
|---|---|---|
| 5.1 README do plugin | Atende, com M1 | Números e comandos conferidos (faixas, 19 colunas, abas, filtros, `[br\|us]`, as 6 skills de tarefa que carregam a base, instalação em um passo — a flag `--marketplace` do `/plugin install` entrou na 2.1.275, conferido no changelog local) |
| 5.2 `plugin.json` e catálogo | Atende | |
| 5.3 `INDEX.md` | Atende, com m7 | Linha da feature, estado do plugin, cron, migrações, edges e segredo corretos |
| 5.4 cópias × implantado | Atende | Refeito por leitura |
| 5.5 rodada completa | Atende com a ressalva declarada | 6 de 8 combinações, todos os pares; Brasil só com a mensagem de vazio. Reconferido |
| 5.6 conferência do dono | `[~]` correto | A pendência não chegou ao `contexto-e-decisoes.md`, ao `tasks.md` nem aos "próximos passos" do `CLAUDE.md` (m2). Há fatos novos para levar a ela (m8) |
| 5.7 plano atualizado | Atende em parte | Faltou o risco do não-ligar (M1) e há riscos desatualizados (m5) |
| 5.8 limpeza | Atende no banco | Fora do banco, ver M2 |

### Critérios de sucesso

| Critério | Situação |
|---|---|
| Alguém do time instala pelo marketplace e roda `/cold-call` sem ajuda | **Pendente** (declarado: só depois do commit) |
| Totais do resumo, CSV, painel e view iguais em cada combinação | Atende nas 6 combinações rodadas e no Brasil vazio |
| Recusar não grava; aceitar grava só o lote entregue | Atende: R1, R4 e R6 sem nenhuma chamada ao banco depois da leitura; R2, R3 e R5 com duas chamadas (`dry_run` verdadeiro, depois falso) e 293/292/292 gravadas |
| Cópias sem diferença | Atende |
| O dono confirma que a lista serve | **Pendente** |
| Zero linhas de teste no banco | Atende |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

#### M1 — O aviso de não-ligar não cobre nenhum número da lista de hoje, e o README e o registro dão a entender que cobre

**Onde:** `plugins/outbound-campaigns/README.md:67-69` ("Número que o Apollo marca como 'não ligar' (DNC) aparece com aviso"); `contexto-e-decisoes.md:137` ("nenhum de bloqueio, de não-ligar ou de mercado a confirmar"); `05_task.md:146` (o aviso de não-ligar "continua sem caso real na fila"); `techspec.md`, "Riscos conhecidos" (nada sobre isso).

**Evidência (contagens, por leitura):**

| | Valor |
|---|---|
| `ob_cold_call_phone_enrich.phone_dnc` | nulo nas **72** linhas |
| Pessoas da fila com telefone | 107 |
| … com `phone_dnc` nulo | **107** (verdadeiro: 0; falso: 0) |

A coluna nasceu na `017` (14:58 UTC). O piloto (14:17) e o lote (14:23) rodaram antes: a marca do Apollo desses números foi usada na escolha (`013`) e descartada. Os demais telefones vieram de `people.phones`, de outra origem, e nunca vão ter a marca. O `cold-call/README.md:207` sabe disso ("Hoje 0 pessoas têm a marca"); o README do time, não.

**Cenário:** o comercial dos EUA abre a planilha, vê "0 com telefone em lista de não-ligar" no resumo e nenhuma nota na coluna `atencao`, e liga para um celular que o Apollo marcou como DNC no lote de 14/10. A decisão D32 do dono ("mostrar a marca") está valendo para **zero** números hoje, e o primeiro número que pode trazer a marca é o da execução de 15/10. É o mesmo tipo de limite que a tarefa exigiu para o HubSpot: ausência de aviso não quer dizer que está liberado.

**Correção sugerida:**

1. No README, junto dos limites (é texto, pode entrar já):

```markdown
> - **O aviso de "não ligar" só vale para números buscados a partir de 15/10/2026.** Os números que já
>   estavam na base e os do primeiro lote (14/10) não passaram por essa conferência: **número sem aviso não
>   quer dizer liberado**. Nos EUA, celular é o ponto sensível.
```

2. Corrigir o `contexto-e-decisoes.md:137` para "nenhum número com a conferência de não-ligar (0 de 108)" e registrar o risco na TechSpec.
3. Levar ao dono, na 5.6, a decisão sobre o resto: aceitar até os números novos substituírem os antigos, buscar de novo os ~45 números do lote (gasta crédito) ou fazer o resumo contar quem tem telefone **sem** a conferência. A skill fica fora desta tarefa, mas a mudança é pequena:

```sql
-- receitas-cold-call.md §1, CTE tot (e uma chave nova no resumo)
count(*) filter (where phone is not null and phone_dnc is null) as tel_sem_conferencia_nao_ligar
```

#### M2 — Sobrou cópia da lista com dado pessoal fora do banco; o registro diz que foi apagada e descreve errado o que as sessões fizeram

**Onde:** `05_task.md:132` ("As cópias da lista nas pastas temporárias destes testes foram apagadas"); `05_task.md:136` e `contexto-e-decisoes.md:143` (achado 1: "duas não disseram nada"); `plugins/outbound-campaigns/README.md:86-87` (não diz que existe essa cópia).

**Evidência (só contagens e nomes de arquivo):**

| Onde | O que sobrou |
|---|---|
| `scratchpad/e2e/r1-geral` … `r6-geral` (as pastas de trabalho das rodadas) | 3 planilhas e 3 painéis entregues, 293 pessoas cada |
| `~/.claude/projects/…-scratchpad-e2e-r2-us`, `-r4-us`, `-r5-us`, `-r6-geral` → `<sessão>/tool-results/*.txt` | **4 cópias da resposta inteira do banco**, 292 e-mails distintos em cada |
| `~/.claude/projects/…-scratchpad-e2e-r1` … `r7` | 7 transcrições das sessões aninhadas |
| `scratchpad/e2e/log-r*t*.jsonl` | 18 logs das rodadas (o próprio executor os trata como sensíveis) |
| `~/.claude/projects/…skill-cold-caller…` (tarefas 2.0/3.0, fora do escopo) | mais 4 arquivos com a lista |

O comando de limpeza da R1 passou o caminho do `tool-results` ao script de limpeza dela, e o da R3 terminou com `rm -f … "$R"`, sendo `R` o caminho do `tool-results`. Por isso as pastas da R1 e da R3 não têm mais o arquivo. **As duas sessões que "não disseram nada" apagaram a cópia do histórico do Claude Code sem avisar quem operava.** A distribuição real é: duas apagaram em silêncio, duas ofereceram apagar, uma só avisou, uma tentou e foi barrada pela permissão. O comportamento varia de um jeito que importa para a decisão do dono: o texto da skill ("apague da sua área temporária") é ambíguo a ponto de o modelo às vezes mexer no histórico do Claude Code por conta própria.

Nada disso saiu da máquina. Mas é dado pessoal real, sem finalidade depois do review, numa feature cuja trava 3 existe para isso, e o registro afirma o contrário.

**Correção sugerida:**

1. Corrigir o registro: dizer o que foi apagado (as cópias de apoio de cada sessão) e listar o que ficou, com os caminhos acima.
2. Corrigir o achado 1 (05_task e contexto, item 18) com a distribuição real, incluindo as duas exclusões silenciosas.
3. Depois de fechado este review, apagar `scratchpad/e2e/r1-geral`…`r6-geral`, as 4 cópias em `tool-results` e as 7 pastas de sessão aninhada, **com o "sim" do dono** (são pastas do histórico do Claude Code). Atenção: os caminhos passam de 260 caracteres. Python sem o prefixo `\\?\` não os abre (achado 3, reproduzido neste review).
4. No README, enquanto o dono não decide o item 18, dizer o fato:

```markdown
> - **Fica uma cópia da lista nesta máquina:** a resposta do banco é grande e o Claude Code a guarda no
>   histórico da sessão (`~/.claude/projects/…/tool-results/`). Ela não sai do computador, mas tem telefone
>   e e-mail. Quem cuida da instalação sabe apagar.
```

#### M3 — O que a 0.6.0 publica além do `/cold-call` não está inventariado

**Onde:** `05_task.md:137` (achado 2 só cita a 0.5.0); `05_task.md:3` ("arquivos prontos"); `contexto-e-decisoes.md:175`.

**Evidência (`git diff --stat`):** além dos arquivos desta tarefa, a árvore do plugin tem alterações não commitadas que não são do cold call:

| Arquivo | Linhas | Origem |
|---|---|---|
| `skills/criar-campanha-outbound/SKILL.md` | +17 | "copy fixa" (`ob_copy_fixa_status`, migração de 14/10 14:52 UTC), tarefas 07–09 de `conexoes/` |
| `skills/motor-outbound-base/references/contrato-motor.md` | +49 | idem |
| `skills/motor-outbound-base/references/sql-receitas.md` | +28 | idem |

Também estão fora de commit, na mesma leva: as linhas de `conexoes` no `INDEX.md`, no `v2/README.md` e no `CREDENCIAIS.md`; `v2/ANALISE-comparativa-lemlist.md`; e `.claude/launch.json`, que a 5.0 regravou às 13:18 (ver m10).

As sete rodadas e a instalação limpa usaram **essa** árvore: os 31 arquivos instalados no perfil isolado são idênticos por md5 aos da pasta de trabalho, incluindo os três acima. O commit cai num de dois casos: (a) commitar tudo publica para o time, sob uma versão descrita só como `/cold-call`, uma trava nova em `criar-campanha-outbound` ("não ative se `bloqueia > 0`") que não passou por este review; (b) commitar só o cold call publica uma 0.6.0 que não é a árvore testada.

**Correção sugerida:** acrescentar ao 05_task (e ao item 18 do contexto) um inventário de commit em quatro grupos: cold call (os arquivos desta lista e `cold-call/` inteira); 0.5.0 (a branch); copy fixa (decidir se entra na 0.6.0 — se entrar, citar no `plugin.json`/README; se não, `git stash`/branch própria antes de commitar); documentos de outras features. E sugerir `git add -- <lista>` em vez de `git add -A`.

### 🟢 Problemas Minor

#### m1 — O mapa de documentos diz que a feature não tem cron nem edge

`v2/README.md:40`: "No banco desde 13/10 (uma view, duas tabelas, uma função, uma RPC; **sem cron e sem edge**)". Desde a 4.0 são três tabelas, oito funções, duas edges e um cron que gasta crédito do Apollo sozinho. A linha foi escrita em 14/10 às 12:33, na mudança de pasta (D33), e vai no mesmo commit. O `INDEX.md`, que é a porta de entrada, está certo. Trocar por: "view, três tabelas, oito funções, duas edges e o cron diário `ob_cold_call_enrich_daily` (gasta crédito do Apollo)".

#### m2 — A 5.6 pendente só está dita sem rodeio no próprio 05_task

O 05_task é claro (cabeçalho, `[~]`, primeiro item de "O que não foi feito"). Fora dele:

- `contexto-e-decisoes.md:175`, o item 18 (o handoff): lista os "abertos" sem a 5.6;
- `cold-call/CLAUDE.md:62-67`: "As cinco tarefas do plano estão executadas", e os "próximos passos, todos do dono" põem o commit primeiro e não citam a 5.6;
- `tasks.md`: 5.0 sem nota (ver m3).

O cabeçalho do 05_task também diz "falta **só** a resposta do dono na 5.6". Também faltam o teste de integração pelo GitHub (`[~]`), o critério "alguém do time instala sem ajuda" e a primeira execução agendada (15/10). Sugestão: "falta: a resposta do dono na 5.6 e a instalação pelo GitHub depois do merge".

#### m3 — `tasks.md` não foi atualizado, mas o registro diz que foi

`05_task.md:75` lista `tasks.md` entre os atualizados. O arquivo é das 12:12 (antes da documentação da 5.0) e a linha da 5.0 continua `[ ]` sem nota, enquanto a 4.0 tem a dela. Deixar `[ ]` está certo, com a 5.6 em aberto. Falta a nota, por exemplo: *"(14/10/2026; falta a conferência do dono, 5.6, e a instalação pelo GitHub depois do merge)"*.

#### m4 — A prova da view não é refazível como está escrita

`05_task.md:87` e `cold-call/README.md:263` dão `bb07c3bd…` como o `pg_get_viewdef` da view e mandam refazer pela consulta "descrita no 05_task". O `md5(pg_get_viewdef('public.ob_cold_call_queue'::regclass))` padrão dá `2593d7d5…`. O `bb07c3bd…` só sai com `pg_get_viewdef(…, true)`, a forma "bonita". Conferi que o valor vivo é esse, mas quem refizer pela forma padrão vai achar que a view divergiu. Escrever a chamada exata.

#### m5 — Riscos da TechSpec desatualizados

- `techspec.md:194`: "Exclusão por resposta é por matrícula … **Zero casos hoje**". O `contexto-e-decisoes.md`, item 10, diz "**Um caso hoje**".
- `techspec.md:195`: "~7 pessoas com mercado ambíguo". Hoje são 0.
- `techspec.md:189`: "1 aviso em 293 pessoas". O único aviso de HubSpot da lista é de **um contato com domínio da própria Luby** (achado da 3.0). Para prospects, a nota cobre zero, o que reforça o limite do README.
- `techspec.md:222`: "a criar: `v2/implementacoes/cold-call/`" (existe).

#### m6 — Duas frases do README que um leitor atento entende errado

- `README.md:57-58`: "clique e aceite no LinkedIn". Lê-se como se os dois fossem do LinkedIn. O clique é em link do **e-mail**, com o mesmo filtro de robô da abertura (régua §2). E "aberturas automáticas dos filtros de segurança" deixa de fora as da Apple (`Mozilla/5.0`). Sugestão: "abertura e clique de e-mail que não foram de robô (programas de segurança e a proteção de privacidade da Apple ficam de fora) e aceite de convite no LinkedIn (só conta junto com uma abertura de verdade)".
- `README.md:62`: "quem respondeu também não, **pela campanha em que respondeu**". A exclusão é por matrícula (registro de lead). A mesma pessoa com outro registro de lead pode aparecer mesmo tendo respondido na mesma campanha (caso achado na 1.0, contexto §3). Sugestão: "pelo registro em que respondeu".

#### m7 — Uma linha em branco no `INDEX.md` quebra a tabela de edges logo depois das linhas do cold call

`INDEX.md:341` (linha em branco entre `ob-cold-call-phone-webhook` e `ob-probe-conexoes`): a linha da sonda fica fora da tabela e aparece como texto cru. Pelo `git diff`, não dá para saber se a linha em branco veio da 5.0 ou da feature `conexoes`. Mas ela fica colada às linhas que a 5.0 inseriu, e as duas vão no mesmo commit. De passagem, para quem for commitar: `ob-probe-conexoes` **não existe mais** no projeto (`list_edge_functions`), e o `INDEX.md` ainda a dá como "sonda viva".

#### m8 — Fatos que a 5.6 precisa ter na frente e que o registro não traz

O registro diz "resumo e topo apresentados ao dono", mas não diz o que foi mostrado. Três fatos da lista de hoje mudam a leitura de "a lista serve para o comercial":

- **10 das 107 pessoas com telefone dividem 3 números**, cada número dentro de uma só empresa (3, 4 e 3 pessoas). Provavelmente é o número geral da empresa, e a lista não sinaliza isso.
- **Um contato interno da Luby está na lista** (faixa `aquecer`, com telefone). É também o único aviso de HubSpot.
- O aviso de não-ligar cobre zero números (M1).

Levar os três na pergunta da 5.6, com os números.

#### m9 — Trechos desatualizados nos arquivos que a 5.0 editou

- `cold-call/CLAUDE.md:22-30`: "Estado no banco (conferido em 2026-10-13)" lista só os objetos da 1.0.
- `cold-call/CLAUDE.md:139`: "522 a 570 ms … sobre a `006`". A view vigente é a da `018`, e a 4.0 mediu de ~1 s a ~13 s sob carga (contexto §3, 4.0).
- `cold-call/README.md:222`: a pendência 1, já resolvida (D31), ainda diz "Até lá, o alerta de 48 h abre em ~16/10 e fecha sozinho em ~21/10" e "as 4 ficam pendentes". As 4 foram fechadas como `not_found` e o alerta não abre por elas.
- Fora da lista da tarefa, no mesmo plugin: `plugins/CLAUDE.md:15-25` mostra o `plugin.json` "versão 0.3.0" e uma árvore sem `engajamento/` e `lista-cold-call/`. A descrição da `motor-outbound-base` cita 4 das 6 skills que a carregam (faltam `bloqueio-empresas` e `lista-cold-call`).

#### m10 — `.claude/launch.json` não está no registro

O arquivo (não rastreado) foi regravado às 13:18 de 14/10, depois do teste no navegador, e hoje serve `03_testes/`, só com dados fictícios. O registro diz que a configuração provisória foi "removida depois". Na prática, ela foi devolvida ao estado anterior. Não tem dado pessoal. Falta decidir se entra no commit ou no `.gitignore` (ver M3).

## ✅ Destaques Positivos

- **A prova da 5.4 se sustenta, e eu a refiz do zero.** md5 do arquivo bruto = md5 de `statements[1]` nas migrações `007`–`018`; nas `001`–`004` e `006`, igual depois de tirar a quebra de linha final. O md5 "sem espaços" do README confere nas 13. Os corpos das 8 funções, extraídos da última migração de cada uma, batem com o `prosrc` vivo. `ob_engine_alerts()` = `e3d4dba6…`. Cron 74 com `17 13 * * 1-5`, md5 do comando `f69c7271…`, `dry_run: false`, `limit: 50`, `max_credits: 450` e o segredo lido do Vault, sem execução até agora. Edges baixadas pela CLI: webhook v1 `c02b07e8…` e disparo v3 `343d0b09…`, idênticas às cópias, `verify_jwt=false`. Execução das funções só para `postgres`/`service_role`; RLS sem policies nas três tabelas; `ob_cold_call_deliveries` só `select, insert`.
- **As rodadas são reais e conferíveis por quem não pode ver os dados.** Os scripts de conferência imprimem só contagens e hashes, e rodaram aqui: BOM, LF, cabeçalho do contrato, 19 campos, ordem, faixa coerente, janelas aninhadas, datas, 0 apóstrofo, 108 telefones e md5 = banco nas três planilhas. Molde do modelo intacto, md5 = banco e nada carregado de fora nos três painéis. Bônus de determinismo: os painéis da R3 e da R6 são **idênticos byte a byte**, e as planilhas da R4 e da R5 também.
- **O fluxo se comportou como a skill manda, em todas as rodadas:** uma leitura só; os dois avisos fixos nas seis gerações; pergunta de formato pulada quando o pedido já dizia; nome perguntado quando o "sim" veio sem ele; registro em duas chamadas; `FORA-DA-FILA` no caso real de alguém que saiu da fila entre 13:08 e 13:15; mensagem de mercado vazio no Brasil, sem arquivo e sem pergunta de registro.
- **O E2E pendente da 4.0 fechou de verdade:** as duas pessoas do piloto estão na faixa `ligar` e saíram com o telefone do banco nas planilhas (por hash).
- **README do plugin escrito para o time:** os limites estão no corpo do texto, não num rodapé, com a consequência de cada leitura errada, e "registrar uma lista que não chegou ao comercial marca todo mundo como antigo" está dito. A instalação em um passo está correta e com a versão mínima certa.
- **Registro franco:** 6 de 8 combinações (e quais ficaram de fora), o Brasil vazio, o GitHub não testado, o custo medido (US$ 2,3 por geração com registro; conferi que o `total_cost_usd` dos logs é acumulado por sessão), o achado do histórico levado ao dono em vez de "resolvido" por conta própria, e a publicação amarrada à 0.5.0.
- **Instalação limpa num perfil isolado, sem credencial real:** o `.credentials.json` do perfil tem só a forma do OAuth do MCP, com o token vazio. A árvore instalada é idêntica por md5 à de trabalho.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Convenções do `outbound_machine/CLAUDE.md` (MCP no projeto certo, só leitura fora da RPC da skill, espelho = publicado, não commitar) | ✅ |
| Regra de UX (`como-falar-com-usuario.md`) no README: limites e decisões à vista, sem jargão no que o time lê | ⚠️ (M1: falta um limite; m6: duas frases ambíguas) |
| Privacidade/LGPD (trava 3, item 6 do contexto) | ⚠️ (M2) |
| Manifestos do plugin e do marketplace | ✅ (`claude plugin validate`) |
| Coerência entre documentos da feature | ⚠️ (m2, m3, m5, m9) |
| Prontidão para publicar (o que vai no commit) | ⚠️ (M3) |
| Testes (E2E da TechSpec, conferências da 5.4) | ✅ — com as ressalvas declaradas pelo próprio registro |
| REST/HTTP, Logging, React, TypeScript | Não se aplica (nada implantado nesta tarefa) |

## Recomendações

1. **M1** — acrescentar o limite do não-ligar ao README e corrigir o contexto e a TechSpec **antes do commit**; levar ao dono, na 5.6, a escolha entre aceitar, buscar de novo o lote de 14/10 ou fazer o resumo contar quem não foi conferido.
2. **M2** — corrigir a frase da limpeza e a distribuição do achado 1; depois deste review, apagar as cópias listadas (com o "sim" do dono); dizer no README que existe a cópia no histórico até o dono decidir o item 18.
3. **M3** — escrever o inventário do commit e decidir o destino da "copy fixa" antes de qualquer `git add`.
4. **m8** — levar à 5.6 os três fatos: números compartilhados, contato interno, não-ligar zerado.
5. **m1, m2, m3** — alinhar `v2/README.md`, o item 18 do contexto, os "próximos passos" do `CLAUDE.md` e a nota da 5.0 em `tasks.md`.
6. Os demais minors (m4–m7, m9, m10) no mesmo passe de texto.

## Veredito

**MUDANÇAS SOLICITADAS**, no sentido de "aprovado com ressalvas que precisam ser fechadas antes do commit", não de "reprovado". O que está no banco e nas edges está certo, protegido e igual ao repositório. Isso foi provado de novo, por leitura, neste review. A validação de ponta a ponta é real e conferível sem expor ninguém. O que falta é o texto e a higiene que cercam a publicação: um limite de segurança que o README omite e cujo aviso hoje cobre zero números (M1), cópias de dado pessoal que o registro dá como apagadas (M2), e um commit que levaria para o time uma mudança de outra feature sem que ninguém tenha decidido isso (M3). Tudo se resolve em texto, inventário e limpeza. Depois disso, e com a resposta do dono na 5.6, a tarefa fecha.

## O que não foi verificado

- As conferências do painel no navegador (contraste 6,27/6,66, ordem do Tab, 375 px, "Copiar"): não ficou artefato e eu não refiz.
- A view não foi recriada como cópia temporária (seria escrita). Conferi que o `pg_get_viewdef(…, true)` vivo dá o `bb07c3bd…` registrado, que a última coluna é `phone_dnc` e que `security_invoker=true`.
- O que exatamente foi mostrado ao dono na 5.6: não há registro.
- O conteúdo dos 18 logs e das 7 transcrições: só contei e-mails, sem ler texto. A contagem achou zero nos logs, que mesmo assim têm trechos de comando e caminhos.
- O `/plugin install … --marketplace` dentro de uma sessão: conferi a flag no changelog (2.1.275) e no `claude plugin install --help`, não rodei.
- Não rodei suítes, não chamei edges nem o Apollo, e não li nenhum telefone, e-mail ou segredo.

## Tratamento do review (14/10/2026)

Feito na mesma sessão. Nada no banco precisou mudar; duas correções foram na skill (validadas numa rodada real nova, a R8) e o resto em documentação. Detalhe, item a item, na seção "Tratamento do review" do [`05_task.md`](05_task.md).

| Achado | Tratamento | Prova |
|---|---|---|
| **M1** aviso de não-ligar sem cobertura | `mensagens-cold-call.md`: regra nova no `RESUMO` — logo abaixo da linha de ponto de atenção, sempre a frase "a marca de não-ligar só existe para os números trazidos pela busca automática desde 14/10/2026: telefone sem esse aviso não quer dizer liberado". README do plugin e TechSpec (riscos) dizem o mesmo. | R8: a frase saiu no resumo; 0 dos 107 telefones da fila tem a marca (contagem no banco) |
| **M2** cópias que sobraram | Apagados: os arquivos entregues pelas rodadas, os registros delas, e o histórico e as áreas temporárias das 8 sessões de teste (com as 5 cópias da resposta do banco). Skill: passo 9 + bloco novo `COPIA-NO-HISTORICO` — não apagar, não tentar, não pedir; avisar onde está. README do plugin avisa que a cópia existe. O registro do `05_task.md` diz o que de fato foi apagado. | R8: aviso com o caminho, nenhuma tentativa de apagar, a cópia ficou; busca por e-mail na área temporária sem dado de lead |
| **M3** o que a 0.6.0 publica além do `/cold-call` | Inventário em `05_task.md` ("O que vai junto num commit"): cold call × copy fixa (`criar-campanha-outbound/SKILL.md`, `sql-receitas.md`, `contrato-motor.md`, de outra frente) × conexões × local. A skill de cold call não lê nenhum dos três. Decisão do dono. | `git diff --stat` |
| m1 | `v2/README.md`: edges, cron que gasta crédito e plugin 0.6.0 | — |
| m2 | 5.6 e instalação pelo GitHub no item 18 do contexto, no `CLAUDE.md` da feature e no status do `05_task.md` | — |
| m3 | `tasks.md`: 5.0 marcada, com as pendências do dono | — |
| m4 | trecho exato (caracteres 914 a 12.874 da `018`) e `pretty = true` na tabela da 5.4 | refeito: `bb07c3bd` = `bb07c3bd` com `pretty`, `2593d7d5` = `2593d7d5` sem |
| m5 | TechSpec: caso de resposta por outro registro, mercado ambíguo 0, aviso de HubSpot de contato interno, pasta não é mais "a criar"; riscos novos de não-ligar e do que a lista mostra | — |
| m6 | README: "clique em link do e-mail"; exclusão por resposta vale para o registro em que ela aconteceu | — |
| m7 | linha em branco da frente de conexões no `INDEX.md`: não mexi; está no inventário | — |
| m8 | achado 6 do `05_task.md` e TechSpec; os três fatos vão na pergunta da 5.6 | 3 números em 10 pessoas, 1 empresa por número; 1 contato interno (contagens no banco) |
| m9 | `CLAUDE.md` da feature (data; desempenho sob carga), `README.md` da feature (pendência resolvida), `plugins/CLAUDE.md` (0.6.0, árvore), descrição da `motor-outbound-base` (as 6 skills) | — |
| m10 | `launch.json` no inventário (local, voltou ao conteúdo de antes) | — |

**Status depois do tratamento:** aprovado com as pendências que são do dono — a resposta da 5.6, o commit (com a decisão do inventário) e, depois do merge, a instalação pelo GitHub.

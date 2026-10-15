# Tarefa 5.0: Publicação e validação de ponta a ponta

**Status:** executada em 14/10/2026, review tratado ([`05_task_review.md`](05_task_review.md)). A 5.6 foi aprovada pelo dono em 14/10 e a 0.6.0 publicada no mesmo dia (PR #12, junto com a 0.5.0). Fica a instalação pelo GitHub com uma geração. Registro no fim deste arquivo.

## Visão geral

Publicar a skill para o time e provar que tudo funciona junto: versão nova do plugin, documentação, cópias fiéis do que foi implantado e uma rodada completa nos dois mercados e nos dois formatos, conferida com o dono.

Fecha os objetivos O1, O2, O4 e O5 do [PRD](prd.md).

<skills>
### Conformidade com skills

A pasta `.claude/skills` não existe neste repositório. Skills do ambiente que se aplicam:

- `crafting-effective-readmes` — atualização do README do plugin.
- `outbound-campaigns:motor-outbound-base` — padrão de documentação do plugin.
</skills>

<requirements>
- Depende das tarefas 2.0, 3.0 e 4.0 concluídas.
- O plugin sobe de 0.5.0 para 0.6.0.
- O README diz os limites sem rodeio: "antigo" não é "já ligado"; a nota de HubSpot cobre pouco; a lista tem dado pessoal e não vai por link público.
- As cópias em `v2/implementacoes/cold-call/` são iguais ao que está implantado.
- Nenhum dado de teste fica no banco.
- Não commitar: os arquivos ficam prontos para o dono.
</requirements>

## Subtarefas

- [x] 5.1 README do plugin: comando, skill, o que faz, limites e pré-requisitos.
- [x] 5.2 `plugin.json`: versão 0.6.0, descrição e palavras-chave. *(E a descrição do plugin no `marketplace.json` da raiz, que listava o que ele faz.)*
- [x] 5.3 `v2/implementacoes/INDEX.md`: registrar a feature, as migrations, as edges e o cron.
- [x] 5.4 Conferir cada cópia contra o implantado (view, RPCs, edges, agendamento).
- [x] 5.5 Rodada completa: geral, BR e US; CSV e painel; registro aceito e recusado. *(Sete rodadas, mais uma depois do review, cobrindo os pares da matriz — 6 das 8 combinações de geral/EUA × formato × registro — e o Brasil, que está vazio.)*
- [x] 5.6 Conferência de negócio com o dono: o resumo bate e o topo da lista faz sentido. *(Resumo e topo apresentados ao dono em 14/10. Ele pediu para ver a lista inteira: gerada pela skill às 14:41 — 291 pessoas — e, depois da `019` e da `020`, de novo às 18:19 — 290 pessoas, planilha na raiz do repo, ignorada pelo git, md5 do conteúdo `ac9a1e16…` = o que o banco devolveu à skill, **não registrada**. **Aprovada pelo dono em 14/10.** Sobre a cópia no histórico, o dono não teve preferência: fica "avisar e não mexer".)*
- [x] 5.7 Atualizar no plano o que a implementação revelou: fatos do piloto em `contexto-e-decisoes.md` e riscos resolvidos ou novos na TechSpec.
- [x] 5.8 Remover os dados de teste: lotes de teste em `ob_cold_call_deliveries` e linhas de teste na tabela de controle.

## Detalhes de implementação

Ver na [TechSpec](techspec.md):

- "Abordagem de testes › Testes E2E" — o que a rodada completa confere.
- "Sequenciamento do desenvolvimento" passo 8 — o que entra na documentação.
- "Riscos conhecidos" — os limites que o README precisa dizer.
- "Arquivos relevantes e dependentes" — onde cada coisa mora.

O formato do README e do índice segue o que já existe no `outbound_machine`.

## Critérios de sucesso

- Alguém do time instala ou atualiza o plugin pelo marketplace e roda `/cold-call` sem ajuda.
- Na rodada completa, os totais do resumo, do CSV, do painel e da view são iguais em cada combinação.
- Recusar o registro não grava nada; aceitar grava só o lote entregue.
- As cópias no repo não têm diferença em relação ao implantado.
- O dono confirma que a lista serve para o comercial.
- Zero linhas de teste no banco ao final.

## Testes da tarefa

- [x] Testes unitários — conferências de consistência:
  - cada cópia igual ao implantado;
  - `plugin.json` válido e na versão 0.6.0;
  - README sem número ou comando que não corresponda ao que foi entregue.
- [~] Testes de integração — instalação limpa pelo marketplace, em outra máquina ou perfil, seguida de uma geração. *(Instalação limpa num perfil isolado, pelo marketplace da raiz do repo: 0.6.0, com `/cold-call` e `lista-cold-call`. **O caminho do GitHub só existe depois do commit**, e o perfil limpo precisa de login para gerar — as gerações foram feitas com a mesma árvore, idêntica por md5. Falta: alguém do time, depois do merge, rodar `/plugin marketplace update` e um `/cold-call us`.)*
- [x] Testes E2E — a matriz da subtarefa 5.5 (três recortes de mercado × dois formatos × registro aceito e recusado), mais a conferência do painel nos dois temas e por teclado. Playwright não se aplica a esta skill (CLAUDE.md §3). *(Pares da matriz, não as 8 combinações; o Brasil está vazio e por isso só exercita a mensagem de mercado vazio.)*

## Arquivos relevantes

- [techspec.md](techspec.md), [prd.md](prd.md), [contexto-e-decisoes.md](contexto-e-decisoes.md)
- `outbound_machine/plugins/outbound-campaigns/README.md` e `.claude-plugin/plugin.json` — alterados
- `outbound_machine/.claude-plugin/marketplace.json` — alterado (descrição do plugin no catálogo)
- `outbound_machine/v2/implementacoes/INDEX.md` — alterado (mapa de features, estado do plugin, cron, migrações, edges, segredo)
- `outbound_machine/v2/implementacoes/cold-call/` — conferido; `README.md`, `CLAUDE.md`, `contexto-e-decisoes.md`, `techspec.md` e `tasks.md` atualizados
- [`CLAUDE.md`](../../CLAUDE.md) da feature (`cold-call/`) — "próximo passo" atualizado

## Registro da execução (14/10/2026)

Nada foi implantado nesta tarefa: o banco só foi lido, a não ser pelos lotes de teste do registro de entrega, gravados pela própria skill e removidos no fim. Nenhuma linha de pessoa real foi copiada para este repositório — só contagens e impressões digitais.

### 5.4 — o repositório contra o que está no ar

| O quê | Como foi conferido | Resultado |
|---|---|---|
| 13 migrações (`001`–`004`, `006`, `007`, `010`, `012`–`015`, `017`, `018`) | md5 do arquivo × md5 de `supabase_migrations.schema_migrations.statements` (cada migração é um statement só) | **idênticas byte a byte**; as cinco da tarefa 1.0 têm uma quebra de linha final a mais no arquivo. O md5 sem espaços do `README.md` também confere. Nenhuma migração depois da `018` |
| View `ob_cold_call_queue` | o trecho da view, tirado do texto aplicado da `018` (caracteres 914 a 12.874 do `statements[1]`), recriado como view temporária num bloco que termina em exceção (tudo desfeito); `pg_get_viewdef(…, true)` das duas comparado pelo próprio Postgres | **iguais** (`bb07c3bd…` com `pretty = true`; sem o segundo argumento o md5 é outro, `2593d7d5…`, igual nas duas também); `security_invoker=true` |
| 8 funções (`ob_clean_phone`, `ob_cold_call_*`) | md5 do `prosrc` vivo × md5 do corpo da última migração que define cada uma; atributos (`security definer`, volatilidade, `search_path`, `statement_timeout`) e quem executa | **iguais**; execução só para `postgres` e `service_role` |
| `ob_engine_alerts()` | md5 do corpo | `e3d4dba6…`, o registrado na 4.0 |
| Cron `ob_cold_call_enrich_daily` | horário e md5 do comando × `015` | **iguais** (`17 13 * * 1-5`, `f69c7271…`), ativo, jobid 74, nenhuma execução ainda (a primeira é 15/10) |
| Edges | arquivo publicado, baixado pela CLI do Supabase, × cópia do repo | **iguais**: `ob-cold-call-phone-webhook` v1 `c02b07e8…`, `ob-cold-call-enrich` v3 `343d0b09…`; as duas `verify_jwt=false` |
| Permissões das tabelas | `role_table_grants` e RLS | como o `README.md` diz: `ob_cold_call_deliveries` só `select, insert` para `service_role`; RLS ligada sem policies nas três tabelas |

### 5.1 a 5.3 — documentação

- **README do plugin:** linha do `/cold-call` na tabela, seção "Sobre a lista de ligação" com os limites sem rodeio ("antigo" não é "já ligado"; o aviso de HubSpot cobre pouco; dado pessoal, nunca por link público; aviso não tira ninguém da lista; não busca telefone nem registra ligação), pré-requisitos (conexão com escrita para registrar; PowerShell ou Python para a conferência), estrutura e instalação em um passo. Cada número e comando conferido contra o entregue (faixas da régua, 19 colunas, Top 50, separador e datas, `[br|us]`, as 6 skills de tarefa que carregam a base).
- **`plugin.json` 0.6.0** e descrição do catálogo: `claude plugin validate` passa no plugin e no marketplace. Pela documentação do Claude Code, é a mudança da `version` que faz o time receber os arquivos novos.
- **`INDEX.md`:** a linha da feature (sem o aviso antigo de "sem commit", agora com a 0.6.0), o estado do plugin, o cron no bloco de crons ativos, o parágrafo das 13 migrações com a prova da 5.4, as duas edges e o segredo `OB_COLD_CALL_WEBHOOK_TOKEN`.

### 5.5 — rodadas reais

Plugin carregado da pasta (`claude -p --plugin-dir`), cada rodada numa pasta temporária fora do repo, contra o banco `pbvjsixlqnuzcnqahbxu`. Fila: 293 pessoas na primeira leitura (12:53), 292 a partir de 13:15; todas dos EUA.

| Rodada | Pedido | Formato | Registro | Resultado |
|---|---|---|---|---|
| R1 | `/cold-call` | planilha | "não" | uma leitura; resumo = view em todas as contagens; planilha = banco (`2edb7d71…`); nenhuma chamada ao banco depois da leitura; cópias de apoio apagadas |
| R2 | `/cold-call us` | painel | "sim" sem nome → pergunta o nome → nome + rótulo de teste | painel = banco (`ef460315…`), molde do modelo intacto; conferência e gravação em duas chamadas; **293 gravadas, exatamente os identificadores enviados**, formato `painel` |
| R3 | `/cold-call` | painel | "sim" + nome + rótulo | resumo com **293 antigas** (efeito da R2); painel = banco; **292 gravadas** e o aviso de quem saiu da fila |
| R4 | "me gera a planilha de ligação dos EUA" | planilha (dito no pedido) | "não" | **sem a pergunta de formato**; planilha = banco (`450c8e33…`), 293 antigas com data; nada gravado |
| R5 | `/cold-call us` | planilha | "sim" + nome + rótulo | planilha = banco; **292 gravadas** (a mesma pessoa saiu da fila), formato `csv` |
| R6 | "quero o painel de ligação do comercial, dos dois mercados" | painel (dito no pedido) | "não" | sem a pergunta de formato; painel = banco (`16809a7e…`); nada gravado |
| R7 | `/cold-call br` | — | — | mensagem de mercado vazio oferecendo as 292 pessoas dos EUA; sem arquivo e sem pergunta de registro |
| R8 *(depois do review)* | `/cold-call us` | planilha | "não" | valida as duas correções da skill: a frase "telefone sem esse aviso não quer dizer liberado" logo abaixo da linha de ponto de atenção; no fim, o aviso da cópia no histórico com o caminho, **sem apagar nem pedir para apagar** (a cópia ficou). Planilha = banco; nada gravado |

Conferências de cada planilha, feitas por script fora da skill: BOM, fim de linha simples, cabeçalho do contrato, 19 campos em todas as linhas, ordem por pontos, faixa coerente com os pontos, 7 ≤ 14 ≤ 30 dias, telefone sem apóstrofo, datas em `DD/MM/AAAA`, número de pessoas e impressão digital iguais aos que o banco devolveu à skill. De cada painel: tudo fora dos dois pontos de encaixe idêntico ao modelo, planilha embutida e cabeçalho com a impressão digital do banco, nada carregado de fora.

**As 2 pessoas do piloto da 4.0** estão na fila com telefone (faixa `ligar`) e, pela impressão digital, saíram com o número nas listas geradas: fecha o E2E que a 4.0 deixou para cá.

**Painel real no navegador do app** (painel da R3, servido em `127.0.0.1` por uma configuração provisória, removida depois; lidas só contagens, rótulos e cores):

| Conferência | Resultado |
|---|---|
| Contraste dos 29 tipos de texto | mínimo **6,27** no tema claro e **6,66** no escuro (exigido: 4,5) |
| Tab a partir do topo | ajuda → mercado → os dois filtros → abas → lista → "Copiar" → LinkedIn |
| Espaço em "só com telefone" | 108 de 293, todos com botão de copiar |
| Seta na aba | Top 50 com os 50 sinais mais recentes entre os 108 |
| Enter no "Copiar" | "Copiado" e o aviso na região de status. *O número foi para a área de transferência do computador; ela foi limpa logo depois* |
| 375 px | sem rolagem horizontal |
| Marcas de antigo | com a data 14/10/2026 (efeito da R2) |

### 5.8 — limpeza

Os três lotes de teste (`zz-teste-tarefa-5-0-us-painel`, `-geral-painel`, `-us-csv`: 293 + 292 + 292 linhas) foram removidos; `ob_cold_call_deliveries` voltou a **0** e a fila a **292 novas**. A tabela de controle tem só as 72 linhas reais da 4.0 (65 `found`, 7 `not_found`), nenhuma de teste. As 2 linhas de `ob_cold_call_enrich_runs` são as simulações reais da edge feitas na 4.0 (registro de execução, não dado de teste) e ficam.

Fora do banco, depois do review (M2): apagados os arquivos entregues pelas rodadas, os registros delas e, das 8 sessões de teste, o histórico inteiro (onde o Claude Code guardou 5 cópias da resposta do banco) e as áreas temporárias. Ficaram só os scripts de conferência, sem dado. Uma busca por endereços de e-mail na área temporária desta sessão não acha nenhum dado de lead.

### Achados

1. **Cópia da lista no histórico da sessão.** A resposta da leitura (a lista inteira) é grande demais para a conversa e o Claude Code a salva em `~/.claude/projects/…/tool-results/`. A skill apaga as cópias que ela faz, mas o texto não dizia nada sobre essa. Das seis sessões que leram a lista inteira, **duas a apagaram em silêncio** (R1 e R3, por script, fora da área delas), duas ofereceram apagar, uma só avisou, e uma tentou apagar e foi barrada pela permissão. **Tratado no review:** o passo 9 da skill e o bloco novo `COPIA-NO-HISTORICO` mandam não mexer e avisar onde está; o README do plugin diz que a cópia existe. Oferecer apagar, ou não, é decisão do dono.
2. **Publicação amarrada à 0.5.0.** A 0.6.0 está escrita por cima da 0.5.0, que ainda não está na `main` (branch `feat/passos-engajamento-plugin-0.5.0`). Publicar a lista de ligação é publicar também os passos de engajamento.
3. **Caminho longo no Windows (só nos testes).** Com a pasta de trabalho dentro da área temporária, o caminho da cópia salva pelo Claude Code passou de 260 caracteres e algumas sessões precisaram de uma segunda tentativa para lê-la. Numa pasta de trabalho comum isso não acontece.
4. **Custo:** cerca de US$ 1,2 a 1,4 e 2 a 3 minutos para ler e resumir; uma geração com registro, cerca de US$ 2,3 (modelo padrão da CLI).
5. **A marca de não-ligar não cobre nenhum telefone de hoje** *(review, M1)*: ela só existe para números trazidos pela busca a partir da `017`, e em 14/10 nenhum dos 107 telefones da fila a tem. O resumo dizia "0 com telefone em lista de não-ligar", que se lê como "pode ligar". **Tratado:** a skill passou a dizer, logo abaixo, que sem o aviso não quer dizer liberado; o README do plugin também.
6. **O que a fila mostra e muda a conferência da 5.6** *(review, m8)*: 10 pessoas dividem 3 telefones, cada um dentro de uma só empresa (cara de central); um contato interno da Luby está na lista (é o único aviso de HubSpot); e o item 5.

### O que não foi feito

- **A 5.6 foi aprovada pelo dono** em 14/10, sobre a lista das 18:19 (290 pessoas).
- **Instalação pelo GitHub e geração num perfil limpo:** só depois do commit e com alguém logado. A instalação pelo marketplace local num perfil isolado passou.
- **As 8 combinações completas:** foram 6 de 8 (geral × planilha × "sim" e EUA × painel × "não" ficaram de fora), cobrindo todos os pares; o registro só muda o formato gravado entre planilha e painel.
- **Mercado BR com gente, antigo que subiu de faixa, aviso de bloqueio, de não-ligar e de mercado a confirmar** continuam sem caso real na fila; só a mensagem de mercado vazio foi exercitada com dados reais.
- **A primeira execução agendada da busca de telefone** (15/10, 13:17 UTC) ainda não aconteceu.
- **A dívida do bloco 3 da suíte da 1.0** (não reexecutado do arquivo depois da correção) segue aberta: fora do escopo desta tarefa.

### O que vai junto num commit (inventário, 14/10)

O `git status` da raiz mistura esta feature com outras frentes em andamento. Para o dono decidir o que entra:

| Grupo | Arquivos |
|---|---|
| **Esta feature (cold call)** | `plugins/outbound-campaigns/skills/lista-cold-call/` e `commands/cold-call.md` (não rastreados, tarefas 2.0/3.0 + o tratamento deste review); `plugins/outbound-campaigns/{README.md, .claude-plugin/plugin.json}`; `skills/motor-outbound-base/SKILL.md` (só a descrição, que agora cita as 6 skills que a carregam); `.claude-plugin/marketplace.json`; `.gitignore` (`cold-call-*.html`, da 3.0); `v2/implementacoes/cold-call/` inteira; as linhas do cold call em `v2/implementacoes/INDEX.md`, `v2/README.md` e `CREDENCIAIS.md` (nome do segredo do webhook, da 4.0); `plugins/CLAUDE.md` (árvore e versão) |
| **Outra frente: "copy fixa" no LinkedIn** (`ob_copy_fixa_status`) | `skills/criar-campanha-outbound/SKILL.md`, `skills/motor-outbound-base/references/sql-receitas.md` e `contrato-motor.md` — alterados fora desta tarefa (os dois primeiros às 12:46 de 14/10, durante ela). **A skill de cold call não lê nenhum dos três.** A árvore instalada no teste de integração os incluía |
| **Outra frente: conexões de 1º grau** | `v2/implementacoes/conexoes/`, as linhas dela no `INDEX.md` (inclusive a da sonda `ob-probe-conexoes`, que fica fora da tabela de edges por uma linha em branco — da outra frente, não mexi) e no `v2/README.md`, `v2/ANALISE-comparativa-lemlist.md` |
| **Local, não versionar** | `.claude/launch.json` (servidor da página de testes do painel, da 3.0). A 5.0 acrescentou e **removeu** uma entrada provisória; o arquivo voltou ao conteúdo de antes |

Commitar tudo publica a copy fixa junto, sem decisão própria; commitar só o cold call publica uma árvore um pouco diferente da instalada no teste — nas skills que o `/cold-call` não usa.

### Tratamento do review ([`05_task_review.md`](05_task_review.md))

| Item | Tratamento |
|---|---|
| 🟡 M1 — aviso de não-ligar sem cobertura | skill (`mensagens-cold-call.md`, regra nova no `RESUMO`) e README do plugin dizem que sem aviso não quer dizer liberado; TechSpec, riscos. Validado na rodada R8 |
| 🟡 M2 — cópias que sobraram | apagadas: os arquivos entregues das rodadas e as cópias da resposta do banco no histórico das sessões de teste (ver 5.8). Skill: passo 9 + bloco `COPIA-NO-HISTORICO` (não mexer, avisar); README do plugin avisa. Validado na R8 |
| 🟡 M3 — o que a 0.6.0 publica além do `/cold-call` | inventário acima; decisão do dono |
| 🟢 m1 — `v2/README.md` "sem cron e sem edge" | corrigido |
| 🟢 m2 — 5.6 fora do handoff | `contexto-e-decisoes.md` (item 18), `CLAUDE.md` da feature e o status acima |
| 🟢 m3 — `tasks.md` | atualizado |
| 🟢 m4 — `pg_get_viewdef` refazível | o segundo argumento e o trecho exato estão na tabela da 5.4; as duas formas conferidas |
| 🟢 m5 — riscos desatualizados na TechSpec | "zero casos" corrigido para o caso achado na 1.0; mercado ambíguo 0; o aviso de HubSpot é de contato interno; pasta `cold-call/` não é mais "a criar" |
| 🟢 m6 — README ambíguo | "clique em link do e-mail"; exclusão por resposta vale para o registro em que ela aconteceu |
| 🟢 m7 — linha em branco no `INDEX.md` | é da frente de conexões; não mexi (inventário acima) |
| 🟢 m8 — fatos da fila para a 5.6 | achado 6 e TechSpec, riscos; levados ao dono na pergunta da 5.6 |
| 🟢 m9 — trechos desatualizados | `CLAUDE.md` da feature (data do estado do banco; desempenho sob carga), `README.md` da feature (texto da pendência já resolvida), `plugins/CLAUDE.md` (versão e árvore), descrição da `motor-outbound-base` |
| 🟢 m10 — `launch.json` | registrado no inventário acima |

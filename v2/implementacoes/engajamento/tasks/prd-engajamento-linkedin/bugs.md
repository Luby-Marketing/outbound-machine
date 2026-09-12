# Bugs — Rotina de Engajamento no LinkedIn (v1)

QA de **2026-09-11**, entre 04:59 e 05:15 UTC, contra `pbvjsixlqnuzcnqahbxu` e os arquivos de `outbound_machine`.
Relatório completo: `qa_report.md`.

**Nenhum defeito de produto** apareceu no QA: nada que produza reação indevida, pule supressão, fure teto ou
janela, ou quebre a lista de remoção manual. Os cinco achados do QA são todos de severidade **baixa**.

**Correção em 2026-09-11** (mesclada no `main` do `outbound_machine` pelo PR #8, merge `fe39585`): os cinco
estão corrigidos, cada um com teste de regressão que **reprova quando a correção é revertida** (prova registrada
em cada item). A correção do BUG-03 revelou um sexto, o **BUG-06**. Ele foi corrigido no mesmo dia, depois que a
piloto foi pausada a pedido da Karime (05:48 UTC).

Com a piloto pausada, **todas** as suítes rodaram a partir dos arquivos, de 001 a 016, e deram verde. O texto enviado
ao banco foi conferido contra os arquivos pelo transcript da sessão: 13 de 13 idênticos.

> **Evidência.** Esta feature não tem tela, então não há screenshot. A evidência é a saída da consulta ou do
> teste, citada em cada item e reproduzível pelo comando indicado.

| ID | Descrição | Severidade | Onde | Status |
|---|---|---|---|---|
| BUG-01 | A suíte de texto da skill dá 47/49 em checkout Windows (CRLF) | Baixa | `013_skill_engajamento.unit.test.mjs` | Corrigido |
| BUG-02 | `ob_eng_lifecycle_notifiable` tem `search_path` mutável e EXECUTE para `anon`/`authenticated` | Baixa | banco | Corrigido |
| BUG-03 | As receitas dizem "ativar em seguida" depois de estender o prazo, em conflito com a regra #103 | Baixa | `receitas-engajamento.md` §4 e §5 | Corrigido |
| BUG-04 | A tabela do `RESUMO-ATIVACAO` não tem cabeçalho (WCAG 1.3.1) | Baixa | `mensagens-engajamento.md` | Corrigido |
| BUG-05 | O bloco 4 do `RELATORIO-STATUS` prevê um único perfil no "limite do dia" | Baixa | `mensagens-engajamento.md` | Corrigido |
| BUG-06 | Rotina pausada com todos no teto não religa depois de subir o teto por pessoa | Média | `ob_eng_activate` × `ob_eng_tick` | Corrigido |

---

## BUG-01 — Suíte de texto da skill falha em checkout Windows

- **Onde:** `../../013_skill_engajamento.unit.test.mjs`, linhas 30, 73 e 89–92.
- **O que acontece:** nesta máquina a suíte dá **47/49**, e o registro da 10.0 diz 49/49. As duas falhas são as asserções 01 e 04:
  - 01: "SKILL.md tem frontmatter com name: engajamento" → `frontmatter ausente ou com outro nome`;
  - 04: "o comando /engajamento existe, com frontmatter completo" → `sem description`.
- **Causa:** a regex `^---\nname: engajamento\n` e a leitura do frontmatter do comando supõem LF.
  - O repositório está certo: o git guarda os arquivos em LF (`git ls-files --eol` → `i/lf`).
  - O checkout com `core.autocrlf=true` escreve CRLF (`w/crlf`: SKILL.md com 231 linhas `\r\n`, comando com 16).
- **Prova de que é só isso:** a mesma suíte, com um hook que troca `\r\n` por `\n` no `readFileSync`, dá **49/49**
  (`node --import lf-hook.mjs 013_skill_engajamento.unit.test.mjs`).
- **Impacto:**
  - A skill publicada não é afetada: sai do git em LF, e as outras skills do plugin, também em CRLF aqui, carregam normalmente.
  - O dano é no operador. Toda máquina Windows vê vermelho numa suíte verde e aprende a ignorar vermelho, o mesmo efeito que o M3 do review da 10.0 corrigiu.
- **Correção sugerida:** normalizar na leitura, o que funciona em qualquer checkout.
  ```js
  const read = (p) => readFileSync(p, "utf8").replace(/\r\n/g, "\n");
  ```
  A alternativa é `*.md text eol=lf` num `.gitattributes`. Ela muda o checkout de todo mundo e é menos local.
- **Reteste:** `node 013_skill_engajamento.unit.test.mjs` em checkout Windows sem hook tem de dar **49/49**.
- **Status:** Corrigido
- **Correção aplicada:** a causa era a suíte supor LF, não o repositório. O `read()` da suíte normaliza `\r\n` **e**
  `\r` para `\n` na leitura, e vale para todo arquivo que ela lê (skill, receitas, mensagens, comando, SQL). Sem
  `.gitattributes`: o checkout das outras pessoas não muda. As outras duas suítes Node foram conferidas e não têm
  o problema: só leem o `index.ts` da edge para fazer um shim, sem regex ancorada em fim de linha.
- **Testes de regressão:**
  - asserção **41** (canário). Grava um arquivo temporário em CRLF e exige que a leitura devolva sem `\r`, que o
    frontmatter case e que a fala seja separada. Ela reprova **em qualquer máquina**, inclusive em checkout LF,
    onde reverter a correção continuaria verde nas 01/04.
  - **Reteste:** neste checkout CRLF, sem hook, **55/55** (as 49 de antes + 6 novas).
  - **Prova de que o teste pega a reversão:** numa cópia da suíte sem a normalização, **52/55**, com a 01, a 04 e
    a 41 reprovando.

## BUG-02 — `ob_eng_lifecycle_notifiable` com `search_path` mutável e EXECUTE público

- **Onde:** função `public.ob_eng_lifecycle_notifiable(p_evento text)`, da migration `ob_eng_alerts_v*` (8.0).
- **O que acontece:**
  - É a **única** das 19 funções `ob_eng*`/`ob_engine_alert*` sem `search_path` fixado (`proconfig = null`). O Security Advisor aponta `function_search_path_mutable`.
  - Pelo catálogo, `anon` e `authenticated` podem executá-la (`has_function_privilege` = true).
  - As funções que escrevem estão todas fechadas: `anon_exec = false` e `auth_exec = false`.
- **Impacto real:** mínimo.
  - A função é `IMMUTABLE`, não é `SECURITY DEFINER` e só devolve se um evento está na whitelist de postagem.
  - Não expõe dado e não escreve.
  - O problema é quebrar o padrão que o resto do subsistema segue, e aparecer no advisor a cada rodada.
- **Correção sugerida:**
  ```sql
  alter function public.ob_eng_lifecycle_notifiable(text) set search_path = public;
  revoke execute on function public.ob_eng_lifecycle_notifiable(text) from public, anon, authenticated;
  ```
  Antes de aplicar, conferir se algum chamador não é `SECURITY DEFINER` nem `service_role`. Depois, rodar a
  suíte 012 **com nenhuma rotina `active`**, porque ela recusa rodar com a piloto no ar (#60).
- **Reteste:** o advisor sem `ob_eng_lifecycle_notifiable`, e `has_function_privilege('anon', …)` = false.
- **Status:** Corrigido
- **Correção aplicada:**
  - **Causa:** a função nasceu como o Supabase cria toda função. Sem `SET`, o `search_path` fica mutável. Sem
    `revoke`, o EXECUTE fica para PUBLIC (`=X/postgres`), `anon` e `authenticated`. O `012_ob_eng_alerts.sql` só
    dava `grant` ao `service_role`.
  - **Migration `ob_eng_alerts_v3_notifiable_hardening`**, aplicada em 2026-09-11:
    - `set search_path = public, extensions, pg_temp`, o padrão das funções irmãs do mesmo arquivo;
    - `revoke all … from public, anon, authenticated`;
    - `grant execute … to service_role`.
    - O corpo não mudou.
  - **Chamadores conferidos antes de aplicar.** São só `ob_eng_lifecycle_log` e `ob_eng_lifecycle_claim`, as duas
    `SECURITY DEFINER` do mesmo dono (`postgres`). Nenhuma policy, view ou edge chama a função direto.
  - **Ensaio numa transação desfeita:**
    - com o EXECUTE retirado **até do `service_role`**, as duas chamadoras rodaram como `service_role` sem erro;
    - `anon` chamando direto recebe `42501`;
    - a whitelist continuou igual.
  - **`012_ob_eng_alerts.sql` atualizado** com o `SET` e o `revoke`, para reaplicar o arquivo não desfazer a
    correção. Arquivo = banco confere nas 18 funções (md5 normalizado, #111).
  - **Reteste do QA:** o Security Advisor não aponta mais nenhuma função `ob_eng*`/`ob_engine_alert*`. No catálogo,
    `anon` = false, `authenticated` = false e `service_role` = true.
- **Testes de regressão:**
  - **Suíte nova: `016_ob_eng_funcoes_blindagem.test.sql`, 10/10.**
    - Só lê o catálogo, então **roda com a piloto no ar**. A 012 não roda.
    - Vale para as **20** funções do subsistema (`ob_eng*`, `ob_engine_alert*`, `ob_alert_*`), não só para esta:
      todas com `search_path` fixo e nenhuma executável por `anon`/`authenticated`. A exceção é rotulada: função de
      trigger, que o Postgres não deixa chamar fora de um trigger.
    - Acusa esta função pelo nome.
    - Fixa a precondição do `revoke` (todo chamador é `SECURITY DEFINER` do mesmo dono) e o significado da
      whitelist.
    - Tem quatro canários (#100), feitos com funções criadas em `pg_temp`.
  - **Prova de que o teste pega a reversão:** com a função devolvida ao estado antigo, na mesma transação desfeita,
    **7/10**, com a 02, a 03 e a 04 reprovando e o nome da função em cada uma.
  - **A 012 foi reexecutada** com a piloto pausada, a partir do arquivo: `012_ob_eng_alerts.test.sql` **60/60**.

## BUG-03 — As receitas contradizem a regra "estender não é o sim"

- **Onde:** `../../../../../plugins/outbound-campaigns/skills/engajamento/references/receitas-engajamento.md`.
  - §4, linha 185: `rotina_encerrada` "(ofereça estender a duração **e reativar**)".
  - §5, linha 219: `duracao_vencida` "(ofereça aumentar a duração no §8 **e ativar em seguida**)".
- **Conflito:** o `SKILL.md` (linhas 157–160) e o bloco `RECUSAS` do `mensagens-engajamento.md` (linha 92) dizem
  com ⛔ o contrário. Depois de estender, o fluxo **volta** ao `RESUMO-ATIVACAO` inteiro e pede um "sim" próprio,
  porque a resposta sobre os dias não autoriza a ativação (contrato #103).
- **Por que é baixa e não média:** o próprio §5 só aplica `ob_eng_activate(…, false)` "SÓ depois do sim". Lida
  inteira, a skill não ativa sem confirmação. Mas é justamente o arquivo com os comandos que traz a frase curta e
  ambígua, e o caso é o que o review da 9.0 marcou como crítico (#103).
- **Correção sugerida:** trocar as duas frases por
  "ofereça estender a duração (§8); depois, volte ao §5 e mostre o `RESUMO-ATIVACAO` inteiro antes de pedir o 'sim'".
  Se a suíte 013 `.unit` ainda não tiver, acrescentar uma asserção que reprove "e ativar em seguida" e "e reativar"
  nas receitas, **com o canário** do #100.
- **Status:** Corrigido
- **Correção aplicada:**
  - **§5, `duracao_vencida`:** ofereça aumentar a duração no §8; depois, **volte a este §5**, simule de novo e
    mostre o `RESUMO-ATIVACAO` inteiro antes de pedir o "sim". Logo abaixo entrou um parágrafo ⛔: "Resolver uma
    recusa não é o 'sim'", com a mesma regra do `SKILL.md`, no arquivo que tem os comandos.
  - **§4, `rotina_encerrada`:** a rotina acabou e não aceita pessoas novas. Ofereça **criar outra rotina** (§3; o
    nome de uma encerrada pode ser reusado), ou estender a duração no §8 e voltar ao §5 com o resumo inteiro. A
    resposta sobre os dias não é o sim.
  - **O caminho foi conferido no código antes de ser escrito:**
    - encerrar, pelo tick ou pelo `ob_eng_stop`, não mexe nas pessoas;
    - `ob_eng_activate` aceita rotina `completed` com o prazo estendido (011, asserção 23);
    - `create_routine` só recusa nome repetido de rotina **não** encerrada.
    - Essa conferência revelou o **BUG-06**.
- **Testes de regressão:**
  - **Asserção 42.** O detector procura frase que emende "estender/aumentar o prazo" com "ativar/reativar/colocar no
    ar", e "ativar em seguida" em qualquer lugar.
    - Varre o `SKILL.md`, as receitas, as mensagens e o comando, e não só as receitas.
    - Exige ainda que as duas recusas (`rotina_encerrada` no §4, `duracao_vencida` no §5) apontem para o
      `RESUMO-ATIVACAO`.
  - **Asserção 42b** (canário). O detector tem de pegar as duas frases originais do bug e a do #103 ("aumentar a
    duração e colocar no ar"), sem acusar a frase certa.
  - **Prova de que o teste pega a reversão:** com as receitas da `main`, a 42 reprova em `"e ativar em seguida"`.

## BUG-04 — Tabela do resumo de segurança sem cabeçalho (acessibilidade)

- **Onde:** `mensagens-engajamento.md`, bloco `RESUMO-ATIVACAO`, linhas 59–60 (`| | |` seguido de `|---|---|`).
- **O que acontece:** a tabela mais importante da conversa, o resumo que antecede o ato público, tem as duas
  células de cabeçalho vazias. Renderizada como tabela, leitor de tela anuncia colunas sem nome. Em terminal
  aparece uma linha de cabeçalho em branco.
- **Critério:** WCAG 2.2 — 1.3.1 *Info and Relationships*.
- **Correção sugerida:** `| Item | Como vai ficar |`.
- **Status:** Corrigido
- **Correção aplicada:** cabeçalho `| Item | Como vai ficar |`.
- **Testes de regressão:**
  - **Asserção 43.** Toda tabela do `SKILL.md`, das receitas e das mensagens tem de ter o cabeçalho **com nome em
    todas as colunas**, inclusive as tabelas dentro de citação (`> `), que são as que o usuário lê. Uma guarda de
    ≥ 10 tabelas lidas impede que um detector cego dê verde.
  - **Asserção 43b** (canário). O detector tem de pegar `| | |` e uma coluna só vazia, sem acusar o cabeçalho certo.
  - **Prova de que o teste pega a reversão:** com as mensagens da `main`, a 43 reprova em `linha 59: | | |`.

## BUG-05 — "Limite do dia" do status prevê um perfil só

- **Onde:** `mensagens-engajamento.md`, `RELATORIO-STATUS`, bloco 4 (linha 109):
  "limite do dia: {used_today} de {daily_react_cap} usados no perfil {nome}".
- **O que acontece:** o modelo aceita várias contas por rotina (RF-06) e o `ob_eng_status` devolve `saude.contas[]`,
  uma entrada por perfil. O modelo de texto tem uma variável só. Numa rotina com dois perfis, o caminho natural é
  imprimir um deles e omitir o outro, que pode ser justamente o que está no teto.
  O `RESUMO-ATIVACAO` já resolve o mesmo problema na linha "Horário", com "uma linha por perfil".
- **Correção sugerida:** a mesma instrução do "Horário": *"uma linha por perfil de `saude.contas[]`"*.
- **Status:** Corrigido
- **Correção aplicada:**
  - A linha virou "limite do dia: **{Nome do perfil}** — {used_today} de {daily_react_cap} reações usadas *(uma linha
    por perfil)*".
  - Abaixo do bloco entrou uma regra ⛔ **obrigatória**: uma linha por perfil de `saude.contas[]`, pelas chaves
    `display_name`, `used_today` e `daily_react_cap`. Essas chaves foram conferidas na view `ob_eng_health`, de onde
    o status as copia.
  - A regra diz por quê: com dois perfis, mostrar um só pode esconder o que está no teto.
  - A linha continua sem nome de campo, que só aparece na regra, fora da fala do usuário.
- **Testes de regressão:**
  - **Asserção 44.** No bloco 4 do status, `{used_today}` tem de vir com "uma linha por perfil", e a regra tem de
    apontar `saude.contas[]`.
  - **Prova de que o teste pega a reversão:** com as mensagens da `main`, a 44 reprova em "o limite do dia prevê
    um perfil só".

**Plugin:** os três bugs de texto mudam a skill publicada. Por isso o `plugin.json` foi de **0.4.0 para 0.4.1**, para
cada máquina receber a correção pelo `/plugin` depois do merge.

---

## BUG-06 — Rotina pausada com todos no teto não religa depois de subir o teto por pessoa

*Descoberto durante a correção do BUG-03, ao conferir no código se o caminho "estender e voltar ao resumo" existe.*

- **Onde:**
  - `ob_eng_activate` (`011_ob_eng_ops.sql`) conta como alvo **só** `status = 'active'`.
  - Quem devolve um alvo `exhausted` a `active` é o sweep do `ob_eng_tick` (`009`, contrato #59), e ele roda
    **só em rotina `active`**.
  - `ob_eng_edit_routine` só **projeta** a ressurreição.
- **O que acontece:** numa rotina `paused` em que todas as pessoas já receberam o máximo (`exhausted`):
  1. o usuário sobe o máximo por pessoa. A edição aplica e devolve `efeitos.alvos_que_voltam_a_ativos = 2`, **sem
     nenhum aviso**;
  2. ninguém volta, porque o tick não passa por rotina parada;
  3. religar recusa com `sem_alvo`. A skill traduz isso como *"A rotina ainda não tem ninguém. Quer que eu carregue
     as pessoas agora?"*;
  4. a carga (`'{}'`) não reativa ninguém: 0 criados, 0 já no alvo;
  5. religar de novo dá `sem_alvo`. **Não há saída.**
- **Prova:** simulação numa transação desfeita, com cenário sintético (mercado, conta, 2 pessoas e rotina próprias).
  ```
  edit: ok=true efeitos={"alvos_que_voltam_a_ativos": 2, ...} avisos=[]
  alvos depois da edicao: exhausted,exhausted
  activate(dry): ok=false motivo=sem_alvo
  load {} (dry): ok=true criados=0 ja_no_alvo=0
  activate de novo: ok=false motivo=sem_alvo
  ```
- **Impacto:** nenhum ato público indevido. O erro é para o lado de **não** reagir. Mas é um beco sem saída no fluxo
  do RF-12 (editar e religar), e a edição promete um efeito que não acontece.
  - Rotina `active` não é afetada: o tick ressuscita na passada seguinte.
  - Rotina encerrada também não tem saída pela carga, mas ali a skill agora oferece criar outra rotina (BUG-03).
- **Por que é média:** a pessoa segue a skill ao pé da letra e fica presa. A única saída é recriar a rotina, e a
  skill não sabe oferecer isso nesse caso.
- **Por que não foi corrigido na primeira rodada:**
  - A correção muda `ob_eng_activate`, a função que religa rotinas, inclusive a da piloto.
  - Ela só se valida com as suítes 009 (tick), 011 (operações) e 014 (E2E), e **as três recusam rodar com a piloto
    `active`** (#60).
  - Aplicar em produção sem rodar as suítes a partir do arquivo é o erro que os contratos #90 e #110 registram.
- **Correção sugerida:**
  - A ativação aplica **o mesmo predicado** de ressurreição do tick (`exhausted` e `reactions_done < max_per_lead`)
    antes de contar os alvos: em dry-run, conta essas pessoas como ativáveis; em modo real, as devolve a `active`.
  - O predicado vira **uma** função, lida pelo tick e pela ativação (a lição do #53: duas cópias divergem).
  - `ob_eng_edit_routine` passa a emitir um aviso quando a rotina não está `active`: as pessoas voltam quando a
    rotina for religada. O aviso ganha tradução no §8b das receitas (asserção 37).
- **Reteste:** a simulação acima tem de terminar com `activate ok=true` e `alvos_ativos = 2`. Depois da piloto, rodar
  a 009 (77/77), a 011 (93/93, mais a asserção nova deste caso), a 014 (45/45) e a 016.
- **Status:** Corrigido
- **Correção aplicada:**
  - **A piloto foi pausada antes**, a pedido da Karime, em 2026-09-11 às 05:48 UTC. A simulação da parada mostrou 0
    reações no ar e 0 disparos a caminho, e o `ob_eng_stop` confirmou os mesmos números.
  - **Migration `ob_eng_cap_sweep_v1_bug06`.** Ela foi recortada dos arquivos por script, não copiada à mão, e a
    conferência pelo transcript mostra o texto aplicado idêntico ao gerado. Mudou:
    - **`ob_eng_targets_cap_sweep(p_routine_ids, p_dry_run, p_max_per_lead)`, função nova.** É o teto por pessoa num
      lugar só: exaure quem chegou ao máximo e devolve a `active` quem voltou a ter folga. Em simulação só conta, e
      aceita um teto ainda não gravado. Tem `search_path` fixo e EXECUTE só para o `service_role`.
    - **`ob_eng_tick`.** A fase 2 chama a função com as rotinas `active`, com o mesmo comportamento de antes.
    - **`ob_eng_activate`.** Conta as pessoas como a rotina ficará depois de ligada. Ao aplicar, roda a função
      **depois** de todas as recusas, então uma recusa não escreve nada. O `sem_alvo` passa a trazer `alvos_no_teto` e
      a sugestão certa ("todos já receberam o máximo").
    - **`ob_eng_edit_routine`.** Projeta pela mesma função e emite o aviso `alvos_voltam_quando_religar` quando a
      rotina não está `active`.
  - **Na skill:**
    - o aviso novo ganhou tradução no §8b das receitas;
    - o `sem_alvo` com `alvos_no_teto` > 0 ganhou tradução no §5 das receitas e no bloco `RECUSAS` das mensagens
      ("subir o máximo por pessoa ou criar outra rotina"), avisando que carregar de novo não resolve.
  - **Arquivo = banco: 19/19 funções** (md5 normalizado, #111).
  - **O cron seguiu saudável:** o tick (jobid 59) e os alertas (jobid 38) rodaram 2 vezes cada depois da migration,
    todas com `succeeded`.
- **Testes de regressão:** asserções 94 a 98 na `011_ob_eng_ops.test.sql`, que foi de 93 para **98/98**.
  - 94: com todos no teto, o `sem_alvo` traz `alvos_no_teto = 2`.
  - 95: subir o teto numa rotina parada devolve `alvos_que_voltam_a_ativos = 2` e o aviso `alvos_voltam_quando_religar`.
  - 96: a simulação da ativação conta 2 pessoas e não escreve nada.
  - 97: religar devolve as 2 pessoas a `active`. É a simulação do bug, agora com o desfecho certo.
  - 98: o tick, a ativação e a edição chamam a mesma função, e nenhuma delas guarda cópia da regra de devolver
    pessoas à rotina.
  - A suíte de texto cobre a tradução nova: a 35 reprova campo que o SQL não devolve, e a 37 reprova aviso sem
    tradução. Segue em **55/55**.
  - **Por que as 94–98 reprovam com a correção revertida.** A simulação registrada acima foi feita com as funções
    antigas e mostra o comportamento que cada asserção proíbe:
    - `sem_alvo` sem `alvos_no_teto`, que reprova a 94;
    - edição sem aviso, que reprova a 95;
    - ativação recusada, que reprova a 96 e a 97;
    - funções sem a chamada comum, que reprova a 98.
    - Não rodei a 011 contra as funções antigas; a prova é essa simulação.
- **Reexecução completa com a piloto pausada** (todas a partir do arquivo, sem resíduo):

  | Suíte | Placar |
  |---|---|
  | 001 esquema | 68/68 |
  | 004_005 executor | 61/61 |
  | 006_007 varredura | 36/36 |
  | 008 carga | 72/72 |
  | 009 tick | 77/77 |
  | 010 teto duro | 12/12 |
  | 011 operações | **98/98** |
  | 012 alertas | **60/60** |
  | 013 skill (SQL) | 31/31 |
  | 014 E2E | 45/45 |
  | 015 roteiro com dados reais | 16/16 |
  | 016 blindagem das funções | 10/10 |
  | Node: skill (texto) · varredura · alertas | 55/55 · 60/60 · 32/32 |

- **A piloto foi religada às 06:33 UTC**, a pedido da Karime.
  - Antes, uma simulação nova (06:32) conferiu o resumo aprovado: 5 pessoas, 1 perfil (Rodrigo Gardin, teto 5/dia),
    1 curtida por pessoa, filtro ligado, alcance 5, fim em 14/09 04:35 UTC, sem avisos.
  - O embed de ativação foi entregue ao Discord. A piloto seguia com 0 reações até a janela de sexta abrir, às 13:00 UTC.

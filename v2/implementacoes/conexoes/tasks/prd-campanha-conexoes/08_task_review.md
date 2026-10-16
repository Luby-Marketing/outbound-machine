# Review: Task 8.0 - Plugin 0.7.0: comando `/gerar-campanha-conexoes`, skill e docs

**Revisor**: AI Code Reviewer
**Data**: 2026-10-16 (UTC)
**Arquivo da task**: 08_task.md
**Status**: APROVADO COM RESSALVAS

## Resumo

A 8.0 entrega a superfície que o time usa e duas RPCs:

- a skill `campanha-conexoes` (`SKILL.md` fino, `references/receitas-conexoes.md` §0–§14 e
  `references/mensagens-conexoes.md` com 30 blocos de fala);
- o comando `/gerar-campanha-conexoes`, com nome diferente da skill;
- `plugin.json` 0.7.0, o README do plugin e o `marketplace.json`;
- acertos na base (`motor-outbound-base/SKILL.md` gotcha 8, `contrato-motor.md`, `sql-receitas.md` §7 e §9,
  `como-falar-com-usuario.md`, `copy-guia.md` §4, `criar-campanha-outbound` Fases 0 e 7);
- docs (`INDEX.md`, `v2/README.md`, `CREDENCIAIS.md`, `conexoes/CLAUDE.md`, `smoke-tests.md`, `conexoes/README.md`
  CX-73…76);
- `033_ob_cx_activate.sql` (`ob_cx_activate`) e `034_ob_cx_nao_contatar.sql` (`ob_cx_nao_contatar`);
- as suítes `035` (banco), `036` (Node) e os mutantes da `036`.

O núcleo está certo. Eu conferi contra o banco e contra o código, não contra a documentação:

- **A ativação só passa com os três números.** `ob_cx_activate` repete no banco tudo o que a Etapa 13 pede:
  `passos_template = copy_toques`, `bloqueia = 0`, `tokens = [prompt_id]` em cada passo, `token_sem_valor = 0`,
  `leads_em_voo` igual às matrículas em andamento e `ob_cx_recheck.a_parar = 0`. Um passo que não é de texto fixo
  também derruba a ativação. O `dry_run` não trava nada: as funções que ele chama (`ob_copy_fixa_status`,
  `ob_cx_recheck`) são `STABLE` e não têm `FOR UPDATE` nem escrita no corpo.
- **Sem deadlock com o cron.** `ob_cx_activate` trava a rodada e depois a campanha. O `ob_cx_sync_supressao` (cron
  `25,55`) trava primeiro a mesma rodada (`031:272`), então não há ordem invertida.
- **A planilha não passa pela conversa.** Ida por `curl -o` e volta por `PUT --data-binary`, nos dois sentidos.
  `*.csv` está no `.gitignore`, então a cópia baixada para a pasta de trabalho do repositório não vai para o git.
- **As falas não têm número de cor nas telas medidas, e o jargão está fora.** As chaves do `RESUMO-ATIVACAO`
  batem com o que `ob_cx_status` e `ob_copy_fixa_status` devolvem de verdade. Conferi lendo os dois na rodada
  `685ec17e`: `conta.nome`, `oferta.versao`, `pessoas.carregadas`, `cadencia.intervalos_dias_uteis`,
  `campanha.copia_fixa.tokens`, `passos[].maior_texto`/`msg_char_limit` e `reconferencia.a_parar`.
- **As afirmações de janela conferem.** `li_market_config` `us` 9–19 `America/New_York` e `br` 9–18
  `America/Sao_Paulo`. `ob_campaigns` tem default `America/New_York` 9–18. `ob_cx_rounds` tem defaults
  `budget_usd = 15` e `cut_score = 70`. Os 3 crons `ob_cx_*` estão ativos nos horários citados.

Os achados são três:

1. **A retomada depois de uma pausa não tem caminho certo** (M1). A skill pausa por `UPDATE`. Depois disso, o
   `ob_cx_activate` responde `ja_ativada`, e a receita traduz isso como "a campanha já estava no ar". A outra saída
   que sobra é o `UPDATE … 'active'` genérico do `sql-receitas §7`, que reativa sem os três números e sem a
   reconferência.
2. **O "não contatar" promete mais do que grava** (M2). A fala diz "não recebe mais nada". A linha gravada não para
   e-mail nem campanha LinkedIn com a URL da pessoa em outra forma. E um link na forma `ACoA…` (o `member_id`) é
   gravado como `registrado` sem casar com ninguém.
3. **A `036` não segura as invariantes centrais** (M3). A asserção de ordem da Etapa 13 é vazia, e **9 de 9**
   mutantes extras escaparam, entre eles "ler a planilha" na receita e "perguntar antes da conferência" no resumo.

Nada disso tem efeito hoje. Nenhuma rodada está em `campanha_pausada` nem `ativada`, e a 8.0 não publica nada. Mas
M1 e M2 caem exatamente no piloto da 9.0.

### Reconferido no banco (só leitura, 16/10 ~14:30 UTC)

- **Migrations = arquivos.** Os `md5(statements)` de `ob_cx_activate_v1` (`20261016115746`, `ad3d1006…`) e de
  `ob_cx_nao_contatar_v1` (`20261016120640`, `894c66dc…`) são iguais ao `md5sum` do disco. O arquivo está em LF, e
  o md5 é o mesmo com e sem CR.
- **Corpos = arquivo.** O `md5(prosrc)` é igual ao corpo extraído do disco por `split("$$")`:
  `ob_cx_activate` `b193afa4…` e `ob_cx_nao_contatar` `880ff74a…`. As duas funções são `SECURITY DEFINER`, com
  `search_path=public, pg_temp`, `lock_timeout=5s` e `EXECUTE` só para `postgres`/`service_role`.
- **Assinaturas.** As 15 RPCs da tabela §0 existem com os nomes e tipos citados
  (`pg_get_function_identity_arguments`). As 11 que escrevem têm `p_dry_run boolean DEFAULT true`.
- **Placar.** `query_logs` mostra `[ARQUIVO md5=484365cd…] PLACAR 035 16/16` às 12:20:56 UTC, e o md5 é o do disco.
  A `006` deu 12/12 às 13:55:44 (`35bbc9cf…`). Rodei a `036` aqui: **23/23** e **15/15** mutantes.
- **Estado.** Seis rodadas: cinco `abortada` e uma `enriquecendo` (`e57624d3`). Nenhuma está em
  `campanha_pausada`/`ativada`, e nenhuma linha de `ob_suppression` é `linkedin_url` (521 de e-mail, mais 2
  `manual` de e-mail).
- **Contas, agora.** 15 contas, 9 ativas: **8 `us`** e 1 `br`. A Leticia Faccin foi desativada às 13:31 UTC, depois
  dos docs (ver m4).

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `conexoes/033_ob_cx_activate.sql` | ⚠️ Problemas | M1, m5 |
| `conexoes/034_ob_cx_nao_contatar.sql` | ⚠️ Problemas | M2, m6 |
| `skills/campanha-conexoes/SKILL.md` | ⚠️ Problemas | M1, m6, m10 |
| `skills/campanha-conexoes/references/receitas-conexoes.md` | ⚠️ Problemas | M1, M2, m2, m9 |
| `skills/campanha-conexoes/references/mensagens-conexoes.md` | ⚠️ Problemas | M2, m1, m2, m9 |
| `commands/gerar-campanha-conexoes.md` | ✅ OK | 0 |
| `motor-outbound-base/references/como-falar-com-usuario.md` | ⚠️ Problemas | M2 (a mesma frase) |
| `motor-outbound-base/references/sql-receitas.md` (§7, §9) | ⚠️ Problemas | M1 |
| `criar-campanha-outbound/SKILL.md` (Fases 0 e 7) · base `SKILL.md` · `contrato-motor.md` · `copy-guia.md` | ⚠️ Problemas | m4, m8 |
| `conexoes/035_ob_cx_receitas.test.sql` | ⚠️ Problemas | m3 |
| `conexoes/036_ob_cx_skill.unit.test.mjs` + `.mutantes.mjs` | ⚠️ Problemas | M3 |
| `plugin.json` · `marketplace.json` · README do plugin · `INDEX.md` · `v2/README.md` · `CREDENCIAIS.md` · `smoke-tests.md` | ✅ OK | 0 |
| `conexoes/README.md` (CX-73…76) · `conexoes/CLAUDE.md` · `08_task.md` | ⚠️ Problemas | m4, m7 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

- A ativação confere os três números e a reconferência no banco.
- Nada é ativado por `UPDATE` na skill.
- A planilha não passa pela conversa.
- O `dry_run` das RPCs novas não escreve nem trava.
- Nada vivo do motor mudou: as duas funções são novas, e nenhum gatilho foi criado.

### 🟡 Problemas Major

**M1. Depois de uma pausa, a campanha só volta ao ar sem os três números, ou a skill diz que ela "já estava no ar"**

Evidência:

- `receitas-conexoes.md:426-432`: a pausa é `UPDATE ob_campaigns SET status = 'paused'`. A rodada continua
  `ativada`, que é fase terminal (CX-22).
- `033:80-84`: com a rodada em `ativada`, a função devolve `ja_ativada` **antes** de olhar o status da campanha,
  inclusive com `p_dry_run = false`. Ela devolve `status_campanha`, mas a receita não manda ler esse campo.
- `receitas-conexoes.md:424`: "`ja_ativada` — não é recusa: a campanha já estava no ar".
- `receitas-conexoes.md:131-136`: "Rodadas abertas" exclui `ativada`, então a retomada da Etapa 0 nem acha a rodada.
- `SKILL.md:167`: "Pausa a campanha" não tem par para "volta a campanha".
- `sql-receitas.md:393` (§7, a receita genérica) reativa com `UPDATE … 'active'`, e `sql-receitas.md:454-455`
  (§9) diz que a campanha de conexões "para com o mesmo `UPDATE`", mas não diz como volta.

Cenário: a dona pausa no piloto ("pausa a campanha"), resolve o que a fez pausar e pede "pode voltar". Há dois
desfechos:

- (a) a skill chama `ob_cx_activate` e diz "já estava no ar". É falso: a campanha está parada e a dona acha que ela
  envia;
- (b) o modelo procura outra saída e cai no `UPDATE … 'active'` da base. Nesse caso a campanha volta **sem**
  `ob_copy_fixa_status`, sem `ob_cx_recheck` e sem o `RESUMO-ATIVACAO`, justamente depois de um intervalo em que
  opt-out, bloqueio e edição de `variables` podem ter acontecido.

A trava 4 ("só por `ob_cx_activate`… nunca por `UPDATE`") fica sem caminho que a cumpra.

**O que fazer:**

- Em `ob_cx_activate`, aceitar `phase = 'ativada'` com campanha `paused` como **retomada**. Ela roda as mesmas
  conferências e grava `campanha_retomada` (sem mexer em `went_live_at`). `ja_ativada` fica só para campanha
  `active`.
- Na receita §13, ler `status_campanha`. Na skill, acrescentar "Volta / reativa a campanha" → `RESUMO-ATIVACAO`
  inteiro → `ob_cx_activate`.
- No `sql-receitas §9`, escrever que campanha de conexões **não** volta pelo `UPDATE` do §7.
- Na `035`, um caso: ativar → pausar → ativar de novo, que tem de reconferir (e recusar com `bloqueia > 0`).

**M2. "Não contatar": a fala promete "não recebe mais nada", e um link `ACoA…` é gravado como `registrado` sem casar
com ninguém**

Evidência:

- `mensagens-conexoes.md:298-301` (`NAO-CONTATAR`) e `como-falar-com-usuario.md:194`: "Anotado: **{pessoa} não
  recebe mais nada** — nesta campanha e nas próximas análises da sua rede".
- `034:79-94`: a função grava uma linha `ob_suppression(type='linkedin_url')`. Quem a lê pela chave são a triagem e
  os vetos da carga (CX-74). O `ob_tick` a lê só por **string exata** (`ob_is_suppressed`, CX-69), e nenhum canal de
  e-mail a lê.
- `034:65-75`: a identidade é `ob_cx_linkedin_ident(url)`.
  - `ob_cx_linkedin_ident('https://www.linkedin.com/in/ACoAAB12345')` = `acoaab12345`.
  - As **811** conexões em `ob_cx_network` têm `member_id` começando com `ACoA` e `public_identifier` legível (0
    divergências entre `public_identifier` e a chave da URL pública).
  - Um link copiado da caixa de mensagens ou do Sales Navigator, na forma `/in/ACoA…`, dá `conexao_da_conta = false`
    e `na_rodada = false`, e mesmo assim volta `acao = 'registrado'`.
- `receitas-conexoes.md:443-451` e `SKILL.md:164-165` não dizem o que fazer com `conexao_da_conta = false` e
  `na_rodada = false`. A skill diz `NAO-CONTATAR` do mesmo jeito.

Cenários:

- (a) A pessoa que respondeu "não me procure mais" está também numa campanha de **e-mail** do motor, ou numa campanha
  LinkedIn de CSV cujo lead tem a URL `http://…` sem barra. Ela continua recebendo, mas ouviu da Luby, pela boca da
  dona, que não receberia mais nada.
- (b) A dona cola o link `ACoA…` da conversa. A supressão grava uma URL que nenhuma triagem e nenhum tick casam. A
  pessoa segue na campanha da rodada até alguém perceber, porque o `ob_cx_sync_supressao` também casa por chave e
  não acha nada. A fala diz "Anotado".

**O que fazer:**

- Em `ob_cx_nao_contatar`, casar também por `ob_cx_network.member_id` (comparação sem caixa) quando a chave
  começar com `acoa`, e gravar a URL da rede.
- Com `conexao_da_conta = false` **e** `na_rodada = false`, devolver `aviso: 'pessoa_nao_encontrada'`. A skill
  pergunta "não achei essa pessoa na sua rede — o link é este?" antes de dizer qualquer coisa.
- Trocar a fala para o que o banco garante: "não recebe mais nada **desta campanha**, e fica de fora das próximas
  análises da sua rede". Se a pessoa estiver em outra campanha do motor (`ob_cx_status.em_outra_campanha.agora`, ou
  um lead com a mesma chave), dizer em qual está e oferecer o `/bloqueio` ou a parada da matrícula. "Não recebe
  mais nada" só cabe quando todas as matrículas da pessoa estão paradas.
- Na `035`, casos com o link `ACoA…` de uma conexão (tem de casar) e com o link de quem não é conexão (tem de vir
  com o aviso).

**M3. A `036` não segura as invariantes centrais: a asserção de ordem da Etapa 13 é vazia e 9 de 9 mutantes extras
escaparam**

Evidência:

- `036:154-158`: `iSim = e13.indexOf("Posso colocar")`, com `ok(iSim < 0 || iSim > iConf, …)`. A Etapa 13 só tem
  "posso colocar no ar?" em minúscula (`SKILL.md:151`), então `iSim = -1` e a asserção passa sempre. É a lição
  "ordem que passa por motivo errado", escrita na própria tarefa.
- Rodei 9 mutantes numa cópia da árvore no scratchpad (a `036` dá 23/23 nela). **Todos escaparam:**
  - x1: "Posso colocar no ar?" movido para **antes** da conferência no `RESUMO-ATIVACAO`;
  - x2: a sugestão `600` virando `6000` em `COPY-PARAMETROS`, que é tela de "sim" e fica fora da lista do teste 07;
  - x3: a receita §7 trocando "sem ler o conteúdo" por "abra com Read e resuma as linhas ao usuário". O detector do
    teste 08 só olha `Read.*planilha` no `SKILL.md`;
  - x4: a receita §14 sem a sincronização (`ob_cx_sync_supressao`);
  - x5: o `SKILL.md` sem a trava 6 (nome perguntado);
  - x6: a Etapa 14 gravando sem simular;
  - x7: `APAGAR-COPIAS` trocando "apague os dois" por "pode guardar";
  - x8: o resumo sem a linha "Ficaram de fora";
  - x9: a trava 4 sem "depois do bloco `RESUMO-ATIVACAO` inteiro".

O 15/15 dos mutantes mede só os mutantes que a própria suíte escolheu. Três das quatro coisas que esta review
procurava (resumo antes do "sim", planilha fora da conversa e ativação só depois do resumo inteiro) podem ser
desfeitas no texto sem a suíte notar.

**O que fazer:**

- No 06, procurar a pergunta no bloco `RESUMO-ATIVACAO` e exigir que ela venha **depois** da tabela de
  conferência e dos parágrafos "não volta" e "pausar".
- Estender o detector do 08 à receita e às mensagens (`Read`, "abra", "resuma", "leia o arquivo").
- Pôr `COPY-PARAMETROS` e `CADENCIA-E-NOME` no 07, ou travar os literais `2`/`600`/`4` contra a tabela de decisões
  do `SKILL.md`.
- Travar a trava 4 e a trava 6 por conteúdo.
- Exigir `ob_cx_sync_supressao` na §14 e "Ficaram de fora" no resumo.
- Acrescentar x1–x9 ao `036_ob_cx_skill.mutantes.mjs`.

### 🟢 Problemas Minor

**m1. O resumo mostra "em outra campanha" da TRIAGEM, não de agora** — `mensagens-conexoes.md:274`
(`{em_outra_campanha.pessoas}`). O `ob_cx_status` devolve as duas coisas: o campo de cima (`fonte: triagem`) e o
`agora` (CX-71, a correção do m5 da 7.0). No dia da ativação, o número da triagem pode estar dias desatualizado.
**Fazer:** usar `{em_outra_campanha.agora.pessoas}` e, quando os dois diferirem, mostrar também o da triagem.

**m2. `APAGAR-COPIAS` afirma "Eu já apaguei o arquivo do nosso servidor" sem condição** — `mensagens-conexoes.md:199`.
O `import` da `ob-cx-sheet` devolve `avisos: ["purga_incompleta"]` quando o Storage falha (`ob-cx-sheet/index.ts:383`).
A receita §7 não cita esse aviso. Nesse caso o arquivo só sai no cron das 7:45 UTC (até 24 h), e a fala de LGPD diz
o contrário. **Fazer:** a receita lê `avisos`; com `purga_incompleta`, a fala vira "o arquivo sai do nosso servidor
até amanhã".

**m3. `035`: três asserções que passam sem provar o que dizem, e uma que já não reproduz**

- **04, bloco 12** (`ob_cx_build_campaign` da receita): roda contra a rodada **já construída**, então volta
  `ja_construida` (`031:392`) **antes** de o `p_cadencia` ser lido (`031:412+`). As chaves `toques` e
  `intervalo_dias_uteis` da receita nunca passam por essa asserção. Hoje elas só batem por coincidência com a
  fixture.
- **04, blocos 8–11:** aceitam **qualquer** `22023`, sem conferir o código.
- **08** (hífen): confere só `copia_fixa_nao_confere`, não **qual** número caiu.
- **16** (`c_md5_fora`, 389 corpos): às 13:11 UTC foi aplicada a migration `li_buscar_conexoes`, que cria
  `public.li_buscar_conexoes`. Agora são **390** corpos e `29485d53…`, então a `035` dá 15/16 se rodar hoje. Não é
  defeito da 8.0, mas o 16/16 deixou de ser reproduzível.

**Fazer:** rodar o bloco 12 numa rodada em `revisao2` com `p_dry_run => true`. Fixar o código esperado de cada bloco.
No 08, exigir `tokens=[]` no motivo. Recalcular `c_md5_fora`, ou restringir o 16 às funções que a 8.0 poderia ter
tocado.

**m4. Contagem de contas escrita em cinco docs já desmentida pelo banco** — base `SKILL.md:51`, `copy-guia.md:253`,
`contrato-motor.md:192-193`, `criar-campanha-outbound/SKILL.md:49`, README CX-17/CX-76 e `conexoes/CLAUDE.md:202`
("9 `us` e 1 `br`", "10 ativas"). Hoje há **8 `us`** ativas: a Leticia Faccin foi desativada às 13:31 UTC. O "conferido
em 16/10" deixa a data clara. Mas a lição da 9.0 do engajamento era não copiar número volátil para texto que a
skill lê como fato. **Fazer:** trocar por "quase todas `us`, só uma `br` hoje — leia `li_senders`" e deixar a
contagem só no registro datado do README.

**m5. `ob_cx_activate` não reconfere o texto aprovado (md5) nem as matrículas em `paused_sender`** — `033:109-153`.
A conferência prova o token e o tamanho, não o **conteúdo**. Uma escrita em `ob_leads.variables` entre a montagem e
a ativação passaria. E `leads_em_voo`/`v_voo` contam `active`/`waiting` (e `enrolled`), não `paused_sender`. Há 370
matrículas `paused_sender` no motor. Uma delas, ao voltar, envia sem ter sido conferida. **Fazer:** recalcular
`ob_cx_copy_md5` das chaves `cx…_tN` dos leads carregados contra `ob_cx_round_items.copy_md5`, e contar
`paused_sender` como em voo.

**m6. `ob_cx_nao_contatar` exige uma rodada e só olha a campanha dela** — `034:60-87`, `SKILL.md:164`. A receita não
diz **qual** `round_id` passar quando há várias rodadas da conta, ou nenhuma aberta. A busca de matrícula é só na
campanha **desta** rodada. Se a pessoa estiver na campanha de outra oferta da mesma rede, `proximo` vem `null` e a
parada fica para o cron (até 30 min, com a campanha no ar). **Fazer:** a receita escolhe a rodada mais recente da
conta da pessoa; a função conta as matrículas da pessoa em **todas** as rodadas da conta e devolve as rodadas a
sincronizar.

**m7. A `08_task.md` diz "commit local", mas não há commit** — `08_task.md:154`. `git log main..HEAD` está vazio, e
`HEAD` = `main` = `d3ddf89`. Tudo está como alteração não commitada. **Fazer:** corrigir o texto, ou fazer o commit
local que o texto descreve.

**m8. Número fixo em exemplo de tela de "sim" na skill de criar** — `criar-campanha-outbound/SKILL.md:348` ("549
caracteres… limite… 600"). O modelo tende a repetir o exemplo. **Fazer:** trocar por `{maior_texto}`/`{msg_char_limit}`.

**m9. Recusas e campos sem tradução**

- A §11 não traz `janela_indefinida` (`031:459`), `fase_invalida` nem `autor_obrigatorio`.
- O `OFERTA-CAMPOS` diz "seis coisas", mas o `OFERTA-CONFIRMA` (`mensagens-conexoes.md:71-82`) mostra cinco e omite
  o **apelido** (`p_id`). Numa edição, um apelido sugerido diferente **cria** uma oferta nova em vez de editar.

**Fazer:** acrescentar as linhas; incluir o apelido na confirmação e dizer "editar" ou "criar".

**m10. Pedido de apagar os dados não tem rota** — `SKILL.md` § "O que esta skill NÃO faz". O README (CX-20) registra
que apagar o lead não esquece a pessoa (`ob_cx_network`, `ob_cx_profiles`, `ob_cx_round_items`). Se a dona repassar
"apaguem os meus dados", a skill não diz que não faz nem para quem encaminhar. **Fazer:** uma linha "apagar os
dados de alguém → não faço; chame quem mantém o motor (CX-20)".

### Fora do escopo da 8.0 (registro, não achado)

- **Aplicado no banco depois da 8.0, sem arquivo no repositório.**
  - Migrations `li_first_connections` (13:10 UTC) e `li_buscar_conexoes` (13:11).
  - A edge `li-first-connections` v1.
  - Uma tabela nova com o `raw jsonb` das conexões de 1º grau, que duplica a `ob_cx_network`, e uma RPC
    `security definer` que lê o `LI_PUSH_SECRET` e chama HTTP de forma síncrona.

  Isso é o que derruba a `035`/16 (m3). Vale um registro em `INDEX.md` e uma decisão de LGPD sobre a cópia crua.
- **A conta Leticia Faccin foi desativada às 13:31 UTC com 1 campanha `active` associada.** O `CLAUDE.md` da raiz
  diz para nunca desativar remetente com matrícula.

## ✅ Destaques Positivos

- **A decisão 6 da spec saiu do texto e foi para o banco.** `ob_cx_activate` repete todas as conferências e recusa
  com códigos estáveis. A skill continua mostrando os números antes, como primeira camada.
- **`dry_run` padrão `true` com autor obrigatório** nas duas RPCs novas, inclusive recusando o autor default. Nas
  duas, o evento sai sem nome nem URL (`035`/14 confere).
- **Nomes diferentes de propósito** para comando e skill, com a `036`/02 travando os dois sentidos.
- **Elo receita ↔ suíte de banco nos dois sentidos:** os 17 blocos SQL e as 15 assinaturas são literais da `035`,
  conferidos byte a byte pela `036`/11–12. As naturezas de erro também batem nos dois sentidos com as 4 edges.
- **O "Simulei" é sempre uma leitura**, e a tela de custo e tempo da leitura dos perfis vem inteira do `plan`.
- **A correção da janela `us` (9–19, não 9–18)** foi achada lendo `li_market_config` e corrigida em todos os
  lugares, com a explicação de onde vinha o erro (default de `ob_campaigns`).
- **`como-falar-com-usuario.md` ganhou a seção da planilha** ("tirar a linha é tirar a pessoa", "a cópia no
  Drive é sua"), que serve a qualquer skill futura de revisão por arquivo.
- **A Etapa 13 trata `bloqueia = 0` sozinho como insuficiente** e manda mostrar o resumo inteiro de novo depois
  de resolver o que falhou.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL/plpgsql: `security definer` + `search_path` + `lock_timeout`, recusas `22023` nomeadas, `dry_run` default `true`) | ✅ |
| Contrato do motor (nada vivo tocado, sem gatilho, sem `pg_net`) | ✅ |
| Skill fina / base primeiro / sem caminho relativo / sem duplicar o contrato | ✅ |
| UX (`como-falar-com-usuario.md`): sem jargão, decisões expostas com padrão e pergunta | ✅ (m1, m9) |
| Ativação só com os três números e o resumo | ⚠️ (M1: a retomada) |
| LGPD (planilha fora da conversa, purga, não contatar) | ⚠️ (M2, m2, m6, m10) |
| Docs × banco | ⚠️ (m4, m7) |
| Testes | ⚠️ (M3, m3) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `08_task.md` | Situação |
|---|---|
| `/plugin` 0.7.0; o gatilho em linguagem natural cai na skill | ✅ (integração por `claude -p --plugin-dir`, como registrado; a barra não foi provada) |
| A rodada inteira sem SQL na tela e sem esconder as sete decisões | ✅ |
| Nenhuma fase avança sem "sim"; a ativação não é oferecida com `bloqueia > 0` | ✅ na primeira ativação; ❌ na retomada depois de pausa (M1) |
| Nenhuma afirmação nova nos docs contradiz o banco | ⚠️ certo às 12h; a contagem de contas já mudou (m4) |
| Nenhum caminho relativo entre skills; contrato não duplicado | ✅ |
| Suítes verdes e nada publicado | ✅ nada publicado; ⚠️ a `035` não reproduz mais o 16/16 (m3) e a `036` deixa passar 9/9 mutantes (M3) |

## Recomendações

1. **M1, antes de a 9.0 ativar o piloto.** Ensinar a retomada ao `ob_cx_activate` e à skill, e deixar o `UPDATE …
   'active'` fora do caminho das conexões. Acrescentar o caso pausar → retomar na `035`.
2. **M2, antes do piloto.** Casar o link `ACoA…` por `member_id`, avisar quando a pessoa não for achada, e dizer na
   fala só o que o banco garante.
3. **M3.** Consertar a asserção vazia do 06, ampliar os detectores 07/08 e acrescentar x1–x9 aos mutantes.
4. **m1, m2, m6:** `agora` no resumo, `purga_incompleta`, e o "não contatar" olhando todas as rodadas da conta.
5. **m3:** o bloco 12 numa rodada em `revisao2`, códigos fixados e `c_md5_fora` recalculado. Depois, re-rodar a
   `035` no envelope com md5.
6. **m4, m5, m7–m10:** os textos e o md5 na ativação.
7. Fora do escopo: registrar `li_first_connections`/`li_buscar_conexoes`/`li-first-connections` no `INDEX.md`, com
   a decisão de LGPD sobre o `raw`.

## Veredito

**APROVADO COM RESSALVAS.** A 8.0 entrega o que se propôs, e a camada que importa está no banco:

- a skill conduz as 15 etapas com parada e simulação;
- a planilha nunca passa pela conversa;
- as falas estão sem jargão e sem número de cor nas telas medidas;
- a primeira ativação só acontece pelo `ob_cx_activate`, que reconfere os três números e a reconferência no
  instante de ligar;
- nada vivo do motor mudou, e nada foi publicado.

As ressalvas são de **depois do primeiro "sim"**:

- a campanha pausada não tem caminho certo de volta (M1);
- o "não contatar" promete mais do que grava e aceita um link que não casa com ninguém (M2);
- a suíte de texto não pegaria a regressão das invariantes que esta tarefa existe para proteger (M3).

**M1 e M2 têm de estar fechados antes de a 9.0 colocar o piloto no ar.**

---

## Tratamento (16/10/2026, mesmo dia)

Delta `037_ob_cx_review_8_0.sql` (`ob_cx_activate_v2_review`, md5 de `schema_migrations` = arquivo `79709393…`; só
`create or replace` das duas funções da 8.0, ACL preservada, corpos vivos que elas leem com o mesmo md5).

| Achado | Tratamento | Prova |
|---|---|---|
| **M1** campanha pausada sem caminho de volta | `ob_cx_activate` aceita rodada `ativada` com campanha `paused` como **retomada** (mesmas conferências, `campanha_retomada`, `went_live_at` e fase intactos); `ja_ativada` só com a campanha `active`. Receita §13 e §0 com a retomada; "Rodadas abertas" acha a rodada `ativada` com campanha pausada; skill com "Volta / reativa a campanha" → Etapa 13 inteira; trava 4 com "volta ao ar pelo mesmo caminho"; `sql-receitas.md §9` proíbe a volta pelo `UPDATE … 'active'` do §7 | `035`/18 (ativa → pausa → simula `retomada` → recusa com limite baixo → retoma → `ja_ativada` → arquivada recusa); `036`/23; mutantes x11, x12 |
| **M2** "não contatar" promete mais / `ACoA…` não casa | `ob_cx_nao_contatar` resolve `/in/ACoA…` pelo `member_id` da rede; fora dela, `url_de_membro`; fora da rede e da rodada, `aviso: pessoa_nao_encontrada` (bloco `PESSOA-NAO-ENCONTRADA`, confirmar antes de gravar); devolve `rodadas_a_sincronizar` e `outras_campanhas`. Fala: "não recebe mais nada **desta campanha**", e as outras campanhas pelo nome; o mesmo na regra de linguagem | `035`/19, `035`/20; `036`/19; mutante x10 |
| **M3** `036` frouxa | ordem real no `RESUMO-ATIVACAO` (pergunta depois da tabela e dos dois avisos, uma vez só); números das telas de sugestão contra a tabela de decisões; detector de "ler a planilha" na receita e nas mensagens; travas 4, 6 e 7 por conteúdo; etapa 14 simula; §14 com a sincronização; "Ficaram de fora" no resumo; x1–x9 nos mutantes | `036` **24/24**, **27/27** mutantes |
| **m1** em outra campanha da triagem | o resumo mostra `{em_outra_campanha.agora.pessoas}` e, ao lado, o da triagem | `036`/06 |
| **m2** "já apaguei" sem condição | receita §7 lê `avisos`; `APAGAR-COPIAS` com o caso `purga_incompleta` (limpeza automática em até 24 h) | `036`/19 |
| **m3** `035` frouxa / não reproduzia | códigos exatos dos blocos 8–11; bloco 12 numa rodada **não** construída (simula de verdade); a 08 exige `copy_fixa=false tokens=[]`; a 16 passou a conferir os 8 corpos que a 8.0 lê + nenhum chamador fora da feature (o md5 de todas as funções deixou de servir com a função de outra frente) | `035` **20/20** (`48d24268…`) |
| **m4** contagem de contas em 5 docs | base, `copy-guia`, skill de criar: "leia `li_senders`"; contrato aponta para o registro datado (CX-76, que registra a desativação das 13:31) | `036`/20 |
| **m5** ativação sem conferir o texto / `paused_sender` | confere `copy_md5` de cada lead que ainda pode receber (inclusive `paused_sender`) e o limite de cada toque; **e corrige um defeito achado aqui**: a contagem "em voo" agora usa a definição do `ob_copy_fixa_status` (sem opt-out) — a v1 recusaria para sempre depois de um opt-out sincronizado com a campanha pausada | `035`/17, `035`/18 |
| **m6** qual rodada / só a campanha da rodada | receita §14 diz qual rodada passar; a função olha todas as rodadas da conta | `035`/20 |
| **m7** "commit local" sem commit | commit local feito na branch `feat/conexoes-plugin-0.7.0` | `git log` |
| **m8** 549/600 fixos na skill de criar | `{maior_texto}`/`{msg_char_limit}` | — |
| **m9** recusas e apelido | §11 com `janela_indefinida`, `fase_invalida`, `autor_obrigatorio` e as de "chame quem mantém"; `OFERTA-CONFIRMA` com o apelido e "criar/editar" | — |
| **m10** pedido de apagar dados | skill: "Apaguem os dados de Fulano" → não faço; registro o não contatar e encaminho a quem mantém o motor | `036`/19 |

**Fora do escopo** (registrado no `README.md`, sem ação aqui): `li_first_connections`/`li_buscar_conexoes`/`li-first-connections`
entraram no banco em 16/10 sem arquivo no repositório, com `raw jsonb` das conexões — decisão de LGPD da dona; e a conta desativada
às 13:31 UTC tem campanha ativa ligada.

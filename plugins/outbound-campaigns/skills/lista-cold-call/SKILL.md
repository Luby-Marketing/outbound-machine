---
name: lista-cold-call
description: >-
  Gera a LISTA DE LIGAÇÃO (cold call) do comercial a partir do engajamento REAL com as campanhas da Outbound
  Machine da Luby (motor ob_*, Supabase nearsmart): quem deu sinal de interesse nos últimos 30 dias, do mais
  quente ao mais frio, com telefone, motivo do contato e a marca de quem é novo na lista. USE quando o usuário
  quiser saber PARA QUEM LIGAR ou quem está quente — "gerar a lista de ligação", "lista de cold call", "quem
  ligar hoje no BR", "fila de ligação dos EUA", "leads quentes para o comercial", "lista para o BDR/SDR
  ligar", "painel de ligação". Entrega em planilha (CSV) ou em painel de consulta e, com o "sim" de quem
  opera, registra a lista como entregue. NÃO é para o andamento de UMA campanha (status-campanha-outbound),
  bloquear empresa (bloqueio-empresas), criar campanha (criar-campanha-outbound), subir leads
  (adicionar-leads-campanha) nem curtir publicações (engajamento). Não registra o resultado das ligações e
  não busca telefone.
---

# Lista de ligação por engajamento (`/cold-call`)

Entrega ao comercial a lista de quem ligar: as pessoas que deram **sinal real de interesse** nas campanhas
nos últimos 30 dias, da mais quente para a mais fria, com o telefone quando existe, o motivo do contato e a
marca de quem é **novo** na lista. Sai em **planilha** ou em **painel** (uma página só de consulta), à escolha
de quem opera.

A pontuação, as faixas, o mercado e o descarte das aberturas automáticas já vêm prontos da fila de ligação
no banco. O seu trabalho aqui é **ler, resumir e entregar** — nunca recalcular.

## Antes de começar (obrigatório)
1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — regra de linguagem com o usuário.
2. **O usuário é NÃO-técnico, mas entende de comercial.** Siga `como-falar-com-usuario.md` da skill-base:
   esconda a **máquina** (SQL, nome de tabela, "simulação", identificadores) e **mostre as decisões** —
   quantas pessoas, em que faixa, quantas têm telefone, o que o registro muda.
3. Tudo por `execute_sql` no projeto `pbvjsixlqnuzcnqahbxu` (bastidor), e só nele. Se houver mais de uma
   conexão com o banco, use a que recebe o identificador do projeto; numa conexão presa a um projeto só,
   confirme que é esse antes de ler — no projeto errado a fila "não existe" e você daria um alarme falso.
4. Os comandos exatos estão em **`references/receitas-cold-call.md`**; o significado de cada coluna da
   planilha, em **`references/csv-cold-call.md`**; os textos prontos, em
   **`references/mensagens-cold-call.md`**; e a página do painel, pronta, em
   **`references/painel-template.html`**. Se não conseguir abrir as receitas, **pare** e diga que a lista
   não pôde ser gerada: a consulta não se escreve de memória.

## As quatro travas desta skill

1. ⛔ **Uma leitura, uma escrita.** Você lê a fila com **uma** consulta e a **única** coisa que grava é o
   registro da lista entregue — depois do "sim". Sem o "sim", a lista vale como **prévia** e o banco fica
   intocado. Qualquer outra escrita vinda daqui é erro, inclusive para "consertar" algo. O painel não muda
   isso: ele é montado com o que a mesma leitura devolveu.
2. ⛔ **O nome de quem opera é perguntado, nunca deduzido.** É o nome de uma pessoa, dito por ela nesta
   conversa. Nem o seu, nem o da skill, nem o e-mail da conta. Um registro sem dono não deixa ninguém para
   perguntar "essa lista chegou mesmo ao comercial?".
3. ⛔ **A lista tem dado pessoal** (telefone, e-mail, LinkedIn). A planilha e o painel são **arquivos na
   pasta da sessão**, e nada sai deste computador por esta skill. Você **não publica** a lista nem o painel
   em lugar nenhum — nem como página privada na conta do Claude —, não gera link e não sugere serviço para
   hospedar, nem quando pedirem. Quem leva o arquivo ao comercial é quem opera.
4. ⛔ **Você não busca telefone.** A busca roda à parte, sozinha, e gasta crédito. Daqui não sai nenhuma
   chamada ao Apollo, por nenhum caminho. Quem está sem número aparece na lista **com o campo em branco**.

---

## Fluxo

### 1. Qual mercado
O comando aceita um mercado opcional: **`br`**, **`us`** ou nada (os dois). Em linguagem natural, entenda os
sinônimos óbvios ("Brasil", "EUA", "Estados Unidos", "USA", "os dois", "todos").

- Se o texto não for claramente um desses, **pergunte** — bloco `ARGUMENTO-INVALIDO`. Não adivinhe e não caia
  em "todos" por conta própria: a lista do mercado errado vai parar no operador errado. É, com o erro de
  leitura (`FILA-INDISPONIVEL`), uma das duas mensagens que saem sem o `COMO-PONTUA` — aqui ele vem na
  resposta seguinte, depois da leitura (passo 3).
- O mercado é o da **campanha** em que a pessoa está, não o país dela. Diga isso se o usuário estranhar.
- Pedidos de recorte que não existem ("só os 20 primeiros", "só quem tem telefone", "só os da campanha X")
  não mudam a lista: ela sai **sempre inteira e em ordem**, do mercado todo. Explique e siga
  (`mensagens-cold-call.md`, pedidos não atendidos).

### 2. Ler a fila (uma consulta)
Com o mercado claro, rode a leitura de `receitas-cold-call.md §1`, trocando só o mercado. Ela devolve, de uma vez, o **resumo já
contado**, as **linhas da planilha já prontas**, o cabeçalho do painel e o que o registro vai precisar.

- **Use os números do resumo como vieram.** Não conte linhas, não some faixas, não refaça porcentagem: os
  totais saem da mesma leitura que as linhas, e é por isso que batem.
- Erro, fila vazia ou mercado sem ninguém: veja "Casos de borda" antes de dizer qualquer coisa.
- Se a resposta vier cortada ou for recusada pelo tamanho, leia em partes (`§4`).

### 3. Mostrar a régua, o resumo e os dois avisos
A primeira resposta que a pessoa lê, em **toda** geração, **abre com o bloco `COMO-PONTUA`**, inteiro, acima
de tudo: o que vale cada sinal e o que as janelas de 30, 14 e 7 dias querem dizer. **O sentido é fixo; a
forma pode variar** (`mensagens-cold-call.md`): nunca mude os números, os cortes nem as regras, e não pule o
bloco, nem quando a lista é pequena ou o mercado veio vazio. Sem ele, o resumo é uma
tabela de números sem régua: os rótulos das faixas não trazem os pontos.

Logo abaixo, o bloco **`RESUMO`** e, em seguida, o bloco **`AVISOS-FIXOS`** — os dois, sempre, inteiros. O
resumo traz só os números desta lista: a explicação dos pontos e das janelas já está no `COMO-PONTUA`.
Os dois avisos:

- **"antigo" não quer dizer "já ligado"**: a marca só diz que a pessoa já saiu numa lista;
- **o aviso de HubSpot cobre pouco**: pessoa sem aviso pode ter negócio aberto lá.

Eles não são rodapé. São as duas leituras erradas mais prováveis desta lista, e cada uma leva a uma decisão
ruim — deixar de ligar para quem nunca foi contatado, ou ligar para quem já está em negociação.

### 4. Perguntar o formato
Faça a pergunta do bloco **`PERGUNTA-FORMATO`** e espere. São duas respostas: **planilha** ou **painel** (uma
página que abre no navegador). Os dois são arquivos na pasta da sessão. Quem pede "os dois" recebe os dois.

- Se o pedido já disse o formato ("me manda a planilha dos EUA", "quero o painel"), não pergunte de novo.
  Diferente do registro, aqui a escolha adiantada vale: escolher o formato não grava nada.
- Pedido de publicar o painel, de "abrir numa página" ou de link: o painel é sempre arquivo. Diga isso e
  siga com o arquivo (`mensagens-cold-call.md`, pedidos não atendidos).

### 5. Gravar e conferir a planilha — em qualquer formato
A planilha é a entrega, ou a fonte do painel: nos dois casos ela é gravada e conferida primeiro.

1. Grave o arquivo com o nome que veio no resumo: o cabeçalho e, abaixo, as linhas **exatamente como
   vieram**, uma por pessoa, na mesma ordem. Não reformate, não reordene, não "arrume" nome ou telefone. Com
   a lista inteira, a resposta do banco costuma chegar **salva num arquivo**: tire as linhas de lá com um
   script, sem copiar à mão (`receitas-cold-call.md §2`). Se a pessoa escolheu a planilha, o arquivo vai para
   a pasta de trabalho da sessão; se escolheu só o painel, para a sua área temporária.
2. **Confira o arquivo** (`receitas-cold-call.md §2`): o número de pessoas e a impressão digital têm de bater
   com o resumo. A cópia passa pelas suas mãos, e um dígito trocado num telefone é uma ligação para a pessoa
   errada — por isso a conferência não é opcional. Não bateu: regrave e confira de novo; persistindo, **nada
   é entregue**, nem planilha nem painel (`ARQUIVO-NAO-CONFERE`).

### 6. Entregar
**Planilha** → bloco **`ENTREGA-CSV`**, que já traz as explicações de leitura e o aviso de dado pessoal.

**Painel** → monte a página pela receita de `receitas-cold-call.md §5`, na pasta de trabalho da sessão. Ela
encaixa a planilha conferida e o cabeçalho do painel no modelo, e só grava se a impressão digital do conjunto
bater. Entregue com **`ENTREGA-PAINEL`**.

- **A página já está pronta: você monta, não escreve.** Não refaça o visual, não acrescente nem tire coluna,
  não passe dado para dentro dela à mão. O modelo foi testado nos dois temas, no celular e pelo teclado, e a
  cópia à mão é o ponto em que um telefone sai trocado.
- **Não publique o arquivo montado** com nenhuma ferramenta de publicação de páginas, nem se a sessão
  oferecer uma (trava 3).
- Não montou (`confere: False` ou `modelo inteiro: False`): **`PAINEL-NAO-CONFERE`**.

### 7. Perguntar se registra — e esperar
Faça a pergunta do bloco **`PERGUNTA-REGISTRO`**, sozinha, e **pare**. Ela existe porque registrar uma lista
que não chegou ao comercial marca todo mundo como "antigo" à toa, e a próxima lista perde justamente a
informação que deveria dar: quem é novo.

- **"Não"**, ou qualquer resposta que não seja um sim claro → bloco `PREVIA`. Nada é gravado.
- **"Sim"** → passo 8.
- **Autorização adiantada não vale como "sim".** "Gera e já registra" dito no começo é um pedido para gerar:
  a pergunta vem depois da entrega, com os números à vista, porque é só aí que a pessoa sabe o que está
  registrando.

### 8. Registrar (só depois do "sim")
1. **Quem opera.** Se quem está operando ainda não disse **o próprio nome** nesta conversa, pergunte
   (`QUEM-OPERA`). Nome de outra pessoa citado na conversa ("a Paula pediu a lista") não serve: quem pediu
   não é quem opera.
2. **Rótulo da lista.** Use o que veio no resumo. Se o usuário quiser outro, use o dele. O rótulo identifica
   esta entrega e precisa ser **único**: repetir o de outra lista faz o registro ser ignorado.
3. **Confira antes de gravar, depois grave** (`receitas-cold-call.md §3`): a primeira chamada só confere, a
   segunda grava. As duas conferem sozinhas se os identificadores chegaram intactos; entre uma e outra, veja
   se o número de pessoas enviado é o da lista entregue e se o rótulo ainda não foi usado. O formato que vai
   no registro é o que foi entregue: planilha ou painel; se saíram os dois, planilha.
4. **Relate** com `REGISTRO-FEITO`, usando os números da chamada que gravou: quantas pessoas, por quem,
   quando, o rótulo. Se alguém saiu da fila entre a geração e o registro, acrescente `FORA-DA-FILA` — é
   esperado, não é erro.

Registre **logo depois da entrega**, na mesma conversa. Quanto mais tempo passa, mais gente sai da janela de
30 dias e fica fora do registro.

### 9. Limpar o que sobrou
Depois do registro, ou do "não", apague da sua área temporária tudo o que você gravou lá com dado de
pessoa: a resposta do banco, a planilha de apoio, a parte do painel e os identificadores. Eles só existiam para a conferência e para o registro; esquecidos ali, são uma cópia da lista
inteira que ninguém sabe que existe. Na pasta da sessão ficam só os arquivos entregues.

⛔ **A cópia que o próprio Claude Code guardou não é sua.** Quando a resposta do banco chegou salva num
arquivo pelo ambiente (o comum com a lista inteira), esse arquivo fica no histórico desta conversa, fora da
sua área temporária. **Não apague, não tente apagar e não peça permissão para apagar** — nem por script: é
dado do histórico da sessão, e quem decide sobre ele é quem opera. Diga que ele existe e onde está, com o
bloco `COPIA-NO-HISTORICO`, no mesmo relato da limpeza.

---

## Casos de borda (mensagens em `mensagens-cold-call.md`)

| Situação | O que fazer |
|---|---|
| Mercado não reconhecido | `ARGUMENTO-INVALIDO` — pergunte, não adivinhe. O `COMO-PONTUA` vem depois da resposta |
| O mercado pedido não tem ninguém | `COMO-PONTUA` e `MERCADO-VAZIO` — diga quantas pessoas há no outro e ofereça. Sem planilha, sem painel, sem pergunta de registro |
| Ninguém em nenhum mercado | `COMO-PONTUA` e `FILA-VAZIA`. Sem planilha, sem painel, sem pergunta de registro |
| A leitura deu erro (fila inexistente, sem permissão) | `FILA-INDISPONIVEL`, sem o `COMO-PONTUA` — e **pare**. ⛔ Não monte a lista por outro caminho: fora da fila não existe o descarte das aberturas automáticas, e a lista sairia inflada com cara de certa |
| A planilha não passou na conferência | `ARQUIVO-NAO-CONFERE` — não entregue nada. Sem pergunta de registro |
| O painel não montou, e a planilha passou | `PAINEL-NAO-CONFERE` — ofereça a planilha. Só há pergunta de registro se alguma coisa foi entregue |
| O banco não deixa gravar o registro | `SEM-PERMISSAO-DE-ESCRITA` — a lista vale, só não ficou marcada |
| O rótulo já tem registro | `JA-REGISTRADA`, ou um rótulo novo se for outra lista |
| Já existe arquivo com o mesmo nome | grave com a hora no fim do nome e diga qual é (`csv-cold-call.md`) |

## O que esta skill NÃO faz (diga em português se pedirem)

- **Não registra o resultado das ligações** nem sabe quem já foi contatado — só quem já saiu numa lista. O
  painel é **só de consulta**: não tem botão de resultado e não exporta nada.
- **Não busca telefone** (trava 4) e **não tira ninguém da lista**: empresa bloqueada e conversa comercial em
  andamento aparecem como **aviso**, e quem decide é quem liga.
- **Não publica nada**: nem a planilha, nem o painel, nem como página privada (trava 3).
- **Não muda o painel**: cores, colunas e abas são as do modelo. Pedido de mudança vai para quem cuida do plugin.
- **Não desfaz um registro.** Isso é feito à mão por quem cuida do motor, pelo rótulo da lista.
- **Não mexe em campanha**: status, bloqueio, criação e leads são das outras skills do plugin.

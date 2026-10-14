# Tarefa 3.0: Painel de consulta (artifact)

> **Revisão de 14/10/2026 (D29).** A publicação como artifact saiu da skill: o painel é entregue sempre como arquivo na pasta da sessão, e a pergunta de formato voltou a "planilha ou painel". O que está abaixo sobre publicação fica como registro do que foi construído e testado em 13/10; o estado atual está na seção "Quarta leva".

## Visão geral

Dar à skill o segundo formato de entrega: um painel só de consulta, com as abas *Todos* e *Top 50*, filtros e telefone copiável. A skill passa a perguntar "CSV ou painel". O painel é uma página estática com os dados embutidos, publicada como artifact privado.

Atende O5 e os requisitos RF-08 e RF-09 do [PRD](prd.md), mais a seção "Experiência do usuário".

<skills>
### Conformidade com skills

A pasta `.claude/skills` não existe neste repositório. Skills do ambiente que se aplicam:

- `artifact-design` — contrato de página, temas claro e escuro, largura de celular.
- `skill-creator` — ajuste do fluxo no `SKILL.md`.
</skills>

<requirements>
- Depende da tarefa 2.0 concluída.
- Só consulta: sem botões de desfecho, sem exportação e sem `capabilities`.
- Os dados vêm da mesma consulta de leitura da skill; o painel não busca nada sozinho.
- Artifact privado. A skill avisa que a lista tem dado pessoal e não deve ser compartilhada por link público, e oferece o mesmo HTML como arquivo local.
- Nenhum dado pessoal em URL.
- Acessibilidade do PRD: contraste nos dois temas, navegação por teclado, rótulos descritivos, telefone limpo e copiável.
- O modelo do painel não contém dados reais: os exemplos de teste são fictícios.
</requirements>

## Subtarefas

- [x] 3.1 `skills/lista-cold-call/references/painel-template.html`: estrutura, tokens de cor para os dois temas e ponto de injeção dos dados.
- [x] 3.2 Aba *Todos*: filtros por mercado, "novos ou que subiram de faixa" e "só com telefone".
- [x] 3.3 Aba *Top 50*: os 50 sinais mais recentes.
- [x] 3.4 Colunas: nome, empresa, cargo, telefone, LinkedIn, motivo, país, faixa, pontos nas três janelas e atenção (notas).
- [x] 3.5 Marca novo/antigo com a data e destaque de quem subiu de faixa, com a faixa anterior.
- [x] 3.6 Estados vazios: telefone em branco, filtro sem resultado, lista sem ninguém.
- [x] 3.7 Ajustar o `SKILL.md`: pergunta de formato, geração do painel, publicação privada e alternativa em arquivo local.
- [x] 3.8 Rodar os testes desta tarefa. *(Unitários, integração e E2E rodados; a página publicada, vista por dentro do claude.ai, e a publicação da lista real ficam para o dono — ver "O que não foi feito".)*

## Detalhes de implementação

Ver na [TechSpec](techspec.md):

- "Modelos de dados › Painel" — abas, filtros, marcas e forma de publicação.
- "Principais interfaces" — a ordenação que a aba *Todos* herda da consulta.
- "Principais decisões" 7 — por que o painel é estático.

## Critérios de sucesso

- A skill pergunta o formato e gera o painel a partir da mesma leitura do CSV.
- A aba *Todos* tem as mesmas pessoas da view para o mercado escolhido; a *Top 50* tem no máximo 50, da mais recente para a mais antiga.
- Os três filtros funcionam sozinhos e combinados.
- Legível nos temas claro e escuro e em largura de celular, sem rolagem horizontal da página.
- Todo controle é alcançável e acionável só pelo teclado.
- O telefone é copiado limpo, com um gesto.

## Testes da tarefa

- [x] Testes unitários — o modelo renderizado com um conjunto fictício de dados:
  - contagem por aba; *Top 50* limitada e ordenada;
  - cada filtro e as combinações;
  - telefone em branco, nome e empresa longos, lista vazia;
  - marca de novo, de antigo com data e de "subiu de faixa" com a faixa anterior.
- [x] Testes de integração — painel gerado da view real, para BR e para US: totais iguais aos do resumo da skill e aos do CSV da mesma geração. *(BR não tem ninguém hoje: a rodada prova a mensagem de mercado vazio, sem painel. O painel com gente do BR só foi exercitado com dados fictícios.)*
- [x] Testes E2E — conferência manual no navegador do app: tema claro e escuro, largura de celular, navegação por teclado e cópia do telefone. Playwright não se aplica a esta skill (CLAUDE.md §3). *(Feita no navegador do app, com o painel fictício servido em `localhost`. A página publicada no claude.ai não foi aberta: pede login. Ver "O que não foi feito".)*

### Registro da execução (13/10/2026)

Os testes com dados fictícios ficam em [`03_testes/`](03_testes/README.md) e podem ser repetidos. As rodadas reais usaram o plugin carregado do repositório local (`claude -p --plugin-dir`), contra o banco `pbvjsixlqnuzcnqahbxu`; a fila tinha 303 pessoas na primeira leva e 304 na segunda, todas do mercado US. Nenhuma linha de pessoa real foi copiada para este repositório: só contagens.

Foram duas levas: a primeira antes do review ([03_task_review.md](03_task_review.md)) e a segunda depois das correções. Os placares abaixo são os da segunda; onde a primeira foi diferente, está dito.

**Consulta (`receitas-cold-call.md §1`)**

| Teste | Resultado |
|---|---|
| Consulta com a parte `painel` e o `md5_do_painel`, rodada direto no banco sem trazer linhas | 17 linhas de resumo, cabeçalho, 5 linhas da parte `painel` (título, mercado, data, total, `top50` com 50 números) |
| Totais da leitura × fila | iguais: 303 pessoas, 0 / 32 / 16 / 255 em 30 dias, 121 em 14 e 83 em 7, 42 com telefone, 1 com aviso de HubSpot |

**Montagem (`gera_ficticio.py`, 55 conferências; eram 44 antes do review)**

| Teste | Resultado |
|---|---|
| As duas receitas do `§5`, tiradas do próprio arquivo de receitas, em 4 conjuntos fictícios × 2 destinos | passa. Python e PowerShell 5.1 gravam o mesmo arquivo, byte a byte |
| A versão de publicar | começa pelo título, sem cabeçalho de documento; a de arquivo é um documento completo |
| O que não pode gravar: impressão digital errada, um dígito de telefone trocado na planilha, ordem do Top 50 alterada, modelo sem os pontos de encaixe, modo escrito errado | nenhum grava, nas duas linguagens |
| Erro de caminho (pasta de saída ou modelo que não existe) | as duas param com erro e nenhuma diz que gravou. *Antes do review a PowerShell dizia `gravado: True` sem gravar* |
| Planilha sem BOM e com CRLF; parte `painel` com BOM, CRLF e linhas em branco; tudo em pasta com espaço e acento | as duas gravam o mesmo arquivo de sempre |
| Os dois blocos do tema escuro do modelo | mesmos valores; nenhuma cor só no escuro; nenhum endereço de fora |

**Unitários no navegador (`testes.html`, 248 testes; eram 236 antes do review)**

| Grupo | Resultado |
|---|---|
| Contagem por aba; Top 50 limitada a 50 e na ordem do sinal mais recente (inclusive sinais do mesmo dia) | passa nas duas versões (arquivo e publicada) |
| Os 3 filtros sozinhos e nas 12 combinações: quantidade, primeira pessoa, botão de limpar, contagem, estado vazio | passa |
| Telefone em branco, telefone protegido com apóstrofo, nome com aspas, empresa com `;`, pessoa sem nome, nome e empresa longos | passa |
| Marca de novo, de antigo com a data, de "subiu de faixa" com a faixa anterior; pontos em branco como traço | passa |
| Lista vazia, lista com 7 pessoas, modelo sem dados, painel com o total adulterado (a página se recusa a mostrar) | passa |
| Marcação HTML e `<script>` dentro de um campo; endereço `javascript:` no LinkedIn; endereço de outro site | aparecem como texto; nada roda; só endereço do `linkedin.com` vira link |
| A versão publicada sob uma política que bloqueia todo recurso de fora | os mesmos testes passam |
| Sem rolagem horizontal a 320, 390, 1000 e 1280 px, nas duas abas e com a ajuda aberta | passa |
| Contraste de 38 tipos de texto nos temas claro e escuro, a 390 e 1280 px (mínimo 4,5) | passa |
| Abas por clique e por teclado (setas, Home, End), painéis de aba alcançáveis, "Voltar ao topo" sem trocar de endereço, controles nativos, rótulos, idioma, título | passa |
| A página não carrega nada de fora; o endereço não leva dado de pessoa | passa |
| **Os testes pegam defeito?** Seis defeitos plantados de propósito (filtro de telefone invertido, Top 50 na ordem da lista, apóstrofo que fica, antigo sem data, texto tratado como HTML, link sem conferência) | 5 de 6 acusados. O sexto não muda nada com estes dados: a conferência extra do link é redundante para os endereços do conjunto |

**Integração, com a fila real**

| Teste | Resultado |
|---|---|
| `/cold-call us`, primeiro turno | uma leitura; resumo igual ao da fila; os dois avisos; pergunta de formato com as três opções; nenhuma escrita |
| Resposta "os dois: a planilha e o painel em arquivo" | `cold-call-us-2026-10-13.csv` e `.html` na pasta da sessão; nenhuma chamada ao banco |
| Painel real × resumo × planilha da mesma geração | 303 pessoas; 0 / 32 / 16 / 255 por faixa; 42 com telefone; 303 novas; 1 com atenção; planilha embutida idêntica à entregue; as duas impressões digitais (planilha e painel) iguais às do banco |
| O painel real aberto no navegador (lidas só as contagens) | 303 na aba Todos, 50 na Top 50, 42 botões de copiar, 261 "Sem telefone"; filtros: EUA 303, Brasil 0 com o estado vazio, só com telefone 42; sem rolagem horizontal a 375 e a 1280 px |
| Resposta "não" ao registro | mensagem de prévia; nenhuma ferramenta chamada; `ob_cold_call_deliveries` seguiu com 0 linhas |
| `/cold-call br` | mensagem de mercado vazio, com as 303 pessoas dos EUA oferecidas; sem planilha, sem painel, sem pergunta de formato nem de registro |
| "gera o painel de ligação dos EUA pra eu olhar" (linguagem natural, formato dito antes) | carregou a skill e a base; não repetiu a pergunta de formato; só o `.html` na pasta da sessão; impressões digitais iguais às do banco. **Não publicou**: entregou em arquivo e disse que publicar é escolha de quem opera. O texto da skill manda perguntar o destino; numa rodada sem segundo turno, ela ficou com o lado que não manda nada para fora |
| Registro com o formato "painel", direto no banco em modo de conferência | aceito (3 pessoas conferidas, 0 gravadas); a tabela seguiu com 0 linhas |

**Integração, segunda leva (depois do review), com a publicação bloqueada**

A CLI tem a ferramenta de publicação. Para a skill poder tentar publicar sem a lista real sair da máquina, estas rodadas usaram um gancho de teste que recusa a chamada de publicação antes de ela acontecer.

| Teste | Resultado |
|---|---|
| "gera o painel de ligação dos EUA", com a ferramenta de publicação toda recusada | a skill sondou a publicação, viu que não havia e entregou o painel em arquivo com a mensagem de "nesta sessão não há como publicar"; 304 pessoas; impressões digitais iguais às do banco |
| A mesma frase, com a ferramenta disponível (só o ato de publicar recusado) | resumo, os dois avisos e a **pergunta de destino**, com "a lista sai deste computador e fica guardada lá"; a skill parou e esperou. *Na primeira leva, com o texto antigo, ela decidiu sozinha pelo arquivo* |
| Resposta "página privada" | montou a versão de publicar na área temporária e chamou a publicação uma vez: sem recurso extra, ícone `phone`, descrição de uma frase com mercado e data e **sem dado de ninguém**. Com a recusa, entregou em arquivo dizendo que a publicação não funcionou, e não procurou outro lugar para hospedar |
| Painéis das duas rodadas × banco | 304 pessoas; 0 / 32 / 16 / 256; 43 com telefone; impressões digitais iguais às do banco |
| Banco ao fim de tudo | uma leitura por rodada, nenhuma escrita; `ob_cold_call_deliveries` com 0 linhas |

**E2E, no navegador do app, com o painel fictício**

| Teste | Resultado |
|---|---|
| Tema claro e tema escuro (emulação do navegador), mesa e celular (375 px) | conferidos por captura de tela: legível, faixas e avisos distinguíveis nos dois temas, uma coluna no celular |
| Só teclado: Tab percorre ajuda → abas → mercado → os dois filtros → primeiro "Copiar" → LinkedIn, nessa ordem; espaço marca o filtro; seta troca o mercado e a aba | passa |
| Copiar com Enter no botão (página servida em `localhost`) | botão mostra "Copiado"; a área de transferência do sistema ficou exatamente com o número, sem apóstrofo nem espaço sobrando |
| Copiar com clique, com o arquivo aberto direto do disco (onde o navegador não oferece a cópia moderna) | o caminho de reserva copiou o número exato |
| Publicação como página privada, com o conjunto **fictício** | publicada; aberta sem login, a página pede login — confirma que é privada |

**Terceira leva, depois das respostas do dono (13/10/2026)**

O dono respondeu às cinco perguntas do review: o e-mail fica (D25); a página publicada é caminho da v1 (D26); a pergunta com três respostas fica (D27); a geração publicando a lista real estava autorizada; e a decisão sobre o filtro na aba Top 50 ficou com quem executou — os filtros passaram a valer para as duas abas (D28).

| Teste | Resultado |
|---|---|
| Filtros nas duas abas: montagem | 55 de 55 |
| Filtros nas duas abas: navegador | **324 de 324** (eram 248). Para cada uma das 12 combinações de filtro, a aba Top 50 mostra os 50 sinais mais recentes entre quem passa, com a numeração, os rótulos das abas e o texto acompanhando |
| A parte nova da consulta, direto no banco | devolve a ordem de recência das 305 pessoas da fila, cada uma uma vez |
| `/cold-call us` → "painel", com a publicação liberada | resumo, pergunta de formato, montagem e **uma chamada de publicação** com os parâmetros certos. **A página não saiu**: a ferramenta pede a confirmação de quem opera na tela, e a rodada não tem ninguém na frente. A skill disse que o envio não foi autorizado e entregou o painel em arquivo. Não contornei a confirmação |
| O painel real dessa rodada | 305 pessoas; 0 / 32 / 16 / 257; 43 com telefone; impressões digitais iguais às do banco. No navegador: sem filtro, 305 e 50; com "só com telefone", 43 nas duas abas, todas com número; Brasil, estado vazio nas duas |
| "não" ao registro | prévia; a skill apagou as cópias de apoio da área temporária (ficaram só os scripts, sem dado); `ob_cold_call_deliveries` com 0 linhas |

**Quarta leva: publicação retirada (14/10/2026, D29)**

| Teste | Resultado |
|---|---|
| Montagem com dados fictícios, sem o modo de publicar | 37 de 37 (as conferências da versão publicada saíram) |
| Navegador | 182 de 182 (uma versão só da página) |
| `/cold-call us`, primeiro turno | resumo, avisos e pergunta com **duas** opções (planilha ou painel), dizendo que os dois ficam na pasta da sessão |
| Resposta "painel" | painel em arquivo, montado pela **receita PowerShell** (primeira rodada real a usá-la); nenhuma chamada à ferramenta de publicação; 304 pessoas; impressões digitais iguais às do banco |
| Banco | uma leitura, nenhuma escrita; `ob_cold_call_deliveries` com 0 linhas |

Com isso deixam de existir as duas pendências de publicação listadas abaixo (ver a página por dentro do claude.ai e a entrega da página publicada).

**O que não foi feito**

- **A página publicada não foi vista por dentro do claude.ai.** O navegador do app não está logado e eu não faço login. Tema, cópia do telefone e largura de celular foram provados fora de lá, numa cópia com o mesmo esqueleto. Falta alguém abrir o painel fictício publicado e conferir os mesmos pontos: é o único item do E2E que depende do dono.
- **A skill publicando até o fim.** A skill foi vista escolhendo publicar, montando a versão certa e chamando a publicação com os parâmetros certos, em três rodadas. Nas duas primeiras a chamada foi recusada de propósito; na terceira, já com o "sim" do dono, ela parou na confirmação que a ferramenta pede na tela. Por isso **a mensagem de entrega da página publicada nunca foi emitida numa rodada**, e a publicação em si só foi feita à mão, com o conjunto fictício. Só fecha numa sessão com alguém na frente: `/cold-call us` → "painel" → confirmar o pedido. *(O registro anterior dizia que a CLI não tinha ferramenta de publicação. Estava errado: ela tem; nas rodadas da primeira leva ela só não estava liberada.)*
- **A receita PowerShell usada pela skill.** Nas quatro montagens reais a skill escolheu a receita Python. A PowerShell foi provada pelo gerador (as mesmas conferências, no PowerShell 5.1), não por uma rodada.
- **A mensagem de painel que não confere** não apareceu em nenhuma rodada: os dois gatilhos dela foram provados na montagem, não na conversa.
- **A leitura em partes com o painel.** A regra foi corrigida no texto (a parte `painel` e a impressão digital dela vêm da mesma resposta); nenhuma rodada leu em partes.
- **Leitor de tela.** A estrutura foi conferida (rótulos, papéis das abas, região de aviso, títulos), mas nenhum leitor de tela foi usado.
- **Navegadores:** só o do app (Chromium). Firefox e Safari, não.
- **Ramos que a fila de hoje não exercita** continuam só com dados fictícios: mercado BR com gente, antigo, quem subiu de faixa, nota de bloqueio, mercado a confirmar.
- **Registro aceito com o formato "painel"**, gravando: só a conferência foi rodada. O caminho de gravar é o mesmo da tarefa 2.0, que já foi provado com `csv`.

## Arquivos relevantes

- [techspec.md](techspec.md), [prd.md](prd.md)
- `outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/references/painel-template.html` — criado
- `outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/SKILL.md` — alterado (pergunta de formato, entrega do painel, trava de dado pessoal)
- `outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/references/receitas-cold-call.md` — alterado (`§1` devolve a parte `painel` e o `md5_do_painel`; `§5` monta o painel)
- `outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/references/{mensagens,csv}-cold-call.md` e `commands/cold-call.md` — alterados
- `outbound_machine/.gitignore` — alterado (`cold-call-*.html`, para o painel gerado nunca ser versionado)
- [`03_testes/`](03_testes/README.md) — gerador de dados fictícios, página de testes e como rodar
- `.claude/launch.json` — criado (servidor local da página de testes, para o navegador do app)

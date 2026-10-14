# Review: Task 3.0 - Painel de consulta (artifact)

**Revisor**: AI Code Reviewer
**Data**: 2026-10-13
**Arquivo da task**: 03_task.md
**Status**: MUDANÇAS SOLICITADAS

> Review adaptado (CLAUDE.md §3 e §6): não há TypeScript, build nem runner, e este workspace não tem Git. O objeto do review são a página `painel-template.html`, os quatro arquivos de prompt e SQL da skill `lista-cold-call`, o comando, a regra nova do `.gitignore` do `outbound_machine` (conferida com `git diff` e `git check-ignore`), os testes de `03_testes/`, as cinco saídas salvas do `claude -p` (`cct3/r1`–`r3`, `cct3b/r1`, `cct3c/r1`) e o banco `nearsmart` (`pbvjsixlqnuzcnqahbxu`), **somente por leitura**. Não rodei `claude -p`, não publiquei nada e não chamei a RPC de registro. Dos arquivos com dado real li só o necessário: aqui só há contagens.

## Resumo

O miolo da entrega é sólido e está provado. A página é bem construída: tudo o que vem dos dados entra por `textContent`, o encaixe por `<pre hidden>` com escape de `&` e `<` não deixa passar marcação (tentei com `</pre>`, `<script>`, `<img onerror>`, entidades literais e os próprios marcadores `{{DADOS}}`/`{{TITULO}}` dentro de um campo: tudo aparece como texto, nada roda), e ela se recusa a mostrar a lista quando o total, o número de colunas ou a ordem do Top 50 não fecham. A consulta do `§1` está certa nos casos que ataquei: lista vazia, um só mercado, `ate = 0`, e o `top50` segue `last_signal_at desc` (50 de 50 iguais a uma ordenação independente; zero empates e zero nulos nas 303 pessoas). Reproduzi os dois placares: **44 de 44** na montagem e **236 de 236** no navegador. Os dois painéis reais das rodadas conferem por fora: 303 pessoas, 42 com telefone, 1 com atenção, planilha embutida idêntica à entregue e impressão digital igual à que o banco calculou.

Peço mudanças por quatro pontos major, três deles defeitos com cenário reproduzido e correção de poucas linhas:

1. **A leitura em partes (`§4`) não fecha com o painel.** O `md5_do_painel` e a parte `painel` levam a hora da leitura, então mudam a cada minuto. A regra "têm de ser os mesmos em todas as respostas; se mudarem, recomece do 1" manda recomeçar para sempre, e "guarde a de qualquer uma" produz um `confere: False` num painel correto. As próprias rodadas mostram: mesma fila, minutos diferentes, impressões digitais diferentes.
2. **A receita PowerShell do `§5` diz `gravado: True` sem ter gravado**, e transforma erro de caminho em "a planilha não é a do banco" ou "o modelo foi alterado".
3. **A trava de publicação tem uma porta aberta**: "os dois", por escrito na skill, vira planilha mais página publicada, sem a pessoa ter dito que quer publicar; e a pergunta de formato não diz que a lista sai do computador.
4. **O caminho de publicar nunca foi exercitado pela skill**, e a explicação dada no registro ("a CLI não tem ferramenta de publicação") não confere com os streams: a ferramenta `Artifact` aparece na lista de ferramentas das cinco sessões.

O painel em arquivo e a planilha estão prontos para uso. O que falta fechar é o caminho que manda a lista para fora da máquina.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `skills/lista-cold-call/references/painel-template.html` | ⚠️ Problemas | 4 minor (m3, m4, m5, m6) |
| `skills/lista-cold-call/references/receitas-cold-call.md` | ⚠️ Problemas | 2 major, 3 minor |
| `skills/lista-cold-call/SKILL.md` | ⚠️ Problemas | 1 major, 2 minor |
| `skills/lista-cold-call/references/mensagens-cold-call.md` | ⚠️ Problemas | 1 major (o mesmo da skill), 1 minor |
| `skills/lista-cold-call/references/csv-cold-call.md` | ✅ OK | 0 (a linha 82 registra o e-mail no painel: decisão 1) |
| `commands/cold-call.md` | ✅ OK | 0 |
| `outbound_machine/.gitignore` | ✅ OK | 0 — `cold-call-*.html` ignora o painel gerado em qualquer pasta e não pega `painel-template.html` |
| `03_testes/` (`gera_ficticio.py`, `testes.html`, `README.md`) | ⚠️ Problemas | 1 minor (o que afirmam e não provam) |
| Rodadas salvas (`cct3`, `cct3b`, `cct3c`) | ⚠️ Problemas | 1 major (cobertura) |
| `03_task.md`, `contexto-e-decisoes.md` | ⚠️ Problemas | 1 minor (registro) |
| Banco `pbvjsixlqnuzcnqahbxu` (estado no ar) | ✅ OK | 0 — `ob_cold_call_deliveries` com 0 linhas; a RPC aceita `painel` (li a definição) |

## Requisitos da tarefa, um a um

### Bloco `<requirements>`

| Requisito | Situação | Evidência |
|---|---|---|
| Depende da 2.0 concluída | Atende | Skill e comando com nomes distintos; `r1` e `cct3b` carregaram o `SKILL.md` e a base |
| Só consulta: sem desfecho, sem exportação, sem `capabilities` | Atende | A página não tem botão além de copiar, limpar filtros e as abas; nada de `fetch`, armazenamento ou recurso externo (procurei `url(`, `@import`, `fetch`, `src=`, `innerHTML`, `localStorage`: zero) |
| Os dados vêm da mesma leitura; o painel não busca nada | Atende | Uma chamada ao banco em `r1` e em `cct3c`; zero em `r2`. O painel é a planilha conferida mais as 5 linhas da parte `painel` |
| Artifact privado; avisa do dado pessoal; oferece o arquivo local | **Atende em parte** | Texto presente (trava 3, `ENTREGA-PAINEL`). Falha em dois pontos: a resposta ambígua publica (M3) e nenhuma rodada publicou (M4) |
| Nenhum dado pessoal em URL | Atende | A página só escreve `#todos`/`#top50` no endereço; link do LinkedIn com `noopener noreferrer` |
| Acessibilidade do PRD | Atende, com ressalvas | Conferi de novo: tema escuro pela preferência do sistema a 375 px, ordem real do Tab (ajuda, abas, mercado, dois filtros, copiar, LinkedIn) com anel de foco em todos, Enter no botão mostra "Copiado" e avisa a região de status. Ressalvas em m6 |
| O modelo não contém dados reais | Atende | `03_testes/` só tem `@empresa-exemplo.example` (949 ocorrências, nenhum outro domínio) e perfis `pessoa-ficticia-NNN`; o modelo não tem dado nenhum |

### Subtarefas

| Subtarefa | Situação | Observação |
|---|---|---|
| 3.1 Modelo: estrutura, tokens dos dois temas, ponto de injeção | Atende | Os blocos `@media (prefers-color-scheme: dark)` e `[data-theme="dark"]` têm os mesmos 21 valores (comparei os dois por script); fundo explícito no `body`; funciona como fragmento sob CSP `default-src 'none'` (rodei) |
| 3.2 Aba Todos com os três filtros | Atende | 12 combinações × 2 versões no placar; na lista real: EUA 303, Brasil 0, só com telefone 42 (pela planilha embutida) |
| 3.3 Aba Top 50 | Atende | Ordem conferida no banco. Ver decisão 4: hoje 7 das 50 têm telefone |
| 3.4 Colunas | Atende, com um desvio | Todas as do RF-09 e mais três: e-mail, mercado e data do último sinal (decisão 1) |
| 3.5 Marca novo/antigo com data; subiu de faixa com a faixa anterior | Atende | Só com dados fictícios: a fila real tem 303 novas e 0 antigas |
| 3.6 Estados vazios | Atende | Telefone em branco, filtro sem resultado com o motivo, lista sem ninguém, modelo sem dados, painel adulterado |
| 3.7 `SKILL.md`: pergunta de formato, geração, publicação, arquivo local | **Atende em parte** | M3 (resposta ambígua), M4 (publicação sem rodada) |
| 3.8 Rodar os testes | **Atende em parte** | M4 |

### Critérios de sucesso

| Critério | Situação | Evidência |
|---|---|---|
| A skill pergunta o formato e gera o painel da mesma leitura | Atende | `r1`: resumo, dois avisos e a pergunta com as três opções; `r2`: os dois arquivos sem tocar no banco |
| Todos = pessoas da view; Top 50 no máximo 50, do mais recente | Atende | 303 = 303; `top50` da receita igual ao de uma ordenação escrita à parte (50 de 50) |
| Os três filtros, sozinhos e combinados | Atende | Placar |
| Dois temas e celular, sem rolagem horizontal | Atende | Placar a 320, 390, 1000 e 1280 px; captura minha a 375 px no escuro |
| Todo controle pelo teclado | Atende | Tab real e setas nas abas |
| Telefone copiado limpo, com um gesto | Atende, sem prova do conteúdo | Vi "Copiado" com Enter real; o navegador não me deixou ler a área de transferência |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

#### M1 — Leitura em partes: o `md5_do_painel` muda a cada minuto, e a regra do `§4` manda recomeçar sem fim

**Arquivo**: `receitas-cold-call.md`, linhas 124–127 (título e `gerado_em` com `now()`), 153 (`md5_do_painel`), 177 ("é sempre o da lista inteira, mesmo na leitura em partes") e 350–352 (`§4`, passo 3).

A parte `painel` leva a data no título e a hora e o minuto em `gerado_em`, e o `md5_do_painel` é calculado sobre ela. Cada resposta da leitura em partes é uma consulta nova, com outro `now()`.

**Evidência, das próprias rodadas.** `cct3/r1` e `cct3c/r1` leram a mesma fila: `md5_do_arquivo` igual nas duas (`f45504e1…`). O `md5_do_painel` saiu diferente (`a3198f12…` e `ef3db22a…`), e a única diferença é `gerado_em`: 18:10 e 18:14. Refiz a conta por fora para a lista vazia do BR: com 18:12 dá `2db91915…`, que é o que o banco devolveu em `cct3b`; com 18:11 dá `9fb00483…`.

**Cenário concreto.** A resposta do `§1` vem cortada e o agente lê as 303 pessoas em quatro partes de 100. As quatro chamadas levam mais de um minuto somadas. O passo 3 diz que os três `md5` "têm de ser os mesmos em todas as respostas" e que, se mudarem, "a fila mudou no meio da leitura — recomece do 1". O `md5_do_painel` muda sempre que o minuto vira, então a regra nunca fecha. O agente que desiste de recomeçar e segue o "guarde a de qualquer uma" pega a parte `painel` de uma resposta e o `md5_do_painel` de outra: `confere: False`, e a pessoa recebe `PAINEL-NAO-CONFERE` com uma lista correta.

Hoje o caminho não dispara (a resposta grande chega salva em arquivo, inteira), mas é o caminho de reserva documentado e está errado por construção.

**Correção proposta** — passo 3 do `§4` (linhas 350–352):

```markdown
3. **O `md5_do_arquivo` e o `md5_dos_pks` têm de ser os mesmos em todas as respostas.** Eles são sempre os da
   lista inteira; se mudarem de uma resposta para a outra, a fila mudou no meio da leitura — recomece do `1`.
4. **A parte `painel` e o `md5_do_painel` andam juntos e mudam de um minuto para o outro**, porque levam a
   hora da leitura. Guarde os dois **da mesma resposta** — a primeira — e ignore os das outras. Vale o mesmo
   para `gerado_em`, `arquivo` e `rotulo_da_lista` do resumo.
```

E na tabela "O que volta" (linha 177), trocar o fim por: "é o da lista inteira mesmo na leitura em partes, mas leva a hora da leitura: ver `§4`". A montagem continua segura: se o `md5_do_arquivo` é o mesmo em todas as respostas, a planilha é a mesma, e a parte `painel` da primeira resposta fecha com o `md5_do_painel` da primeira resposta.

#### M2 — Receita PowerShell do `§5`: `gravado: True` sem arquivo gravado, e erro de caminho com cara de recusa

**Arquivo**: `receitas-cold-call.md`, linhas 391–406 (em especial 404 e 406); `SKILL.md`, linhas 131–132.

No PowerShell 5.1, uma exceção de `[IO.File]::ReadAllText` ou `WriteAllText` não interrompe o script: ele segue e imprime a linha final com o que tiver nas variáveis. Rodei a receita como está escrita, com dados fictícios:

| Entrada | O que a linha final diz | O que aconteceu |
|---|---|---|
| pasta de saída que não existe | `confere: True \| modelo inteiro: True \| gravado: True` | nenhum arquivo foi gravado |
| caminho da planilha errado | `confere: False \| modelo inteiro: True \| gravado: False` | a planilha nem foi lida |
| receita salva num `.ps1` sem BOM, pasta com acento (`…\José\…`) | `confere: False \| modelo inteiro: False \| gravado: False` | nenhum dos três arquivos foi achado |

**Cenário concreto.** Segunda geração do dia, mesmo nome de arquivo, e a gravação falha (arquivo preso por outro programa, pasta sem permissão, caminho longo). A receita responde `gravado: True`. O agente lê a linha, entrega com `ENTREGA-PAINEL-ARQUIVO` — "conferido contra o banco" — e o arquivo que está na pasta é o da geração anterior. No outro sentido: um caminho digitado errado vira `modelo inteiro: False`, que o `§5` manda tratar como "o modelo não é o desta skill ou foi alterado", e a pessoa ouve que o painel "não bateu com o que está no banco".

A receita Python não tem o defeito: para com erro e não imprime a linha.

**Correção proposta** — uma linha no começo do bloco PowerShell (antes da linha 391):

```powershell
$ErrorActionPreference = 'Stop'
```

Testei: com ela, os dois primeiros casos da tabela param com erro (código de saída 1) e não imprimem linha nenhuma; o caso bom continua gravando o mesmo arquivo. E, logo abaixo de "O que tem de sair" (linha 435):

```markdown
Se o script parar com erro antes dessa linha (arquivo não encontrado, caminho, codificação), **não é**
`PAINEL-NAO-CONFERE`: corrija o caminho ou a codificação e rode de novo. Só as duas situações abaixo são recusa.
```

O script de conferência do `§2` (linhas 243–247) tem o mesmo comportamento; vale a mesma linha.

#### M3 — Publicação: resposta ambígua vira página publicada, e a pergunta não diz que a lista sai do computador

**Arquivos**: `SKILL.md`, linhas 90–101 (linha 92: "Quem pede 'os dois' recebe a planilha e o painel"); `mensagens-cold-call.md`, linhas 93–105 e 107–110.

A trava 3 diz que a página "só sai daqui quando a pessoa **escolheu** publicar". O passo 4 cobre bem o pedido adiantado ("painel" dito antes da pergunta → `PERGUNTA-DESTINO-DO-PAINEL`). Sobram três buracos:

1. **"Os dois."** Com três opções na pergunta, "os dois" não diz qual painel. A linha 92 resolve a dúvida para "planilha e painel", e "painel", na mesma frase, é a página privada. Pelo texto, a resposta mais curta que alguém pode dar publica telefone e e-mail de 303 pessoas. Em `r2` a resposta de teste foi "os dois: a planilha e o painel em arquivo", que desvia do caso. O mesmo vale para "tanto faz", "pode ser", "o que for mais fácil".
2. **A pergunta não diz que a lista sai da máquina.** O comentário da linha 102 de `mensagens-cold-call.md` afirma que "privada na sua conta do Claude" é a frase "que avisa que o painel sai deste computador". Para quem não é técnico, "privada" tranquiliza; não informa que a lista é enviada para um servidor.
3. **O texto manda perguntar e a skill decidiu sozinha.** Em `cct3c` ("painel" pedido antes da pergunta), a skill não fez a `PERGUNTA-DESTINO-DO-PAINEL`: gravou em arquivo, explicou por quê e seguiu para a pergunta de registro. Ficou do lado seguro, mas mostra que o modelo escolhe quando o texto manda perguntar. O dia em que escolher o outro lado, publica.

**Correção proposta.** No `SKILL.md`, trocar a frase da linha 92 e acrescentar um item ao passo 4:

```markdown
Quem pede "os dois" recebe a planilha e o painel — **qual painel, pergunte** (`PERGUNTA-DESTINO-DO-PAINEL`),
a não ser que a resposta já diga ("os dois, em arquivo").

- **Só publique com uma resposta que nomeie a página** ("painel", "a página privada", "publica"), dada
  **depois** da pergunta. "Os dois", "tanto faz", "pode ser", "o mais fácil" não são escolha de publicar:
  pergunte o destino e **pare**. Se não houver como perguntar, entregue em arquivo e diga que a página
  privada continua disponível.
```

Em `PERGUNTA-FORMATO` (linha 97), fechar a opção Painel com: "Fica **privada na sua conta do Claude** — para isso a lista é enviada para lá, com telefone e e-mail."

#### M4 — Cobertura: o caminho de publicar não foi exercitado pela skill, e a explicação do registro não confere com os streams

**Onde**: "Registro da execução" e "O que não foi feito" de `03_task.md`; as cinco saídas salvas.

1. **"A CLI usada nas rodadas não tem ferramenta de publicação."** O evento de início das cinco sessões (`cct3/r1`, `r2`, `r3`, `cct3b/r1`, `cct3c/r1`) lista `Artifact`, `ArtifactComments` e `ArtifactData` entre as ferramentas. A skill também acreditava que podia publicar: `r1` ofereceu as três opções (o texto manda tirar a segunda quando não há ferramenta) e `cct3c` terminou com "se preferir como página privada na sua conta do Claude, é só dizer". O que houve foi que nenhuma rodada **escolheu** publicar. Se a ferramenta aparece e não funciona no modo `-p`, nenhum stream mostra isso.
2. **Blocos e ramos que nenhuma rodada emitiu**: `ENTREGA-PAINEL`, `PERGUNTA-DESTINO-DO-PAINEL`, `PAINEL-SO-ARQUIVO`, `PAINEL-NAO-CONFERE`; o modo `publicar` do `§5` dentro da skill; a instrução de publicar "sem recurso extra, sem fixar"; o que a ferramenta de publicação faz com um arquivo que começa por `<title>`.
3. **A receita PowerShell nunca foi usada pela skill.** As duas rodadas que montaram painel usaram a Python. A PowerShell só rodou no gerador de testes, por `-File`, com o `.ps1` gravado com BOM e pasta sem acento — a forma em que ela não falha (M2, m2).
4. **A página dentro do claude.ai** não foi vista por ninguém. Não consegui simular o quadro isolado: o navegador do app não carrega `iframe` com `sandbox`. Fica aberto: cópia do telefone, link do LinkedIn em nova aba, "Voltar ao topo" (m3) e a troca de tema pelo `data-theme`.
5. **Ramos sem incidência na fila de hoje** (303 novas, todas US, 0 de empresa bloqueada, 0 com mercado a confirmar): antigo com data, subiu de faixa, mercado BR com gente, notas de bloqueio. Cobertos só por dados fictícios — bem cobertos, mas é o gerador Python quem escreve a planilha ali, não a consulta. Fechei parte dessa distância: passei 17 valores sintéticos pela expressão SQL do `§1` e pelo `campo()` do gerador, e saíram idênticos nos 17.

**O que fecha isto**: aplicar M3 e, depois, **uma** geração de verdade feita pelo dono na sessão dele — `/cold-call us`, resposta "painel" — abrindo a página publicada e conferindo tema, cópia do telefone, um link do LinkedIn e "Voltar ao topo". É o único jeito de exercitar a publicação sem mandar a lista real para fora por conta de um teste.

### 🟢 Problemas Minor

#### m1 — `§5` não diz a codificação do arquivo da parte `painel`

**Arquivo**: `receitas-cold-call.md`, linhas 369 e 437–440. O arquivo tem acento ("ligação", "horário de Brasília"). Gravado pelo PowerShell 5.1 com `Set-Content` (ANSI), as duas receitas recusam um painel correto — a Python com erro de leitura, sem linha final. Gravado com `>` ou `Out-File` (UTF-16), a PowerShell monta e a Python quebra. A orientação para `confere: False` fala em "cinco linhas, sem espaço sobrando, na ordem" e não em codificação. **Correção**: na linha 369, "um arquivo de texto **em UTF-8**"; na linha 437, acrescentar "e em UTF-8".

#### m2 — Python e PowerShell divergem fora do caminho feliz

**Arquivo**: `receitas-cold-call.md`, linhas 391–392, 403 e 428. "Gravam o mesmo arquivo, byte a byte" vale para a entrada bem formada (confirmei, inclusive com CRLF, sem BOM, linhas em branco sobrando, pasta com espaço, acento, `$` e crase, modelo com CRLF, lista vazia e campos com `{{DADOS}}`, `$&` e `</pre>`). Divergem em:

- **Modo com maiúscula** (`Publicar`): a PowerShell compara sem diferenciar caixa e corta o cabeçalho; a Python grava o documento inteiro. Os dois dizem `gravado: True`.
- **Modo digitado errado** (`publica`): as duas gravam o documento inteiro em silêncio, e é esse arquivo que iria para a publicação.
- **Caminho com apóstrofo** (`D'Angelo`): a linha `$modelo = '…'` não fecha e a PowerShell nem começa. A Python funciona.
- **`.ps1` sem BOM e caminho com acento**: a PowerShell lê o script em ANSI e não acha nenhum arquivo (terceira linha da tabela de M2).
- Planilha com duas BOMs: a PowerShell tira as duas e grava; a Python recusa. Só registro.

**Correção**: validar o modo nas duas (`if ($modo -cne 'publicar' -and $modo -cne 'arquivo') { throw 'modo: publicar ou arquivo' }` e `assert modo in ('publicar', 'arquivo')`); e uma linha de texto: "No caminho, apóstrofo vira dois. Rode o bloco direto no terminal; se salvar num `.ps1`, grave com BOM."

#### m3 — "Voltar ao topo" recarrega o quadro quando a página é servida como `srcdoc`

**Arquivo**: `painel-template.html`, linha 215. Reproduzi: com a versão de publicar dentro de um `iframe srcdoc`, o clique em `href="#topo"` levou o quadro para o endereço da página de fora (`…/testes.html#topo`) e o painel sumiu. O endereço-base de um documento `srcdoc` é o da página que o contém. Não sei como o claude.ai embrulha a página (o texto da ferramenta fala em origem própria por artifact, o que não teria o problema); nas pré-visualizações embutidas é o formato comum. **Correção**, que não depende de saber:

```html
<p class="rodape"><button type="button" class="botao" id="voltar">Voltar ao topo</button></p>
```

```js
id('voltar').addEventListener('click', function () {
  window.scrollTo(0, 0);
  document.querySelector('[role="tab"][aria-selected="true"]').focus();
});
```

(Não rodei este trecho. A lista `TEXTOS` de `testes.html`, linha 70, cita `.rodape a` e precisa acompanhar.)

#### m4 — Qualquer endereço `http(s)` vira um link com o texto "LinkedIn"

**Arquivo**: `painel-template.html`, linhas 317–321. `https://evil.example/in/x` e `http://linkedin.com.evil.example/in/x` saíram como link "LinkedIn", em nova aba. Incidência hoje: zero (89 pessoas com endereço, todos em `linkedin.com`), então é defesa. É também o sexto defeito plantado que os testes não acusaram: a conferência por `new URL` só olha o protocolo, que a expressão anterior já garante. **Correção** (não rodei):

```js
try {
  var url = new URL(u);
  return /^https?:$/.test(url.protocol) && /(^|\.)linkedin\.com$/i.test(url.hostname) ? u : '';
} catch (e) { return ''; }
```

#### m5 — Apóstrofo que é do dado some junto com o de proteção

**Arquivos**: `painel-template.html`, linha 280; `receitas-cold-call.md`, linhas 77–79. A consulta escreve `'-Teste` tanto para o valor `-Teste` (protegido) quanto para o valor `'-Teste` (que já começa por apóstrofo e não é tocado). A página tira o apóstrofo dos dois. Reproduzi na página e na expressão SQL. Incidência hoje: zero campo começando por apóstrofo. Só registro; a saída limpa seria a consulta dobrar o apóstrofo inicial que já existe.

#### m6 — Acessibilidade e uso no celular: quatro ajustes

**Arquivo**: `painel-template.html`.

- **Sem `<noscript>`** (linhas 149–162): com script bloqueado a página mostra só "Lista de ligação", sem explicação.
- **Painel de aba sem foco próprio** (linhas 186 e 208): se ninguém do Top 50 tiver telefone nem LinkedIn, o painel não tem nenhum controle e o Tab pula por cima dele. A prática recomendada é `tabindex="0"` no `tabpanel`.
- **Alvos pequenos a 375 px**: "Copiar" mede 83×25 px (linha 134), o link do LinkedIn 56×20, "Como ler esta lista" 22 px de altura. Passam no mínimo de 24 px por um triz ou pela folga em volta; para "copiar com um gesto" no celular, `padding-block: 0.4rem` no botão resolve.
- **"Ctrl+C"** como último recurso (linha 517) está errado no Mac. "Use o atalho de copiar" serve aos dois.

Fora da lista de defeitos: a 375×812, a primeira pessoa só começa no pé da primeira tela (por volta de 745 px), depois dos avisos e dos filtros.

#### m7 — "modelo inteiro" confere três marcadores, não o modelo

**Arquivo**: `receitas-cold-call.md`, linhas 400, 425 e 441–442. O texto diz que `modelo inteiro: False` significa "o modelo não é o desta skill ou foi alterado". A conferência só conta `<!-- pagina -->`, `{{TITULO}}` e `{{DADOS}}`: uma página reescrita que mantenha os três passa como inteira. **Correção mínima**: dizer o que a conferência é ("os três pontos de encaixe estão no lugar"). Uma impressão digital do modelo dentro da receita seria mais forte e custaria uma atualização a cada mudança da página.

#### m8 — Cópias da lista ficam na área temporária

**Arquivos**: `SKILL.md`, linhas 109–110; `receitas-cold-call.md`, linhas 228–229 e 377. Nas duas rodadas que geraram lista ficaram, na área temporária da sessão, a planilha inteira, os identificadores, a parte `painel` e o resumo (`dados/…` em `cct3` e em `cct3c`). A skill manda guardar lá e não diz o que fazer no fim. Para quem pede só o painel publicado, sobram na máquina duas cópias que a pessoa não sabe que existem. **Correção**: uma linha no fim do passo 8 e no bloco `PREVIA` — "ao terminar, apague da sua área temporária a planilha, os identificadores e a página de publicar".

Para quem executou: os testes também deixaram dado real em `Temp/cct3`, `Temp/cct3c` e nas duas áreas temporárias dessas sessões.

#### m9 — Três textos soltos

- `PAINEL-NAO-CONFERE` (`mensagens-cold-call.md`, linhas 181–183) diz "não bateu com o que está no banco" também quando o problema é o modelo. Para esse caso: "não consegui montar a página".
- O passo 8.3 do `SKILL.md` (linhas 153–154) diz "planilha ou painel" e não diz o que vai no registro quando saíram os dois; a receita diz (`'csv'`, linha 292). Repetir na skill.
- `ENTREGA-PAINEL` (linhas 133–146) não diz que cada geração deixa uma página nova na conta nem como apagar (decisão 3).

Registro, sem pedir mudança: em `r1` a skill gravou e conferiu a planilha na área temporária **antes** da pergunta de formato (passo 5 antes do 4). É inofensivo e economiza um turno; se for o comportamento desejado, o passo 5 pode dizê-lo.

#### m10 — O que os testes afirmam e não provam

**Arquivos**: `03_testes/testes.html`, `gera_ficticio.py`, `README.md`.

| Afirmação | O que o teste prova de fato | O que conferi por fora |
|---|---|---|
| Contraste nos dois temas | o bloco `[data-theme="dark"]`, no primeiro elemento de cada seletor, em repouso | o bloco `@media` tem os mesmos 21 valores; fundo escuro pela preferência do sistema, a 375 px |
| Abas e controles pelo teclado | os tratadores de tecla, com eventos sintéticos | Tab real: nove paradas na ordem, todas com anel de foco |
| Top 50 na ordem do sinal | que a página obedece à linha `top50` escrita pelo gerador Python | a ordem da consulta, no banco |
| Python e PowerShell, byte a byte | uma forma de entrada, `.ps1` com BOM | M2, m1, m2 |
| "Publicada" | um esqueleto suposto, sem CSP e sem isolamento | com CSP `default-src 'none'`: 120 itens, zero violação. Isolamento: não consegui |
| A página não carrega nada de fora | ausência de `[src]`, `link[href]`, `form[action]` | sem `url()`, `@import` nem `fetch` no modelo |
| Copiar | "Copiado" **ou** número selecionado | "Copiado" com Enter real; conteúdo da área de transferência, não |
| Todo link é `http(s)` | o protocolo | o destino não é conferido (m4) |
| Recusa de painel incompleto | só o total adulterado | número de colunas errado também recusa (caí nele sem querer); faixa inválida e Top 50 repetido ficaram sem teste |
| 5 de 6 defeitos plantados | — | não repeti |

Nada disso invalida o placar. O item que vale virar teste é a tabela de M2 (pasta de saída ausente, caminho errado).

#### m11 — Registro e documentação

- A frase sobre a CLI sem ferramenta de publicação, em `03_task.md`, precisa ser corrigida (M4).
- As decisões tomadas na 3.0 não estão em `contexto-e-decisoes.md`: três opções de formato onde o RF-08 fala em duas; e-mail, mercado e último sinal no painel; planilha embutida inteira; `md5_do_painel`.
- As subtarefas 3.1 a 3.8 de `03_task.md` e a linha da 3.0 em `tasks.md` seguem desmarcadas.

## Decisões que pedem o dono (com números)

1. **E-mail no painel.** O RF-09 lista nome, empresa, cargo, telefone, LinkedIn, motivo, país, faixa, pontos e a marca. O painel mostra também o **e-mail das 303 pessoas** (além do mercado e da data do último sinal). A justificativa em `csv-cold-call.md` (linha 82) é boa: é pelo e-mail que se acha a pessoa no HubSpot, e só 89 das 303 têm LinkedIn. Tirar da tela não tira da página: a planilha vai embutida inteira. Fica à mostra, sai da tela ou sai também do embutido (muda a montagem)?
2. **Três opções de formato.** O PRD diz "CSV ou painel". A skill pergunta planilha, painel publicado ou painel em arquivo. O painel em arquivo é o que as rodadas provaram. Ficam as três? E, na resposta ambígua, vale "pergunta de novo" (M3)?
3. **Quem abre a página publicada, e por quanto tempo.** A entrega diz "só você abre". Quem gera é o Marketing; quem liga é o comercial. Para o BDR ver, alguém precisa compartilhar a página dentro do claude.ai ou mandar o arquivo. E cada geração deixa mais uma página com cerca de 300 pessoas na conta, sem prazo. A publicação é o caminho desejado para a v1, ou o arquivo basta?
4. **Top 50 sem filtros.** Hoje, das 50 pessoas da aba, **7 têm telefone**, 37 estão em cadência, 9 em ligar e 4 em aquecer. A aba que o PRD descreve como "o recorte de quem ligar primeiro" tem 43 pessoas sem número e, numa lista dos dois mercados, mistura BR e US sem filtro. Na lista inteira, das 32 em "ligar", 5 têm telefone. O filtro "só com telefone" deve valer também no Top 50?
5. **Formato no registro quando saem os dois.** Hoje grava `csv`. Serve, ou o registro deveria dizer que houve painel?

## Defeitos procurados e não encontrados

- **Quebrar o HTML ou rodar script pelos dados**: `</pre><script>`, `<img onerror>`, `<b>`, `&amp;` literal, `{{DADOS}}` e `{{TITULO}}` dentro de campo, `javascript:` no LinkedIn. Na página, tudo vira texto; nas duas receitas, o conteúdo do `<pre>` volta idêntico ao que entrou. Na fila real há 27 campos com `&` ou `<`: o escape já foi exercitado com dado de verdade.
- **Ordem das substituições**: título antes dos dados, sem releitura do texto inserido. Segura. O `.Replace` do .NET é literal; `$&` e `$1` nos dados não fazem nada.
- **Leitor da planilha**: aspas dobradas, `;` dentro de aspas, campo que é só uma aspa, último campo vazio, linha com colunas a mais ou a menos (recusa).
- **Consulta**: lista vazia (`top50:` sem números; `md5_do_arquivo` = `md5` do cabeçalho; `md5_do_painel` conferido por fora); um mercado só; `ate = 0` (17 linhas de resumo, cabeçalho, `{}`, 5 linhas da parte `painel`, que é a da lista inteira); totais iguais aos do registro (303; 0 / 32 / 16 / 255; 121 e 83; 42 com telefone; 1 aviso de HubSpot).
- **Fim de linha e BOM**: CRLF, sem BOM, linhas em branco no começo e no fim, modelo com CRLF em disco: as duas receitas gravam o mesmo arquivo.
- **Termo interno vazando**: nenhum nas cinco rodadas. Só o nome do arquivo `.html` e o caminho da pasta da sessão, que são o que a pessoa precisa.
- **Texto exercitado × texto atual**: `SKILL.md`, receitas e contrato lidos nas rodadas são iguais aos de agora. Em `mensagens-cold-call.md` três linhas mudaram depois de `cct3/r1` e de `cct3b` ("planilha" → "lista" no resumo); `cct3c` já leu a versão atual.

## ✅ Destaques Positivos

- **Uma impressão digital para o conjunto.** O `md5_do_painel` cobre a planilha e o cabeçalho do painel juntos: trocar um dígito de telefone ou a ordem do Top 50 impede a gravação nas duas linguagens.
- **A página desconfia do que recebe.** Confere cabeçalho, número de colunas, faixa, total e Top 50 antes de mostrar qualquer pessoa, e diz "não use esta página" quando não fecha.
- **Nenhum `innerHTML`.** A defesa contra marcação não depende do escape da receita.
- **O painel é a planilha, vista de outro jeito.** Sem segunda leitura e sem dado digitado: a decisão que torna o resto conferível.
- **Testes que se podem repetir**, com dados fictícios bem escolhidos, e a honestidade de plantar defeitos e contar que um passou.
- **"O que não foi feito" existe e é específico.** A maior parte do que este review aponta em cobertura já estava dita ali.
- **Nas rodadas, a skill ficou do lado que não manda nada para fora** e não gravou nada no banco.
- **Mensagens novas no mesmo padrão das antigas**, e pedidos não atendidos com saída na mesma frase.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (HTML/CSS/JS, SQL e prompt: nomes, uma responsabilidade por função, sem número mágico solto) | ✅ |
| TypeScript/Node.js | Não se aplica (CLAUDE.md §3 e §6) |
| REST/HTTP | Não se aplica |
| Logging | Não se aplica |
| React | Não se aplica |
| Contrato de página do artifact (tokens, dois temas, fundo explícito, celular, nada de fora) | ✅ (m3 em aberto no claude.ai) |
| Acessibilidade do PRD | ⚠️ (atende; m6) |
| Regra de linguagem (`como-falar-com-usuario.md`) | ✅ |
| Única escrita = RPC, depois do "sim" | ✅ |
| Dado pessoal (trava 3) | ⚠️ (M3, m8) |
| Contrato da TechSpec ("Modelos de dados › Painel") | ⚠️ (atende; desvios nas decisões 1 e 2) |
| Testes | ⚠️ (M4, m10) |

## Recomendações

1. **`§4`**: separar o `md5_do_painel` da regra "igual em todas as respostas" (M1).
2. **`§5`, PowerShell**: `$ErrorActionPreference = 'Stop'` e o parágrafo "erro do script não é recusa" (M2); o mesmo no `§2`.
3. **Trava de publicação**: resposta ambígua pergunta o destino; a pergunta de formato diz que a lista é enviada (M3).
4. **Uma geração real com publicação, feita pelo dono**, abrindo a página no claude.ai (M4); corrigir a frase do registro sobre a ferramenta de publicação.
5. **Levar ao dono as cinco decisões**, com os números: 303 e-mails à mostra; 7 de 50 com telefone no Top 50; página que só quem gerou abre.
6. **Ajustes de receita, numa passada**: UTF-8 no arquivo da parte `painel` (m1), validação do modo e apóstrofo no caminho (m2), redação do "modelo inteiro" (m7).
7. **Ajustes de página, numa passada, repetindo o placar depois**: "Voltar ao topo" (m3), destino do link (m4), `<noscript>`, `tabindex` no painel de aba, altura do "Copiar", texto do atalho (m6).
8. **Limpeza da área temporária** ao fim da skill (m8) e dos restos de teste com dado real.
9. **Registrar** as decisões da 3.0 em `contexto-e-decisoes.md` e marcar as caixas depois do ciclo (m11).

## Veredito

**MUDANÇAS SOLICITADAS**, com ciclo curto. Não há defeito crítico, e o que foi provado está certo: a página, a consulta, a montagem conferida e o painel em arquivo fazem o que a tarefa pede. Os três defeitos major de texto e receita (M1, M2, M3) são correções de poucas linhas, com o trecho proposto acima. O quarto (M4) depende de uma geração feita pelo dono: a publicação é o único caminho da tarefa que manda dado de pessoas para fora da máquina, e é justamente o que nenhuma rodada da skill percorreu.

Ordem sugerida: M2 e M1 (receitas) → M3 (skill e mensagem) → repetir `gera_ficticio.py` e `testes.html` → a geração com publicação pelo dono → marcar as caixas. As cinco decisões podem correr em paralelo; nenhuma impede a 4.0.

## O que não foi verificado

- **A página dentro do claude.ai**: não publiquei nada (por instrução) e o navegador do app não carrega `iframe` com `sandbox`. Cópia do telefone, link em nova aba, "Voltar ao topo" e troca de tema lá dentro ficam por conferir. O defeito de m3 foi reproduzido em `srcdoc`, não no claude.ai.
- **A publicação privada do conjunto fictício** que o registro relata: não há stream nem endereço para conferir.
- **A skill publicando**: nenhuma rodada; não rodei `claude -p`.
- **Se a ferramenta `Artifact` funciona no modo `-p`**: só vi que ela está na lista de ferramentas das sessões.
- **O conteúdo da área de transferência** depois de copiar: o navegador negou a leitura. Vi a confirmação da página.
- **O painel real aberto no navegador**: não abri. Conferi os dois arquivos por fora (contagens, planilha embutida, impressão digital), sem imprimir linha de pessoa.
- **O registro com formato `painel`**: não chamei a RPC. Li a definição: aceita `csv` e `painel`, e a tabela tem a mesma restrição.
- **Os seis defeitos plantados**: não repeti.
- **Leitor de tela, Firefox, Safari, macOS, PowerShell 7**: nada. As receitas rodaram em PowerShell 5.1 e Python 3.12, no Windows.
- **Os trechos de correção de m3 e m4** não foram rodados. Os de M2 foram.
- **Uma leitura em partes de verdade** (`§4`): M1 vem da comparação entre duas rodadas salvas e de uma conta refeita por fora, não de uma leitura em quatro partes.
- **A consulta inteira com linhas**: rodei com `ate = 0`. As linhas reais vêm dos arquivos das rodadas.
- **Memória do agente**: não atualizada, por instrução de não alterar nenhum arquivo além deste. Meus experimentos, todos com dados fictícios, ficaram no scratchpad da sessão (`rev3/`).


---

## Tratamento dos achados (13/10/2026, por quem executou a tarefa)

Correções aplicadas nos arquivos do plugin e nos testes, e conferidas numa segunda leva (registro em [03_task.md](03_task.md), "Registro da execução"): 55 de 55 na montagem, 248 de 248 no navegador e duas rodadas reais com a publicação bloqueada por um gancho de teste. `ob_cold_call_deliveries` segue com 0 linhas.

| Achado | O que foi feito |
|---|---|
| **M1** — a leitura em partes não fecha com o painel | **Corrigido no texto** (a consulta está certa): o `§4` passou a exigir igualdade só do `md5_do_arquivo` e do `md5_dos_pks`, e diz que a parte `painel` e o `md5_do_painel` são um par, guardado da última resposta. As tabelas do `§1` e do `§5` dizem o mesmo. Sem rodada: nenhuma leitura real veio em partes. |
| **M2** — a PowerShell dizia que gravou sem gravar | **Corrigido**: `$ErrorActionPreference = 'Stop'` nas receitas do `§2` e do `§5`. Testado nas duas linguagens: pasta de saída e modelo inexistentes param com erro, sem falar em conferência. |
| **M3** — a trava de publicação tinha porta aberta | **Corrigido**: a skill só publica se a pessoa respondeu "painel" à pergunta de formato ou pediu a página com as próprias palavras; "os dois", "tanto faz" e "painel" dito antes levam à pergunta de destino, e a skill espera. A pergunta de formato e a de destino dizem que "a lista sai deste computador e fica guardada lá". Reteste: com o painel pedido sem destino, a skill perguntou e parou. |
| **M4** — o caminho de publicar não foi exercitado, e a explicação estava errada | **Parcial.** A frase errada foi corrigida no registro: a CLI tem a ferramenta. Com um gancho que recusa a publicação, a skill foi vista perguntando o destino, montando a versão de publicar, chamando a publicação com os parâmetros certos (sem dado de ninguém) e caindo para o arquivo quando a chamada falhou; e, em outra rodada, avisando que não havia como publicar. **Segue sem rodada**: a entrega da página publicada, que só fecha publicando a lista real — pede o "sim" do dono. A receita PowerShell continua provada só pelo gerador. |
| **m1** — codificação da parte `painel` | **Corrigido**: o `§5` pede UTF-8 e diz por quê. Testado com BOM, CRLF e linhas em branco no fim. |
| **m2** — as duas receitas divergiam fora do caminho feliz | **Corrigido**: o modo é conferido nas duas (`publicar` ou `arquivo`, em minúsculas; outro valor não grava); a saída do script ficou só com letras sem acento, para não depender da codificação do terminal; o texto diz o que fazer com apóstrofo no caminho e com `.ps1` gravado sem BOM. Testado em pasta com espaço e acento. |
| **m3** — "Voltar ao topo" navegava | **Corrigido**: virou botão, que rola a página e devolve o foco à aba ativa, sem trocar de endereço. |
| **m4** — qualquer endereço virava link "LinkedIn" | **Corrigido**: só endereço do `linkedin.com`; o resto aparece como texto. |
| **m5** — apóstrofo que é do dado some | **Documentado**, sem mudança: a página não tem como distinguir. Está dito em `csv-cold-call.md`; não acontece no telefone. |
| **m6** — acessibilidade | **Corrigido**: aviso para navegador sem JavaScript; painéis de aba alcançáveis pelo teclado; botão de copiar com 32 px de altura e pelo menos 100 de largura; o aviso de reserva não supõe Windows. |
| **m7** — "modelo inteiro" prometia mais do que confere | **Corrigido no texto**: a conferência olha os três pontos de encaixe e o texto diz que ela não garante o resto da página. |
| **m8** — cópias da lista esquecidas na área temporária | **Corrigido**: passo 9 da skill manda apagar o que sobrou depois do registro ou do "não". As pastas das rodadas de teste e as áreas temporárias delas foram apagadas. **Ficam** os históricos das cinco sessões de teste em `~/.claude/projects/` (pastas terminadas em `Temp-cct3`…`cct3e`), que guardam a resposta do banco: apagar é decisão do dono. |
| **m9** — três textos soltos | **Corrigido**: a mensagem de painel que não confere tem um texto para cada causa; o registro de "os dois" grava planilha; a entrega da página diz que ela fica na conta até ser apagada e como apagar. |
| **m10** — os testes afirmavam mais do que provavam | **Corrigido onde dava**: a versão publicada roda sob uma política que bloqueia recurso de fora; o gerador prova que os dois blocos do tema escuro são iguais e testa mais de uma forma de entrada. O resto está dito no `README.md` dos testes: teclado sintético, Top 50 contra o gerador e não contra o banco, cópia sem gesto real. |
| **m11** — decisões e caixas | **Corrigido**: caixas marcadas; a execução e as perguntas ao dono estão em `contexto-e-decisoes.md`. |

### Perguntas ao dono que este review deixou

1. **E-mail no painel.** O painel mostra o e-mail de cada pessoa (304 hoje), que não está na lista de colunas do RF-09. Entrou porque é pelo e-mail que se procura a pessoa no HubSpot, e na primeira leva só 89 das 303 pessoas tinham LinkedIn. Fica?
2. **Publicar é o caminho da v1?** A página publicada só abre para quem gerou, e cada geração deixa mais uma página com cerca de 300 pessoas na conta, até alguém apagar. O painel em arquivo faz o mesmo sem nada sair da máquina. Mantém a página publicada como opção, ou a v1 fica só com o arquivo?
3. **Se mantiver: posso rodar uma geração publicando a lista real**, para fechar o único teste que falta?
4. **Top 50 sem filtros.** Pela contagem do review, 7 das 50 pessoas da aba têm telefone, e 37 estão em cadência. Vale a aba ter o filtro "só com telefone"?
5. **A pergunta de formato tem três respostas** (planilha, página, arquivo); o RF-08 fala em duas. Fica assim?

**Respondidas pelo dono em 13/10/2026** (D25 a D28 em [contexto-e-decisoes.md](contexto-e-decisoes.md)): 1 — fica. 2 — sim, a página publicada é caminho da v1. 3 — pode. 4 — "decida por mim": os filtros passaram a valer para as duas abas, e a Top 50 são os 50 sinais mais recentes entre quem passa neles (com "só com telefone", as 43 que têm número). 5 — ok.

A geração autorizada na resposta 3 foi rodada e **não publicou**: a ferramenta de publicação pede a confirmação de quem opera na tela, e a rodada de teste não tem ninguém na frente. A skill fez o que o texto manda (avisou e entregou em arquivo). A entrega da página publicada continua sem rodada; fecha numa sessão interativa.

**Revisão de 14/10/2026 (D29):** a publicação saiu da skill e o painel é sempre arquivo. Com isso, os achados M3 e M4 (trava e cobertura da publicação) perdem o objeto, e as perguntas 2 e 3 acima ficam superadas.

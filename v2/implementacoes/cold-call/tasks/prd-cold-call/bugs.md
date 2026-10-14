# Bugs — Skill `/cold-call` (lista de ligação por engajamento)

> Abertos pelo QA de **2026-10-14** ([`qa_report.md`](qa_report.md)), contra o projeto `pbvjsixlqnuzcnqahbxu`
> e a árvore de trabalho da branch `feat/passos-engajamento-plugin-0.5.0` (sem commit). Os de banco foram
> reproduzidos no vivo, **só por leitura** ou dentro de bloco desfeito. Os de texto têm `arquivo:linha`.
>
> **Sobre as capturas de tela.** Nenhum destes bugs é visual: dois são de contrato entre documentação e banco,
> um é da suíte de testes, dois são de texto da skill. A evidência de cada um é a saída da consulta ou do
> comando que o reproduz, citada abaixo. Captura da lista real não entra aqui porque ela tem dado pessoal
> (telefone e e-mail); as capturas do painel em [`qa_evidencias/`](qa_evidencias/) são todas do conjunto
> fictício de `03_testes/`.

| ID | Descrição | Severidade | Origem | Status (bugfix de 14/10/2026) |
|---|---|---|---|---|
| BUG-01 | A skill documenta uma trava "mesma empresa" para site e LinkedIn da empresa que **a fila não tem** | **Média** | skill + plugin (texto) × banco | **corrigido** (migração `020`) |
| BUG-02 | O bloco 3 da suíte da tarefa 1.0 **não roda do arquivo**: aborta no primeiro `insert` e a prova do rollback falha | **Média** | testes (banco) | **corrigido** (66/66 do arquivo) |
| BUG-03 | `03_testes/`: a `saida/` do repositório foi gerada com um modelo anterior e o `README.md` descreve o critério antigo | Baixa | testes (painel) | **corrigido** (49/49, 240/240) |
| BUG-04 | `SKILL.md` se contradiz sobre quais mensagens saem sem o `COMO-PONTUA` | Baixa | skill (texto) | **corrigido** |
| BUG-05 | O `COMO-PONTUA` ("texto fixo, não reescreva") saiu reescrito em 2 de 3 rodadas reais | Baixa | skill (comportamento) | **corrigido** (D38: sentido fixo) |

---

## BUG-01 — A trava "mesma empresa" está nos textos, não no banco

**Severidade:** Média · **Requisito:** D35 (site e LinkedIn da empresa na planilha), RF-09 (colunas do painel)

**Onde**

- `plugins/outbound-campaigns/skills/lista-cold-call/references/csv-cold-call.md:53-61` — "o domínio do e-mail
  da pessoa, **só se o e-mail for corporativo** → o do cadastro da empresa, **só se o cadastro for da mesma
  empresa do lead**"; "`linkedin_empresa`: o que veio com o lead → o do cadastro da empresa, **só se for a
  mesma empresa**"; e "Sem essa trava, a linha mostraria a empresa da campanha com o site ou o LinkedIn de
  outra (achado do review da tarefa 6.0, 4 de 290 linhas)".
- `plugins/outbound-campaigns/README.md:81-84` — "O site vem do lead, do domínio do e-mail corporativo da
  pessoa (nunca de e-mail gratuito) ou do cadastro da empresa — este, só quando é a mesma empresa da campanha".
- O banco (`019_ob_cold_call_lista_completa_campos.sql:293-309`, a view no ar, `viewdef` `648eb4bc…`) faz
  outra coisa: `company_domain = coalesce(lead, targets.domain, targets.url, e-mail corporativo)` e
  `company_linkedin_url = coalesce(lead, targets.linkedin_page)`, **sem conferir se o cadastro é da mesma
  empresa**, e com o cadastro **antes** do e-mail.
- A TechSpec (`techspec.md:85`) e o contrato 9 do `cold-call/README.md:43` descrevem o que o banco faz. Os
  dois textos que a skill e o time leem descrevem outra coisa.

**O que acontece.** Os textos foram escritos como se a migração `020` do achado M1 do review da 6.0
([`06_task_review.md`](06_task_review.md), "M1") já existisse. Ela não existe: a última migração da feature é
a `019` (`supabase_migrations.schema_migrations`, conferido às 18:59 UTC). Hoje a planilha mostra, em poucas
linhas, o site ou o LinkedIn de uma empresa que não é a da coluna `empresa`, e a skill, que usa o
`csv-cold-call.md` "para explicar ao usuário", diria a quem pergunta que isso não acontece.

**Evidência (14/10, 290 pessoas na fila, só contagens):**

| Medida | Valor |
|---|---|
| Linhas com empresa no cadastro (`targets`) | 118 |
| … cujo cadastro parece outra empresa (nome normalizado diferente **e** domínio diferente do lead e do e-mail) | 2 |
| Linhas em que o site vem do cadastro e o e-mail corporativo da pessoa é de outro domínio | 3 |
| Linhas em que `site_empresa` é diferente do que a regra documentada daria | **3** |
| Linhas em que `linkedin_empresa` é diferente do que a regra documentada daria | **3** |

**Reproduzir.** A consulta de contagem está no `qa_report.md`, seção "BUG-01 — consulta". Ela compara, linha a
linha, o valor da view com `coalesce(domínio do lead, domínio do e-mail corporativo, cadastro só se for a
mesma empresa)`.

**Correção sugerida.** É uma escolha do dono, a mesma que o review da 6.0 deixou: (a) aplicar a `020` com a
trava (a expressão sugerida está no `06_task_review.md`, M1) e manter os textos; ou (b) voltar os dois textos
ao que o banco faz ("o cadastro da empresa preenche quando o lead não tem; pode ser a empresa atual da pessoa,
se ela trocou de emprego"). Os dois caminhos fecham o bug; deixar texto e banco divergentes, não.

- **Status:** Corrigido (14/10/2026).
- **Correção aplicada:** o dono escolheu o caminho (a). Migração **`020`** (`ob_cold_call_020_site_mesma_empresa`,
  versão `20261014204006`, arquivo [`020_ob_cold_call_site_mesma_empresa.sql`](../../020_ob_cold_call_site_mesma_empresa.sql),
  md5 `d831e61a…` = `statements[1]`): `mesma_empresa` = o cadastro existe e tem o mesmo nome normalizado do lead ou
  um domínio igual ao do lead ou ao do e-mail; `company_domain` = lead → e-mail corporativo → cadastro só se
  `mesma_empresa`; `company_linkedin_url` = lead → cadastro só se `mesma_empresa`. Só a view muda, e só essas duas
  colunas. Os textos da skill e do plugin ficaram como estavam (já descreviam a trava); `csv-cold-call.md` ganhou
  a definição exata de "mesma empresa", o README do plugin a frase do LinkedIn da empresa, e o contrato 9 do
  `cold-call/README.md` e a TechSpec (`:85`) passaram a dizer o que a `020` faz. Decisão D37.
- **Testes de regressão:**
  - A consulta de reprodução deste bug (`qa_report.md`, "BUG-01 — consulta") contra a view: **3/3 divergências na
    `019` → 0/0 na `020`**, no mesmo comando (view nova como temporária × view no ar). Reverter a `020` traz o 3/3 de volta.
  - Régua intacta: md5 das 31 colunas `dab09bf5…` dos dois lados antes de aplicar e `409d5f67…` dos dois lados
    depois (a `019` recriada do texto aplicado × a `020` no ar); 0 diferenças nas outras 33 colunas.
  - Bloco 3 da suíte `005`, do arquivo, sobre a `020`: 66/66.
  - Rodada real `/cold-call us` → planilha → "não": ver BUG-02 a 05 e o fim deste arquivo.

---

## BUG-02 — O bloco 3 da suíte `005` não roda do arquivo

**Severidade:** Média · **Requisitos cobertos por esse bloco:** RF-03 (Brasil e mercado ambíguo), RF-04
(situação do telefone), RF-06 (notas de bloqueio e de HubSpot), RF-11 (novo/antigo, subiu de faixa, registro)

**Onde:** `v2/implementacoes/cold-call/005_ob_cold_call_fila.test.sql`, linhas 218-605 (bloco 3); o defeito
está em `:250` (escolha dos casos sobre toda a fila) e `:594` (prova do rollback).

**O que acontece.** O bloco foi escrito em 13/10, quando `ob_cold_call_phone_enrich` estava vazia. Desde a
tarefa 4.0 ela tem **72 linhas reais** (65 `found`, 7 `not_found`). O bloco escolhe pessoas reais da fila
pela ordem do `pk` e insere linhas de controle **com o `pk` delas**; quando uma delas já tem linha real, o
`insert` bate na chave primária e o bloco aborta antes da primeira asserção. A asserção 110 ainda soma
`count(*)` da tabela de controle inteira como "resíduo", então falharia mesmo sem o aborto (o próprio arquivo
avisa disso em `:588-589`, e ninguém trocou).

**Evidência.** Rodado do arquivo em 14/10, às ~19:05 UTC; a impressão digital do texto executado, calculada
pelo próprio Postgres, é a do arquivo (`92d46013bb7072ff4a4a1cbd2767a54c`, 29.972 bytes, linhas 218-605):

```
n=110  FALHOU - 72 linhas ficaram
n=999  FALHOU - 23505 duplicate key value violates unique constraint "ob_cold_call_phone_enrich_pkey"
```

Nenhuma das 65 asserções rodou. Não ficou resíduo (conferido em seguida, pelos filtros `zz-` e
`ZZ-TESTE-COLD-CALL` de todas as tabelas tocadas). Isto confirma a "dívida de teste" do `CLAUDE.md` da
feature: o bloco não só não tinha sido reexecutado depois da correção de 13/10 — ele não roda mais.

**O comportamento está certo.** O QA rodou uma variante com **duas trocas declaradas**, aplicadas pelo
próprio Postgres sobre o texto do arquivo (cada uma casou exatamente uma vez; md5 da variante
`5e04a8817bf99d55810a0c1915967a60`):

1. `:250` — `_s0` só com quem **não** tem linha de controle (por `pk`, `lead_id` ou `people_id`);
2. `:594` — o resíduo da tabela de controle medido contra uma impressão digital tirada antes do bloco
   (contagem + md5 das linhas), não contra zero.

Resultado: **66 de 66 OK** (65 asserções + o rollback). O detalhe está no `qa_report.md`.

**Correção sugerida.** Levar as duas trocas para o arquivo (e o mesmo cuidado para `ob_cold_call_deliveries`,
que hoje está vazia mas deixa de estar na primeira entrega real registrada), rodar o bloco do arquivo e
registrar o placar com o md5 novo no `cold-call/README.md` e no `CLAUDE.md` da feature.

- **Status:** Corrigido (14/10/2026).
- **Correção aplicada:** no arquivo `005_ob_cold_call_fila.test.sql`, bloco 3: (1) `_sall` = a fila inteira e
  `_s0` = só quem não tem linha real de controle **nem entrega**, casando como a view casa (pk, qualquer lead da
  pessoa, `people_id`) — as duas trocas validadas pelo QA, mais `ob_cold_call_deliveries`; (2) as contagens
  absolutas que supunham a fila sem nota, sem entrega e sem bloqueio (38, 44, 55, 58, 66, 81, 101) passam a comparar
  com a foto da fila inteira; (3) o domínio único dos casos de bloqueio é medido na fila inteira; (4) a 110 compara
  as duas tabelas de apoio e "fila sem e-mail" com uma impressão digital (linhas + md5) tirada antes do bloco. O
  cabeçalho do arquivo diz que o bloco não supõe as tabelas vazias.
- **Testes de regressão:** o próprio bloco 3, rodado **do arquivo** (trecho em tabela temporária + `execute` +
  md5 calculado pelo Postgres na resposta): md5 `a504047fb9343eab8cf372475643a66d` (32.292 bytes) = md5 do trecho
  no disco; **66/66** às 20:16 UTC (view `019`) e **66/66** às 20:42 UTC (view `020`). Depois de cada rodada: 72
  linhas de controle, 0 com `zz-`, 0 entregas, 0 linhas de teste nas outras tabelas. O arquivo anterior (md5
  `92d46013…`) é o caso que falha (`999 … 23505` e `110 … 72 linhas`). Registrado no `cold-call/README.md` ("Bloco 3
  rodado do arquivo") e no `CLAUDE.md` da feature.

---

## BUG-03 — `03_testes/` fora de sincronia com o modelo do painel

**Severidade:** Baixa · **Requisito:** RF-09 (a prova do painel)

**Onde**

- `tasks/prd-cold-call/03_testes/saida/` — gerada às 15:53 com um modelo **diferente** do atual. O
  `saida/modelo.html` tem md5 `3f521e6d…`; o `painel-template.html` atual tem `74aa3722…`. A diferença são as
  linhas 331 e 335 (o critério do LinkedIn da pessoa): a `saida/` aceita `qualquer.subdominio.linkedin.com`;
  o modelo atual só `linkedin.com` e `www.linkedin.com`, sem usuário, senha ou porta, e o link sai sempre em
  `https`. Os 13 arquivos `.html` da `saida/` diferem dos que o gerador produz hoje; o `esperado.json` é igual.
- `03_testes/README.md:50` — placar "231 de 231"; a página de testes atual tem **240** testes.
- `03_testes/README.md:54` — "O LinkedIn da pessoa segue outro critério, mais largo, e não foi mexido: aceita …
  qualquer `*.linkedin.com`, e o link leva o endereço como veio — um LinkedIn de pessoa em `http://` vira link
  com `href` em `http://`". O modelo atual faz o contrário nos três pontos.

**O que acontece.** A `saida/` é a prova guardada de que "os testes rodaram sobre o modelo atual" (foi o que o
review da 6.0 conferiu). Hoje ela é a prova de outro modelo. O `CLAUDE.md` da feature manda rodar `03_testes/`
de novo quando o modelo muda; o modelo mudou (tratamento do m7 do review), e a pasta não acompanhou.

**Evidência.** Regerado numa cópia da pasta (fora do repositório): montagem **49 de 49**; página de testes
**240 de 240** com o modelo atual (Playwright, `qa_evidencias/resultado-e2e.json`, item `T00`). `diff` entre
`saida/modelo.html` do repositório e o regerado: só as linhas 331 e 335.

**Correção sugerida.** Rodar `python gera_ficticio.py` sem argumento, abrir `testes.html`, e atualizar o placar
e o parágrafo do LinkedIn da pessoa no `README.md` de `03_testes/`.

- **Status:** Corrigido (14/10/2026).
- **Correção aplicada:** `python gera_ficticio.py` sem argumento regerou a `saida/` com o modelo atual
  (`saida/modelo.html` = `painel-template.html`, md5 `74aa3722…`). `03_testes/README.md`: placar novo (49/49 e
  240/240) numa linha própria e o parágrafo do LinkedIn da pessoa reescrito para o critério atual (só `linkedin.com`
  e `www.linkedin.com`, sem usuário, senha ou porta, `href` sempre em `https`).
- **Testes de regressão:** montagem **49 de 49**; `testes.html` no navegador do app, servido por
  `testes-painel-cold-call` (`.claude/launch.json`): **240 de 240**.

---

## BUG-04 — O `SKILL.md` diz duas coisas sobre o `COMO-PONTUA`

**Severidade:** Baixa · **Requisito:** D36 (a régua aparece logo que a skill é chamada)

**Onde:** `plugins/outbound-campaigns/skills/lista-cold-call/SKILL.md:65-66` diz que o `ARGUMENTO-INVALIDO` "É a
**única** mensagem que sai sem o `COMO-PONTUA`". O mesmo arquivo, em `:181`, manda o `FILA-INDISPONIVEL` sair
"sem o `COMO-PONTUA`", e `mensagens-cold-call.md:57-58` lista as duas exceções.

**O que acontece.** É o achado m1 do review da 6.0, que ficou aberto pela metade (a linha 181 foi corrigida; a
65-66, não). O comportamento observado está certo: na rodada em que a leitura foi negada
(`qa_evidencias/rodadas/r2-sem-permissao.md`), a skill deu o erro sem o bloco da régua. Mas o texto que manda
é ambíguo, e uma sessão que leia só o passo 1 pode pôr a régua em cima de uma mensagem de erro.

**Correção sugerida.** Em `SKILL.md:65-66`: "É, com o erro de leitura (`FILA-INDISPONIVEL`), uma das duas
mensagens que saem sem o `COMO-PONTUA`".

- **Status:** Corrigido (14/10/2026).
- **Correção aplicada:** `SKILL.md:65-67` com o texto sugerido. Os três lugares (`SKILL.md` passo 1, a tabela de
  casos de borda e `mensagens-cold-call.md`) dizem agora a mesma coisa.
- **Testes de regressão:** é texto: conferido por busca de `COMO-PONTUA` nos dois arquivos (nenhuma outra
  exceção nem "única"). O comportamento já estava certo (`qa_evidencias/rodadas/r2-sem-permissao.md`).

---

## BUG-05 — O `COMO-PONTUA` saiu reescrito

**Severidade:** Baixa · **Requisito:** D36

**Onde:** `mensagens-cold-call.md:60-61` — "É texto fixo … Não resuma, não reescreva". `SKILL.md:83-84` — "É
texto fixo — não resuma, não reescreva, não pule".

**O que acontece.** Nas três rodadas reais que chegaram à leitura, o bloco abriu a primeira resposta, como
pedido. Na do Brasil (`r2.md`) ele saiu **literal**. Nas dos EUA (`r3.md`) e dos dois mercados (`r4.md`) ele
saiu **reescrito**: os travessões viraram dois-pontos, frases foram partidas, e trechos mudaram de palavra
("Abertura e clique automáticos não contam: feitos em menos de 5 minutos" → "Aberturas e cliques automáticos
não contam: são os feitos menos de 5 minutos depois do envio"; "está quente agora" → "é alguém quente agora").
O sentido se manteve em todas; os números (2 / +1 / +1 / 3 / 2, 5 minutos, cortes 5/4/3/até 2) também.

**Hipótese.** A troca sistemática de travessão por dois-pontos sugere que uma regra de estilo do ambiente de
quem opera (instruções de usuário que evitam travessão) vence a instrução da skill. Se for isso, cada operador
verá um texto um pouco diferente.

**Correção sugerida.** Decidir se "texto fixo" é exigência (aí vale pôr o bloco num formato que o modelo copia
sem reescrever, como citação marcada, e dizer que a regra de estilo não se aplica a ele) ou se basta o sentido
(aí trocar "não reescreva" por "pode ajustar a forma, nunca os números nem as regras").

- **Status:** Corrigido (14/10/2026).
- **Correção aplicada:** o dono escolheu **"sentido fixo, forma livre"** (D38). `mensagens-cold-call.md` diz o
  que pode variar (partir frase, trocar travessão por dois-pontos, mudar palavra) e lista o que nunca muda (os
  números 2/+1/+1/3/2, os 5 minutos, os cortes 5+/4/3/até 2, as regras de sinal real, do aceite e das janelas, e
  nenhum item de fora); `SKILL.md` passo 3 aponta para lá.
- **Testes de regressão:** rodada real `/cold-call us` (fim deste arquivo): o bloco abre a primeira resposta e
  traz todos os números e regras da lista.

---

## Verificação final do bugfix (14/10/2026, ~20:47–20:50 UTC)

Rodada real da skill com o plugin carregado da pasta (`claude -p --plugin-dir`, o `rodada.sh` do QA), numa pasta
fora do repositório, depois da `020` e de todas as edições de texto:

| Turno | Resultado |
|---|---|
| `/cold-call us` | O `COMO-PONTUA` abre a resposta, com **todos** os números e regras (2 / +1 / +1 / 3 / 2; 5 minutos e o leitor da Apple; cortes 5+ / 4 / 3 / até 2; as três janelas; em branco ≠ zero) — com forma própria (dois-pontos no lugar de travessão), o que a D38 permite. Resumo: 290 pessoas, 0 / 32 / 15 / 243 · 0 / 12 / 10 / 105 · 0 / 2 / 6 / 72, 106 com telefone (37%), 1 aviso de HubSpot. US$ 1,09 |
| `planilha` | `cold-call-us-2026-10-14.csv`: BOM, LF, cabeçalho de 21 colunas, 290 linhas, 0 violações no `confere_csv.py` do QA; 138 LinkedIns de empresa (eram 142 com a `019`). **md5 do conteúdo `3e9af7bce9d2b0ccb76401d44863e29e` = `md5_do_arquivo` que o banco devolveu à skill às 17:47 (Brasília)**. US$ 1,19 |
| `não` | "Não gravei nada"; `ob_cold_call_deliveries` seguiu com **0** linhas. Avisou da cópia no histórico da sessão. US$ 1,27 |

A consulta `§1` rodada à parte às 17:49, como está no arquivo (mercado `us`, só o resumo), trouxe as mesmas
pessoas na mesma ordem (`md5_dos_pks` `6041cde9…` igual) e um `md5_do_arquivo` diferente (`07c447fb…`): entre
20:46 e 20:50 UTC entraram 3 aberturas/cliques reais, que mudam a coluna `motivo`. A prova de que planilha = banco
é a do momento da leitura, acima. A pasta da rodada e o histórico da sessão (com a resposta do banco, que tem dado
pessoal) foram apagados ao fim.

Também: `claude plugin validate` passa no plugin e no `marketplace.json`.

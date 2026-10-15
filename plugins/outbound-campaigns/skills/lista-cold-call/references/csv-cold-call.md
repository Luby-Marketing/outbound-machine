# Contrato da planilha de ligação (CSV)

O arquivo que a skill `lista-cold-call` entrega. As linhas vêm **prontas** da leitura (`receitas-cold-call.md §1`):
este arquivo diz o que cada coluna significa, para você explicar ao usuário e conferir o resultado. Não monte
linha à mão e não reordene colunas.

## O arquivo

| Item | Regra |
|---|---|
| Nome | `cold-call-<mercado>-<AAAA-MM-DD>.csv` — `<mercado>` é `br`, `us` ou `geral` (os dois). Vem pronto na chave `arquivo` do resumo; a data é a de Brasília |
| Onde | na pasta de trabalho da sessão, a mesma em que o usuário recebe arquivos. Nunca em pasta pública nem em serviço de compartilhamento |
| Codificação | UTF-8 **com BOM** — sem ele, o Excel troca os acentos |
| Separador | ponto e vírgula (`;`) — é o que o Excel em português abre direto com dois cliques |
| Aspas | só nos campos que contêm `;` ou aspas; aspas internas dobradas |
| Linhas | o cabeçalho + **uma linha por pessoa**; fim de linha simples |
| Ordem | da mais quente para a mais fria: pontos em 30 dias; no empate, os novos primeiro, depois quem subiu de faixa, depois o sinal mais recente |

Se já existir um arquivo com o mesmo nome (segunda lista do mesmo mercado no mesmo dia), não sobrescreva em
silêncio: grave com a hora no fim (`cold-call-us-2026-10-13-1542.csv`) e diga ao usuário qual é o novo.

## As 23 colunas (nesta ordem)

| # | Coluna | O que traz | Valores |
|---|---|---|---|
| 1 | `status` | se a pessoa já saiu numa lista registrada | `novo` · `antigo` |
| 2 | `primeira_entrega` | quando saiu pela primeira vez | data `DD/MM/AAAA`; em branco para `novo` |
| 3 | `subiu_de_faixa` | já saiu antes e hoje está numa faixa mais quente | `sim` · `não` |
| 4 | `faixa_anterior` | a faixa com que saiu na última lista | nome da faixa; em branco para `novo` |
| 5 | `faixa` | a faixa de hoje, pela janela de 30 dias | `ligar urgente` · `ligar` · `aquecer` · `cadência` |
| 6 | `pts_30d` | pontos nos últimos 30 dias | número, sempre preenchido |
| 7 | `pts_14d` | pontos nos últimos 14 dias | número, ou **em branco** |
| 8 | `pts_7d` | pontos nos últimos 7 dias | número, ou **em branco** |
| 9 | `nome` | nome e sobrenome | |
| 10 | `empresa` | | |
| 11 | `cargo` | o do lead; se estiver vazio, o do cadastro da pessoa | pode vir em branco |
| 12 | `telefone` | pronto para discar, sem apóstrofo | pode vir **em branco** |
| 13 | `linkedin` | endereço do perfil da pessoa: o do lead; se estiver vazio, o do cadastro da pessoa | pode vir em branco |
| 14 | `email` | | |
| 15 | `mercado` | o mercado da **campanha** em que a pessoa está | `BR` · `US` |
| 16 | `pais` | o país da pessoa, quando conhecido | pode vir em branco |
| 17 | `motivo` | o que ela fez, em palavras | ex.: `abriu 4× em 3 dias, 2 e-mails · clicou` |
| 18 | `ultimo_sinal` | data do sinal mais recente | `DD/MM/AAAA` |
| 19 | `atencao` | pontos de atenção antes de ligar | em branco quando não há nenhum |
| 20 | `site_empresa` | o site da empresa, **só o domínio** | ex.: `acme.com`; pode vir em branco |
| 21 | `linkedin_empresa` | a página da empresa no LinkedIn, endereço completo | como veio da origem — em geral `http://www.linkedin.com/company/…` (formato do Apollo); pode vir em branco |
| 22 | `setor_empresa` | o setor principal da empresa, como o Apollo o escreve (em inglês, em geral em minúsculas) | ex.: `information technology & services`; pode vir em branco |
| 23 | `funcionarios_empresa` | o número de funcionários da empresa, **em faixa** | `1 a 10` · `11 a 50` · `51 a 200` · `201 a 500` · `501 a 1.000` · `1.001 a 5.000` · `5.001 a 10.000` · `mais de 10.000`; pode vir em branco |

### De onde vêm a empresa, o cargo e os LinkedIns

As colunas 20 e 21 entraram em 14/10/2026, **no fim** da linha: as 19 de antes continuam na mesma ordem. As
colunas 22 e 23 entraram depois, também em 14/10/2026 (tarefa 7.0), de novo **no fim**: as 21 de antes
continuam na mesma ordem. Cada campo é o primeiro que existir, nesta ordem; sem nenhum, sai em branco.

- **`site_empresa`:** o domínio que veio com o lead → o domínio do e-mail da pessoa, **só se o e-mail for
  corporativo** → o do cadastro da empresa, **só se o cadastro for da mesma empresa do lead**. E-mail gratuito
  (Gmail, Hotmail, Yahoo, UOL, BOL…) nunca vira site: o domínio dele não diz nada sobre a empresa.
- **`linkedin_empresa`:** o que veio com o lead → o do cadastro da empresa, **só se for a mesma empresa**.
- **`setor_empresa`** e **`funcionarios_empresa`:** só do cadastro da empresa, **só se for a mesma empresa**
  (a campanha não traz esses dois). O cadastro é preenchido pela busca de telefone: quem ainda não foi buscado
  fica em branco até a busca chegar a ele. A faixa de funcionários é a do LinkedIn e é escrita com "a", nunca
  com hífen — o Excel leria `1-10` como data.
- **O que conta como "a mesma empresa":** o nome do cadastro igual ao da coluna `empresa` (sem diferença de
  maiúscula, pontuação ou sufixo como "Inc.", "LLC" ou "Ltda"), **ou** o site do cadastro igual ao domínio que veio com o lead ou ao
  do e-mail da pessoa. Fora disso, o cadastro não preenche nada: a coluna fica com o que veio da campanha, ou
  em branco.
- **Por que a trava:** o cadastro da pessoa guarda o emprego **atual** que o Apollo achou, que pode não ser a
  empresa da campanha. Sem ela, a linha mostraria a empresa da campanha com o site ou o LinkedIn de outra (achado
  do review da tarefa 6.0; corrigido na fila em 14/10/2026, migração `020`; o setor e os funcionários seguem a
  mesma trava desde a migração `021`). Quem trocou de emprego fica com o site do e-mail da campanha e sem
  LinkedIn, setor e número de funcionários da empresa.
- **`cargo`** e **`linkedin`** (o da pessoa): os do lead; quando o lead não tem, os do cadastro da pessoa.

## Três leituras que o usuário erra se você não disser

- **Em branco não é zero** (`pts_14d`, `pts_7d`). Em branco quer dizer que a pessoa **não teve sinal real
  naquele período**; zero quer dizer que teve, mas fraco demais para pontuar. Quem tem número nas três colunas
  continua ativo até a última semana — é o melhor indício de quem está quente agora.
- **Telefone em branco é esperado.** A pessoa entra na lista mesmo sem número, porque as faixas mais frias
  podem receber outra ação que não a ligação. O número aparece sozinho numa lista futura, se for encontrado.
- **`mercado` não é `pais`.** O mercado diz de qual operação é a campanha (Brasil ou EUA) e é ele que separa
  as listas; o país é onde a pessoa está, e só existe para parte delas.

## A coluna `atencao`

Junta, separados por ` | `, os avisos que existirem para a pessoa. Ela **sinaliza, não remove**: a pessoa
continua na lista e quem decide é quem liga.

| Texto | O que significa |
|---|---|
| `empresa na lista de bloqueio: <empresa> · <motivo> · <como casou>` | a empresa está na lista das que a Luby não prospecta. "domínio do e-mail" é certeza; "nome parecido" pode ser homônimo |
| `negócio aberto no HubSpot` · `passado ao BDR em <data>` · `reunião marcada (<data>)` | já existe conversa comercial com a pessoa. A data da reunião pode já ter passado |
| `telefone em lista de não-ligar (DNC): confirmar antes de ligar` | o número da coluna `telefone` está numa lista de não-ligar (marca do Apollo). Nos EUA, ligar para celular nessa lista pede cuidado legal; quem liga decide. Só vale para números trazidos pela busca de telefone a partir de 14/10/2026 |
| `mercado a confirmar (campanhas do Brasil e dos EUA)` | a pessoa está em campanhas dos dois mercados; a lista usou o do sinal mais recente |

A situação do telefone **não** entra aqui: a planilha só mostra se há número ou não. Quantas pessoas têm
busca em andamento, quantas ainda não foram buscadas e quantas a busca não encontrou está no resumo.

## O painel lê este mesmo arquivo

O painel de consulta (`painel-template.html`) não tem dados próprios: ele recebe este arquivo embutido,
inteiro, e o mostra de outro jeito (`receitas-cold-call.md §5`). Cinco consequências:

- **Mudou coluna aqui, mudou lá.** A página confere o cabeçalho contra as 23 colunas deste contrato e se
  recusa a mostrar a lista se ele vier diferente. Coluna nova ou renomeada pede ajuste no modelo.
- **O apóstrofo de proteção sai no painel.** Texto que a planilha leria como fórmula ganha um apóstrofo na
  frente; ele só serve ao Excel, e a página o retira antes de mostrar ou copiar. A página não tem como
  distinguir esse apóstrofo de um que já fosse do dado: um texto que comece, de origem, por apóstrofo
  seguido de `=`, `+`, `@` ou `-` aparece no painel sem o apóstrofo. No telefone isso não acontece (a fila
  já entrega o número sem apóstrofo na frente); nos outros campos é raro e não muda quem é a pessoa.
- **O Top 50 não sai deste arquivo.** A coluna `ultimo_sinal` só tem o dia; a ordem do sinal mais recente,
  com a hora, vem da mesma leitura, na parte `painel`, para a lista inteira. A aba mostra os 50 primeiros
  dessa ordem entre quem passa nos filtros.
- **Site e LinkedIn da empresa viram links só quando são seguros.** No painel, eles aparecem logo abaixo da
  empresa: o site vira link só quando é um domínio (ex.: `acme.com`); o LinkedIn da empresa, só quando é um
  endereço do linkedin.com (o link sai sempre em `https`). Qualquer outro valor aparece como texto, e campo
  em branco não aparece. Por isso a coluna 20 tem de vir **só com o domínio** — com `https://` ou barra no
  fim, ela aparece como texto.
- **Setor e funcionários da empresa são sempre texto.** Aparecem junto da empresa, nunca como link; campo em
  branco não aparece.

O painel mostra as mesmas 23 colunas, inclusive o e-mail, que é por onde se procura a pessoa no HubSpot.

## Abrir a planilha (só se o usuário perguntar)

- **Excel em português:** dois cliques, abre em colunas e com acento.
- **Excel em inglês** (tudo numa coluna só): *Data → From Text/CSV*, separador *Semicolon*.
- **Google Planilhas:** *Arquivo → Importar*; o separador é detectado sozinho.
- **Telefone sem o `+`:** a planilha tratou o número como conta. Na importação, marque a coluna `telefone`
  como **texto**.

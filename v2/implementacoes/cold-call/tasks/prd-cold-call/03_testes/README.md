# Testes do painel de ligação (tarefa 3.0)

Tudo aqui usa **dados fictícios**: nomes, empresas, e-mails, telefones, sites e LinkedIns inventados. Os sites terminam em `.example`, reservado para exemplos. Nenhuma linha da fila real entra nesta pasta.

## O que tem

| Arquivo | Para quê |
|---|---|
| `gera_ficticio.py` | Gera quatro conjuntos fictícios no contrato da planilha, de **21 colunas** (`cheio` com 120 pessoas dos dois mercados, `us` com 80, `pequeno` com 7, `vazio`), monta os painéis com as receitas do `§5` de `receitas-cold-call.md` **como estão escritas** (Python e PowerShell) e confere a montagem. Gera também seis planilhas fora do contrato, que o painel tem de recusar. |
| `testes.html` | Abre os painéis gerados e confere, no navegador, o que a tarefa pede: contagem por aba, Top 50, filtros e combinações, estados vazios, marcas, textos difíceis, links (o da pessoa e os da empresa), teclado, largura de celular, contraste nos dois temas e a recusa de cabeçalho errado. |
| `saida/` | O que o gerador produz. Pode ser apagada e refeita. |

Em `saida/`, para cada conjunto: `<nome>.html`, o painel como a skill o entrega. Mais `modelo.html` (o modelo sem dados), `quebrado.html` (um painel com o total adulterado), as seis páginas que têm de ser recusadas (`cab-19`, `cab-trocada`, `cab-faltando`, `cab-sobrando`, `cab-renomeada`, `linha-curta`) e `esperado.json` (as contagens e o resultado esperado de cada pessoa, que a página de testes cobra).

## Como rodar

```bash
python gera_ficticio.py
```

```bash
python -m http.server 8765 --bind 127.0.0.1
```

Depois abra `http://localhost:8765/testes.html`. O placar no alto diz quantos testes passaram; cada falha aparece em vermelho, com o obtido e o esperado. A página precisa ser servida por HTTP: aberta direto do disco, o navegador não deixa uma página ler a outra. No navegador do app há a configuração `testes-painel-cold-call` em `.claude/launch.json`, que sobe esse mesmo servidor. A página busca cada painel de novo antes de abri-lo: o gerador regrava os arquivos nos mesmos endereços, e sem isso o navegador podia testar a versão anterior, guardada.

O gerador aceita a pasta da skill como argumento, se ela não estiver em `C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call`. É assim que se plantam defeitos sem tocar no modelo de verdade: copie `references/painel-template.html` e `references/receitas-cold-call.md` para uma pasta temporária, estrague a cópia, rode `python gera_ficticio.py <pasta temporária>` e abra a página de testes; depois rode `python gera_ficticio.py` sem argumento para voltar ao modelo real.

Ao fim, o gerador compara o cabeçalho que a consulta do `§1` escreve com o que o modelo lê. Se forem diferentes, imprime um **AVISO** (fora da contagem): todo painel montado da lista real mostraria a recusa até os dois andarem juntos.

## O que os conjuntos fictícios exercitam

- as quatro faixas, os dois mercados, novo, antigo e antigo que subiu de faixa;
- pontos em branco nas janelas de 14 e 7 dias;
- telefone em branco, telefone que a planilha protege com apóstrofo, telefone fora do padrão;
- nome com aspas, empresa com ponto e vírgula, texto com cara de fórmula, marcação HTML e um `<script>` dentro de um campo;
- nome e empresa muito longos, pessoa sem nome, pessoa sem empresa, país em branco;
- LinkedIn da pessoa com endereço completo, em `http://` (o formato do export do Apollo), sem esquema, com endereço perigoso (`javascript:`) e com texto que não é endereço;
- **site da empresa** (coluna 20): em branco, domínio, domínio com `www`, subdomínio de vários níveis, maiúsculas; e, como texto, nunca link: `javascript:`, `<script>` depois do domínio, `"><img>`, com esquema (`https://`, `ftp://`), com espaço, com `@`, com porta, com caminho, com consulta, sem ponto, endereço numérico, hífen no começo (que a planilha protege com apóstrofo), ponto no fim, ponto duplo, sublinhado e um texto longo sem espaço;
- **LinkedIn da empresa** (coluna 21): em branco; `http://www.linkedin.com/...` (o formato do export do Apollo, que é o da fila real, inclusive `http://www.linkedin.com/company/x`) e `http://linkedin.com/...`, que viram link com o mesmo endereço em `https://`; `https` com e sem `www`; maiúsculas no esquema e no domínio; e, como texto: outro domínio, domínio que só termina em `linkedin.com` (`falsolinkedin.com`), subdomínio que não é `www`, domínio parecido (`www.linkedin.com.exemplo.example`), `@` antes e depois do domínio, sem esquema, `//`, `ftp:`, porta (inclusive `:443` em `http`), espaço, barra invertida, `javascript:`, `data:`, `"><img>` e um texto longo sem espaço;
- uma, duas e nenhuma nota de atenção;
- sinais no mesmo dia em horas diferentes, para provar que o Top 50 segue a hora e não só a data;
- cabeçalho fora do contrato: o de 19 colunas (planilha de antes de 14/10), as duas colunas novas trocadas, faltando uma, sobrando uma, uma renomeada, e o cabeçalho certo com uma linha curta.

## Placar

| Data | Montagem (`gera_ficticio.py`) | Navegador (`testes.html`) | O que mudou |
|---|---|---|---|
| 13/10/2026 | 37 de 37 | 182 de 182 | ver `03_task.md`, "Quarta leva" |
| 14/10/2026 | 49 de 49 | 231 de 231 | a planilha passou a 21 colunas (`site_empresa` e `linkedin_empresa` no fim); o painel mostra os dois ao lado da empresa e só aceita o cabeçalho de 21. O LinkedIn da empresa vira link em `http` ou `https` (a fila real traz `http://`), sempre com `href` em `https` |
| 14/10/2026 (bugfix do QA, BUG-03) | **49 de 49** | **240 de 240** | o LinkedIn da pessoa passou ao mesmo critério do da empresa (tratamento do m7 do review da 6.0): só `linkedin.com` e `www.linkedin.com`, sem usuário, senha ou porta, `href` sempre em `https`; a página de testes passou de 231 para 240 conferências. A `saida/` foi regerada com o modelo atual (`saida/modelo.html` = `painel-template.html`, md5 `74aa3722…`) |

Na rodada de 14/10, nove defeitos foram plantados, um de cada vez, numa cópia do modelo; **os nove foram acusados** (entre parênteses, quantos testes falharam): site sem conferência (13), LinkedIn da empresa aceitando outro domínio (5), LinkedIn da empresa em `http://` com o `href` mantendo `http:` (6), LinkedIn da empresa aceitando `ftp:` (3), cabeçalho aceito se for o começo do contrato, o que deixa passar o de 19 colunas (3), link sem `noopener noreferrer` (1), rótulo sem dizer de que empresa é (4), links da empresa fora da ordem do Tab (3) e valor inválido tratado como HTML em vez de texto (7). Depois, os painéis foram refeitos com o modelo real e as duas conferências voltaram ao placar acima. Três testes antigos procuravam qualquer link dentro da pessoa e passaram a olhar só o LinkedIn dela, porque agora a pessoa tem também os links da empresa.

**O LinkedIn da pessoa segue o mesmo critério do da empresa** (desde o tratamento do m7 do review da 6.0): aceita `http`, `https` ou endereço sem esquema (a que põe `https://`), **só** em `linkedin.com` ou `www.linkedin.com`, sem usuário, senha ou porta; o link sai **sempre** em `https`, inclusive o que veio em `http://` (o formato do export do Apollo). Outro subdomínio (`br.linkedin.com`), `user:pass@` e porta ficam como texto. Os testes da pessoa conferem o `href` exato, não só que virou link.

## O que a página de testes não prova

- **O tema escuro pela preferência do sistema.** A página de testes liga o escuro pela escolha explícita (`data-theme`), que é o que ela consegue fazer de dentro de outra página. O outro caminho — o do sistema — é conferido de outro jeito: o gerador prova que os dois blocos do tema escuro têm exatamente os mesmos valores, e a conferência manual usa a emulação do navegador.
- **O teclado de verdade.** As setas das abas são eventos disparados pela página de testes, e a ordem do Tab é calculada pela ordem da página (sem `tabindex` positivo, os links da empresa logo antes do botão de copiar da mesma pessoa). Apertar Tab de verdade, o espaço nas caixas e as setas no mercado são conferência manual. Em 14/10 a tecla Tab real, no navegador do app, percorreu site → LinkedIn da empresa → Copiar → LinkedIn da pessoa, com o contorno de foco visível.
- **A ordem do Top 50 contra o banco.** Aqui a página obedece à ordem que o gerador calculou. Que a consulta devolve a ordem certa (pela hora do último sinal) é conferido no banco.
- **A cópia do telefone com um clique de verdade.** Sem gesto de usuário o navegador pode recusar a cópia; a página de testes só confere que o painel confirma ou deixa o número selecionado. A cópia real é conferência manual: copiar no painel e colar na área de texto que existe no alto de `testes.html`.
- **Se a fila entrega só o domínio no site.** O painel só faz link de um domínio sem mais nada; se a consulta trouxer `https://acme.com` ou `acme.com/`, a pessoa vê o valor como texto, não como link. Que a coluna vem limpa é conferência da consulta, no banco (em 14/10, os 291 sites da fila real eram todos só domínio, em minúsculas, e os 142 LinkedIns de empresa vinham todos em `http://www.linkedin.com/...`; só contagens, nenhum valor copiado para cá).

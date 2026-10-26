# Plugin `outbound-campaigns`

Gerência de campanhas da **Outbound Machine** da Luby (motor `ob_*`, Supabase **nearsmart**
`pbvjsixlqnuzcnqahbxu`) — para o time criar e operar campanhas de outbound (e-mail, LinkedIn ou multicanal)
sem tocar em SQL na mão, para entregar ao comercial a lista de quem ligar, e para transformar a rede de 1º grau de
um perfil numa campanha de mensagens revisada por ele.

## O que tem

| Comando | Skill | O que faz |
|---|---|---|
| `/campanha-nova` | `criar-campanha-outbound` | Cria uma campanha do zero: campanha (paused) → senders → cadência (inclusive **visitar o perfil, curtir e comentar**) → copy → leads (CSV) → load → revisão → **go-live**. |
| `/campanha-leads` | `adicionar-leads-campanha` | Adiciona um lote novo de leads (CSV) a uma campanha existente. Avisa se a campanha está `active` (envia já). |
| `/campanha-status` | `status-campanha-outbound` | Report de andamento (só leitura): funil real por canal, enrollments, erros, taxas. |
| `/bloqueio` | `bloqueio-empresas` | Mantém a lista de empresas que **não** devem ser prospectadas: bloquear · liberar · consultar. Ao bloquear, varre quem daquela empresa já está em campanha e oferece parar. |
| `/engajamento` | `engajamento` | Rotina de engajamento no LinkedIn: curtir/reagir nas publicações do próprio lead para aquecê-lo. Criar (parada → carga → **resumo de segurança** → no ar), status, editar e parar. |
| `/gerar-campanha-conexoes` | `campanha-conexoes` | Campanha a partir das **conexões de 1º grau** de um perfil, cruzadas com **uma oferta** do catálogo: lê a rede, lê os perfis sem usar a conta e **o site da empresa** de cada um (custo e tempo antes), tira quem não pode entrar, dá nota, **planilha 1** (quem serve) → cartão de voz → mensagens → **planilha 2** (o que vai ser dito) → campanha pausada → resumo → "sim" → no ar. Também mantém o **catálogo de ofertas**. |
| `/cold-call [br\|us]` | `lista-cold-call` | Lista de ligação do comercial: quem deu sinal **real** de interesse nas campanhas nos últimos 30 dias, do mais quente ao mais frio, com telefone e motivo. Resumo → planilha ou painel (arquivos na sua máquina) → com o seu "sim", registra a lista como entregue. |

As skills também disparam por linguagem natural (ex.: "criar uma campanha de LinkedIn", "subir mais leads na
campanha X", "como está a campanha Y", "não prospectar a empresa Z", "curtir os posts dessa lista", "gerar a
lista de ligação dos EUA", "quem da minha rede serve para a oferta de legado").

> O comando e a skill têm **nomes diferentes de propósito** (`/gerar-campanha-conexoes` × `campanha-conexoes`,
> como `/cold-call` × `lista-cold-call`): com o mesmo nome eles se sombreiam e o pedido em linguagem natural
> recebia o texto do comando em vez da skill.

### Sobre o engajamento (`/engajamento`)
A rotina reage às publicações **do próprio lead** por N dias, com **uma conta fixa por pessoa**, dentro do
horário comercial **do perfil que reage** e de um teto diário próprio de reações (separado do de convites).
Ela pode existir **sozinha**, sem e-mail e sem convite.

> ⚠️ **A reação é pública e permanente.** O LinkedIn, pelo nosso provedor, **não permite remover a reação por
> integração** — não existe desfazer. Por isso a skill exige um "sim" explícito diante de um resumo que diz
> isso com todas as letras, diz quantas reações permanecem no ar quando você para, e responde a um pedido de
> desfazer com a **lista de publicações para remoção manual** (com o perfil que curtiu — só ele consegue
> descurtir). Empresa bloqueada, opt-out e quem já respondeu ficam de fora **sempre**, sem rota de exceção.

### Sobre visitar, curtir e comentar na cadência (desde a v0.5)
Além da rotina do `/engajamento`, os três viraram **toques de uma campanha**: visitar o perfil, curtir um post
e comentar um post entram na sequência ao lado de convite e mensagem, montados no `/campanha-nova`. Dá para
fazer uma campanha **só de aquecimento**. O `/campanha-status` mostra o volume de cada um junto do resto, a
lista dos comentários publicados, os toques pulados e as respostas.

> ⚠️ **O comentário é público e permanente.** Não existe apagar nem editar pela integração — só a pessoa dona do
> perfil que comentou remove, à mão, no LinkedIn. Por isso: eles entram **só em campanha nova** (montados antes
> de as pessoas entrarem), cada post passa por uma leitura da IA antes (luto, demissão, política e polêmica
> ficam de fora), o texto é conferido antes de sair, os limites são baixos (30 visitas / 15 curtidas / **8
> comentários** por perfil por dia) e a campanha **só vai ao ar depois de um resumo com exemplos reais e um
> "sim" explícito**. Pausar interrompe o futuro — **não apaga** o que já saiu.

### Sobre a campanha a partir das conexões (`/gerar-campanha-conexoes`, desde a v0.7)
A rede de 1º grau de um perfil da Luby vira campanha de mensagens **assinada por ele**, cruzada com **uma oferta**
do catálogo (modernização de legado foi a primeira). A conversa tem **duas paradas de revisão**, e nada sai
sem as duas:

1. **Quem serve** — uma planilha com quem passou pela nota mínima, a nota, uma frase dizendo por quê e a marca de
   quem já está em outra campanha ou já respondeu. Tirar a linha é tirar a pessoa. A lista de quem ficou de
   fora, com o motivo, sai a pedido.
2. **O que vai ser dito** — a mesma planilha com as mensagens de cada pessoa, escritas na **voz do dono** (um
   cartão de voz feito dos posts dele e de mensagens que ele cola, aprovado uma vez). Ele reescreve o que
   quiser, e **o texto aprovado é o texto que sai, letra por letra**.

- **Ler a rede não visita ninguém**, e a leitura dos perfis é feita **sem a sessão da conta**: ninguém é
  notificado e os limites do LinkedIn do perfil ficam intactos. Antes de ler, a skill diz **quanto custa e
  quanto tempo leva**; há um teto de gasto por análise, que limita **a leitura dos perfis e dos sites** — a nota e as
  mensagens não param nele (o custo de cada uma é mostrado antes de rodar).
- **A planilha vai e volta como arquivo** (Google Sheets, CSV com vírgula), lida pelo servidor — nunca colada na
  conversa. O arquivo é apagado do servidor depois de aplicado; a cópia no Drive e no computador é do usuário.
- **Quem pediu para não ser contatado, empresa bloqueada e quem já entrou na mesma oferta** ficam de fora antes
  da nota; um pedido de não contatar feito na conversa vale para as próximas análises também.
- **A campanha nasce pausada**, com o próprio perfil como único remetente e o horário comercial do mercado dele.
  Antes do "sim" a skill mostra o resumo inteiro — pessoas, idioma, mensagens, ritmo, em quanto tempo a lista
  acaba — e **a conferência das mensagens** (três números). A ativação confere tudo de novo no banco.
- A análise **pode ser retomada** em outro dia, de onde parou.

**Desde a v0.7.1 — o site da empresa** (`prd-site-empresa-e-ofertas`):

- **No mesmo "sim" da leitura dos perfis**, a skill lê também o **site da empresa** de cada conexão: o que ela faz, se é
  **concorrente** da Luby, se é **bom alvo** e quais ofertas encaixam — sempre com o trecho do site de onde veio. O custo
  aparece numa **linha própria**, como **estimativa** (o limite é o teto), e é **somado ao mesmo teto** da análise; o teto não
  sobe depois de criado. O site é lido uma vez por empresa e reaproveitado por até três meses. **O "sim" é sempre pedido**,
  mesmo numa rede já lida: é ele que autoriza a leitura dos sites.
- Se o crédito de um serviço acabar no meio, a leitura **para inteira e a skill pergunta** antes de religar; se o teto não
  couber ou acabar, ela oferece **começar uma análise nova com teto maior** (o que ela sugere: **sem o site lido, a empresa não
  é conferida como concorrente**) ou **seguir sem os sites que faltam**.
- A leitura dos sites **para entre uma tentativa e outra** e só o relógio de hora em hora a acorda: a skill a acorda de novo
  **cada vez que o usuário volta** à conversa — e nunca o prende esperando.
- **Concorrente** (pelo site) é o **único corte automático** novo; "não é bom alvo" **só marca** — quem decide é o dono, na
  planilha. Empresa sem site ou com o site fora do ar não conta contra ninguém.
- As planilhas ganham **seis colunas do site** (setor, potencial cliente, concorrente, bom alvo, países, ofertas que encaixam),
  **só de leitura** — célula vazia é "não dá para saber" —, e a planilha das mensagens ganha, **ao lado de cada mensagem**, os
  **trechos do site** que ela pode citar, com o endereço da página e a data, para o dono conferir o que a mensagem afirma.
- O **catálogo de ofertas** pela conversa pede setores (da lista), países, porte mínimo por país, cargos que decidem e que
  influenciam, sinais (com onde aparecem e peso) e quando a oferta não serve — escrito como algo que se vê.

> ⚠️ **Até o plugin 0.7.1 chegar ao time, não rodem `/gerar-campanha-conexoes` em rede real.** A 0.7.0 manda pular o "sim"
> numa rede já lida — e desde a leitura do site a triagem recusa sem ele, sem a conversa saber dizer por quê —, não pergunta o
> que fazer quando a leitura do site para, e ainda pede a oferta no formato antigo. "Chegar ao time" = o merge do PR da 0.7.1
> **e** o `/plugin marketplace update` em cada máquina; confira com `/plugin` (a versão tem de ser **0.7.1**).

> ⚠️ **Limites, ditos sem rodeio:**
> - **Mensagem enviada no LinkedIn não volta.** Pausar segura só o que ainda não saiu.
> - O ritmo é o **limite diário do perfil**, dividido com as campanhas que já estão no ar nele — a skill não o
>   sobe. Uma rede de algumas centenas de pessoas com 2 mensagens leva semanas.
> - Não lê posts nem comentários das conexões, não manda convite nem e-mail, e não usa duas ofertas na mesma
>   análise (rode outra: a leitura dos perfis e dos sites é reaproveitada sem pagar de novo).
> - Do site da empresa, **não usa nome de pessoa** nem blog e notícias. A leitura fica guardada num local privado só enquanto
>   vale; o serviço que lê os sites é de terceiros e guarda as páginas públicas num cache dele.
> - Quem a IA não conseguiu escrever sem afirmar o que o perfil e o site não dizem **fica fora da campanha** (o dono pode
>   falar com a pessoa direto pelo LinkedIn).

### Sobre a lista de bloqueio
A conferência acontece **sozinha** quando entram leads (nas duas skills de entrada): se alguém da lista aparecer
no CSV, o plugin mostra quais empresas são e pergunta o que fazer **antes** de matricular — a sugestão é sempre
tirar só daquela campanha, que é reversível.

> ⚠️ **Limite, dito sem rodeio: o motor não confere bloqueio na hora de enviar.** A checagem é na **entrada de
> leads** e ao **bloquear uma empresa**. Quem já estava dentro de uma campanha antes de a empresa ser bloqueada
> **continua recebendo** até alguém rodar a varredura do `/bloqueio`. O gerador offline
> `scripts/csv_to_ob_leads.py` também não confere nada — ele avisa isso na própria saída.

### Sobre a lista de ligação (`/cold-call`, desde a v0.6)
A lista sai pronta de uma fila que o banco já calcula: abertura de e-mail que não foi de robô (aberturas e
cliques automáticos dos filtros de segurança ficam de fora), clique em link do e-mail e aceite de convite no LinkedIn
(o aceite só conta junto com uma abertura de verdade), pontuados nas janelas de 7, 14 e 30 dias. Vem **todo mundo** que deu sinal em 30
dias, em quatro faixas — **ligar urgente** (5 pontos ou mais), **ligar** (4), **aquecer** (3) e **cadência**
(até 2) —, da mais quente para a mais fria. Quem pediu para sair, teve o e-mail devolvido ou está marcado para
nunca contatar não aparece; quem respondeu também não — mas a exclusão vale **para o registro em que a
resposta aconteceu**: se a mesma pessoa está em outra campanha, ou cadastrada de novo com o mesmo e-mail, ela
pode aparecer por esse outro registro.

- **A régua aparece primeiro:** a primeira resposta do `/cold-call` abre mostrando
  como a pontuação funciona — quanto vale cada sinal, o que não conta e o que as janelas de 30, 14 e 7 dias
  querem dizer. O resumo, depois, traz só os números da lista.
- **Mercado:** `/cold-call br`, `/cold-call us` ou só `/cold-call` (os dois). O mercado é o da **campanha**,
  não o país da pessoa. Se o mercado pedido não tiver ninguém, a skill diz quantas pessoas há no outro.
- **Telefone:** uma busca automática no Apollo roda à parte, em dias úteis, e vai preenchendo os números.
  Quem ainda não tem aparece **com o campo em branco**; o resumo diz quantos estão nessa situação. Número
  que o Apollo marca como "não ligar" (DNC) aparece com aviso — mas a marca só existe para os números
  trazidos pela busca a partir de 14/10/2026: **telefone sem aviso não quer dizer liberado**.
- **Novo × antigo:** cada pessoa sai como **nova** (nunca saiu numa lista registrada) ou **antiga** (com a
  data da primeira entrega), e quem já saiu e **subiu de faixa** aparece destacado, com a faixa anterior.
- **Formato:** **planilha** (CSV com `;` e datas em `DD/MM/AAAA`, que o Excel em português abre direto) ou
  **painel** (uma página que abre no navegador, sem internet: abas *Todos* e *Top 50*, filtros por mercado,
  "novos ou que subiram de faixa" e "só com telefone", botão de copiar o telefone). Os dois são arquivos na
  pasta da sessão, conferidos contra o banco antes da entrega.
- **Empresa e pessoa:** a planilha tem 23 colunas; as quatro últimas são o **site** (só o domínio), o
  **LinkedIn da empresa**, o **setor** e o **número de funcionários em faixa** (`1 a 10` … `mais de 10.000`,
  com "a" e nunca com hífen, que o Excel leria como data), e podem vir em branco. O site vem do lead, do domínio
  do e-mail corporativo da pessoa (nunca de e-mail gratuito) ou do cadastro da empresa — este, só quando é a
  mesma empresa da campanha. O LinkedIn da empresa vem do lead ou, com a mesma trava, do cadastro; setor e
  funcionários vêm só do cadastro, com a mesma trava (desde a v0.6.1). Cargo e LinkedIn da pessoa vêm do lead e,
  quando ele está vazio, do cadastro da pessoa.
- **Registro:** no fim, a skill pergunta se registra a lista como entregue. Só com um **"sim"** e o **seu
  nome**; sem isso, a lista vale como prévia e nada é gravado. É esse registro que faz alguém virar
  "antigo" na próxima lista. Desfazer um registro é manual, por quem cuida do motor.

> ⚠️ **Limites, ditos sem rodeio** (a skill repete os dois primeiros em toda geração):
> - **"Antigo" não quer dizer "já ligado".** A marca só diz que a pessoa já saiu numa lista. O plugin não
>   registra se a ligação foi feita nem como terminou: quem já recebeu ligação **continua aparecendo**
>   enquanto der sinal. E registrar uma lista que não chegou ao comercial marca todo mundo como antigo à toa.
> - **O aviso de HubSpot cobre pouco.** Ele só enxerga a nossa cópia local do HubSpot, que é pequena.
>   **Pessoa sem aviso pode ter negócio aberto lá** — na dúvida, confira no HubSpot antes de ligar.
> - **A lista tem dado pessoal** (telefone, e-mail, LinkedIn). A skill **não publica nada** — nem o painel —
>   e não gera link. Leve o arquivo ao comercial por um canal interno; **nunca por link público**. Além dos
>   arquivos entregues, o próprio Claude Code guarda a resposta do banco (a lista inteira) no histórico da
>   conversa, na sua máquina: a skill avisa onde está e não mexe nela — apagar é escolha sua.
> - Empresa na lista de bloqueio e conversa no HubSpot aparecem como **aviso**: ninguém sai da lista por
>   isso, quem liga decide.
> - A skill **não busca telefone** e **não registra o resultado das ligações**.

## Estrutura
```
outbound-campaigns/
├── .claude-plugin/plugin.json
├── skills/
│   ├── motor-outbound-base/        # skill-BASE: as 7 de tarefa carregam ela 1º
│   │   ├── SKILL.md                # contrato + regra de linguagem c/ o usuário
│   │   └── references/             # contrato-motor, sql-receitas, copy-guia, csv-leads,
│   │                               #   enriquecimento-people, como-falar-com-usuario,
│   │                               #   bloqueio-empresas
│   ├── criar-campanha-outbound/SKILL.md
│   ├── adicionar-leads-campanha/SKILL.md
│   ├── status-campanha-outbound/SKILL.md
│   ├── bloqueio-empresas/SKILL.md
│   ├── engajamento/                # rotina de engajamento no LinkedIn (ob_eng_*)
│   │   ├── SKILL.md                # o fluxo da conversa
│   │   └── references/             # receitas-engajamento (bastidor) + mensagens-engajamento (pt-BR)
│   ├── lista-cold-call/            # lista de ligação do comercial (ob_cold_call_*)
│   │   ├── SKILL.md                # o fluxo da conversa e as quatro travas
│   │   └── references/             # receitas-cold-call (bastidor), csv-cold-call (as 23 colunas),
│   │                               #   mensagens-cold-call (pt-BR), painel-template.html (o painel)
│   └── campanha-conexoes/          # campanha a partir das conexões de 1º grau (ob_cx_*)
│       ├── SKILL.md                # as etapas, as sete travas e as decisões de negócio
│       └── references/             # receitas-conexoes (bastidor), mensagens-conexoes (pt-BR)
├── commands/{campanha-nova, campanha-leads, campanha-status, bloqueio, engajamento, cold-call,
│             gerar-campanha-conexoes}.md
├── scripts/csv_to_ob_leads.py      # compartilhado
└── README.md
```
> **Padrão de compartilhamento** (igual ao `luby-google-ads-toolkit`): o conhecimento comum mora numa
> **skill-base** que as skills de tarefa carregam primeiro — robusto, sem caminhos relativos frágeis.

## Quem faz o quê
- **Setup (uma vez, técnico):** instalar o plugin e garantir que o Supabase MCP aponta para o nearsmart. Feito
  pela Karime / TI. Passos abaixo.
- **Uso (dia a dia, não-técnico):** o time só digita `/campanha-nova`, `/campanha-leads`, `/campanha-status`,
  `/bloqueio`, `/engajamento`, `/cold-call` ou `/gerar-campanha-conexoes` (ou pede em português: "criar uma
  campanha de LinkedIn", "como está a campanha X", "bloquear a empresa Y", "quem ligar hoje nos EUA", "campanha
  com as minhas conexões"). As skills conversam em linguagem de
  marketing e fazem o resto por baixo.

## Instalar

**Testar já (sessão atual, sem persistir):**
```bash
claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"
```

**Instalar para o time (pelo GitHub — recomendado):**
```
/plugin marketplace add https://github.com/Luby-Marketing/outbound-machine
/plugin install outbound-campaigns
```
No Claude Code 2.1.275 ou mais novo, dá num passo só:
`/plugin install outbound-campaigns --marketplace Luby-Marketing/outbound-machine`.
É o caminho que o time deve usar: não exige clonar o repo nem ter um caminho específico na máquina, e as
versões novas chegam com `/plugin marketplace update` (é preciso acesso ao repositório). Depois de atualizar,
abra uma sessão nova: `/plugin` deve mostrar a versão **0.7.1** (com `/gerar-campanha-conexoes` e a leitura do site da
empresa). Com **0.7.0**, não use `/gerar-campanha-conexoes` em rede real (aviso acima).

**A partir de um clone local** (se você já tem o repo na máquina): aponte para a **raiz** dele —
`/plugin marketplace add C:/dev/Tasks/outbound_machine` —, não para `plugins/`. O manifesto do marketplace
mora em `.claude-plugin/marketplace.json` na raiz.

> ⚠️ Ao instalar o plugin, **remova a skill solta** `~/.claude/skills/criar-campanha-outbound/` para não ter
> duas `criar-campanha-outbound` competindo pelo disparo.

## Pré-requisitos
- Acesso ao Supabase MCP apontando para o projeto `pbvjsixlqnuzcnqahbxu` (nearsmart).
- Para enriquecimento opcional: o MCP do Apollo.
- Para o `/cold-call`: a conexão com o banco precisa poder **gravar** para registrar a lista (só ler não
  basta — sem escrita, a lista sai, mas não fica marcada); e um terminal com **PowerShell** (Windows) ou
  **Python**, com o qual a skill confere a planilha e o painel contra o banco antes de entregar.
- Para o `/gerar-campanha-conexoes`: o `curl` (já vem no Windows) para baixar e devolver as planilhas, e o
  **Google Sheets** (ou o Excel salvando como "CSV UTF-8") para revisá-las. O perfil precisa estar conectado ao
  motor e ativo. A conexão com o banco precisa poder **gravar** (a skill autoriza e religa a leitura do site pelo banco).

## Fronteira (o que este plugin NÃO faz)
- Não mexe na campanha **Talent Pool** que já está no ar (essa tem RUNBOOK próprio).
- Não faz e-mail marketing em massa (lemlist / Resend broadcast).
- Não liga para ninguém, não registra o resultado de ligação e não publica a lista de ligação.
- Não conecta perfil novo de LinkedIn, não sobe o limite diário de nenhum perfil e não desfaz mensagem enviada.
- Só o motor `ob_*` do nearsmart.

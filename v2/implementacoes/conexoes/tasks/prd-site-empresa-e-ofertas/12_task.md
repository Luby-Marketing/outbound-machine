# Tarefa 12.0: Skill e plugin 0.8.0

> **Revisão de 26/10** ([`revisao-leitura-local.md`](revisao-leitura-local.md)). Quarta tarefa da leitura do site no
> computador: a superfície que o time usa.

## Visão geral

A skill `campanha-conexoes` passa a cuidar do leitor local, para que ninguém do time instale nada à mão (decisão C):

- **instala** o leitor no computador na primeira vez, com um "sim" (~1 GB, uma vez), no **Windows e no Mac**;
- o **confere antes de cada análise**;
- **liga o leitor como processo próprio** depois do "sim" da etapa 5, para que a pessoa possa fechar a conversa (decisão
  G), e o **religa** quando ela volta e ele tinha parado.

O quadro da etapa 5 passa a mostrar o **tempo** dos sites, que a leitura usa a **cota do Claude** da pessoa e que o
**computador precisa ficar ligado**; o dinheiro é só dos perfis (decisão E). Saem o kick, o cron e as falas de custo e de
teto do site. O plugin sobe para **0.8.0** (capacidade nova: o leitor no computador), e a documentação é atualizada.

**A 0.8.0 não é anunciada ao time nesta tarefa:** o aviso espera a validação (13.0) e os gestos da dona que apagam a nuvem
(decisão D).

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (`como-falar-com-usuario.md`: esconder a máquina, nunca uma decisão).
- `writing-skills`, `verification-before-completion`.
</skills>

<requirements>
- **O instalador, pela skill, com o "sim"** — uma vez por computador, **Windows e Mac**:
  - num **caminho curto** (o Windows sem "caminho longo" recusa arquivos da instalação), fora do repositório e fora de
    pasta sincronizada (Windows: `%LOCALAPPDATA%`; Mac: a pasta de dados de aplicativo do usuário — a confirmar);
  - o **Python** e o **Node** nas versões que a 9.0 fechou, trazidos se faltarem;
  - o **crawl4ai v0.9.5** fixo e o navegador por **`playwright install chromium`, sem `--force`** — **nunca** o
    `crawl4ai-setup`;
  - a conferência do **Claude Code com login**;
  - idempotente: rodar de novo conserta o que faltar e não reinstala o que está bom;
  - o "sim" diz o tamanho (~1 GB), o tempo e o que fica no computador.
- **A conferência antes de cada análise:** o navegador abre, a versão é a fixa, o caminho é o curto, o Claude Code tem login
  e responde ao teste curto do adaptador, há espaço em disco. Os problemas da prova (caminho longo, navegador corrompido,
  RAM alta) viram **verificação automática com a correção**, não chamado de suporte.
- **O leitor como processo próprio** (decisão G): ligado depois do "sim" da etapa 5, com o segredo próprio do leitor
  (`CX_SITE_LOCAL_SECRET`, header `x-cx-site-local` — CX-188; nunca o `LI_PUSH_SECRET`) por **variável de ambiente** — nunca em arquivo; segue com a conversa fechada. Enquanto lê, pede ao sistema para não
  suspender, se o sistema permitir (a medir: no Mac, `caffeinate`; no Windows, o equivalente) — fechar a tampa suspende
  mesmo assim, e a fala diz isso. **Na volta**, a skill lê o andamento (o status da 11.0 e o estado local do leitor) e
  religa o leitor se ele parou.
- **O quadro da etapa 5** (decisão E; RF-07 e RF-22 revistos), em linhas próprias:
  - o custo dos perfis, em dinheiro, sob o teto;
  - o tempo dos sites;
  - que a leitura usa a cota do Claude da pessoa — a **mesma da conversa**: se acabar, a leitura para e continua depois,
    e a conversa também fica sem cota nesse intervalo;
  - que o computador precisa ficar ligado.
  Todo número sai de `{chave}` lida do plano (11.0), nunca fixo no texto.
- **As falas novas:** instalar; conferir; o computador ligado; a cota do Claude; a leitura parada — por cota, por login,
  por leitor quebrado — e o retomar (`ob_cx_site_retomar` com a causa nova); o leitor parado porque o computador
  desligou (pausa, não falha).
- **Saem:** o `ob_cx_site_kick` (a skill não o chama mais), o cron, a linha de **custo** do site, o `SITE-TETO`, o
  `SITE-PAROU` por crédito, a conta do teto que cobria os sites. Nunca na fala: "crawl4ai", "Playwright", "Chromium",
  "`claude -p`", "Markdown", "lease", "edge".
- **A regra de UX:** usuário não técnico — esconder a máquina, **nunca esconder decisão**. Instalar ~1 GB, deixar o
  computador ligado e gastar a cota do Claude são decisões dela: cada uma com o padrão proposto e a pergunta.
- **Os docs:**
  - `conexoes/README.md` — contratos `CX-NN` novos; as Dívidas que somem e as que ficam;
  - `v2/implementacoes/INDEX.md` — **só as linhas desta feature** (o arquivo mistura outra frente);
  - `conexoes/CLAUDE.md`;
  - `CREDENCIAIS.md` — a `CRAWL4AI_API_KEY` a apagar depois da 13.0; o `LI_PUSH_SECRET` no leitor por variável de
    ambiente; nenhuma credencial nova (a assinatura do Claude é de cada pessoa);
  - o README do plugin, o `plugin.json` (0.8.0), o `plugins/CLAUDE.md` e o `v2/README.md`;
  - ajustes no PRD e na techspec, se a execução mudar algo.
- **O plugin não guarda segredo nem dado de prospect** (`plugins/CLAUDE.md`): o código do leitor vai no plugin sem
  chave nenhuma. Nenhuma edge é republicada nesta tarefa.
- **As suítes `035`/`036`** atualizadas e verdes, com os mutantes.
</requirements>

### Herdado da 8.0 e do review dela ([`08_task_review.md`](08_task_review.md), seção "Tratamento"; contratos CX-171–CX-184)

- **O "sim" é sempre pedido e o `start` sempre chamado** (CX-137) — continua (decisão E).
- **O kick logo depois do `start` e a cada volta** (CX-182) — sai. No lugar: ligar o leitor depois do `start` e, na volta,
  conferir e religar.
- **O teto limita a leitura dos perfis — a nota e as mensagens não param nele** (CX-180) — continua, agora sem o site.
- **Sem o site lido, ninguém é cortado como concorrente** (CX-181) — continua.
- **O corte de concorrente não volta pela planilha** (`QUEM-NAO-ENTRA`, m3) — continua.
- **"Triagem" fora da fala** (`036/17`) — continua; a lista do que não se diz ganha os termos novos acima.
- **A sessão real por `claude -p --plugin-dir`** (8.5) — o molde da 12.7.

### Herdado da 9.0, da 10.0 e da 11.0

- A **linha de comando do leitor** (`--round`), o servidor local, o estado local só com contadores, onde o código mora
  no plugin (9.0).
- Os **motivos novos de configuração** e o que cada um pede para resolver (9.0).
- O **texto que não fica** e a pasta temporária (10.0).
- As **chaves do plano e do status** em tempo e cota, o **leitor ativo/parado**, o retomar com a causa nova, o kick sem
  efeito (11.0).

### Pontos a levar à dona nesta tarefa

- **O que vai ao Claude da pessoa.** O texto das páginas vai ao Claude pela assinatura pessoal. Na nuvem, o aprofundamento
  usava `data_collection: deny`. Nos planos pessoais, o uso das conversas para treinar modelos depende de uma opção da conta
  de cada pessoa. *(Respondido em 27/10 — decisão 29 do `tasks.md`: o time usa contas pessoais Pro/Max; o instalador
  recomenda desligar a opção antes da 1ª leitura e diz por quê, sem lê-la nem mudá-la sozinho.)*

## Subtarefas

- [ ] 12.1 **O instalador** (Windows e Mac): o caminho curto, o Python e o Node, o crawl4ai fixo, o navegador sem
  `--force`, a conferência do Claude Code; idempotente; o "sim" com o tamanho e o tempo.
- [ ] 12.2 **A conferência antes de cada análise**, com a correção automática dos problemas conhecidos.
- [ ] 12.3 **Ligar o leitor** como processo próprio depois do "sim"; **religar** na volta; pedir para não suspender
  enquanto lê, onde der.
- [ ] 12.4 **Receitas e mensagens** (`receitas-conexoes.md`, `mensagens-conexoes.md`, `SKILL.md`): o quadro com tempo e
  cota; as falas novas; tirar o kick, o `SITE-TETO`, a linha de custo do site e o `SITE-PAROU` por crédito.
- [ ] 12.5 **Plugin 0.8.0 e os docs** listados nos requisitos.
- [ ] 12.6 **Suítes `035`/`036`** e os mutantes.
- [ ] 12.7 **A sessão real** (`claude -p --plugin-dir`) no computador da dona: o instalador de verdade numa pasta nova (não a
  da prova); a análise até a triagem; **fechar a conversa no meio da leitura dos sites e voltar** (o leitor seguiu, ou foi
  religado). **Encerrar a rodada no fim** (gesto da sessão principal com o "sim" da dona). Registro em
  `INTEGRACAO-site-12-0.md`.
- [ ] 12.8 **A publicação**: commit, PR do 0.8.0 e merge **pela dona** (o `INDEX.md` por pedaço). **Sem aviso ao time** até
  a 13.0.

## Detalhes de implementação

`techspec.md`, nas partes marcadas *(revisão 26/10)*: § "Visão dos componentes" (a skill 0.8.0 e a pasta temporária),
§ "Fluxo", § "Dependências técnicas" (o que o computador precisa) e § "Riscos conhecidos" (a cota, o computador ligado, a
instalação, o segredo, o que vai ao Claude). A regra de UX está em
`plugins/outbound-campaigns/skills/motor-outbound-base/references/como-falar-com-usuario.md`.

## Critérios de sucesso

- A skill instala o leitor numa pasta nova e roda uma análise até a triagem, sem nenhum passo à mão, no computador da dona
  (Windows). O Mac é provado na 13.0, mas o instalador já tem o caminho do Mac.
- A conversa fechada no meio da leitura não para a leitura (com o computador ligado); na volta, a skill diz o andamento e
  religa o leitor se ele parou.
- O quadro mostra o tempo, a cota e o computador ligado com os números lidos; nenhum termo técnico na fala.
- `035` e `036` verdes com os mutantes.

## Testes da tarefa

- [ ] Testes unitários — `036` (o texto da skill) e os mutantes.
- [ ] Testes de integração — `035` (receita × banco) e a sessão real da 12.7.
- [ ] Testes E2E — coberto pela 13.0.

## Arquivos relevantes

- `plugins/outbound-campaigns/skills/campanha-conexoes/{SKILL.md, references/receitas-conexoes.md, references/mensagens-conexoes.md}`
  e o leitor local que a 9.0 pôs no plugin
- `plugins/outbound-campaigns/.claude-plugin/plugin.json`, `plugins/outbound-campaigns/README.md`, `plugins/CLAUDE.md`
- `035_ob_cx_receitas.test.sql`, `036_ob_cx_skill.unit.test.mjs`, `036_ob_cx_skill.mutantes.mjs`
- `CREDENCIAIS.md`, `v2/README.md`, `v2/implementacoes/INDEX.md`, `conexoes/README.md`, `conexoes/CLAUDE.md`
- **Criados:** o instalador e a conferência (no plugin), `INTEGRACAO-site-12-0.md`

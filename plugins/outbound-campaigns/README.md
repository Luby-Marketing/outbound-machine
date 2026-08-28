# Plugin `outbound-campaigns`

Gerência de campanhas da **Outbound Machine** da Luby (motor `ob_*`, Supabase **nearsmart**
`pbvjsixlqnuzcnqahbxu`) — para o time criar e operar campanhas de outbound (e-mail, LinkedIn ou multicanal)
sem tocar em SQL na mão.

## O que tem

| Comando | Skill | O que faz |
|---|---|---|
| `/campanha-nova` | `criar-campanha-outbound` | Cria uma campanha do zero: campanha (paused) → senders → cadência → copy → leads (CSV) → load → revisão → **go-live**. |
| `/campanha-leads` | `adicionar-leads-campanha` | Adiciona um lote novo de leads (CSV) a uma campanha existente. Avisa se a campanha está `active` (envia já). |
| `/campanha-status` | `status-campanha-outbound` | Report de andamento (só leitura): funil real por canal, enrollments, erros, taxas. |
| `/bloqueio` | `bloqueio-empresas` | Mantém a lista de empresas que **não** devem ser prospectadas: bloquear · liberar · consultar. Ao bloquear, varre quem daquela empresa já está em campanha e oferece parar. |

As skills também disparam por linguagem natural (ex.: "criar uma campanha de LinkedIn", "subir mais leads na
campanha X", "como está a campanha Y", "não prospectar a empresa Z").

### Sobre a lista de bloqueio
A conferência acontece **sozinha** quando entram leads (nas duas skills de entrada): se alguém da lista aparecer
no CSV, o plugin mostra quais empresas são e pergunta o que fazer **antes** de matricular — a sugestão é sempre
tirar só daquela campanha, que é reversível.

> ⚠️ **Limite, dito sem rodeio: o motor não confere bloqueio na hora de enviar.** A checagem é na **entrada de
> leads** e ao **bloquear uma empresa**. Quem já estava dentro de uma campanha antes de a empresa ser bloqueada
> **continua recebendo** até alguém rodar a varredura do `/bloqueio`. O gerador offline
> `scripts/csv_to_ob_leads.py` também não confere nada — ele avisa isso na própria saída.

## Estrutura
```
outbound-campaigns/
├── .claude-plugin/plugin.json
├── skills/
│   ├── motor-outbound-base/        # skill-BASE: as 4 de tarefa carregam ela 1º
│   │   ├── SKILL.md                # contrato + regra de linguagem c/ o usuário
│   │   └── references/             # contrato-motor, sql-receitas, copy-guia, csv-leads,
│   │                               #   enriquecimento-people, como-falar-com-usuario,
│   │                               #   bloqueio-empresas
│   ├── criar-campanha-outbound/SKILL.md
│   ├── adicionar-leads-campanha/SKILL.md
│   ├── status-campanha-outbound/SKILL.md
│   └── bloqueio-empresas/SKILL.md
├── commands/{campanha-nova, campanha-leads, campanha-status, bloqueio}.md
├── scripts/csv_to_ob_leads.py      # compartilhado
└── README.md
```
> **Padrão de compartilhamento** (igual ao `luby-google-ads-toolkit`): o conhecimento comum mora numa
> **skill-base** que as skills de tarefa carregam primeiro — robusto, sem caminhos relativos frágeis.

## Quem faz o quê
- **Setup (uma vez, técnico):** instalar o plugin e garantir que o Supabase MCP aponta para o nearsmart. Feito
  pela Karime / TI. Passos abaixo.
- **Uso (dia a dia, não-técnico):** o time só digita `/campanha-nova`, `/campanha-leads`, `/campanha-status` ou
  `/bloqueio` (ou pede em português: "criar uma campanha de LinkedIn", "como está a campanha X", "bloquear a
  empresa Y"). As skills conversam em linguagem de marketing e fazem o resto por baixo.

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
É o caminho que o time deve usar: não exige clonar o repo nem ter um caminho específico na máquina, e as
versões novas chegam com `/plugin marketplace update` (é preciso acesso ao repositório).

**A partir de um clone local** (se você já tem o repo na máquina): aponte para a **raiz** dele —
`/plugin marketplace add C:/dev/Tasks/outbound_machine` —, não para `plugins/`. O manifesto do marketplace
mora em `.claude-plugin/marketplace.json` na raiz.

> ⚠️ Ao instalar o plugin, **remova a skill solta** `~/.claude/skills/criar-campanha-outbound/` para não ter
> duas `criar-campanha-outbound` competindo pelo disparo.

## Pré-requisitos
- Acesso ao Supabase MCP apontando para o projeto `pbvjsixlqnuzcnqahbxu` (nearsmart).
- Para enriquecimento opcional: o MCP do Apollo.

## Fronteira (o que este plugin NÃO faz)
- Não mexe na campanha **Talent Pool** que já está no ar (essa tem RUNBOOK próprio).
- Não faz e-mail marketing em massa (lemlist / Resend broadcast).
- Só o motor `ob_*` do nearsmart.

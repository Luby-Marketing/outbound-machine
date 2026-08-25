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

As skills também disparam por linguagem natural (ex.: "criar uma campanha de LinkedIn", "subir mais leads na
campanha X", "como está a campanha Y").

## Estrutura
```
outbound-campaigns/
├── .claude-plugin/plugin.json
├── skills/
│   ├── motor-outbound-base/        # skill-BASE: as 3 de tarefa carregam ela 1º
│   │   ├── SKILL.md                # contrato + regra de linguagem c/ o usuário
│   │   └── references/             # contrato-motor, sql-receitas, copy-guia, csv-leads,
│   │                               #   enriquecimento-people, como-falar-com-usuario
│   ├── criar-campanha-outbound/SKILL.md
│   ├── adicionar-leads-campanha/SKILL.md
│   └── status-campanha-outbound/SKILL.md
├── commands/{campanha-nova, campanha-leads, campanha-status}.md
├── scripts/csv_to_ob_leads.py      # compartilhado
└── README.md
```
> **Padrão de compartilhamento** (igual ao `luby-google-ads-toolkit`): o conhecimento comum mora numa
> **skill-base** que as skills de tarefa carregam primeiro — robusto, sem caminhos relativos frágeis.

## Quem faz o quê
- **Setup (uma vez, técnico):** instalar o plugin e garantir que o Supabase MCP aponta para o nearsmart. Feito
  pela Karime / TI. Passos abaixo.
- **Uso (dia a dia, não-técnico):** o time só digita `/campanha-nova`, `/campanha-leads` ou `/campanha-status`
  (ou pede em português: "criar uma campanha de LinkedIn", "como está a campanha X"). As skills conversam em
  linguagem de marketing e fazem o resto por baixo.

## Instalar

**Testar já (sessão atual, sem persistir):**
```bash
claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"
```

**Instalar para o time (via marketplace local — recomendado):**
```
/plugin marketplace add C:/dev/Tasks/outbound_machine/plugins
/plugin install outbound-campaigns
```
Para distribuir ao time de verdade, versione a pasta `plugins/` num repositório git e faça
`/plugin marketplace add <url-do-repo>`; atualizações chegam com `/plugin marketplace update`.

> ⚠️ Ao instalar o plugin, **remova a skill solta** `~/.claude/skills/criar-campanha-outbound/` para não ter
> duas `criar-campanha-outbound` competindo pelo disparo.

## Pré-requisitos
- Acesso ao Supabase MCP apontando para o projeto `pbvjsixlqnuzcnqahbxu` (nearsmart).
- Para enriquecimento opcional: o MCP do Apollo.

## Fronteira (o que este plugin NÃO faz)
- Não mexe na campanha **Talent Pool** que já está no ar (essa tem RUNBOOK próprio).
- Não faz e-mail marketing em massa (lemlist / Resend broadcast).
- Só o motor `ob_*` do nearsmart.

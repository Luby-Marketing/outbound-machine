# Luby Outbound Machine — a Máquina

Motor de **cold outreach multicanal** (e-mail via Resend + LinkedIn via Unipile) que vive
inteiramente dentro de um projeto **Supabase**: schema Postgres + RPCs plpgsql + `pg_cron` +
Edge Functions (Deno). Não há UI.

> **Este repositório versiona SÓ A MÁQUINA.** Cada campanha que roda em cima dela — config, copy,
> runbook e qualquer dado de prospect — mora no **seu próprio repositório**. A primeira é
> [`Luby-Marketing/talent-pool`](https://github.com/Luby-Marketing/talent-pool). Ver a fronteira em
> [`CLAUDE.md`](CLAUDE.md) e [`v2/README.md`](v2/README.md).

> ⚠️ **O banco é a fonte da verdade, não este repositório.** Os `.sql` e `index.ts` aqui são
> **snapshots do que foi aplicado** — não um pipeline de deploy. O schema vivo pode ter divergido:
> confira contra o banco antes de confiar num arquivo.

## Por onde começar

| Preciso de | Leia |
|---|---|
| Estado do motor, migrations, edge functions, crons, secrets | [`v2/implementacoes/INDEX.md`](v2/implementacoes/INDEX.md) — **o ponto de entrada** |
| Mapa da documentação / onde um doc novo mora | [`v2/README.md`](v2/README.md) |
| Contrato do motor: grafo de objetos, colunas, tipos de toque, armadilhas | [`plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`](plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md) |
| O SQL exato de cada fase (criar → carregar → lançar campanha) | [`.../references/sql-receitas.md`](plugins/outbound-campaigns/skills/motor-outbound-base/references/sql-receitas.md) |
| Ingestão de leads em lote (o único caminho sancionado) | [`.../references/ingestao-leads-endpoint.md`](plugins/outbound-campaigns/skills/motor-outbound-base/references/ingestao-leads-endpoint.md) |
| Alertas de saúde do motor / webhook de recebimento | [`v2/implementacoes/fase2/ALERTAS-MOTOR-RUNBOOK.md`](v2/implementacoes/fase2/ALERTAS-MOTOR-RUNBOOK.md) |
| **Todas as credenciais necessárias** — nomes e onde moram | [`CREDENCIAIS.md`](CREDENCIAIS.md) |
| Convenções para agentes de IA trabalhando no repo | [`CLAUDE.md`](CLAUDE.md) |
| A rotina de engajamento no LinkedIn (`ob_eng_*`) — **plano e código na mesma pasta** | [`v2/implementacoes/engajamento/`](v2/implementacoes/engajamento/) |
| **Especificar e construir uma feature nova** (PRD → techspec → tarefas → execução) | os `create_*.md` / `execute_*.md` em [`v2/implementacoes/engajamento/`](v2/implementacoes/engajamento/) — copie o modelo |

## Estrutura

```
v2/                          arquitetura, manuais e planos do motor
v2/implementacoes/           o que foi de fato aplicado (migrations .sql + edge functions .ts)
  ├── fase1/ fase2/ fase2d/  por FASE (histórico) — e-mail, LinkedIn, copy por IA
  ├── enriquecimento/        ob-enrich-leads (Apollo)
  ├── engajamento/           por FEATURE — a rotina de curtir/reagir INTEIRA:
  │     ├── tasks/prd-engajamento-linkedin/   PRD, techspec, as 10 tarefas, reviews, QA, bugs
  │     ├── tasks/prd-comentarios-linkedin/   o PRD da v2 (comentar) — não construída
  │     ├── create_*.md · execute_*.md        os prompts que produzem uma feature
  │     └── *.sql · edge-functions/ · suítes · GO-LIVE.md · README.md
  └── 00{1..6}_*.sql         ⚠️ rascunho ORIGINAL, SUPERADO — não leia como atual
plugins/outbound-campaigns/  plugin do Claude Code que o time de marketing usa para operar o motor
```

## Regras que não se negocia

- **Nada de segredo em arquivo.** Tudo vive no Supabase Vault (`OB_PUSH_SECRET`, `LI_PUSH_SECRET`,
  `imappw-<email>`). Edge functions rodam `verify_jwt=false` e falham fechado no header.
- **Nada de CSV de leads no repo.** Dados de prospect são pessoais e ficam fora — o `.gitignore`
  bloqueia `*.csv` (exceto o modelo do plugin) e `*.xlsx`.
- **Sempre dry-run antes de mutar produção** (`ob_tick(true, …)`, `ob_load_campaign(…, true)`).
- **Campanha nasce `paused`.** `draft` **não** impede envio — o tick só pula `paused/archived/completed`.

Parada de emergência de qualquer campanha:

```sql
UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';
```

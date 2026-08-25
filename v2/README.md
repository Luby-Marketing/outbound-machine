# 🗺️ Mapa da documentação — Outbound

> **Leia isto primeiro.** Este repositório mistura DUAS coisas que nasceram juntas mas são
> distintas. Este mapa diz o que é o quê e onde cada doc mora.

## A distinção (a regra de ouro)

| | 🏭 **A MÁQUINA** | 🎯 **AS CAMPANHAS** |
|---|---|---|
| O que é | O **motor de outbound** (`ob_*` + `li_*`) — genérico, multicanal (e-mail + LinkedIn), reutilizável | Cada **campanha** específica que roda EM CIMA do motor |
| Exemplo | o `ob_tick`, os senders, o budget, os canais, a cadência modular | **Talent Pool US** (ofertar os 6 candidatos) — a 1ª campanha real |
| Muda quando | evolui o motor (novo canal, hardening, features) | muda a oferta, o público, a copy, a cadência de UMA campanha |
| Onde mora | `v2/` (arquitetura + manuais) + `v2/implementacoes/` (build) | `v2/campanhas/<nome>/` |

> **Por que separar:** a máquina começou a ser construída **por causa** da ação do Talent Pool e
> depois foi generalizada. Sem esta fronteira, quem lê a doc do motor tropeça em detalhes que só
> valem pra Talent (os 6 candidatos, `offer_status`, a cadência de 3 toques), e vice-versa.
>
> **Espelha o Trello:** card **"Luby multichannel machine"** (a Máquina) × card
> **"Outbound - Talent Pool v.2"** (a campanha).

---

## 🏭 A MÁQUINA (`ob_*` / `li_*`)

**Arquitetura & planos** (`v2/`):
| Doc | Cobre |
|---|---|
| `implementacoes/INDEX.md` | **Ponto de entrada do motor** — estado atual, migrations, edge functions, secrets, **como nasce uma campanha nova (caminho genérico CSV→`ob_leads`)** |
| **`../plugins/outbound-campaigns/`** 🆕 | **A ferramenta que o TIME usa para operar o motor** (plugin do Claude Code): criar campanha, adicionar leads, ver status. A skill-base `motor-outbound-base` guarda a **doc viva do motor** (contrato dos toques, receitas SQL, guia de copy/idioma, contrato de CSV). É Máquina (genérico), não campanha. |
| `implementacoes/luby-outbound-machine-v3.md` | Spec canônico da visão V3 (ADRs, schema, roadmap) |
| `implementacoes/PLANO-EXECUCAO.md` | Plano de execução / régua de ouro (preservar o nosso, subir ideias por cima) |
| `implementacoes/smoke-tests.md` | Roteiros de validação (sempre dry-run antes de mutar produção) |
| `implementacoes/README.md` | UI (Next.js) — **futuro**, não construída |
| `implementacoes/fase1/` · `fase2/` · `fase2d/` | Migrations `.sql` + edge functions + handoffs, por fase |
| `implementacoes/enriquecimento/` 🆕 | **`ob-enrich-leads`** — enriquecimento de audiência via Apollo (edge + as 2 RPCs). Decisão e armadilhas em `implementacoes/PLANO-ob-enrich-leads.md` |
| `ARQUITETURA-v2-unipile-canal-linkedin.md` | O motor **LinkedIn** (`li_*`, Unipile) — executor reusado pelo `ob_*` |
| `ARQUITETURA-v3-outbound-email.md` | O canal **e-mail** (`ob_*`, Resend + IMAP) |
| `PLANO-FASE2-merge-linkedin.md` | O merge do LinkedIn no `ob_*` (dual-tick, ponte, reconciliação) |
| `MANUAL-configurar-campanha.md` | Como criar campanha LinkedIn ⚠️ **(escrito no motor LEGADO `li_*` — ver banner no topo dele)** |
| `MANUAL-campanha-email.md` | Como criar campanha de e-mail no `ob_*` |
| `ARQUITETURA-v2-linkedhelper-canal-linkedin.md` | Arquitetura na era **LinkedHelper** — **histórico** (superado pelo Unipile) |

---

## 🎯 AS CAMPANHAS (`v2/campanhas/`) — **fora deste repositório**

> ⚠️ **`v2/campanhas/` NÃO é versionado aqui.** Este repositório é o da **Máquina**. As campanhas
> (config, copy, runbooks e qualquer dado de prospect) ficam só na máquina de quem opera — ver
> `.gitignore`. Os links abaixo descrevem o que existe localmente; não abra pelo GitHub.

### `campanhas/talent-pool/` — Talent Pool US (a 1ª, 🟢 AO VIVO) — *local*
| Doc | Cobre |
|---|---|
| **`RUNBOOK-talent-pool-live.md`** | 🟢 **OPERAÇÃO da campanha ao vivo (canônico).** Os 3 crons, o flag `offer_status='queued'`, senders/caps + as 3 armadilhas, o trigger do `cv_url`, de onde vêm as variáveis da copy (§2.1), gotchas, troubleshooting. **Leia antes de mexer na campanha.** |
| `_historico/` | Docs de **origem** (planning 26/jun, **antes da máquina existir** — só referência): `HANDOFF-outbound-personalizado-talent-specialists.md` (Cards 1&2) · `runbook-cards-1-2-execucao.md` · `Arquitetura Supabase — Campanha de Oferta (Talent Pool).md` (arch da oferta v1) |

---

## ➕ Regra going-forward (quando criar doc novo)

- **Mexeu no MOTOR** (novo canal, feature, hardening, migration que muda o `ob_tick`/senders/budget)
  → doc/migration nas pastas da **Máquina** (`v2/` ou `implementacoes/`).
- **Campanha NOVA** (e-mail, BR, outra oferta…) → **nova pasta `v2/campanhas/<nome>/`** com o seu
  próprio RUNBOOK. Não misturar config de campanha na doc do motor.
- **Regra prática:** se o texto cita "os 6 candidatos", `offer_status`, a cadência de 3 toques ou os
  senders da Talent → é **campanha**. Se vale pra QUALQUER campanha → é **Máquina**.

> **Fora do repo, a mesma fronteira:** Trello (2 cards) · memória (`v3-outbound-machine` = Máquina ·
> `ob-first-campaign-talent-pool` = a campanha) · Drive (RUNBOOK da Talent na pasta da campanha).

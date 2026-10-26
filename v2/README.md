# 🗺️ Mapa da documentação — Outbound

> **Leia isto primeiro.** Este repositório mistura DUAS coisas que nasceram juntas mas são
> distintas. Este mapa diz o que é o quê e onde cada doc mora.

## A distinção (a regra de ouro)

| | 🏭 **A MÁQUINA** | 🎯 **AS CAMPANHAS** |
|---|---|---|
| O que é | O **motor de outbound** (`ob_*` + `li_*`) — genérico, multicanal (e-mail + LinkedIn), reutilizável | Cada **campanha** específica que roda EM CIMA do motor |
| Exemplo | o `ob_tick`, os senders, o budget, os canais, a cadência modular | **Talent Pool US** (ofertar os 6 candidatos) — a 1ª campanha real |
| Muda quando | evolui o motor (novo canal, hardening, features) | muda a oferta, o público, a copy, a cadência de UMA campanha |
| Onde mora | **este repo** — `v2/` (arquitetura + manuais) + `v2/implementacoes/` (build) | **um repo por campanha** |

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
| **`../CREDENCIAIS.md`** 🆕 | **Todas as credenciais do motor** — nomes, onde moram (Vault × Edge Secret × coluna no banco), quem usa cada uma e as armadilhas de rotação. Nenhum valor. |
| `implementacoes/INDEX.md` | **Ponto de entrada do motor** — estado atual, migrations, edge functions, secrets, **como nasce uma campanha nova (caminho genérico CSV→`ob_leads`)** |
| **`../plugins/outbound-campaigns/`** 🆕 | **A ferramenta que o TIME usa para operar o motor** (plugin do Claude Code): criar campanha, adicionar leads, ver status. A skill-base `motor-outbound-base` guarda a **doc viva do motor** (contrato dos toques, receitas SQL, guia de copy/idioma, contrato de CSV). É Máquina (genérico), não campanha. |
| `implementacoes/luby-outbound-machine-v3.md` | Spec canônico da visão V3 (ADRs, schema, roadmap) |
| `implementacoes/PLANO-EXECUCAO.md` | Plano de execução / régua de ouro (preservar o nosso, subir ideias por cima) |
| `implementacoes/smoke-tests.md` | Roteiros de validação (sempre dry-run antes de mutar produção) |
| `implementacoes/README.md` | UI (Next.js) — **futuro**, não construída |
| `implementacoes/fase1/` · `fase2/` · `fase2d/` | Migrations `.sql` + edge functions + handoffs, por fase |
| `implementacoes/enriquecimento/` 🆕 | **`ob-enrich-leads`** — enriquecimento de audiência via Apollo (edge + as 2 RPCs). Decisão e armadilhas em `implementacoes/PLANO-ob-enrich-leads.md` |
| **`implementacoes/engajamento/`** 🆕 | **Rotina de Engajamento no LinkedIn** (`ob_eng_*`, curtir/reagir) — **a feature inteira numa pasta**: `tasks/prd-engajamento-linkedin/` (PRD, techspec, as 10 tarefas, reviews, QA, bugs), `tasks/prd-comentarios-linkedin/` (o PRD da **v2**, não construída), os `create_*`/`execute_*` que produzem uma feature, as migrations, as edges, as suítes 001–016, o `GO-LIVE.md`, o `CLAUDE.md` e o `README.md` com o registro vivo dos contratos. |
| **`implementacoes/conexoes/`** 🆕 | **Campanha a partir das conexões de 1º grau** (`/gerar-campanha-conexoes`) — ler a rede de 1º grau de uma conta conectada, enriquecer pessoa e empresa **sem a sessão de ninguém**, pontuar contra **uma oferta** do catálogo, revisar em planilha, escrever o copy na voz do dono e disparar pelo motor. Plano fechado (PRD RF-01…RF-34, techspec, 9 tarefas) e **em construção**: 1.0 a 7.0 entregues (14–15/10: esquema e catálogo, a rede, a leitura dos perfis sem sessão, a triagem, a nota e a revisão 1, a voz e a revisão 2, a campanha pausada) e a **8.0 (16/10)**, a skill `campanha-conexoes` + o comando no plugin **0.7.0** (sem merge — publicar é a 9.0, junto do piloto). Feature seguinte, na mesma pasta: `prd-site-empresa-e-ofertas` — o **catálogo de ofertas estruturado** e a **leitura do site da empresa** de cada conexão (decisão da página inicial, aprofundamento dos bons alvos, o concorrente como corte, seis colunas na planilha, os trechos do site ao lado da mensagem); 1.0–7.0 entregues em 20–22/10 e a **8.0 (26/10)**, a skill no plugin **0.7.1** (sem merge — até ele chegar ao time, ninguém roda `/gerar-campanha-conexoes` em rede real). A premissa do RF-33 foi **provada inteira** em 13/10 — os números, as armadilhas e o estado estão no `CLAUDE.md` da pasta; contratos `CX-NN` no `README.md`. É Máquina (serve qualquer oferta), não campanha. |
| **`implementacoes/cold-call/`** 🆕 | **Lista de ligação por engajamento** (`ob_cold_call_*`, `/cold-call`) — entrega ao comercial quem ligar, por sinal real de interesse nos últimos 30 dias, do mais quente ao mais frio, em planilha ou painel. No banco desde 13/10 (uma view, duas tabelas, uma função, uma RPC); desde 14/10, a **busca de telefone** no Apollo: duas edges e o cron `ob_cold_call_enrich_daily`, que **gasta crédito sozinho** em dias úteis. A skill e o comando estão no plugin **0.6.0**. `README.md` é o **registro vivo**; `CLAUDE.md` tem as travas. O plano e a régua de pontuação moram na pasta (`tasks/prd-cold-call/`, desde 14/10), como pede a regra going-forward abaixo. |
| `ARQUITETURA-v2-unipile-canal-linkedin.md` | O motor **LinkedIn** (`li_*`, Unipile) — executor reusado pelo `ob_*` |
| `ARQUITETURA-v3-outbound-email.md` | O canal **e-mail** (`ob_*`, Resend + IMAP) |
| `PLANO-FASE2-merge-linkedin.md` | O merge do LinkedIn no `ob_*` (dual-tick, ponte, reconciliação) |
| `MANUAL-configurar-campanha.md` | Como criar campanha LinkedIn ⚠️ **(escrito no motor LEGADO `li_*` — ver banner no topo dele)** |
| `MANUAL-campanha-email.md` | Como criar campanha de e-mail no `ob_*` |
| `ARQUITETURA-v2-linkedhelper-canal-linkedin.md` | Arquitetura na era **LinkedHelper** — **histórico** (superado pelo Unipile) |

---

## 🎯 AS CAMPANHAS — **cada uma no seu repositório**

> ⚠️ **Campanha não mora aqui.** Este repositório é o da **Máquina**. Cada campanha — config, copy,
> runbook, migrations próprias e qualquer dado de prospect — tem o **seu próprio repositório**.

| Campanha | Repositório | Estado |
|---|---|---|
| **Talent Pool US (offer)** — a 1ª | [`Luby-Marketing/talent-pool`](https://github.com/Luby-Marketing/talent-pool) · local: `C:/dev/Tasks/talent_pool` | 🟢 **AO VIVO** |

O que tem lá: `RUNBOOK-talent-pool-live.md` (operação canônica — os 3 crons, o flag
`offer_status='queued'`, senders/caps, gotchas, troubleshooting) · `migrations/` (o trigger do
`cv_url`) · `_historico/` (planning de 26/jun, antes da máquina existir) · `CREDENCIAIS.md`.

---

## ➕ Regra going-forward (quando criar doc novo)

- **Feature NOVA do motor** (um subsistema com PRD próprio, como o engajamento) → **uma pasta por feature**
  em `implementacoes/<feature>/`, com o plano em `tasks/prd-<feature>/` **ao lado** das migrations, edges e
  suítes. Use `implementacoes/engajamento/` como modelo — inclusive os `create_*.md` / `execute_*.md`, que
  são genéricos. **O plano não mora em repositório separado** — foi assim até 2026-09-11 (o
  `profile_engagement`, sem git) e custou meses de spec sem versão nem backup.
  > As pastas `fase1/ fase2/ fase2d/` são **cronológicas**, de antes desta regra. Ficam como estão — são
  > arquivo histórico, e há ~69 links apontando para elas. O mapa feature → arquivos está no
  > `implementacoes/INDEX.md`.
- **Mexeu no MOTOR** (novo canal, hardening, migration que muda o `ob_tick`/senders/budget)
  → doc/migration nas pastas da **Máquina** (`v2/` ou `implementacoes/`).
- **Campanha NOVA** (e-mail, BR, outra oferta…) → **repositório novo**, com o seu próprio RUNBOOK
  e `CREDENCIAIS.md`. Não misturar config de campanha na doc do motor.
- **Regra prática:** se o texto cita "os 6 candidatos", `offer_status`, a cadência de 3 toques ou os
  senders da Talent → é **campanha**. Se vale pra QUALQUER campanha → é **Máquina**.

> **Fora do repo, a mesma fronteira:** Trello (2 cards) · memória (`v3-outbound-machine` = Máquina ·
> `ob-first-campaign-talent-pool` = a campanha) · Drive (RUNBOOK da Talent na pasta da campanha).

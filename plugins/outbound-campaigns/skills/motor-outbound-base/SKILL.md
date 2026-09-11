---
name: motor-outbound-base
description: >-
  Base do motor de outbound da Luby (ob_*, Supabase nearsmart pbvjsixlqnuzcnqahbxu): contrato das tabelas e dos
  tipos de toque, receitas SQL, guia de copy/idioma, contrato de CSV, enriquecimento, e a REGRA DE LINGUAGEM com
  o usuário. Esta é a skill-base — as skills criar-campanha-outbound, adicionar-leads-campanha,
  status-campanha-outbound e engajamento carregam ELA PRIMEIRO. Triggers: contrato do motor ob_*, como funciona a outbound
  machine, receitas de campanha, referência do motor de campanhas.
---

# Base do motor de outbound (`ob_*`)

Skill-base do plugin `outbound-campaigns`. As skills de tarefa (criar / adicionar leads / status /
engajamento) **carregam esta skill primeiro** para ter o contrato do motor e a forma certa de falar com o usuário.

**Projeto-alvo:** Supabase `pbvjsixlqnuzcnqahbxu` (nearsmart), sempre via `execute_sql`. Nunca outro projeto.

## 🥇 Regra nº 1: o usuário é NÃO-técnico
Antes de qualquer coisa, **leia `references/como-falar-com-usuario.md`** e siga à risca: fale a língua do
marketing e **esconda a MÁQUINA** (SQL, tabelas, "dry-run", "enrollment"). Mas **NÃO esconda as DECISÕES de
negócio** — o usuário entende de campanha (só não de SQL), então **mostre o valor concreto de cada detalhe**
(idioma, janela com dias/horas/fuso, parar-ao-responder, remetentes+limites, cadência+tempos) e **pergunte**,
com um default como ponto de partida. Vale para TODAS as skills do plugin.

## Referências desta base (leia `references/<arquivo>` conforme a necessidade)
- **`como-falar-com-usuario.md`** — a camada de UX (linguagem, defaults, presets de cadência, copy por prévia,
  report em português). **Leia sempre.**
- `contrato-motor.md` — grafo de objetos, schema das tabelas, **contrato dos tipos de toque**, gotchas do motor.
- `sql-receitas.md` — o SQL exato de cada fase (0 a 8). Sua fonte de comandos (bastidor).
- `copy-guia.md` — sintaxe de variável por canal/modo, exemplos prontos, checklist DSPy/GEPA, o **idioma**, e
  **anexar landing page ao e-mail** (§5 — sugerir uma LP pela oferta ou listar todas do mercado).
- `csv-leads.md` — contrato do CSV + validação.
- `enriquecimento-people.md` — enriquecimento OPCIONAL em `people`/`targets` via Apollo. **Automatizado**
  (edge `ob-enrich-leads`): simular → mostrar o custo em créditos → confirmar → rodar. **Gasta dinheiro:
  nunca rode o real sem o "sim" do usuário.**
- **`bloqueio-empresas.md`** — a lista de empresas que não devem ser prospectadas (`block_company`): os 6
  motivos, os dois níveis de casamento, e as receitas das RPCs de bloqueio. **Leia sempre que entrar lead**
  (criar campanha / adicionar leads) e na skill `/bloqueio`.

## Gotchas do motor que TODA skill precisa respeitar (o "porquê" dos guardrails)
1. **`paused` é a trava.** O motor (tick global) só NÃO envia se a campanha estiver `paused/archived/completed`.
   `draft` NÃO trava. Carregar leads cria envios `active` que disparam no próximo tick. ⇒ ao criar, monte tudo
   `paused` e ative só no fim; ao adicionar leads numa campanha `active`, avise que vai enviar já.
2. **Convite de LinkedIn com nota personalizada NÃO existe** no `ob_*` (só convite seco). Não prometa nota.
3. **Cobertura exige o dado:** toque de e-mail só roda com `email`; de LinkedIn só com `linkedin_url`.
   Multicanal exige os dois no lead.
4. **Idioma da copy** (defina SEMPRE explícito por mercado — não confie no default):
   - LinkedIn: usa `content.language` do toque; sem isso, vem do mercado do sender (as 6 contas são `us` → cai
     em **inglês**).
   - E-mail: usa `content.language`; sem isso, **cai em inglês fixo** (não deriva de mercado). ⇒ e-mail em PT-BR
     **só sai se você setar `content.language='pt-BR'`**.
   Regra: em campanha US → `language:'en-US'`; BR → `language:'pt-BR'`, em TODO toque de mensagem.
5. **No report, a verdade de envio do LinkedIn é `connection_sent_at`**, não o contador `dispatched` (que conta
   lookup, não envio).
6. **A lista de bloqueio não é aplicada pelo motor no envio.** Ela é conferida em **dois momentos**: na
   **entrada de leads** (criar campanha / adicionar leads) e ao **bloquear uma empresa** (varredura de quem já
   está matriculado). Quem já estava dentro antes de a empresa ser bloqueada **continua recebendo** até alguém
   rodar a varredura. O gerador offline `scripts/csv_to_ob_leads.py` **não confere nada disso**.

## O que este plugin NÃO faz
Não mexe na campanha **Talent Pool** ao vivo (tem RUNBOOK próprio). Não faz e-mail marketing em massa
(lemlist / Resend broadcast). Só o motor `ob_*` do nearsmart.

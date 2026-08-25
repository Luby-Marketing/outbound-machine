# PLANO — `ob-enrich-leads` (enriquecimento de leads via Apollo)

> **Status:** ✅ **CONSTRUÍDO E VALIDADO em 23/07/2026.** Este doc deixou de ser plano e virou o **registro
> da decisão**. O que está no ar: edge **`ob-enrich-leads` v1** + 4 migrations (helpers, `ob_enrich_candidates`,
> `ob_enrich_apply`). Fonte no repo: `enriquecimento/edge-functions/ob-enrich-leads/index.ts` e
> `enriquecimento/migrations.sql`. O plugin já usa a função (caminho MCP aposentado).
> **Projeto:** nearsmart `pbvjsixlqnuzcnqahbxu`. **Camada:** Máquina (genérico, serve qualquer campanha).
>
> **⚠️ Leia o §11 no fim:** o schema real divergiu da §7 em pontos que quebrariam a gravação, e as decisões
> em aberto da §10 foram todas fechadas.

## 1. O problema
A skill `criar-campanha-outbound` pergunta, na **Fase 5b**, se o usuário quer enriquecer os leads do CSV
(`people`/`targets`) para a copy ficar mais rica. Hoje esse passo é feito **pelo MCP do Apollo, lead a lead,
pelo modelo** — o que só funciona com uma sessão humana aberta, é lento em volume e grava dados de forma
não-determinística em tabelas **compartilhadas com todo o outbound**.

## 2. Decisão de arquitetura: **API (edge function)**, não MCP
| | MCP | **API (edge function)** ✅ |
|---|---|---|
| Roda sem humano (cron/lote) | ❌ | ✅ |
| Volume (centenas de leads) | ❌ chamadas mediadas pelo modelo | ✅ bulk 10/chamada |
| Consistência da gravação | ⚠️ o modelo decide o mapeamento | ✅ um caminho de código |
| Reuso do que já existe | — | ✅ `APOLLO_API_KEY` já é Edge secret (usada pela `cto-apollo-pull`) |

**MCP continua útil** para conferir 1 lead, explorar payload e validar mapeamento — uso interativo, não produção.

> ⚠️ **Não confundir com a `cto-apollo-pull`**: aquela faz **ingestão de LISTA** (`contacts/search` /
> `accounts/search` por `label_ids`). Aqui é **enriquecimento POR LEAD** (`people/bulk_match` /
> `organizations/bulk_enrich`) — endpoints e propósito diferentes. Reusar só o padrão e a chave.

## 3. Os DOIS enriquecimentos (people é o principal)
| Enrich | Endpoint | Traz | Serve para |
|---|---|---|---|
| **People** ⭐ | `POST /api/v1/people/bulk_match` (≤10) | cargo, senioridade, localidade, LinkedIn, e-mail de trabalho, `organization` embutida | é o que personaliza a MENSAGEM (`{title}`, senioridade) |
| **Organizations** | `POST /api/v1/organizations/bulk_enrich` (≤10 `domains[]`) | indústria, descrição, headcount, receita, site | contexto de empresa p/ `{company}` na copy IA |

O people match **já devolve a `organization`** embutida ⇒ rodar people **primeiro** e só chamar o org enrich
para os domínios que ficarem pobres/sem match. Economiza crédito.

## 4. Custos e o que NÃO usar
- `organizations/bulk_enrich`: **1 crédito por empresa CASADA**, 0 se não achar.
- `people/bulk_match` padrão: já devolve **e-mail de trabalho**. 
- 🚫 **NÃO** usar `reveal_personal_emails`, `reveal_phone_number`, `run_waterfall_email/phone`: custam a mais,
  têm **custo variável por plano** e são **ASSÍNCRONOS** (devolvem `request_id` e exigem polling) — complexidade
  e gasto que este caso de uso não precisa. Manter tudo no caminho **síncrono e barato**.
- A função deve ter **guarda de orçamento** (`max_credits`) e **`dry_run`** que só projeta.

## 5. Contrato da função
**Nome:** `ob-enrich-leads` · **Auth:** header `x-ob-secret` (mesmo padrão de `email-push`/`gen-email-copy`) ·
`verify_jwt=false` · fail-closed.

**Input**
```jsonc
{
  "batch_label": "acme-2026-07",   // OU "lead_ids": ["uuid", ...]
  "dry_run": true,                  // default true
  "max_credits": 200,               // teto de segurança
  "only_missing": true              // pula quem já tem people_id/apollo_enriched
}
```
**Output — como ficou de verdade** (o rascunho desta seção previa outros nomes):
```jsonc
// dry_run: true  — projeção, NÃO chama o Apollo
{ "dry_run": true, "total": 120, "reusados_sem_custo": 45, "a_enriquecer": 60,
  "ignorados": 15, "motivos_ignorados": { "sem_identificador": 12, "sem_match_anterior": 3 },
  "creditos": { "teto": 200, "estimativa_maxima": 60, "nota": "…pior caso…" },
  "amostra": [ /* 3 primeiros details */ ] }

// dry_run: false — execução
{ "dry_run": false, "total": 120, "ignorados": 15,
  "targets_criados": 12, "targets_atualizados": 8, "people_criados": 60, "people_atualizados": 3,
  "leads_ligados": 105, "reusados": 45, "sem_match": 15, "dnc_propagados": 1,
  "creditos": { "pessoas": 60, "empresas": 12, "total": 72, "teto": 200 },
  "restantes": 0, "parou_por": null, "reinvocar": false, "elapsed_ms": 41230, "erros": [] }
```
> **`parou_por`** = `"tempo"` | `"teto_de_creditos"` | `null` (terminou). Se `reinvocar: true`, chamar de novo
> com o **mesmo corpo** — o que já foi feito não repete nem re-gasta.

## 6. Fluxo interno
1. **Selecionar** os `ob_leads` do lote (`variables->>'_src' = batch_label`) — ou os `lead_ids` dados.
2. **Reusar antes de gastar:** para cada lead, procurar `people` existente por `email` (case-insensitive) ou
   `linkedin_page` (normalizada). Se achar **e `apollo_enriched`** ⇒ só ligar `ob_leads.people_id` e seguir
   (**0 crédito**). Idem `targets` por `name`/`linkedin_page`/domínio.
3. **People em blocos de 10** → `people/bulk_match` com `details[]` montado do lead:
   `email`, `first_name`, `last_name`, `linkedin_url`, `organization_name` (= `ob_leads.company`),
   `domain` (= `variables->>'domain'`). Quanto mais campos, melhor o match.
4. **Empresa primeiro (FK!):** `people.company_id` é **NOT NULL** ⇒ criar/achar o `targets` ANTES do `people`.
   Usar a `organization` que veio no people match; se faltar indústria/descrição, juntar os domínios pobres e
   chamar `organizations/bulk_enrich` (≤10).
5. **Upsert `targets`** e **upsert `people`** preenchendo **TUDO** (ver §7) + `apollo_raw` (payload inteiro) +
   `apollo_enriched=true`.
6. **Ligar**: `UPDATE ob_leads SET people_id=<people.id> WHERE id=<lead.id>`.
7. Devolver o resumo. Sem match ⇒ lead segue sem `people_id` (a campanha roda igual, com o CSV).

## 7. Mapeamento — ⚠️ **ESTA SEÇÃO ESTÁ ERRADA; ficou como registro. O correto está no §11.**
> Conferindo o schema coluna a coluna antes de codar, dois pontos aqui se mostraram falsos e teriam quebrado
> a entrega (o cargo NÃO é `title`, é **`people.role`**; e faltava `targets.domain`). Mantida abaixo só para
> mostrar de onde partimos.
**`targets`** — obrigatório `name`. Preencher: `industry`, `description`, `country`, `city`, `linkedin_page`,
`apollo_raw`, `apollo_people_count`.
**`people`** — obrigatórios `name` **e** `company_id` (FK→`targets`). Preencher: `first_name`, `last_name`,
`email`, `linkedin_page`, `country`, `city`, `is_decision_maker`, `is_influencer`, `apollo_raw`,
`apollo_enriched=true`.
> ⚠️ **NÃO** setar `offer_status` nem nada do pipeline da Talent Pool. Aqui é só contexto de copy.

## 8. Limites de execução (lição desta casa, não repetir o erro)
- **A plataforma mata a Edge Function em ~150s** (`504 IDLE_TIMEOUT`) — foi exatamente o que derrubou o
  `email-reply-check` (ver INDEX). ⇒ a função **precisa de `RUN_BUDGET_MS` (~115s)**: ao estourar, devolve
  `restantes: N` e para, para ser reinvocada. **Nunca** assumir que um lote grande cabe num run.
- Apollo: **10 por chamada** (people e orgs). Paralelizar em blocos pequenos com timeout por chamada.
- Idempotência: rodar 2× não pode duplicar `people`/`targets` nem re-gastar crédito (o passo 2 garante).

## 9. O que muda na skill/plugin depois de pronto
- `plugins/outbound-campaigns/skills/motor-outbound-base/references/enriquecimento-people.md`: trocar o fluxo
  MCP por "chamar `ob-enrich-leads` (dry-run → confirmar créditos → real) e relatar o resumo".
- A **Fase 5b** da skill de criar **não muda** (a pergunta ao usuário continua igual) — muda só como executa.
- Acrescentar na skill: **mostrar o custo estimado em créditos e pedir confirmação** antes do run real.

## 10. Decisões — TODAS FECHADAS (Karime, 23/07)
1. **Teto de crédito**: default **`max_credits: 200`**, sempre com dry-run mostrando o custo antes. ✅
2. **Quem dispara**: **só a skill, sob demanda.** Sem cron — cron gastaria crédito sem ninguém pedir. ✅
3. **Leads sem match**: marcar **`variables.enrich_status='no_match'`** e **não re-tentar**. ✅
4. **`people` compartilhado**: **só preencher campo vazio** (COALESCE), nunca sobrescrever — exceto
   `apollo_raw`/`apollo_enriched`. ✅ (+ `company_id` nunca muda: não movemos alguém de empresa.)

---

## 11. O QUE MUDOU NA CONSTRUÇÃO (o schema real desmentiu a §7)

A §7 foi escrita a partir de uma leitura parcial do schema. Conferindo coluna a coluna no banco antes de codar,
**dois pontos quebrariam a gravação ou entregariam copy pobre**:

| Ponto | A spec dizia | O schema real | Consequência se seguisse a spec |
|---|---|---|---|
| **Cargo** | mapear "title" | **`people` NÃO tem `title` — o cargo é `people.role`** | o campo que a copy MAIS usa não seria gravado |
| **Domínio da empresa** | §7 não cita | **`targets.domain` existe** | sem ele não há find-or-create confiável nem insumo p/ o org enrich |

Outros ajustes feitos com o schema à mão:
- **`people.name` / `targets.name` são NOT NULL sem default** ⇒ o nome é montado por cascata
  (`person.name` → `first+last` do Apollo → `first+last` do CSV → e-mail).
- **`people.do_not_contact` existe** ⇒ ao ligar um lead a alguém em DNC, **o lead herda o DNC**. Sem isso,
  o enriquecimento poderia "reconectar" a campanha a quem pediu para não ser contatado. *(Não estava na spec.)*
- `targets` tem mais campos aproveitáveis do que a §7 listava (`headcount`, `state`, `url`, `apollo_keywords`,
  `apollo_technology_names`, `apollo_founded_year`, `apollo_short_description`) — todos preenchidos.

### Arquitetura final (uma mudança relevante vs a §6)
A §6 descrevia o fluxo como se a edge fizesse tudo. Ele foi **partido em três**, seguindo o padrão do
`cto-apollo-pull` (edge coleta, RPC grava):

```
ob_enrich_candidates (RPC, PURA)  →  Apollo (edge, gasta crédito)  →  ob_enrich_apply (RPC, ÚNICA escritora)
```

Motivo: **atomicidade e determinismo.** Cada lead é uma chamada = uma transação ⇒ se a edge morrer no meio,
não sobra `targets` órfão. E o mapeamento fica testável por SQL, sem gastar crédito — foi assim que as
regras de COALESCE e de dedup foram validadas antes de qualquer chamada paga.

Detalhe de custo: os blocos rodam **em série**, não em paralelo. Em paralelo o contador de crédito viraria
uma corrida e poderia estourar o teto que o usuário aprovou. Paralelizar seria mais rápido e menos correto.

### Validação executada
- Equivalência dos normalizadores com a regex que já existia no `ob_load_campaign`: **0 divergências**.
- Classificação com 5 leads sintéticos: reuso por e-mail com caixa diferente ✓ · domínio normalizado ✓ ·
  **e-mail de provedor gratuito não vira domínio de empresa** ✓ · os 2 tipos de skip ✓.
- Mapeamento com payload sintético: cargo→`role` ✓ · `departments[]` achatado ✓ · empresa completa ✓.
- **Não-sobrescrita:** 2ª rodada com valores diferentes — nada de bom foi destruído, 0 duplicatas ✓.
- **E2E com a API real:** 401 sem header ✓ · dry-run sem tocar no Apollo ✓ · run real **2 créditos
  (1 pessoa + 1 empresa), 1,18s, 0 erros** ✓. Base devolvida ao baseline exato.

### Fica em aberto (consciente)
- **Custo de crédito por PESSOA não é documentado pelo Apollo** como o de empresa (que é 1 por match
  confirmado). A função conta 1 por pessoa casada e **rotula a estimativa como "pior caso"** em vez de
  afirmar um número que não dá para garantir. Confirmar no painel de billing depois do 1º lote grande.
- `ob_load_campaign` ainda tem a normalização de LinkedIn **inline** em vez de chamar `ob_norm_linkedin`.
  São equivalentes (verificado), mas é duplicação — trocar numa próxima janela, com o cuidado de não
  re-tocar num caminho recém-validado.

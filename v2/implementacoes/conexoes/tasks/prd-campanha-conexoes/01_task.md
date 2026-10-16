# Tarefa 1.0: Esquema `ob_cx_*`, catálogo de ofertas e rodada (inerte)

**Status:** ✅ entregue em 2026-10-14, com review ([`01_task_review.md`](01_task_review.md)) tratado na mesma data.
⏳ **Um gesto pendente da dona:** rodar `004_ob_cx_schema.apagamento.test.sql` pelo SQL Editor do painel (o MCP recusa
`DELETE`) e conferir `PLACAR 004a … 2/2`. Até lá, o critério de apagamento está provado **pelo catálogo**, não pelo
comportamento. Migrations: `ob_cx_schema_v1`, `ob_offers_luby_rounds_v1`, `ob_cx_schema_v1_revoke_maintain`,
`ob_offers_luby_rounds_v1_array_append`, `ob_cx_review_1_0`. Contratos `CX-17`–`CX-28` em [`../../README.md`](../../README.md).

## Visão geral

Criar o armazenamento da feature inteira e as três RPCs por onde a rodada nasce:

- o catálogo `ob_offers_luby` e as RPCs de manutenção por conversa (RF-13/14);
- a rodada `ob_cx_rounds`, com `offer_snapshot`, `voice_snapshot`, idioma, `phase` e teto de gasto;
- a rede listada (`ob_cx_network`), os caches de enriquecimento (`ob_cx_profiles`, `ob_cx_companies`), a rodada ×
  pessoa (`ob_cx_round_items`), os runs pagos (`ob_cx_enrich_runs`), a trilha (`ob_cx_events`) e o cartão de voz
  (`ob_cx_voices`, decisão 9);
- a view `ob_cx_round_status`, que é o que torna a rodada retomável aos olhos de quem opera (RF-03).

**Nada chama essas peças ao fim da tarefa.** Nenhuma tabela ou função viva do motor é alterada: a entrega é um
conjunto novo de objetos, inerte, e nenhuma campanha muda de comportamento.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório; as skills moram em `plugins/outbound-campaigns/skills/`. Aplicáveis:

- **`supabase-postgres-best-practices`** — tipos de coluna, CHECKs, índices únicos parciais, RLS, funções
  `security definer` com `search_path` fixo.
- **`supabase`** — `apply_migration`, `execute_sql`, Security Advisor.
- **`outbound-campaigns:motor-outbound-base`** — `contrato-motor.md`, para as tabelas do motor que a rodada referencia
  (`li_senders`, `ob_campaigns`, `ob_leads`).
</skills>

<requirements>
- **Modelo de dados** conforme `techspec.md` § "Modelos de dados", com as decisões 9, 12 e 13 de
  [`tasks.md`](./tasks.md) incorporadas:
  - `phase` passa a ser `criada → listada → enriquecendo → triada → pontuada → revisao1 → voz → copy → revisao2 →
    campanha_pausada → ativada`, mais `abortada` (decisão 12);
  - a unique de `ob_cx_round_items` é o **par** `(round_id, public_identifier)` (decisão 13);
  - `ob_cx_voices` nasce aqui, por `unipile_account_id`, com **no máximo um cartão aprovado por conta** (índice único
    parcial), e `ob_cx_rounds.voice_snapshot` congela o cartão usado na rodada (decisão 9).
- **`language` é `NOT NULL` com CHECK `IN ('pt-BR','en-US')`** — o RF-26 proíbe idioma implícito, e o default do motor
  é inglês fixo. Rodada sem idioma **não nasce**.
- **`offer_snapshot jsonb NOT NULL`** em `ob_cx_rounds`: é o que cumpre o RF-14 ("editar oferta não altera rodada
  aprovada nem campanha no ar"). A RPC de criação copia o catálogo para dentro da rodada; nada depois lê o catálogo
  para decidir.
- **`batch_label` UNIQUE** e `copy_slug_prefix = 'cx' || left(round_id::text, 8)` — **sem hífen**, com
  `CHECK (copy_slug_prefix ~ '^cx[0-9a-f]{8}$')`. ⚠️ O techspec dizia `'cx-' || …`, e isso **quebraria a feature
  inteira em silêncio**: o `gen-li-copy` substitui com `/\{(\w+)\}/g`, `-` não é `\w`, o token sairia **literal para o
  prospect**, e `ob_copy_fixa_status` — que espelha o mesmo regex — devolveria `bloqueia = 0`. A chave é **namespaced
  por rodada** porque `ob_leads` é pool compartilhado (risco medido na campanha do Alon: 284 leads de 5 lotes, chave
  genérica `gancho`).
- **LGPD por construção:** `ob_cx_profiles`/`ob_cx_companies` guardam **só o que decide** (cargo, empresa, indústria,
  porte, sede, experiência/formação/competências destiladas). O payload cru do ator **não é persistido** — a rede
  inteira é enriquecida, inclusive quem nunca será contatado.
- **FKs e apagamento:** `round_id` com `ON DELETE CASCADE` nos filhos da rodada; `unipile_account_id` com FK para
  `li_senders`; `campaign_id` com `NO ACTION`. **Decidir e registrar como contrato:** `ob_cx_round_items.lead_id`
  referenciando `ob_leads` — sugestão `ON DELETE SET NULL`, para que apagar um lead por pedido de LGPD não apague a
  contagem histórica da rodada (`ob_leads` não tem `campaign_id`; a linha da rodada é o registro de decisão).
- **Blindagem:** RLS ligada nas tabelas novas no padrão do motor, `revoke` de `anon`, `EXECUTE` só para
  `service_role`, funções com `search_path` fixo.
- **Prefixo obrigatório `ob_cx_`** (decisão 14): existem no banco nove tabelas `offer_*`/`ob_offer_*` da Talent Pool,
  com outro significado de "oferta". Nada ali é reusado.
- **Oferta sem campos obrigatórios não entra** (RF-14): `resolve`, `para_quem`, `sinais[]` e `contraindicacoes[]`
  conferidos na RPC, não só no CHECK.
- **Ao fim da tarefa, zero rodada existe** e nenhum objeto vivo foi alterado.
</requirements>

## Subtarefas

- [x] 1.1 Reler no banco o que a rodada referencia (`li_senders`, `ob_campaigns`, `ob_leads`, `prompt_configs`) e
  registrar as colunas e tipos reais — o `contrato-motor.md` já tem uma afirmação desatualizada (contas só `us`).
- [x] 1.2 Fixar com Karime Kumagai: as **contraindicações** da primeira oferta (o resto já está rascunhado abaixo),
  `cut_score` default, `budget_usd` default e a regra de apagamento de `lead_id`. Registrar como contrato.
- [x] 1.3 Migration das oito tabelas + `ob_cx_voices`, com CHECKs, índices, FKs, RLS e grants.
- [x] 1.4 `ob_offers_luby_upsert` e `ob_offers_luby_disable` (RF-13/14), com validação dos campos obrigatórios.
- [x] 1.5 `ob_cx_round_create` (conta ativa em `li_senders`, oferta ativa, idioma explícito, `offer_snapshot`,
  `batch_label`, `copy_slug_prefix`, fase `criada` e evento em `ob_cx_events`).
- [x] 1.6 View `ob_cx_round_status` (fase, idade da fase, contadores por `status`, gasto × teto).
- [x] 1.7 Suíte de banco da tarefa + suíte de blindagem de catálogo das funções novas.
- [x] 1.8 Snapshots em `v2/implementacoes/conexoes/`, `INDEX.md` e os contratos no registro da feature.

## Detalhes de implementação

Ver `techspec.md` § "Modelos de dados" (colunas, estados e a chave-copy), § "Principais interfaces" (assinaturas) e
§ "Abordagem de testes → Testes unitários". Padrões a espelhar, sem copiar: `../../../engajamento/`-style
`001_ob_eng_schema.sql` (tabelas, RLS, CHECK), `../../cold-call/006_ob_cold_call_review_ajustes.sql` (view + RPC com
`dry_run` default `true`) e `../../016_ob_eng_funcoes_blindagem.test.sql` (guarda de catálogo).

## Conteúdo da primeira oferta

Rascunho extraído de **`https://luby.com.br/legacy-modernization/`** em 2026-10-14 (decisão 15). É o que a 1.2
confirma e a 1.4 grava pela RPC — **não** um texto a ser escrito pelo modelo depois.

| Campo | Conteúdo |
|---|---|
| `id` | `modernizacao-de-legado` |
| `name` | Modernização de legado |
| `resolve` | Sistema antigo que trava a operação: a regra de negócio está no código e quem a escreveu já saiu, cada mudança nova fica mais cara e mais arriscada, e o custo sobe com licença velha, datacenter próprio e dependência de poucas pessoas. A modernização acontece **com o sistema no ar** — descoberta de até 8 semanas com as regras recuperadas em especificação, migração incremental, e o legado só desligado depois de cada função validada em produção, com plano de volta em cada etapa. |
| `para_quem` | Empresa com sistema crítico em produção que **não tem janela para desligar**, nos setores que a própria oferta destaca: serviços financeiros, saúde, seguros, automotivo, agronegócio, energia e governo. A página **não** fixa porte nem cargo — a sugestão para a rodada é decisor de tecnologia (CTO, head de engenharia, diretor de TI), a confirmar na 1.2. |
| `sinais[]` | COBOL, Visual Basic ou Delphi em produção · framework descontinuado · monolito · datacenter próprio · regra de negócio em *procedure*/*trigger* · saída de quem mantinha o sistema · licença legada cara · entrega lenta e mudança arriscada · custo de manutenção subindo ano a ano · "ninguém entende o sistema" |
| `contraindicacoes[]` | ⚠️ **Não estão na página** — rascunho meu, a confirmar: produto novo sem legado · quem quer só sustentação, sem modernizar · stack já moderna e na nuvem · empresa sem sistema crítico próprio |

Material de prova disponível para o copy da 6.0, também da página: descoberta de até 8 semanas; especificações
recuperadas das regras; migração incremental com convivência; parceria AWS e Google Cloud; Claude Partner Network;
ISO/IEC 27001 e 27701; 37 avaliações no Clutch com nota 4,8; leitura inicial em até 48 horas. **Nada além disso** —
a página não traz case nem número de cliente, e o RF-25 proíbe afirmar o que não se tem.

## Critérios de sucesso

- [x] Rodada **não nasce** sem idioma, sem conta ativa, sem oferta ativa nem com `batch_label` repetido. — `005` (07–10),
  `004` (01, 02, 12, 16).
- [x] Editar a oferta depois **não muda** nenhuma rodada já criada (prova pelo `offer_snapshot`), e o mesmo vale para o
  cartão de voz. — `004` (17, 19, 35) pelo gatilho; `005` (15, 16, 18).
- [x] A mesma pessoa entra em **duas rodadas diferentes** sem violar unique, e **não entra duas vezes na mesma rodada**.
  — `004` (21).
- [~] Apagar a rodada apaga seus filhos sem `23503`; apagar um lead não derruba a linha histórica da rodada. — provado
  **pelo catálogo** (`004`, 27–29); a prova por comportamento (`004…apagamento`) **espera o SQL Editor**.
- [x] `ob_cx_round_status` devolve fase, contadores e gasto × teto para uma rodada recém-criada (sem item nenhum) sem
  erro e sem linha fantasma. — `004` (32, 33), `005` (20).
- [x] **Produção inalterada:** `ob_tick(true, 50, false)` com e sem os objetos novos, **na mesma transação**, deu
  contadores idênticos (a leitura "antes × depois" em momentos diferentes não serve dentro da janela — CX-25); o
  Security Advisor tem os mesmos 281 achados antes e depois, nenhum novo.

## Testes da tarefa

- [x] **Testes unitários** (banco, arquivo `.test.sql`) — cada CHECK conferido **pelo nome da constraint**; a unique do
  par; o índice único parcial de cartão aprovado; `language` nulo e fora do CHECK; `phase` fora da lista; oferta sem
  campo obrigatório; `offer_snapshot` congelado contra edição posterior; `batch_label` repetido; cascata da rodada;
  `copy_slug_prefix` derivado do `round_id`; RLS e grants.
- [x] **Testes de integração** — suíte de blindagem de catálogo (funções novas com `search_path` fixo e sem `EXECUTE`
  para `anon`/`authenticated`, com canário em `pg_temp`); paridade do `ob_tick(true, …)` antes e depois; Security
  Advisor.
- [x] **Testes E2E** — não se aplica (a feature não tem frontend; o E2E é o piloto da 9.0).

## Arquivos relevantes

- `techspec.md` § "Modelos de dados", § "Principais interfaces", § "Abordagem de testes".
- `../../CLAUDE.md` — a prova de premissa e os campos que a lista devolve.
- `../../../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`.
- **Criados (proposta de numeração):** `../../004_ob_cx_schema.sql` + `.test.sql` ·
  `../../005_ob_offers_luby_rounds.sql` + `.test.sql` · `../../006_ob_cx_blindagem.test.sql`.

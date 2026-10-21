# Tarefa 1.0: Catálogo de ofertas estruturado e as 3 ofertas

**Status:** ✅ entregue em 20–21/10/2026 (UTC); **review (APROVADO COM OBSERVAÇÕES) tratado em 21/10** — ver a seção "Tratamento" de [`01_task_review.md`](01_task_review.md). Migrations `ob_offers_luby_v2a_relaxa` (`039a`, `6bcd8a52…`), `_v2b_esquema` (`039b`, `ea6c75ba…`), `_v2c_rpcs` (`039c`, `9e99bdcf…`) e, do review, `_v2d_review` (`039d`, `798809dc…`) — md5 de `schema_migrations` = arquivo nas quatro; os corpos conferem por md5 de `prosrc`. ⚠️ **Desvio:** a tarefa previa um arquivo único `039_ob_offers_luby_v2.sql`; saíram **`039a`–`039d`** (a `039a` sozinha porque é a única com DROP de constraint, que o conector já recusou antes; a `039d` é o tratamento do review). As **3 ofertas** no catálogo com o "sim" da dona (`modernizacao-de-legado` v3 convertida, `agentes-de-ia` v1, `staff-augmentation` v1), conferidas 27/27 campos contra a proposta; rodada de teste `597cea6c` com `offer_snapshot.formato = 2`, abortada. Suítes `039` **30/30** (`6bd2df8f…`), `004` 38/38, `005` 22/22, `006` 12/12, `007` 22/22, `009` 29/29, `010` 7/7, `013` 15/15, `018` 28/28, `025` 35/35, `030` 30/30, `035` 20/20 e Node `036` 24/24 (27/27 mutantes). Contratos **CX-81…CX-86** no `../../README.md`. Dívidas que seguem para outras tarefas: o prompt da nota cita `para_quem` e a barreira da copy usa a oferta inteira (6.0 — não pontuar rodada real antes dela; a trava que falha fechado está proposta, não aplicada); a conversa da skill no formato 2 (8.0); apagar `ob_offers_luby_upsert_v1_obsoleta` pelo SQL Editor (gesto da dona).

## Visão geral

O catálogo `ob_offers_luby` passa do texto livre ("para quem", sinais técnicos) para campos que a decisão do site e a
nota conseguem casar: setores de lista fechada, porte mínimo, cargos que decidem e que influenciam, sinais com onde
aparecem e peso, contraindicações escritas como algo que se vê, mercados. Cada gravação deixa trilha. A análise passa a
congelar a oferta no **formato 2**. No fim, as três ofertas da rodada — `modernizacao-de-legado` (convertida),
`agentes-de-ia` e `staff-augmentation` — entram no catálogo a partir da proposta tirada do site da Luby, **depois da
revisão da dona**.

<skills>
### Conformidade com skills

- `supabase`, `supabase-postgres-best-practices` — colunas, CHECKs, RPC `SECURITY DEFINER`, RLS e grants.
- `outbound-campaigns:motor-outbound-base` — o contrato do motor (o catálogo é objeto do motor, CX-17).
- `verification-before-completion`.
</skills>

<requirements>
- Colunas novas e a tabela de eventos conforme `techspec.md` § "Modelos de dados"; `para_quem` e `sinais text[]` deixam
  de ser obrigatórios e ficam como histórico do formato 1.
- `ob_offers_luby_upsert` v2 com a assinatura de `techspec.md` § "Principais interfaces" — **`p_dry_run` como último
  parâmetro, `default true`** (a suíte `035` confere isso). A assinatura antiga sai por `alter function … rename`
  (o `apply_migration` recusa `DROP`).
- Validação: os campos obrigatórios listados de uma vez; setores só da lista fechada; **contraindicação escrita como
  ausência é recusada** (RF-03) com motivo nomeado.
- **Porte mínimo por mercado** (decisão da dona, 20/10): objeto `{mercado: funcionários}`, com chave só de mercado da
  oferta e valor inteiro ≥ 0; a proposta usa `US: 10` nas três ofertas.
- Upsert e disable gravam em `ob_offers_luby_events` (quem, quando, versão, campos mudados).
- `ob_cx_round_create` congela o formato 2; o CHECK do `offer_snapshot` aceita formato 1 (as 6 rodadas antigas,
  abortadas) **ou** 2.
- Os leitores do snapshot (`ob_cx_status`, `ob_cx_review_row_values`, `ob_cx_build_campaign_exec`, view
  `ob_cx_round_status`, claims da nota e da copy) continuam funcionando com os dois formatos — só leem `name`/`version`
  ou repassam o objeto inteiro.
- As 3 ofertas entram **só depois do "sim" da dona** sobre a proposta revisada; o que ela não preencher não é inventado.
</requirements>

## Subtarefas

- [x] 1.1 Migração do esquema (colunas, CHECKs, `ob_offers_luby_events`, função `ob_cx_setores()`), aplicada e
  espelhada em `039_ob_offers_luby_v2.sql`. *(Em `039a` + `039b`; o review acrescentou `ob_cx_mercados()`, `antes`/`depois` e o CHECK
  da lista de mercados na `039d`.)*
- [x] 1.2 `ob_offers_luby_upsert` v2 e `ob_offers_luby_disable` com eventos; renomear a v1. *(`039c`, revistos na `039d`.)*
- [x] 1.3 Formato 2 no `ob_cx_round_create` e o CHECK dos dois formatos. *(`039a` + `039c`.)*
- [x] 1.4 Suíte `039_ob_offers_luby_v2.test.sql`. *(30 asserções depois do review.)*
- [x] 1.5 Ajustar a `035` (assinatura, bloco do upsert, troca de placeholder de setor) e rodar `005`/`006`/`035`. *(E a `013`/`018`, que
  chamavam a v1 por posição; no review, a receita da skill §0/§1/§2 e o bloco 3 da `035`.)*
- [x] 1.6 Com a proposta revisada pela dona: simular e gravar as 3 ofertas, conferindo o formato 2 numa rodada de teste
  abortada em seguida. *(Rodada `597cea6c`, abortada por `UPDATE` + motivo + evento: não existe RPC de abortar.)*

## Detalhes de implementação

`techspec.md` § "Visão dos componentes" (linhas do catálogo), § "Modelos de dados" e § "Principais interfaces". A
proposta está em `proposta-catalogo-ofertas.md`, com os pontos que a dona precisa decidir no fim do arquivo.

## Critérios de sucesso

- [x] Upsert recusa setor fora da lista, contraindicação como ausência e campo obrigatório vazio, cada um com o motivo. *(A regra da
  ausência é uma lista ampliada no review — CX-82; "No legacy systems" e "pouca TI" ficam como limite escrito.)*
- [~] Toda gravação gera um evento; reeditar sem mudança não sobe a versão nem grava evento de mudança. *(Toda gravação **pelas RPCs**,
  com antes/depois; reordenar não sobe a versão. Escrita direta pelo papel `postgres` no SQL Editor não gera evento — escrito no CX-84.)*
- [x] Rodada nova nasce com `offer_snapshot.formato = 2`; nenhuma linha antiga fica inválida.
- [x] As 3 ofertas no catálogo, com o texto aprovado pela dona.

## Testes da tarefa

- [x] Testes unitários — `039` (validações, versão, eventos, formatos 1 e 2 do snapshot, `dry_run` não escreve) — **30/30**.
- [x] Testes de integração — `005`, `006`, `035` verdes; rodada de teste criada pela RPC com o formato 2 e abortada. *(E `004`, `007`,
  `009`, `010`, `013`, `018`, `025`, `030`, `036`.)*
- [x] Testes E2E — não se aplica (sem frontend).

## Arquivos relevantes

- `004_ob_cx_schema.sql` (tabela e CHECK do snapshot), `005_ob_offers_luby_rounds.sql`, `035_ob_cx_receitas.test.sql`
- `proposta-catalogo-ofertas.md`, `techspec.md`
- **Criados:** `039_ob_offers_luby_v2.sql`, `039_ob_offers_luby_v2.test.sql` — *saíram como `039a`/`039b`/`039c`/`039d` + a suíte `039`.*

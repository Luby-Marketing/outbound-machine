# Tarefa 1.0: Fila no banco — view `ob_cold_call_queue` e registro de entrega

## Visão geral

Criar no Supabase `nearsmart` tudo o que a skill lê e a única coisa que ela escreve: a view `ob_cold_call_queue` (régua nas três janelas, mercado, telefone, notas e marca novo/antigo), as duas tabelas de apoio e a RPC de registro de entrega. Ao fim desta tarefa a fila pode ser lida por SQL e bate com a régua; nada depende do Apollo.

Atende O1 e O4 e os requisitos RF-01 a RF-06 e RF-11 do [PRD](prd.md).

<skills>
### Conformidade com skills

A pasta `.claude/skills` não existe neste repositório. Skills do ambiente que se aplicam:

- `supabase` e `supabase-postgres-best-practices` — view, RLS, funções `security definer`.
- `outbound-campaigns:motor-outbound-base` — contrato do motor `ob_*`.
- `outbound-campaigns:bloqueio-empresas` — regra canônica de casamento da lista de bloqueio.
</skills>

<requirements>
- Pontuação, filtro de robô e exclusões **idênticos** aos da régua (§2, §3 e §7). Nada na régua muda.
- O contrato de colunas é o de "Modelos de dados" da [TechSpec](techspec.md); uma linha por pessoa; todas as faixas.
- Schema só por `apply_migration`, no projeto `pbvjsixlqnuzcnqahbxu`.
- Não tocar em tabelas `ob_*`, na view legada `cold_call_queue` nem no `ob_tick`.
- View com `security_invoker = true`; view e tabelas novas sem acesso para `anon` e `authenticated`.
- Nota de bloqueio pelo casamento canônico; **não** usar `is_blocked()` nem a coluna `name_norm`.
- A RPC de registro grava apenas em `ob_cold_call_deliveries`, tem `dry_run` verdadeiro por padrão e exige o nome de quem opera.
- A tabela `ob_cold_call_phone_enrich` é criada aqui, vazia, porque a view a lê; quem a preenche é a tarefa 4.0.
</requirements>

## Subtarefas

- [x] 1.1 Criar as tabelas `ob_cold_call_phone_enrich` e `ob_cold_call_deliveries` (RLS ligada, sem policies, sem acesso anônimo).
- [x] 1.2 Criar a função `ob_clean_phone(text)`.
- [x] 1.3 Núcleo da view: eventos reais, exclusões, pontos em 7, 14 e 30 dias, faixa, componentes, motivo e `last_signal_at`.
- [x] 1.4 Mercado e `market_ambiguo`.
- [x] 1.5 Telefone, `phone_status` e `country`.
- [x] 1.6 Notas de atenção: bloqueio e HubSpot (espelho local).
- [x] 1.7 Colunas de entrega: `status_lista`, datas da primeira e da última entrega, `faixa_ultima_entrega` e `subiu_de_faixa`.
- [x] 1.8 Segurança: `security_invoker` e revogação de acesso para `anon` e `authenticated`.
- [x] 1.9 RPC `ob_cold_call_register_delivery`.
- [x] 1.10 Medir o tempo de leitura com `EXPLAIN ANALYZE`. Meta: abaixo de 3 s. Se não se sustentar, registrar a medição e levar ao dono o plano B da TechSpec (materializar).
- [x] 1.11 Escrever e rodar os testes desta tarefa; registrar as asserções junto aos espelhos.
- [x] 1.12 Espelhar o SQL aplicado em `outbound_machine/v2/implementacoes/cold-call/`.

## Detalhes de implementação

Ver na [TechSpec](techspec.md), sem repetir aqui:

- "Visão dos componentes" — o que é novo e o que não é tocado.
- "Principais interfaces" — assinatura da RPC e a ordenação que a view precisa suportar.
- "Modelos de dados" — colunas da view e das duas tabelas.
- "Pontos de integração" — HubSpot (só espelho) e lista de bloqueio.
- "Principais decisões" 1, 2, 3, 6 e 9 — três janelas numa view, desempenho, tabela de controle, telefone em branco e novo/antigo.

Fatos de apoio (mercado, cobertura, fontes de dados e armadilhas) estão em [contexto-e-decisoes.md](contexto-e-decisoes.md) §3 e §4.

## Critérios de sucesso

- Para 7, 14 e 30 dias, o conjunto de pessoas e os pontos da view são idênticos aos da consulta da régua: zero diferenças.
- Leitura completa da view abaixo de 3 s, medida e registrada.
- Como `anon` e como `authenticated`, a view e as tabelas novas não devolvem dados.
- Registrar um lote faz as pessoas dele passarem a `antigo` com a data; registrar de novo o mesmo lote não duplica.
- Nenhuma tabela `ob_*` existente foi alterada.

## Testes da tarefa

- [x] Testes unitários — asserções SQL que devolvem zero linhas quando passam:
  - equivalência com a régua nas três janelas; filtro de robô; exclusões;
  - `pk` único; `market` sempre `br` ou `us`; `faixa` coerente com `pts_30d`; `pts_7d ≤ pts_14d ≤ pts_30d`;
  - `ob_clean_phone`: apóstrofo inicial removido; vazio vira nulo;
  - `phone_status` nos quatro valores, com linhas de teste na tabela de controle (transação com `rollback`);
  - nota de bloqueio nos dois níveis (domínio; nome só para lead sem e-mail) e nota de HubSpot nas três fontes, com linhas de teste (transação com `rollback`);
  - RPC de registro: `dry_run` não grava; sem nome de quem opera, recusa; mesmo lote duas vezes não duplica;
  - `subiu_de_faixa` só é verdadeiro para `antigo` com faixa atual mais quente que a da última entrega.
- [x] Testes de integração:
  - ciclo completo numa transação: ler a view → registrar um lote → reler → conferir novo/antigo → `rollback`;
  - leitura da view e das tabelas com os papéis `anon` e `authenticated`;
  - medição de desempenho da subtarefa 1.10.
- [ ] Testes E2E — não se aplica aqui; cobertos na tarefa 5.0.

## Arquivos relevantes

- [techspec.md](techspec.md), [prd.md](prd.md), [contexto-e-decisoes.md](contexto-e-decisoes.md)
- [`regra-cold-call-sinais-engajamento.md`](../../regra-cold-call-sinais-engajamento.md) — consulta de referência (§7)
- `outbound_machine/plugins/outbound-campaigns/skills/motor-outbound-base/references/bloqueio-empresas.md` — casamento canônico (§4)
- `outbound_machine/v2/implementacoes/cold-call/` — a criar: SQL aplicado e asserções
- `outbound_machine/v2/implementacoes/smoke-tests.md` — modelo de registro de testes

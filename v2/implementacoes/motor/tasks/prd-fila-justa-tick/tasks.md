# Resumo das tarefas de implementação de Vazão justa do tick e cold-start de campanhas

Motor `ob_*` — Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`).
Origem: [`prd.md`](./prd.md) · [`techspec.md`](./techspec.md).

## Tarefas

- [x] 1.0 Instrumentação de medição e baseline de paridade (antes/depois)
- [x] 2.0 Etapa 1 — Filtro de campanha enviável + contador de observabilidade no `ob_tick`
- [x] 3.0 Etapa 2 — Prioridade "pronto-para-enviar" no `ob_tick` (LinkedIn + e-mail IA)
- [x] 4.0 Alerta de estagnação `campaign_starved` no `ob_engine_alerts`
- [x] 5.0 Validação comportamental E2E, prova de 0% de desperdício e fechamento

## Dependências

- **1.0** é pré-requisito de todas — o baseline tem de ser capturado **antes** de mutar produção.
- **3.0 depende de 2.0**: as duas etapas vivem no **mesmo bloco-âncora** do `FOR`; o patch da 3.0 lê o corpo **pós-Etapa-1**.
- **4.0** é independente de 2.0/3.0 (função distinta, `ob_engine_alerts`), mas normalmente sobe junto com a 3.0.
- **5.0 depende de 2.0, 3.0 e 4.0** (valida o comportamento consolidado).

## Princípios que valem para todas as tarefas

- Tudo via **Supabase MCP** apontado em `pbvjsixlqnuzcnqahbxu`; **sempre dry-run antes de mutar produção**.
- Publicação por **patch cirúrgico com âncora-aborta** (`pg_get_functiondef` → `replace()` só do bloco-âncora → `RAISE EXCEPTION` se a âncora não bater). Assinatura do `ob_tick` **inalterada**.
- **Não acelerar** o tick global nem mexer em caps/pacing/janelas/warm-up — a não-regressão de ritmo é a trava inegociável.
- **Espelhar** cada função publicada em `v2/implementacoes/motor/*.sql` para o snapshot não mentir.

# Resumo das tarefas de implementação de Skill `/cold-call`

## Tarefas

- [x] 1.0 Fila no banco: view `ob_cold_call_queue` e registro de entrega — [01_task.md](01_task.md)
- [x] 2.0 Skill `/cold-call` no plugin: resumo, CSV e registro da lista — [02_task.md](02_task.md)
- [x] 3.0 Painel de consulta (artifact) — [03_task.md](03_task.md) *(desde 14/10/2026, só em arquivo: D29)*
- [x] 4.0 Enriquecimento de telefone: recebimento, disparo, piloto e cron — [04_task.md](04_task.md) *(14/10/2026; review tratado; a primeira execução agendada, em 15/10, fica por conferir)*
- [x] 5.0 Publicação e validação de ponta a ponta — [05_task.md](05_task.md) *(14/10/2026; review tratado; 5.6 aprovada pelo dono e merge feito em 14/10, PR #12; fica a primeira instalação pelo GitHub)*
- [x] 6.0 Lista mais completa e régua à vista (pedido do dono depois da 5.0) — [06_task.md](06_task.md) *(14/10/2026; o M1 do review virou a migração `020` no bugfix do QA, D37)*
- [x] 7.0 O que o Apollo já trouxe, na lista (pedido do dono depois do merge) — [07_task.md](07_task.md) *(14/10/2026: migração `021`, plugin 0.6.1 com 23 colunas, `setor_empresa` e `funcionarios_empresa` em faixa; D39, D40, D41; sem commit)*
- [x] 8.0 Alerta por pedido sem retorno e fecho de quem o Apollo omitiu (pedido do dono, 16/11) — [08_task.md](08_task.md) *(16/11/2026: migração `022`, suíte `023` 20/20, cron `ob_cold_call_enrich_omitidos`, 11 pendentes fechados; D42; review tratado com a migração `024` e a `023` em 27/27; sem commit)*

## Ordem e dependências

- **1.0** é a base de tudo: cria a view, as duas tabelas de apoio e a RPC de registro.
- Depois da 1.0 há duas frentes independentes: **2.0 → 3.0** (o que o operador vê) e **4.0** (o telefone chegando sozinho).
- **5.0** fecha as duas.

A lista já é utilizável ao fim da 2.0, com os telefones que existem hoje; a 4.0 preenche o resto sem mexer na skill.

## Pontos que exigem o "sim" do dono


- **4.7** — piloto real de 2 pessoas no Apollo (até 18 créditos).
- **4.8** — primeiro lote com teto (até 450 créditos).
- **4.9** — ativação do cron diário (passa a gastar créditos sozinho).

## Convenções válidas para todas as tarefas

- O COMO está em [techspec.md](techspec.md); as tarefas só referenciam.
- A régua ([`regra-cold-call-sinais-engajamento.md`](../../regra-cold-call-sinais-engajamento.md)) não é alterada.
- Tudo no banco passa pelo Supabase MCP no projeto `pbvjsixlqnuzcnqahbxu`; `dry_run` antes de qualquer escrita em produção.
- Teste que precisa gravar usa transação com `rollback` ou um lote de teste identificado, removido ao final.
- O que for implantado é espelhado em `outbound_machine/v2/implementacoes/cold-call/`.
- Não commitar: os arquivos ficam para o dono.

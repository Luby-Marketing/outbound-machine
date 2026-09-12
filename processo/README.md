# `processo/` — os prompts de autoria e execução de feature

O fluxo que produziu a Rotina de Engajamento, do PRD ao go-live. São **genéricos**: servem para
qualquer feature nova do motor, não só para o engajamento.

| Prompt | Quando roda | Produz |
|---|---|---|
| [`create_prd.md`](create_prd.md) | Começo | `spec/prd.md` — requisitos funcionais numerados (RF-nn), escopo e fora de escopo |
| [`create_techspec.md`](create_techspec.md) | Depois do PRD aprovado | `spec/techspec.md` — schema, RPCs, endpoints, ordem de construção |
| [`create_tasks.md`](create_tasks.md) | Depois da techspec | `spec/tasks.md` + um `N_task.md` por tarefa, com mapa RF→tarefa |
| [`execute_task.md`](execute_task.md) | Uma tarefa por vez | A implementação da tarefa + seus testes |
| [`execute_review.md`](execute_review.md) | Ao fim de cada tarefa | `spec/N_task_review.md` (agente [`task-reviewer`](../.claude/agents/task-reviewer.md)) |
| [`execute_qa.md`](execute_qa.md) | Depois da última tarefa | `spec/qa_report.md` |
| [`execute_bugfix.md`](execute_bugfix.md) | Se o QA abrir bugs | Corrige o que está em `spec/bugs.md` |

**Onde a saída mora:** `v2/implementacoes/<feature>/spec/`. A primeira feature a percorrer o fluxo
inteiro foi [`../v2/implementacoes/engajamento/`](../v2/implementacoes/engajamento/) — use-a como
modelo. A segunda, [`../v2/implementacoes/comentarios/`](../v2/implementacoes/comentarios/), parou no PRD.

> **A regra que vale acima de qualquer prompt daqui:** o banco é a fonte da verdade, sempre dry-run
> antes de mutar produção, e uma tarefa por vez com autorização explícita. Ver
> [`../CLAUDE.md`](../CLAUDE.md).

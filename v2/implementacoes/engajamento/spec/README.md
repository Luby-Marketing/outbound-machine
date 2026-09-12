# `spec/` — o plano da Rotina de Engajamento (v1 curtir/reagir)

O **registro de desenho** da feature `ob_eng_*`: o que ela tem que fazer, como foi especificada, as 10
tarefas em que foi quebrada e o que cada revisão e o QA encontraram. A implementação está **uma pasta
acima** (`../`), e o que de fato roda está no banco — [`../README.md`](../README.md) é o registro vivo.

> **Histórico.** Estes arquivos nasceram num repositório separado (`C:/dev/Tasks/profile_engagement`,
> sem git) e foram trazidos para cá em **2026-09-11**, junto com o PRD da v2 e os prompts de autoria.
> Só os **caminhos** foram reescritos para relativos; o texto ficou como estava. Por isso vários
> arquivos ainda falam de "dois repositórios" e de "este repo não recebe código" — era verdade quando
> foram escritos. A fronteira atual está em [`../CLAUDE.md`](../CLAUDE.md).

| Arquivo | O que é |
|---|---|
| [`prd.md`](prd.md) | **PRD** — RF-01…RF-17, objetivos, métricas, fora do escopo (inclusive a queda do RF-11, o desfazer) |
| [`techspec.md`](techspec.md) | **Tech spec** — schema, RPCs, edges, sequenciamento. ⚠️ já derivou do banco em alguns pontos: ver a tabela de divergências no [`../CLAUDE.md`](../CLAUDE.md) |
| [`tasks.md`](tasks.md) | Índice das tarefas 1.0–10.0 + mapa de cobertura RF→tarefa |
| `1_task.md` … `10_task.md` | Uma por tarefa: requisitos, subtarefas, critérios de aceite, testes |
| `3_task_review.md`, `4_task_review.md`, `6_task_review.md`, `8_task_review.md`, `10_task_review.md` | Reviews do agente `task-reviewer` ao fim das tarefas que tiveram um |
| [`qa_report.md`](qa_report.md) | QA de 2026-09-11 — aprovado com ressalvas |
| [`bugs.md`](bugs.md) | Os 5 bugs que o QA abriu (+ o BUG-06 que a correção revelou), todos corrigidos no mesmo dia |

Os prompts que produziram tudo isto — `create_prd`, `create_techspec`, `create_tasks`, `execute_task`,
`execute_review`, `execute_qa`, `execute_bugfix` — são genéricos e moram em
[`../../../../processo/`](../../../../processo/).

A **v2** (comentar publicações, RF-18+) tem PRD próprio em
[`../../comentarios/spec/prd.md`](../../comentarios/spec/prd.md) e ainda não foi construída.

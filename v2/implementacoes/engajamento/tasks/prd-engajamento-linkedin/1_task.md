# Tarefa 1.0: Documentação de contexto — `CLAUDE.md` do projeto

## Visão geral

Criar o `CLAUDE.md` na raiz de `C:/dev/Tasks/profile_engagement/`, que hoje não existe. Ele orienta qualquer sessão futura de Claude Code sobre **o que é este repo, onde está a *source of truth*, qual a arquitetura e quais os não-negociáveis** da feature de engajamento. Deve ser espelhado no padrão do `CLAUDE.md` do repo irmão `outbound_machine` (mesmo tom, mesma estrutura de tabelas de "onde ler"), registrando explicitamente que a arquitetura é **Supabase-native** e **não Clean Architecture**, além das convenções do subsistema `ob_eng_*`.

<skills>
### Conformidade com skills

- **`writing-agents-md`** — estrutura e progressive disclosure de um arquivo de instruções de agente (CLAUDE.md).
- **`crafting-effective-readmes`** — clareza e público-alvo (dev que nunca viu o repo).
- **`writing-clearly-and-concisely`** — texto enxuto, sem jargão desnecessário.
- **`outbound-campaigns:motor-outbound-base`** — contrato do motor a referenciar corretamente (tabelas, caps, `contrato-motor.md`, `como-falar-com-usuario.md`).
- **`supabase`** — para conferir contra o banco (`list_tables`) os nomes citados no doc.
</skills>

<requirements>
- Documentar: (a) **o que é o repo** (workspace de PRD/techspec/tasks da feature); (b) **relação com o `outbound_machine`** e com o Supabase `nearsmart` — onde o código realmente mora e roda; (c) **source of truth = banco**, não os arquivos.
- Registrar a **arquitetura Supabase-native** (RPCs plpgsql + Edge Functions Deno + `pg_cron` + skill) e uma seção explícita **"Clean Architecture não se aplica / o que NÃO fazer"**, com a justificativa (reúso dos primitivos do motor exige acoplamento ao schema).
- Registrar as **convenções `ob_eng_*`**: 4 tabelas, ledger como coração de undo/status/dedup, `daily_react_cap` separado, tick escalonado.
- Registrar os **não-negociáveis herdados do motor**: sempre **dry-run antes de mutar produção**; **segredos no Vault** (`LI_PUSH_SECRET` → header `x-li-secret`); **UX pt-BR "esconder a máquina, nunca esconder decisão de negócio"**; **nunca inline de CSV de leads**.
- Incluir a tabela **"onde começar a ler"** apontando para `prd.md`, `techspec.md`, `tasks/`, e os arquivos-âncora do motor (`contrato-motor.md`, `sql-receitas.md`, `ALERTAS-MOTOR-RUNBOOK.md`).
- **Sem jargão para o usuário final**; o público do arquivo é o desenvolvedor.
</requirements>

## Subtarefas

- [x] 1.1 Levantar e confirmar os fatos-âncora contra o repo/banco (caminhos reais de `outbound_machine`, projeto `nearsmart`, skills do plugin) usando `supabase`/`list_tables` e leitura do `CLAUDE.md` irmão.
- [x] 1.2 Redigir o `CLAUDE.md` (pt-BR/EN conforme padrão do irmão) com as seções: *What this repo is* · *Source of truth* · *Arquitetura (Supabase-native; não Clean Arch)* · *Convenções `ob_eng_*`* · *Não-negociáveis* · *Onde começar a ler* · *Sistemas ao vivo — não perturbar*.
- [x] 1.3 Adicionar a seção de **relação entre repos** (profile_engagement ⇄ outbound_machine ⇄ Supabase) e o ponto em aberto de "onde o código desta feature deve morar".
- [x] 1.4 Rodar a verificação (ver "Testes da tarefa") e corrigir toda referência quebrada.

## Detalhes de implementação

Espelhar a estrutura de `../../../../../CLAUDE.md` (seções "What this repository is", "Where to start reading", "Working conventions", "Live systems", "Lessons encoded"). O conteúdo técnico de referência já está em `techspec.md` (§ Arquitetura do sistema, § Considerações técnicas, § Arquivos relevantes e dependentes) e no `prd.md` (§ Restrições técnicas). **Não** reproduzir SQL nem implementação — este é um documento de orientação.

> Como é um entregável de **documentação**, "testes" = **verificação automatizável de veracidade** (todo caminho/tabela/comando citado existe e roda), não testes de código.

## Critérios de sucesso

- `CLAUDE.md` existe na raiz de `profile_engagement/` e um dev novo consegue, só lendo-o, saber onde está o código, o que é a *source of truth* e o que não fazer.
- A pergunta "Clean Architecture está sendo usada?" é respondida **inequivocamente (não)** e justificada no arquivo.
- Todos os caminhos de arquivo e nomes de tabela/edge/segredo citados **existem** (0 referências quebradas).
- Estilo coerente com o `CLAUDE.md` do `outbound_machine`; sem jargão gratuito.

## Testes da tarefa

- [x] **Testes unitários** — n/a (documento). Em vez disso: **link/path check** — script que extrai todos os caminhos e comandos citados e falha se algum não existir no repo.
- [x] **Testes de integração** — cross-check dos nomes de tabela/edge citados contra o banco via `list_tables`/`execute_sql` (nearsmart) e contra o plugin (`outbound-campaigns/skills/`); dry-run de qualquer comando documentado.
- [x] **Testes E2E** — n/a.

## Arquivos relevantes

- `C:/dev/Tasks/profile_engagement/CLAUDE.md` — **novo** (entregável).
- `../../../../../CLAUDE.md` — modelo de estilo/estrutura.
- `prd.md`, `.../techspec.md` — fonte do conteúdo.
- `outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`, `.../como-falar-com-usuario.md` — âncoras a citar.

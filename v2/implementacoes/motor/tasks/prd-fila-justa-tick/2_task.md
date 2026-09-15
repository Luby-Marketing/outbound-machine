# Tarefa 2.0: Etapa 1 — Filtro de campanha enviável + contador de observabilidade no `ob_tick`

## Visão geral

O maior ganho e o mais fácil de provar: fazer cada ciclo do tick considerar **apenas** matrículas de campanhas em estado enviável, tirando as pausadas/arquivadas/concluídas **antes** de ocuparem vaga do `p_batch_size` — hoje ~89% do lote é queimado em trabalho nulo, nos **dois canais**. Adiciona o contador `selected_not_sendable` ao JSON de retorno (Feature 6), que deve ficar **0** pós-correção. Mudança **cirúrgica e aditiva**: só o bloco do `SELECT ... FOR UPDATE OF e SKIP LOCKED` muda; espelha um guard que já existe dentro do laço. Cobre a **Feature 1** do PRD.

<skills>
### Conformidade com skills

Não há `@.claude/skills` no repo (skills no plugin `outbound-campaigns` e em `~/.claude`). Aplicáveis:

- `outbound-campaigns:motor-outbound-base` — `references/contrato-motor.md` (contrato do `ob_tick`, tipos de step) e `references/sql-receitas.md`.
- `.claude/agents/task-reviewer.md` — review ao fim da tarefa.
</skills>

<requirements>
- **Só** o bloco-âncora do `FOR` muda; **assinatura do `ob_tick` inalterada**; resto da função **byte-a-byte** igual.
- `JOIN public.ob_campaigns c ON c.id = en.campaign_id AND c.status NOT IN ('paused','archived','completed')` na **subquery** — espelha o guard interno existente. Vale para **e-mail e LinkedIn**.
- `ROW_NUMBER()` permanece na subquery e `FOR UPDATE OF e` trava só a **tabela base** (restrição do Postgres: `FOR UPDATE` × `WINDOW` não coexistem).
- Adicionar `selected_not_sendable` (int) ao JSON de retorno. O guard interno `IF r_camp.status IN (...) THEN CONTINUE` **permanece** (defesa em profundidade contra corrida seleção↔processamento) e passa a **incrementar** esse contador.
- Publicar por **patch cirúrgico âncora-aborta** (`pg_get_functiondef` → `replace()` só do bloco → `RAISE EXCEPTION` se a âncora não bater). **Reverificar o corpo vivo antes** — o banco vence a doc.
- **Espelhar** em `v2/implementacoes/motor/ob_tick_fila_justa_enviaveis.sql`.
- Sempre **capturar paridade dry-run antes** (harness da Tarefa 1.0) e rodar as queries de verificação depois.
</requirements>

## Subtarefas

- [x] 2.1 Reverificar o corpo vivo do `ob_tick` (`pg_get_functiondef`). → **O banco venceu a doc**: o corpo VIVO já tinha `LEFT JOIN ob_steps` + filtro `p_channels` na subquery (evoluiu além de `fase2/ob_tick_fair_queuing.sql`). Âncoras reconstruídas a partir do corpo vivo (deflen 45.839).
- [x] 2.2 Capturar a paridade dry-run pré-mudança. → email b200: `processed=200 would_send=45 advanced=16 waiting=3` (derived_not_sendable 134); li b100: `processed=100 would_send=2 waiting=11 skipped_cap=24` (derived 60). R1: não-enviável 14.232 / enviável 1.785 = 88,9%.
- [x] 2.3 Aplicar o `JOIN ob_campaigns` na subquery + `selected_not_sendable` (decl + incremento no guard + JSON). → 4 retoques aditivos.
- [x] 2.4 Publicar via patch cirúrgico âncora-aborta. → `apply_migration('ob_tick_fila_justa_enviaveis')` **success**; 4 âncoras únicas (1x cada), pós-condições OK, plpgsql compilou.
- [x] 2.5 Espelhar a função em `motor/ob_tick_fila_justa_enviaveis.sql`. → snapshot = migration âncora-aborta + números medidos + verificação.
- [x] 2.6 Testes (unitários e de integração). → todos **PASS** (ver abaixo).

## Detalhes de implementação

Ver `techspec.md` → **"Design de implementação › Principais interfaces"** (esqueleto do bloco-âncora, Etapa 1) e **"Sequenciamento do desenvolvimento › Técnica de publicação"** (patch âncora-aborta). O padrão de deploy a espelhar está em `fase2/ob_tick_fair_queuing.sql`. **Não reproduzir o SQL aqui** — o contrato do bloco está na techspec e o corpo vivo é a fonte da verdade.

## Critérios de sucesso

- Matrícula de campanha `paused/archived/completed` **não ocupa vaga** do lote (não aparece na seleção), nos dois canais.
- `selected_not_sendable` → **0** pós-correção (prova de 0% de desperdício).
- `processed` cai para o volume **enviável**; `would_send`/`advanced`/`waiting` das campanhas **ativas** batem com o baseline da 1.0.
- Com **uma** campanha só e mesma fase, a ordem é **idêntica** à de hoje (0 divergências); round-robin entre campanhas intacto.
- **Ritmo por conta idêntico** antes/depois (`ob_sender_health`).
- Resto do `ob_tick` byte-a-byte igual (garantido pela âncora-aborta); o padrão antigo some da função.

## Testes da tarefa

- [x] **Testes unitários** (SQL, fixtures sintéticos) — **PASS**. `new_order=[1,6,2,7,3]` == `old_useful_order=[1,6,2,7,3]`: (a) `a_no_unsendable_selected=true`; (d) `d_single_campaign_identical=true`; (e) `e_roundrobin_preserved=true`.
- [x] **Testes de integração** — **PASS**. Dry-run depois: `selected_not_sendable=0` (email/li/all-channels); trabalho útil subiu (would_send 45→113 email); prova byte-a-byte "nada mais mudou" (reverter os 4 retoques volta aos 45.839 bytes originais) ⇒ ritmo por conta preservado por construção (`ob_sender_health` inalterado).
- [x] **Testes E2E** — não se aplica (consolidado na Tarefa 5.0). Registrado honestamente.

## Arquivos relevantes

- **Função viva `public.ob_tick`** (Supabase) — alvo da Etapa 1 (fonte da verdade).
- `v2/implementacoes/fase2/ob_tick_fair_queuing.sql` — padrão de deploy e bloco-âncora atual.
- **Novo snapshot:** `v2/implementacoes/motor/ob_tick_fila_justa_enviaveis.sql`.
- Reutilizados sem alteração: `ob_li_reserve_action`, `ob_email_reserve`, `ob_sender_health`; harness da Tarefa 1.0.

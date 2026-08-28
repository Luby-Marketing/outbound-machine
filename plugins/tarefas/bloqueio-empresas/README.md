# Pacote de tarefas — Lista de bloqueio (`block_company`) no plugin `outbound-campaigns`

**PRD de origem:** `C:\Users\karime-luby\.claude\plans\precisamos-fazer-um-ajuste-optimized-llama.md`
**Status:** ✅ **PACOTE COMPLETO — T01 a T18 concluídas em 2026-08-28.** Banco aplicado, verificado e espelhado (8 migrações, 7 RPCs novas); plugin `outbound-campaigns` em **0.3.0** com a skill `bloqueio-empresas` e o comando `/bloqueio`; conferência automática nos dois pontos de entrada de leads; verificação end-to-end contra produção **passou** (zero mensagens enviadas, banco limpo); tudo registrado no `v2/implementacoes/INDEX.md`. · **Escrito em:** 2026-08-27 · **Concluído em:** 2026-08-28

## O problema em uma frase

A Luby tem 54 empresas em `block_company` que não devem ser prospectadas, `public.is_blocked()` existe — e
**nenhuma parte do motor a chama**. Na prática, uma lista com pessoas de um cliente ativo entra numa campanha e
recebe cold e-mail normalmente.

Este pacote fecha o buraco em dois lugares: **na entrada de leads** (criar campanha · adicionar leads) e numa
**skill nova** para o time manter a lista sem SQL.

## Antes de executar qualquer tarefa

1. Leia **`_REGRAS-COMUNS.md`** (projeto alvo, autorização, zonas proibidas, segurança de função SQL, segredos, PII).
2. **A autorização é por TAREFA, não por comando.** O "pode ir para a Tnn" libera tudo que aquela tarefa manda
   fazer — inclusive migração e escrita em produção. Em compensação: **uma tarefa por vez.** Ao terminar, marque
   os critérios, escreva o `Status`, relate e **pare**; a próxima só começa com um novo "pode ir".

## As 18 tarefas

### Bloco A — Banco (6 migrações, `apply_migration` + espelho em `v2/implementacoes/fase2/`)

| # | Tarefa | Depende de |
|---|---|---|
| T01 ✅ | M1 — rastro (`atualizado_por`, `nota`) + `motivo` fechado em 6 valores | — |
| T02 ✅ | M2a — colunas `block_decision` / `block_company_id` / `block_match` em `ob_import_staging` | — |
| T03 ✅ | M2b — RPC `ob_block_check_job` (o cruzamento) | T02 |
| T04 ✅ | M2c — RPC `ob_block_apply_decision` (grava a decisão, marca leads) | T02, T03 |
| T05 ✅ | M2d — `ob_import_enroll` respeita a decisão (**sem mudar a assinatura**) | T02, T04 |
| T06 ✅ | M3a — RPC `ob_block_scan_enrollments` (varredura, read-only) | — |
| T07 ✅ | M3b — RPC `ob_block_stop_enrollments` (para, por campanha escolhida) | T06 |
| T08 ✅ | M3c — RPCs `ob_block_undo` + `ob_block_reactivate_enrollments` | T04, T07 |

### Bloco B — Plugin

| # | Tarefa | Depende de |
|---|---|---|
| T09 ✅ | Reference `bloqueio-empresas.md` na skill-base (**a fonte única**) | T01–T08 |
| T10 ✅ | `motor-outbound-base/SKILL.md` cita o reference + gotcha novo | T09 |
| T11 ✅ | `criar-campanha-outbound`: **Fase 5a** (conferência) | T03, T04, T09, T10 |
| T12 ✅ | `adicionar-leads-campanha`: **passo 4a** (conferência, duas confirmações separadas) | T03, T04, T09, T10 |
| T13 ✅ | Skill nova `bloqueio-empresas` (adicionar · remover · consultar) | T01, T06–T10 |
| T14 ✅ | Comando `/bloqueio` | T13 |
| T15 ✅ | Aviso no gerador offline `csv_to_ob_leads.py` (**não confere bloqueio**) | T09 |
| T16 ✅ | `plugin.json` 0.3.0 + README (`marketplace.json` **não** muda) | T13, T14 |

### Bloco C — Verificação e documentação

| # | Tarefa | Depende de |
|---|---|---|
| T17 ✅ | Teste end-to-end contra produção (campanha `paused`) + limpeza | T01–T16 |
| T18 ✅ | Registrar migrações e RPCs no `v2/implementacoes/INDEX.md` | T01–T08, T17 |

## Ordem sugerida de execução

`T01 · T02` → `T03` → `T04` → `T05` → `T06` → `T07` → `T08` → `T09` → `T10` → `T11 · T12 · T13 · T15` →
`T14` → `T16` → **T17** → `T18`.

T11, T12, T13 e T15 são independentes entre si e podem ir em paralelo depois da T10.

## Duas diferenças em relação ao PRD (deliberadas)

1. **6 migrações em vez de 3.** O PRD agrupa em M1/M2/M3; aqui M2 virou 4 migrações (T02–T05) e M3 virou 3
   (T06–T08), para que cada uma seja pequena, revisável e com rollback próprio. O conteúdo é o mesmo.
2. **Uma RPC a mais: `ob_block_reactivate_enrollments` (T08).** O PRD manda o `undo` *listar* as matrículas
   paradas e perguntar se reativa — mas não define como reativar. Sem essa função, a skill teria que rodar
   `UPDATE` solto em produção. A função é escopada pelo marcador `error_reason='bloqueio:<id>'`.

## Limites que ficam de pé depois de tudo pronto (dizer, não esconder)

- **O motor não checa bloqueio no envio.** Quem já estava dentro antes de a empresa ser bloqueada só para se
  alguém rodar a varredura. Fechar isso exigiria mexer no `ob_tick` — fora deste ciclo.
- **Talent Pool está fora** por decisão explícita: nem altera, nem avisa.
- **Lead só de LinkedIn** só casa pelo nível "provável" (sem e-mail ⇒ sem domínio).
- **As empresas sem motivo** aparecem como *não informado* até os dados chegarem (eram 7 quando o pacote foi escrito; 3 em 28/08/2026).
- **`csv_to_ob_leads.py` não confere nada** — é atalho de emergência offline.

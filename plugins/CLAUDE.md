# CLAUDE.md — `plugins/`

Guia para o Claude Code trabalhar **dentro desta pasta**. O `CLAUDE.md` da raiz do repo continua valendo
(motor `ob_*`, projeto Supabase, guardrails de produção); este arquivo cobre o que é específico dos plugins e
do pacote de tarefas em andamento.

Idioma de trabalho: **pt-BR** — docs, skills e conversa com o usuário.

## O que existe aqui

```
plugins/
├── .claude-plugin/marketplace.json     # marketplace local (aponta para outbound-campaigns)
├── outbound-campaigns/                 # o plugin que o time de marketing usa
│   ├── .claude-plugin/plugin.json      # versão 0.2.0 → vai a 0.3.0 na T16
│   ├── commands/                       # /campanha-nova · /campanha-leads · /campanha-status (+ /bloqueio, T14)
│   ├── skills/
│   │   ├── motor-outbound-base/        # skill-BASE + references (a fonte única de conhecimento)
│   │   ├── criar-campanha-outbound/
│   │   ├── adicionar-leads-campanha/
│   │   └── status-campanha-outbound/
│   └── scripts/csv_to_ob_leads.py      # gerador offline (atalho de emergência; NÃO acessa o banco)
└── tarefas/                            # pacotes de trabalho documentados, um por entrega
    └── bloqueio-empresas/              # ⬅ pacote atual: 18 tarefas, nada executado ainda
```

## As duas regras de arquitetura do plugin (não negocie)

1. **Conhecimento comum vive na base.** Tudo que vale para mais de uma skill mora em
   `skills/motor-outbound-base/references/`. As skills de tarefa são **finas** e carregam a base **primeiro**
   (Skill tool). Não duplique contrato de motor, receita SQL ou regra de negócio dentro de uma skill de tarefa.
2. **Nenhum caminho relativo entre skills.** Nada de `../motor-outbound-base/...`. É por isso que uma capacidade
   nova que compartilha regra com as existentes nasce **dentro** deste plugin, e não em plugin próprio — fora
   dele, a regra teria que ser escrita duas vezes.

## A regra de UX (a mais fácil de quebrar)

`skills/motor-outbound-base/references/como-falar-com-usuario.md` manda, e vale para **todas** as skills:

- O usuário é **não-técnico**: esconda a **máquina** — SQL, nome de tabela, "dry-run", "enrollment", "job_id".
- Mas **nunca esconda uma decisão de negócio**: idioma, janela de envio, parar-ao-responder, remetentes e
  limites, tempos da cadência, **e agora o destino de quem caiu na lista de bloqueio** — cada uma aparece com um
  default proposto e uma pergunta explícita.
- Ação que **gasta dinheiro** (Apollo) ou que **muda produção** (colocar no ar, parar matrícula, reativar) só
  acontece depois de um "sim" explícito, com os números na frente do usuário.

## Guardrails de produção que a pasta inteira respeita

- Projeto **`pbvjsixlqnuzcnqahbxu`** (nearsmart), sempre. Nunca outro.
- ⛔ **Talent Pool `5edf6958-02a2-42b0-b51e-7165678b57bc`**: nenhum plugin toca, lista ou menciona.
- ⛔ `paused` é a trava — campanha nasce pausada, ativa só no fim, com "sim".
- ⛔ Nenhuma skill lê CSV de leads para o contexto nem gera `INSERT` linha a linha: ingestão é server-side
  (`ob-ingest-leads`).
- ⛔ Segredos só no Vault. Nenhum arquivo desta pasta contém chave, token, senha ou PII de prospect.
- ⛔ Nenhuma edge function é republicada por trabalho de plugin.

## Pacote de tarefas atual — `tarefas/bloqueio-empresas/`

**Estado: documentado, nada executado.** 18 tarefas pequenas e auto-contidas, cada uma com objetivo, passos,
critérios de aceite e requisitos de segurança.

**O problema:** a Luby tem 54 empresas em `block_company` que não devem ser prospectadas, `is_blocked()` existe
— e **nenhuma parte do motor a chama**. Uma lista com pessoas de um cliente ativo entra numa campanha e recebe
cold e-mail normalmente.

**A entrega:** conferência automática nas **duas portas de entrada de leads** (criar campanha · adicionar leads)
+ uma **skill nova** (`/bloqueio`) para o time manter a lista, integrada com `clients`, com varredura de quem já
está matriculado.

| Bloco | Tarefas | O que é |
|---|---|---|
| A — Banco | T01–T08 | 6 migrações: rastro + motivo fechado, colunas de decisão no staging, 7 RPCs `ob_block_*`, e o filtro no `ob_import_enroll` |
| B — Plugin | T09–T16 | reference único, gotcha na base, passo de conferência nas 2 skills de entrada, skill + comando `/bloqueio`, aviso no gerador offline, versão 0.3.0 |
| C — Fecho | T17–T18 | teste end-to-end contra produção (campanha `paused`) + limpeza, e registro no `INDEX.md` do motor |

**Comece por `tarefas/bloqueio-empresas/README.md`** (índice, ordem de execução, dependências) e
**`_REGRAS-COMUNS.md`** (as regras que valem para todas). O PRD de origem está em
`C:\Users\karime-luby\.claude\plans\precisamos-fazer-um-ajuste-optimized-llama.md`.

### Duas diferenças deliberadas em relação ao PRD

1. **6 migrações em vez de 3** — o PRD agrupa em M1/M2/M3; aqui cada função tem migração própria, para caber num
   rollback. Conteúdo idêntico.
2. **Uma RPC a mais: `ob_block_reactivate_enrollments`** — o PRD manda o `undo` *listar* as matrículas paradas e
   perguntar se reativa, sem definir como reativar. Sem essa função, a skill rodaria `UPDATE` solto em produção.

### O limite que fica de pé depois de tudo pronto

**O motor não checa bloqueio no envio.** A checagem acontece na **entrada de leads** e ao **bloquear uma
empresa**. Quem já estava dentro antes só sai se alguém rodar a varredura. Fechar isso exigiria mexer no
`ob_tick` e ficou fora deste ciclo — não descreva o sistema como se ele bloqueasse no envio.

## Convenção para pacotes futuros

Uma entrega nova ganha `tarefas/<nome-da-entrega>/` com: `README.md` (índice + ordem + dependências),
`_REGRAS-COMUNS.md` (o que vale para todas) e um arquivo por tarefa `Tnn-<slug>.md` contendo **objetivo ·
contexto mínimo · passos · critérios de aceite (checkbox) · requisitos de segurança · rollback**. Tarefa que
precisa do PRD aberto do lado para ser executada não está pronta.

## Instalar / testar o plugin

```bash
claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"
```

Ou pelo marketplace local: `/plugin marketplace add C:/dev/Tasks/outbound_machine/plugins` e
`/plugin install outbound-campaigns`.

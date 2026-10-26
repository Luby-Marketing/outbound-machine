# CLAUDE.md — `plugins/`

Guia para o Claude Code trabalhar **dentro desta pasta**. O `CLAUDE.md` da raiz do repo continua valendo
(motor `ob_*`, projeto Supabase, guardrails de produção); este arquivo cobre o que é específico dos plugins e
do pacote de tarefas em andamento.

Idioma de trabalho: **pt-BR** — docs, skills e conversa com o usuário.

## O que existe aqui

> ⚠️ O manifesto do marketplace **não mora aqui** — ele fica em `.claude-plugin/marketplace.json` na **raiz do
> repositório**, porque é onde o Claude Code procura ao adicionar um marketplace por git. Ele aponta para
> `./plugins/outbound-campaigns`.

```
plugins/
├── outbound-campaigns/                 # o plugin que o time de marketing usa
│   ├── .claude-plugin/plugin.json      # versão 0.7.1 (o site da empresa na campanha de conexões; a 0.7.0 trouxe /gerar-campanha-conexoes)
│   ├── commands/                       # /campanha-nova · /campanha-leads · /campanha-status · /bloqueio ·
│   │                                   #   /engajamento · /cold-call · /gerar-campanha-conexoes
│   ├── skills/
│   │   ├── motor-outbound-base/        # skill-BASE + references (a fonte única de conhecimento)
│   │   ├── criar-campanha-outbound/
│   │   ├── adicionar-leads-campanha/
│   │   ├── status-campanha-outbound/
│   │   ├── bloqueio-empresas/          # mantém a lista de empresas que não devem ser prospectadas
│   │   ├── engajamento/                # rotina de engajamento no LinkedIn (curtir/reagir)
│   │   ├── lista-cold-call/            # lista de ligação do comercial (/cold-call)
│   │   └── campanha-conexoes/          # campanha a partir das conexões de 1º grau (/gerar-campanha-conexoes)
│   └── scripts/csv_to_ob_leads.py      # gerador offline (atalho de emergência; NÃO acessa o banco)
└── tarefas/                            # pacotes de trabalho documentados, um por entrega
    └── bloqueio-empresas/              # ✅ concluído em 28/08/2026 (T01–T18)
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

## Lista de bloqueio de empresas — ✅ **entregue em 28/08/2026**

O pacote `tarefas/bloqueio-empresas/` (T01–T18) está **concluído e mergeado**
([PR #1](https://github.com/Luby-Marketing/outbound-machine/pull/1)). A pasta fica como **registro**: cada
tarefa tem `**Status:**`, critérios marcados e rollback. Não há trabalho pendente ali.

**O problema que ele resolveu:** a Luby tem 54 empresas em `block_company` que não devem ser prospectadas,
`is_blocked()` existia — e **nenhuma parte do motor a chamava**. Uma lista com pessoas de um cliente ativo
entrava numa campanha e recebia cold e-mail normalmente.

**O que existe hoje:** 8 migrações e 7 RPCs `ob_block_*` no banco · conferência automática nas **duas portas de
entrada de leads** (`criar-campanha-outbound` Fase 5a · `adicionar-leads-campanha` passo 4a, sempre **antes do
`confirm`**) · a skill `bloqueio-empresas` + `/bloqueio` para o time manter a lista, integrada com `clients` e
com varredura de quem já está matriculado.

**A regra mora em um lugar só:** `skills/motor-outbound-base/references/bloqueio-empresas.md`. As três skills
que falam de bloqueio leem esse arquivo. ⛔ **Não reescreva a regra dentro de uma skill** — motivos, níveis de
casamento e receitas das RPCs saem de lá.

Onde mais está registrado: `v2/implementacoes/INDEX.md` (migrações, tabela das RPCs marcando quais escrevem em
produção) e o gotcha 6 da skill-base.

### Três armadilhas que custaram caro (não reaprenda)

1. ⛔ **Nunca use a coluna gerada `block_company.name_norm`.** Ela fica `NULL` sempre que a empresa tem domínio
   — **52 das 54 linhas**. Quem casar por ela faz o nível "provável" nunca casar e devolve zero **parecendo**
   que ninguém está bloqueado. Use `norm_name(company_name)` calculado na hora. ⚠️ A `is_blocked()` antiga tem
   exatamente esse defeito; segue sem chamador, não a use como atalho.
2. ⛔ **O trigger `trg_clients_sync_block` não preenche `atualizado_por`** — quem cadastra pelo caminho
   `clients` tem que carimbar o dono num `update` logo depois, senão a empresa entra na lista **sem dono**.
   O ramo de `UPDATE` também não mexe em `blocked`: `clients.is_active=false` **não desbloqueia**.
3. ⛔ **Nada de `coalesce(_dnc_origem, 'block_company')`.** Isso transforma "sem marcador" em "nosso", adota um
   opt-out alheio e o `ob_block_undo` o **liberaria** depois — violação de consentimento. O filtro é duplo:
   `_dnc_origem` **e** `_dnc_block_id`.

### O limite que ficou de pé

**O motor não checa bloqueio no envio.** A checagem acontece na **entrada de leads** e ao **bloquear uma
empresa**. Quem já estava dentro antes só sai se alguém rodar a varredura. Fechar isso exigiria mexer no
`ob_tick` e ficou fora daquele ciclo — não descreva o sistema como se ele bloqueasse no envio.

## Convenção para pacotes futuros

Uma entrega nova ganha `tarefas/<nome-da-entrega>/` com: `README.md` (índice + ordem + dependências),
`_REGRAS-COMUNS.md` (o que vale para todas) e um arquivo por tarefa `Tnn-<slug>.md` contendo **objetivo ·
contexto mínimo · passos · critérios de aceite (checkbox) · requisitos de segurança · rollback**. Tarefa que
precisa do PRD aberto do lado para ser executada não está pronta.

## Instalar / testar o plugin

```bash
claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"
```

Ou pelo marketplace — apontando para a **raiz do repositório**, não para esta pasta:
`/plugin marketplace add https://github.com/Luby-Marketing/outbound-machine` (ou o caminho de um clone local)
e `/plugin install outbound-campaigns`.

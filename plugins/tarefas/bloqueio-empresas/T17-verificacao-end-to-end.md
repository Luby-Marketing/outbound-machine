# T17 — Verificação end-to-end (contra produção) e limpeza

**Bloco:** C · **Depende de:** T01–T16 · **Bloqueia:** T18
**Não cria arquivo de código.** Entrega: um relato do resultado + banco limpo.

**Status:** ✅ **concluída em 2026-08-28** · 8/8 critérios · corrente inteira verificada contra produção · zero mensagens enviadas · banco limpo · **1 defeito encontrado e corrigido** (o trigger não preenche `atualizado_por`)

## Objetivo

Provar que a corrente inteira funciona — cruzamento, decisão, enroll filtrado, varredura, undo — e que o "zero
achados" é verdadeiro, não um join quebrado.

## Por que roda em produção

Não existe ambiente de teste. O teste **escreve** em produção, mas **nada envia**: a campanha de teste nasce e
morre `paused`, e `paused` é a trava real do motor (o tick só pula `paused/archived/completed`).

## Roteiro

1. **Campanha de teste `paused`**, e-mail, **1 toque**, nome com prefixo `[TESTE-BLOQUEIO]`. Anote o `id`.
2. **CSV de 5 contatos fictícios:**
   - 2 em `@sunwestbank.com` (domínio bloqueado → nível **certeza**);
   - 1 com `company = "Praxent Inc"` e e-mail em domínio **neutro** (força o nível **nome**);
   - 2 limpos.
   Nomes e e-mails inventados; **nenhuma pessoa real**.
3. `create-upload` → `PUT` do arquivo → `process` com `dry_run:true`.
4. **`ob_block_check_job` tem que acusar 2 empresas** — uma por `dominio`, uma por `nome`.
   ⚠️ Um `JOIN` errado devolve zero e **parece** "nenhum bloqueado". **O teste só passa se acusar de verdade.**
5. Decidir **"tirar só desta campanha"** numa e **"nunca contatar"** na outra (`ob_block_apply_decision`).
6. `confirm` → conferir:
   - `enrolled` = **2**;
   - os **3** bloqueados **não** têm matrícula;
   - `do_not_contact=true` + `_dnc_origem='block_company'` + `_dnc_block_id` **só** nos de "nunca contatar";
   - os de "tirar só desta campanha" **continuam sem** `do_not_contact`.
7. **`/bloqueio` → adicionar** uma empresa fictícia com `motivo='cliente'`:
   - a linha nasceu em **`clients`** e o **trigger** criou o bloqueio (`origem='clients'`, `client_id` preenchido);
   - `atualizado_por` preenchido com o nome informado.
8. Rodar a **varredura** (`ob_block_scan_enrollments`) na empresa fictícia; se houver matrícula de teste, parar
   com `ob_block_stop_enrollments` e conferir `error_reason='bloqueio:<id>'`.
9. **`/bloqueio` → remover**: `blocked=false`, pergunta do cliente ativo aconteceu, `ob_block_undo` desfez
   **só** o que o bloqueio marcou (confirme com um lead de opt-out fictício, marcado **sem** `_dnc_origem`, que
   tem que **continuar** `do_not_contact=true`).
10. Conferir que `/bloqueio` aparece no plugin e dispara a skill certa.

## Limpeza (obrigatória, mesma sessão)

Apagar, nesta ordem: matrículas da campanha de teste → a campanha de teste (e sequência/steps/registry) →
os 5 leads fictícios → a empresa fictícia (`block_company` e `clients`) → as linhas de `ob_import_jobs` e
`ob_import_staging` do teste → o arquivo do upload no storage.

## Critérios de aceite

- [x] Passo 4 acusou **2** empresas, com `match` `dominio` e `nome` — anotado no relato.
- [x] Passo 6: `enrolled = 2`, 3 sem matrícula, marcadores exatamente onde deviam estar.
- [x] Passo 7: bloqueio criado **pelo trigger**, não por insert duplo.
- [x] Passo 9: lead de opt-out fictício **continua** `do_not_contact=true` depois do undo.
- [x] Nenhuma mensagem foi enviada: `select count(*) from ob_activities where campaign_id='<teste>' and event_type like '%_sent'` → **0**.
- [x] Limpeza feita: `select` por `[TESTE-BLOQUEIO]` e pelos e-mails fictícios devolve **0** linhas em
      `ob_campaigns`, `ob_enrollments`, `ob_leads`, `block_company`, `clients`, `ob_import_jobs`, `ob_import_staging`.
- [x] As correções de dado reais (Praxent → `concorrente`, LoaNova → `empresa do grupo`) continuam de pé — foram
      feitas na **T01**, não repita aqui.
- [x] Relato final em português, dizendo o que passou **e o que não passou**.

## Requisitos de segurança

- ⛔ **A campanha de teste nasce `paused` e nunca é ativada.** Confirme `status='paused'` antes de cada `confirm`.
- ⛔ **Contatos fictícios.** Nenhum e-mail real, nem de colega, nem de cliente — o motor pode disparar se alguém
  ativar a campanha por engano.
- ⛔ **Não use a Talent Pool** nem nenhuma campanha real como cobaia. Nenhuma etapa toca campanha de produção.
- ⛔ **`ob_block_stop_enrollments` só em campanhas de teste** neste roteiro.
- ⛔ Não rode `ob_tick` com `dry_run=false` em nenhum momento.
- ⛔ Não acelere cron nenhum para "ver acontecer".
- A limpeza é parte do teste, não opcional: `DELETE` em produção, feito com `where` por id anotado, **um
  `select` antes de cada `delete`**, e autorização explícita do usuário.
- Se qualquer passo falhar no meio: **pare, deixe o estado como está e relate** — não improvise correção em
  produção.

## Rollback

Executar a limpeza. Se uma migração se mostrar errada, o rollback é o da tarefa correspondente (T01–T08).

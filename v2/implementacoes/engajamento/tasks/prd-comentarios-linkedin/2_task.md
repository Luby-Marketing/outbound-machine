# Tarefa 2.0: Esquema, tetos e funções base (inerte)

## Visão geral

Criar o armazenamento dos passos novos e as duas funções por onde todo o resto escreve:
- o ledger `ob_li_engagements`, o cache de triagem `ob_li_post_screenings` e o uso de cota `li_sender_engagement_usage`;
- os três tetos novos em `li_senders`;
- a chave `li_engagement_steps` em `ob_campaigns`, com o trigger que protege o RF-19 e o RF-38;
- `ob_li_reserve_engagement` e `ob_li_record_engagement`.

Nada chama essas peças ainda: a tarefa não muda o comportamento de nenhuma campanha.

O ledger é o que torna a feature auditável e é a lista de remoção manual do RF-41: toda visita, curtida e comentário
com lead, conta, horário, publicação e texto, e todo passo pulado com o motivo.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`supabase-postgres-best-practices`** — tabelas, índices únicos parciais, CHECKs, RLS e funções `security definer`.
- **`supabase`** — `apply_migration`, `execute_sql` e Security Advisor.
- **`outbound-campaigns:motor-outbound-base`** — `contrato-motor.md`, para as tabelas do motor que a tarefa toca.
</skills>

<requirements>
- **Modelo de dados** conforme `techspec.md` § "Modelos de dados": colunas, estados, famílias, CHECKs e as quatro vagas
  (índices únicos parciais).
- **FKs:** campanha, matrícula e passo `NO ACTION` (#2); lead `ON DELETE CASCADE` direto de `ob_leads` (#18); conta com FK
  para `li_senders`.
- **Limites e LGPD:** `post_id` obedece `urn:li:%` (#13); `comment_text` até 1250 caracteres; `payload` até 2 KB;
  `ob_li_post_screenings.summary` até 280; nenhum texto de post guardado.
- **Tetos em `li_senders`:** `daily_visit_cap` 30, `daily_step_like_cap` 15 e `daily_comment_cap` 8, com zero permitido
  (é a parada de emergência por conta). Nenhum teto, balde ou cota existente muda: `daily_invite_cap`,
  `daily_message_cap`, `daily_react_cap`, `action_tokens` e `read_tokens`.
- **Chave:** `ob_campaigns.li_engagement_steps boolean not null default false`. O trigger só deixa ligar em campanha
  `paused`, sem matrícula e com `content.language` em todo passo `linkedin_comment_post` (RF-19, RF-38).
- **`ob_li_reserve_engagement`** reserva cota e espaçamento numa operação atômica, no dia do fuso da conta (#54), como
  teto duro reservado no disparo e não contado depois (#67). Devolve só `ok | cap | spacing | inactive | not_found`.
- **Parâmetro em aberto:** a spec fixa o adiamento de `spacing` (+3 a 8 min), mas não o intervalo mínimo entre duas
  reservas da mesma ação na mesma conta. Fixar o valor com Karime Kumagai antes da migration e registrar como contrato.
  Sugestão de partida: 3 min, coerente com o adiamento.
- **`ob_li_record_engagement` é o único escritor do ledger** (#16), inclusive na criação da linha (`ready`, `skipped`,
  `discarded`, `queued`). Regras:
  - aceita só as transições válidas da máquina de estados da spec, e transição repetida é no-op;
  - nunca rebaixa `done`;
  - trunca o `payload` em vez de deixar o CHECK derrubar a escrita;
  - grava, na mesma transação, o evento em `ob_activities` (`li_profile_visited`, `li_post_liked`,
    `li_post_commented`, `li_comment_uncertain`, `li_engage_failed`);
  - as transições de resposta ficam para a 6.0.
- **`ob_activities`:** em 2026-09-14 só havia CHECK em `channel` (`email|linkedin|system`), então os eventos novos não
  pedem mudança de constraint. Reconferir no dia.
- **Blindagem** (#117): funções com `search_path` fixo e EXECUTE só para `service_role`; RLS ligado nas tabelas novas,
  no padrão do motor.
- **Nenhuma campanha** com a chave ligada ao fim da tarefa.
</requirements>

## Subtarefas

- [x] 2.1 Reler no banco as tabelas tocadas (`li_senders`, `ob_campaigns`, `ob_steps`, `ob_enrollments`,
  `ob_activities`) e listar as funções e views que leem `ob_activities`. *(Inventário na seção de evidência; virou
  contrato #130 e as asserções 42–44 da suíte 019.)*
- [x] 2.2 Fixar com Karime o intervalo mínimo de espaçamento por ação. *(Por ação: 3 / 5 / 15 min — contrato #127.)*
- [x] 2.3 Migration das três tabelas, com índices, CHECKs, FKs, RLS e grants. *(`ob_li_engagements_schema_v1`.)*
- [x] 2.4 Migration dos tetos em `li_senders`, da chave e do trigger. *(`ob_li_tetos_e_chave_v1`.)*
- [x] 2.5 Funções `ob_li_reserve_engagement` e `ob_li_record_engagement`. *(`ob_li_engagement_funcoes_v1`.)*
- [x] 2.6 Suíte de banco da tarefa e suíte de blindagem de catálogo das funções novas. *(017: 55/55 · 019: 44/44 ·
  020: 10/10.)*
- [x] 2.7 Snapshots, `INDEX.md` e contratos no `README.md`. *(Contratos #127 a #130.)*

## Detalhes de implementação

Ver `techspec.md` § "Modelos de dados", § "Principais interfaces" (assinaturas e a máquina de estados), § "Visão dos
componentes" e § "Abordagem de testes → Banco". Padrões a espelhar, sem copiar: `../../001_ob_eng_schema.sql`
(tabelas, RLS e CHECK), `../../005_ob_eng_record_action.sql` (escritor único, não rebaixar, truncar o payload),
`../../010_ob_eng_reserve_react.sql` (teto duro reservado no disparo) e `../../016_ob_eng_funcoes_blindagem.test.sql`
(guarda de catálogo).

## Critérios de sucesso

- A mesma conta não consegue curtir nem comentar duas vezes a mesma publicação, e a vaga de comentário continua ocupada
  em `uncertain` e `failed` (RF-26, RF-27).
- A reserva nunca passa do teto, nem com o ledger atrasado, e o dia vira no fuso da conta.
- O trigger recusa os três casos proibidos e aceita o válido.
- Apagar um lead apaga as linhas dele no ledger sem `23503`.
- Nenhum leitor de `ob_activities` passa a contar os eventos novos como envio ou resposta. A exceção prevista é a
  `ob_campaign_health`, que a 5.0 muda de propósito. Um leitor que conte errado vira ajuste nesta tarefa ou contrato.
- Produção inalterada: `ob_tick(true, …)` dá os mesmos contadores imediatamente antes e depois das migrations.

## Testes da tarefa

- [ ] **Testes unitários** (banco) — vagas por ação e por estado; cada CHECK conferido pelo nome da constraint;
  transições válidas, inválidas e repetidas; `done` nunca rebaixado; truncagem do `payload`; evento gravado na mesma
  transação; reserva com `ok`, `cap`, `spacing`, `inactive` e `not_found`, virada do dia no fuso da conta e ledger
  atrasado; os três casos recusados pelo trigger e o aceito; cascata ao apagar lead; RLS e grants.
- [ ] **Testes de integração** — inventário dos leitores de `ob_activities`; paridade do dry-run do `ob_tick` antes e
  depois; suíte de blindagem de catálogo (funções novas com `search_path` fixo e sem EXECUTE para `anon` e
  `authenticated`, com canário em `pg_temp`, como na 016); Security Advisor sem apontamento novo.
- [ ] **Testes E2E** — não se aplica.

## Arquivos relevantes

- `techspec.md` § "Modelos de dados", § "Principais interfaces" e § "Abordagem de testes".
- `../../001_ob_eng_schema.sql` e `../../001_ob_eng_schema.test.sql` — padrão de schema e de suíte.
- `../../005_ob_eng_record_action.sql` — escritor único do ledger no v1.
- `../../010_ob_eng_reserve_react.sql` e `../../010_ob_eng_reserve_react.test.sql` — teto duro.
- `../../016_ob_eng_funcoes_blindagem.test.sql` — guarda de catálogo.
- `../../../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` — tabelas do motor.
- **Criados:** `../../017_ob_li_engagements_schema.sql` + `.test.sql` · `../../018_ob_li_tetos_e_chave.sql` ·
  `../../019_ob_li_engagement_funcoes.sql` + `.test.sql` · `../../020_ob_li_funcoes_blindagem.test.sql`.

---

## Resultado (2026-09-16)

**Status: concluída e INERTE.** Nenhuma peça nova é chamada pelo motor, nenhuma campanha mudou, e a chave
`li_engagement_steps` está `false` em todas — inclusive nas que estão no ar.

### Migrations aplicadas em `pbvjsixlqnuzcnqahbxu`

| Migration | Espelho | O que fez |
|---|---|---|
| `ob_li_engagements_schema_v1` | `017_ob_li_engagements_schema.sql` | `ob_li_engagements` (ledger, 4 vagas, 11 CHECKs), `ob_li_post_screenings`, `li_sender_engagement_usage`; RLS, revoke de `anon`, `team_read` |
| `ob_li_tetos_e_chave_v1` | `018_ob_li_tetos_e_chave.sql` | **Duas tabelas vivas:** `li_senders` += os 3 tetos; `ob_campaigns` += `li_engagement_steps` + o trigger |
| `ob_li_engagement_funcoes_v1` | `019_ob_li_engagement_funcoes.sql` | `ob_li_reserve_engagement`, `ob_li_record_engagement` |
| `ob_li_campaign_key_guard_espelho_do_snapshot` | idem | Só comentários — ver "Espelho honesto" abaixo |

### Decisões desta tarefa

1. **Espaçamento por ação, não um valor único** (2.2, contrato #127): visita 3 min, curtida 5 min, comentário 15 min.
   A spec sugeria 3 min para tudo; a Karime escolheu diferenciar. O teto sozinho permitiria os 8 comentários do dia em
   24 minutos.
2. **Dois CHECKs além da spec** (`acted_account`, `acted_post`, contrato #129). A spec pedia completude só em `done`.
   Mas as vagas são índices únicos em colunas que aceitam `NULL`, e `NULL` não colide com `NULL`: uma linha `queued` de
   comentário sem conta ou sem `post_id` escaparia da vaga em silêncio. Sem esses dois CHECKs, o RF-27 falharia
   justamente no caso em que alguém esqueceu de preencher.
3. **Rebaixar `done` é no-op, não exceção.** Transição inválida levanta erro (falha silenciosa esconde bug), mas
   `failed` depois de `done` é corrida real entre o `reconcile` e um timeout tardio. Levantar erro ali transformaria
   uma corrida benigna em incidente.
4. **Chave desconhecida no patch levanta erro.** `jsonb_populate_record` ignoraria em silêncio, e um `comment_txt`
   digitado errado viraria comentário publicado com o ledger sem o texto.
5. **O trigger escuta só `li_engagement_steps`, não `status`** (contrato #128): não pôr função nova no caminho de
   escrita da parada de emergência do motor.
6. **`020` cobre a família `ob_li_*` inteira, não só as funções novas.** Conferido antes: as 5 pré-existentes já
   estavam blindadas, então o escopo por prefixo é de graça — e a função que a 4.0/5.0/6.0 criarem já nasce dentro da
   guarda.

### Suítes (rodadas do arquivo salvo, depois da última edição — #90/#110)

| Suíte | Placar |
|---|---|
| `017_ob_li_engagements_schema.test.sql` (esquema, vagas, CHECKs, tetos, chave) | **55/55** |
| `019_ob_li_engagement_funcoes.test.sql` (reserva, escritor único, leitores) | **44/44** |
| `020_ob_li_funcoes_blindagem.test.sql` (catálogo `ob_li_*`) | **10/10** |

**Três defeitos que as suítes pegaram, todos em teste e não em produção:**
- `ob_sequences.version` só aceita `A`/`B` — a spec não dizia, o banco venceu.
- A asserção do CHECK `verdict` violava **dois** CHECKs no mesmo INSERT e lia o vizinho. É o #109 em ação: 23514 sozinho
  não prova nada, e a asserção precisou ser isolada.
- A asserção do `external_id` usava `limit 1` numa campanha com mais de um comentário concluído, e leu o do fixture
  anterior. Agora é amarrada ao `engagement_id`.

### Produção inalterada

- **Paridade do `ob_tick`:** `ob_tick(true, 50, false)` às 01:38 e às 02:12 UTC, antes e depois de todas as migrations
  — contadores **idênticos** (`processed 50`, `out_of_window 50`, resto zero).
- **Sem resíduo:** as três tabelas novas vazias; zero conta, mercado, campanha ou lead sintético; zero evento novo em
  `ob_activities`; zero campanha com a chave ligada; nenhuma conta real fora dos tetos padrão; `react_reserved_*` do v1
  intocado.
- **Security Advisor:** zero apontamento citando qualquer objeto da 2.0 (o projeto tem apontamentos antigos de outros
  subsistemas, nenhum novo).
- **RF-44 reconferido no dia:** zero passos `linkedin_visit`/`react_post`/`comment_post`/`reply_comment` em qualquer
  sequência do banco.

### Espelho honesto — uma divergência achada e corrigida

O corpo de `ob_li_campaign_key_guard` aplicado em `ob_li_tetos_e_chave_v1` saiu **sem dois comentários inline** que o
arquivo `018` tem: mesma lógica, md5 diferente. Conferido por md5 do corpo (`prosrc` × bloco `$fn$` do arquivo) nas três
funções; as outras duas batiam exatamente. Reaplicado o corpo do arquivo e reconferido: os três md5 agora batem, e o
trigger seguiu recusando os três casos proibidos e aceitando o válido depois do `replace`. **Um md5 diferente é
exatamente o que faz alguém duvidar do arquivo meses depois.**

### Resposta ao review (`2_task_review.md`), aplicada em 2026-09-16

Veredito: **MUDANÇAS SOLICITADAS** — 1 crítico, 6 major, 12 minor. O revisor confirmou por hash que os três placares
vieram do byte salvo, que os corpos de função batem com os arquivos e que "produção inalterada" e "sem resíduo" se
sustentam. O que faltava eram **garantias**, e as três moravam no `ob_li_record_engagement`. Migration
`ob_li_review_2_0`; os arquivos `017` e `019` já refletem o estado final.

| # | Achado | O que foi feito |
|---|---|---|
| **C1** | `action`, `unipile_account_id` e `post_id` estão no **predicado** das vagas e eram patcháveis. Um comentário `queued` que virasse `like` saía do índice único sem nada ser apagado, e um segundo comentário no mesmo post entrava — **o RF-27 furava** | Regra de imutabilidade: `action`, campanha, matrícula, passo e lead nunca mudam; conta e publicação só podem ser **definidas a partir de `null`**. Reenviar o mesmo valor passa. Asserções 45–48 da suíte 019 |
| **M1** | `queued`/`in_flight` → `discarded`/`skipped` liberava a vaga do comentário justamente nos estados em que ninguém sabe se o POST saiu | Para **comentário**, `discarded`/`skipped` só valem antes da reserva. Visita e curtida seguem podendo. Asserção 49 |
| **M2** | O no-op de transição repetida descartava o patch **em silêncio**, e com isso a 6.0 não teria caminho para gravar `watch_until` numa linha `done` | O no-op devolve `patch_ignorado`, e a função documenta que a 6.0 precisa de **transição própria** — repetir `done` com patch não grava nada. Asserção 50 |
| **M4** | As três recusas do trigger eram provadas só pelo `22023`: passariam com a recusa errada (#109 de novo, agora em exceção de plpgsql) | Helper `_t17_falha_msg`; as asserções 46/47/48 conferem o **texto** de cada recusa |
| **M5** | Desligar a chave é porta de mão única depois que os leads entram | Registrado no contrato #128, com a conclusão: **desligar nunca é a ferramenta de parada** |
| **M6** | RF-35 sem CHECK: `skipped`/`discarded` sem família nem motivo passavam | CHECK `ob_li_engagements_descarte_motivo_check`. Asserção 56 |
| minor | `uncertain` livre para visita/curtida geraria `li_comment_uncertain` e abriria o alerta de comentário da 8.0 | `uncertain` só existe para comentário. Asserção 50 |
| minor | "11 CHECKs" (são 14), `ob_lead_history_v` omitida no comentário do código, contagem de asserções no cabeçalho | Corrigidos |

**M3 fica como decisão, não como correção.** `failed` é terminal, queima a vaga do comentário **e** alimenta o alerta
`li_engage_error`. Se a 4.0 registrar um 429 ou um erro de conta como `failed`, o post fica queimado para sempre — mas
a techspec diz "falha da conta: **adia**". Quem decide onde fica essa fronteira é a Karime, **junto com a regra do 422
de `type` desconhecido** que já ficou pendente da 1.0 (#125). As duas decisões são da 4.0 e ficam listadas abaixo.

**Placares depois das correções, rodados do arquivo salvo:** `017` **56/56** · `019` **50/50** · `020` **10/10**.
`ob_tick(true, 50, false)` continua idêntico (02:53 UTC), ledger/uso/triagens vazios, zero campanha com a chave.

### O que fica em aberto para as tarefas seguintes

- **A guarda de idioma em tempo de execução é da 5.0** (`li_engage:sem_idioma`). O trigger cobre o instante de ligar a
  chave; passo de comentário criado **depois** disso não volta a passar por ele (contrato #128).
- **As transições de resposta ao comentário são da 6.0.** `ob_li_record_engagement` recusa `lead_replied_at`,
  `reply_comment_id`, `reply_notified_at` e `comment_gone_at` com mensagem própria até lá.
- **A `ob_campaign_health` hoje NÃO conta os eventos novos como envio**, e a 5.0 muda isso de propósito. A asserção 43
  da suíte 019 prova o estado de hoje, e vai precisar ser invertida junto com a mudança.
- ~~Duas decisões para a Karime antes da 4.0~~ — **decididas em 2026-09-16**, decisões 4 e 5 de `tasks.md`:
  1. **422 de `type` desconhecido** → "conta recusou": volta para a fila, trava a ação na conta no dia, alerta na
     primeira ocorrência, no máximo 2 tentativas no mesmo post.
  2. **`failed` × "adia"** → pela origem do erro: problema do post é `failed` (a vaga queima sem custo); problema da
     conta é `requeue` com trava do dia e desistência em 3 dias úteis; "não se sabe" é `uncertain`. O M3 fica resolvido
     pela classificação, sem mudar a função da 2.0.

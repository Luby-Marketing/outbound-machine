# Review: Task 9.0 - Piloto do RF-34, E2E byte a byte e go-live

**Revisor**: AI Code Reviewer
**Data**: 2026-10-20 (UTC; noite de 19/10 em Brasília)
**Arquivo da task**: 09_task.md
**Status**: MUDANÇAS SOLICITADAS (a prova do RF-21 está aprovada; o que volta é o fechamento: status, LGPD, rascunhos e publicação)

## Resumo

A 9.0 rodou o piloto do RF-34 na rede da Karime até a campanha pausada e provou o RF-21 em duas partes:

- **parte 1, sem envio:** o `gen-li-copy` publicado gerou o texto dos 4 do piloto sobre rascunhos de teste;
- **parte 2, com envio:** um toque real foi para um colega interno que consentiu, e voltou com resposta e parada pelo
  parar-ao-responder.

Por decisão da dona, a campanha do piloto nunca foi ativada e está arquivada. A tarefa também mediu as metas, purgou o
Storage, escreveu o procedimento de esquecer a pessoa e ajustou as suítes `004`/`005`/`030`.

Conferi tudo contra o banco (só leitura) e contra os arquivos, não contra o texto do registro.

**O núcleo se sustenta:**

- **8/8 toques** da parte 1 têm `md5(body_text)` igual à aprovação.
- Achei uma referência **congelada e independente**, que o registro não usou: o carimbo da revisão 2 em
  `ob_cx_review_marks`. Os 8 toques batem com ela também.
- O envio do Wagner fecha do rascunho até a parada pelo parar-ao-responder.
- `notify=false` está no `lookup` **publicado**.
- O freio (CX-77) e a correção do `connection_sent_at` (CX-78) batem com os corpos vivos.
- Os números do `PILOTO-conexoes.md` batem com o banco, com quatro imprecisões menores (m3).
- As 14 suítes SQL e as 7 Node têm o md5 do disco igual ao do banco, e eu mesmo rodei de novo as 7 Node.

**O que não fecha:**

1. **RF-31 foi conferido numa fonte que a `/campanha-status` não lê** (M1). A skill real, numa campanha só de
   mensagem, mostra "0 convites · 0 aceites · 1 resposta" e nenhuma mensagem enviada. O CX-78 ficou só no README:
   seis textos do plugin e o `CLAUDE.md` da raiz continuam dizendo que a verdade do LinkedIn é `connection_sent_at`.
2. **`LGPD-esquecer-pessoa.sql` está errado contra o esquema** (M2):
   - usa uma chave que falha em 53/53 links não-ASCII copiados do navegador;
   - afirma uma FK que não existe e por isso apaga o livro de custo;
   - esquece `ob_cx_enrich_requests.key`, onde está o identificador de 811 pessoas;
   - anuncia "ESQUECIDA" mesmo quando não achou ninguém.
3. **Uma única troca de status separa 4 pessoas reais de uma mensagem** (M3). As 4 matrículas da campanha arquivada
   estão `active`, com `next_run_at` vencido e o texto já `copy_ready`. Basta um `UPDATE … status='active'` fora do
   `ob_cx_activate` para o tick enviar.
4. **"Branch commitada e PR aberto" não é verdade** (M4). Não há PR, a branch não está no `origin`, e nenhum arquivo
   da 9.0 está commitado.

### Reconferido no banco (só leitura, 20/10 00:37–01:10 UTC)

**Rodada `e57624d3`:** está em `campanha_pausada`, com `cut_score` 25, `copy_toques` 2 e `copy_char_limit` 600, e
aponta para a campanha `0ef9752f`.

**Campanhas:**

| Campanha | Status | Criada | Mudou de status |
|---|---|---|---|
| `0ef9752f` (piloto) | `archived` | 00:23:25 | arquivada às 00:26:28 |
| `b967938c` (Wagner) | `active` | 19/10 13:29:35 | ativada às 13:43:59 |

**A conta do piloto:** `active`, `daily_message_cap = 40`. Saiu **1** mensagem por ela desde 16/10, a do Wagner.

**Corpos lidos, com o md5:**

| Objeto | Versão / md5 |
|---|---|
| `ob_tick` | `c2445bab260ced0b2e0de57fb0df615c` (53.370 caracteres), linhas 553–808 |
| `gen-li-copy` | v38, `8690d224…` |
| `unipile-push` | v34, `f905551b…` |
| `ob_cx_activate` | `64208812…` |

Também li `ob_campaign_funnel`, `ob_cx_cost_daily`, `ob_campaign_health` e as FKs e CHECKs de `ob_cx_*`.

**Logs (`query_logs`):**

- `[ARQUIVO md5]` e `PLACAR` de 16/10, das 17:15 às 17:59 UTC.
- A primeira passada que falhou: `004` às 17:19 com `FALHOU 13 … copy_params_required_check`, `005` às 17:20, `009`
  e `010` às 17:25, e `030` às 17:39 com `FALHOU 24 … 388 funcoes`.
- As 8 chamadas ao `gen-li-copy`: `function_edge_logs`, de 00:24:46 a 00:25:11, todas `POST | 200`.

## Conferência numérica do `PILOTO-conexoes.md`

| Afirmação | Banco | Situação |
|---|---|---|
| 811 itens; 662 seguem; 119 `sem_empresa`, 30 `empresa_bloqueada` (com o Wagner); 2 `em_campanha`; limite 32 | evento `triagem_concluida`: `total 811, aprovados 662, por_motivo {sem_empresa 119, empresa_bloqueada 30}, marcados 2, limites {leads_opt_out_sem_linkedin 32}`; o `wagnerprofile` é `suprimido/empresa_bloqueada` | ✅. **A data está errada:** o evento é de **16/10 19:15:20 UTC**, com autor "Karime (sim no chat, 16/10/2026)", e não de "19/10 ~13:15" (m3) |
| Nota: 1.352 chamadas, US$ 1,27, de 13:17 a 13:46 | `ob_cx_ai_calls` score: 1.352 chamadas, 662 itens, `sum(cost_usd) 1.270000`, de 13:18:18 a 13:46:30 | ✅ |
| 461 com nota, mínimo 2, máximo 40, média 10,8; 201 `nota_sem_lastro` | 461 / 2 / 40 / 10,8; 201 | ✅ |
| A barreira reprovou "~60%" | 891 reprovadas em 1.352 = **65,9%** (`juiz_sem_lastro` 533, `mais_de_uma_frase` 307, `termo_sem_lastro` 42, outros 9) | ⚠️ arredondado para baixo (m3) |
| "35 lotes" | 136 eventos `pontuacao_lote` | ⚠️ a unidade não está dita (m3) |
| Corte simulado: 40 → 4 · 35 → 7 · 30 → 9 · 25 → 25 · 20 → 54 · 15 → 124; no 70, ninguém | idêntico, e 70 → 0 | ✅ |
| Revisão 1: 5 iguais, 20 removidas, 20% | `revisao1_aplicada` às 18:33:51: `iguais 5, removidas 20, aprovadas_sem_ajuste_pct 20` | ✅ |
| Copy: 4 de 5 com texto, 1 `copy_sem_lastro`, US$ 0,10 | 9 chamadas; 4 `ok` e 5 reprovadas (4 `empresa_de_outro_perfil` em 2 itens, 1 `juiz_sem_lastro`); US$ 0,0987 | ✅ |
| Revisão 2: 4 iguais, 0 reescritas, maior texto 409, limite sugerido 450 | `revisao2_aplicada` às 00:11:05, com esses números | ✅ |
| Campanha: 4 matrículas, 0 vetados, limites 409/450 e 226/249 | `campanha_construida`: `matriculados 4`, `fora_na_carga` todo 0, `msg_char_limit [450,249]` | ✅ |
| Total US$ 6,54; Apify US$ 5,17 (5,13 nesta leitura) | `ob_cx_cost_daily`: 6,5409 = 3,2440 + 1,9282 + 1,2700 + 0,0987; Apify 5,1722 (menos 0,0401 da 3.0 = 5,1321) | ✅ |
| Rede lida em "~26 min" | 17:01:53 (reserva) → 17:27:03 (colheita das empresas) = **25 min 10 s** | ✅ |
| As 53 chaves não-ASCII casaram; `nao_pedidos = 0` | `harvest_stats`: 500/500, 306/306, 477/478, `nao_pedidos 0`; 53 identificadores não-ASCII em `ob_cx_profiles` | ✅ |
| 170 eventos; 807 descartes, 0 sem motivo | 170; 811 − 4 = 807, todos com `motivo` | ✅ |
| Wagner: rascunho ≤ 13:47, texto ≤ 13:49, enviado 13:52:09, respondeu 13:59:59 | `li_outbox` criado 13:44:00, `generated_at` 13:48:04, `sent_at` 13:52:09.072, `li_outbox.replied_at` 13:59:57, matrícula `replied` 13:59:59.778, `enrollment_stopped_reply`; `md5(body_text)` `029a0bf6…`, igual ao `c_txt` do arquivo (recalculado do disco) | ✅ |
| 9.3: 8 × 200 às 00:25; 8/8 md5; `llm_model` nulo; `char_count` igual ao tamanho; nenhum `sent` | os logs e as linhas confirmam | ✅ |
| Funil: `enrollment_stopped_reply` 87, `reply_received_no_stop` 37; `email_replied`/`li_message_replied` não existem | 87 / 37 / 0 / 0 | ✅ |
| Crons de 16/10 entre 17:00 e 17:31 | `ob_cx_enrich_poll` às 17:17 e 17:27 `succeeded`; 16 `ob_tick_linkedin` em minuto par | ✅ |
| Storage sem planilha | nenhum objeto `lead-imports/conexoes/`; os 4 `ob_cx_sheet_files` da rodada com `purged_at` | ✅ |
| `ob_cx_*` sem payload cru | `experience` só com `{cargo, empresa, empresa_slug, inicio, fim}`; `education` só com `{area, grau, instituicao, periodo}`; `ob_cx_voices.source` só com contadores; nenhum identificador da rede em `ob_cx_events.data` (0/170), em `import_result` (0/4) nem em `harvest_stats` (0/5) | ✅ |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `conexoes/PILOTO-conexoes.md` | ⚠️ Problemas | M1, M3, M4, m3, m4, m5 |
| `conexoes/PILOTO-parte2-wagner.sql` | ✅ OK | 0 |
| `conexoes/LGPD-esquecer-pessoa.sql` | ⚠️ Problemas | M2 |
| `conexoes/004_ob_cx_schema.test.sql` | ⚠️ Problemas | m2 |
| `conexoes/005_ob_offers_luby_rounds.test.sql` | ✅ OK | 0 |
| `conexoes/030_ob_cx_build_campaign.test.sql` | ⚠️ Problemas | m1 |
| `conexoes/README.md` (CX-77…80, dívidas) | ⚠️ Problemas | M1, M3, m7 |
| `conexoes/CLAUDE.md` · `v2/implementacoes/INDEX.md` | ✅ OK | 0 (herdam M4 e m7 só pelo que repetem) |
| `09_task.md` | ⚠️ Problemas | M1, M4, m5 |
| `tasks.md` | ⚠️ Problemas | m6 |
| Estado no banco deixado pela tarefa (rascunhos e matrículas da campanha arquivada) | ⚠️ Problemas | M3 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

- Nenhuma mensagem saiu para prospect: só **1** envio na conta desde 16/10, o do Wagner.
- O teto não subiu.
- Nenhum objeto vivo do motor mudou. Excluídas as 7 funções das outras frentes, as 385 funções fora de `ob_cx_*` dão
  hoje o md5 congelado `8d7f72d5db88a6903e3a7c96e1d1bed6`.
- A prova byte a byte não passa por motivo errado (ver os destaques).

### 🟡 Problemas Major

**M1. RF-31 foi conferido em `ob_campaign_funnel`, que a `/campanha-status` não lê. A skill real não mostra mensagem
enviada numa campanha de conexões, e o CX-78 não chegou a quem lê a regra**

Evidência:

- `PILOTO-conexoes.md:257` e `09_task.md:127-128` chamam `ob_campaign_funnel` de "fonte do status". Mas
  `status-campanha-outbound/SKILL.md:41-58` coleta de outras fontes:
  - `ob_enrollments` por status;
  - `li_outbox` com `count(connection_sent_at) convites, count(connection_accepted_at) aceites, count(replied_at) respostas`;
  - `email_outbox`.

  A view nunca é consultada.
- Rodei a consulta da skill (`SKILL.md:45`) nas duas campanhas:

  | Campanha | Convites | Aceites | Respostas | `msg1_sent_at` |
  |---|---|---|---|---|
  | `b967938c` | 0 | 0 | 1 | 1 |
  | `0ef9752f` | 0 | 0 | 0 | 0 |

  O relatório do Wagner sairia como "0 convites enviados · 0 aceitaram · 1 respondeu", e a mensagem que saiu não
  aparece. Numa campanha de conexões **só há mensagem**, porque a pessoa já é de 1º grau. Ou seja, depois do go-live
  a `/campanha-status` nunca mostraria quantas mensagens saíram.
- O próprio CX-78 (`README.md:378`) diz que a verdade do envio de mensagem é `li_outbox_steps.sent_at`. Mesmo assim,
  a regra antiga continua em seis textos do plugin que vai ser publicado e no `CLAUDE.md` da raiz:
  - `status-campanha-outbound/SKILL.md:23` e `:45`;
  - `motor-outbound-base/SKILL.md:56` (gotcha 5);
  - `motor-outbound-base/references/contrato-motor.md:214`;
  - `commands/campanha-status.md:7`;
  - `como-falar-com-usuario.md:26`;
  - `CLAUDE.md` da raiz, linha 96: "LinkedIn send truth is `li_outbox.connection_sent_at`".
- `ob_cx_status` também não conta envio. A linha 172 conta **linhas** de `li_outbox`, ou seja, rascunhos.

**O que fazer:**

- Na `status-campanha-outbound`, acrescentar a contagem de mensagens. Por exemplo:

  ```sql
  SELECT count(*) FILTER (WHERE s.action IN ('message','inmail') AND s.sent_at IS NOT NULL) AS messages_sent,
         count(DISTINCT o.id) FILTER (WHERE o.msg1_sent_at IS NOT NULL) AS people_messaged
  FROM public.li_outbox o JOIN public.li_outbox_steps s ON s.outbox_id = o.id
  WHERE o.ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id = '<CAMP>');
  ```

  O exemplo do relatório ganha a linha "N mensagens enviadas", e a taxa de resposta passa a ter um denominador.
- Reescrever a regra nos seis textos do plugin e no `CLAUDE.md` da raiz: convite → `connection_sent_at`; mensagem
  ou InMail → `li_outbox_steps.sent_at`.
- Trocar a linha de RF-31 do `PILOTO` e da `09_task.md` pelo resultado da **consulta da skill**, não da view.
  Consertar `ob_campaign_funnel` continua sendo dívida do motor.

**M2. `LGPD-esquecer-pessoa.sql` não está correto contra o esquema real**

Evidência, sem executar o arquivo:

- **(a) A chave canônica está errada.**
  - O arquivo diz usar "a mesma chave canônica que a listagem e o enriquecimento usam" (`:40-41`), mas chama
    `ob_cx_norm_identifier`, que só faz `lower(btrim)` e valida a forma.
  - A forma canônica gravada na rede é `ob_cx_ident_canon`: `lower(normalize(ob_cx_url_decode(…), NFC))`. Via URL, é
    `ob_cx_linkedin_ident`, que aplica a canônica ao segmento `/in/…`.
  - Os 811 identificadores de `ob_cx_network`, `ob_cx_profiles` e `ob_cx_round_items` estão decodificados: 53 não-ASCII
    e 0 com `%`.
  - Montei, para os 53 não-ASCII, o link percent-encoded, que é o que o navegador copia (`/in/jo%C3%A3o-…/`):

    | Caminho | Achou |
    |---|---|
    | expressão do arquivo | **0/53** |
    | `ob_cx_linkedin_ident(url)` | **53/53** |
    | o mesmo link já decodificado | 53/53 |

  - O link `/in/ACoA…` (o `member_id`, a mesma armadilha do M2 da 8.0) também não casa com nada.
- **(b) A FK foi descrita errada, e o arquivo apaga o livro de custo.**
  - O cabeçalho (`:15`) diz `ob_cx_ai_calls (item_id, NO ACTION) — TEM de sair antes do item`. Em `pg_constraint` está
    `ob_cx_ai_calls_item_id_fkey … REFERENCES ob_cx_round_items(id) ON DELETE SET NULL`, desde a `018:53-54`.
  - As linhas não têm dado de pessoa: há uma CHECK em `motivo ~ '^[a-z0-9_]+$'` e `resultado` aceita só três valores.
  - Mesmo assim o `delete from ob_cx_ai_calls` (`:52`) roda. Como `ob_cx_cost_daily` soma `ob_cx_ai_calls`
    (`union all … from ob_cx_ai_calls a`), esquecer uma pessoa reduz o custo histórico da rodada. A view passa a
    divergir de `ob_cx_rounds.spent_usd` e de toda conta já relatada (como os US$ 6,54 desta).
- **(c) Falta uma tabela com o identificador da pessoa.**
  - `ob_cx_enrich_requests (run_id, round_id, kind, key, status)` não está no inventário.
  - Na rodada `e57624d3`, **811 de 1.294** linhas têm `key` igual ao `public_identifier` de uma pessoa da rede.
  - Depois de "esquecer", o slug, que em geral é o próprio nome, continua lá.
- **(d) A confirmação sai mesmo sem ninguém achado.** Com `c_aplicar = true`, o arquivo levanta `ESQUECIDA …` (`:65`)
  ainda que todas as contagens sejam 0. Junto com (a), esquecer uma pessoa de nome acentuado produz um registro de
  conformidade falso.

**O que fazer:**

```sql
v_key := coalesce(public.ob_cx_linkedin_ident(c_person), public.ob_cx_ident_canon(c_person));
if v_key like 'acoa%' then
  select n.public_identifier into v_key from public.ob_cx_network n where lower(n.member_id) = v_key limit 1;
end if;
-- ob_cx_ai_calls: nothing to do - the FK is ON DELETE SET NULL and the rows hold no personal data
delete from public.ob_cx_enrich_requests where kind = 'profile' and key = v_key;
...
if v_items + v_profile + v_network + v_requests = 0 then
  raise exception 'person_not_found: %', v_key;
end if;
```

Depois, corrigir o cabeçalho (FK e inventário) e a linha da dívida no `README.md:410`.

**M3. Na campanha arquivada, uma troca de status separa 4 pessoas reais de uma mensagem: as matrículas estão `active`,
com `next_run_at` vencido, e o texto já está pronto**

Evidência:

- **As 4 matrículas de `0ef9752f`:**
  - `status = 'active'`, `next_run_at = 2026-10-20 00:23:25` (já passou);
  - `next_step_id` aponta para o 1º toque;
  - `active_li_outbox_id` nulo (o `ob_tick:577` acha o rascunho por `ob_enrollment_id`).
- **Os rascunhos:** os 4 `li_outbox` estão `li_queued` com `network_distance` nulo, e as 8 linhas de passo estão
  `copy_ready`, com o texto.
- **O que o tick faria se a campanha voltasse para `active` dentro da janela:**
  1. `lookup` e adia 3 min (`:606-611`);
  2. no passo `sort_order 0`, `copy_ready` com corpo **pula a geração** (`:776`);
  3. confere a cota (`:788`): 40 livres;
  4. envia (`:804`).

  Seriam cerca de 5 minutos até a 1ª mensagem. O 2º toque já está gerado e sairia sem regeneração depois do `wait`.
- **O que ainda segura:**
  - o `ob_cx_activate` recusa com `campanha_nao_pausada` (`:52`), e, se a campanha voltar a `paused`, com `ja_tem_envio`
    (`:73-80`);
  - o caminho genérico (`sql-receitas §7`, `UPDATE … 'active'`) não passa por nenhum dos dois;
  - o `§9` proíbe esse caminho, mas a proibição é texto.
- A decisão da dona (19/10) foi **nenhuma mensagem às pessoas do piloto**. Arquivar foi decisão dela. Já as matrículas
  `active` com o texto pronto são efeito da fixture da 9.3. A dívida do `README.md:406` justifica manter os rascunhos
  ("apagar é `DELETE`"), mas neutralizar **não** exige `DELETE`, e os rascunhos (a prova) ficam intactos.

**O que fazer** (é escrita no banco, então precisa do "sim" da dona):

```sql
update public.ob_enrollments
   set status = 'expired', error_at = now(), error_reason = 'pilot_archived_no_send', next_run_at = null
 where campaign_id = '0ef9752f-977f-4c99-bed9-4487fa249cd6' and status = 'active';
```

Mais um evento em `ob_activities`, e a decisão já pendente de abortar a rodada `e57624d3`. Abortar a rodada sozinho
**não** para as matrículas.

**M4. A 9.7 diz "Branch commitada e PR aberto", mas não há PR, a branch não está no `origin` e nada da 9.0 foi
commitado**

Evidência (`git` e `gh`, 20/10):

- **PRs:** `gh pr list --state all` vai até o #15 (`feat/cold-call-setor-funcionarios`, MERGED).
  `gh pr list --head feat/conexoes-plugin-0.7.0 --state all` devolve `[]`, e a busca "conexoes" só acha #12 e #15.
- **A branch:** `git ls-remote --heads origin` não tem `feat/conexoes-plugin-0.7.0`, e `git branch -vv` mostra a branch
  sem upstream.
- **Os commits:** `git log main..HEAD` tem só o `a36ca2f`, que é a 8.0. Os 8 arquivos da tarefa estão `M` e os 3 novos
  (`PILOTO-conexoes.md`, `PILOTO-parte2-wagner.sql`, `LGPD-esquecer-pessoa.sql`) estão `??`.
  `git log --all -- …/PILOTO-conexoes.md` não devolve nada.
- **Onde aparece:** `09_task.md:131`, a lista "Pendências da dona" (`:143`) e o `tasks.md` atribuem à dona o "merge do
  PR", mas esse PR ainda não existe.
- **O risco:** publicar a 0.7.0 a partir do `a36ca2f` leva para `main` as suítes `004`/`005`/`030` na versão que
  **falha** (md5 `5fc4a12b…`, `812f457d…` e `ef25b564…`, os mesmos do HEAD que falharam às 17:19–17:39) e deixa o
  registro do piloto fora do repositório.

**O que fazer:** commitar na branch **só** os 11 arquivos da tarefa (sem `.claude/launch.json`,
`v2/ANALISE-comparativa-lemlist.md` nem a conferência do cold-call), fazer push da branch e abrir o PR. Até aí vai o
agente, como no precedente registrado: "eu levo até o PR verde e paro". O merge fica com a dona. Depois, corrigir a
9.7 para o estado real.

### 🟢 Problemas Minor

**m1. A exclusão por nome na `030` já quebrou.** Às 00:26:47 UTC de 20/10 entrou a migration `li_enriquecimento`, com
`li__pendentes_ia`, `li__uso_hoje`, `li__proximos_perfis` e `li__proximas_empresas`.

| Excluídas pela suíte | Funções | md5 |
|---|---|---|
| as 3 da 9.0 | **389** | `ea6dd2c7…` (a `030`/24 cai) |
| as 7 (essas 3 + as 4 novas) | 385 | `8d7f72d5…` (o congelado) |

Isto responde à pergunta da review. A exclusão **não enfraquece** a prova:

- o `exists` logo abaixo não tem a exclusão: continua varrendo todas as funções fora de `ob_cx_*` em busca de chamadas
  às funções da feature;
- as 385 restantes seguem com o md5 congelado.

Só que ela não dura nem um dia. **Fazer:** adotar o padrão que a `035`/16 adotou no review da 8.0, que confere o md5
dos corpos que a 7.0 lê e prova que ninguém fora da feature chama as funções novas, em vez do md5 de todas as funções.

**m2. A `004`, caso 14, primeiro insert, ainda não isola a CHECK** (`004:215-219`). A linha `campanha_pausada` com voz,
sem `campaign_id` e **sem** `copy_toques`/`copy_char_limit`, viola duas CHECK:

- `campaign_required` (a que o caso testa);
- `copy_params_required` (a da 6.0).

O caso passa só porque `ob_cx_rounds_campaign_required_check` vem antes na ordem de nome. O título diz "(com voz, para
isolar)", e o `PILOTO` diz "cada caso volta a isolar a CHECK que testa". Isso vale para o 13 e para o segundo insert do
14, não para este. **Fazer:** acrescentar `copy_toques = 2, copy_char_limit = 600` também ao primeiro insert. Os
ajustes da `005` e do caso 19 só recolocam a fixture no esquema atual, sem mudar o que provam.

**m3. Imprecisões no registro.** Nenhuma muda conclusão:

- **Triagem:** foi em 16/10 19:15:20 UTC (`PILOTO:157` diz "19/10 ~13:15").
- **Reprovação:** foi de 65,9%, não "~60%" (`:158`, `:280`).
- **"35 lotes":** frente a 136 eventos `pontuacao_lote`, a unidade não está dita.
- **Recusa do `ob_cx_activate`:** com a campanha arquivada é `campanha_nao_pausada`, não `ja_tem_envio` (`:229`,
  `README:406`).
- **O rascunho hoje:** `li_outbox` dos 4 está com `prompt_version = cxe57624d3_t2` e `first_message` com o texto do
  **2º** toque, porque o `gen-li-copy` espelha o último passo gerado no `li_outbox`
  (`update({...mirror, prompt_version: version, language, …})`). A `:223` descreve o insert, não o estado atual. Vale
  uma linha, porque quem auditar vai estranhar.

**m4. A fixture da 9.3 não está no repositório.**

- A 9.4 tem o seu SQL (`PILOTO-parte2-wagner.sql`); a 9.3 não tem: nem o insert, nem a "trava", nem a consulta de
  comparação.
- O `024_ob_cx_e2e.test.sql`, "criado (proposta)" na lista de arquivos da tarefa, não foi criado, e não há ressalva
  escrita.

Reconstruí a fixture pelo banco e ela confere (ver os destaques). Mas "cada número tem a consulta que o produziu" não
vale para a tabela da 9.3. **Fazer:** salvar `PILOTO-parte1-gerador.sql` com o insert e a consulta de comparação, ou
registrar que o `024` não será criado e por quê.

**m5. O `PILOTO` não tem seções 9.7 e 9.8**, embora a `:150` diga "ver 9.7". Também não registra "onde o dado da rede
mora e por quanto tempo", ao contrário do que diz a `09_task.md:134`. O cabeçalho do `LGPD-esquecer-pessoa.sql` e o
CX-39 cobrem parte. Faltam no inventário:

- `ob_cx_enrich_requests.key` (M2);
- `li_outbox_steps.prompt_inputs.lead`: o `gen-li-copy` grava o lead inteiro, com nome, cargo, URL e as `variables`
  com os textos, nos 8 passos dos rascunhos;
- `li_outbox.reply_text` do Wagner;
- o dataset da Apify, que a própria Apify retém.

**m6. A "Matriz metas → onde se medem" do `tasks.md` não foi atualizada.** A coluna "Situação" ainda diz "alcançável" e
"em risco: o tempo nunca foi medido". Os números medidos estão só no `PILOTO`. **Fazer:** uma coluna "Medido na 9.0".

**m7. O registro da outra frente ficou velho no mesmo dia.**

- O `PILOTO:80` diz `li-first-connections` v1, mas hoje é a **v5**.
- Às 00:28 UTC entrou a edge **`li-connections-enrich`** v1 com a migration `li_enriquecimento`: um segundo pipeline de
  enriquecimento da mesma rede, que é uma segunda cópia para fins de LGPD.

Fora do escopo da 9.0, mas cabe uma linha no README, como a 8.0 fez com a `li_first_connections`.

**Observação (não é achado):** o "não colidiu com o `ob_tick`" foi provado por minuto de cron. A lição do `CLAUDE.md`
da raiz é que o pg_net drena em rajada, então minuto diferente não prova tráfego separado. Aqui o resultado vale por
outro motivo: o `ob_cx_enrich_poll` fala com a Apify e o tick fala com a Unipile e o `gen-li-copy`, então não há limite
por segundo compartilhado. Vale escrever assim.

## ✅ Destaques Positivos

- **A prova da parte 1 não passa por motivo errado. Conferi três referências:**
  - `ob_cx_round_items.copy_md5`: é derivada de `copy` por CHECK (`ob_cx_round_items_copy_md5_check`, `copy_md5 =
    ob_cx_copy_md5(copy)`). Não é um retrato congelado, mas o `gen-li-copy` nunca lê `ob_cx_round_items`, então é
    independente da geração.
  - `ob_leads.variables` → template `{cxe57624d3_tN}` (`mode = 'template'` nos dois `prompt_configs`): a substituição
    de verdade. Um placeholder não trocado daria md5 diferente.
  - **`ob_cx_review_marks` da revisão 2:** `antes` e `depois` são o md5 de cada toque na ida e na volta da planilha,
    criados às 00:11:05 e nunca atualizados. É uma referência **congelada**, que o registro não usou.

  Resultado: **8/8 com as três**. Recomendo citar o carimbo no CX-79.
- **A fixture replica o `INSERT` do tick no que a prova mede.**
  - `li_outbox` = `ob_tick:583-590`: `person_id = people_id` (nulo), URL igual ao `trim` do lead (4/4), conta da
    matrícula, `campaign_id` nulo, `language` igual ao `content.language`, `li_queued`, `current_step 1`.
  - `li_outbox_steps` = `:778-780`: `step_no = sort_order`, `action = 'message'`, `prompt_version` do toque,
    `pending`.

  As divergências não tocam no texto:
  - o `UPDATE … active_li_outbox_id` (`:591`) ficou de fora;
  - o 2º passo foi criado e gerado antes da hora;
  - não houve `lookup`. O `gen-li-copy` em modo template não usa `prompt_inputs.person`.
- **CX-77 e CX-78 estão certos no corpo vivo.**
  - O tick cria o rascunho (`:583`), faz o `lookup` (`:606`), gera (`:776-784`) e **só então** lê `messages_left` (`:788`).
  - O `unipile-push` v34 grava `connection_sent_at` só no `invite` e envia `body.text ?? step.body_text ??
    row.first_message`.
  - O `lookup` publicado vai com `&notify=false`.
- **Os placares estão provados pelo byte, inclusive as tentativas.** As 14 suítes têm `[ARQUIVO md5]` igual ao
  `tr -d '\r' | md5sum` do disco. A primeira passada de `004`/`005`/`030` tem o md5 do HEAD e a falha registrada.
  Rodei de novo as 7 suítes Node (32, 37, 36, 23, 32, 11 e 24 casos), todas verdes, e os 7 runners de mutantes
  (15, 35, 45, 28, 52, 14 e 27 mutantes), todos pegos, com o mesmo md5 do registro.
- **O texto não passou pela conversa.** O `gen-li-copy` foi chamado com `curl -o /dev/null`, e a auditoria de
  `net._http_response` foi feita só pela forma. Nesta review também não li nenhum texto: comparei só md5 e tamanhos.
- **A parte 2 está completa e honesta.**
  - O consentimento está na descrição da campanha.
  - O md5 é conferido **antes** do insert, e o arquivo reproduz o md5 a partir do disco.
  - A cadeia está provada até o parar-ao-responder.
  - O limite está declarado: não há leitura do lado do LinkedIn.
- **As ressalvas das metas são boas.**
  - A meta de resposta não é mensurável, com o n mínimo calculado (n = 100 → 12–28%).
  - Os 20% da revisão 1 vêm de um corte escolhido para chegar a 5.
  - O relógio de parede não foi medido.
  - A calibração da nota (máximo 40, nada passaria no corte 70) foi achada e virou dívida, com o corte simulado.
- **Dois defeitos do motor foram achados e registrados sem mexer em objeto vivo:** `ob_campaign_funnel` nunca conta
  resposta, e o `gen-li-copy` não confere segredo.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL: comentários com motivo; `LGPD` simula por padrão) | ⚠️ (M2) |
| Contrato do motor (nada vivo tocado; teto não subiu; nenhum envio a prospect) | ✅ |
| Verdade de envio (CX-78) aplicada onde a regra é lida | ❌ (M1) |
| LGPD (purga, nada cru em `ob_cx_*`, procedimento de esquecer) | ⚠️ (M2, m5) |
| Segurança operacional (decisão "nenhuma mensagem ao piloto" sustentada no banco) | ⚠️ (M3) |
| Docs × banco | ⚠️ (M4, m3, m5, m7) |
| Testes (suítes do arquivo com md5, E2E auditável) | ⚠️ (m1, m2, m4) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério / requisito da `09_task.md` | Situação |
|---|---|
| Os textos idênticos por md5, nas duas partes | ✅ 8/8 e 1/1, com referência congelada (destaques) |
| Campanha `paused` até o "sim"; primeiro envio real só depois, na janela | ✅ no Wagner (10:52 em Brasília, segunda); o piloto nunca foi ativado (decisão da dona) |
| Zero mensagem a quem pediu para parar; 1º grau com `notify=false` | ✅ (sem caso real exercitado, como o registro já diz) |
| Custo < US$ 15 e tempo de ponta a ponta registrados | ✅ US$ 6,54; ⚠️ só o tempo de máquina, com ressalva escrita |
| `/campanha-status` mostra a campanha como qualquer outra | ❌ conferido na fonte errada; a skill real não mostra mensagem (M1) |
| Plugin 0.7.0 publicado e carregando numa sessão nova | ❌ e **sem ressalva correta**: não há PR (M4) |
| Piloto **pela skill** | ⚠️ pelas receitas e blocos da skill da branch, executados à mão, porque o plugin instalado é o 0.3.0. Está declarado, mas a skill carregada como produto não foi exercitada |
| Sonda apagada | ✅ `ob-probe-conexoes`; `ob-cx-probe-apify` v2 ainda publicada (gesto da dona, registrado) |
| Nenhuma planilha nem payload cru no Storage | ✅ |
| Registrar onde o dado mora e por quanto tempo | ⚠️ parcial e fora do lugar dito (m5) |
| Procedimento de esquecer | ❌ escrito, mas incorreto (M2) |
| Rerrodar as suítes 1.0–8.0 do arquivo com md5 | ✅; a `030` já não reproduz (m1); `004…apagamento` pendente (registrado) |
| `024_ob_cx_e2e.test.sql` (proposto) | ❌ não criado, sem ressalva (m4) |

## Recomendações

1. **M3 antes de qualquer outra coisa**, com o "sim" da dona: tirar as 4 matrículas do piloto de `active` e decidir o
   aborto da rodada. Uma mudança de status não pode estar a um `UPDATE` de enviar o que ela decidiu não enviar.
2. **M4:** commitar só os 11 arquivos da tarefa, fazer push e abrir o PR, deixando o merge para a dona. Corrigir a 9.7
   e as "Pendências da dona".
3. **M1, antes do merge da 0.7.0:** a `status-campanha-outbound` passa a contar mensagens por
   `li_outbox_steps.sent_at`, e a regra do CX-78 vai para os seis textos do plugin e para o `CLAUDE.md` da raiz.
   Depois, refazer a conferência do RF-31 pela consulta da skill.
4. **M2:** chave por `ob_cx_linkedin_ident`/`ob_cx_ident_canon`, resolvendo `member_id`; não apagar `ob_cx_ai_calls`;
   incluir `ob_cx_enrich_requests`; recusar quando não achar a pessoa. Corrigir o cabeçalho.
5. **m1/m2:** `030`/24 no padrão da `035`/16, e o primeiro insert do caso 14 da `004` isolado. Rodar as duas de novo no
   envelope com md5.
6. **m3–m7:** datas e números do `PILOTO`, SQL da 9.3 no repositório (ou ressalva do `024`), seções 9.7/9.8 com o
   inventário de LGPD, a matriz de metas e o registro da outra frente.

## Veredito

**MUDANÇAS SOLICITADAS.** A prova que justifica a feature está de pé e eu a confirmei com uma referência mais forte que
a do registro:

- os 8 textos gerados pelo `gen-li-copy` publicado são idênticos ao que voltou da planilha;
- o único envio real chegou com o md5 aprovado e foi parado pelo parar-ao-responder;
- nada saiu para prospect e nenhum objeto vivo mudou.

O que volta é o **fechamento**, em quatro pontos:

- a campanha arquivada guarda 4 envios prontos atrás de uma única troca de status (M3);
- o estado de publicação descrito não existe (M4);
- a skill de status, que a 0.7.0 vai publicar, não enxerga as mensagens desta feature (M1);
- o procedimento de esquecer a pessoa falharia em silêncio justamente nos nomes acentuados e apagaria o livro de
  custo (M2).

M3 e M4 são de execução rápida. M1 tem de entrar **antes** do merge da 0.7.0.

## Tratamento (20/10/2026)

Cada achado conferido antes de agir; nenhum aceito só pelo texto do review.

| Achado | O que foi feito | Prova |
|---|---|---|
| **M3** campanha arquivada a uma troca de status de enviar | com o **"sim" da dona** (20/10): as 4 matrículas → `expired`, `next_run_at` nulo, `error_reason` com o motivo; trava no SQL (aborta se não forem exatamente 4 `active` ou se houver toque `sent`). Junto, também com o "sim" dela: rodada `e57624d3` **abortada** (evento `rodada_abortada`) e a campanha-teste do Wagner **arquivada** | leitura depois: 4 `expired` + 1 `replied`, as duas campanhas `archived`, fase `abortada` |
| **M4** sem PR | os arquivos da 9.0 commitados na branch, push e PR aberto (o merge segue da dona) | ver o relato final |
| **M1** `/campanha-status` não mostra mensagem | consulta da skill de status passou a contar **mensagens por `li_outbox_steps.sent_at`**; corrigidos `status-campanha-outbound/SKILL.md` (nota + consulta + exemplo), `motor-outbound-base/SKILL.md` (gotcha 5), `contrato-motor.md` (gotcha 5), `como-falar-com-usuario.md` (nova linha "mensagens enviadas"), `commands/campanha-status.md` e o `CLAUDE.md` da raiz (linha 96). Os dois `connection_sent_at` que sobraram estão nas listas de "nunca diga" | a consulta nova na campanha do Wagner: **0 convites, 1 mensagem, 1 resposta**; nenhuma suíte trava esses textos (grep) |
| **M2** `LGPD-esquecer-pessoa.sql` errado contra o esquema | v2: chave `ob_cx_linkedin_ident` (a do resto da feature), `/in/ACoA…` resolvido por `ob_cx_network.member_id`, `ob_cx_enrich_requests` (`kind='profile'`, `key`) incluída, `ob_cx_ai_calls` **não** é mais apagada (FK é `SET NULL`), `pessoa_nao_encontrada` quando nada casa; cabeçalho corrigido | link percent-encoded das 53 não-ASCII: `ob_cx_linkedin_ident` **53/53**, a v1 0/53; `/in/<member_id>` resolve **811/811**; `key` = identificador nas 53. A parte que apaga segue sem execução (SQL Editor) |
| **m1** `030` quebrou de novo com a frente vizinha | caso 24 no padrão da `035`/16: os 10 corpos por md5 + "ninguém fora de `ob_cx_*` chama as novas"; o md5 de **todas** as funções saiu | `030` **30/30**, md5 `426f7312…` (banco = disco, `query_logs` 01:35) |
| **m2** caso 14 da `004` só passava pela ordem dos nomes | o 1º insert ganhou `copy_toques`/`copy_char_limit`: só a campanha falta | `004` **38/38**, md5 `4156f1b4…` (01:31) |
| **m3** imprecisões no `PILOTO` | triagem em **16/10 19:15:20**; barreira **65,9%** (891/1.352); 35 chamadas à edge × 136 eventos de lote; recusa atual do `ob_cx_activate` = `campanha_nao_pausada`; leitura **25 min 10 s** | `ob_cx_events` |
| **m4** fixture da 9.3 fora do repo; `024_ob_cx_e2e` | [`PILOTO-parte1-fixture.sql`](../../PILOTO-parte1-fixture.sql) com o SQL, a chamada e a comparação, e as 4 diferenças em relação ao tick; a `024` **não foi criada**, com a razão escrita no `PILOTO` § 9.3 (o E2E é pago e em conta viva) | — |
| **m5** `PILOTO` sem 9.7/9.8 e sem inventário | seções 9.7 e 9.8 e a tabela "onde o dado mora, e por quanto tempo", com `ob_cx_enrich_requests`, `li_outbox_steps.prompt_inputs.lead` e `li_outbox.reply_text` (o motor guarda o texto da resposta — conferido) | — |
| **m6** matriz de metas do `tasks.md` | atualizada com os números medidos e as ressalvas | — |
| **m7** a frente vizinha avançou | linha no `README.md` (`li-first-connections` v5, `li-connections-enrich`, `li_enriquecimento`) | — |

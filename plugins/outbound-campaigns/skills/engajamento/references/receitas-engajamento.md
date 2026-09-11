# Receitas da rotina de engajamento (bastidor)

Tudo via `execute_sql` no projeto `pbvjsixlqnuzcnqahbxu` (nearsmart). Troque os `<...>`.
**Leituras e simulações podem rodar à vontade. Nada que escreve roda sem o "sim" do usuário.**

> **Regra dura:** a API deste subsistema são as funções `ob_eng_*`. **Nunca** dê `INSERT`/`UPDATE`/`DELETE`
> à mão em `ob_eng_routines`, `ob_eng_accounts`, `ob_eng_targets` ou `ob_eng_actions` — isso pula validação,
> supressão, redistribuição e registro de eventos. Se uma função recusar, a recusa é a resposta certa: traduza
> o motivo e ofereça a saída, não contorne.

> **Todas elas seguem o mesmo par:** `p_dry_run => true` simula e **não escreve**; `false` aplica.
> O retorno é sempre um JSON — use `jsonb_pretty(...)` para ler.

---

## §0 — Pré-flight: contas de LinkedIn e janela

```sql
-- Contas que podem reagir hoje (nome, mercado, cota de reação PRÓPRIA, separada da de convite)
SELECT s.display_name, s.unipile_account_id, s.market, s.active,
       coalesce(s.daily_react_cap, 80)                       AS reacoes_por_dia,
       (s.read_tokens IS NULL)                               AS nunca_semeada,
       mc.business_tz, mc.hour_start, mc.hour_end, mc.days_mon_fri
FROM public.li_senders s
LEFT JOIN public.li_market_config mc ON mc.market = lower(s.market)
ORDER BY s.active DESC, s.market, s.display_name;
```

Como apresentar: **nome · mercado · quantas reações por dia · horário em que aquele perfil age**. Nunca
mostre `unipile_account_id` — é o identificador interno, e o usuário escolhe pelo nome.

- `active = false` → **conta desconectada**: não reage. Bloco `CONTA-INDISPONIVEL`.
- `nunca_semeada = true` → a conta nunca varreu publicação nenhuma; ela **não vai varrer sozinha**. Trate como
  indisponível e diga que o perfil precisa ser preparado por quem cuida das contas.
- ⚠️ **A janela e o fuso são da CONTA**, nunca do público da rotina. É daqui que sai o `AVISO-MERCADO`.

---

## §1 — Alvo por campanha existente

Use o **picker canônico de `sql-receitas.md §0b`** (o mesmo de `adicionar-leads-campanha` e
`status-campanha-outbound`) — não escreva outro. O usuário escolhe **pelo nome**; você guarda o id para
passar em `p_source_campaign_id` na criação (`§3`).

Entram **todas** as pessoas da campanha, independentemente de terem terminado a sequência: quem não respondeu
continua sendo bom alvo de aquecimento. Quem pediu para parar / já respondeu é barrado na carga (`§4`).

---

## §2 — Alvo por planilha (CSV) — rotina independente (RF-02/RF-03)

⛔ **Nunca leia o CSV para o seu contexto, nunca gere `INSERT` linha a linha.** A ingestão é server-side, pelo
endpoint `ob-ingest-leads` — siga `motor-outbound-base/references/ingestao-leads-endpoint.md`.

**A diferença desta skill:** aqui **não há campanha para matricular**. Chame `create-upload` com
`campaign_id: null` e `channels: "linkedin"`:

```bash
curl -s -X POST "$FN" -H "x-ob-secret: $SECRET" -H "Content-Type: application/json" \
  -d '{"action":"create-upload","campaign_id":null,"channels":"linkedin","batch_label":"<lote>","filename":"leads.csv"}'
```

Depois: PUT do arquivo na `upload_url` → `process` com `dry_run:true`. O `process` já **cadastra as pessoas
novas**; como não há campanha, ele **não matricula ninguém** (`enroll_preview_*` vem vazio, e isso é o
esperado — não relate como erro). Relate em português: quantas válidas, quantas rejeitadas e por quê, quantas
já existiam na base. **Não chame `confirm`** — nesta skill quem coloca as pessoas na rotina é a carga (`§4`).

`channels: "linkedin"` faz o endpoint rejeitar quem não tem LinkedIn, que é exatamente o requisito da rotina.

⛔ **Como o `confirm` não roda, o CSV cru fica no Storage — apague-o você.** É o `confirm` que remove o
arquivo depois de matricular; sem ele, a planilha com nome, e-mail, empresa e LinkedIn de todo mundo fica lá
indefinidamente. Assim que o `process` devolver os contadores, chame:

```bash
curl -s -X POST "$FN" -H "x-ob-secret: $SECRET" -H "Content-Type: application/json" \
  -d "{\"action\":\"cleanup\",\"job_id\":\"$JOB\"}"
```

Os contadores e as linhas do lote continuam no banco (`ob_import_jobs`/`ob_import_staging`) — some só o
arquivo. Isso é **LGPD**, não higiene: guardar o mínimo é regra do projeto.

**Do lote para a carga, sem CSV passando por você.** Os ids saem por um `join` server-side — é o mesmo
critério do motor (`ob_import_enroll`), e o array nunca entra na conversa:

```sql
-- Quantas pessoas do lote existem no cadastro (para relatar antes de carregar)
SELECT count(DISTINCT o.id) AS pessoas_do_lote
FROM public.ob_import_staging s
JOIN public.ob_leads o ON (
     (s.email_norm IS NOT NULL AND s.email_norm <> '' AND lower(o.email) = s.email_norm)
  OR (s.li_norm    IS NOT NULL AND s.li_norm    <> '' AND o.linkedin_url = s.li_norm))
WHERE s.job_id = '<JOB_ID>' AND s.is_valid
  AND coalesce(s.block_decision,'') NOT IN ('excluir_campanha','nunca_contatar');
```

E a carga usa **a mesma subconsulta como argumento** (`§4`, forma B).

---

## §3 — Criar a rotina (nasce parada) — `ob_eng_create_routine`

```sql
SELECT jsonb_pretty(public.ob_eng_create_routine(
  p_name                 => '<nome da rotina>',
  p_market               => '<us|br>',              -- só rótulo: a janela vem da CONTA
  p_reaction_type        => 'linkedin_like',        -- ver tabela de reações abaixo
  p_duration_days        => 7,
  p_accounts             => ARRAY['<account_id>','<account_id>'],
  p_max_per_lead         => 3,
  p_max_per_lead_per_day => 1,
  p_screen_enabled       => true,                   -- filtro de conteúdo por IA
  p_backfill_recent      => 1,                      -- publicações já existentes no início (só do ano corrente)
  p_source_campaign_id   => '<uuid da campanha>'::uuid,  -- ou NULL (rotina independente)
  p_created_by           => '<nome da PESSOA responsável>',
  p_dry_run              => true));
```

| O usuário diz | `p_reaction_type` |
|---|---|
| Curtir 👍 (default) | `linkedin_like` |
| Parabenizar 👏 | `linkedin_celebrate` |
| Apoiar 🤝 | `linkedin_support` |
| Amei ❤️ | `linkedin_love` |
| Interessante 💡 | `linkedin_insightful` |
| Divertido 😄 | `linkedin_funny` |

**A rotina nasce sempre `paused` — não existe parâmetro para criar ativa.** Isso é de propósito: ativar é o
gesto que começa a produzir reações públicas e permanentes, e tem de vir depois do resumo (`§5`).

Recusas (`ok:false` + `motivo`) e o que dizer: `nome_duplicado` (já existe uma rotina viva com esse nome —
peça outro) · `nome_vazio` · `sem_conta` / `conta_inexistente` (escolha um perfil da lista do `§0`) ·
`mercado_invalido` (não há horário configurado para esse mercado — quem cuida das contas precisa
configurar) · `reacao_invalida` · `duracao_invalida` · `teto_invalido` (o máximo por dia não pode passar do
máximo total) · `backfill_invalido` · `campanha_inexistente`.

O aviso `contas_de_outro_mercado` no retorno é o gatilho do bloco `AVISO-MERCADO`.

Guarde o `routine_id`. Relate: criada e **parada**, ainda não faz nada.

---

## §4 — Colocar as pessoas na rotina — `ob_eng_load_targets`

⚠️ **O segundo argumento tem três significados diferentes. Trocá-los carrega a lista errada:**

| Valor | Significa |
|---|---|
| `NULL::uuid[]` | **todas as pessoas da campanha de origem** da rotina |
| uma lista de ids | exatamente essas pessoas (lote de CSV, seleção) |
| `'{}'::uuid[]` | **nenhuma pessoa nova** — só redistribuir quem ficou órfão |

```sql
-- (A) alvo = a campanha de origem
SELECT jsonb_pretty(public.ob_eng_load_targets('<ROTINA>'::uuid, NULL::uuid[], true));

-- (B) alvo = o lote de CSV do §2 (os ids nunca passam pela conversa)
SELECT jsonb_pretty(public.ob_eng_load_targets(
  '<ROTINA>'::uuid,
  (SELECT coalesce(array_agg(DISTINCT o.id), '{}')
     FROM public.ob_import_staging s
     JOIN public.ob_leads o ON (
          (s.email_norm IS NOT NULL AND s.email_norm <> '' AND lower(o.email) = s.email_norm)
       OR (s.li_norm    IS NOT NULL AND s.li_norm    <> '' AND o.linkedin_url = s.li_norm))
    WHERE s.job_id = '<JOB_ID>' AND s.is_valid
      AND coalesce(s.block_decision,'') NOT IN ('excluir_campanha','nunca_contatar')),
  true));
```

O que ler no retorno para montar o bloco `RESUMO-CARGA`:

| Campo | Vira, em português |
|---|---|
| `entrada` / `criados` / `ja_no_alvo` | quantas vieram · quantas entram agora · quantas já estavam |
| `suprimidos_total` + `suprimidos.*` | quantas ficaram de fora, por motivo |
| `empresas_bloqueadas` | as empresas, com quantas pessoas cada uma |
| `distribuicao[]` | como as pessoas ficaram divididas entre os perfis (`nesta_rotina`) |
| `contas_fora[]` | perfil escolhido que não vai reagir, com motivo |
| `com_bounce` | informativo — **essas pessoas entram** (e-mail que voltou não impede curtir) |
| `redistribuidos` | pessoas que trocaram de perfil (só depois de remover um perfil) |
| `lead_inexistente` | ids que não existem no cadastro. Se for > 0, **diga**: sem ele as contas não fecham (`entrada` ≠ `criados` + `ja_no_alvo` + `suprimidos_total`) e o usuário vê pessoas sumirem sem motivo |

`suprimidos.empresa_bloqueada` · `opt_out` · `ja_respondeu` · `sem_linkedin` · `duplicado_pessoa` são
**incondicionais** (RF-09): não existe "mandar mesmo assim". A supressão é reconferida antes de cada reação.

Recusas: `rotina_encerrada` (a rotina acabou e não aceita pessoas novas: ofereça **criar outra rotina** no
`§3` — o nome de uma encerrada pode ser reusado — ou estender a duração no `§8` e, depois, voltar ao `§5` e
mostrar o `RESUMO-ATIVACAO` inteiro antes de pedir o "sim"; a resposta sobre os dias **não** é o sim) ·
`sem_conta_disponivel` · `sem_origem`
(nem campanha nem lista — volte à Fase 1). Se o id não existir, a chamada **falha com erro** em vez de
devolver motivo: é sinal de que você pegou a rotina errada — volte ao picker do `§9`.

⚠️ **`rotina_no_ar_dispara_no_proximo_ciclo`** nos `avisos` significa que a rotina **já está no ar**: as
pessoas novas **começam a receber em minutos**, sem etapa de revisão. É o mesmo cuidado de "adicionar leads
numa campanha ativa" — **avise e peça confirmação explícita antes de aplicar**.

---

## §5 — Resumo de segurança e ativação — `ob_eng_activate`

```sql
SELECT jsonb_pretty(public.ob_eng_activate('<ROTINA>'::uuid, true));   -- simula: é o resumo do RF-16
SELECT jsonb_pretty(public.ob_eng_activate('<ROTINA>'::uuid, false));  -- SÓ depois do "sim"
```

O `resumo` da simulação é o conteúdo do bloco `RESUMO-ATIVACAO`: `alvos_ativos`, `contas[]` (com
`daily_react_cap` e `market`), `contas_fora[]`, `reacao`, `duracao_dias`, `starts_at`, `ends_at`,
`mercado_rotina`, `triagem_ia`, `max_por_lead`, `max_por_lead_por_dia` e **`aviso_irreversibilidade`** —
esta última é **obrigatória** na mensagem, não é opcional nem resumível.

⚠️ **O horário NÃO vem no resumo — e não é o da rotina.** O `resumo` não traz fuso nem faixa de horas, e o
`configuracao.janela`/`configuracao.fuso` que a criação devolve é o do **mercado da ROTINA**, que é um
rótulo: quem manda é o mercado de **cada conta** (contratos #21/#54). Para a linha "Horário" do bloco, leia
`li_market_config` pelo `market` de cada item de `resumo.contas[]` (consulta do `§0`) e mostre **por perfil**.
Uma rotina `br` operada por conta `us` reage no horário de Nova York — escrever "São Paulo" ali é mentir
sobre quando o ato público acontece, no caso exato em que o `AVISO-MERCADO` foi criado.

`capacidade.alvos_alcancaveis_estimado` é o **alcance realista** (teto diário × dias úteis de cada conta).
O aviso `capacidade_menor_que_alvos` significa: a rotina **não alcança todo mundo** no prazo — diga o número
e ofereça mais dias ou mais perfis.

Recusas → bloco `RECUSAS`: `sem_conta_disponivel` (veja `contas_fora[]`) · `sem_alvo` (faltou a carga do
`§4` — **ou**, se `alvos_no_teto` > 0, todo mundo já recebeu o máximo: ofereça subir o máximo por pessoa no
`§8` ou criar outra rotina; a carga **não** traz essas pessoas de volta) · `duracao_vencida` (o prazo já passou — ofereça aumentar a duração no `§8`; depois, **volte a este
`§5`**: simule de novo e mostre o `RESUMO-ATIVACAO` inteiro antes de pedir o "sim").

⛔ **Resolver uma recusa não é o "sim".** A resposta sobre os dias, o perfil ou a carga responde àquela
pergunta — não autoriza colocar no ar. Toda volta à ativação passa pelo resumo inteiro e por um "sim" próprio.

---

## §6 — Status (RF-14) — `ob_eng_status`

```sql
SELECT jsonb_pretty(public.ob_eng_status('<ROTINA>'::uuid));                       -- lista completa
SELECT jsonb_pretty(public.ob_eng_status('<ROTINA>'::uuid, '<LEAD>'::uuid));       -- uma pessoa só
```

Os quatro blocos saem de: `progresso` · `volume` · `detalhe_por_lead[]` · `saude`.

- **`detalhe_por_lead[].publicacoes[]`** (com `post_url`, `reagiu_em`, `conta` e **`conta_nome`**) **é a
  lista de remoção manual** — é ela que responde ao pedido de desfazer. Só aparecem pessoas que
  **receberam** reação; quem não recebeu está em `progresso.leads_sem_reacao`.
  ⛔ **O "perfil que curtiu" é o `conta_nome` de DENTRO da publicação**, que vem do registro. O do lead
  (`conta_atribuida_nome`) é o perfil **atribuído hoje** — depois de trocar contas na rotina, as pessoas são
  redivididas e ele deixa de ser quem curtiu. Imprimir o do lead manda o usuário descurtir pelo perfil
  errado, e só quem curtiu consegue descurtir. Nunca mostre o `conta` cru (é o id interno).
- `detalhe_truncado = true` → **diga que a lista está cortada**; nunca corte em silêncio.
- `remocao_manual.sem_url_no_ledger > 0` → o endereço de algumas publicações foi deduzido; avise quem cuida do
  motor (é sinal de defeito), mas **não** alarme o usuário.
- `saude.contas[]` traduz "por que está parada": `pode_agir_agora` · `janela_horaria_aberta` ·
  `sem_balde_de_leitura` · `left_today`. Bloco `POR-QUE-PARADA`.
- `saude.falhas_24h` é o número honesto de histórico; `reacoes_com_falha_agora` é a foto do momento.
  Se relatar falha, use o primeiro.

---

## §7 — Parar (RF-10) — `ob_eng_stop`

```sql
SELECT jsonb_pretty(public.ob_eng_stop('<ROTINA>'::uuid, true,  'pausar'));    -- simula (default: pausar)
SELECT jsonb_pretty(public.ob_eng_stop('<ROTINA>'::uuid, false, 'pausar'));    -- pausa (reversível)
SELECT jsonb_pretty(public.ob_eng_stop('<ROTINA>'::uuid, false, 'encerrar'));  -- encerra (definitivo)
```

**Sempre pergunte qual dos dois** — exceto na parada de emergência ("para tudo agora"), em que você pausa
primeiro e explica depois.

Recusa: `rotina_encerrada` ao **pausar** uma rotina já encerrada — não há ação futura para interromper;
diga isso em vez de repetir "pausei".

Obrigatório na mensagem (bloco `PARAR`): `reacoes_no_ar` e `leads_com_reacao` — **quantas reações continuam
públicas** —, que parar **não remove nenhuma**, e `disparos_possivelmente_em_voo > 0` → "algumas poucas ainda
podem sair nos próximos minutos".

---

## §8 — Editar em andamento (RF-12)

```sql
-- duração / reação / tetos / filtro de IA  (parâmetro omitido = não mexe)
SELECT jsonb_pretty(public.ob_eng_edit_routine(
  p_routine_id => '<ROTINA>'::uuid, p_duration_days => 14, p_dry_run => true));

-- perfis: adicionar e/ou remover  (remover redistribui as pessoas dele)
SELECT jsonb_pretty(public.ob_eng_edit_accounts(
  '<ROTINA>'::uuid, ARRAY['<add>'], ARRAY['<remove>'], true));

-- pessoas: adicionar e/ou remover
SELECT jsonb_pretty(public.ob_eng_edit_leads(
  '<ROTINA>'::uuid, ARRAY['<lead>']::uuid[], ARRAY['<lead>']::uuid[], true));
```

Recusas das três (todas com `motivo` legível): `duracao_invalida` · `reacao_invalida` · `teto_invalido`
(edit_routine) · `conta_em_add_e_remove` · `conta_inexistente` · `sem_conta_restante` ·
`rotina_encerrada_com_orfaos` (edit_accounts) · `lead_em_add_e_remove` (edit_leads). As duas de "add e remove"
significam que o mesmo perfil/pessoa foi pedido nos dois sentidos — pergunte qual o usuário quis.

O que **tem** de aparecer na sua mensagem:

- `edit_routine.efeitos` — quantas pessoas passam a contar como concluídas ou voltam a receber quando o teto
  muda, e `candidatos_para_retriagem` quando o filtro de IA é **ligado**: as publicações que estavam na fila
  serão **reavaliadas** antes de qualquer reação.
- `edit_accounts.leads_a_redistribuir` — quantas pessoas trocam de perfil. Recusas: `sem_conta_restante` (a
  rotina não pode ficar sem perfil enquanto tiver gente ativa) e `rotina_encerrada_com_orfaos`.
- `edit_leads.nao_reativados[]` — quem **não** voltou e por quê (pulado por bloqueio/opt-out/sem perfil).
  Nunca responda só "adicionei". `nao_removidos[]` é o espelho: quem já estava fora por supressão.
  `reacoes_dos_removidos_no_ar` — as reações de quem foi removido **continuam públicas**.

---

---

## §8b — Os `avisos` que TÊM de virar frase (nunca engula um)

Todo retorno traz um array `avisos`. Se estiver vazio, não invente nada. Se vier com algum destes, ele
**precisa** aparecer na sua mensagem:

| Aviso | O que dizer, em português |
|---|---|
| `rotina_no_ar_dispara_no_proximo_ciclo` | "a rotina já está no ar — essas pessoas começam a receber em minutos" (peça confirmação **antes**) |
| `rotina_no_ar_vale_no_proximo_ciclo` | "a mudança passa a valer no próximo ciclo, em alguns minutos" |
| `capacidade_menor_que_alvos` | "nesse ritmo não dá para alcançar todo mundo até o fim do prazo" (dê o número) |
| `contas_de_outro_mercado` / `conta_de_outro_mercado` | bloco `AVISO-MERCADO` — o horário é o do perfil, não o do público |
| `contas_fora_do_rodizio` / `conta_sem_cota_ou_desconectada` / `conta_adicionada_sem_cota_ou_desconectada` | bloco `CONTA-INDISPONIVEL` — aquele perfil **não vai reagir** |
| `triagem_desligada_sem_barreira` | "sem o filtro, **nada** é conferido antes de curtir — e a curtida não pode ser desfeita" |
| `candidatos_voltam_para_triagem` | "as publicações que estavam na fila vão ser reavaliadas antes de qualquer reação" |
| `mercado_com_janela_inativa` | "não há horário configurado para esse mercado — a rotina não vai agir; quem cuida das contas precisa configurar" |
| `disparos_ja_enfileirados_podem_drenar` | "algumas poucas reações já a caminho ainda podem sair nos próximos minutos" |
| `alvos_voltam_quando_religar` | "essas pessoas já tinham recebido o máximo; com o limite novo, voltam a receber **quando a rotina for religada**" (e religar passa pelo `RESUMO-ATIVACAO`) |
| `duracao_vencida_encerra_no_proximo_ciclo` | "o prazo já passou: a rotina se encerra sozinha no próximo ciclo" |
| `reacoes_permanecem_no_ar` / `reacoes_dos_removidos_permanecem_no_ar` | bloco `PARAR` — as reações continuam públicas |
| `leads_redistribuidos` / `leads_nao_reativados` / `leads_nao_removidos` | diga quantas pessoas trocaram de perfil, e **quem não voltou/não saiu, com o motivo** |
| **`carga_recusada:<motivo>`** (edit_leads) | ⛔ **a edição NÃO aconteceu** — o retorno vem `ok:true` com `criados: 0`. Traduza o motivo depois dos dois-pontos e diga o que fazer; **nunca** anuncie sucesso |
| **`redistribuicao_recusada:<motivo>`** (edit_accounts) | ⛔ o perfil saiu, mas **as pessoas dele não foram redivididas** — diga isso e o motivo; elas ficam sem receber até resolver |

⚠️ Esses dois últimos são **prefixos**: o motivo vem colado depois de `:`. Um `startsWith` resolve — comparar
o aviso inteiro com uma lista fixa deixa passar justamente o caso em que a edição não fez nada.

---

## §9 — Achar a rotina pelo nome, e conferir o registro

```sql
-- picker de rotinas (o usuário escolhe pelo NOME; nunca peça id)
SELECT r.id, r.name,
       CASE r.status WHEN 'active' THEN 'no ar' WHEN 'paused' THEN 'parada'
                     ELSE 'encerrada' END                                  AS situacao,
       r.reaction_type, r.duration_days, r.starts_at, r.ends_at, r.created_by,
       (SELECT count(*) FROM public.ob_eng_targets t
         WHERE t.routine_id = r.id AND t.status = 'active')                AS pessoas,
       (SELECT count(*) FROM public.ob_eng_actions a
         WHERE a.routine_id = r.id AND a.status = 'reacted')               AS reacoes
FROM public.ob_eng_routines r
ORDER BY (r.status = 'active') DESC, r.created_at DESC;

-- conferência do registro de reações (auditoria; use na verificação pós-teste)
SELECT status, count(*), count(post_url) AS com_endereco
FROM public.ob_eng_actions WHERE routine_id = '<ROTINA>'::uuid GROUP BY status;
```

Se dois nomes forem parecidos, mostre a tabela e pergunte — **nunca** escolha por você.

## Parada de emergência (o gesto do runbook)

```sql
UPDATE public.ob_eng_routines SET status='paused' WHERE id='<ROTINA>';  -- só em emergência real
```

Prefira sempre `ob_eng_stop` (`§7`): ele registra o evento e devolve quantas reações ficaram no ar. O
`UPDATE` acima é o último recurso, para quando a função não estiver disponível.

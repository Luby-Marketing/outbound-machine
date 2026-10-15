# Go-live — Visitar, curtir e comentar como passos da cadência

Tarefa 10.0 de `prd-comentarios-linkedin`. A tabela do §1 é um retrato de **2026-09-22** contra o projeto
`pbvjsixlqnuzcnqahbxu`. **Todo número aqui tem data. Reconfira antes de usar**, com as consultas de cada seção.

> 🔄 **Mudou depois deste retrato (2026-09-25).** A piloto rodou, o QA achou 12 bugs e 11 foram corrigidos —
> ver [`tasks/prd-comentarios-linkedin/bugs.md`](tasks/prd-comentarios-linkedin/bugs.md) e o §5.9 aqui. O que
> invalida linhas da tabela abaixo: a edge está na **v8** (não v7), `ob_li_engagement_status` e
> `ob_li_record_engagement` (**v5**) têm corpos novos, as campanhas são **35** e **uma** tem a chave ligada (a
> piloto, pausada), e o ledger tem **20 linhas** em vez de zero. Os placares do §1.2 são os de 22/09; os de
> 25/09 estão no `bugs.md`.

> ⚠️ Ativar uma campanha com passo de comentário é o gesto que começa a publicar **texto público e permanente**
> assinado por uma pessoa real da Luby, a partir de perfis que também mandam convite em campanha viva.
> **Não existe remoção pela integração** (a API v1 da Unipile não apaga nem edita comentário — contrato #15 do v1,
> reconfirmado na prova de premissa da 1.0). Quem remove é a pessoa dona do perfil, à mão.
> Tudo abaixo existe para que o primeiro comentário real aconteça pequeno, observado e reversível **no ritmo** —
> já que no ato ele não é.

---

## 1. Checklist técnico, com a evidência de cada item

| # | Item | Estado em 2026-09-22 | Como a evidência foi obtida (e como reconferir) |
|---|---|---|---|
| 1 | Chave desligada em toda campanha | ✅ **0 de 32** | `select count(*) from ob_campaigns where li_engagement_steps` |
| 2 | RF-44: nenhuma sequência com passo novo | ✅ **0 ocorrências** de `linkedin_visit`, `linkedin_react_post`, `linkedin_comment_post` e `linkedin_reply_comment` | consulta em §1.1. Era 0 em 13/09, 14/09, 21/09 e segue 0 |
| 3 | Ledger, cache de triagem e cota vazios | ✅ 0 linhas em `ob_li_engagements`, `ob_li_post_screenings` e `li_sender_engagement_usage` | a feature inteira está **inerte**: nada nunca foi publicado por ela |
| 4 | Tetos por conta | ✅ **30 / 15 / 8** nas 13 contas | `select display_name, daily_visit_cap, daily_step_like_cap, daily_comment_cap from li_senders` |
| 5 | Balde de leitura semeado (#94) | ✅ nas 9 contas ativas, `read_tokens_max` 20 e recarga **60/h** | Rodrigo e Tiago estavam em 1,0 às 18h UTC, mas 1 token/min enche em ~19 min — **não é gargalo** |
| 6 | Edge publicada = snapshot | ✅ em 22/09: **v7**, 136.417 bytes, `2ddb879d…`. **Hoje é a v8** (25/09): 138.010 bytes, `da22f879…`, `cmp` e `diff` vazios | baixada por `get_edge_function` e comparada com `cmp` byte a byte contra `edge-functions/ob-li-engage/index.ts`. A v8 acrescentou `payload.texto_que_sairia` (BUG-02) |
| 7 | Funções do banco = arquivo (#111) | ✅ **13/13 das que têm espelho** | md5 do corpo normalizado igual entre banco e arquivo em 12 `ob_li_*` e em `ob_lead_opt_out`. ⚠️ `ob_li_budget` e `ob_li_in_window` estão **vivas no banco sem `create or replace` em nenhum arquivo do repo** — não divergiram, simplesmente não há com o que comparar |
| 8 | `ob_engine_alerts` = espelho vivo | ✅ **byte a byte** (`684c0890…`) | o espelho é `../motor/ob_engine_alerts_campanha_parada.sql`, 18 condições. Construa a 19ª a partir dele (#168) |
| 9 | `ob_tick` = o patch da 5.0 | ✅ `c2445bab…` bruto / `aab0265b…` normalizado | são os md5 registrados pela migration `027`; a `027` é o último patch do corpo |
| 10 | Cron da leitura de respostas | ✅ `ob_li_comment_watch`, jobid 64, `37 * * * *` | `select * from cron.job where jobname = 'ob_li_comment_watch'` |
| 11 | Regressão das suítes | ✅ ver §1.2 | todas rodadas **do arquivo**, com o md5 do texto rodado conferido |
| 12 | Sonda `ob-li-engage-probe` apagada | ❌ **ainda publicada** (v7, de 17/09) | pendência conhecida: o MCP não apaga edge. É gesto de painel, da Karime |
| 13 | Cadência do cron do LinkedIn | ✅ **`*/2 * * * 1-5`, aceito em 22/09** | mudou sozinho em 18/09 20:32 UTC (era `5,15,25,35,45,55`). A Karime decidiu **aceitar**; `CLAUDE.md` da raiz, `INDEX.md`, o contrato do plugin e a asserção 24 da `027` foram atualizados. O que isso muda para os passos novos está em §2, B3 |

### 1.1 Reconferência rápida dos itens 1 a 5

```sql
select jsonb_pretty(jsonb_build_object(
  'campanhas_com_chave', (select count(*) from ob_campaigns where li_engagement_steps),
  'sequencias_com_passo_novo', (select count(*) from ob_steps
     where type in ('linkedin_visit','linkedin_react_post','linkedin_comment_post','linkedin_reply_comment')),
  'ledger',   (select count(*) from ob_li_engagements),
  'triagens', (select count(*) from ob_li_post_screenings),
  'cota_usada', (select count(*) from li_sender_engagement_usage),
  'tetos', (select jsonb_agg(distinct jsonb_build_array(daily_visit_cap, daily_step_like_cap, daily_comment_cap))
              from li_senders),
  'baldes_vazios', (select count(*) from li_senders where active and coalesce(read_tokens,0) < 1)));
```

### 1.2 As suítes, rodadas do arquivo em 2026-09-22

O placar só vale com o **md5 do texto rodado igual ao do arquivo salvo** (#90, #110) — o envelope
`do $wrap$ … raise warning '[ARQUIVO md5]' … execute v_src … end $wrap$` imprime esse md5 no log do Postgres.
⚠️ Neste projeto `log_min_messages = warning`, então **`raise notice` não deixa rastro**: use `raise warning`.

⚠️ **Todo md5 desta tabela é do texto com fim de linha LF.** O repositório está com `core.autocrlf = true`, então
os arquivos chegam ao disco em **CRLF** depois de um checkout — é por isso que as suítes `001`–`016` já estão
assim, e as `017`–`035` vão ficar depois deste commit. **Normalize antes de comparar** (`tr -d '\r'`, ou ler em
binário e trocar `\r\n` por `\n`); o md5 dos bytes crus **não vai bater**, e isso não é divergência.

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `017_ob_li_engagements_schema.test.sql` | **56/56** | `9c8d3438…` | ⚠️ corrigida hoje — ver §2, B4 |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | `3fe3c860…` | |
| `020_ob_li_funcoes_blindagem.test.sql` | **15/15** | `82016a86…` | blindagem de catálogo |
| `021_ob_lead_opt_out.test.sql` | **33/33** | `1a3a3fae…` | |
| `022_ob_eng_lead_suppression_opt_out.test.sql` | **14/14** | `b72743fd…` | leu 25.935 leads reais, 148 suprimidos |
| `023_eng_comment_prompts.test.sql` | **22/22** | `70b934a2…` | prompts v5 = arquivo |
| `024_ob_li_engage_adiamento.test.sql` | **53/53** | `5d3a6e94…` | os 22 corpos reais da edge |
| `026_ob_li_engage_step.test.sql` | **51/51** | `74d21b36…` | |
| `027_ob_tick_ramo_engajamento.test.sql` | **24/25** | `8bc26536…` | ⚠️ a asserção 24 pegou a deriva do cron — §2, B3. **Não é defeito da suíte** |
| `027_…paridade.test.sql` | **7/7** | `7ea12795…` | dentro de `begin isolation level repeatable read` |
| `028_ob_campaign_health_engajamento.test.sql` | **9/9** | `ad90f92b…` | |
| `029_ob_li_comment_watch.test.sql` | **47/47** | `1346d8c4…` | |
| `031_ob_li_engagement_status.test.sql` | **37/37** | `25eccb55…` | |
| `032_ob_engine_alerts_li_engage.test.sql` | **superada** | `de420a94…` | ⚠️ ver §2, B5 — quem vale é a `033` |
| `033_…_v2_review.test.sql` | **50/50** | `db869965…` | fixa o corpo vivo `684c0890…` |
| `034_skill_passos_engajamento.test.sql` | **23/23** | `b4e58495…` | |
| `035_e2e_passos_engajamento.test.sql` | **50/50** | `2abb0a4c…` | **nova**, o E2E de sistema — ver §1.3 |
| `../motor/ob_engine_alerts_campanha_parada.test.sql` | **14/14** | `106a690a…` | |
| `ob-li-engage.unit.test.mjs` (Node) | **182/182** | roda o arquivo | |
| `ob-li-engage.mutantes.mjs` (Node) | **79/79 pegos** | roda o arquivo | |
| `034_…unit.test.mjs` (Node) | **56/56** | roda o arquivo | |
| `013_skill_engajamento.unit.test.mjs` (Node) | **56/56** | roda o arquivo | v1 |
| `ob-eng-scan-posts.unit.test.mjs` (Node) | **67/67** | roda o arquivo | v1 |
| `ob-engine-alert.unit.test.mjs` (Node) | **32/32** | roda o arquivo | v1 |
| v1 `008_load_targets.test.sql` | **72/72** | `3477d021…` | rodou sem janela. ⚠️ ver a ressalva abaixo |
| v1 `016_ob_eng_funcoes_blindagem.test.sql` | **10/10** | `05334d31…` | rodou sem janela |
| v1 `009_ob_eng_tick.test.sql` | **83/83** | `a37d33e2…` | na janela |
| v1 `010_ob_eng_reserve_react.test.sql` | **12/12** | `44b16227…` | na janela |
| v1 `011_ob_eng_ops.test.sql` | **98/98** | `428e29c1…` | na janela |
| v1 `012_ob_eng_alerts.test.sql` | **60/60** | `081741a4…` | na janela — **byte a byte do arquivo**, o que fecha a ressalva da 8.0 |
| v1 `013_skill_engajamento.test.sql` | **31/31** | `398b79fa…` | na janela |
| v1 `014_e2e_engajamento.test.sql` | **45/45** | `94310c69…` | na janela — **byte a byte do arquivo**, idem |
| v1 `015_roteiro_dados_reais.test.sql` | **não executável** | — | recusa na guarda de SETUP, antes da 1ª asserção: `SETUP: a conta da Juliana nao esta ativa — escolha outro perfil BR ativo`. Ela exige uma conta do mercado `br` **ativa**, e as três (Daniel, Juliana, Karime) estão `active=false` desde 11/09. **Não é falha** — é dependência de dado que não existe hoje |

**Janela de manutenção 3 — 2026-09-22, 19:52:04 → 20:05:43 UTC (13 min 39 s)**, autorizada pela Karime.
`Engagement Networking - Rodrigo - Set/26` e `- Tiago - Set/26` pausadas pela RPC `ob_eng_stop` (que registra o
evento de ciclo de vida) e religadas por `ob_eng_activate`. Voltaram com **assinatura de negócio idêntica**
(`13bc7a22…` e `8d186325…`), as mesmas contas (1 e 1), os mesmos alvos (363/368 e 361/370) e as **mesmas
reações** (107 e 94). **Nenhuma reação saiu na janela.** Os quatro eventos (`paused` ×2, `activated` ×2) estão
em `ob_alert_log`.

⚠️ **Duas ressalvas de método, registradas sem suavizar.**

1. A `008` exige **6 contas ativas sem nenhum alvo ativo em rotina**. Hoje há 9 contas ativas e 7 ociosas —
   passou com **1 de margem**. Se as rotinas vivas encostarem em mais duas contas, a `008` também passa a
   exigir janela.
2. Dentro da `008`, as asserções **21 e 71** (aviso de conta de outro mercado) são **tautológicas hoje**: todas
   as contas do pool são `us`, então os dois lados da comparação valem `false` e a asserção passa sem exercitar
   o caminho do aviso. O 72/72 é real, mas essas duas não testaram nada nesta rodada.

### 1.3 O E2E de sistema

`035_e2e_passos_engajamento.test.sql` costura o sistema inteiro numa transação que aborta: montagem →
recusas do trigger → carga → ativação → ticks com o `ob_tick` **real** → visita, curtida e comentário até
`done` → `uncertain` e reconciliação → leitura da resposta → pausa → status e métricas. Os dois saltos HTTP
são os únicos pontos simulados, e **os patches saem de `ob-li-engage.ledger-bodies.json`**, capturado da edge
de produção (#77, #108). Ele toma o advisory lock do tick: **não rode junto de `026`, `027`, `009`, `010` ou `014`**.

**50/50 em 2026-09-22**, do arquivo (`2abb0a4c…`, 56.224 bytes), com zero resíduo. Levou 8 rodadas, e **nenhuma
delas encontrou defeito do produto** — todos os obstáculos foram asserções que supunham o que o banco não faz.
As duas últimas asserções (janela da conta e **curtida pulada**) nasceram do review da tarefa, que também achou
três asserções que passariam **com o defeito que diziam vigiar**: a lista de eventos de resposta da campanha não
existia no motor, o "teto lido da conta" usava justamente os valores de produção, e a checagem de LGPD olhava
valores em vez do catálogo. As três foram refeitas, e a conta sintética passou a nascer com tetos improváveis
(**23/11/6**) para que o teto lido não possa coincidir com o de produção.

Os quatro aprendizados que qualquer suíte nova vai esbarrar:

1. **A chave é de mão única de verdade.** Depois de carregar gente, desligar passa e religar **não**. Uma suíte
   não pode desligar a chave da campanha do cenário "só para testar" — ela não volta.
2. **`block_company.name_norm` é coluna GENERATED** (recusa valor explícito, `428C9`) e **`motivo` tem CHECK**:
   só `cliente`, `empresa do grupo`, `parceiro`, `concorrente`, `ex-cliente`, `opt-out`.
3. **As transições de acompanhamento têm lista branca estreita de chaves de patch**: `reply_received` aceita
   `reply_comment_id` e `lead_replied_at`, `watch_expired`/`reply_abandoned` aceitam `motivo`, e **todas as
   outras — `watch_read` inclusive — exigem patch vazio**.
4. **O contador do tick para uma linha `skipped` é `skipped`, não `advanced`** (`advanced` é da linha `done`), e
   **o `ob_tick` é global**: com lote 1 ele pode estar contando matrícula de fora do cenário. Numa suíte de
   sistema, o que prova o caso é o estado da matrícula, não o contador.

---

## 2. O que ainda bloqueia

| # | Bloqueio | Por que importa | O que fazer |
|---|---|---|---|
| **B1** | ✅ **Resolvido em 14/10/2026** (publicado dentro da 0.6.0, PR #12). Era: o **plugin 0.5.0 não está publicado** (branch `feat/passos-engajamento-plugin-0.5.0`, sem merge) | sem ele o time não consegue montar campanha com os passos novos; o roteiro humano só roda com `claude --plugin-dir` | é a subtarefa 10.8, e só depois da piloto passar (decisão 1). Publicar é ato de git (#113) |
| **B2** | O **roteiro humano (10.4) ainda não foi executado** | é o único teste que mostra se a pessoa **entende que o comentário não tem volta**. As suítes leem texto e banco; nenhuma prova que o modelo segue a skill | rodar `034_skill_passos_engajamento.roteiro.md`, 20 passos, parando **antes** do "sim" |
| **B3** | ~~`ob_tick_linkedin` derivou para `*/2 * * * 1-5`~~ **RESOLVIDO em 22/09: a Karime aceitou a cadência nova** | ver a análise abaixo, que é o que ficou escrito nos contratos | atualizados: `CLAUDE.md` da raiz, `v2/implementacoes/INDEX.md`, `contrato-motor.md` do plugin e a asserção 24 da `027` (que agora fixa `*/2` e volta a reprovar se alguém mexer) |
| **B4** | A suíte **`017` estava vermelha desde 16/09** e ninguém tinha reexecutado | a asserção 28 esperava o `verdict_check`, mas a CHECK `family_class_check` que a migration `025` acrescentou **depois** dispara primeiro. É o contrato #109 pela segunda vez | **corrigido hoje** (asserção usa `family = 'nao_avaliavel'`, que é coerente com um verdict fora da classe `duro`): **56/56**. O produto estava certo — provado no banco: `talvez+nao_avaliavel` → `verdict_check` |
| **B5** | A suíte **`032` não fecha mais** (40/44) | ela fixa `md5(prosrc) = b8a9f22c…`, o corpo **anterior** ao review da 8.0. O corpo vivo é `684c0890…`, e as condições 15 e 18 mudaram de propósito (taxa por ação; âncora no relógio da campanha) | **não corrigir**: a `033` é a versão viva da mesma cobertura, com 50 asserções contra o corpo atual, e passa. A `032` fica como registro histórico, marcada como superada |
| **B6** | A sonda **`ob-li-engage-probe` continua publicada** (v7) | é uma edge morta respondendo `410`, herdada da prova de premissa | apagar pelo painel do Supabase (o MCP não apaga edge). Gesto da Karime |

### B3 em detalhe: o que a deriva do cron muda, e o que não muda

O `CLAUDE.md` da raiz avisa exatamente disto: `burst_per_tick` é contado **por execução**. Medido nos convites
reais: o **volume diário não mudou** (52–57 antes, 55 depois), mas o mesmo volume passou a sair em **62–72 min**
em vez de 210–490, e a maior rajada em 10 min (balde fixo, dias de volume comparável) foi de **5 para 13**.

Para os passos novos o freio é o **espaçamento por conta** de `ob_li_reserve_engagement`, e ele é **por (conta,
ação)**. Como `now()` em plpgsql é o relógio da transação, cada execução do cron consegue no máximo **uma ação
por conta e por tipo** — logo o ritmo máximo é `max(espaçamento, período do cron)`:

| Ação | Espaçamento | Cron `5,15,…,55` | Cron `*/2` | Efeito |
|---|---|---|---|---|
| visita | 3 min | 1 a cada 10 min | 1 a cada **3 min** | ≈ **3,3×** |
| curtida | 5 min | 1 a cada 10 min | 1 a cada **5 min** | **2×** |
| comentário | 15 min | 1 a cada 20 min | 1 a cada 16 min | ~1,25×, ou seja, praticamente nada |

Ou seja: **visita e curtida aceleram; o comentário praticamente não**, porque o freio dele (15 min) já era maior
que o cron. **O volume diário não muda em nenhum dos três** — quem o limita é o teto 30/15/8. O que muda é a
**densidade**, e é ela que importa para a soma de curtidas com a rotina do v1 (80 + 15 = 95/dia, perto do limite
prático de ~100), que agora chega mais concentrada. A rotina do v1 tem cron próprio (`9,19,…,59`), que não mudou.

**Por que a piloto pode rodar assim mesmo:** com 3 a 5 leads e `daily_comment_cap` 5, o período do cron nunca é
a restrição que morde — 5 comentários com 15 min de espaçamento saem em ~1 h com qualquer um dos dois crons.
⚠️ Mas **esta tabela é o que precisa ir para o `CLAUDE.md` e para o contrato do plugin** se a decisão for aceitar
a deriva. A frase "só a visita acelera" seria errada.

---

## 3. A piloto controlada (RF-45)

> ✅ **EXECUTADA em 2026-09-24/25.** Campanha `Piloto passos de engajamento - Karime - Set/26`
> (`f0bc0147-442e-4b58-a307-d3ae7c09a7d6`), ativada às 22:50:32 UTC e pausada às 11:35:38 UTC do dia 25, depois
> de as 4 matrículas chegarem ao fim. **4 visitas, 3 curtidas, 2 comentários publicados**, nenhum critério de
> parada disparado, triagem em **44,4%** (meta 40–80%). O relato completo está em
> `tasks/prd-comentarios-linkedin/10_task.md` § "A piloto do RF-45".
>
> **O perfil foi o da própria Karime**, por decisão dela — sendo a conta dela, um comentário pode ser removido
> à mão na hora, que é a única mitigação real da irreversibilidade. Os leads foram **4 perfis controlados**
> (pessoas da Luby). A janela do mercado `br` foi aberta para 0–24h durante a piloto e **revertida** para
> 9h–18h seg–sex; por isso **o critério da janela não foi medido nesta rodada**.
>
> ⚠️ **Dois ajustes que a piloto mostrou e que ainda não foram feitos** — ver §5.9.

### 3.1 Forma

A decisão é da Karime. O que o RF-45 e a 10.0 exigem:

| Decisão | Piloto | Por quê |
|---|---|---|
| Campanha | **nova, criada pausada**, pela skill local | nenhuma campanha no ar muda (RF-19). A chave nem liga em campanha ativa |
| Pessoas | **poucas** (3 a 5), com LinkedIn | dá para conferir uma a uma, e o comentário é irreversível |
| Perfil | **1 conta**, do mesmo mercado das pessoas | a janela é a da conta; sem aviso de mercado |
| Teto da conta | `daily_comment_cap` **5**, anotando o valor anterior (hoje 8) | é o que o RF-45 pede |
| Cadência | visita → espera → curtida → espera → comentário | exercita os três passos na ordem do PRD |
| Idioma | **explícito no passo** | sem `content.language` o comentário **não sai** (RF-38), e não há fallback |

**Uma diferença importante em relação à piloto do v1:** lá o `daily_react_cap` era **compartilhado com uma rotina
viva** na mesma conta, e baixá-lo afetava ela. Aqui, **nenhuma campanha tem a chave ligada**, então baixar
`daily_comment_cap` hoje **não afeta nada que esteja rodando**. Ainda assim, **liste as campanhas da conta antes**:
é o que o 10.6 pede, e o teto é por conta e global entre campanhas.

### 3.2 Antes de baixar o teto: quem usa a conta

```sql
select s.display_name, s.daily_comment_cap, s.read_tokens,
       count(*) filter (where e.status in ('active','waiting')) as matriculas_vivas,
       jsonb_agg(distinct c.name || ' [' || c.status || ']') as campanhas
  from li_senders s
  left join ob_enrollments e on e.assigned_linkedin_account = s.unipile_account_id
                            and e.status in ('active','waiting')
  left join ob_campaigns c on c.id = e.campaign_id
 where s.active
 group by 1,2,3 order by 1;
```

Estado em **2026-09-22** (9 contas ativas, todas `us`, todas com teto de comentário 8):

| Conta | Matrículas vivas | Campanhas | Rotina do v1 |
|---|---|---|---|
| Alon Lubieniecki | 4.342 | 7 do Partner Network US (ICP1 a ICP6 mais uma `archived`) | — |
| Tiago Lopes | 225 | Networking BR nos EUA - Tiago | **ativa** |
| Rodrigo Gardin | 152 | Networking BR nos EUA - Rodrigo | **ativa** |
| Marine Pimenta | 101 | Amount Lookalike V2, Auto Lenders, Talent Pool | — |
| Carol Zanon · Maise Mandel · Millena Santos · Wagner Lopes · Leticia Faccin | 37 a 84 cada | Talent Pool US (offer) | — |

### 3.3 Passo a passo

Pela **skill local**, não por `INSERT`/`UPDATE` à mão. A única exceção é o passo 0.

```sql
-- 0) teto de piloto na conta escolhida (BAIXAR e seguro; ANOTE o valor antigo)
update li_senders set daily_comment_cap = 5 where unipile_account_id = '<CONTA>';
```

Depois, pela conversa (`/campanha-nova` com o plugin local), **nesta ordem** — é a ordem de montagem que a base
do plugin descreve, e o que o banco confere no instante em que a chave é ligada:

1. criar a campanha **pausada**;
2. montar a sequência **com o idioma em todo passo de comentário**;
3. **ligar a chave** (`li_engagement_steps`) — o banco recusa se a campanha não estiver pausada, se já houver
   matrícula, ou se algum passo de comentário estiver sem idioma;
4. **carregar os leads** — a partir daqui a chave **não volta mais** naquela campanha;
5. conferir no status que `resumo_ativacao.comentarios_sem_idioma = 0` — **é esta a rede**, porque um passo de
   comentário criado *depois* da chave escapa do trigger (#128);
6. o **resumo do RF-42**, inteiro, com exemplos reais de comentário pela prévia;
7. **"sim" explícito** → ativar.

> ⚠️ **Só o passo 7 publica.** Ligar a chave não envia nada; carregar leads não envia nada. Quem envia é `active`.

### 3.4 O que olhar no primeiro dia

A ação só sai com a janela **da conta** aberta.

```sql
-- a) o que aconteceu, pelo registro (e a lista de remocao manual)
select jsonb_pretty(ob_li_engagement_status('<CAMPANHA>'));

-- b) as chamadas a edge (pg_net guarda ~6h). ATENCAO: inclui o trafego do outbound ao vivo.
select r.id, r.status_code, left(r.content, 200) as corpo, r.created
  from net._http_response r order by r.created desc limit 20;

-- c) alertas abertos dos passos novos
select * from ob_alert_state
 where alert_key like 'li\_engage%' or alert_key like 'li\_comment%';

-- d) o tick andando
select start_time, status, return_message from cron.job_run_details
 where jobid = 33 order by start_time desc limit 6;

-- e) a leitura das respostas
select start_time, status, return_message from cron.job_run_details
 where jobid = 64 order by start_time desc limit 3;
```

### 3.5 Critérios

**Para parar na hora** (pausar a campanha — é o gesto seguro e não pede confirmação):

- qualquer **aviso ou restrição do LinkedIn** em qualquer conta;
- qualquer **`li_engage_error` aberto**;
- **comentário em publicação com impedimento duro**, ou fora do RF-36;
- **ação acima do teto**, ou fora da janela além da tolerância de 15 min (#114).

**Para seguir** (tudo verdadeiro depois do primeiro dia útil com janela):

- nenhum dos casos acima;
- **100%** dos passos dentro do teto e da janela (consultas em §5);
- **100%** dos comentários aderentes ao RF-36, **com o validador reaplicado sobre o `comment_text` de todas as
  linhas `done`** — não basta o que o juiz disse na hora;
- **100% de rastreabilidade** e **0 passo novo** em campanha anterior à feature;
- **taxa de resposta e aproveitamento da triagem medidos e registrados**, para calibrar (as duas metas do PRD
  são de calibração, não de aprovação: ≥ 8% de resposta e triagem entre 40% e 80%).

**Depois da piloto:** devolver o `daily_comment_cap` da conta ao valor anterior **só** se os critérios passaram, e
registrar o resultado no `README.md`.

> **Um limite conhecido, decidido junto (decisão 13):** o validador **não confere gramática**, e o juiz não foi
> alterado para conferir. Texto com erro de língua publica. **A rede é a prévia do RF-42**, lida por uma pessoa
> antes de ativar. Isso é limite registrado, não bug aberto.

---

## 4. Parada de emergência

```sql
-- 1) a campanha (o gesto normal, e o mais forte)
update ob_campaigns set status = 'paused' where id = '<CAMPANHA>';

-- 2) uma conta, sem mexer na campanha: zera o teto de comentario.
--    E a alavanca MANUAL e NAO EXPIRA. A trava automatica por erro da conta e outra coisa
--    (esgota so a cota do dia) e nunca mexe no teto.
update li_senders set daily_comment_cap = 0 where unipile_account_id = '<CONTA>';

-- 3) a leitura das respostas
select cron.unschedule('ob_li_comment_watch');
```

⚠️ **Não desligue a chave de uma campanha no ar.** Isso **não para** os passos: ele os **pula** e **avança a
matrícula**, queimando a cadência sem publicar. Para parar, pause a campanha ou zere o teto.

Chamadas que o `pg_net` já enfileirou ainda drenam nos minutos seguintes (#69). A última barreira é a própria
edge, que **reconfere campanha ativa, matrícula e chave antes de tocar o LinkedIn**.

E lembre: **pausar interrompe só o futuro.** O que já foi publicado continua no ar, e a lista de remoção manual é
`ob_li_engagement_status(<campanha>) -> comentarios_publicados`. Sob a LGPD, a remoção manual tem de acontecer
**antes** de o cadastro do lead ser apagado — depois disso o `post_id` some e o comentário fica público sem
rastro.

---

## 5. As métricas do PRD, medidas

Todas por campanha. O fuso é **o da conta que agiu** (#54).

```sql
-- 5.1 e 5.2 as duas metas de calibracao, direto do status
select jsonb_pretty(ob_li_engagement_status('<CAMPANHA>') -> 'metricas');
--   taxa_de_resposta.pct              >= 8   (meta do PRD)
--   aproveitamento_da_triagem.pct     entre 40 e 80

-- 5.3 100% dentro do teto diario da conta, POR TIPO (conta TODAS as campanhas).
-- ATENCAO: compara com o teto de HOJE. Rode ANTES de devolver o teto ao valor normal.
select g.unipile_account_id, g.action,
       (g.done_at at time zone mc.business_tz)::date as dia, count(*) as feitos,
       case g.action when 'visit' then s.daily_visit_cap
                     when 'like' then s.daily_step_like_cap
                     else s.daily_comment_cap end as teto
  from ob_li_engagements g
  join li_senders s on s.unipile_account_id = g.unipile_account_id
  join li_market_config mc on mc.market = lower(s.market)
 where g.status = 'done'
 group by 1,2,3,5
having count(*) > case g.action when 'visit' then s.daily_visit_cap
                                when 'like' then s.daily_step_like_cap
                                else s.daily_comment_cap end;   -- tem de voltar VAZIO

-- 5.4 100% dentro da janela da conta, com 15 min de tolerancia NO FIM (#114):
-- o tick decide com hora < hour_end e o pg_net drena depois.
select g.id, g.action, g.done_at
  from ob_li_engagements g
  join li_senders s on s.unipile_account_id = g.unipile_account_id
  join li_market_config mc on mc.market = lower(s.market)
 where g.campaign_id = '<CAMPANHA>' and g.status = 'done'
   and not ( (not mc.days_mon_fri
              or extract(dow from (g.done_at - interval '15 minutes') at time zone mc.business_tz) between 1 and 5)
         and extract(hour from g.done_at at time zone mc.business_tz) >= mc.hour_start
         and extract(hour from (g.done_at - interval '15 minutes') at time zone mc.business_tz) < mc.hour_end);
--                                                                                     tem de voltar VAZIO

-- 5.5 100% de rastreabilidade: quem agiu, onde, quando, e com que texto
select count(*) filter (where status = 'done') as feitos,
       count(*) filter (where status = 'done' and (unipile_account_id is null or done_at is null)) as sem_conta_ou_hora,
       count(*) filter (where status = 'done' and action in ('like','comment')
                          and (post_id not like 'urn:li:%' or post_url is null)) as sem_post,
       count(*) filter (where status = 'done' and action = 'comment'
                          and (comment_id is null or comment_text is null or comment_language is null)) as sem_texto
  from ob_li_engagements where campaign_id = '<CAMPANHA>';   -- as tres ultimas = 0

-- 5.6 0 passo novo em campanha anterior a feature. O criterio LITERAL e a data de criacao da
-- campanha, nao "a chave esta desligada hoje": a chave pode ser desligada depois (e o §4 avisa
-- que isso nao para nada, so pula), e ai a piloto passaria a contar como violacao.
select c.name, c.created_at, c.li_engagement_steps, count(*) as linhas
  from ob_li_engagements g
  join ob_campaigns c on c.id = g.campaign_id
 where c.created_at < timestamptz '2026-09-13'               -- inicio desta feature
 group by 1,2,3;                                             -- tem de voltar VAZIO

-- 5.7 parada efetiva: nada publicado depois de pausar (tolerancia do pg_net: 15 min, #69)
select g.id, g.action, g.done_at from ob_li_engagements g
 where g.campaign_id = '<CAMPANHA>' and g.status = 'done'
   and g.done_at > timestamptz '<HORA DA PAUSA>' + interval '15 minutes';   -- VAZIO

-- 5.8 a auditoria do RF-36: o texto de TODA linha done, para reaplicar o validador
select g.id, g.comment_language, g.post_url, g.comment_text
  from ob_li_engagements g
 where g.campaign_id = '<CAMPANHA>' and g.action = 'comment' and g.status = 'done'
 order by g.done_at;
```

A "0 contas restringidas" do PRD **não tem consulta**: é observação do perfil no LinkedIn. O que o banco avisa é
a desconexão da conta, pelo alerta que já existe.

### 5.9 ⚠️ Uma linha `done` não significa que ESTA campanha publicou

A piloto descobriu isto na prática. Quando a pré-conferência do RF-27 encontra um comentário que **a conta já
tinha feito naquele post**, a edge grava a linha `done` com o `comment_id` do comentário existente,
`payload.achado_por = 'pre_conferencia'` — e, se o texto diferir, **substitui o
`comment_text` pelo que está de fato no ar** (`texto_divergente: true`), para a lista de remoção do RF-41 não
mentir. Tudo isso está certo.

A consequência é que **as consultas de auditoria e as métricas precisam excluir essas linhas**, senão medem
texto que a feature não escreveu:

```sql
-- 5.8 corrigida: só o que ESTA campanha publicou
select g.id, g.comment_language, g.post_url, g.comment_text
  from ob_li_engagements g
 where g.campaign_id = '<CAMPANHA>' and g.action = 'comment' and g.status = 'done'
   and g.payload->>'achado_por' is null              -- <<< exclui o que já estava no ar
 order by g.done_at;

-- e o que ficou de fora, que também precisa ser olhado (mas com outro critério)
select g.id, g.post_url, g.comment_id, g.payload->>'achado_por' as origem, g.comment_text
  from ob_li_engagements g
 where g.campaign_id = '<CAMPANHA>' and g.payload->>'achado_por' is not null;
```

⛔ **O discriminador é `payload.achado_por`, e só ele.** A linha **não** carrega `payload.posted` — esse campo
existe apenas no **corpo da resposta HTTP** da edge, nunca no registro. Uma auditoria escrita como
`where (payload->>'posted')::boolean is false` devolve **zero linhas** e faz quem a leu concluir que não houve
nenhuma linha herdada. (Até 2026-09-25 este documento, o `README.md`, o `CLAUDE.md` da pasta e o `10_task.md`
afirmavam o contrário — BUG-04 do QA.)

**Os ajustes que nasceram daqui — os quatro já feitos em 2026-09-25:**

1. ✅ **`ob_li_engagement_status` contava essas linhas na taxa de resposta.** Na piloto,
   `metricas.taxa_de_resposta.leads_comentados` mostrou **3** quando só **2** receberam comentário desta
   campanha. **Corrigido** pela migration `ob_li_status_origem_pre_conferencia` (snapshot
   `036_ob_li_status_origem_pre_conferencia.sql`): o denominador **e** o numerador excluem `achado_por`. O
   `aproveitamento_da_triagem` **não** mudou, de propósito — ele mede o funil da IA, que de fato aconteceu.
2. ✅ **A lista de remoção manual (RF-41) misturava as duas coisas.** Cada item agora traz **`origem`**
   (`campanha` | `ja_estava_no_ar`), e a skill de status ganhou a coluna. Os dois seguem na lista, porque
   para remover à mão os dois contam.
3. ✅ **O acompanhamento de 14 dias rodava sobre a linha herdada** (BUG-03): a thread do comentário antigo foi
   lida duas vezes, e uma resposta viraria aviso no Discord dizendo "Comentário que publicamos". **Corrigido**
   na `ob_li_record_engagement` v5 (snapshot `037_ob_li_record_engagement_herdado.sql`): `done` com
   `achado_por` não agenda, e a linha da piloto foi encerrada com `watch_expired {"motivo":"herdado"}`.

4. ✅ **O texto que a campanha tinha escrito se perdia** quando a pré-conferência trocava o `comment_text`.
   **Corrigido** na edge **v8** (25/09): `payload.texto_que_sairia` guarda o original, aprovado pelo validador
   e pelo juiz. Publicado = snapshot byte a byte (`da22f879…`, 138.010 bytes).

⚠️ **O que NÃO mudou, de propósito:** na linha herdada, `comment_language` segue sendo o idioma do **passo**
enquanto `comment_text` é o texto que está **no ar** — podem ser línguas diferentes (na piloto: campo `en-US`,
texto em pt-BR). Quem conta a história é o par `origem` + `texto_que_sairia`, não a coluna de idioma.

### 5.9.1 — O conserto do conserto (C1 do review, 2026-10-01): exclua pelo VALOR, não pela chave

⛔ **A consulta de auditoria é `payload->>'achado_por' = 'pre_conferencia'`, nunca `payload ? 'achado_por'`.**
As três correções de 25/09 testavam a presença da chave, e a edge grava essa mesma chave num caso **oposto**:

| `achado_por` | o que houve | conta como publicação desta campanha? |
|---|---|---|
| `pre_conferencia` | a conta **já tinha** o comentário no post; a campanha não publicou | **não** |
| `reconcile` | o POST **saiu**, deu timeout/5xx, a linha virou `uncertain` e o reconcile achou **o nosso** comentário (a pré-conferência provada, antes do POST, já dizia que a conta não tinha comentário ali) | **sim** |

Pela presença, a linha do `reconcile` saía da taxa de resposta dos dois lados, era rotulada "a campanha não
publicou nada" na lista de remoção e **nascia sem a agenda de 14 dias** — RF-39 e RF-40 deixavam de valer **em
silêncio** justo no comentário de envio incerto. Corrigido nas migrations
`ob_li_status_herdado_so_pre_conferencia` (espelho `038`) e `ob_li_record_engagement_herdado_so_pre_conferencia`
(escritor **v6**, espelho `039`), com o contrato **#187**. Valor desconhecido = "a campanha publicou".
Nenhuma linha viva mudou de classificação (a única com `achado_por` em 01/10 é a da piloto, `pre_conferencia`).

⚠️ **E ao ler o volume:** `volume.comentario.concluidos` **conta** a linha herdada, de propósito — o passo
terminou. Na piloto isso dá **3** concluídos com **2** publicados pela campanha. A diferença sai da própria
lista de remoção (`origem = ja_estava_no_ar`), e a skill de status é obrigada a dizê-la na mesma linha.

## 5.10 — A piloto FECHOU: o resultado da meta de resposta (2026-10-09)

A janela de 14 dias do RF-39 terminou e o acompanhamento se encerrou sozinho, pelo caminho desenhado.

| Comentário | Publicado em | Encerrado em | Leituras despachadas | **Leituras provadas** | Resposta |
|---|---|---|---|---|---|
| Wagner Lopes | 24/09 | 09/10 12:37:03 UTC, `agenda_cumprida` | 7 | **7** | nenhuma |
| Maise Mandel | 24/09 | 09/10 12:37:04 UTC, `agenda_cumprida` | 7 | **7** | nenhuma |
| Rodrigo Gardin (herdado) | 25/09 | 25/09, `herdado` | 2 | 2 | — (não acompanhado, #187) |

**A meta principal do PRD não foi atingida nesta piloto: 0 de 2 leads comentados responderam (0%), contra
≥ 8%.** Com n = 2 o número não decide nada estatisticamente — o que ele decide é que **não há evidência de
resposta** para mostrar, e que a próxima rodada precisa de volume antes de a meta significar algo.

**O que a piloto PROVOU, e isso vale:**
- **RF-39 funciona de ponta a ponta em produção.** As oito checagens da agenda rodaram ao longo de 15 dias,
  com **leitura provada em todas** (7 despachos = 7 leituras provadas em cada comentário, sem uma única
  retentativa por leitura não provada), e as duas linhas encerraram em `agenda_cumprida` — não por prazo, nem
  por `sem_leitura_provada`. O horário do encerramento confirma a regra da janela: as últimas checagens
  venciam às 20:38/20:54 SP, **fora** do horário da conta, e saíram no primeiro `:37` dentro da janela
  seguinte, 09:37 SP de 09/10.
- **Nenhuma conta restringida, zero alerta da feature aberto, zero resíduo**, e `ob_tick` intocado
  (`c2445bab…`) desde 21/09.

**O que a piloto NÃO exercitou, e continua sem prova de produção:** o **RF-40** — nenhum lead respondeu, então
nenhum aviso de resposta no Discord saiu por um caminho real. O que existe é o teste autorizado de 17/09 (204
em `br` e `us`) e a cobertura das suítes `029` (47/47) e Node. **Isto é uma lacuna conhecida, não um bug.**

**Decisões que isto abre, e que não são técnicas:** devolver ou não o teto de comentário da conta da Karime
para 8 (hoje 5), e se a próxima rodada vai ter volume suficiente para a meta de ≥ 8% querer dizer algo.

### 5.10.1 — O teto da conta: DECIDIDO em 2026-10-14

**O `daily_comment_cap` da conta da Karime FICA em 5.** Não é mais “teto de piloto”: é o teto normal daquela
conta. As outras 14 seguem em 8 — conferido no `li_senders` em 14/10, com os tetos de visita (30) e de reação
(80) iguais em todas.

Duas consequências que importam, e nenhuma delas pede código:

- O resumo de ativação continua **certo** ao dizer que a piloto roda com **5 comentários**
  (`criar-campanha-outbound/SKILL.md`; a suíte `034` trava esse literal). Se o teto subisse, o texto e a suíte
  mudariam juntos.
- O passo “devolver o `daily_comment_cap` ao valor anterior” do §5 **não tem mais o que devolver** nesta
  conta. Ele continua valendo para qualquer conta que receba um teto de piloto no futuro.

A decisão de **volume da próxima rodada** continua aberta — é ela, não o teto, que decide se a meta de ≥ 8%
passa a querer dizer algo.

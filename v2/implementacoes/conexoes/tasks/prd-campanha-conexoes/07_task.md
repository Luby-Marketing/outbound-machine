# Tarefa 7.0: `ob_cx_build_campaign` e `ob_cx_status` — campanha pausada com a copy fixa

**Status:** ✅ entregue em 15/10/2026; **review (APROVADO COM RESSALVAS) tratado no mesmo dia** — ver a seção
"Tratamento" de [`07_task_review.md`](07_task_review.md): delta `031_ob_cx_build_review.sql` (`ob_cx_build_review_v1` e
`_v1b_rapido`, `f29657ed…`, o estado atual de status/executor/RPC) com a **reconferência** (`ob_cx_recheck`), a
**sincronização** do opt-out nos leads da feature (`ob_cx_sync_supressao`, `dry_run` padrão true), o **bloqueio de empresa
reconferido na carga** e o opt-out explícito × inferido (`ob_cx_carga_vetos`), o atalho da chave (`ob_cx_leads_da_pessoa`,
status 4,4 s → 1,7 s); suítes `030` **30/30** (`ef25b564…`, 600 pessoas em 6,8 s) e `006` **12/12**; contratos
**CX-68…CX-72**. Com o "sim" da dona: o cron **`ob_cx_sync_supressao`** (`032`, `25,55 * * * *`) instalado, e a rodada de
teste `685ec17e` **abortada** com a campanha `c02d8568…` **arquivada** (as 2 pessoas voltam a poder entrar no piloto). O
que segue é a entrega original. Migrations `ob_cx_status_v1` (`029`, `1ecdf8c2…`),
`ob_cx_build_campaign_v1` e `ob_cx_build_campaign_v1b_invariantes` (`030`, o estado atual, `d99ad083…`) — md5 de
`schema_migrations` = arquivo. **Só funções novas** (`ob_cx_status`, `ob_cx_copy_template_ok`, `ob_cx_build_campaign_exec`
interna, `ob_cx_build_campaign`); nenhuma função, tabela ou gatilho vivo mudou (385 corpos fora de `ob_cx_*` com o md5 de
antes). Suítes `030` **26/26** (`411ada54…`: 8 mutantes do executor recusados pela própria RPC; as 4 fixtures quebradas
derrubando exatamente um dos três números) e `006` **12/12**. Campanha de teste **`[TESTE] Conexões Karime – Legado –
Out/26`** (`c02d8568…`) construída com o "sim" da dona sobre a rodada `685ec17e`: **pausada**, 2 matrículas, `li_outbox`
vazio, os 4 md5 nos leads = os aprovados na revisão 2. Contratos **CX-61…CX-67**, integração e dívidas em
[`../../README.md`](../../README.md).
Decisões da dona (15/10, 7.1): **2 mensagens, 4 dias úteis**, nome **`[TESTE] Conexões Karime – Legado – Out/26`**, "sim" para
a carga. **Não foram escolha** (o motor vivo decide, CX-62–CX-64): o intervalo é **só o passo `wait`** — `content.days` não é
conferido para 1º grau no `ob_tick`; a janela é a do **mercado** da conta (a da campanha só vale para e-mail e para o
`wait`); o limite é `ceil(maior texto × 1,1)` por toque. **Desvio deliberado do texto abaixo:** `hard_bounced` **não** é
herdado (CX-65) — o `ob_tick` para a matrícula inteira com ele, e a decisão 4.1-e (CX-43) é que bounce de e-mail não diz
nada do LinkedIn.

## Visão geral

A etapa que entrega a rodada ao motor: campanha **`paused`**, um único remetente, sequência plana, a copy aprovada
gravada de um jeito que o `gen-li-copy` só **substitui**, lead próprio, carga por `ob_load_campaign` e o resumo de
confirmação do RF-30.

É a única etapa que pode mandar mensagem — e é por isso que a campanha nasce pausada e que a ativação fica na 9.0.
Aqui também mora a conferência da copy fixa, e **é aqui que estavam os dois furos mais graves do plano** (C1 e C2 da
revisão): o token com hífen que não é substituído e o `prompt_id` que ninguém citava. Os dois saem silenciosos — a
guarda aprovaria as duas falhas.

<skills>
### Conformidade com skills

- **`outbound-campaigns:criar-campanha-outbound`** — o roteiro de fases a espelhar, incluindo a Fase 7 (a conferência
  da copy fixa) escrita em 14/10.
- **`outbound-campaigns:motor-outbound-base`** — `contrato-motor.md` (tipos de toque, sender fixado na matrícula,
  janela por mercado) e `sql-receitas.md` §7 e §8.
- **`supabase-postgres-best-practices`** — RPC com `dry_run` default `true`, transação única.
</skills>

<requirements>
- **Campanha nasce `paused`** — `draft` **não** impede envio, e o loader cria matrícula `active` com
  `next_run_at=now()`.
- **Um único `ob_campaign_senders`**, com a conta da rodada (RF-02): `ob_load_campaign` faz **round-robin ponderado**
  entre os senders que encontrar. Sender é **fixado na matrícula** — trocar depois não vale para quem já entrou.
- **Sequência plana** (`linkedin_message` + `wait` + `end`), **cada toque com `content.language`** igual ao idioma da
  rodada.
- **A copy fixa exige TRÊS linhas por toque, não uma** (C2, provado no `ob_tick` e no `gen-li-copy` v38):
  1. `prompts(id='<prefix>_t<n>')` — **obrigatória mesmo em `template`**: o gerador busca `prompts` antes de olhar o
     modo e devolve **404** se não achar;
  2. `prompt_configs(prompt_id=…, channel='linkedin', mode='template', template_message='{<prefix>_t<n>}',
     msg_char_limit` **explícito** `= ceil(maior_texto × 1,1))`;
  3. **`ob_steps.content.prompt_id = '<prefix>_t<n>'`** — é daqui que o `ob_tick` copia `li_outbox.prompt_version`
     (`NULLIF(r_step.content->>'prompt_id','')`). **Sem isso o gerador cai em `li-offer-ai-v1`, que está em
     `mode='ai'` (conferido), e o modelo reescreve a mensagem aprovada** — e a guarda, que junta `prompt_configs` por
     `prompt_id`, diria `passos_template = 0` e `bloqueia = 0`.
- **O token NÃO pode ter hífen** (C1): `copy_slug_prefix = 'cx' || left(round_id::text, 8)`. A substituição do gerador
  é `/\{(\w+)\}/g` e `-` não é `\w`: com hífen, o token **sai literal para o prospect** e `ob_copy_fixa_status` — que
  espelha o mesmo regex — devolve `bloqueia = 0`. **A RPC recusa** construir se
  `template_message !~ '^\{\w+\}$'` ou se o token não casar com a chave gravada em `variables`.
- **O gerador corta em silêncio** no limite (`bodyText.slice(0, limit)`): limite baixo é mensagem truncada, não aviso.
- **Lead próprio, `people_id` nulo.** A feature **não** usa `ob-ingest-leads` nem Apollo: o dedup deles pode
  **reaproveitar linha antiga que já tem `people_id`** — e o gerador só lê `variables` quando `person_id` é nulo,
  senão manda **mensagem vazia**.
- **O lead novo herda a supressão da pessoa** (C3): se o casamento da 4.0 achou lead existente, copiar
  `do_not_contact`, `unsubscribed` e `hard_bounced` para a linha nova, **e** gravar
  `ob_suppression(type='linkedin_url')`. ⚠️ Conferido: `ob_suppression` tem 509 linhas, **todas `type='email'`, zero
  `linkedin_url`**, e a trava por valor do `ob_tick` no LinkedIn é `ob_is_suppressed(v_li_url,'linkedin_url')` — ou
  seja, hoje essa rede de segurança está **vazia** para este canal, e sem isso a meta "0 mensagens para quem pediu
  para não ser contatado" depende de um único casamento por URL.
- **Chave de copy namespaced por rodada:** `variables -> '<prefix>_t<n>'` com o texto **exato** (md5 igual ao aprovado
  na 6.0) e `variables._src = batch_label`.
- **A janela da campanha tem de ser explícita** (M10): sem definir, o default é `America/New_York` 9–18, que
  interseciona com 9–18 de São Paulo e manda mensagem fora da hora comercial de quem recebe. A conta da rodada é
  `market='br'`.
- **O intervalo da cadência tem dois mecanismos possíveis** — passo `wait` (relógio da campanha) e `content.days` do
  próprio toque (contado da criação do `li_outbox`). **Escolher um, registrar como contrato** e não misturar.
- **`ob_campaign_registry`**: a receita viva (§8 de `sql-receitas.md`) grava a campanha no registro, e o plano não
  dizia isso. Conferir o que a tabela espera e gravar.
- ⚠️ **Contrato CX-26:** a carga **reconfere** o RF-32 travando as linhas das rodadas concorrentes da mesma oferta e
  recusa o item já carregado por outra rodada — a triagem da 4.0 pode ter rodado antes da outra carga.
- **`ob_cx_build_campaign(p_round_id, p_cadencia, p_nome, p_dry_run default true)` é read-only em `dry_run`**. Depois
  do "sim", roda com `false`; a carga segue o par `ob_load_campaign(…, true)` → `(…, false)`.
- **`ob_copy_fixa_status` depois de carregar e antes do "sim", e a skill confere TRÊS números**, não um:
  `passos_template > 0` (senão o `prompt_id` está faltando), `bloqueia = 0` e `tokens` não vazio (senão o token não é
  substituível). O gatilho `002` **não está instalado** e, mesmo instalado, não cobriria ativar vazia e carregar
  depois.
- **Ritmo e janela como estão** (RF-29): teto da conta (`daily_message_cap`), **dividido com o que já estiver no ar**;
  nunca subir teto para a rodada andar.
- **`ob_cx_status(p_round_id)`** devolve o resumo do RF-30: conta e remetente, oferta, quantas pessoas, idioma,
  cadência, teto diário, **em quanto tempo a lista esgota**, quantos foram suprimidos e por quê, e quantos estão em
  outra campanha.
</requirements>

## Subtarefas

- [x] 7.1 Fixar com a dona: cadência (quantos toques, qual intervalo **e qual mecanismo**), `msg_char_limit`, nome da
  campanha e a janela. Registrar como contratos.
- [x] 7.2 Reler no banco o que a receita viva grava (`ob_campaign_registry`, §8) e o que o `ob_tick` lê de
  `ob_steps.content` para o ramo LinkedIn.
- [x] 7.3 `ob_cx_build_campaign`: campanha `paused`, sender único, sequência com idioma, **as três linhas por toque**,
  lead próprio com `people_id` nulo e supressão herdada, `variables` namespaced, registro — tudo em uma transação,
  com as recusas (token inválido, limite menor que o texto, `people_id` não nulo).
- [x] 7.4 Integração com `ob_load_campaign` (dry-run → real), carimbo de `lead_id` nos itens e gravação de
  `ob_suppression(type='linkedin_url')`.
- [x] 7.5 `ob_cx_status` com os nove itens do RF-30.
- [x] 7.6 Suíte de banco: `dry_run` read-only, sender único, idioma em todo toque, as três linhas presentes, token sem
  hífen **e** o caso com hífen recusado, limite explícito, `people_id` nulo, texto byte a byte, supressão herdada,
  idempotência.
- [x] 7.7 Conferência de ponta: os três números em `ob_copy_fixa_status` na campanha construída, e em fixtures
  quebradas de propósito — sem `prompt_id`, com token com hífen, com limite baixo e com `people_id` preenchido.
- [x] 7.8 Snapshots, `INDEX.md` e contratos no `conexoes/README.md`.

## Detalhes de implementação

Ver `techspec.md` § "Principais interfaces", § "Modelos de dados → Chave-copy" (reescrita com as três linhas), §
"Considerações técnicas → decisões 1, 5, 6 e 7" e § "Riscos conhecidos". As receitas de campanha estão em
`.../motor-outbound-base/references/sql-receitas.md` (§7 a conferência, §8 o registro); a trava e sua suíte, em
`../../001_ob_copy_fixa_status.sql` e `../../003_ob_copy_fixa.test.sql`.

## Critérios de sucesso

- A campanha existe, está **`paused`**, com **um** sender, cadência pedida, idioma em **todo** toque, janela
  explícita e `msg_char_limit` maior que o maior texto.
- **As três linhas existem por toque**, e a fixture sem `prompt_id` é recusada pela RPC — não descoberta depois.
- O token é `{cx<8 hex>_t<n>}`, casa com `^\{\w+\}$`, e a tentativa com hífen é **recusada**.
- Todos os leads criados têm `people_id` nulo, a chave namespaced com texto **idêntico por md5** ao aprovado na 6.0, e
  a supressão herdada de quem já existia no pool.
- `ob_copy_fixa_status` devolve `passos_template > 0`, `bloqueia = 0` e `tokens` não vazio; cada fixture quebrada
  derruba **exatamente um** desses números.
- `dry_run` não escreve nada; a carga real matricula exatamente as pessoas aprovadas.
- **Nada sai**: ao fim da tarefa, a campanha segue pausada e `li_outbox` da campanha está vazio.

## Testes da tarefa

- [x] **Testes unitários** — banco: `dry_run` read-only; recusa com dois senders; toque sem idioma; **toque sem
  `prompt_id`**; **token com hífen**; limite menor que o maior texto; `people_id` não nulo; `variables` sem a chave;
  supressão herdada; idempotência; `ob_cx_status` com rodada sem item e com itens.
- [x] **Testes de integração** — par `ob_load_campaign(…, true)` → `(…, false)` com a campanha ainda `paused`; os três
  números de `ob_copy_fixa_status` nas quatro fixtures quebradas (7.7); `ob_is_suppressed(url,'linkedin_url')`
  devolvendo `true` para quem herdou supressão; `ob_campaign_funnel`/`ob_campaign_metrics` reconhecendo a campanha
  (RF-31).
- [ ] **Testes E2E** — não se aplica nesta tarefa; a prova byte a byte até `li_outbox_steps.body_text` é a 9.0.

## Arquivos relevantes

- `techspec.md` § "Principais interfaces" · "Chave-copy" · decisões 1/5/6/7 · "Riscos conhecidos".
- `revisao-do-plano.md` — C1 (token), C2 (`prompt_id`), C3 (supressão), M10 (janela), M11 (intervalo), registro.
- `../../001_ob_copy_fixa_status.sql` · `../../003_ob_copy_fixa.test.sql` · `../../002_ob_copy_fixa_guard.sql` (dívida).
- `../../fase2/edge-functions/gen-li-copy/index.ts` — ⚠️ o snapshot local é **v29** e o publicado é **v38**; a verdade
  é o publicado (`get_edge_function`).
- **Criados (proposta):** `../../020_ob_cx_build_campaign.sql` + `.test.sql` · `../../021_ob_cx_status.sql` +
  `.test.sql`.

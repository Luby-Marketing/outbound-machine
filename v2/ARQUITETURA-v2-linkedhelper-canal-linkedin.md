# ARQUITETURA v2 — CANAL LINKEDIN VIA LINKEDHELPER
### Coexistência independente com v1/Lemlist (à la carte) · modelo assíncrono (CSV + webhook) · Supabase como source of truth

> ⚠️ **SUPERSEDED (29/06/2026).** Decidido migrar o canal LinkedIn do v2 para o **Unipile** (push síncrono REST + webhooks, nuvem, sem CSV/import manual). Arquitetura vigente: **`ARQUITETURA-v2-unipile-canal-linkedin.md`**. Este documento fica como **registro da avaliação** (alternativa rejeitada no ADR-002) — não usar para build.

> **O que é este documento:** o desenho arquitetural para introduzir o **LinkedHelper** como executor do braço de **LinkedIn**, mantendo o worker **Lemlist (v1)** vivo e religável. Escrito para ser autocontido. Decisões base já travadas (Seção 1). Itens a verificar antes do build na Seção 12.
> **Gerado em:** 28/06/2026. Preços/limites do LinkedHelper podem mudar — reconfirmar antes de decidir custo.

---

## 0. Nomenclatura (como ler este doc)

A conta acumulou três "versões" que se confundem. Fixando os nomes deste doc:

| Rótulo | O que é | Estado |
|---|---|---|
| **v.0** | Branch roxo desativado do worker n8n: pipeline de **e-mail com copy de IA** (subject+body), push síncrono pro Lemlist. | Desativado (referência histórica) |
| **v1-worker** | Branch ativo do worker "US - Linkedin/Email Campaign - Talent Pool": **Lemlist**, template no Lemlist, push síncrono (lead + variáveis), marca `sent` na hora. | **Ativo — não será descartado** |
| **v2-worker** | **NOVO.** Braço de **LinkedIn via LinkedHelper**, assíncrono (gera CSV → import → webhook de volta). É o objeto deste documento. | A construir |
| **Cérebro (Card 1)** | Método de geração de copy único por IA (3 contextos → 1 mensagem). Mora no `v2/` (HANDOFF + runbook). No v2 a geração roda **inline no worker** (modelo v.0), não como serviço externo. | Em build |

> **Decisão de topologia (sua):** *"o v2 vai morar ali, mas independe do v1, cada um é um... não precisam trabalhar juntos"* → **coexistência independente (à la carte)**: v1 e v2 são subsistemas **autônomos e intercambiáveis** na mesma instância n8n. Liga-se **um OU outro** conforme a necessidade; **não** rodam coordenados como um único fluxo multicanal. O único elo é passivo — ambos leem o mesmo upstream no Supabase, cada um no seu fluxo.

Relação com os docs existentes:
- `campanhas/talent-pool/_historico/Arquitetura Supabase — Campanha de Oferta (Talent Pool).md` → pipeline medalhão + v1-worker. **Permanece a verdade do upstream.**
- `campanhas/talent-pool/_historico/HANDOFF-outbound-personalizado-talent-specialists.md` e `campanhas/talent-pool/_historico/runbook-cards-1-2-execucao.md` → o cérebro (Card 1) + senders (Card 2). **Este doc consome o output deles.**

---

## 1. Decisões travadas (base do desenho)

| # | Decisão | Escolha | Implicação arquitetural |
|---|---|---|---|
| 1 | **Topologia de canais** | Coexistência independente (à la carte): v1 e v2 autônomos na mesma instância n8n, usados **um OU outro** | LinkedIn sai do Lemlist e vira subsistema próprio e autônomo. Não há orquestração multicanal entre eles — isso é **não-objetivo**, não custo (ver Seção 9). |
| 2 | **Runtime do LinkedHelper** | **Desktop local (Windows)** | Máquina precisa ficar ligada durante as campanhas. n8n (cloud) **não** escreve no disco local → CSV trafega via Storage/Drive/e-mail; humano baixa e importa. |
| 3 | **Entrada de leads (CSV)** | **Faseado**: manual no MVP, automatizar depois | Loop aberto no MVP (humano importa). Fase 1 fecha o loop (file-watch/UI automation no desktop). |
| 4 | **Seats (volume)** | **2–3 contas** (time Talent / Talent Specialists) | Teto ~50–75 conexões/dia somadas. Exige LinkedHelper **Pro por seat** (webhook ilimitado). Export gera **1 CSV por sender**. |

---

## 2. Princípio arquitetural central: a inversão

O v1 é **orquestração por push síncrono**: o n8n *comanda* o Lemlist e recebe o `_id` na hora, marcando `sent` no mesmo passo. O LinkedHelper **não tem** push de lead, nem push de variável por API, nem resposta síncrona. Logo, o v2 **inverte o fluxo de controle**:

```
v1 (Lemlist)        n8n COMANDA ──push──►  Lemlist          (síncrono; sent na hora)
v2 (LinkedHelper)   n8n PUBLICA ──CSV──►  LinkedHelper ──webhook──►  n8n   (assíncrono; sent vem depois)
```

Três pilares de design que decorrem disso:

1. **Supabase é o único elo — e passivo.** Os dois braços não se conhecem nem se coordenam nem trocam dados entre si; cada um lê o upstream do Supabase no seu próprio fluxo. Ligar o v2 não exige o v1 (e vice-versa). É coexistência, não coordenação.
2. **Anti-Corruption Layer (ACL) fina em volta do LinkedHelper.** Toda a fragilidade do app desktop (CSV manual, sem `_id`, webhook atrasado) fica isolada em **dois nós de borda**: o *Exporter* (Supabase→CSV) e o *Reconciler* (webhook→Supabase). O resto do sistema não enxerga LinkedHelper.
3. **Ledger assíncrono dedicado.** O v2 ganha sua **própria tabela de outbox** (`lh_outbox`), separada do `people.offer_status` que o v1 usa. Assim os dois workers nunca disputam o mesmo campo de estado.

---

## 3. Topologia do sistema (visão de alto nível)

```
                          ┌──────────────────────────────────────────────┐
                          │                 SUPABASE (SoT)                │
                          │  pipeline medalhão  ·  people/targets/jobs    │
                          │  outbound_copy (gold, Card 1)  ·  lh_outbox   │
                          └───────────────▲───────────────────▲──────────┘
                                          │                   │
             stage + copy (compartilhado) │                   │ stage + copy (compartilhado)
                                          │                   │
        ┌─────────────────────────────────┴───┐     ┌────────┴──────────────────────────────┐
        │            v1-WORKER (n8n)            │     │             v2-WORKER (n8n)            │
        │  Get queued → lock → (copy) → PUSH    │     │  Exporter:  Get copy_ready → CSV/seat │
        │  Add lead + variáveis  ──síncrono──►  │     │  ───────────────────────────────────► │
        │            LEMLIST (cloud)            │     │  Reconciler: Webhook ◄── LinkedHelper │
        │   e-mail (+ LinkedIn, hoje)           │     │             (desktop, local)          │
        └───────────────────────────────────────┘     └────────────────────────────────────────┘
                       │                                          │            ▲
                       ▼                                          ▼            │ Send person / Send replied
              envio e replies (Lemlist)                 CSV (Storage/Drive) ───┘  (webhooks de saída)
                       │                                          │
                       └──────────────► DISCORD (router) ◄────────┘
                                   Wagner / Maise fecham
```

**Coexistência, não coordenação:** os dois moram na mesma instância n8n e leem o mesmo Supabase, mas são **autônomos e usados à la carte** — liga-se um OU outro; não rodam como um pipeline multicanal único (no diagrama, os dois caminhos existem, mas não correm em paralelo coordenado). O v1-worker fica como está. O v2-worker é composto por **dois sub-fluxos** (Exporter e Reconciler) — porque o ciclo é assíncrono e quebrado por um passo manual no meio.

---

## 4. Modelo de dados do v2

Princípio: v2 é **autônomo e gera a copy no próprio worker** (como o v.0 fazia para e-mail). Por isso, **uma única tabela-ledger (`lh_outbox`) guarda a história inteira de cada outreach**: a proveniência da geração (inclusive o **prompt exato** usado), a copy enviada, o estado de execução e a **resposta do lead**. Um registro = a história completa — exatamente o que a futura função de insights precisa (resposta × copy × prompt num lugar só, sem join).

> ⚠️ Não toca no `people.offer_status` (do v1). **Nomes são proposta** — confirmar os reais na base **antes** de qualquer DDL/DML (*validar-antes-de-escrever*).

### 4.1 `lh_outbox` (NOVA) — ledger único do canal LinkedIn
Uma linha por (pessoa × tentativa de outreach LinkedIn). É o coração assíncrono do v2.

**Identidade / alvo**
| Campo | Tipo | Notas |
|---|---|---|
| `id` | uuid (PK) | **é o `correlation_id`** que viaja no CSV (coluna `cid`) e volta no webhook |
| `person_id` | fk → people | quem |
| `linkedin_url` / `linkedin_url_norm` | text | alvo + versão normalizada (chave de reconciliação de fallback) |
| `sender_seat` | text | qual Talent Specialist disparou (ex.: `carol`, `seat_2`) |
| `csv_batch_id` | text | lote/dia do export |

**Geração da copy — proveniência (habilita a função de insights)**
| Campo | Tipo | Notas |
|---|---|---|
| `prompt_version` | text | rótulo/versão do prompt (agrupador) |
| `prompt_rendered` | text | **o prompt completo, com as variáveis já preenchidas, exatamente como foi enviado ao LLM** |
| `prompt_inputs` | jsonb | os 3 contextos normalizados que entraram (vaga / pessoa / cv) |
| `llm_model` | text | modelo usado (ex.: `gemini-flash` via OpenRouter) |
| `llm_raw_output` | jsonb | saída crua do LLM antes do parse (opcional) |
| `elementos_usados` | jsonb | elementos de conexão citados na copy |
| `generated_at` | timestamptz | quando a copy foi gerada |

**Copy enviada (formato LinkedIn)**
| Campo | Tipo | Notas |
|---|---|---|
| `connection_note` | text | nota de **convite** ≤ **300 chars** |
| `first_message` | text | 1ª mensagem após aceite (curta) |
| `char_count_note` / `char_count_msg` | int | validação programática |
| `language` | text | `pt-BR` / `en-US` |

**Estado / execução**
| Campo | Tipo | Notas |
|---|---|---|
| `status` | text | máquina de estados (Seção 5) |
| `exported_at` / `sent_at` | timestamptz | saída no CSV / confirmação do webhook |
| `locked_at` / `locked_by` | — | lock atômico do Exporter |
| `error_reason` | text | quando `error`/`review` |

**Resposta do lead (volta pelo webhook)**
| Campo | Tipo | Notas |
|---|---|---|
| `replied_at` | timestamptz | quando o webhook "replied" disparou |
| `reply_text` | text | **a resposta do lead, salva quando retorna** |
| `webhook_raw` | jsonb | payload cru (LGPD: guardar só o necessário) |

> **Por que guardar o `prompt_rendered` por linha:** a função de insights (Card 4, futura) vai cruzar **resposta do lead × copy enviada × prompt usado** e sugerir como melhorar o prompt. Guardar o prompt **exato** (não só a versão) torna a análise determinística e reproduzível: `prompt_version` agrupa, `prompt_rendered` explica. Custo é baixo (texto); o valor pro aprendizado é alto.

### 4.2 Geração acontece no worker (modelo v.0)
Como no v.0 (que gerava subject+body inline no n8n), o **v2-worker gera a copy de LinkedIn dentro do próprio fluxo** — não depende de um lote pré-gerado externo. Sub-fluxo (parte do Exporter, antes de montar o CSV), espelhando o v.0 e adaptado ao formato LinkedIn:

```
Get queued (lh_outbox) → map_prompt_vars → LLM Chain (Gemini Flash / OpenRouter)
  → Humanizer (remove tells de IA) → Validate (nota ≤300, mensagem curta, sem link, CTA-pergunta)
  → grava em lh_outbox: connection_note, first_message, prompt_version, prompt_rendered,
    prompt_inputs, llm_model, elementos_usados, generated_at  →  status = copy_ready
```

Diferença-chave vs v.0: além da copy, **grava-se o `prompt_rendered`** (matéria-prima da função de insights) e o validador troca o formato e-mail (subject 4–8 palavras / body 80–130 palavras) pelo formato LinkedIn (nota ≤300 chars / mensagem curta / sem link na 1ª / CTA = pergunta).

### 4.3 (opcional) `outbound_copy` — gold do Card 1
Se um dia a geração for centralizada no gerador standalone do Card 1 (em vez de inline no worker), os mesmos campos de geração/copy/proveniência migram para `outbound_copy` e o `lh_outbox` referencia por fk (`outbound_copy_id`). Hoje, com a geração no worker (modelo v.0), o `lh_outbox` basta sozinho.

### 4.4 `messages_received` (JÁ EXISTE) — inbox unificado de respostas (multi-fonte)
Tabela central onde **todas as respostas recebidas são gravadas, de qualquer fonte** (Lemlist e outras). O v2 grava aqui **também** (além do `lh_outbox.reply_text`), pra que a resposta do LinkedIn entre no mesmo lugar das demais, no formato que o time já usa. Ela já guarda **tanto a resposta quanto a abordagem enviada** (`approach_*`) e uma classificação de interesse por IA (`ai_interest*`).

Colunas reais (confirmadas na base — projeto nearsmart) e o que o v2 grava em cada uma no evento de resposta:

| Coluna (real) | Tipo | v2 grava |
|---|---|---|
| `reply_key` | text **NOT NULL** | chave idempotente da resposta (ex.: `lh:` + `cid` [+ id da msg do webhook]) — evita duplicar |
| `channel` | text | `'linkedin'` |
| `lead_id` | text | `cid` = `lh_outbox.id` (**elo de volta pro ledger**) |
| `contact_id` | text | `person_id` |
| `first_name` / `last_name` / `company` | text | do `lh_outbox`/webhook |
| `linkedin_url` | text | do `lh_outbox` |
| `reply_at` | timestamptz | `replied_at` (do webhook) |
| `reply_message_text` | text | **a resposta do lead** |
| `reply_type` | text | `'linkedin_reply'` |
| `send_user_name` | text | `sender_seat` (qual Talent Specialist) |
| `campaign_name` | text | ex.: `'v2_linkedhelper_talent_pool'` |
| `approach_message_text` | text | a copy enviada (`connection_note` / `first_message`) |
| `approach_template_name` | text | `prompt_version` |
| `approach_type` | text | `'linkedin_invite'` (ou `'linkedin_message'`) |
| `approach_sent_at` | timestamptz | `sent_at` |
| `ai_interest` / `ai_interest_level` | text / smallint | nulo no MVP; preenchido depois pelo classificador/insights |
| `updated_at` | timestamptz | `now()` |

Colunas sem correspondência no v2 (ficam nulas): `activity_id`, `message_id`, `email`, `reply_subject`, `reply_message_html`, `sequence_tested`, `followup_*` (são de e-mail/Lemlist ou de etapas posteriores).

> **Divisão de responsabilidade (importante):**
> - `messages_received` = **inbox unificado multi-fonte** (resposta + abordagem + interesse-IA), formato compartilhado com Lemlist e outras origens. **Não** tem coluna de prompt.
> - `lh_outbox` = **ledger do v2** com a **proveniência da geração**, incluindo o `prompt_rendered` (que `messages_received` não guarda).
> - **Elo:** `messages_received.lead_id = lh_outbox.id` (`cid`). A função de insights (Card 4) junta os dois: prompt (de `lh_outbox`) + resposta/interesse (de `messages_received`).

---

## 5. Máquina de estados assíncrona (v2)

O "sent" **não vem mais de uma resposta de função** — vem de um webhook minutos/horas depois. Prefixo `lh_`/coluna `lh_outbox.status`:

```
                         (stage upstream)     (worker: LLM gera + humaniza + valida; grava prompt_rendered)
   [ queued ] ───────────────────────────► [ copy_ready ]
                                                  │  Exporter: entra no CSV do dia
                                                  ▼
                                            [ exported ] ─────────────────┐
                                                  │                       │ (timeout sem webhook → review)
                       webhook "Send person"      ▼                       ▼
                       (após passo de convite) [ sent ]               [ review ]
                                                  │
                          (opcional) aceite ──►[ accepted ]
                                                  │
                       webhook "Send replied"     ▼
                                            [ replied ] ──► Discord ──► Wagner/Maise
                                                  
   Qualquer etapa com falha → [ error ]  (copy inválida, URL ruim, import rejeitado)
```

Estados mínimos (MVP): `queued → copy_ready → exported → sent → replied` + `error` + `review`.
Estados opcionais (fase 2): `accepted`, `messaged` (se houver passo de 1ª mensagem pós-aceite com webhook próprio).

**Regras de transição (idempotência):**
- Exporter só consome `copy_ready` e move atomicamente para `exported` (lock). Reexecutar não reexporta.
- Reconciler nunca **rebaixa** estado: `exported→sent→replied` só avança. Webhook repetido é no-op.
- `review` é o destino de quem ficou `exported` além do SLA sem retorno (Seção 7.3).

---

## 6. Contrato do CSV (Supabase → LinkedHelper)

O Exporter (n8n) monta o CSV. Colunas pensadas para o **template do LinkedHelper** referenciar (`{{coluna}}`):

| Coluna CSV | Origem | Uso no LinkedHelper |
|---|---|---|
| `linkedin_url` | `people.linkedin_url` | alvo do convite/mensagem |
| `first_name` | `people.first_name` | personalização |
| `last_name` | `people.last_name` | personalização |
| `company` | `targets.name` | personalização |
| `cid` | `lh_outbox.id` | **correlation_id** — chave de reconciliação (ver 7.2) |
| `connection_note` | `lh_outbox.connection_note` | corpo do **convite** (`{{connection_note}}`) |
| `first_message` | `lh_outbox.first_message` | 1ª mensagem (`{{first_message}}`) |
| `language` | `lh_outbox.language` | roteamento PT-BR / EN-US |

**Particionamento por sender (Seção 8):** o Exporter gera **um CSV por seat** (1 licença LinkedHelper = 1 conta LinkedIn = 1 campanha). O `sender_seat` define em qual arquivo a linha cai; **não precisa ser coluna importada**.

**Entrega do arquivo (runtime = desktop local):** n8n (cloud) **não** acessa o disco local. Opções, em ordem de simplicidade:
1. n8n grava o(s) CSV(s) no **Supabase Storage** (bucket `lh-exports`, privado) → humano baixa → importa no app.
2. Google Drive / e-mail (mesma ideia).

---

## 7. Contrato dos webhooks (LinkedHelper → n8n → Supabase) + reconciliação

A saída do LinkedHelper é o ponto **forte** da integração (webhook nativo). Dois gatilhos:

### 7.1 Os dois webhooks
| Ação no LinkedHelper | Quando dispara | n8n faz |
|---|---|---|
| **`Send person to webhook`** | colocada **logo após o passo de convite/mensagem** no workflow da campanha | `lh_outbox.status = 'sent'`, `sent_at = now()` |
| **`Send replied to Webhook`** | assim que detecta resposta | **dual-write:** (a) `lh_outbox` → `status='replied'`, `replied_at`, `reply_text` (+ `webhook_raw`); (b) **insere a resposta no inbox unificado `messages_received`** (Seção 4.4); e **dispara Discord** |

> Onde a ação `Send person` é posicionada **define o que "sent" significa**. MVP: posicionar após o envio do convite → `sent` = "convite enviado".

### 7.2 Reconciliação — o problema do `_id` que sumiu (CRÍTICO)
Sem retorno síncrono, é preciso casar o webhook de volta com a linha certa do `lh_outbox`. Estratégia em camadas:

1. **Primária — `cid` (correlation_id):** mandamos `lh_outbox.id` na coluna `cid` do CSV. **SE** o LinkedHelper ecoar variáveis custom no payload do webhook, casamos por `cid` (à prova de bala).
   - ⚠️ **A verificar (Seção 12):** confirmar que `Send person to webhook` inclui colunas custom do CSV no payload. **É a maior incógnita do desenho.**
2. **Fallback — `linkedin_url_norm`:** normalizamos a URL (lowercase, sem protocolo/`www`, sem barra final/query, manter `/in/<slug>`) na ida e na volta, e casamos por ela.
3. **Conflito/ambiguidade:** se nenhuma casar (ou casar várias) → `status = 'review'` + log; nunca adivinhar.

### 7.3 Timeout / SLA
Um job diário varre `exported` há mais de **N dias** (ex.: 3–5) sem `sent` → marca `review` (provável: não importado, perfil inválido, ou limite diário comeu a fila). Evita leads presos em silêncio.

---

## 8. Throughput e throttle (2–3 seats)

Descompasso estrutural: o v1 puxa lotes de até **300**; o LinkedIn seguro é **~20–25 conexões/dia/conta**. Logo o v2 **não** puxa 300 — puxa o teto diário do canal.

```
teto_diário_v2 = Σ (cap_por_seat)        ex.: 3 seats × 20 = 60/dia
```

- **Exporter (cron diário, antes do expediente):** pega até `teto_diário` linhas em `copy_ready`, distribui **round-robin entre os seats** (mesma lógica balanceada do `classify`/multi-candidato do v1), gera **1 CSV por seat**, move para `exported`.
- Cada seat importa o seu CSV na sua campanha LinkedHelper; o app dripa no ritmo seguro dele.
- **Aquecimento (Card 2):** seats novos entram com cap menor e sobem gradual; Carol (Recruiter, créditos sobrando) = maior cadência.
- **Plano:** com 2–3 seats perto de 20/dia cada, o limite de webhook do **Standard (20/dia)** estoura → **Pro por seat é obrigatório** para rastreio confiável (ver Seção 11).

---

## 9. Roteamento de resposta e reply detection

Como v1 e v2 são usados **à la carte** (não em paralelo), cada um tem seu próprio caminho de resposta — e isso é esperado, não um problema. Respostas de e-mail vêm do Lemlist (v1); respostas de LinkedIn vêm do webhook do LinkedHelper (v2). O Discord é o **utilitário comum** que recebe as duas fontes, sem acoplar os workers:

```
reply e-mail (Lemlist)      ─┐
                             ├─► n8n (normaliza) ─► DISCORD (canal outbound) ─► Wagner / Maise fecham
reply LinkedIn (LinkedHelper)┘                       + grava em messages_received (inbox unificado) + lh_outbox
```

- **`messages_received` é o inbox unificado** — todas as respostas (Lemlist, LinkedHelper, futuras fontes) caem nele no mesmo formato (Seção 4.4). É convergência **só de dados** (um lugar pra ler tudo); os workers seguem desacoplados em runtime.
- O notificador Discord (já validado no Card 2) passa a cobrir **as duas fontes**.
- **Dedup entre canais (baixa prioridade agora):** como normalmente se roda **um worker por vez**, a mesma pessoa não é atingida nos dois canais ao mesmo tempo. A questão "pessoa pode estar em v1 e v2" só importa **se** um dia rodarem sobre audiências sobrepostas — aí define-se a regra. Não é bloqueante para o desenho (ver Seção 12 #5).

---

## 10. Fases de rollout

| Fase | Escopo | Loop |
|---|---|---|
| **0 — MVP manual** | Exporter (Supabase→CSV→Storage) + import manual no app + Reconciler (webhooks→Supabase). Copy revisada 100% / amostra forte. | **Aberto** (humano importa) |
| **1 — Fechar o import** | Como runtime é **desktop local**: file-watch numa pasta + auto-import, **ou** UI automation, **ou** (se existir) import-from-URL/Sheet do LinkedHelper (verificar). | Semi-fechado |
| **2 — Insights (Card 4)** | Rotina futura cruza **resposta do lead (`reply_text`) × copy enviada × `prompt_rendered`/`prompt_version`** e sugere como melhorar o prompt; grava `insights`. Os campos de proveniência do `lh_outbox` (4.1) já gravam tudo que ela precisa. | Aprendizado |

> Ordem do Rodrigo (*"faz isso primeiro, depois cria o robô"*) e a sua decisão #3 batem com começar na Fase 0.

---

## 11. Custos (LinkedHelper)

| Item | Standard ($15/mês) | **Pro ($45/mês)** |
|---|---|---|
| Webhook/dia | 20 perfis | **ilimitado** |
| Ações avançadas/dia | 20 | ilimitado |
| Serve ao nosso caso? | ❌ estoura com 2–3 seats perto do limite | ✅ |

- **Necessário:** **Pro × nº de seats** (1 licença = 1 conta). 2–3 seats → **$90–135/mês** (anual: ~$50–75/mês).
- Trade-off vs Lemlist: ganha-se profundidade de ações LinkedIn + custo de canal menor; perde-se a sequência multicanal unificada e ganha-se a operação de máquina ligada + import manual (no MVP).

---

## 12. Riscos e itens a VERIFICAR antes do build

| # | Item | Por que trava | Como verificar |
|---|---|---|---|
| 1 | **`Send person to webhook` ecoa colunas custom (`cid`)?** | Define se a reconciliação é à prova de bala (cid) ou só por URL (frágil). **Maior incógnita.** | Teste real: 1 perfil com `cid`, inspecionar o payload no n8n. |
| 2 | **LinkedHelper importa de URL/Google Sheet?** | Se sim, a Fase 1 fecha o loop sem UI automation. | Doc/suporte LinkedHelper. |
| 3 | **Webhook 20/dia (Standard) vs 2–3 seats** | Confirma se Pro é mesmo obrigatório por seat. | Pricing + teste. |
| 4 | **Nomes reais** de tabelas/colunas no Supabase | Regra de ouro: validar-antes-de-escrever. | `list_tables` / `SELECT count(*)`. |
| 5 | **Dedup entre canais (só se rodarem juntos)** | Como v1/v2 são à la carte, só importa se um dia rodarem sobre audiências sobrepostas. **Não bloqueia** o build do v2. | Decisão de negócio quando/se o cenário surgir. |
| 6 | **Posição da ação `Send person`** no drip | Define o significado de `sent` (convite vs aceite vs mensagem). | Config no app. |
| 7 | **Convite (nota ≤300) vs InMail/mensagem** por grau de conexão | Muda o formato da copy (prompt/validador do Card 1 p/ LinkedIn). | Regra do canal + perfil do seat (Recruiter da Carol muda o jogo). |
| 8 | **Desktop sempre ligado** (runtime local) | Se a máquina dorme, o drip e os webhooks param. | Definir máquina/horário; reavaliar VPS se virar gargalo. |
| 9 | **Construção do `reply_key`** (idempotência em `messages_received`) | Evita gravar a mesma resposta 2x; depende do que o webhook fornece (tem id de mensagem?). | Inspecionar payload no mesmo teste do #1. |

---

## 13. ADR-001 — Adotar LinkedHelper como subsistema assíncrono de LinkedIn (v2), preservando o v1/Lemlist

- **Status:** Aceito (decisões base travadas 28/06/2026). Itens da Seção 12 em aberto não bloqueiam o desenho, só o build.
- **Contexto:** O v1 depende de 3 capacidades do Lemlist (push de lead, push de variável por lead, resposta síncrona) que o LinkedHelper não tem (app desktop, sem API de entrada). Trocar 1:1 é impossível.
- **Decisão:** Não substituir o Lemlist. Adicionar o **v2-worker** como subsistema **assíncrono e autônomo** (CSV de saída + webhook de retorno), isolado por uma ACL fina (Exporter + Reconciler), com **ledger próprio (`lh_outbox`)**. v1 e v2 **coexistem de forma independente** (à la carte: liga-se um OU outro), tendo como único elo passivo o upstream no Supabase; o gerador de copy (Card 1) é **reutilizável** por ambos, não um acoplamento. Runtime desktop local, 2–3 seats, import manual no MVP.
- **Consequências (+):** v1 intacto e religável; v2 totalmente desacoplado (pode evoluir/quebrar sem afetar o v1); copy de IA por pessoa preservada (vira coluna de CSV em vez de variável de API); profundidade de ações LinkedIn; custo de canal menor.
- **Consequências (−):** não há sequência multicanal unificada entre os dois — mas isso é **não-objetivo** dado o uso à la carte; introduz passo manual (import) e dependência de máquina ligada; reconciliação sem `_id` exige correlation key robusta; webhook atrasado (estado eventualmente consistente).
- **Alternativas descartadas:** (a) trocar Lemlist por LinkedHelper no mesmo loop síncrono — impossível; (b) multicanal por pessoa coordenado nos dois lados — complexidade alta, fica para depois; (c) manter tudo no Lemlist — não atende ao objetivo de mover o LinkedIn para executor mais robusto/barato.

---

## 14. Recursos / IDs (preencher no build)

| Recurso | Valor |
|---|---|
| Projeto Supabase | `nearsmart` (`pbvjsixlqnuzcnqahbxu`, us-east-2) |
| n8n host | `n8n.srv860950.hstgr.cloud` (⚠️ MCP read-only → edição manual na UI) |
| Worker (canvas) | "US - Linkedin/Email Campaign - Talent Pool" (v1 + v2 no mesmo canvas) |
| Campanha Lemlist (v1) | `cam_3fJkK7HwYAXbC5DFA` |
| LLM | OpenRouter / Gemini Flash |
| Bucket CVs | `offer-cvs` (público) |
| Bucket export v2 (proposto) | `lh-exports` (privado) |
| LinkedHelper | desktop Windows · Pro × {2–3} seats · 1 licença = 1 conta |
| Router de resposta | Discord (canal outbound) → Wagner / Maise |
| Inbox de respostas | `messages_received` (já existe; multi-fonte; v2 faz dual-write) |

---

*Documento de arquitetura — Time Growth Luby. v2 (LinkedHelper). Próximo passo: fechar os itens da Seção 12 (em especial #1 e #5) e detalhar os dois sub-fluxos n8n do v2-worker (Exporter e Reconciler).*

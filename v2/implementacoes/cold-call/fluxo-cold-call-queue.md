# Fila de Cold Call (`cold_call_queue`) — Fluxo técnico e de usuário

> Documento dedicado à **lista de ação `cold_call_queue`** da Jornada do Lead.
> Projeto Supabase **nearsmart** (`pbvjsixlqnuzcnqahbxu`). Snapshot: **09/10/2026**. Análise **somente leitura**.
> Faz parte da Jornada do Lead (ver `arquitetura-jornada-do-lead.md`); o motor de envio `ob_*` é outro sistema e aqui entra só como produtor de sinal.

---

## 1. O que é (em uma frase)

A `cold_call_queue` é uma **view** que transforma, em tempo real, os **leads de prospecção que esquentaram** (abriram muito e-mail ou aceitaram conexão no LinkedIn) numa **fila priorizada de ligação**, já **separada por mercado (BR/US)**, pronta para a BDR/SDR puxar e ligar.

Ela **não é um fluxo** (os 7 fluxos são Outreach, Formulário, Evento, BDR, LinkedIn, Site, YouTube). É uma **ação paralela** do fluxo **Outreach** — um *output* vivo que a jornada gera a partir do comportamento do lead, sem mover a fase dele.

**Agora:** ~**1.450 leads** na fila (1 linha por pessoa).

---

## 2. Visão de usuário — a jornada da pessoa até (e depois d)a ligação

Quem usa: **BDR/SDR** (quem liga) e **Marketing** (dono do funil, que acompanha). O lead não sabe que está numa fila — é uma mecânica interna.

```mermaid
flowchart TD
  A[Lead recebe cadência de prospecção<br/>e-mail + LinkedIn - motor ob_*] --> B{Esquentou?}
  B -->|abriu e-mail 3×+ OU aceitou LinkedIn| C[Entra na cold_call_queue<br/>separado por BR / US]
  B -->|não reagiu| A
  C --> D[BDR/SDR puxa a fila do seu mercado<br/>e liga]
  D --> E{Resultado da ligação}
  E -->|atendeu| F[BDR registra no HubSpot<br/>call / reunião]
  E -->|não atendeu| C
  F --> G[Vira sinal: coldcall.answered / meeting_scheduled]
  G --> H[Jornada move a fase<br/>Consideração → Engajamento/Intenção]
  H --> I[Lead SAI da cold_call_queue<br/>pois não está mais em Consideração]
```

Passo a passo, na linguagem do dia a dia:

1. **O lead esquenta.** Ele está sendo prospectado (e-mail/LinkedIn pelo motor de outbound). Em algum momento ele **abre o e-mail 3 vezes ou mais**, **ou aceita o convite de conexão no LinkedIn**.
2. **Ele aparece na fila.** Automaticamente, na hora, ele passa a figurar na `cold_call_queue`, no **balde do mercado dele** (BR, US, Outro ou "Sem país"), com o **motivo** pelo qual entrou ("aceitou conexão no LinkedIn", "abriu o e-mail 3×+", ou os dois).
3. **A BDR liga.** A pessoa responsável abre a fila do seu mercado (hoje pela aba do dashboard / consulta), vê nome, empresa, cargo, telefone, LinkedIn e o motivo, e faz a ligação.
4. **Registra o resultado no HubSpot.** Se atender/agendar, a BDR loga a `call`/`meeting` no HubSpot.
5. **A jornada reage sozinha.** No próximo ciclo, esse registro vira sinal (`coldcall.answered` → Consideração; `coldcall.meeting_scheduled` → Intenção) e a jornada **sobe o lead de fase**.
6. **O lead sai da fila.** Como a fila só contém quem está em **Consideração no Outreach**, assim que ele sobe para Engajamento/Intenção ele **deixa de aparecer** — a lista se limpa sozinha.

> ⚠️ **Importante para a operação:** ligar para alguém **não remove** a pessoa da fila por si só. Ela só sai quando (a) **sobe de fase** (ex.: a ligação atendida é registrada no HubSpot e vira `coldcall.answered`), ou (b) é higienizada (descadastro/`do_not_contact`/concorrente/interno). Uma ligação **não atendida e não registrada** mantém o lead na fila. Hoje não há no banco um controle de "já liguei e não atendeu" dentro da própria view.

---

## 3. Visão técnica — o pipeline de dados

```mermaid
flowchart LR
  subgraph ENGINE["Motor de outbound (ob_*) — OUTRO sistema"]
    OE[(outbound_events<br/>~159k)]
  end
  OE --> OS[/view outreach_signals<br/>normaliza sinais + categoria/]
  OJ[(outbound_journey)] --> CJO[/view current_journey_outbound<br/>fase atual/]
  PEOPLE[(people)] --> CJO
  OS --> CCQ[/view cold_call_queue/]
  CJO --> CCQ
  TARGETS[(targets<br/>empresa)] --> CCQ
  CCQ -->|read-only| DASH[Dashboard / BDR humano]
  CCQ -. não consumida por automação .-> X((nada))

  classDef eng fill:#eee,stroke:#999,color:#333;
  class OE eng;
```

**Tríade:** `fonte` (`outbound_events`, produzido pelo motor `ob_*`) → `sinal` (view `outreach_signals`) → `regra/seleção` (view `cold_call_queue`). A fila é **derivada**, recomputada a cada consulta (é uma view, não tem tabela própria nem job).

### 3.1 Dependências (upstream)

| Objeto | Papel | Dono |
|---|---|---|
| `outbound_events` | micro-eventos crus (abriu, clicou, aceitou convite) | **Motor de outbound** (interface) |
| `outreach_signals` | normaliza `outbound_events` em sinais canônicos (`opened`, `clicked`, `linkedin_accepted`…) e classifica `source_category` (`prospeccao`/`newsletter`/`imprensa`/`evento`) | Jornada |
| `current_journey_outbound` | fase atual de cada lead do lado outbound (última linha de `outbound_journey`) | Jornada |
| `people` | dados do lead (nome, telefone, cargo, LinkedIn, país, flags) | Motor de outbound (carga) |
| `targets` | empresa do lead (nome) | Motor de outbound |

### 3.2 Consumidores (downstream)

- **Nenhum objeto de banco** lê a `cold_call_queue` — verificado: não é referenciada por nenhuma **view** nem **função**, e **nenhum cron** a consome. Logo, é **read-only para consumo humano** (dashboard / export / ligação manual).
- O **handoff automático** para o HubSpot **NÃO** usa esta view — usa uma view separada e mais estrita (ver §6).

---

## 4. A definição da view, explicada

Reconstrução fiel (via `pg_get_viewdef`):

```sql
CREATE VIEW cold_call_queue AS
WITH sig AS (                                   -- (A) agrega os sinais de prospecção por pessoa
  SELECT s.person_id,
    count(*) FILTER (WHERE s.signal='opened'  AND s.source_category='prospeccao') AS email_opens,
    count(*) FILTER (WHERE s.signal='clicked' AND s.source_category='prospeccao') AS email_clicks,
    bool_or(s.signal='linkedin_accepted'      AND s.source_category='prospeccao') AS linkedin_accepted,
    max(s.event_ts) FILTER (WHERE s.source_category='prospeccao')                 AS last_signal_at
  FROM outreach_signals s
  GROUP BY s.person_id
)
SELECT cjo.person_id,
  COALESCE(NULLIF(p.first_name,''), split_part(cjo.name,' ',1)) AS first_name,
  cjo.name AS full_name,
  p.phones AS phone,
  cjo.email,
  t.name   AS company,
  p.role,
  p.linkedin_page,
  p.country,
  CASE                                          -- (C) baldes de mercado
    WHEN p.country = ANY(ARRAY['Brazil','Brasil'])                      THEN 'BR'
    WHEN p.country = ANY(ARRAY['United States','USA','US','Estados Unidos']) THEN 'US'
    WHEN p.country IS NULL OR p.country=''                              THEN 'Sem país'
    ELSE 'Outro'
  END AS market,
  sig.email_opens,
  sig.linkedin_accepted,
  CASE                                          -- (D) motivo legível
    WHEN sig.email_opens>=3 AND sig.linkedin_accepted THEN 'abriu 3×+ o e-mail e aceitou LinkedIn'
    WHEN sig.email_opens>=3                           THEN 'abriu o e-mail 3×+'
    WHEN sig.linkedin_accepted                        THEN 'aceitou conexão no LinkedIn'
    ELSE NULL
  END AS reason,
  sig.last_signal_at,
  cjo.entered_stage_at
FROM current_journey_outbound cjo
JOIN people  p ON p.id = cjo.person_id
LEFT JOIN targets t ON t.id = cjo.company_id
JOIN sig ON sig.person_id = cjo.person_id
WHERE cjo.stage_code='consideration'            -- (B) só quem está em Consideração…
  AND cjo.flow_code='outreach'                  --     …no fluxo Outreach
  AND COALESCE(p.is_internal,false)=false       -- (E) higiene: não é interno da Luby
  AND COALESCE(p.do_not_contact,false)=false    --     não pediu para não ser contatado
  AND COALESCE(t.name,'') !~~* '%concorrente%'  --     empresa não é concorrente
  AND (sig.email_opens>=3 OR sig.linkedin_accepted)  -- (F) gatilho de entrada
ORDER BY sig.last_signal_at DESC NULLS LAST;    -- (G) mais quente/recente primeiro
```

**Leitura por blocos:**
- **(A) `sig`** — para cada pessoa, conta aberturas e cliques de e-mail e se houve aceite de LinkedIn, **apenas** de sinais com `source_category='prospeccao'` (não conta newsletter, imprensa ou evento). `last_signal_at` = sinal de prospecção mais recente.
- **(B) Base** — parte de `current_journey_outbound` filtrando **fase = Consideração** e **fluxo = Outreach**. É isto que amarra a fila ao estágio certo do funil.
- **(C) Mercado** — deriva BR/US/Outro/"Sem país" do `people.country`.
- **(D) `reason`** — rótulo humano do porquê o lead entrou.
- **(E) Higiene** — exclui interno, `do_not_contact` e empresa com "concorrente" no nome.
- **(F) Gatilho** — entra quem **abriu e-mail ≥ 3×** **OU** **aceitou conexão no LinkedIn**.
- **(G) Ordem** — do sinal mais recente para o mais antigo (o topo é o mais "quente").

---

## 5. Esquema de saída (colunas)

| Coluna | Tipo | Significado |
|---|---|---|
| `person_id` | uuid | id do lead (`people.id`) |
| `first_name` | text | primeiro nome (de `people` ou derivado do nome completo) |
| `full_name` | text | nome completo |
| `phone` | text | telefone(s) do lead (`people.phones`) — **pode ser nulo** |
| `email` | text | e-mail |
| `company` | text | empresa (`targets.name`) — nulo se sem empresa vinculada |
| `role` | text | cargo |
| `linkedin_page` | text | perfil de LinkedIn |
| `country` | text | país cru |
| `market` | text | **BR / US / Outro / Sem país** (derivado) |
| `email_opens` | int | nº de aberturas de e-mail de prospecção |
| `linkedin_accepted` | bool | aceitou convite de conexão |
| `reason` | text | por que entrou (3 variações) |
| `last_signal_at` | timestamptz | sinal de prospecção mais recente (chave de ordenação) |
| `entered_stage_at` | timestamptz | quando entrou em Consideração |

---

## 6. Critérios de entrada e saída

**Entra na fila quando TODOS forem verdade:**
- está em **Consideração** no fluxo **Outreach**;
- **abriu e-mail ≥ 3×** **ou** **aceitou conexão no LinkedIn** (sinais de prospecção);
- **não** é interno, **não** tem `do_not_contact`, empresa **não** é concorrente.

**Sai da fila quando:**
- **muda de fase** (Consideração → Engajamento/Intenção) — ex.: respondeu, atendeu ligação registrada, reunião agendada; **ou**
- passa a ser **interno / `do_not_contact` / concorrente** (higiene); **ou**
- (teórico) deixa de bater o gatilho — na prática aberturas/aceites são cumulativos, então o que tira é a mudança de fase.

> **Não** há saída por "já liguei". Ligações sem desfecho registrado mantêm o lead na fila.

---

## 7. Segmentação por mercado — foto atual (09/10/2026)

| Mercado | Leads | Motivo predominante |
|---|---:|---|
| **BR** | 808 | quase todos "aceitou conexão no LinkedIn" (798) |
| **US** | 379 | LinkedIn (234) + "abriu e-mail 3×+" (131) |
| **Outro** | 209 | LinkedIn (172) + e-mail (19) + ambos (18) |
| **Sem país** | 54 | LinkedIn (46) + e-mail (8) |
| **Total** | **~1.450** | — |

Distribuição por motivo (todos os mercados): **"aceitou conexão no LinkedIn"** domina a fila; **"abriu o e-mail 3×+"** é relevante sobretudo no **US**; "ambos" é minoria.

> Leitura: hoje a fila é movida majoritariamente pelo **LinkedIn** (aceite de convite), não pelo e-mail — coerente com o motor de LinkedIn ser o maior gerador de aceites em BR.

---

## 8. O que a `cold_call_queue` **NÃO** é (para não confundir)

| Objeto | O que é | Relação com a fila |
|---|---|---|
| **Fluxo `bdr`** | um dos 7 fluxos — leads que **nascem** para cold call (deals criados pela BDR no HubSpot), em `bdr_leads` → `inbound_journey` | **Diferente.** A fila é do **Outreach**; o fluxo `bdr` é outra porta de entrada. Eles se encontram no handoff. |
| **`bdr_handoff_outsourcing_br`** (view) | subconjunto **automatizado** de handoff | **Mais estrita** que a fila (ver abaixo) |
| **`ops_cold_call_contacts_v1`** (view) | fila de cold call **legada**, baseada em `outbound_messages` + `email_events` | **Obsoleta** — `outbound_messages` está com 0 linhas; não usar |

### 8.1 O handoff automático usa outra view, não a `cold_call_queue`

O cron **`bdr-push-deals-outsourcing-br`** (dias úteis, 10h UTC) empurra leads para o HubSpot lendo **`bdr_handoff_outsourcing_br`** — que é **mais restrita** que a `cold_call_queue`:

| Critério | `cold_call_queue` | `bdr_handoff_outsourcing_br` |
|---|---|---|
| Fase/fluxo | Consideração · Outreach | Consideração · Outreach |
| Gatilho | opens ≥ 3 **OU** LinkedIn aceito | LinkedIn **convite aceito + mensagem enviada + sem resposta** |
| Campanha | qualquer | **só** `people.campaign = 'Outbound - Outsourcing BR'` |
| Dedup de já-enviados | **não** exclui | **exclui** quem já está em `bdr_handoff` |
| Consumidor | humano/dashboard | `hubspot-push-bdr-deals` (automático) |

Fluxo do handoff automático: `bdr_handoff_outsourcing_br` → `hubspot-push-bdr-deals` cria **contato + deal** no HubSpot (etapa "Em prospecção", owner Juliana) e anexa uma **nota** com a copy da campanha (mensagem de LinkedIn + corpo do e-mail, de `bdr_note_content`) → grava em `bdr_handoff` (status `pushed`) → depois o `bdr-ingest` lê esse deal e o lead passa a ser acompanhado pelo **fluxo `bdr`**.

**Estado atual:** `bdr_handoff` = **326** leads já empurrados (todos `pushed`); fila de handoff pendente = **0** (a campanha Outsourcing BR já foi drenada). A `cold_call_queue` geral (1.450) segue cheia porque é muito mais ampla e **não** tem consumidor automático.

```mermaid
flowchart LR
  CCQ[/cold_call_queue<br/>~1.450 · amplo · humano/]
  HND[/bdr_handoff_outsourcing_br<br/>estrito · 1 campanha/]
  CCQ -. mesmo berço, critérios diferentes .- HND
  HND --> PUSH[hubspot-push-bdr-deals<br/>cron dias úteis]
  PUSH --> HS[(HubSpot deal<br/>Em prospecção)]
  PUSH --> BH[(bdr_handoff<br/>326 pushed)]
  HS --> ING[bdr-ingest] --> BDRF[Fluxo bdr<br/>inbound_journey]
```

---

## 9. Riscos, lacunas e pontos de atenção

- **Sem consumidor automático.** A `cold_call_queue` só vale se alguém (BDR/dashboard) a puxar. Não há job que a distribua, notifique ou crie tarefa. O único caminho automatizado de cold call hoje é a view **estrita** `bdr_handoff_outsourcing_br` (1 campanha).
- **Sem controle de "já liguei".** A view não sabe se o lead já foi chamado e não atendeu; ele reaparece até mudar de fase. Falta um estado de tentativa/resultado por lead dentro da fila.
- **Telefone pode faltar.** `phone` vem de `people.phones` e pode ser nulo — parte da fila não é "discável" sem enriquecimento.
- **Baldes "Outro" e "Sem país" (263 leads).** ~18% da fila não cai em BR nem US; se a operação só tem BDR BR e US, esses leads ficam órfãos.
- **Sem teto/priorização fina.** Ordena só por `last_signal_at`; não há limite diário nem score (ICP) — 1.450 é muito para ligar sem recorte.
- **Depende do motor de outbound.** Se `outbound_events` parar de ser alimentado (webhooks Resend/Unipile), a fila congela — mas isso é da interface, não da view.
- **Dedup parcial com o handoff.** A `cold_call_queue` **não** exclui quem já foi para `bdr_handoff`; então um lead já empurrado para a BDR continua aparecendo na fila ampla (possível ligação em duplicidade com o deal já criado).

---

## 10. Como consultar (exemplos, somente leitura)

```sql
-- Fila do BR, mais quentes primeiro
SELECT first_name, full_name, company, role, phone, linkedin_page, reason, last_signal_at
FROM cold_call_queue
WHERE market = 'BR'
ORDER BY last_signal_at DESC
LIMIT 50;

-- Quanto há por mercado e motivo
SELECT market, reason, count(*)
FROM cold_call_queue
GROUP BY market, reason
ORDER BY market, count(*) DESC;

-- Leads da fila que JÁ foram empurrados ao HubSpot (possível duplicidade)
SELECT q.market, q.full_name, q.company
FROM cold_call_queue q
JOIN bdr_handoff h ON h.person_id = q.person_id;
```

---

## 11. Resumo de uma linha

`cold_call_queue` = **view read-only** que lista, por mercado, os leads de **Outreach em Consideração** que **abriram e-mail 3×+ ou aceitaram LinkedIn** — uma fila de ligação para a BDR que se **preenche e se limpa sozinha** conforme o comportamento e a fase do lead, mas que **hoje só é consumida por pessoas** (o caminho automatizado de handoff é a view estrita `bdr_handoff_outsourcing_br`, de uma única campanha).

---

### Apêndice — método
Tudo verificado por consulta **somente leitura** ao banco de produção (`pg_get_viewdef`, contagens, checagem de dependências em `information_schema.views`/`pg_proc`) em 09/10/2026. Nada foi alterado. Números são instantâneos e mudam a cada hora, conforme o motor roda.

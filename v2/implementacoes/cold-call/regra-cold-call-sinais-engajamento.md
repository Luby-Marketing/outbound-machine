# Regra de cold call por sinais de engajamento (motor ob_*)

Define quem do outbound deve receber ligação, usando só sinais de engajamento com a própria cadência.
Fonte: Supabase nearsmart `pbvjsixlqnuzcnqahbxu`, sempre via `execute_sql`. Só leitura.

Validada com os dados reais do motor em 09/10/2026 (últimos 30 dias: 23.040 e-mails enviados, 1.370 convites de LinkedIn).

## 1. Parâmetros

| Parâmetro | Valor | Observação |
|---|---|---|
| Janelas | 7, 14 e 30 dias | Rodar as três e mostrar lado a lado |
| Atraso mínimo da abertura | 5 minutos após o envio | Abaixo disso é robô |
| User agent descartado | `Mozilla/5.0` exato | Proteção de privacidade da Apple |
| Unidade de contagem | Pessoa (`people_id`, ou `ob_leads.id` se nulo) | Soma todas as campanhas e e-mails |
| Faixa "ligar urgente" | 5+ pontos | Ligar no mesmo dia |
| Faixa "ligar" | 4 pontos | Ligar na janela normal de ligações |
| Faixa "aquecer" | 3 pontos | Toque extra e reavaliar |
| Faixa "cadência" | 0 a 2 pontos | Segue normal |

### 1.1 Como a regra é usada

1. A consulta da seção 7 vira uma view no Supabase.
2. As pessoas da view são enriquecidas com telefone pelo Apollo, com cache para não enriquecer a mesma pessoa duas vezes.
3. A skill só lê essa view e entrega a lista com os telefones já preenchidos. Ela não calcula pontos nem chama o Apollo.

## 2. Pontuação

| Sinal | Pontos | Como medir |
|---|---|---|
| 3+ aberturas reais | 2 | Soma de aberturas da pessoa em todos os e-mails da janela |
| Abriu em 2+ dias diferentes | +1 | Dias distintos com abertura real |
| Abriu 2+ e-mails diferentes | +1 | `step_id` distintos com abertura real |
| Clicou em qualquer link | 3 | Clique real (mesmo filtro de robô da abertura) |
| Aceitou convite no LinkedIn | 2 | Só soma se a pessoa tiver ao menos 1 abertura real na janela |

Abrir o mesmo e-mail 3 vezes pontua 2. Abrir 3 e-mails diferentes, em dias diferentes, pontua 4.

## 3. Exclusões (antes de pontuar)

No motor:
- `ob_leads.unsubscribed`, `hard_bounced` ou `do_not_contact` verdadeiros
- Matrícula com `replied_at` preenchido (resposta vai para tratamento humano, não para a regra)

Fora do motor, aplicar antes de entregar a lista:
- Empresa na lista de bloqueio (usar as RPCs da skill `bloqueio-empresas`; o motor não confere bloqueio no envio)
- Reunião marcada ou oportunidade aberta no HubSpot

Telefone não é critério de exclusão: a falta dele é resolvida no enriquecimento (seção 1.1).

## 4. Justificativa de cada decisão

**Filtro de robô (5 minutos + Apple).** 93% das 13.230 aberturas dos últimos 30 dias aconteceram nos primeiros 5 minutos após o envio, com mediana de 16 segundos. São varreduras de segurança (Microsoft, com user agent Windows Chrome 109, e o proxy do Gmail, com mediana de 4 segundos). Aberturas com user agent `Mozilla/5.0` puro são da Apple e chegam horas depois, sem leitura humana. Sem o filtro, cerca de 6 mil pessoas entrariam na regra; com ele, sobram 313 pessoas com abertura real. O mesmo vale para cliques: 47 dos 75 aconteceram em menos de 5 minutos.

**Contagem por pessoa somando e-mails.** O motor grava em média 1,19 abertura por e-mail. Separar "total", "dias" e "e-mails distintos" diferencia quem releu um e-mail de quem voltou na cadência várias vezes, que é o comportamento de interesse.

**Clique único, sem peso extra para agenda.** Decisão do time: qualquer clique vale 3. Os links clicados hoje são `meetings.hubspot.com` e `talent.luby.digital`.

**LinkedIn só combinado com e-mail.** Aceite de convite pode ser networking e não ter relação com a oferta. Na prática soma pouco: das 835 pessoas que aceitaram convite, só 54 também receberam e-mail do motor.

**Sinais fora da regra.** Encaminhamento e visualização de perfil não existem no motor. Resposta vaga fica fora: quem responde sai da regra e vai para tratamento humano (o texto fica em `li_outbox.reply_text` e no `payload.reply_snippet` de `ob_activities`, se depois quiserem classificar).

## 5. Resultado da simulação (09/10/2026)

| Pontos | 7 dias | 14 dias | 30 dias |
|---|---|---|---|
| 5+ | 0 | 0 | 1 |
| 4 | 4 | 8 | 31 |
| 3 | 3 | 7 | 14 |
| 1 a 2 | 5 | 7 | 25 |
| Só 1 abertura | 59 | 95 | 239 |
| Clicaram | 2 | 4 | 12 |

Por isso a faixa "ligar" começa em 4: com corte só em 5, a regra quase não gera ligação. Com 4, são cerca de 4 pessoas por semana (janela de 14 dias). O 5+ ficou como "ligar urgente" porque exige clique ou um sinal a mais, que é raro e mais forte.

## 6. Onde estão os dados no motor

| Dado | Tabela | Campo |
|---|---|---|
| Envio do e-mail | `ob_activities` | `event_type = 'email_sent'`, `created_at` (por `enrollment_id` + `step_id`) |
| Abertura | `ob_activities` | `event_type = 'email_opened'`; `payload->'open'` traz `timestamp`, `userAgent`, `ipAddress` |
| Clique | `ob_activities` | `event_type = 'email_clicked'`; `payload->'click'` traz `timestamp`, `userAgent`, `link` |
| Aceite LinkedIn | `li_outbox` | `connection_accepted_at` |
| Pessoa | `ob_enrollments.lead_id` → `ob_leads` | `people_id`, `email`, nome, empresa, cargo |
| Exclusões | `ob_leads`, `ob_enrollments` | `unsubscribed`, `hard_bounced`, `do_not_contact`, `replied_at` |

Armadilhas:
- `ob_activities` só tem eventos a partir de 23/07/2026. `email_events` (Resend bruto) vai desde maio, mas não tem `step_id`.
- `li_outbox.campaign_id` vem vazio: ligar o LinkedIn pela coluna `li_outbox.ob_enrollment_id`.
- Use o `timestamp` do payload, não o `created_at` da linha, para medir o atraso da abertura.
- Não use `ob_campaign_overview` para listar campanhas: esconde a Talent Pool.

## 7. Consulta

Troque `:janela` por 7, 14 ou 30. Devolve uma linha por pessoa com os pontos e a faixa.

```sql
with s as (
  select enrollment_id, step_id, min(created_at) sent_at
  from ob_activities where event_type = 'email_sent' group by 1, 2
),
ev as (
  select a.enrollment_id, a.step_id, a.event_type,
    coalesce((a.payload->'open'->>'timestamp')::timestamptz,
             (a.payload->'click'->>'timestamp')::timestamptz, a.created_at) ts,
    coalesce(a.payload->'open'->>'userAgent', a.payload->'click'->>'userAgent', '') ua,
    s.sent_at
  from ob_activities a
  join s using (enrollment_id, step_id)
  where a.event_type in ('email_opened', 'email_clicked')
    and a.created_at > now() - make_interval(days => :janela)
),
reais as (                                   -- filtro de robô
  select * from ev
  where ts - sent_at >= interval '5 minutes'
    and ua <> 'Mozilla/5.0'
    and ts > now() - make_interval(days => :janela)
),
base as (                                    -- exclusões do motor
  select coalesce(l.people_id::text, l.id::text) pk, l.id lead_id, r.*
  from reais r
  join ob_enrollments e on e.id = r.enrollment_id
  join ob_leads l on l.id = e.lead_id
  where not coalesce(l.unsubscribed, false)
    and not coalesce(l.hard_bounced, false)
    and not coalesce(l.do_not_contact, false)
    and e.replied_at is null
),
agg as (
  select pk, max(lead_id::text) lead_id,
    count(*) filter (where event_type = 'email_opened') aberturas,
    count(distinct ts::date) filter (where event_type = 'email_opened') dias,
    count(distinct step_id) filter (where event_type = 'email_opened') emails,
    bool_or(event_type = 'email_clicked') clicou,
    bool_or(event_type = 'email_opened') abriu
  from base group by pk
),
li as (
  select distinct coalesce(l.people_id::text, l.id::text) pk
  from li_outbox o
  join ob_enrollments e on e.id = o.ob_enrollment_id
  join ob_leads l on l.id = e.lead_id
  where o.connection_accepted_at > now() - make_interval(days => :janela)
),
pontos as (
  select a.*, (li.pk is not null and a.abriu) aceitou_li,
    (case when aberturas >= 3 then 2 else 0 end)
  + (case when dias >= 2 then 1 else 0 end)
  + (case when emails >= 2 then 1 else 0 end)
  + (case when clicou then 3 else 0 end)
  + (case when li.pk is not null and a.abriu then 2 else 0 end) pts
  from agg a left join li using (pk)
)
select p.pts,
  case when p.pts >= 5 then 'ligar_urgente'
       when p.pts = 4 then 'ligar'
       when p.pts = 3 then 'aquecer'
       else 'cadencia' end faixa,
  l.first_name, l.last_name, l.title, l.company, l.email, l.linkedin_url, l.hubspot_contact_id,
  p.aberturas, p.dias, p.emails, p.clicou, p.aceitou_li
from pontos p
join ob_leads l on l.id = p.lead_id::uuid
order by p.pts desc, p.aberturas desc;
```

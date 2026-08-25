---
name: status-campanha-outbound
description: >-
  Mostra o ANDAMENTO / report de status de uma campanha da Outbound Machine (motor ob_*, Supabase nearsmart
  pbvjsixlqnuzcnqahbxu). USE quando o usuário quiser ver como uma campanha está indo — "status da campanha X",
  "como está a campanha", "relatório da campanha", "quantos aceitaram / responderam / abriram", "andamento do
  outbound", "me dá um report". SÓ LEITURA (não altera nada). Para criar use criar-campanha-outbound; para
  adicionar leads use adicionar-leads-campanha. Só motor ob_* do nearsmart.
---

# Status / report de campanha (`ob_*`)

## Antes de começar (obrigatório)
1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — contrato do motor e a regra de linguagem.
2. **O usuário é NÃO-técnico.** O report sai em **métricas de marketing + uma leitura de 1–2 linhas**, nunca com
   "enrollment/outbox/connection_sent_at" ou nomes de tabela. Só leitura — não altera nada. Projeto:
   `pbvjsixlqnuzcnqahbxu`, via `execute_sql` (bastidor).

> **Verdade de envio do LinkedIn = `connection_sent_at`**, não o `dispatched` (que conta lookup). Isto é
> bastidor — no report, diga "convites enviados".

---

## Fluxo

### 1. Escolher a campanha (por nome)
⛔ **Use a receita e o bloco de `sql-receitas.md §0b` (picker)** — o mesmo que a skill de adicionar leads usa.
⚠️ **Não liste a partir de `ob_campaign_overview`**: aquela view só enxerga campanhas registradas, e campanha
criada fora do plugin fica invisível — **a Talent Pool, que está NO AR, não aparece nela**. Perguntar
"como está a Talent Pool?" e ouvir que ela não existe é o pior erro possível nesta skill.
Se ele não disser qual, mostre a lista ou reporte as que estão no ar.

### 2. Coletar as métricas (bastidor)
Descubra os canais da campanha (pelos toques) e colete só o que se aplica. Consultas `execute_sql`:

```sql
-- pessoas por situação
SELECT status, count(*) FROM public.ob_enrollments WHERE campaign_id='<CAMP>' GROUP BY status ORDER BY 2 DESC;

-- LinkedIn: a verdade de envio
SELECT count(connection_sent_at) convites, count(connection_accepted_at) aceites, count(replied_at) respostas
FROM public.li_outbox
WHERE ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id='<CAMP>');

-- E-mail: por situação do envio
SELECT status, count(*) FROM public.email_outbox
WHERE ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id='<CAMP>')
GROUP BY status ORDER BY 2 DESC;

-- erros / expirados
SELECT status, error_reason, count(*) FROM public.ob_enrollments
WHERE campaign_id='<CAMP>' AND status IN ('error','expired') GROUP BY 1,2 ORDER BY 3 DESC;

-- o motor está enviando? (o tick roda)
SELECT jobname, active FROM cron.job WHERE command LIKE '%ob_tick%';
```
> `opened` de e-mail é inflado por scanners — trate como sinal fraco; priorize entregue/clique/resposta/bounce.

### 3. Apresentar o report (em português de marketing)
Monte um relatório legível com **taxas**, não só contagens, e uma interpretação curta. Exemplo de tom:

> **Campanha "Squads US" — no ar desde 20/07**
> LinkedIn: 120 convites enviados · 14 aceitaram (12%) · 3 responderam.
> E-mail: 300 enviados · 288 entregues · 9 cliques · 2 respostas · 1 bounce (0,3%).
> Pessoas: 400 na campanha (260 aguardando, 120 em andamento, 20 concluídas).
> **Leitura:** saudável. O ritmo está limitado pelo limite semanal dos perfis de LinkedIn — por isso ainda tem
> gente na fila. Bounce baixo, sem alertas.

- **Alertas** (diga só se houver, em português): bounce alto (>2–3%), muitos erros/expirados, o motor parado
  (tick desligado), ou tudo parado **fora do horário comercial** (isso é normal — explique, não alarme).
- Se uma métrica vier vazia, diga que **ainda não há dados** (campanha recém-criada / sem envio) — não invente.

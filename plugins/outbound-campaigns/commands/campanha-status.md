---
description: Ver o andamento / report de status de uma campanha ob_* (só leitura).
argument-hint: "[nome/id da campanha opcional]"
---

Invoque a skill **status-campanha-outbound** (plugin `outbound-campaigns`) e gere o report de andamento da
campanha (só leitura): estado, funil real por canal (LinkedIn: convite por `connection_sent_at` e mensagem por `li_outbox_steps.sent_at`; e-mail por status do
outbox), enrollments por status, erros/expirados, saúde do tick, e taxas com interpretação.

Campanha alvo (se houver; senão liste as campanhas e pergunte/ reporte as ativas): $ARGUMENTS

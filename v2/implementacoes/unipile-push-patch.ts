/**
 * unipile-push — PATCH MÍNIMO (aplicar ao v5 existente)
 * Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
 *
 * NÃO substitui o unipile-push existente.
 * Adiciona dois blocos ao FINAL do handler, após a execução da ação principal.
 *
 * Bloco A — Grava ob_activities quando chamado via V3 (ob_enrollment_id presente)
 * Bloco B — Novo case 'cancel_stale_invites' (sem mudança no fluxo V2)
 * Bloco C — Novo case 'check_relation' para ob_accept_fallback_poll
 *
 * Procure no unipile-push existente o comentário "// --- PATCH V3 START ---"
 * e insira o código abaixo naquele ponto.
 */

// ── PATCH V3 — inserir após a execução bem-sucedida de qualquer ação ──────────

/*
  No switch/case existente do unipile-push, após o bloco principal,
  ANTES do return final, adicionar:
*/

// Mapa: action → ob_activities.event_type
const OB_EVENT_MAP: Record<string, string> = {
  'lookup':           'li_lookup_done',
  'invite':           'li_invite_sent',
  'message':          'li_message_sent',
  'visit':            'li_visit_done',
  'react':            'li_react_done',
  'comment':          'li_comment_done',
  'reply_comment':    'li_comment_done',
  'check_relation':   'li_accept_recovered',
};

// ── Bloco A: Grava em ob_activities quando chamado via V3 ────────────────────
if (body.ob_enrollment_id && body.ob_step_id) {
  const eventType = OB_EVENT_MAP[body.action] ?? `li_${body.action}_done`;

  // Buscar campaign_id via enrollment
  const { data: enr } = await supabase
    .from('ob_enrollments')
    .select('campaign_id, lead_id')
    .eq('id', body.ob_enrollment_id)
    .single();

  await supabase.from('ob_activities').insert({
    enrollment_id: body.ob_enrollment_id,
    lead_id:       body.lead_id ?? enr?.lead_id,
    campaign_id:   enr?.campaign_id ?? null,
    step_id:       body.ob_step_id,
    channel:       'linkedin',
    event_type:    eventType,
    external_id:   unipileResult?.id ?? null,   // ID retornado pelo Unipile
    payload: {
      action:  body.action,
      account: body.account_id,
      result:  unipileResult ?? null,
    },
  });
}

// ── Bloco B: cancel_stale_invites ────────────────────────────────────────────
// Adicionar como novo case no switch de actions, ANTES do default
/*
case 'cancel_stale_invites': {
  const daysOld: number = body.days_old ?? 21;
  const cutoff = new Date(Date.now() - daysOld * 24 * 60 * 60 * 1000).toISOString();

  // Busca todos os senders ativos
  const { data: senders } = await supabase
    .from('li_senders')
    .select('unipile_account_id')
    .eq('active', true);

  let cancelled = 0;
  for (const sender of senders ?? []) {
    try {
      // GET /api/v1/users/invitations/sent?account_id=...
      const res = await fetch(
        `${UNIPILE_BASE}/users/invitations/sent?account_id=${sender.unipile_account_id}&limit=100`,
        { headers: { 'X-API-KEY': UNIPILE_API_KEY } }
      );
      if (!res.ok) continue;
      const data = await res.json();
      const stale = (data.items ?? []).filter((inv: any) =>
        inv.created_at < cutoff && inv.status === 'pending'
      );
      for (const inv of stale) {
        await fetch(
          `${UNIPILE_BASE}/users/${inv.provider_id}/invite?account_id=${sender.unipile_account_id}`,
          { method: 'DELETE', headers: { 'X-API-KEY': UNIPILE_API_KEY } }
        );
        cancelled++;
        await new Promise(r => setTimeout(r, 300)); // rate limit gentil
      }
    } catch (e) {
      console.error('cancel_stale_invites: error for account', sender.unipile_account_id, e);
    }
  }
  console.info(`cancel_stale_invites: cancelled ${cancelled} stale invites`);
  return new Response(JSON.stringify({ cancelled }), { status: 200 });
}
*/

// ── Bloco C: check_relation (para ob_accept_fallback_poll) ───────────────────
/*
case 'check_relation': {
  // GET /api/v1/users/relations?account_id=...
  const relRes = await fetch(
    `${UNIPILE_BASE}/users/relations?account_id=${body.account_id}&limit=200`,
    { headers: { 'X-API-KEY': UNIPILE_API_KEY } }
  );
  if (!relRes.ok) return new Response('unipile_error', { status: 502 });

  const relData = await relRes.json();
  const found = (relData.items ?? []).find(
    (r: any) => r.provider_id === body.provider_id
  );

  if (!found) {
    // Ainda não aceitou
    return new Response(JSON.stringify({ accepted: false }), { status: 200 });
  }

  // Aceite detectado via poll — atualizar li_outbox
  await supabase
    .from('li_outbox')
    .update({
      status:                 'li_accepted',
      connection_accepted_at: new Date().toISOString(),
    })
    .eq('id', body.li_outbox_id);

  // Grava event de recuperação + libera enrollment
  await supabase.from('ob_activities').insert({
    enrollment_id: body.enrollment_id,
    lead_id:       (await supabase.from('ob_enrollments')
                    .select('lead_id').eq('id', body.enrollment_id).single()).data?.lead_id,
    step_id:       null,
    channel:       'linkedin',
    event_type:    'li_accept_recovered',
    payload:       { provider_id: body.provider_id, li_outbox_id: body.li_outbox_id },
  });

  // Libera ob_tick para processar o próximo step
  await supabase
    .from('ob_enrollments')
    .update({ next_run_at: new Date().toISOString() })
    .eq('id', body.enrollment_id);

  return new Response(JSON.stringify({ accepted: true }), { status: 200 });
}
*/

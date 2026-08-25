/**
 * email-reply-check — Edge Function
 * Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
 *
 * Chamada por: pg_cron a cada 5 minutos (dias úteis)
 * Responsabilidade:
 *   1. Conecta via IMAP em outbound-replies@luby.com.br
 *   2. Busca emails não lidos recebidos nas últimas 24h
 *   3. Extrai enrollment_id do header In-Reply-To
 *   4. Chama ob_stop_on_reply() para cada match encontrado
 *   5. Marca o email como lido no IMAP
 *
 * Formato do Message-ID injetado pelo email-push:
 *   <{enrollment_id}-{step_id}@outboundmachine.luby.com.br>
 *
 * Env vars:
 *   IMAP_REPLY_HOST  — servidor IMAP (ex.: imap.gmail.com)
 *   IMAP_REPLY_PORT  — porta (ex.: 993)
 *   IMAP_REPLY_USER  — usuário (outbound-replies@luby.com.br)
 *   IMAP_REPLY_PASS  — senha ou app password
 *
 * Dependência: npm:imapflow@1 (suporte a IMAP moderno com async/await)
 */

import { createClient } from 'jsr:@supabase/supabase-js@2';
import { ImapFlow }     from 'npm:imapflow@1';

const supabase = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
);

// Regex para extrair enrollment_id do Message-ID
// Formato: <{uuid}-{uuid}@outboundmachine.luby.com.br>
const MSG_ID_REGEX = /^<([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})-([0-9a-f-]+)@outboundmachine\.luby\.com\.br>$/i;

Deno.serve(async (_req: Request) => {
  const client = new ImapFlow({
    host:   Deno.env.get('IMAP_REPLY_HOST')!,
    port:   parseInt(Deno.env.get('IMAP_REPLY_PORT') ?? '993'),
    secure: true,
    auth: {
      user: Deno.env.get('IMAP_REPLY_USER')!,
      pass: Deno.env.get('IMAP_REPLY_PASS')!,
    },
    logger: false,
  });

  let processed = 0;
  let matched   = 0;
  let errors    = 0;

  try {
    await client.connect();
    const lock = await client.getMailboxLock('INBOX');

    try {
      // Busca emails não lidos recebidos nas últimas 24h
      const since = new Date(Date.now() - 24 * 60 * 60 * 1000);
      const uids  = await client.search({
        unseen: true,
        since,
      }, { uid: true });

      if (!uids.length) {
        return new Response(JSON.stringify({ processed: 0, matched: 0 }), {
          headers: { 'Content-Type': 'application/json' },
        });
      }

      for await (const msg of client.fetch(uids, {
        uid:      true,
        envelope: true,
        bodyParts: ['header.fields (in-reply-to references subject from)'],
      }, { uid: true })) {

        processed++;

        try {
          const inReplyTo: string = msg.envelope?.inReplyTo ?? '';
          if (!inReplyTo) continue;

          // Pode conter múltiplos Message-IDs separados por espaço
          const ids = inReplyTo.split(/\s+/);

          let enrollmentId: string | null = null;
          for (const msgId of ids) {
            const m = MSG_ID_REGEX.exec(msgId.trim());
            if (m) {
              enrollmentId = m[1];
              break;
            }
          }

          if (!enrollmentId) continue;  // reply para email externo, não nosso

          // Extrai snippet da resposta (primeiros 500 chars do assunto como proxy)
          const snippet = msg.envelope?.subject?.slice(0, 200) ?? '';

          // Para a sequência (idempotente)
          const { data: stopped } = await supabase.rpc('ob_stop_on_reply', {
            p_enrollment_id:    enrollmentId,
            p_reply_snippet:    snippet,
            p_detection_method: 'imap',
          });

          if (stopped) {
            matched++;
            console.info(`email-reply-check: reply matched — enrollment ${enrollmentId}`);
          }

          // Marca como lido no IMAP (evita reprocessamento)
          await client.messageFlagsAdd({ uid: msg.uid }, ['\\Seen'], { uid: true });

        } catch (msgErr) {
          console.error('email-reply-check: erro ao processar msg', msgErr);
          errors++;
        }
      }

    } finally {
      lock.release();
    }

    await client.logout();

  } catch (err) {
    console.error('email-reply-check: IMAP connection error', err);
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const result = { processed, matched, errors };
  console.info('email-reply-check:', result);
  return new Response(JSON.stringify(result), {
    headers: { 'Content-Type': 'application/json' },
  });
});

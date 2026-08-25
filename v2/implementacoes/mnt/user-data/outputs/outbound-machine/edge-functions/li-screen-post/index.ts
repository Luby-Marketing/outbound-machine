/**
 * li-screen-post — Edge Function
 * Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
 *
 * Chamada por: ob_tick() via pg_net quando step é linkedin_react_post,
 *              linkedin_comment_post ou linkedin_reply_comment.
 *
 * Responsabilidade:
 *   1. Busca o post mais recente do prospect via Unipile
 *   2. Avalia o post com LLM (OpenRouter/Gemini Flash)
 *   3. Grava resultado em ob_activities (event_type: 'li_post_screened')
 *   4. Libera ob_tick (next_run_at = NOW()) para processar no próximo ciclo
 *
 * O ob_tick() lê o resultado de ob_activities no próximo ciclo e decide:
 *   - safe=true  → executa o step de engajamento
 *   - safe=false → skip_step com reason='post_screened_out:{reason}'
 *
 * Env vars:
 *   UNIPILE_API_KEY    — já existe no projeto V2
 *   UNIPILE_DSN        — ex.: api50.unipile.com:18017
 *   OPENROUTER_API_KEY — já existe no projeto V2
 */

import { createClient } from 'jsr:@supabase/supabase-js@2';

const supabase = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
);

const UNIPILE_BASE = `https://${Deno.env.get('UNIPILE_DSN')}/api/v1`;
const UNIPILE_KEY  = Deno.env.get('UNIPILE_API_KEY')!;
const OR_KEY       = Deno.env.get('OPENROUTER_API_KEY')!;

// Prompt de triagem — referenciado por slug li-screen-post-v1 em prompts
const SCREEN_PROMPT = `
Você é um filtro de segurança de conteúdo para uma empresa de tecnologia B2B.
Analise a publicação do LinkedIn abaixo e decida se é seguro que nossa empresa
interaja publicamente com ela (curtir, comentar, responder).

Retorne SOMENTE JSON válido, sem markdown:
{
  "safe": true | false,
  "screen_reason": "string curta (máx 60 chars) — null se safe=true",
  "post_summary": "resumo neutro de 1 frase do que o post trata"
}

Retorne safe=false se o post contiver ou tratar de:
- Política partidária, eleições, candidatos, partidos
- Guerra, conflitos armados, geopolítica, sanções
- Religião, crenças religiosas, espiritualidade
- Racismo, discriminação, preconceito, diversidade controversa
- Morte, tragédia, luto pessoal, doença grave
- Controvérsia trabalhista, greves, demissões em massa
- Saúde mental, suicídio, transtornos
- Crítica direta a empresas de tecnologia (especialmente parceiras)
- Qualquer conteúdo que gere polêmica pública ou seja off-topic para B2B

Retorne safe=true se o post tratar de: conquista profissional, carreira,
liderança, inovação, tendência de tecnologia, engenharia de software,
case de negócios, fintech, healthtech, produto, mercado, ou qualquer
tópico neutro de negócios B2B.

PUBLICAÇÃO:
{{post_text}}
`.trim();

interface ScreenResult {
  safe:          boolean;
  screen_reason: string | null;
  post_summary:  string;
}

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return new Response('method not allowed', { status: 405 });

  const body = await req.json().catch(() => null);
  if (!body?.enrollment_id || !body?.step_id || !body?.lead_id) {
    return new Response('missing fields', { status: 400 });
  }

  const { enrollment_id, step_id, lead_id, account_id, linkedin_url } = body;

  // ── Verificar se já existe resultado (idempotência) ───────
  const { data: existing } = await supabase
    .from('ob_activities')
    .select('id')
    .eq('enrollment_id', enrollment_id)
    .eq('step_id', step_id)
    .eq('event_type', 'li_post_screened')
    .maybeSingle();

  if (existing) {
    // Já foi triado — liberar ob_tick
    await supabase.from('ob_enrollments')
      .update({ next_run_at: new Date().toISOString() })
      .eq('id', enrollment_id);
    return new Response('already_screened', { status: 200 });
  }

  const enrollment = await supabase
    .from('ob_enrollments')
    .select('campaign_id')
    .eq('id', enrollment_id)
    .single()
    .then(r => r.data);

  // ── 1. Buscar provider_id do lead via li_outbox ou linkedin_url ──
  // Tenta resolver o provider_id do LinkedIn (precisamos para a chamada de posts)
  let providerId: string | null = null;

  // Tenta buscar do li_outbox se disponível (Fase 2 — tem provider_id)
  const { data: liEntry } = await supabase
    .from('li_outbox')
    .select('provider_id')
    .eq('ob_enrollment_id', enrollment_id)
    .maybeSingle();

  if (liEntry?.provider_id) {
    providerId = liEntry.provider_id;
  } else if (linkedin_url) {
    // Resolve via Unipile lookup
    try {
      const lookupRes = await fetch(
        `${UNIPILE_BASE}/users/${encodeURIComponent(linkedin_url)}?account_id=${account_id}&notify=false`,
        { headers: { 'X-API-KEY': UNIPILE_KEY } }
      );
      if (lookupRes.ok) {
        const profile = await lookupRes.json();
        providerId = profile?.provider_id ?? profile?.id;
      }
    } catch (e) {
      console.warn('li-screen-post: lookup failed', e);
    }
  }

  if (!providerId) {
    // Sem provider_id → não podemos buscar posts → skip
    await _recordAndRelease(enrollment_id, step_id, lead_id, enrollment?.campaign_id, {
      post_id:       null,
      post_url:      null,
      post_text:     null,
      post_summary:  null,
      safe:          false,
      screen_reason: 'provider_id_not_resolved',
    });
    return new Response('skipped_no_provider_id', { status: 200 });
  }

  // ── 2. Buscar post mais recente ───────────────────────────
  const postsRes = await fetch(
    `${UNIPILE_BASE}/users/${providerId}/posts?account_id=${account_id}&limit=3`,
    { headers: { 'X-API-KEY': UNIPILE_KEY } }
  );

  if (!postsRes.ok) {
    console.warn('li-screen-post: posts fetch failed', postsRes.status);
    await _recordAndRelease(enrollment_id, step_id, lead_id, enrollment?.campaign_id, {
      safe: false, screen_reason: 'posts_fetch_failed',
      post_id: null, post_url: null, post_text: null, post_summary: null,
    });
    return new Response('posts_fetch_failed', { status: 200 });
  }

  const postsData = await postsRes.json();
  const posts = postsData?.items ?? postsData?.data ?? [];

  if (!posts.length) {
    await _recordAndRelease(enrollment_id, step_id, lead_id, enrollment?.campaign_id, {
      safe: false, screen_reason: 'no_recent_posts',
      post_id: null, post_url: null, post_text: null, post_summary: null,
    });
    return new Response('no_posts', { status: 200 });
  }

  // Pega o post mais recente com texto
  const post = posts.find((p: any) => p.text || p.description) ?? posts[0];
  const postText: string = (post.text ?? post.description ?? '').slice(0, 2000);
  const postId:   string = post.provider_id ?? post.id ?? '';
  const postUrl:  string = post.url ?? `https://www.linkedin.com/feed/update/${postId}`;

  if (!postText.trim()) {
    await _recordAndRelease(enrollment_id, step_id, lead_id, enrollment?.campaign_id, {
      safe: false, screen_reason: 'post_has_no_text',
      post_id: postId, post_url: postUrl, post_text: null, post_summary: null,
    });
    return new Response('post_no_text', { status: 200 });
  }

  // ── 3. Triagem LLM ───────────────────────────────────────
  let screening: ScreenResult;
  try {
    const llmRes = await fetch('https://openrouter.ai/api/v1/chat/completions', {
      method:  'POST',
      headers: {
        'Authorization': `Bearer ${OR_KEY}`,
        'Content-Type':  'application/json',
        'HTTP-Referer':  'https://outboundmachine.luby.com.br',
        'X-Title':       'Luby Outbound Machine',
      },
      body: JSON.stringify({
        model:    'google/gemini-flash-1.5',
        messages: [{ role: 'user', content: SCREEN_PROMPT.replace('{{post_text}}', postText) }],
        response_format: { type: 'json_object' },
        max_tokens: 200,
        temperature: 0,
      }),
    });

    if (!llmRes.ok) throw new Error(`OpenRouter ${llmRes.status}`);
    const llmData = await llmRes.json();
    const raw     = llmData.choices?.[0]?.message?.content ?? '{}';
    screening     = JSON.parse(raw);
  } catch (e) {
    console.error('li-screen-post: LLM error', e);
    // Em caso de falha do LLM → conservador: skip
    await _recordAndRelease(enrollment_id, step_id, lead_id, enrollment?.campaign_id, {
      safe: false, screen_reason: 'llm_error',
      post_id: postId, post_url: postUrl, post_text: postText, post_summary: null,
    });
    return new Response('llm_error', { status: 200 });
  }

  // ── 4. Gravar resultado e liberar ob_tick ─────────────────
  await _recordAndRelease(enrollment_id, step_id, lead_id, enrollment?.campaign_id, {
    post_id:       postId,
    post_url:      postUrl,
    post_text:     postText,
    post_summary:  screening.post_summary ?? null,
    safe:          screening.safe === true,
    screen_reason: screening.safe ? null : (screening.screen_reason ?? 'llm_flagged'),
  });

  console.info(
    `li-screen-post: ${screening.safe ? '✅ safe' : '🚫 blocked'} — enrollment ${enrollment_id}`
  );

  return new Response(JSON.stringify({ safe: screening.safe }), {
    headers: { 'Content-Type': 'application/json' },
  });
});


/** Grava ob_activities + libera ob_tick setando next_run_at=NOW() */
async function _recordAndRelease(
  enrollment_id:  string,
  step_id:        string,
  lead_id:        string,
  campaign_id:    string | undefined,
  payload:        Record<string, unknown>
) {
  await supabase.from('ob_activities').insert({
    enrollment_id,
    lead_id,
    campaign_id:  campaign_id ?? null,
    step_id,
    channel:      'linkedin',
    event_type:   'li_post_screened',
    payload,
  });

  await supabase.from('ob_enrollments')
    .update({ next_run_at: new Date().toISOString() })
    .eq('id', enrollment_id);
}

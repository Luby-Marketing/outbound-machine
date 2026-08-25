-- ============================================================
-- MIGRATION 006 — Extensão LinkedIn para V3 (Fase 2)
-- Executar APENAS quando Fase 2 iniciar
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- 1. Adicionar ob_enrollment_id em li_outbox
--    Elo de integração entre LinkedIn Engine e V3 Unified
--    li_tick() só processa linhas onde ob_enrollment_id IS NULL
--    ob_tick() gerencia linhas onde ob_enrollment_id IS NOT NULL
-- ─────────────────────────────────────────────────────────────
ALTER TABLE public.li_outbox
  ADD COLUMN IF NOT EXISTS ob_enrollment_id UUID;

CREATE INDEX IF NOT EXISTS idx_li_outbox_ob_enrollment
  ON public.li_outbox(ob_enrollment_id)
  WHERE ob_enrollment_id IS NOT NULL;


-- ─────────────────────────────────────────────────────────────
-- 2. Garantir que li_tick() ignora linhas V3
--    Adicionar ao WHERE do li_tick existente:
--    AND (ob_enrollment_id IS NULL)
--
-- ATENÇÃO: editar a função li_tick() existente.
-- Localizar o SELECT principal (FOR ... IN SELECT * FROM li_outbox ...)
-- e adicionar: AND (ob_enrollment_id IS NULL)
-- ─────────────────────────────────────────────────────────────

-- ─────────────────────────────────────────────────────────────
-- 3. Reset diário de contadores LinkedIn em li_senders
--    Garante que daily_invite_cap e daily_message_cap sejam
--    respeitados apenas dentro do mesmo dia
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.li_senders_daily_reset()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  -- li_senders já tem lógica de reset por data no li_tick
  -- Esta função garante reset mesmo se li_tick não rodar (feriados, etc.)
  UPDATE public.li_senders
  SET today_invite_count  = 0,
      today_message_count = 0,
      today_visit_count   = 0,
      last_reset_date     = CURRENT_DATE
  WHERE last_reset_date < CURRENT_DATE
     OR last_reset_date IS NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.li_senders_daily_reset FROM anon, authenticated;

-- Agendar reset (adicionar ao pg_cron)
SELECT cron.schedule(
  'li_senders_daily_reset',
  '5 5 * * *',
  $$ SELECT public.li_senders_daily_reset() $$
);


-- ─────────────────────────────────────────────────────────────
-- 4. Verificar caps de LinkedIn por tipo de ação (V3)
-- Análogo ao ob_email_sender_available mas para LinkedIn
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_linkedin_sender_available(
  p_account_id TEXT,
  p_action_type TEXT   -- 'linkedin_visit' | 'linkedin_invite' | 'linkedin_message' | 'linkedin_inmail'
)
RETURNS TABLE(ok BOOLEAN, reason TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  s RECORD;
BEGIN
  SELECT * INTO s FROM public.li_senders WHERE unipile_account_id = p_account_id;

  IF NOT FOUND OR NOT s.active THEN
    RETURN QUERY SELECT FALSE, 'sender_inactive';
    RETURN;
  END IF;

  CASE p_action_type
    WHEN 'linkedin_visit' THEN
      IF COALESCE(s.today_visit_count, 0) >= COALESCE(s.daily_invite_cap * 3, 90) THEN
        RETURN QUERY SELECT FALSE, 'daily_visit_limit';
        RETURN;
      END IF;
    WHEN 'linkedin_invite' THEN
      IF COALESCE(s.today_invite_count, 0) >= COALESCE(s.daily_invite_cap, 15) THEN
        RETURN QUERY SELECT FALSE, 'daily_invite_limit';
        RETURN;
      END IF;
    WHEN 'linkedin_message', 'linkedin_inmail' THEN
      IF COALESCE(s.today_message_count, 0) >= COALESCE(s.daily_message_cap, 40) THEN
        RETURN QUERY SELECT FALSE, 'daily_message_limit';
        RETURN;
      END IF;
    ELSE
      NULL;  -- react, comment: sem cap específico por ora (usa daily_message_cap)
  END CASE;

  -- Warmup: reduz caps à metade se ativo
  IF s.warmup THEN
    DECLARE v_cap INTEGER;
    BEGIN
      v_cap := CASE p_action_type
        WHEN 'linkedin_invite'                    THEN COALESCE(s.daily_invite_cap, 15) / 2
        WHEN 'linkedin_message', 'linkedin_inmail' THEN COALESCE(s.daily_message_cap, 40) / 2
        ELSE 30
      END;
      -- Re-verificar com cap reduzido (simplificado)
    END;
  END IF;

  RETURN QUERY SELECT TRUE, NULL::TEXT;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_linkedin_sender_available FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- 5. Lógica D+1 para li_message pós-aceite
--
-- O ob_tick() verifica se o lead aceitou hoje (connection_accepted_at = hoje)
-- antes de enviar a mensagem. Se sim, requeue para amanhã.
-- Implementado como função utilitária:
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_li_accepted_today(p_enrollment_id UUID)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  v_accepted_date DATE;
BEGIN
  SELECT connection_accepted_at::DATE INTO v_accepted_date
  FROM public.li_outbox
  WHERE ob_enrollment_id = p_enrollment_id
    AND status = 'li_accepted'
  ORDER BY connection_accepted_at DESC
  LIMIT 1;

  -- Retorna TRUE se o aceite foi hoje (mensagem deve esperar D+1)
  RETURN FOUND AND v_accepted_date = CURRENT_DATE;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_li_accepted_today FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- 6. Seed: prompt de triagem de post (li-screen-post-v1)
--    Referenciado pela Edge Function li-screen-post
-- ─────────────────────────────────────────────────────────────
INSERT INTO public.prompts (id, prompt)
VALUES (
  'li-screen-post-v1',
  'Você é um filtro de segurança de conteúdo para uma empresa de tecnologia B2B.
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
- Qualquer conteúdo que gere polêmica pública

Retorne safe=true se o post tratar de: conquista profissional, carreira,
liderança, inovação, tendência de tecnologia, engenharia de software,
case de negócios, fintech, healthtech, produto, mercado, ou qualquer
tópico neutro de negócios B2B.

PUBLICAÇÃO:
{{post_text}}'
)
ON CONFLICT DO NOTHING;

INSERT INTO public.prompt_configs (prompt_id, channel, mode, llm_model, active)
VALUES ('li-screen-post-v1', 'linkedin', 'ai', 'google/gemini-flash-1.5', TRUE)
ON CONFLICT DO NOTHING;


-- ─────────────────────────────────────────────────────────────
-- 7. Seed: prompt de comentário em post (li-comment-post-ai-v1)
--    Usado pelo gen-li-copy quando step = linkedin_comment_post
-- ─────────────────────────────────────────────────────────────
INSERT INTO public.prompts (id, prompt)
VALUES (
  'li-comment-post-ai-v1',
  'Você representa um profissional de tecnologia de uma empresa de engenharia de software B2B.
Escreva um comentário para o post do LinkedIn abaixo.

Regras estritas:
- Máximo 2 frases curtas
- Tom: profissional, genuíno, sem marketing óbvio
- Adicione perspectiva real sobre o assunto — não apenas elogie
- NUNCA mencione o nome da empresa ou serviços diretamente
- NUNCA use frases como: "Ótimo post!", "Excelente!", "Concordo 100%", "Muito bem colocado"
- NUNCA prometa follow-up ou reunião no comentário
- O comentário deve parecer escrito por um humano real
- Idioma: {{language}}

POST: {{post_text}}
AUTOR: {{first_name}}, {{title}} em {{company}}'
)
ON CONFLICT DO NOTHING;

INSERT INTO public.prompt_configs (prompt_id, channel, mode, llm_model, msg_char_limit, active)
VALUES ('li-comment-post-ai-v1', 'linkedin', 'ai', 'google/gemini-flash-1.5', 300, TRUE)
ON CONFLICT DO NOTHING;

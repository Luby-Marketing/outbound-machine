-- FASE 2d — habilita copy de e-mail por IA no email_outbox (aditivo, NÃO regride o caminho template).
-- Aplicada no nearsmart via migration `ob_fase2d_001_email_outbox_ai_copy` (03/07/2026).
--
-- 1) prompt_version: proveniência da copy AI (elo p/ o robô de insight). NULL = e-mail template (Liquid).
ALTER TABLE public.email_outbox ADD COLUMN IF NOT EXISTS prompt_version text;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'email_outbox_prompt_fk') THEN
    ALTER TABLE public.email_outbox
      ADD CONSTRAINT email_outbox_prompt_fk FOREIGN KEY (prompt_version)
      REFERENCES public.prompts(id) ON UPDATE CASCADE ON DELETE RESTRICT;
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_email_outbox_prompt
  ON public.email_outbox(prompt_version) WHERE prompt_version IS NOT NULL;

-- 2) step AI não tem template Liquid → template_id passa a ser opcional (linhas template seguem preenchendo).
ALTER TABLE public.email_outbox ALTER COLUMN template_id DROP NOT NULL;

-- 3) novo estado 'awaiting_copy' (fase de geração da copy, antes de 'queued'). Aditivo ao CHECK.
ALTER TABLE public.email_outbox DROP CONSTRAINT IF EXISTS email_outbox_status_check;
ALTER TABLE public.email_outbox ADD CONSTRAINT email_outbox_status_check
  CHECK (status = ANY (ARRAY[
    'awaiting_copy','queued','sending','sent','delivered','opened','clicked',
    'replied','failed','bounced_hard','bounced_soft','complained'
  ]));

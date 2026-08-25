-- email_senders.signature_title — assinatura SIMPLES (nome + cargo) (aplicado 23/07/2026)
--
-- Decisao: assinatura de toque frio = so NOME + CARGO. Sem logo, sem icones.
-- O nome ja existe em email_senders.display_name; so faltava o CARGO.
--
-- Onde e' usada: o email-push (v13) anexa no ENVIO, no campo `html` E no `text`,
-- FORA do limite de caracteres da IA.
--
-- IMPORTANTE — so no caminho de IA. Os templates da Fase 1 (ob_email_templates)
-- ja assinam no proprio corpo ("Best,<br>Wagner", "{{ senderName }}"): anexar
-- neles duplicaria a assinatura. Contrato do motor:
--     template = o autor e' dono do corpo inteiro
--     IA       = o motor assina (e o prompt e' proibido de assinar)
--
-- NAO reusar outbound_accounts.signature: sao documentos HTML completos
-- (<!DOCTYPE><html><head><body style="padding:40px">) com logo + 3 icones externos
-- e tabelas. Nao aninham dentro do corpo de outro e-mail (o cliente desmonta) e
-- sao pesadas demais para um primeiro toque.
ALTER TABLE public.email_senders
  ADD COLUMN IF NOT EXISTS signature_title TEXT;

COMMENT ON COLUMN public.email_senders.signature_title IS
  'Cargo do remetente na assinatura simples (nome + cargo) anexada pelo email-push no caminho de IA. NULL = assina só com o display_name.';

-- Backfill: cargo lido do TEXTO VISIVEL das assinaturas reais em outbound_accounts
-- (Wagner, Maise e Marine sao todos "Account Executive").
-- Os demais remetentes ficam NULL DE PROPOSITO — cargo desconhecido nao se adivinha;
-- com NULL a assinatura sai so com o nome.
UPDATE public.email_senders
   SET signature_title = 'Account Executive'
 WHERE owner IN ('Wagner Lopes', 'Maise Mandel', 'Marine Pimenta');

-- Pendente: cargo dos remetentes @lubysoftware (Juliana Maruo, Samuel Coelho,
-- Alon Lubieniecki, Daniel Schnaider, Marketing) — preencher quando informado.

-- li_market_config_discord_template_email  (11/08/2026)
-- Notificação Discord de RESPOSTA de e-mail (email-inbound v16). Espelha o unipile-webhook (LinkedIn).
--
-- POR QUÊ: o LinkedIn já postava no Discord na 1ª resposta via li_market_config
-- (discord_webhook_url + discord_template por mercado br/us). O e-mail não tinha. O template existente
-- é LinkedIn-worded ("Nova mensagem no LinkedIn"), então o e-mail precisa de um template PRÓPRIO —
-- mas o webhook (o CANAL do Discord por mercado) é REUSADO (br e us são canais diferentes).
--
-- Placeholders suportados pelo email-inbound: {who} {email} {subject} {text} {sender} {campaign}
--   {company} {linkedinUrl} {senderText}. ({text}/{senderText} são truncados no código p/ caber em 2000.)
--
-- Para EDITAR o texto depois: UPDATE public.li_market_config SET discord_template_email = '…'
--   WHERE market IN ('br','us');

alter table public.li_market_config
  add column if not exists discord_template_email text;

update public.li_market_config
set discord_template_email =
$tpl$📧 **Nova RESPOSTA de e-mail** — {who}

Campanha: {campaign}
Remetente (nosso): {sender}

De: {email}
Empresa: {company}
Assunto: {subject}

💬 Resposta:
{text}

📤 E-mail que enviamos:
{senderText}$tpl$
where market in ('br','us')
  and (discord_template_email is null or discord_template_email = '');

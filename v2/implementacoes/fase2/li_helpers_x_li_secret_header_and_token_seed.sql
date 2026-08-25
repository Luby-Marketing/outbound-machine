-- li_helpers_x_li_secret_header_and_token_seed  (11/08/2026)
--
-- ACHADO DE SEGURANÇA: a edge unipile-accounts era verify_jwt=false SEM auth interna. As ações
-- `link` (gera Hosted Auth, usa UNIPILE_API_KEY) e `list` (lista as contas) ficaram públicas.
-- Fix na edge = AUTH POR AÇÃO: `link`/`list` exigem header x-li-secret == LI_PUSH_SECRET; `notify`
-- (callback da Unipile, sem header nosso) fica ABERTO — gatear quebraria a conexão de conta.
--
-- Para o gate NÃO quebrar o workflow, os helpers SQL que chamam a edge precisam mandar o header.
-- As duas funções usavam a forma de 3 args do `http` (http_post(url,body,ct) / http_get(url)), que
-- NÃO passa header → reescritas para a forma composta extensions.http((...)::http_request) COM o
-- header, puxando LI_PUSH_SECRET do Vault por dentro (workflow do humano inalterado).
--
-- BÔNUS (armadilha do token bucket): li_sync_senders/notify não semeavam action_tokens/_max/
-- _refill_per_hour/_refilled_at. Se action_tokens E action_tokens_refilled_at ficam ambos NULL, o
-- ob_li_reserve_action calcula refill = NOW()-NOW() = 0 sempre → a conta fica presa em 'interval'
-- (nunca envia). Agora o INSERT de conta NOVA semeia 3/3/18/now() (max=burst 3, refill 18/h = 3 a
-- cada 10min); ON CONFLICT NÃO toca nessas colunas (não mexe em quem já existe).
--
-- Ordem de deploy (para nunca haver janela quebrada): estas funções PRIMEIRO (header ignorado
-- enquanto a edge está aberta), depois o deploy da edge gated. Validado E2E: li_sync_senders com
-- header → ok contra a edge gated; GET sem header → 401; notify sem header → 200 (aberto).

CREATE OR REPLACE FUNCTION public.li_gerar_link(p_nome text, p_country text DEFAULT 'BR'::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_resp   extensions.http_response;
  v_url    text;
  v_secret text;
begin
  if coalesce(trim(p_nome),'') = '' then
    raise exception 'Informe o nome. Ex.: select li_gerar_link(''Carol Zanon'', ''BR'');';
  end if;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'LI_PUSH_SECRET';
  if v_secret is null then
    raise exception 'LI_PUSH_SECRET ausente no Vault';
  end if;
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '25000');
  select * into v_resp from extensions.http((
    'POST',
    'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-accounts?action=link',
    ARRAY[extensions.http_header('x-li-secret', v_secret)],
    'application/json',
    jsonb_build_object('name', p_nome, 'country', upper(coalesce(nullif(trim(p_country),''),'BR')))::text
  )::extensions.http_request);
  v_url := (v_resp.content::jsonb) ->> 'url';
  if v_url is null then
    raise exception 'Nao consegui gerar o link (Unipile respondeu: %)', left(v_resp.content, 300);
  end if;
  return v_url;
end;
$function$;

CREATE OR REPLACE FUNCTION public.li_sync_senders()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_items    jsonb;
  v_total    int := 0;
  v_upserted int := 0;
  v_secret   text;
  v_resp     extensions.http_response;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'LI_PUSH_SECRET';
  if v_secret is null then
    return jsonb_build_object('ok', false, 'error', 'LI_PUSH_SECRET ausente no Vault');
  end if;
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '25000');
  select * into v_resp from extensions.http((
    'GET',
    'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-accounts?action=list',
    ARRAY[extensions.http_header('x-li-secret', v_secret)],
    NULL,
    NULL
  )::extensions.http_request);
  v_items := (v_resp.content::jsonb)->'data'->'items';
  if v_items is null then
    return jsonb_build_object('ok', false, 'error', 'nao consegui listar contas do Unipile', 'raw', left(v_resp.content, 300));
  end if;
  select count(*) into v_total from jsonb_array_elements(v_items);

  with accts as (
    select it->>'id'   as account_id,
           it->>'name'  as name,
           it->'connection_params'->'im'->>'id'               as provider_id,
           it->'connection_params'->'im'->>'publicIdentifier' as public_identifier,
           it->'connection_params'->'im'->'proxy'->>'country' as proxy_country
    from jsonb_array_elements(v_items) as it
    where it->>'type' = 'LINKEDIN'
  )
  insert into li_senders (unipile_account_id, display_name, provider_id, public_identifier, linkedin_url,
                          active, warmup, connected_at, notes,
                          action_tokens, action_tokens_max, action_refill_per_hour, action_tokens_refilled_at)
  select a.account_id, a.name, a.provider_id, a.public_identifier,
         case when a.public_identifier is not null then 'https://www.linkedin.com/in/'||a.public_identifier end,
         false, true, now(), 'li_sync_senders (proxy '||coalesce(a.proxy_country,'?')||')',
         3, 3, 18, now()   -- token bucket p/ conta NOVA (max=burst 3, refill 18/h); só no INSERT
  from accts a
  on conflict (unipile_account_id) do update
    set provider_id       = coalesce(li_senders.provider_id, excluded.provider_id),
        public_identifier = coalesce(li_senders.public_identifier, excluded.public_identifier),
        linkedin_url      = coalesce(li_senders.linkedin_url, excluded.linkedin_url),
        display_name      = coalesce(li_senders.display_name, excluded.display_name),
        updated_at        = now();
  get diagnostics v_upserted = row_count;

  return jsonb_build_object('ok', true, 'unipile_accounts', v_total, 'upserted', v_upserted);
end;
$function$;

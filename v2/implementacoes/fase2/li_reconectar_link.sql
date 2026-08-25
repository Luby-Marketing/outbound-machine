-- Reconexão de sender LinkedIn que caiu (19/08/2026)
--   li_contas_status()            — diagnóstico: quem caiu e qual é o account_id dela
--   li_reconectar_link(account_id) — link de reconexão preservando o id
-- Migrations: `li_reconectar_link_helper`, `li_reconectar_link_apenas_account_id`,
--             `li_contas_status_diagnostico`.
-- Depende da edge unipile-accounts **v18** (ação `reconnect`) — deploy da edge PRIMEIRO.
--
-- POR QUE EXISTE
-- Quando a sessão do LinkedIn expira, a conta NÃO some do Unipile: continua lá com o MESMO id e
-- `sources[].status='CREDENTIALS'` (o motor passa a tomar 401 em invite/message/withdraw).
-- `li_gerar_link` manda `type:"create"` -> a Unipile devolve uma conta NOVA, com id NOVO. Como o id
-- do Unipile é gravado como TEXTO em três lugares —
--   li_outbox.unipile_account_id, ob_enrollments.assigned_linkedin_account,
--   ob_campaign_senders.linkedin_account_id
-- — um id novo ORFANA toda a fila da conta, e `li_sync_senders()` apenas acrescenta uma 2ª linha em
-- li_senders ao lado da antiga. Reconectar via `type:"reconnect"` + `reconnect_account=<id>` preserva
-- o id (e o proxy/país originais): nada a migrar, a fila volta a andar no próximo tick.
-- O payload de reconexão NÃO aceita `providers` nem `country` (a Unipile reusa os da conta).
--
-- POR QUE `account_id` E NÃO NOME (v2, 19/08)
-- A 1ª versão aceitava nome via ilike. Com senders homônimos ("Leticia A" / "Leticia B") o nome não
-- diz QUAL delas caiu — reconectar a errada faria a pessoa certa logar na conta errada. Agora só o
-- unipile_account_id EXATO, e `li_contas_status()` é a fonte desse id.
--
-- COMO USAR
--   select * from li_contas_status();                      -- acha quem caiu, copia o account_id
--   select li_reconectar_link('YqRXYqGHQeyB9ubckPpW4Q');    -- link de reconexão (mesmo id)
--   update li_senders set active=true where unipile_account_id='YqRXYqGHQeyB9ubckPpW4Q';
-- NÃO é preciso rodar li_sync_senders() nesse fluxo (o id não mudou).
--
-- ⚠️ DEPOIS QUE A PESSOA RECONECTAR: o callback `notify` dispara com o MESMO account_id e o upsert
-- grava active=false -> a conta some do tick em silêncio. Daí o UPDATE acima.
--
-- ⚠️ `status_unipile = '(nao existe mais no Unipile)'` é OUTRO caso: a conta foi APAGADA lá.
-- Reconexão não se aplica (não há id para reconectar) — é `li_gerar_link` (id novo) + decidir o que
-- fazer com a fila órfã do id velho.

CREATE OR REPLACE FUNCTION public.li_contas_status()
 RETURNS TABLE (
   sender          text,
   account_id      text,
   status_unipile  text,
   ativo           boolean,
   na_fila         bigint,
   aguardando      bigint
 )
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_secret text;
  v_resp   extensions.http_response;
  v_items  jsonb;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'LI_PUSH_SECRET';
  if v_secret is null then
    raise exception 'LI_PUSH_SECRET ausente no Vault';
  end if;

  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '25000');
  select * into v_resp from extensions.http((
    'GET',
    'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-accounts?action=list',
    ARRAY[extensions.http_header('x-li-secret', v_secret)],
    NULL, NULL
  )::extensions.http_request);

  v_items := (v_resp.content::jsonb) -> 'data' -> 'items';
  if v_items is null then
    raise exception 'Nao consegui listar as contas do Unipile: %', left(v_resp.content, 300);
  end if;

  return query
  select s.display_name,
         s.unipile_account_id,
         coalesce(u.st, '(nao existe mais no Unipile)'),
         s.active,
         (select count(*) from li_outbox o
           where o.unipile_account_id = s.unipile_account_id
             and o.status in ('li_queued','li_running')),
         (select count(*) from ob_enrollments e
           where e.assigned_linkedin_account = s.unipile_account_id
             and e.status in ('active','waiting','paused_sender'))
    from li_senders s
    left join lateral (
      select it->'sources'->0->>'status' as st
        from jsonb_array_elements(v_items) it
       where it->>'id' = s.unipile_account_id
       limit 1
    ) u on true
   order by (coalesce(u.st,'') <> 'OK') desc,   -- quem caiu primeiro
            s.display_name;
end;
$function$;

COMMENT ON FUNCTION public.li_contas_status() IS
  'Diagnostico read-only dos senders LinkedIn: nome, unipile_account_id, status real no Unipile (OK/CREDENTIALS), se esta ativo no motor, e quanta fila esta parada. Use para achar o account_id que vai no li_reconectar_link.';


DROP FUNCTION IF EXISTS public.li_reconectar_link(text);

CREATE FUNCTION public.li_reconectar_link(p_account_id text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_resp   extensions.http_response;
  v_url    text;
  v_secret text;
  v_nome   text;
  v_id     text := trim(coalesce(p_account_id, ''));
begin
  if v_id = '' then
    raise exception 'Informe o unipile_account_id (nao o nome). Ex.: select li_reconectar_link(''YqRXYqGHQeyB9ubckPpW4Q''); -- veja os ids em: select * from li_contas_status();';
  end if;

  select s.display_name into v_nome
    from li_senders s
   where s.unipile_account_id = v_id;   -- id exato, sem ilike: nunca reconecta a conta errada

  if not found then
    raise exception 'Nao existe sender com unipile_account_id = "%" em li_senders. Rode: select * from li_contas_status();', v_id;
  end if;

  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'LI_PUSH_SECRET';
  if v_secret is null then
    raise exception 'LI_PUSH_SECRET ausente no Vault';
  end if;

  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '25000');
  select * into v_resp from extensions.http((
    'POST',
    'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-accounts?action=reconnect',
    ARRAY[extensions.http_header('x-li-secret', v_secret)],
    'application/json',
    jsonb_build_object('account_id', v_id, 'name', v_nome)::text
  )::extensions.http_request);

  v_url := (v_resp.content::jsonb) ->> 'url';
  if v_url is null then
    raise exception 'Nao consegui gerar o link de reconexao para % (%). Unipile respondeu: %',
      coalesce(v_nome, '?'), v_id, left(v_resp.content, 300);
  end if;
  return v_url;
end;
$function$;

COMMENT ON FUNCTION public.li_reconectar_link(text) IS
  'Link de RECONEXAO de uma conta LinkedIn que caiu (status CREDENTIALS no Unipile). Exige o unipile_account_id EXATO (nunca o nome — homonimos). Preserva o id -> nao orfana li_outbox/ob_enrollments. Depois de reconectar: UPDATE li_senders SET active=true WHERE unipile_account_id=...';

-- SMOKE (19/08, validado)
--   reconnect sem x-li-secret                     -> 401
--   reconnect com header e sem account_id         -> 400 {"error":"account_id obrigatorio ..."}
--   list com header / sem header                  -> 200 / 401 (sem regressão na v18)
--   li_reconectar_link('Leticia')                 -> exception "Nao existe sender com unipile_account_id"
--   li_contas_status()                            -> 10 senders; Leticia Faccin = CREDENTIALS (168 na fila,
--                                                    82 aguardando); Amanda Moraes = nao existe mais no Unipile

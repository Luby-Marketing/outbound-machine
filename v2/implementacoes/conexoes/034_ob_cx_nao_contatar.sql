-- =============================================================================
-- 034_ob_cx_nao_contatar.sql — Tarefa 8.0 de prd-campanha-conexoes (a skill e o comando)
--
-- O PEDIDO DE NAO CONTATAR, FEITO NA CONVERSA, QUE VALE NAS RODADAS SEGUINTES (LGPD, 8.0).
--
-- Por que existe (CX-74 do README):
--   * Tirar a linha da planilha tira a pessoa DESTA rodada. Na proxima oferta sobre a mesma
--     rede ela voltaria - a triagem so corta quem tem opt-out registrado no motor.
--   * O unico gesto pronto do motor, `ob_unsubscribe_by_enrollment`, grava a atividade como
--     canal 'email' e so serve a quem ja tem matricula. Nao serve a conexao que ainda nem
--     tem lead, que e o caso comum aqui.
--   * O lugar que todos os caminhos ja leem e `ob_suppression(type='linkedin_url')`:
--     a triagem (`ob_cx_screen`) e os vetos da carga (`ob_cx_carga_vetos`) casam pela
--     CHAVE da pessoa (CX-45, qualquer forma de URL); o `ob_tick` casa pela string exata
--     (`ob_is_suppressed`, CX-69) - por isso a URL gravada e a da REDE quando a pessoa e
--     conexao da conta (a mesma que a 7.0 grava no lead), e so senao a que o usuario deu.
--
-- O que faz: confere, grava UMA linha em `ob_suppression` (reason 'manual') e devolve onde
-- a pessoa esta (item da rodada, matriculas em andamento na campanha da rodada). Nao para
-- matricula: para isso a skill chama `ob_cx_sync_supressao` (CX-70), que ja trata linha
-- explicita de `ob_suppression` como opt-out e marca o lead PROPRIO da feature.
-- Nao mexe em funcao viva, nao toca `ob_leads`.
--
-- Contrato: ob_cx_nao_contatar(p_round_id uuid, p_linkedin_url text,
--                              p_actor text default 'ob_cx_nao_contatar',
--                              p_dry_run boolean default true) returns jsonb
--   Recusas 22023: dry_run_nulo, autor_obrigatorio, rodada_inexistente, url_invalida.
--   Ja suprimida (qualquer forma de URL da mesma pessoa) -> acao 'ja_registrado', nada novo.
--   Evento `nao_contatar_registrado` so com numeros e o id do item (nunca nome nem URL).
-- =============================================================================

create or replace function public.ob_cx_nao_contatar(
  p_round_id     uuid,
  p_linkedin_url text,
  p_actor        text    default 'ob_cx_nao_contatar',
  p_dry_run      boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round  public.ob_cx_rounds%rowtype;
  v_key    text;
  v_url    text;
  v_item   public.ob_cx_round_items%rowtype;
  v_ja     boolean;
  v_voo    int := 0;
  v_acao   text;
  v_conexao boolean;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run and btrim(coalesce(p_actor, '')) in ('', 'ob_cx_nao_contatar') then
    raise exception 'autor_obrigatorio: para gravar, diga quem fez o pedido (p_actor)' using errcode = '22023';
  end if;

  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: %', p_round_id using errcode = '22023';
  end if;

  v_key := public.ob_cx_linkedin_ident(p_linkedin_url);
  if v_key is null then
    raise exception 'url_invalida: mande o link do perfil (linkedin.com/in/...)' using errcode = '22023';
  end if;

  -- a forma da URL que o lead da feature usa (a da rede da conta), quando a pessoa e conexao dela
  select n.public_profile_url into v_url
    from public.ob_cx_network n
   where n.unipile_account_id = v_round.unipile_account_id and n.public_identifier = v_key;
  v_conexao := found;
  v_url := lower(btrim(coalesce(v_url, p_linkedin_url)));

  select * into v_item from public.ob_cx_round_items where round_id = p_round_id and public_identifier = v_key;

  v_ja := exists (select 1 from public.ob_suppression s
                   where s.type = 'linkedin_url' and public.ob_cx_linkedin_ident(s.value) = v_key);

  if v_round.campaign_id is not null and v_item.lead_id is not null then
    select count(*) into v_voo
      from public.ob_enrollments e
     where e.campaign_id = v_round.campaign_id and e.lead_id = v_item.lead_id
       and e.status in ('enrolled', 'active', 'waiting', 'paused_sender');
  end if;

  v_acao := case when v_ja then 'ja_registrado' when p_dry_run then 'simulado' else 'registrado' end;

  if not p_dry_run and not v_ja then
    insert into public.ob_suppression (type, value, reason)
    values ('linkedin_url', v_url, 'manual')
    on conflict (type, value) do nothing;

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'nao_contatar_registrado', p_actor,
            jsonb_build_object('item_id', v_item.id, 'status_item', v_item.status,
                               'conexao_da_conta', v_conexao, 'matriculas_em_andamento', v_voo));
  end if;

  return jsonb_build_object(
    'acao', v_acao, 'dry_run', p_dry_run, 'round_id', p_round_id,
    'na_rodada', v_item.id is not null,
    'conexao_da_conta', v_conexao,
    'status_item', v_item.status,
    'matriculas_em_andamento', v_voo,
    'proximo', case when v_voo > 0 then 'sincronizar: ob_cx_sync_supressao para parar a matricula em andamento'
                    when v_item.status in ('pontuado', 'aprovado', 'copy_pronto') then 'tirar a linha da planilha; a carga ja veta quem tem esta supressao'
                    else null end);
end;
$$;

comment on function public.ob_cx_nao_contatar(uuid, text, text, boolean) is
  'Tarefa 8.0 de conexoes (CX-74): pedido de nao contatar feito na conversa. Grava ob_suppression(linkedin_url, manual) na forma da URL da rede, que a triagem e a carga leem pela chave da pessoa (vale nas rodadas seguintes) e o ob_tick pela string. dry_run padrao true. Nao para matricula (isso e ob_cx_sync_supressao). Evento sem nome nem URL.';

revoke all on function public.ob_cx_nao_contatar(uuid, text, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_nao_contatar(uuid, text, text, boolean) to service_role;

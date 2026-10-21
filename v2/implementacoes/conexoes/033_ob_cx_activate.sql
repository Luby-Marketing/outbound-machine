-- =============================================================================
-- 033_ob_cx_activate.sql — Tarefa 8.0 de prd-campanha-conexoes (a skill e o comando)
--
-- A ATIVACAO DA CAMPANHA DE UMA RODADA, com as conferencias dentro do banco.
--
-- Por que existe (decisao da 8.0, registrada no CX-73 do README):
--   * A techspec manda "a skill nao escreve SQL ad-hoc" e a 7.0 deixou a rodada em
--     `campanha_pausada`. Ativar exigiria tres escritas soltas na receita - a campanha,
--     a fase da rodada (`ativada`, terminal pelo CX-22) e o evento da trilha - e a fase
--     ficaria esquecida no primeiro "so ativa a campanha".
--   * A decisao 6 da spec deixou a trava da copy fixa como responsabilidade da skill
--     (o `002` nao foi instalado). Texto de skill e conselho; esta funcao faz a
--     conferencia dos TRES numeros do CX-08 e a reconferencia do CX-70 no MESMO
--     instante em que liga a campanha, e recusa se qualquer um falhar. A skill continua
--     mostrando os numeros antes do "sim" - a funcao e a segunda camada, nao a unica.
--
-- O que NAO faz, de proposito:
--   * Nao e gatilho em `ob_campaigns` (o `002` foi recusado por mudar o comportamento de
--     toda campanha do motor). Ela so atua na campanha de UMA rodada desta feature, e so
--     quando chamada. Ativar a campanha por fora (UPDATE direto) continua possivel - e e
--     por isso que a skill nunca faz isso.
--   * Nao mexe em funcao viva: le `ob_copy_fixa_status` e `ob_cx_recheck` como estao.
--
-- Contrato: ob_cx_activate(p_round_id uuid, p_actor text default 'ob_cx_activate',
--                          p_dry_run boolean default true) returns jsonb
--   dry_run = true  -> faz TODAS as conferencias e devolve os numeros; nao escreve e nao
--                      trava linha (o dry-run do motor ja travou fila uma vez - memoria
--                      do projeto). Recusa com o mesmo codigo que a gravacao recusaria.
--   dry_run = false -> exige p_actor (quem disse "sim"); trava rodada e campanha, confere
--                      tudo de novo e, numa transacao so: campanha `active`,
--                      `ob_campaign_registry.went_live_at`, rodada `ativada`, evento
--                      `campanha_ativada` so com numeros.
--   Rodada ja `ativada` -> `ja_ativada`, sem escrever (idempotente).
--   Recusas 22023 com codigo estavel no comeco da mensagem: dry_run_nulo,
--   autor_obrigatorio, rodada_inexistente, fase_invalida, sem_campanha,
--   campanha_nao_pausada, conta_inativa, ninguem_para_enviar, ja_tem_envio,
--   copia_fixa_nao_confere, reconferencia_pendente.
-- =============================================================================

create or replace function public.ob_cx_activate(
  p_round_id uuid,
  p_actor    text    default 'ob_cx_activate',
  p_dry_run  boolean default true)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round   public.ob_cx_rounds%rowtype;
  v_camp    public.ob_campaigns%rowtype;
  v_ativa   boolean;
  v_voo     int;
  v_outbox  int;
  v_cf      jsonb;
  v_rc      jsonb;
  v_passo   jsonb;
  v_tokens  jsonb;
  v_falhas  text[] := '{}';
  v_numeros jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if not p_dry_run and btrim(coalesce(p_actor, '')) in ('', 'ob_cx_activate') then
    raise exception 'autor_obrigatorio: para ativar, diga quem disse "sim" (p_actor)' using errcode = '22023';
  end if;

  -- simulando, nada e travado; gravando, rodada e campanha sao travadas antes de conferir
  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: %', p_round_id using errcode = '22023';
  end if;

  if v_round.phase = 'ativada' then
    return jsonb_build_object('acao', 'ja_ativada', 'round_id', p_round_id, 'campaign_id', v_round.campaign_id,
                              'status_campanha', (select status from public.ob_campaigns where id = v_round.campaign_id),
                              'dry_run', p_dry_run);
  end if;
  if v_round.phase <> 'campanha_pausada' then
    raise exception 'fase_invalida: a rodada esta em %, e so se ativa em campanha_pausada', v_round.phase
      using errcode = '22023';
  end if;
  if v_round.campaign_id is null then
    raise exception 'sem_campanha: a rodada nao tem campanha construida' using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_camp from public.ob_campaigns where id = v_round.campaign_id;
  else
    select * into v_camp from public.ob_campaigns where id = v_round.campaign_id for update;
  end if;
  if v_camp.status is distinct from 'paused' then
    raise exception 'campanha_nao_pausada: a campanha esta em % - so se ativa a partir de paused', v_camp.status
      using errcode = '22023';
  end if;

  select s.active into v_ativa from public.li_senders s where s.unipile_account_id = v_round.unipile_account_id;
  if not coalesce(v_ativa, false) then
    raise exception 'conta_inativa: a conta da rodada nao esta ativa - ativar agora deixaria todo mundo parado'
      using errcode = '22023';
  end if;

  select count(*) into v_voo
    from public.ob_enrollments e
   where e.campaign_id = v_camp.id and e.status in ('enrolled', 'active', 'waiting');
  if v_voo = 0 then
    raise exception 'ninguem_para_enviar: a campanha nao tem ninguem com matricula em andamento' using errcode = '22023';
  end if;

  select count(*) into v_outbox
    from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id
   where e.campaign_id = v_camp.id;
  if v_outbox > 0 then
    raise exception 'ja_tem_envio: a campanha pausada ja tem % rascunho(s) de envio - conferir antes de ativar', v_outbox
      using errcode = '22023';
  end if;

  -- CX-08: TRES numeros, nao um. bloqueia = 0 sozinho e verdadeiro tambem quando a guarda
  -- nao achou passo nenhum (sem prompt_id) ou nenhum token (hifen na chave).
  v_cf := public.ob_copy_fixa_status(v_camp.id);
  v_tokens := (select coalesce(jsonb_agg(t), '[]'::jsonb)
                 from jsonb_array_elements(v_cf->'passos') p, jsonb_array_elements(p->'tokens') t);
  if coalesce((v_cf->>'passos_template')::int, 0) <> coalesce(v_round.copy_toques, -1) then
    v_falhas := array_append(v_falhas, format('passos_template=%s (esperado %s)', v_cf->>'passos_template', v_round.copy_toques));
  end if;
  if coalesce((v_cf->>'bloqueia')::int, -1) <> 0 then
    v_falhas := array_append(v_falhas, format('bloqueia=%s', v_cf->>'bloqueia'));
  end if;
  if jsonb_array_length(v_tokens) = 0 then
    v_falhas := array_append(v_falhas, 'tokens vazios');
  end if;
  if coalesce((v_cf->>'leads_em_voo')::int, -1) <> v_voo then
    v_falhas := array_append(v_falhas, format('leads_em_voo=%s (matriculas em andamento %s)', v_cf->>'leads_em_voo', v_voo));
  end if;
  for v_passo in select e from jsonb_array_elements(coalesce(v_cf->'passos', '[]'::jsonb)) e loop
    if not coalesce((v_passo->>'copy_fixa')::boolean, false)
       or v_passo->'tokens' is distinct from jsonb_build_array(v_passo->>'prompt_id')
       or coalesce((v_passo->>'token_sem_valor')::int, -1) <> 0 then
      v_falhas := array_append(v_falhas, format('passo %s: copy_fixa=%s tokens=%s sem_valor=%s',
                                                v_passo->>'prompt_id', v_passo->>'copy_fixa', v_passo->'tokens',
                                                v_passo->>'token_sem_valor'));
    end if;
  end loop;
  if cardinality(v_falhas) > 0 then
    raise exception 'copia_fixa_nao_confere: % - a campanha segue pausada', array_to_string(v_falhas, '; ')
      using errcode = '22023';
  end if;

  -- CX-70: opt-out ou bloqueio que chegou depois da construcao
  v_rc := public.ob_cx_recheck(p_round_id);
  if coalesce((v_rc->>'a_parar')::int, 0) > 0 then
    raise exception 'reconferencia_pendente: a_parar=% (sincronizaveis=%, pendentes_de_bloqueio=%) - a campanha segue pausada',
      v_rc->>'a_parar', v_rc->>'sincronizaveis', v_rc->>'pendentes_de_bloqueio' using errcode = '22023';
  end if;

  v_numeros := jsonb_build_object(
    'matriculas_em_andamento', v_voo,
    'copia_fixa', jsonb_build_object('passos_template', (v_cf->>'passos_template')::int,
                                     'bloqueia', (v_cf->>'bloqueia')::int,
                                     'tokens', v_tokens,
                                     'leads_em_voo', (v_cf->>'leads_em_voo')::int),
    'reconferencia', jsonb_build_object('a_parar', coalesce((v_rc->>'a_parar')::int, 0),
                                        'conferidos', coalesce((v_rc->>'conferidos')::int, 0)));

  if p_dry_run then
    return jsonb_build_object('acao', 'simulada', 'round_id', p_round_id, 'campaign_id', v_camp.id,
                              'campanha', v_camp.name, 'status_campanha', v_camp.status, 'dry_run', true)
           || v_numeros;
  end if;

  update public.ob_campaigns set status = 'active' where id = v_camp.id;
  update public.ob_campaign_registry set went_live_at = now() where campaign_id = v_camp.id and went_live_at is null;
  update public.ob_cx_rounds set phase = 'ativada' where id = p_round_id;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (p_round_id, 'ativada', 'campanha_ativada', p_actor, jsonb_build_object('campaign_id', v_camp.id) || v_numeros);

  return jsonb_build_object('acao', 'ativada', 'round_id', p_round_id, 'campaign_id', v_camp.id,
                            'campanha', v_camp.name, 'status_campanha', 'active', 'dry_run', false)
         || v_numeros;
end;
$$;

comment on function public.ob_cx_activate(uuid, text, boolean) is
  'Tarefa 8.0 de conexoes (CX-73): ativa a campanha de UMA rodada em campanha_pausada, conferindo no mesmo instante os tres numeros da copy fixa (CX-08) e a reconferencia (CX-70). dry_run padrao true (nao escreve nem trava). Gravando: campanha active, registry.went_live_at, rodada ativada, evento campanha_ativada. Sem nome, sem texto.';

revoke all on function public.ob_cx_activate(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_activate(uuid, text, boolean) to service_role;

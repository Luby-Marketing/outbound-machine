-- Cold call (tarefa 1.0, subtarefa 1.9): registro de uma lista entregue.
-- E' a UNICA escrita da skill /cold-call, e so depois do "sim" do operador.
-- Grava apenas em ob_cold_call_deliveries. A skill envia so os pk do lote: faixa, pontos,
-- mercado e telefone sao lidos da propria fila, no momento do registro.
--
-- p_dry_run = true (padrao) nao grava nada: devolve o que seria gravado.
-- p_por e' o nome de quem opera: obrigatorio, vem do operador, nunca e' inventado.
-- Repetir o mesmo lote nao duplica (unique (pk, batch) + conferencia por lead_id, porque o pk
-- muda de ob_leads.id para people_id quando o enriquecimento cria a pessoa).
-- pk que nao esta mais na fila nao e' gravado: volta em fora_da_fila.
--
-- SECURITY INVOKER de proposito: quem chama precisa ter acesso a fila e a tabela; anon e
-- authenticated nao tem nenhum dos dois, nem execute.
-- Rollback: drop function public.ob_cold_call_register_delivery(text[], text, text, text, boolean);

create or replace function public.ob_cold_call_register_delivery(
  p_pks     text[],
  p_batch   text,
  p_formato text,
  p_por     text,
  p_dry_run boolean default true
)
returns jsonb
language plpgsql
security invoker
set search_path to 'public'
as $function$
declare
  v_pks      text[];
  v_batch    text := nullif(btrim(p_batch), '');
  v_formato  text := lower(nullif(btrim(p_formato), ''));
  v_por      text := nullif(btrim(p_por), '');
  v_dry      boolean := coalesce(p_dry_run, true);
  v_now      timestamptz := now();
  v_fila     jsonb;
  v_fora     jsonb;
  v_na_fila  int;
  v_ja       int;
  v_novos    int;
  v_gravados int := 0;
begin
  if v_por is null then
    raise exception 'ob_cold_call_register_delivery: p_por e obrigatorio (nome de quem opera)';
  end if;
  if v_batch is null then
    raise exception 'ob_cold_call_register_delivery: p_batch e obrigatorio (rotulo do lote)';
  end if;
  if v_formato is null or v_formato not in ('csv', 'painel') then
    raise exception 'ob_cold_call_register_delivery: p_formato deve ser csv ou painel';
  end if;

  select array_agg(distinct btrim(x)) into v_pks
    from unnest(p_pks) as x
   where nullif(btrim(x), '') is not null;

  -- lista vazia nunca significa "todos"
  if v_pks is null then
    raise exception 'ob_cold_call_register_delivery: p_pks vazio - informe os pk do lote entregue';
  end if;

  -- uma unica leitura da fila
  select coalesce(jsonb_agg(jsonb_build_object(
           'pk', q.pk, 'lead_id', q.lead_id, 'market', q.market, 'faixa', q.faixa,
           'pts_30d', q.pts_30d, 'had_phone', q.phone is not null)), '[]'::jsonb)
    into v_fila
    from ob_cold_call_queue q
   where q.pk = any (v_pks);

  v_na_fila := jsonb_array_length(v_fila);

  select coalesce(jsonb_agg(x order by x), '[]'::jsonb) into v_fora
    from unnest(v_pks) as x
   where not exists (select 1 from jsonb_array_elements(v_fila) f where f->>'pk' = x);

  select count(*)::int into v_ja
    from jsonb_to_recordset(v_fila) as f(pk text, lead_id uuid)
   where exists (select 1 from ob_cold_call_deliveries d
                  where d.batch = v_batch and (d.pk = f.pk or d.lead_id = f.lead_id));

  v_novos := v_na_fila - v_ja;

  if not v_dry then
    with ins as (
      insert into ob_cold_call_deliveries
             (pk, lead_id, batch, delivered_at, market, formato, faixa, pts_30d, had_phone, delivered_by)
      select f.pk, f.lead_id, v_batch, v_now, f.market, v_formato, f.faixa, f.pts_30d, f.had_phone, v_por
        from jsonb_to_recordset(v_fila)
             as f(pk text, lead_id uuid, market text, faixa text, pts_30d int, had_phone boolean)
       where not exists (select 1 from ob_cold_call_deliveries d
                          where d.batch = v_batch and (d.pk = f.pk or d.lead_id = f.lead_id))
      on conflict (pk, batch) do nothing
      returning 1
    )
    select count(*)::int into v_gravados from ins;
  end if;

  return jsonb_build_object(
    'dry_run',        v_dry,
    'batch',          v_batch,
    'formato',        v_formato,
    'por',            v_por,
    'solicitados',    cardinality(v_pks),
    'na_fila',        v_na_fila,
    'ja_registrados', v_ja,
    'a_registrar',    v_novos,
    'registrados',    v_gravados,
    'fora_da_fila',   v_fora,
    'delivered_at',   case when v_dry then null else v_now end
  );
end
$function$;

comment on function public.ob_cold_call_register_delivery(text[], text, text, text, boolean) is
  'Cold call: registra a entrega de um lote da fila (unica escrita da skill /cold-call, so depois do sim do operador). Grava apenas em ob_cold_call_deliveries; dry_run=true por padrao; exige o nome de quem opera; idempotente por lote.';

-- O default daria EXECUTE a PUBLIC (e portanto a anon). Nunca anon nem authenticated.
revoke all on function public.ob_cold_call_register_delivery(text[], text, text, text, boolean)
  from public, anon, authenticated;
grant execute on function public.ob_cold_call_register_delivery(text[], text, text, text, boolean)
  to service_role;

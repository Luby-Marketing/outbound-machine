-- Cold call (tarefa 4.0, achado do piloto 4.7): regra de "nao ligar" na escolha do numero.
-- O Apollo marca cada numero com dnc_status_cd = 'found' (esta na lista de nao-ligar), 'not_found' ou
-- 'pending'. A 007 procurava o texto 'dnc' no codigo e por isso NAO rebaixava um numero 'found'.
-- So muda essa linha da ordenacao; o resto de ob_cold_call_phone_apply e' identico a 007.
-- Rollback: reaplicar o bloco da funcao em 007_ob_cold_call_enrich_rpcs.sql.

create or replace function public.ob_cold_call_phone_apply(
  p_rows    jsonb,
  p_dry_run boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_dry     boolean := coalesce(p_dry_run, true);
  r         jsonb;
  i         integer := -1;
  v_evento  text;
  v_status  text;
  v_lead    uuid;
  v_people  uuid;
  v_pk      text;
  v_ctl     public.ob_cold_call_phone_enrich%rowtype;
  v_achou   boolean;
  v_apollo  text;
  v_best    jsonb;
  v_phone   text;
  v_tipo    text;
  v_reserva text;
  v_n       integer;
  v_res     text;
  -- contadores
  n_tent int := 0; n_hook int := 0; n_people int := 0; n_ja_tinha int := 0; n_reserva int := 0;
  n_sem_tel int := 0; n_ja_resolvido int := 0; n_desconhecido int := 0;
  v_resultados jsonb := '[]'::jsonb;
  v_erros      jsonb := '[]'::jsonb;
begin
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'ob_cold_call_phone_apply: p_rows deve ser um array jsonb';
  end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
  begin
    v_evento := r->>'evento';

    ------------------------------------------------------------------ TENTATIVA
    if v_evento = 'tentativa' then
      v_status := r->>'status';
      if v_status is null or v_status not in ('pending', 'found', 'no_match', 'not_found', 'error') then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'status_invalido');
        continue;
      end if;
      v_lead := (r->>'lead_id')::uuid;
      select l.people_id into v_people from ob_leads l where l.id = v_lead;
      if not found then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'lead_inexistente');
        continue;
      end if;
      v_pk := coalesce(v_people::text, v_lead::text);

      -- a linha de controle da pessoa, se houver: pelo pk atual, pelo lead, ou por qualquer lead
      -- do mesmo people_id
      select c.* into v_ctl
        from ob_cold_call_phone_enrich c
       where c.pk = v_pk
          or c.lead_id = v_lead
          or (v_people is not null
              and (c.people_id = v_people
                   or c.lead_id in (select x.id from ob_leads x where x.people_id = v_people)))
       order by (c.pk = v_pk) desc, c.attempted_at desc
       limit 1
       for update;
      v_achou := found;

      n_tent := n_tent + 1;
      if not v_dry then
        if not v_achou then
          insert into ob_cold_call_phone_enrich
                 (pk, lead_id, people_id, apollo_person_id, apollo_request_id, status,
                  attempted_at, resolved_at, attempts, credits_est, error_reason)
          values (v_pk, v_lead, v_people,
                  nullif(btrim(r->>'apollo_person_id'), ''), nullif(btrim(r->>'apollo_request_id'), ''),
                  v_status, now(), case when v_status = 'pending' then null else now() end, 1,
                  greatest(coalesce((r->>'credits_est')::int, 0), 0),
                  case when v_status = 'error' then coalesce(nullif(btrim(r->>'error_reason'), ''), 'nao_informado') end);
        else
          update ob_cold_call_phone_enrich c
             set pk                = v_pk,
                 lead_id           = v_lead,
                 people_id         = coalesce(v_people, c.people_id),
                 apollo_person_id  = nullif(btrim(r->>'apollo_person_id'), ''),
                 apollo_request_id = nullif(btrim(r->>'apollo_request_id'), ''),
                 status            = v_status,
                 attempted_at      = now(),
                 resolved_at       = case when v_status = 'pending' then null else now() end,
                 attempts          = c.attempts + 1,
                 credits_est       = c.credits_est + greatest(coalesce((r->>'credits_est')::int, 0), 0),
                 error_reason      = case when v_status = 'error'
                                          then coalesce(nullif(btrim(r->>'error_reason'), ''), 'nao_informado') end
           where c.pk = v_ctl.pk;
        end if;
      end if;
      v_resultados := v_resultados || jsonb_build_object('indice', i,
                        'resultado', case when v_achou then 'tentativa_atualizada' else 'tentativa_criada' end);
      continue;
    end if;

    ------------------------------------------------------------------ WEBHOOK
    if v_evento = 'webhook' then
      v_apollo := nullif(btrim(r->>'apollo_person_id'), '');
      if v_apollo is null then
        v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'sem_apollo_person_id');
        continue;
      end if;
      n_hook := n_hook + 1;

      -- melhor numero: valido, celular, fora de lista de nao-ligar, confianca, posicao.
      -- numero marcado como invalido nao entra.
      select n into v_best
        from jsonb_array_elements(case when jsonb_typeof(r->'phone_numbers') = 'array'
                                       then r->'phone_numbers' else '[]'::jsonb end) as n
       where jsonb_typeof(n) = 'object'
         and ob_clean_phone(coalesce(nullif(btrim(n->>'sanitized_number'), ''), n->>'raw_number')) is not null
         and coalesce(n->>'status_cd', '') not ilike '%invalid%'
       order by (n->>'status_cd' = 'valid_number') desc nulls last,
                case lower(coalesce(n->>'type_cd', ''))
                  when 'mobile' then 0 when 'work_direct' then 1 when 'direct' then 1
                  when 'work_hq' then 3 when 'hq' then 3 else 2 end,
                -- dnc_status_cd do Apollo: 'found' = na lista de nao-ligar; 'not_found' e 'pending' nao
                (lower(coalesce(n->>'dnc_status_cd', '')) = 'found'),
                case lower(coalesce(n->>'confidence_cd', '')) when 'high' then 0 when 'medium' then 1 else 2 end,
                coalesce((n->>'position')::int, 999)
       limit 1;
      v_phone := ob_clean_phone(coalesce(nullif(btrim(v_best->>'sanitized_number'), ''), v_best->>'raw_number'));
      v_tipo  := lower(nullif(btrim(v_best->>'type_cd'), ''));

      v_achou := false;
      for v_ctl in
        select c.* from ob_cold_call_phone_enrich c
         where c.apollo_person_id = v_apollo
         order by c.attempted_at desc
         for update
      loop
        v_achou := true;

        -- reentrega: a tentativa ja foi fechada, nada muda
        if v_ctl.status <> 'pending' then
          n_ja_resolvido := n_ja_resolvido + 1;
          v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', 'ja_resolvido');
          continue;
        end if;

        v_people := coalesce(v_ctl.people_id, (select l.people_id from ob_leads l where l.id = v_ctl.lead_id));
        v_reserva := null;

        if v_phone is null then
          n_sem_tel := n_sem_tel + 1;
          v_res := 'sem_telefone';
        elsif v_people is not null and exists (select 1 from people p where p.id = v_people) then
          -- nunca sobrescreve: so grava quando o campo esta vazio
          if v_dry then
            select count(*)::int into v_n from people p
             where p.id = v_people and nullif(btrim(p.phones), '') is null;
          else
            update people p set phones = v_phone
             where p.id = v_people and nullif(btrim(p.phones), '') is null;
            get diagnostics v_n = row_count;
          end if;
          if v_n > 0 then n_people := n_people + 1; v_res := 'gravado_people';
          else n_ja_tinha := n_ja_tinha + 1; v_res := 'people_ja_tinha'; end if;
        else
          -- sem people (a criacao falhou ou nao houve empresa): guarda na reserva, que a view le
          v_reserva := v_phone;
          n_reserva := n_reserva + 1;
          v_res := 'reserva';
        end if;

        if not v_dry then
          update ob_cold_call_phone_enrich c
             set status       = case when v_phone is null then 'not_found' else 'found' end,
                 resolved_at  = now(),
                 people_id    = coalesce(v_people, c.people_id),
                 pk           = case when v_people is not null
                                      and not exists (select 1 from ob_cold_call_phone_enrich o
                                                       where o.pk = v_people::text and o.pk <> c.pk)
                                     then v_people::text else c.pk end,
                 phone        = coalesce(v_reserva, c.phone),
                 credits_est  = c.credits_est + case when v_tipo = 'mobile' then 8 else 0 end,
                 error_reason = null
           where c.pk = v_ctl.pk;
        end if;
        v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', v_res);
      end loop;

      if not v_achou then
        n_desconhecido := n_desconhecido + 1;
        v_resultados := v_resultados || jsonb_build_object('indice', i, 'resultado', 'desconhecido');
      end if;
      continue;
    end if;

    v_erros := v_erros || jsonb_build_object('indice', i, 'erro', 'evento_invalido');
  exception when others then
    -- uma linha problematica nao derruba o lote; o motivo volta para quem chamou
    v_erros := v_erros || jsonb_build_object('indice', i, 'erro', SQLERRM);
  end;
  end loop;

  return jsonb_build_object(
    'dry_run',         v_dry,
    'tentativas',      n_tent,
    'webhooks',        n_hook,
    'gravados_people', n_people,
    'people_ja_tinha', n_ja_tinha,
    'reservas',        n_reserva,
    'sem_telefone',    n_sem_tel,
    'ja_resolvidos',   n_ja_resolvido,
    'desconhecidos',   n_desconhecido,
    'resultados',      v_resultados,
    'erros',           v_erros);
end
$function$;

comment on function public.ob_cold_call_phone_apply(jsonb, boolean) is
  'Cold call: unico escritor de ob_cold_call_phone_enrich e de people.phones nesta feature. evento tentativa (pending/found/no_match/not_found/error) ou webhook (apollo_person_id + phone_numbers do Apollo). Nunca sobrescreve people.phones; sem people, guarda na reserva. Reentrega nao muda nada. dry_run verdadeiro por padrao. Nunca devolve telefone. So service_role.';

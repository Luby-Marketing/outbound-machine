-- Tarefa 9.3 — prova byte a byte, parte 1: o gerador sobre os 4 do piloto, SEM ENVIO.
-- Rodado em 2026-10-20 ~00:24 UTC pelo execute_sql, com a campanha 0ef9752f-977f-4c99-bed9-4487fa249cd6 PAUSADA
-- (arquivada logo depois; as 4 matriculas encerradas como 'expired' em 20/10 com o "sim" da dona — review M3).
-- Resultado: rascunhos 363bf993 / 50cbd9ca / 86d795ff / d006e1ab; 8 chamadas ao gen-li-copy v38, 8 x HTTP 200;
-- 8/8 md5(body_text) = ob_cx_round_items.copy_md5 (e = o carimbo da revisao 2 em ob_cx_review_marks, review da 9.0).
--
-- Fidelidade ao ob_tick (md5 c2445bab..., ramo MESSAGE, review da 9.0): os dois INSERT sao os do tick. Diferencas,
-- nenhuma no texto: (a) sem o UPDATE de ob_enrollments.active_li_outbox_id; (b) o 2o toque criado e gerado antes da
-- hora (o tick so o faria depois do wait); (c) sem lookup (network_distance nulo — o modo template nao o le);
-- (d) o gen-li-copy copia o prompt_version do ULTIMO toque gerado para li_outbox.prompt_version (fica _t2).

-- 1) os rascunhos, pelo mesmo INSERT do tick (trava: so com a campanha pausada e sem rascunho anterior)
do $f$
declare r record; v_lo uuid; v_n int := 0;
begin
  if (select status from ob_campaigns where id = '0ef9752f-977f-4c99-bed9-4487fa249cd6') <> 'paused' then raise exception 'campanha_nao_pausada'; end if;
  if exists (select 1 from li_outbox o join ob_enrollments e on e.id = o.ob_enrollment_id where e.campaign_id = '0ef9752f-977f-4c99-bed9-4487fa249cd6') then raise exception 'ja_tem_rascunho'; end if;
  for r in select e.id enr, e.assigned_linkedin_account acc, l.people_id, nullif(trim(coalesce(l.linkedin_url,'')),'') url
             from ob_enrollments e join ob_leads l on l.id = e.lead_id where e.campaign_id = '0ef9752f-977f-4c99-bed9-4487fa249cd6' loop
    insert into public.li_outbox(person_id, linkedin_url, unipile_account_id, campaign_id, prompt_version, language, status, current_step,
                                 ob_enrollment_id, created_at, updated_at)
    values (r.people_id, r.url, r.acc, null, 'cxe57624d3_t1', 'pt-BR', 'li_queued', 1, r.enr, now(), now())
    returning id into v_lo;
    insert into public.li_outbox_steps(outbox_id, step_no, action, prompt_version, status)
    values (v_lo, 0, 'message', 'cxe57624d3_t1', 'pending'), (v_lo, 2, 'message', 'cxe57624d3_t2', 'pending');
    v_n := v_n + 1;
  end loop;
  if v_n <> 4 then raise exception 'esperava 4, criou %', v_n; end if;
end $f$;

-- 2) o gerador publicado, chamado direto, com o corpo da resposta DESCARTADO (o texto nao passa pela conversa):
--    for o in <os 4 outbox_id>; do for s in 0 2; do
--      curl -s -o /dev/null -w 'HTTP %{http_code}\n' -X POST https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/gen-li-copy \
--        -H 'Content-Type: application/json' -d "{\"outbox_id\":\"$o\",\"step_no\":$s}"
--    done; done
--    (o gen-li-copy nao exige segredo — achado do motor registrado no README)

-- 3) a comparacao, so por md5
select left(l.id::text,8) lead, s.step_no, s.status, s.llm_model, s.char_count, char_length(s.body_text) len,
       md5(s.body_text) = i.copy_md5->>(case s.step_no when 0 then 't1' else 't2' end) igual_a_aprovacao,
       s.body_text = l.variables->>s.prompt_version igual_a_variavel, s.sent_at
  from li_outbox o join li_outbox_steps s on s.outbox_id = o.id join ob_enrollments e on e.id = o.ob_enrollment_id
  join ob_leads l on l.id = e.lead_id
  join ob_cx_round_items i on i.lead_id = l.id and i.round_id = 'e57624d3-47a9-4076-a534-47754d4d0b3a'
 where e.campaign_id = '0ef9752f-977f-4c99-bed9-4487fa249cd6' order by 1, 2;

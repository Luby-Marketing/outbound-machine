"""Runner de mutantes da tarefa 11.0 (alertas_11_lado_c_fechamento) e teste do rollback, num envelope só.

Com a 11.0 já no ar, o envelope primeiro roda o alertas_11_rollback.sql DENTRO da transação (volta ao estado da 10b,
conferido por md5: ROLLBACK-TESTE 1), depois, para cada mutante, um sub-bloco que roda a migração mutada (sem a
conferência do fim, nos de comportamento) + a suíte 11 e registra quais asserções caíram (raise warning 'MUTANTE
alertas_11 …', um por mutante, que fica no query_logs mesmo se o execute_sql do MCP cair por tempo). No fim reaplica
a migração inteira e desfaz de novo (ROLLBACK-TESTE 2: repetível) e termina em raise — nada fica.
A 31 (md5 dos corpos) cai com QUALQUER mutante de corpo: "pego" é cair alguma outra.
Uso: python -I alertas_11_lado_c_fechamento.mutantes.py <saida.sql>
"""
import hashlib, os, sys
sys.stdout.reconfigure(encoding='utf-8', newline='\n')
M = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/') + '/'


def lf(p): return open(M + p, 'rb').read().replace(b'\r\n', b'\n').decode('utf-8')


mig = lf('alertas_11_lado_c_fechamento.sql')
sui = lf('alertas_11_lado_c_fechamento.test.sql')
rb = lf('alertas_11_rollback.sql')
CORTE = 'do $confere$'
MUT = [  # id, tipo (comp = sem a conferência; guarda = migração inteira), de, para, nº de ocorrências, descrição
    ('M0', 'comp', '', '', 0, 'sem mutação'),
    ('M1', 'comp', "       and o.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)\n  )\n  select count(*)::integer, min(ev.created_at)",
     "       and o.created_at <= p_agora - make_interval(mins => l.minutos_sem_par)\n  )\n  select count(*)::integer, min(ev.created_at)", 1, '(C) borda dos 30 min'),
    ('M2', 'comp', "       and o.created_at >= p_agora - make_interval(hours => l.horas_busca)\n       and o.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)\n  )",
     "       and o.created_at > p_agora - make_interval(hours => l.horas_busca)\n       and o.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)\n  )", 1, '(C) borda das 24 h'),
    ('M3', 'comp', "ev.delivered_at is null or ev.delivered_at >= p_agora", "ev.delivered_at is null or ev.delivered_at > p_agora", 1, '(C) reflexo de entrega em p_agora vale'),
    ('M4', 'comp', "ev.bounced_at is null or ev.bounced_at >= p_agora", "ev.bounced_at is null or ev.bounced_at > p_agora", 1, '(C) reflexo de bounce em p_agora vale'),
    ('M5', 'comp', "else coalesce(ev.status, '') not in ('complained', 'replied')", "else coalesce(ev.status, '') not in ('complained')", 1, '(C) reclamação com replied conta'),
    ('M6', 'comp', "     where o.event_type in ('delivered', 'bounced', 'complained')\n       and o.provider = 'resend'\n       and o.channel = 'email'\n       and o.created_at >= p_agora",
     "     where o.event_type in ('delivered', 'bounced', 'complained', 'opened')\n       and o.provider = 'resend'\n       and o.channel = 'email'\n       and o.created_at >= p_agora", 1, '(C) opened entra'),
    ('M7', 'comp', "       and o.provider = 'resend'\n       and o.channel = 'email'\n       and o.created_at >= p_agora - make_interval(hours => l.horas_busca)\n",
     "       and o.created_at >= p_agora - make_interval(hours => l.horas_busca)\n", 1, '(C) qualquer provider e canal'),
    ('M8', 'comp', "(count(*) filter (where ev.event_type <> 'delivered'))::integer", "(count(*) filter (where ev.event_type = 'bounced'))::integer", 1, '(C) conta de bounce/reclamação sem a reclamação'),
    ('M9', 'comp', "  if v_a < v_lim and v_b < v_lim and v_c < v_lim then", "  if v_a < v_lim and v_b < v_lim then", 1, '(C) não abre a chave'),
    ('M10', 'comp', "         (case when v_a > 0 or v_b > 0\n               then 'O nosso webhook do Resend parou de registrar os eventos de e-mail'\n               else 'O nosso webhook do Resend registrou eventos de e-mail sem aplicá-los às campanhas' end)::text,",
     "         'O nosso webhook do Resend parou de registrar os eventos de e-mail'::text,", 1, 'título único'),
    ('M11', 'comp', "              case when v_c > 0\n                   then 'Nos eventos registrados", "              case when false\n                   then 'Nos eventos registrados", 1, 'linha 3 sem a frase do (C)'),
    ('M20', 'comp', "when 'delivered' then ev.delivered_at is null or ev.delivered_at >= p_agora", "when 'delivered' then ev.delivered_at is null", 1, '(C) reflexo de entrega sem a hora'),
    ('M12', 'comp', "v_ate - make_interval(mins => v_minutos)", "p_opened_at - make_interval(mins => v_minutos)", 3, 'motivo: M só o conjunto da abertura'),
    ('M13', 'comp', "        if v_faltaram > 0 and v_chegaram = v_faltaram and v_ate = now() then", "        if v_chegaram > 0 then", 1, 'motivo: 🟢 com o primeiro (a regra da 10b)'),
    ('M14', 'comp', "                   where o.dedupe_key = e.dedupe_key\n                     and o.created_at < now()) as chegou", "                   where o.dedupe_key = e.dedupe_key) as chegou", 1, 'motivo: par depois do fechamento vale'),
    ('M15', 'comp', "and v_chegaram = v_faltaram and v_ate = now() then", "and v_chegaram = v_faltaram then", 1, 'motivo: 🟢 mesmo aberto mais de 7 dias'),
    ('M16', 'comp', "             and not (coalesce(a.tags ilike '%warmup%' or a.tags ilike '%ops-alert%', false)\n", "             and not (false\n", 1, 'motivo: sem o filtro de tag do warm-up'),
    ('M17', 'comp', "                   else case when coalesce(x.status, '') in ('complained', 'replied') then o.created_at end", "                   else null::timestamptz", 1, 'motivo: reclamação refletida conta como perdida'),
    ('M18', 'comp', "and i.tipo in ('email.bounced', 'email.complained', 'bounced', 'complained')", "and i.tipo in ('email.bounced', 'email.complained', 'complained')", 1, 'motivo: bounce do (C) fora da conta'),
    ('M19', 'comp', "             and o.created_at >= p_opened_at - make_interval(hours => v_horas + 1)\n             and o.created_at <  v_ate", "             and o.created_at > p_opened_at\n             and o.created_at <  v_ate", 1, 'motivo: evento de antes da abertura não vale no (B)'),
    ('M21', 'comp', "         where i.chegou is null\n            or i.chegou >= greatest(p_opened_at, i.ts + make_interval(mins => v_minutos));", "         where true;", 1, 'motivo: conta até quem chegou na hora'),
    ('G1', 'guarda', "      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377da'),", "      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377db'),", 1, 'estado de partida diferente'),
    ('G2', 'guarda', "$c1$  v_ultimo  timestamptz;\nbegin\n$c1$", "$c1$  v_ultimo timestamptz;\nbegin\n$c1$", 1, 'âncora que não existe'),
    ('G3', 'guarda', "        if v_faltaram > 0 and v_chegaram = v_faltaram and v_ate = now() then", "        if v_chegaram > 0 then", 1, 'M13 com a conferência'),
]
lin = []
for mid, t, de, para, n, d in MUT:
    alvo = mig.split(CORTE)[0] if t == 'comp' else mig
    if de:
        assert alvo.count(de) == n, (mid, alvo.count(de))
    lin.append("    ('%s','%s',$q11$%s$q11$,$q11$%s$q11$,'%s')" % (mid, t, de, para, d))
for tag in ('$M11$', '$S11$', '$R11$', '$q11$'):
    assert tag not in mig and tag not in sui and tag not in rb
md5 = lambda x: hashlib.md5(x.encode()).hexdigest()
s = f"""do $mut$
declare
  v_mig text := $M11${mig}$M11$;
  v_sui text := $S11${sui}$S11$;
  v_rb  text := $R11${rb}$R11$;
  v_corte constant text := $q11${CORTE}$q11$;
  m record; v_err text; v_cai text; v_lin text; v_out text := ''; v_x text;
begin
  raise warning '[ARQUIVO 11.0 mutantes mig md5=% · suite md5=% · rollback md5=%]', md5(v_mig), md5(v_sui), md5(v_rb);
  execute v_rb;
  select string_agg(p.proname || '=' || left(md5(p.prosrc), 8), ',' order by p.proname) into v_x from pg_proc p
   where p.oid in ('public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure, 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure, 'public.ob_resend_webhook_parado_limites()'::regprocedure);
  raise warning 'ROLLBACK-TESTE 1 alertas_11 % %', case when v_x = 'ob_alert_motivo=30d968d5,ob_email_health_alerts=0ad45f1c,ob_resend_webhook_parado=d0bd532b,ob_resend_webhook_parado_limites=38601f19' then 'ok' else 'FALHOU' end, v_x;
  v_out := 'rollback 1: ' || v_x;
  for m in select * from (values
{(','+chr(10)).join(lin)}
  ) v(id, tipo, de, para, descr) loop
    begin
      execute replace(case m.tipo when 'comp' then split_part(v_mig, v_corte, 1) else v_mig end,
                      case when m.de = '' then chr(1) else m.de end, m.para);
      execute v_sui;
      v_err := 'sem placar';
    exception when others then v_err := sqlerrm;
    end;
    select string_agg(x[1], ',' order by x[1]) into v_cai from regexp_matches(v_err, E'\\n(\\\\d\\\\d) ', 'g') x;
    v_lin := m.id || ' (' || m.descr || '): ' || case when v_err like 'PLACAR%' then split_part(v_err, ' · ', 1) || ' · caíram ' || coalesce(v_cai, 'nenhuma') else 'ABORTOU: ' || left(v_err, 160) end;
    raise warning 'MUTANTE alertas_11 mig md5=% · %', md5(v_mig), v_lin;
    v_out := v_out || E'\\n' || v_lin;
  end loop;
  execute v_mig;
  execute v_rb;
  select string_agg(p.proname || '=' || left(md5(p.prosrc), 8), ',' order by p.proname) into v_x from pg_proc p
   where p.oid in ('public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure, 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure, 'public.ob_resend_webhook_parado_limites()'::regprocedure);
  raise warning 'ROLLBACK-TESTE 2 alertas_11 % % · a chave roda: % linha(s) agora', case when v_x = 'ob_alert_motivo=30d968d5,ob_email_health_alerts=0ad45f1c,ob_resend_webhook_parado=d0bd532b,ob_resend_webhook_parado_limites=38601f19' then 'ok' else 'FALHOU' end, v_x,
    (select count(*) from public.ob_email_health_alerts(now()) a where a.alert_key = 'resend_webhook_parado');
  raise exception 'MUTANTES alertas_11 · mig md5=% · suite md5=% · rollback md5=% %', md5(v_mig), md5(v_sui), md5(v_rb), v_out || E'\\nrollback 2: ' || v_x;
end
$mut$;
"""
assert 'delete from' not in s.lower()
assert sum(1 for c in s if ord(c) < 32 and c != '\n') == 0
open(sys.argv[1], 'w', encoding='utf-8', newline='\n').write(s)
print(len(s.encode()), md5(mig), md5(sui), md5(rb))

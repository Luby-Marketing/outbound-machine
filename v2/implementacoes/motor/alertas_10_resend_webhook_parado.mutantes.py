"""Runner de mutantes da tarefa 10.0 (alertas_10_resend_webhook_parado, o nosso resend-webhook parado).

Gera UM do-bloco que, para cada mutante escolhido, aplica a troca no TEXTO da migração, executa a migração e a suíte
numa subtransação (o raise do placar desfaz tudo) e anota quais asserções caíram. Cada mutante deixa um
raise warning 'MUTANTE alertas_10 …' (o query_logs guarda os que rodaram, mesmo se o execute_sql cair por tempo aos
~60 s) e o bloco termina em raise exception 'MUTANTES …'.

- Mutantes de comportamento ('comp'): a migração roda SEM a seção 4 (conferência dos md5). A 38 (md5 dos corpos) e a
  36/37 (prova reversa) caem com mutante de corpo por construção: "pego" = cair outra além delas.
- Mutantes de guarda ('guarda'): a migração inteira; o esperado é ela abortar.
- Cada troca tem de aparecer EXATAMENTE 1 vez no texto que roda (o gerador confere).

Uso: python -I alertas_10_resend_webhook_parado.mutantes.py SAIDA.sql [ID,ID,...]   (sem ids = todos)
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_10_resend_webhook_parado.sql'
SUI = BASE + '/alertas_10_resend_webhook_parado.test.sql'
CORTE = '-- -----------------------------------------------------------------------------\n-- 4) Conferência'
A_FIM = "           and e.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)\n      ) e"
A_INI = "           and e.created_at >= p_agora - make_interval(hours => l.horas_busca)\n           and e.created_at <  p_agora"
B_FIM = "           and x.sent_at <  p_agora - make_interval(mins => l.minutos_sem_par)\n      ) x\n     where x.resend_email_id is not null\n  ), nossos"
B_INI = "           and x.sent_at >= p_agora - make_interval(hours => l.horas_busca)\n           and x.sent_at <  p_agora - make_interval(mins => l.minutos_sem_par)\n      ) x\n     where x.resend_email_id is not null\n  ), nossos"
WM = "              or (exists (select 1 from warmup_mailboxes m where lower(m.address) = s.de)\n                  and exists (select 1 from warmup_mailboxes m where lower(m.address) = s.para))"

MUTANTES = [
    ('M0', 'comp', '', '', 'sem mutação'),
    ('M1', 'comp', A_FIM, A_FIM.replace('<  p_agora', '<= p_agora'), '(A) borda dos 30 min inclusiva'),
    ('M2', 'comp', A_INI, A_INI.replace('>= p_agora', '> p_agora'), '(A) borda das 24 h exclusiva'),
    ('M3', 'comp', "                          and o.created_at < p_agora)\n  )",
     "                          and o.created_at <= p_agora)\n  )", '(A) par gravado em p_agora já vale'),
    ('M4', 'comp', "                        where o.dedupe_key = e.dedupe_key\n                          and o.created_at < p_agora)\n  )",
     "                        where o.dedupe_key = e.dedupe_key)\n  )", '(A) par gravado depois de p_agora vale (sem reprodução histórica)'),
    ('M5', 'comp', "   where not (coalesce(s.tags ilike '%warmup%' or s.tags ilike '%ops-alert%', false)",
     "   where not (false", '(A) sem o filtro das tags warmup/ops-alert'),
    ('M6', 'comp', WM, "              or false", '(A) sem o filtro das caixas do warm-up'),
    ('M7', 'comp', WM, WM.replace("s.de)\n                  and exists", "s.de)\n                  or exists"), '(A) caixa do warm-up de um lado só basta'),
    ('M8', 'comp', "              or exists (select 1 from warmup_log w where w.resend_email_id = s.provider_message_id)",
     "              or false", '(A) sem o filtro do warmup_log'),
    ('M9', 'comp', "     where tipos.t like 'email.%'\n       and not exists", "     where tipos.t is not null\n       and not exists", '(A) tipos fora de email.* contam'),
    ('M10', 'comp', "lower(e.email_from) as de", "e.email_from as de", '(A) caixa comparada sem lower()'),
    ('M11', 'comp', B_FIM, B_FIM.replace('<  p_agora', '<= p_agora'), '(B) borda dos 30 min inclusiva'),
    ('M12', 'comp', B_INI, B_INI.replace('>= p_agora', '> p_agora', 1), '(B) borda das 24 h exclusiva'),
    ('M13', 'comp', "       and o.created_at <  p_agora\n       and o.provider_message_id is not null",
     "       and o.created_at <= p_agora\n       and o.provider_message_id is not null", '(B) evento gravado em p_agora já vale'),
    ('M14', 'comp', "  ), nossos as materialized (\n    select distinct o.provider_message_id as pm\n      from outbound_events o\n     where o.provider = 'resend'\n       and o.channel = 'email'",
     "  ), nossos as materialized (\n    select distinct o.provider_message_id as pm\n      from outbound_events o\n     where true", '(B) evento de qualquer provider/canal vale'),
    ('M15', 'comp', "  v_lim := case when coalesce(p_aberta, false) then 1 else l.eventos_minimos end;",
     "  v_lim := l.eventos_minimos;", 'sem retenção'),
    ('M16', 'comp', "  if v_a < v_lim and v_b < v_lim then", "  if v_a < v_lim then", 'só (A) abre'),
    ('M17', 'comp', "  if v_a < v_lim and v_b < v_lim then", "  if v_a < v_lim or v_b < v_lim then", 'abre só com (A) e (B) juntos'),
    ('M18', 'comp', "case when v_b_ext = 0 then ', e o sistema", "case when v_b_ext > 0 then ', e o sistema", 'texto dos dois canos invertido'),
    ('M19', 'comp', "         'warn'::text,\n         'O nosso webhook", "         'error'::text,\n         'O nosso webhook", 'severidade 🔴'),
    ('M20', 'comp', "public.ob_alert_num_texto(v_a), l.horas_busca, l.minutos_sem_par,",
     "public.ob_alert_num_texto(v_a), 24, 30,", 'números fixos no texto'),
    ('M21', 'comp', "         and o.created_at > p_opened_at;\n      with enviados",
     "         and o.created_at > p_opened_at - interval '100 years';\n      with enviados", 'motivo 🟢 sem prova (par de antes da abertura)'),
    ('M22', 'comp', "         and o.provider_message_id in (select v.resend_email_id from enviados v);",
     "         and true;", 'motivo 🟢 com qualquer evento nosso depois da abertura'),
    ('M23', 'comp', "from public.ob_resend_webhook_parado(p_agora, v_abertos ? 'resend_webhook_parado') w;",
     "from public.ob_resend_webhook_parado(p_agora, false) w;", 'fonte email sem a retenção pelo estado'),
    ('M24', 'comp', "  select 3, 30, 24\n$$;", "  select 4, 30, 24\n$$;", 'mínimo 4'),
    ('G1', 'guarda', "('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),\n      ('public.ob_alert_motivo(text, text, timestamptz)', '2fd40e72c50afa2d8a3a50eb718d4724'),\n      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),\n      ('public.ob_email_events_parado_limites()', '1df3d105e00683703d5b08a2bcc41f18'),\n      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),\n      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)\n  loop\n    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then\n      raise exception 'alertas_10: % mudou",
     "('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d8'),\n      ('public.ob_alert_motivo(text, text, timestamptz)', '2fd40e72c50afa2d8a3a50eb718d4724'),\n      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),\n      ('public.ob_email_events_parado_limites()', '1df3d105e00683703d5b08a2bcc41f18'),\n      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),\n      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)\n  loop\n    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then\n      raise exception 'alertas_10: % mudou",
     'estado de partida da fonte diferente'),
    ('G2', 'guarda', "$m1$\n    else\n      classe := 'encerrado';", "$m1$\n    else\n      classe  := 'encerrado';", 'âncora do motivo que não existe'),
    ('G3', 'guarda', "  v_lim := case when coalesce(p_aberta, false) then 1 else l.eventos_minimos end;",
     "  v_lim := l.eventos_minimos;", 'M15 com a conferência ligada'),
]


def ler(p):
    b = open(p, 'rb').read()
    assert b'\r' not in b, p + ' tem CRLF'
    return b.decode('utf-8'), hashlib.md5(b).hexdigest(), len(b)


def main(saida, ids=None):
    mig, mig_md5, mig_len = ler(MIG)
    sui, sui_md5, sui_len = ler(SUI)
    assert mig.count(CORTE) == 1
    for tag in ('$M10$', '$S10$', '$q10$'):
        assert tag not in mig and tag not in sui
    linhas = []
    for mid, tipo, de, para, desc in MUTANTES:
        if ids and mid not in ids:
            continue
        alvo = mig.split(CORTE)[0] if tipo == 'comp' else mig
        if de:
            assert alvo.count(de) == 1, (mid, 'aparece %d vez(es)' % alvo.count(de))
        linhas.append("    (%s, %s, $q10$%s$q10$, $q10$%s$q10$, %s)" % (
            "'" + mid + "'", "'" + tipo + "'", de, para, "'" + desc.replace("'", "''") + "'"))
    sql = f"""do $mut$
declare
  v_mig  text := $M10${mig}$M10$;
  v_sui  text := $S10${sui}$S10$;
  v_corte constant text := $q10${CORTE}$q10$;
  m      record;
  v_err  text;
  v_cai  text;
  v_lin  text;
  v_t0   timestamptz;
  v_out  text := '';
begin
  raise warning '[ARQUIVO 10.0 mutantes mig md5=% bytes=% · suite md5=% bytes=%]',
    md5(v_mig), octet_length(convert_to(v_mig, 'UTF8')), md5(v_sui), octet_length(convert_to(v_sui, 'UTF8'));
  for m in select * from (values
{(','+chr(10)).join(linhas)}
  ) v(id, tipo, de, para, descr) loop
    v_t0 := clock_timestamp();
    begin
      execute replace(case m.tipo when 'comp' then split_part(v_mig, v_corte, 1) else v_mig end,
                      case when m.de = '' then chr(1) else m.de end, m.para);
      execute v_sui;
      v_err := 'sem placar';
    exception when others then
      v_err := sqlerrm;
    end;
    select string_agg(x[1], ',' order by x[1]) into v_cai from regexp_matches(v_err, E'\\n(\\\\d\\\\d) ', 'g') x;
    v_lin := m.id || ' (' || m.descr || '): '
             || case when v_err like 'PLACAR%' then split_part(v_err, ' · ', 1) || ' · caíram ' || coalesce(v_cai, 'nenhuma')
                     else 'ABORTOU: ' || left(v_err, 160) end;
    raise warning 'MUTANTE alertas_10 mig md5=% · % (% ms)', md5(v_mig), v_lin,
      round(extract(epoch from clock_timestamp() - v_t0) * 1000);
    v_out := v_out || E'\\n' || v_lin;
  end loop;
  raise exception 'MUTANTES alertas_10 · mig md5=% · suite md5=% %', md5(v_mig), md5(v_sui), v_out;
end
$mut$;
"""
    open(saida, 'w', encoding='utf-8', newline='\n').write(sql)
    print('mig', mig_md5, mig_len, '· suite', sui_md5, sui_len, '· runner', len(sql.encode()), 'bytes', len(linhas), 'mutantes')


if __name__ == '__main__':
    main(sys.argv[1], set(sys.argv[2].split(',')) if len(sys.argv) > 2 else None)

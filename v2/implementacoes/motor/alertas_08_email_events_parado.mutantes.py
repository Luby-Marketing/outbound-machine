"""Runner de mutantes da tarefa 8.0 (alertas_08_email_events_parado).

Gera UM do-bloco que, para cada mutante, aplica a troca no TEXTO da migração, executa a migração e a suíte numa
subtransação (o raise do placar desfaz tudo) e anota quais asserções caíram. Termina em raise exception 'MUTANTES …'.

- Mutantes de comportamento ('comp'): a migração roda SEM a seção 3 (conferência dos md5), senão ela abortaria antes
  da suíte. A 34 (md5 dos corpos) cai com qualquer mutante de corpo por construção: "pego" = cair outra além dela
  (e a 30/31, prova reversa, para os mutantes dentro dos trechos do patch).
- Mutantes de guarda ('guarda'): a migração inteira; o esperado é ela abortar com a mensagem da guarda.
- M0: sem mutação (a suíte inteira tem de passar, 38/38).

Uso: python -I alertas_08_email_events_parado.mutantes.py SAIDA.sql
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_08_email_events_parado.sql'
SUI = BASE + '/alertas_08_email_events_parado.test.sql'
CORTE = '-- -----------------------------------------------------------------------------\n-- 3) Conferência'

MUTANTES = [
    ('M0', 'comp', '', '', 'sem mutação'),
    ('M1', 'comp', "     and o.created_at >= p_agora - make_interval(mins => l.minutos_sem_evento)",
     "     and o.created_at > p_agora - make_interval(mins => l.minutos_sem_evento)", 'janela do nosso cano aberta embaixo'),
    ('M2', 'comp', "     and o.created_at <  p_agora;", "     and o.created_at <= p_agora;", 'janela do nosso cano fechada em cima'),
    ('M3', 'comp', "  if v_ultima >= p_agora - make_interval(mins => l.minutos_sem_evento) then",
     "  if v_ultima > p_agora - make_interval(mins => l.minutos_sem_evento) then", 'borda do email_events estrita'),
    ('M4', 'comp', "  if not coalesce(p_aberta, false) and v_oe < l.eventos_minimos then",
     "  if v_oe < l.eventos_minimos then", 'sem retenção'),
    ('M5', 'comp', "  if not coalesce(p_aberta, false) and v_oe < l.eventos_minimos then",
     "  if not coalesce(p_aberta, false) and v_oe <= l.eventos_minimos then", 'mínimo estrito (>)'),
    ('M6', 'comp', "\n     and o.channel = 'email'", "", 'sem o filtro de canal'),
    ('M7', 'comp', "   where o.provider = 'resend'", "   where o.provider is not null", 'sem o filtro de provider'),
    ('M8', 'comp', "       where e.event_type = tipos.t\n         and e.created_at < p_agora",
     "       where e.event_type = 'email.sent'\n         and e.created_at < p_agora", 'email_events lido só pelo email.sent'),
    ('M9', 'comp', "             and e.created_at > p_opened_at",
     "             and e.created_at > p_opened_at - interval '100 years'", 'motivo 🟢 sem prova (evento antes da abertura)'),
    ('M10', 'comp', "    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;",
     "    from public.ob_email_events_parado(p_agora, false) z;", 'fonte email sem a retenção pelo estado'),
    ('M11', 'comp', "  return query\n  select z.alert_key, z.severity, z.title, z.detail, z.notify\n"
                    "    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;\n", "",
     'fonte email sem a chave'),
    ('M12', 'comp', "         'warn'::text,", "         'error'::text,", 'severidade 🔴'),
    ('M13', 'comp', "  if v_ultima >= p_agora - make_interval(mins => l.minutos_sem_evento) then\n    return;",
     "  if v_ultima >= p_agora - make_interval(mins => l.minutos_sem_evento) and not coalesce(p_aberta, false) then\n    return;",
     'retenção que não acaba quando o email_events volta'),
    ('M14', 'comp', "  select 60, 10\n", "  select 120, 10\n", 'janela de 2 h'),
    ('G1', 'guarda', "'83fc5bdffe3994e22f2315292b1a38b4'", "'83fc5bdffe3994e22f2315292b1a38b5'",
     'estado de partida da fonte email diferente'),
    ('G2', 'guarda', "$a1$    from public.ob_email_respostas_mudas", "$a1$   from public.ob_email_respostas_mudas",
     'âncora da fonte email que não bate'),
    ('G3', 'guarda', "  if not coalesce(p_aberta, false) and v_oe < l.eventos_minimos then",
     "  if not coalesce(p_aberta, false) and v_oe <= l.eventos_minimos then", 'M5 com a conferência ligada'),
]


def ler(p):
    b = open(p, 'rb').read()
    assert b'\r' not in b, p + ' tem CRLF'
    return b.decode('utf-8'), hashlib.md5(b).hexdigest(), len(b)


def main(saida):
    mig, mig_md5, mig_len = ler(MIG)
    sui, sui_md5, sui_len = ler(SUI)
    assert mig.count(CORTE) == 1
    for tag in ('$M8$', '$S8$', '$q8$'):
        assert tag not in mig and tag not in sui
    linhas = []
    for mid, tipo, de, para, desc in MUTANTES:
        alvo = mig.split(CORTE)[0] if tipo == 'comp' else mig
        if de:
            n = alvo.count(de)
            assert n >= 1, (mid, 'não aplica')
        linhas.append("    (%s, %s, $q8$%s$q8$, $q8$%s$q8$, %s)" % (
            "'" + mid + "'", "'" + tipo + "'", de, para, "'" + desc.replace("'", "''") + "'"))
    sql = f"""do $mut$
declare
  v_mig  text := $M8${mig}$M8$;
  v_sui  text := $S8${sui}$S8$;
  v_corte constant text := $q8${CORTE}$q8$;
  m      record;
  v_err  text;
  v_cai  text;
  v_out  text := '';
begin
  raise warning '[ARQUIVO 8.0 mutantes mig md5=% bytes=% · suite md5=% bytes=%]',
    md5(v_mig), octet_length(convert_to(v_mig, 'UTF8')), md5(v_sui), octet_length(convert_to(v_sui, 'UTF8'));
  for m in select * from (values
{(','+chr(10)).join(linhas)}
  ) v(id, tipo, de, para, descr) loop
    begin
      execute replace(case m.tipo when 'comp' then split_part(v_mig, v_corte, 1) else v_mig end,
                      case when m.de = '' then chr(1) else m.de end, m.para);
      execute v_sui;
      v_err := 'sem placar';
    exception when others then
      v_err := sqlerrm;
    end;
    select string_agg(x[1], ',' order by x[1]) into v_cai from regexp_matches(v_err, E'\\n(\\\\d\\\\d) ', 'g') x;
    v_out := v_out || E'\\n' || m.id || ' (' || m.descr || '): '
             || case when v_err like 'PLACAR%' then split_part(v_err, ' · ', 1) || ' · caíram ' || coalesce(v_cai, 'nenhuma')
                     else 'ABORTOU: ' || left(v_err, 160) end;
  end loop;
  raise exception 'MUTANTES alertas_08 · mig md5=% · suite md5=% %', md5(v_mig), md5(v_sui), v_out;
end
$mut$;
"""
    open(saida, 'w', encoding='utf-8', newline='\n').write(sql)
    print('mig', mig_md5, mig_len, '· suite', sui_md5, sui_len, '· runner', len(sql.encode()), 'bytes')


if __name__ == '__main__':
    main(sys.argv[1])

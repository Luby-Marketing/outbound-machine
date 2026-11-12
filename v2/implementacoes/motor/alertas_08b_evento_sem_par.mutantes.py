"""Runner de mutantes da tarefa 8.0b (alertas_08b_evento_sem_par, regra "evento sem par").

Gera UM do-bloco que, para cada mutante, aplica a troca no TEXTO da migração, executa a migração e a suíte numa
subtransação (o raise do placar desfaz tudo) e anota quais asserções caíram. Termina em raise exception 'MUTANTES …'.

- Mutantes de comportamento ('comp'): a migração roda SEM a seção 3 (conferência dos md5). A 30 (md5 dos corpos) e a
  28/29 (prova reversa) caem com qualquer mutante de corpo por construção: "pego" = cair outra além delas.
- Mutantes de guarda ('guarda'): a migração inteira; o esperado é ela abortar.
- Cada troca tem de aparecer pelo menos 1 vez no texto (o gerador confere); as que só podem tocar o corpo NOVO levam
  contexto que só existe nele (o corpo da 8.0 também está no texto, como âncora).

Uso: python -I alertas_08b_evento_sem_par.mutantes.py SAIDA.sql
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_08b_evento_sem_par.sql'
SUI = BASE + '/alertas_08b_evento_sem_par.test.sql'
CORTE = '-- -----------------------------------------------------------------------------\n-- 3) Conferência'

MUTANTES = [
    ('M0', 'comp', '', '', 'sem mutação'),
    ('M1', 'comp', "     and o.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)",
     "     and o.created_at <= p_agora - make_interval(mins => l.minutos_sem_par)", 'borda dos 30 min inclusiva'),
    ('M2', 'comp', "     and o.created_at >= p_agora - make_interval(hours => l.horas_busca)",
     "     and o.created_at > p_agora - make_interval(hours => l.horas_busca)", 'borda das 24 h exclusiva'),
    ('M3', 'comp', "                        and e.created_at < p_agora);",
     "                        and e.created_at <= p_agora);", 'par gravado em p_agora já vale'),
    ('M4', 'comp', "                      where e.dedupe_key = 'resend:' || o.provider_event_id\n                        and e.created_at < p_agora);",
     "                      where e.dedupe_key = 'resend:' || o.provider_event_id);", 'par gravado depois de p_agora vale (sem reprodução histórica)'),
    ('M5', 'comp', "(case when coalesce(p_aberta, false) then 1 else l.eventos_minimos end)",
     "(l.eventos_minimos)", 'sem retenção'),
    ('M6', 'comp', "  if v_n < (case when", "  if v_n <= (case when", 'mínimo estrito'),
    ('M7', 'comp', "     and o.channel = 'email'\n     and o.created_at >= p_agora - make_interval(hours => l.horas_busca)",
     "     and o.created_at >= p_agora - make_interval(hours => l.horas_busca)", 'sem o filtro de canal'),
    ('M8', 'comp', "   where o.provider = 'resend'\n     and o.channel = 'email'\n     and o.created_at >= p_agora - make_interval(hours => l.horas_busca)",
     "   where o.provider is not null\n     and o.channel = 'email'\n     and o.created_at >= p_agora - make_interval(hours => l.horas_busca)", 'sem o filtro de provider'),
    ('M9', 'comp', "                        and e.created_at < p_agora);",
     "                        and e.created_at < p_agora and e.created_at >= o.created_at);", 'par anterior ao nosso evento não vale (o nosso webhook atrasado acusa o alimentador)'),
    ('M10', 'comp', "         and e.created_at > p_opened_at;",
     "         and e.created_at > p_opened_at - interval '100 years';", 'motivo 🟢 sem prova (par de antes da abertura)'),
    ('M11', 'comp', "                public.ob_alert_num_texto(v_n), l.horas_busca, l.minutos_sem_par,",
     "                public.ob_alert_num_texto(v_n), 24, 30,", 'números fixos no texto (MI2)'),
    ('M12', 'comp', "         'warn'::text,\n         'Eventos de e-mail pararam de chegar aos avisos de bounce'::text,\n         format(",
     "         'error'::text,\n         'Eventos de e-mail pararam de chegar aos avisos de bounce'::text,\n         format(", 'severidade 🔴'),
    ('M13', 'comp', "                 when v_ultima < v_desde", "                 when v_ultima > v_desde", 'parada total × parcial invertida'),
    ('M14', 'comp', "  select 3, 30, 24\n", "  select 4, 30, 24\n", 'mínimo 4'),
    ('G1', 'guarda', "'5fa3d882c669012e9aef0ce1b3852ca7'", "'5fa3d882c669012e9aef0ce1b3852ca8'",
     'estado de partida da chave diferente'),
    ('G2', 'guarda', "$e1$  v_quando       timestamptz;", "$e1$  v_quando timestamptz;", 'âncora do motivo que não existe'),
    ('G3', 'guarda', "  if v_n < (case when", "  if v_n <= (case when", 'M6 com a conferência ligada'),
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
            assert alvo.count(de) >= 1, (mid, 'não aplica')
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
  raise warning '[ARQUIVO 8.0b mutantes mig md5=% bytes=% · suite md5=% bytes=%]',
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
  raise exception 'MUTANTES alertas_08b · mig md5=% · suite md5=% %', md5(v_mig), md5(v_sui), v_out;
end
$mut$;
"""
    open(saida, 'w', encoding='utf-8', newline='\n').write(sql)
    print('mig', mig_md5, mig_len, '· suite', sui_md5, sui_len, '· runner', len(sql.encode()), 'bytes')


if __name__ == '__main__':
    main(sys.argv[1])

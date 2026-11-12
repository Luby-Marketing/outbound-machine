"""Runner de mutantes da tarefa 9.0 (alertas_09_endereco_2o_bounce, K4: endereço da exceção entrega_recente só no 2º
bounce).

Gera UM do-bloco que, para cada mutante, aplica as trocas no TEXTO da migração, executa a migração e a suíte numa
subtransação (o raise do placar desfaz tudo) e anota quais asserções caíram — com um raise warning por mutante (fica no
query_logs mesmo se a chamada cair por tempo) e um raise exception 'MUTANTES …' no fim.

- Mutantes de comportamento ('comp'): a migração roda SEM a seção 3 (conferência dos md5). A P01 (md5 dos corpos) cai
  com qualquer mutante de corpo por construção: "pego" = cair outra além dela.
- Mutantes de guarda ('guarda'): a migração inteira; o esperado é ela abortar (sem PLACAR).
- Cada troca tem de aparecer exatamente 1 vez no texto alvo (o gerador confere).
- Contra o estado PUBLICADO (desde 09/11 20:20:36): a guarda da migração exige a rotina e as cargas no md5 de partida
  (b556affc…/a8bffb70…/e0106b0a…) e as funções novas ausentes, e o vivo é o da 9.0 (8a16d920…). Por isso cada mutante
  roda, na MESMA subtransação, motor/alertas_09_rollback.sql antes da migração mutante: o rollback devolve os corpos
  antigos e renomeia as funções novas (o caminho testado em alertas_09_rollback.teste.sql), e o raise do fim desfaz os
  dois. Sem `--sem-rollback`, o gerador embute o rollback; com ele, roda como na 1ª rodada (só contra o estado de antes).

Uso: python -I alertas_09_endereco_2o_bounce.mutantes.py SAIDA.sql [M0,M13,...] [--sem-rollback]
(a lista opcional limita os mutantes de uma rodada: a chamada do MCP cai por tempo em ~60 s, ~3,6 s por mutante)
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_09_endereco_2o_bounce.sql'
SUI = BASE + '/alertas_09_endereco_2o_bounce.test.sql'
RB = BASE + '/alertas_09_rollback.sql'
CORTE = '-- -----------------------------------------------------------------------------\n-- 3) Conferência'

MUTANTES = [
    ('M0', 'comp', [], 'sem mutação'),
    ('M1', 'comp', [("  select 2, interval '30 days'\n", "  select 1, interval '30 days'\n")], 'mínimo 1 (o 1º bounce já suprime)'),
    ('M2', 'comp', [("  select 2, interval '30 days'\n", "  select 3, interval '30 days'\n")], 'mínimo 3'),
    ('M3', 'comp', [("where (b ->> 'ts')::timestamptz >= r.ts - v_janela_end", "where (b ->> 'ts')::timestamptz > r.ts - v_janela_end")],
     'rotina: borda da janela exclusiva'),
    ('M4', 'comp', [("  select 2, interval '30 days'\n", "  select 2, interval '31 days'\n")], 'janela de 31 dias'),
    ('M5', 'comp', [("v_nb := (select count(distinct b ->> 'envio')::int", "v_nb := (select count(b ->> 'envio')::int")],
     'rotina: o mesmo envio repetido conta 2'),
    ('M6', 'comp', [("select coalesce(jsonb_object_agg(b.endereco, b.envios), '{}'::jsonb) into v_bounces_end\n      from (select e.endereco,",
                     "select coalesce(jsonb_object_agg(b.endereco, b.envios), '{}'::jsonb) into v_bounces_end\n      from (select e.dominio as endereco,"),
                    ("               and e.endereco in (select x ->> 'endereco' from jsonb_array_elements(v_evs) x",
                     "               and e.dominio in (select x ->> 'dominio' from jsonb_array_elements(v_evs) x"),
                    ("             group by e.endereco) b;", "             group by e.dominio) b;"),
                    ("coalesce(v_bounces_end -> r.endereco, '[]'::jsonb)", "coalesce(v_bounces_end -> r.dominio, '[]'::jsonb)")],
     'rotina: conta os bounces do DOMÍNIO, não do endereço'),
    ('M7', 'comp', [("                    and ((b ->> 'ts')::timestamptz, (b ->> 'id')::uuid) <= (r.ts, r.event_id));",
                     "                    and true);")], 'rotina: conta também os bounces posteriores ao evento'),
    ('M8', 'comp', [("  select case when p_excecao = 'entrega_recente'\n", "  select case when p_excecao is not null\n")],
     'decisão: o 2º bounce vale para todas as exceções'),
    ('M9', 'comp', [("if public.ob_email_endereco_decisao(v_exc, v_nb) = 'aguardar_2o_bounce' then",
                     "if public.ob_email_endereco_decisao(v_exc, v_nb) = 'nunca' then")], 'rotina: ignora a decisão (regra antiga)'),
    ('M10', 'comp', [("             where e.tipo = 'bounce' and e.categoria = 'invalido_dominio'\n               and e.endereco in",
                      "             where e.tipo = 'bounce'\n               and e.endereco in")], 'rotina: conta bounce de outra categoria'),
    ('M11', 'comp', [("where x ->> 'categoria' = 'invalido_dominio') - v_janela_end,\n                     null, v_ate, 1000000) e",
                      "where x ->> 'categoria' = 'invalido_dominio'),\n                     null, v_ate, 1000000) e")],
     'rotina: não relê antes da rodada (o 1º bounce de rodada anterior se perde)'),
    ('M12', 'comp', [("       and public.ob_email_endereco_decisao(split_part(d ->> 'decisao', ':', 2),\n"
                      "                                            (d -> 'bounces_endereco' ->> a.endereco)::int) = 'suprimir_endereco'\n", "")],
     'carga: grava todos os endereços (regra antiga)'),
    ('M13', 'comp', [("$d6$jsonb_agg(d - 'ends' - 'bounces_endereco')$d6$", "$d6$jsonb_agg(d - 'ends')$d6$")],
     'carga: o mapa por endereço sai no retorno (LGPD)'),
    ('M14', 'comp', [("                   (select count(distinct coalesce(b.provider_message_id, b.event_id::text))\n                      from ev b",
                      "                   (select count(*)\n                      from ev b")], 'carga: o mesmo envio repetido conta 2'),
    ('M15', 'comp', [("          v_aguarda := v_aguarda + 1;\n", "")], 'rotina: não conta os que aguardam'),
    ('M16', 'comp', [("                       and b.ts >= a.ts - (select l.janela", "                       and b.ts > a.ts - (select l.janela")],
     'carga: borda da janela exclusiva'),
    ('G1', 'guarda', [("('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)', 'b556affcde073a53e03caa8a2f148efc'),",
                       "('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)', 'b556affcde073a53e03caa8a2f148efd'),")],
     'estado de partida da rotina diferente'),
    ('G2', 'guarda', [("$t1$  v_falhou_us jsonb := '{}'::jsonb;\n$t1$", "$t1$  v_falhou_us  jsonb := '{}'::jsonb;\n$t1$")],
     'âncora da rotina que não existe'),
    ('G3', 'guarda', [("  select 2, interval '30 days'\n", "  select 1, interval '30 days'\n")], 'M1 com a conferência ligada'),
]


def ler(p):
    b = open(p, 'rb').read()
    assert b'\r' not in b, p + ' tem CRLF'
    return b.decode('utf-8'), hashlib.md5(b).hexdigest(), len(b)


def main(saida, so=None, com_rb=True):
    mig, mig_md5, mig_len = ler(MIG)
    sui, sui_md5, sui_len = ler(SUI)
    rb, rb_md5, rb_len = ler(RB) if com_rb else ('', hashlib.md5(b'').hexdigest(), 0)
    assert mig.count(CORTE) == 1
    for tag in ('$M9$', '$S9$', '$q9$', '$R9$'):
        assert tag not in mig and tag not in sui and tag not in rb
    linhas = []
    for mid, tipo, trocas, desc in MUTANTES:
        if so and mid not in so:
            continue
        alvo = mig.split(CORTE)[0] if tipo == 'comp' else mig
        for de, para in trocas:
            assert alvo.count(de) == 1, (mid, 'não aplica 1 vez', alvo.count(de))
        arr = 'array[' + ', '.join('$q9$%s$q9$, $q9$%s$q9$' % (de, para) for de, para in trocas) + ']::text[]' if trocas else "'{}'::text[]"
        linhas.append("    (%s, %s, %s, %s)" % ("'" + mid + "'", "'" + tipo + "'", arr, "'" + desc.replace("'", "''") + "'"))
    sql = f"""do $mut$
declare
  v_mig  text := $M9${mig}$M9$;
  v_sui  text := $S9${sui}$S9$;
  v_rb   text := $R9${rb}$R9$;
  v_corte constant text := $q9${CORTE}$q9$;
  m      record;
  v_txt  text;
  v_i    int;
  v_err  text;
  v_cai  text;
  v_res  jsonb := '[]'::jsonb;
begin
  for m in select * from (values
{(','+chr(10)).join(linhas)}
  ) as t(mid, tipo, trocas, descr) loop
    v_txt := case when m.tipo = 'comp' then split_part(v_mig, v_corte, 1) else v_mig end;
    for v_i in 1 .. coalesce(array_length(m.trocas, 1), 0) / 2 loop
      v_txt := replace(v_txt, m.trocas[2 * v_i - 1], m.trocas[2 * v_i]);
    end loop;
    begin
      if v_rb <> '' then execute v_rb; end if;
      execute v_txt;
      if m.tipo = 'comp' then execute v_sui; end if;
      v_err := 'SEM ERRO';
      raise exception 'zzt-a09-mut-fim';
    exception when others then
      if sqlerrm <> 'zzt-a09-mut-fim' then v_err := sqlerrm; end if;
    end;
    if v_err like 'PLACAR alertas_09: %' then
      select coalesce(string_agg(left(f, 3), ',' order by f), '') into v_cai
        from jsonb_array_elements_text((substr(v_err, length('PLACAR alertas_09: ') + 1))::jsonb -> 'falhas') f;
    else
      v_cai := 'SEM PLACAR: ' || left(coalesce(v_err, '∅'), 220);
    end if;
    raise warning 'MUTANTE alertas_09 % (%) · %: %', m.mid, m.tipo, m.descr, v_cai;
    v_res := v_res || jsonb_build_object('m', m.mid, 'tipo', m.tipo, 'caiu', v_cai);
  end loop;
  raise exception 'MUTANTES alertas_09 · mig md5=% · suite md5=% · rollback md5=% · %', md5(v_mig), md5(v_sui),
    case when v_rb = '' then 'nenhum' else md5(v_rb) end, v_res;
end
$mut$;
"""
    assert md5txt(mig) == mig_md5 and md5txt(sui) == sui_md5
    assert 'delete' not in sql.lower()
    open(saida, 'w', encoding='utf-8', newline='\n').write(sql)
    print(saida, len(sql.encode('utf-8')), 'bytes · mig', mig_md5, mig_len, '· suite', sui_md5, sui_len,
          '· rollback', rb_md5 if com_rb else 'nenhum', rb_len)


def md5txt(s):
    return hashlib.md5(s.encode('utf-8')).hexdigest()


if __name__ == '__main__':
    args = [a for a in sys.argv[2:] if a != '--sem-rollback']
    main(sys.argv[1], args[0].split(',') if args else None, '--sem-rollback' not in sys.argv)

"""Gera o runner da suíte e dos mutantes da tarefa 6.0 (alertas_06_sonda_respostas).

Uso:  python alertas_06_sonda_respostas.mutantes.py [--so-m0] [--fatia a b] > runner.sql

O runner é um `do $run$` só. Para cada mutante, troca um ou mais trechos do texto da migração (cada trecho tem de
aparecer exatamente 1 vez, senão o mutante é recusado), executa a migração mutada e a suíte numa subtransação e
guarda a 1ª linha do placar e as asserções que caíram. M0 = migração intacta (tem de dar o placar cheio: é o modo
"antes de publicar" da suíte). Termina em raise exception, então nada fica gravado. Saída em UTF-8 com LF.

Só vale ANTES de publicar a alertas_06 (a guarda da migração exige o estado da 5.0). A asserção 39 (md5 dos corpos)
cai com qualquer mutante que mexa num corpo: "pego" é cair alguma asserção além dela. Os mutantes marcados
"(guarda)" provam que a própria migração recusa o erro (o placar não sai; sai a mensagem da guarda).
"""
import json
import pathlib
import sys

AQUI = pathlib.Path(__file__).parent
MIG = (AQUI / 'alertas_06_sonda_respostas.sql').read_text(encoding='utf-8')
SUITE = (AQUI / 'alertas_06_sonda_respostas.test.sql').read_text(encoding='utf-8')

# (nome, de1, para1, de2, para2, ...)
MUTANTES = [
    ('M1 sem a faixa de horário',
     "              and extract(hour from p_agora at time zone 'UTC')::integer between l.hora_ini and l.hora_fim\n",
     "              and true\n"),
    ('M2 sem o dia útil',
     "     and not (    extract(isodow from p_agora at time zone 'UTC')::integer = any (l.dias)\n",
     "     and not (    true\n"),
    ('M3 sem a retenção na sonda',
     "  if not coalesce(p_aberta, false)\n",
     "  if true\n"),
    ('M4 envios mínimos estritos (>)',
     "              and v_env >= l.envios_minimos) then",
     "              and v_env > l.envios_minimos) then"),
    ('M5 silêncio estrito (resposta exatamente 24 h antes não conta)',
     "  if v_ultima >= p_agora - make_interval(hours => l.horas_sem_resposta) then",
     "  if v_ultima > p_agora - make_interval(hours => l.horas_sem_resposta) then"),
    ('M6 envios contados até agora (inclui o período mudo)',
     "     and e.created_at <  p_agora - make_interval(hours => l.horas_sem_resposta);",
     "     and e.created_at <  p_agora;"),
    ('M7 motivo 🟢 sem prova',
     "      if v_quando is not null then\n        classe := 'resolvido';",
     "      if true then\n        classe := 'resolvido';"),
    ('M8 fonte email sem a sonda',
     "    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;\n$para$;",
     "    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m where false;\n$para$;"),
    ('M9 fonte email sem a retenção pelo estado',
     "    from public.ob_email_respostas_mudas(p_agora, v_abertos ? 'email_respostas_mudas') m;\n$para$;",
     "    from public.ob_email_respostas_mudas(p_agora, false) m;\n$para$;"),
    ('M10 detector mantém o ramo 9 (guardas desligadas)',
     "  v_novo := array_to_string(v_pecas[1:5] || v_pecas[7:8] || v_pecas[10:19], c_sep);",
     "  v_novo := array_to_string(v_pecas[1:5] || v_pecas[7:19], c_sep);",
     "  if cardinality(v_nova) <> 17 then",
     "  if false then",
     "    if md5(v_nova[v_i]) <> c_pecas[case when v_i <= 5 then v_i when v_i <= 7 then v_i + 1 else v_i + 2 end] then",
     "    if false then",
     "  if md5(array_to_string(v_nova[1:5] || array[c_r6] || v_nova[6:7] || array[c_r9] || v_nova[8:17], c_sep))\n     <> c_md5_antes then",
     "  if false then",
     "  if position('warmup_log' in v_novo) > 0 or position('webhook_silent:email_inbound' in v_novo) > 0\n     or position('resend_down' in v_novo) > 0 then",
     "  if false then"),
    ('M11 (guarda) detector mantém o ramo 9',
     "  v_novo := array_to_string(v_pecas[1:5] || v_pecas[7:8] || v_pecas[10:19], c_sep);",
     "  v_novo := array_to_string(v_pecas[1:5] || v_pecas[7:19], c_sep);"),
    ('M12 (guarda) limpeza do warm-up sem desagendar o cron 37',
     "  perform cron.unschedule('warmup_health_alert');",
     "  perform 1;"),
]


def main() -> None:
    so_m0 = '--so-m0' in sys.argv
    escolhidos = MUTANTES
    if '--fatia' in sys.argv:
        i = sys.argv.index('--fatia')
        escolhidos = MUTANTES[int(sys.argv[i + 1]) - 1:int(sys.argv[i + 2])]
    lista = [('M0 intacta',)] + ([] if so_m0 else escolhidos)
    for m in lista[1:]:
        for de in m[1::2]:
            n = MIG.count(de)
            if n != 1:
                raise SystemExit(f'{m[0]}: trecho aparece {n} vez(es) na migração')
    for marca in ('$MIG$', '$SUITE$', '$JSON$'):
        if marca in MIG or marca in SUITE:
            raise SystemExit(f'marca {marca} aparece no texto')
    corpo = f"""do $run$
declare
  v_mig   text := $MIG${MIG}$MIG$;
  v_suite text := $SUITE${SUITE}$SUITE$;
  v_mut   jsonb := $JSON${json.dumps(lista, ensure_ascii=False)}$JSON$;
  v_res   text[] := '{{}}';
  m       jsonb;
  v_m     text;
  v_txt   text;
  v_t0    timestamptz;
  v_k     int;
  v_ok    boolean;
begin
  for m in select * from jsonb_array_elements(v_mut) loop
    v_m := v_mig;
    v_ok := true;
    v_k := 1;
    while v_k < jsonb_array_length(m) loop
      if (length(v_m) - length(replace(v_m, m ->> v_k, ''))) / length(m ->> v_k) <> 1 then
        v_ok := false;
      end if;
      v_m := replace(v_m, m ->> v_k, m ->> (v_k + 1));
      v_k := v_k + 2;
    end loop;
    if not v_ok then
      v_res := array_append(v_res, (m ->> 0) || ': TRECHO NAO ENCONTRADO 1 VEZ');
      continue;
    end if;
    v_t0 := clock_timestamp();
    begin
      execute v_m;
      execute v_suite;
      v_txt := 'a suíte terminou sem placar';
    exception when others then
      v_txt := sqlerrm;
    end;
    v_res := array_append(v_res, (m ->> 0) || ' [' || round(extract(epoch from clock_timestamp() - v_t0)) || ' s]: '
      || split_part(v_txt, E'\\n', 1)
      || coalesce(' · caíram: ' || (select string_agg(x[1], ',') from regexp_matches(v_txt, E'\\n(\\\\d\\\\d) ', 'g') x), '')
      || case when m ->> 0 like 'M0%' then E'\\n' || v_txt else '' end);
  end loop;
  raise warning 'MUTANTES alertas_06 · mig md5=% · suite md5=%', md5(v_mig), md5(v_suite);
  raise exception E'MUTANTES alertas_06 · mig md5=% bytes=% · suite md5=% bytes=%\\n%', md5(v_mig),
    octet_length(convert_to(v_mig, 'UTF8')), md5(v_suite), octet_length(convert_to(v_suite, 'UTF8')),
    array_to_string(v_res, E'\\n');
end;
$run$;
"""
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    sys.stdout.write(corpo)


if __name__ == '__main__':
    main()

"""Gera o runner da suíte e dos mutantes da tarefa 5.0 (alertas_05 + ajustes do review, alertas_05b).

Uso:  python alertas_05_calendario_campanha_parada.mutantes.py [--so-m0] [--fatia a b] [--mig ARQUIVO] > runner.sql

O runner é um `do $run$` só. Para cada mutante, troca um ou mais trechos do texto da migração (cada trecho tem de
aparecer exatamente 1 vez, senão o mutante é recusado), executa a migração mutada e a suíte numa subtransação e
guarda a 1ª linha do placar e as asserções que caíram. M0 = migração intacta (tem de dar o placar cheio). Termina
em raise exception, então nada fica gravado. Saída em UTF-8 com LF (o md5 impresso tem de bater com o md5sum dos
arquivos; ver suites-de-banco-armadilhas).

Desde o review (06/11) a migração mutada é a alertas_05b_review_ajustes.sql, aplicada sobre o estado publicado da
alertas_05 (detector 640a430e…). Os mutantes da alertas_05 que tocavam o calendário puro (dias_cron, horas_janela)
e o ramo 5 rodaram em 06/11 19:03–19:07 (15/15); essas partes não mudaram (asserções 60 e 63).
"""
import json
import pathlib
import sys

AQUI = pathlib.Path(__file__).parent
ARQ_MIG = 'alertas_05b_review_ajustes.sql'
if '--mig' in sys.argv:
    ARQ_MIG = sys.argv[sys.argv.index('--mig') + 1]
MIG = (AQUI / ARQ_MIG).read_text(encoding='utf-8')
SUITE = (AQUI / 'alertas_05_calendario_campanha_parada.test.sql').read_text(encoding='utf-8')

# trechos que só existem no ramo 14 NOVO (o antigo vem embutido na migração para a prova reversa)
PROX_M4 = ('\n           case when a.agora > 0 and a.hoje >= 3\n'
           '                then public.ob_motor_horas_envio(c.id, greatest(a.inicio_hoje, ch.last_dispatch_at, sv.desde), now())\n'
           '                else 0 end as horas_paradas,\n           a.parados')
FIM_M7 = '\n                else 0 end as horas_paradas,\n           a.parados'

# (nome, de1, para1, de2, para2, ...)
MUTANTES = [
    ('M1 pendência sem limite de horário',
     "                         and e.next_run_at <= greatest(lim.email, lim.linkedin)\n",
     "                         and true\n",
     "   where e.next_run_at <= case when tp.canal = 'email' then lim.email else lim.linkedin end\n",
     "   where true\n"),
    ('M2 sem a espera de aceite',
     "           (st.type = 'linkedin_message' and lo.connection_sent_at is not null and lo.connection_accepted_at is null)\n        or",
     "           false\n        or"),
    ('M3 ramo 8 sem o relógio da reativação',
     "select coalesce(greatest(u.ultimo, sv.desde), c.created_at) as relogio",
     "select coalesce(u.ultimo, c.created_at) as relogio"),
    ('M4 avaliável sem as 3 horas da janela de hoje',
     'select a.agora > 0 and a.hoje >= 3 as avaliavel,' + PROX_M4,
     'select a.agora > 0 as avaliavel,' + PROX_M4),
    ('M5 retenção mesmo com a regra avaliável',
     'ast.opened_at)\n          and not j.avaliavel)',
     'ast.opened_at)\n          and true)'),
    ('M6 retenção ignora envio do tipo parado',
     "          and not public.ob_motor_envio_parado_voltou(ast.alert_key, c.id, ast.opened_at)",
     "          and true"),
    ('M7 ramo 14 sem o relógio da reativação',
     'greatest(a.inicio_hoje, ch.last_dispatch_at, sv.desde), now())' + FIM_M7,
     'greatest(a.inicio_hoje, ch.last_dispatch_at), now())' + FIM_M7),
    ('M8 fallback de dias_envio quebrado (duplicado)',
     "em cron.job; contando seg–sex', p_canal, v_n, v_job;\n    return c_padrao;",
     "em cron.job; contando seg–sex', p_canal, v_n, v_job;\n    return array[0];"),
    ('M9 LinkedIn na janela da campanha, não na do mercado',
     "  if p_canal = 'linkedin' then\n    return query",
     "  if false then\n    return query"),
    ('M10 DISTANCE_1 não é 1º grau',
     "                     or upper(coalesce(lo.network_distance, '')) = 'DISTANCE_1')",
     "                     or false)"),
    ('M11 motivo 🟢 com qualquer envio (relógio por campanha)',
     "      elsif public.ob_motor_envio_parado_voltou(p_alert_key, v_cid, p_opened_at) then",
     "      elsif exists (select 1 from ob_activities a where a.campaign_id = v_cid and a.created_at > p_opened_at) then"),
    ('M12 prazo em dias em qualquer passo de LinkedIn',
     "        or (    st.type in ('linkedin_message', 'linkedin_inmail')\n",
     "        or (    true\n"),
    ('M13 sem li_outbox não segura o prazo',
     "coalesce(lo.connection_accepted_at, lo.connection_sent_at, lo.created_at, now())",
     "coalesce(lo.connection_accepted_at, lo.connection_sent_at, lo.created_at)"),
    ('M14 ramo 8 sem o limite de uma janela',
     "     where x.horas >= x.limite",
     "     where x.horas >= 0"),
    ('M15 ramo 8 com relógio por campanha (A1)',
     "             where a.campaign_id = c.id\n               and a.event_type = any (tp.eventos)",
     "             where a.campaign_id = c.id\n               and a.event_type in ('email_sent', 'li_invite_sent', "
     "'li_message_sent', 'li_profile_visited', 'li_post_liked', 'li_post_commented')"),
    ('M16 envio parado voltou com qualquer tipo (A1)',
     "                          and a.event_type = any(tp.eventos)",
     "                          and true"),
    ('M17 pendência do LinkedIn em 15 min (sondagem de 45 min fica de fora)',
     "now() + interval '50 minutes'",
     "now() + interval '15 minutes'"),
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
  raise exception E'MUTANTES alertas_05 · mig md5=% bytes=% · suite md5=% bytes=%\\n%', md5(v_mig),
    octet_length(convert_to(v_mig, 'UTF8')), md5(v_suite), octet_length(convert_to(v_suite, 'UTF8')),
    array_to_string(v_res, E'\\n');
end;
$run$;
"""
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    sys.stdout.write(corpo)


if __name__ == '__main__':
    main()

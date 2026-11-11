"""Gera o runner da suíte e dos mutantes dos ajustes do review da 6.0 (alertas_06b_sonda_cano_proprio).

Uso:  python alertas_06b_sonda_cano_proprio.mutantes.py [--so-m0] > runner.sql

Mesma mecânica de alertas_06_sonda_respostas.mutantes.py, sobre o texto da alertas_06b: cada mutante troca trechos da
migração (cada um tem de aparecer 1 vez), executa a migração mutada e a suíte numa subtransação e guarda a 1ª linha
do placar e as asserções que caíram. M0 = migração intacta (o modo "antes de publicar" da suíte). Termina em raise
exception. Só vale ANTES de publicar a 06b (a guarda exige e322ef28 / 9da026db / c0489bf4). A 39 (md5 dos corpos) cai
com qualquer mutante de corpo: "pego" é cair outra. Os mutantes de comportamento desligam a conferência final da
migração ("a sonda ainda lê o email_events"); o (guarda) prova que ela recusa o erro sozinha.
"""
import json
import pathlib
import sys

AQUI = pathlib.Path(__file__).parent
MIG = (AQUI / 'alertas_06b_sonda_cano_proprio.sql').read_text(encoding='utf-8')
SUITE = (AQUI / 'alertas_06_sonda_respostas.test.sql').read_text(encoding='utf-8')

SEM_CONFERE = ("    raise exception 'alertas_06b: a sonda ainda lê o email_events';", "    null;")
B2 = ("$b2$  select max(m.reply_at) into v_ultima\n    from messages_received m\n   where m.channel = 'email'\n"
      "     and m.reply_at < p_agora;\n$b2$")
B2_VELHO = ("$b2$  select max(e.created_at) into v_ultima\n    from email_events e\n   where e.event_type = 'email.received'\n"
            "     and e.created_at < p_agora;\n$b2$")
B3 = ("$b3$  select count(*)::integer into v_env\n    from email_outbox o\n"
      "   where o.sent_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)\n"
      "     and o.sent_at <  p_agora - make_interval(hours => l.horas_sem_resposta);\n$b3$")
B3_VELHO = ("$b3$  select count(*)::integer into v_env\n    from email_events e\n   where e.event_type = 'email.sent'\n"
            "     and e.created_at >= p_agora - make_interval(hours => l.horas_sem_resposta + l.horas_envios)\n"
            "     and e.created_at <  p_agora - make_interval(hours => l.horas_sem_resposta);\n$b3$")
F1 = ("$f1$      select min(m.reply_at) into v_quando\n        from messages_received m\n       where m.channel = 'email'\n"
      "         and m.reply_at > p_opened_at;\n$f1$")
F1_VELHO = ("$f1$      select min(ev.created_at) into v_quando\n        from email_events ev\n"
            "       where ev.event_type = 'email.received'\n         and ev.created_at > p_opened_at;\n$f1$")

MUTANTES = [
    ('MA1 respostas de volta ao email_events', B2, B2_VELHO, *SEM_CONFERE),
    ('MA2 envios de volta ao email_events', B3, B3_VELHO, *SEM_CONFERE),
    ('MA1m motivo 🟢 lendo o email_events', F1, F1_VELHO),
    ('MA1g (guarda) respostas de volta ao email_events', B2, B2_VELHO),
]


def main() -> None:
    lista = [('M0 intacta',)] + ([] if '--so-m0' in sys.argv else MUTANTES)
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
  raise warning 'MUTANTES alertas_06b · mig md5=% · suite md5=% · %', md5(v_mig), md5(v_suite), array_to_string(v_res, ' || ');
  raise exception E'MUTANTES alertas_06b · mig md5=% bytes=% · suite md5=% bytes=%\\n%', md5(v_mig),
    octet_length(convert_to(v_mig, 'UTF8')), md5(v_suite), octet_length(convert_to(v_suite, 'UTF8')),
    array_to_string(v_res, E'\\n');
end;
$run$;
"""
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    sys.stdout.write(corpo)


if __name__ == '__main__':
    main()

"""Mutantes da 5.0 sobre os corpos VIVOS (depois da 6.0 e da decisão K1, 06/11).

Uso:  python alertas_05_calendario_campanha_parada.mutantes_vivo.py [--so-m0] > runner.sql

O runner antigo (alertas_05_calendario_campanha_parada.mutantes.py) reaplica a alertas_05b sobre o detector
640a430e, que já não existe no banco. Este muta o corpo publicado de cada função (pg_get_functiondef + replace, o
trecho tem de aparecer 1 vez no prosrc), roda a suíte da 5.0 numa subtransação e guarda a 1ª linha do placar e as
asserções que caíram. M0 = nenhuma mutação (é a rodada "depois de publicar" da suíte). Termina em raise exception:
nada fica gravado. Escolhidos os mutantes da 05b que tocam o ramo 8 e o limite (K1).
"""
import json
import pathlib
import sys

AQUI = pathlib.Path(__file__).parent
SUITE = (AQUI / 'alertas_05_calendario_campanha_parada.test.sql').read_text(encoding='utf-8')
DET = 'public.ob_engine_alerts()'
LIM = 'public.ob_motor_limite_sem_envio(numeric)'

# (nome, função, de, para)
MUTANTES = [
    ('M3 ramo 8 sem o relógio da reativação', DET,
     "select coalesce(greatest(u.ultimo, sv.desde), c.created_at) as relogio",
     "select coalesce(u.ultimo, c.created_at) as relogio"),
    ('M14 ramo 8 sem o limite', DET,
     "     where x.horas >= x.limite",
     "     where x.horas >= 0"),
    ('M15 ramo 8 com relógio por campanha (A1)', DET,
     "             where a.campaign_id = c.id\n               and a.event_type = any (tp.eventos)",
     "             where a.campaign_id = c.id\n               and a.event_type in ('email_sent', 'li_invite_sent', "
     "'li_message_sent', 'li_profile_visited', 'li_post_liked', 'li_post_commented')"),
    ('M18 limite de volta a uma janela (K1)', LIM,
     "  select p_janela_horas + 1\n",
     "  select p_janela_horas\n"),
]


def main() -> None:
    lista = [('M0 intacta',)] + ([] if '--so-m0' in sys.argv else MUTANTES)
    for marca in ('$SUITE$', '$JSON$'):
        if marca in SUITE:
            raise SystemExit(f'marca {marca} aparece na suíte')
    corpo = f"""do $run$
declare
  v_suite text := $SUITE${SUITE}$SUITE$;
  v_mut   jsonb := $JSON${json.dumps(lista, ensure_ascii=False)}$JSON$;
  v_res   text[] := '{{}}';
  m       jsonb;
  v_src   text;
  v_txt   text;
  v_t0    timestamptz;
begin
  for m in select * from jsonb_array_elements(v_mut) loop
    v_t0 := clock_timestamp();
    begin
      if jsonb_array_length(m) > 1 then
        select prosrc into v_src from pg_proc where oid = (m ->> 1)::regprocedure;
        if (length(v_src) - length(replace(v_src, m ->> 2, ''))) / length(m ->> 2) <> 1 then
          raise exception 'TRECHO NAO ENCONTRADO 1 VEZ';
        end if;
        execute replace(pg_get_functiondef((m ->> 1)::regprocedure), v_src, replace(v_src, m ->> 2, m ->> 3));
      end if;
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
  raise warning 'MUTANTES_VIVO alertas_05 · suite md5=% bytes=% · %', md5(v_suite), octet_length(convert_to(v_suite, 'UTF8')),
    array_to_string(v_res, ' || ');
  raise exception E'MUTANTES_VIVO alertas_05 · suite md5=% bytes=%\\n%', md5(v_suite),
    octet_length(convert_to(v_suite, 'UTF8')), array_to_string(v_res, E'\\n');
end;
$run$;
"""
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    sys.stdout.write(corpo)


if __name__ == '__main__':
    main()

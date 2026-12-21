"""Runner de mutantes da 14d (alertas_14d_openrouter_ajustes: ajustes da review da B1 - M1, M2, MI3, MI4).

Mesmo esquema do da 14c: roda DEPOIS da migração aplicada; cada mutante troca um trecho no corpo VIVO de uma função
(pg_get_functiondef + replace; o trecho tem de aparecer 1 vez - conferido aqui no arquivo da migração e lá no banco),
executa a suíte numa subtransação e anota quais asserções caíram ('MUTANTE alertas_14d …' no query_logs). M0 = sem
mutação. A 66 confere o md5 do motivo e cai por construção com mutante dele; "morto" = cair outra além da 66.
Equivalente conhecido (não está na lista): tirar "o.ts > (select min(f.ts) from f)" dos ok - só custo, mesmo resultado.

Uso: python -I alertas_14d_openrouter_ajustes.mutantes.py SAIDA_PREFIXO [tamanho_do_lote]
Não rodar no minuto 34 nem de :00/:15/:30/:45 até +3 min (a 50 segura ob_ia_saldo).

Rodada de 21/12/2026 (query_logs '%MUTANTE alertas_14d%'): lote 1 (M0, N1-N12) às 19:19:56-19:21:48 com a suíte
8957e4dc…: N3 SOBREVIVEU (a 19 tinha o ok antes da única falha, e os ok anteriores à falha mais antiga nem entram na conta)
-> a 19 passou a ter falha, ok, falha (suíte 6b45a778…); lote final (M0, N3 e N13-A18, montado com as linhas deste
gerador) às 19:24:23 com ela: 25/25 mortos, M0 74/74.
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_14d_openrouter_ajustes.sql'
SUI = BASE + '/alertas_14d_openrouter_ajustes.test.sql'
OR = 'public.ob_openrouter_alerts(timestamptz)'
MOT = 'public.ob_alert_motivo(text, text, timestamptz)'
ALVOP = 'public.ob_openrouter_alvo_prova(text, text, text, text)'

MUTANTES = [
    ('M0', '', '', '', 'sem mutação'),
    ('N1', OR, "or (v_dias < v_lim.dias_vermelho and v_span >= v_lim.dias_minimos_vermelho)", "or (v_dias < v_lim.dias_vermelho)", 'MI3: 🔴 pelo ritmo sem os 3 dias'),
    ('N2', OR, "and v_span >= v_lim.dias_minimos_vermelho) then 'error'", "and v_span > v_lim.dias_minimos_vermelho) then 'error'", 'MI3: 3 dias exatos não valem'),
    ('N3', OR, "         where a.ultimo is null or a.ultimo <= f.ts\n", "         where a.ultimo is null\n", 'M1: ok antes da falha resolve'),
    ('N4', OR, "continue when r.n_recente = 0 and v_li + v_em = 0;", "continue when r.n_recente = 0;", 'M2: quem espera não segura a chave'),
    ('N5', OR, "continue when r.n_recente = 0 and v_li + v_em = 0;", "continue when v_li + v_em = 0;", 'M2: falha recente sem ninguém esperando não abre'),
    ('N6', OR, "continue when r.pessoas < v_min_pessoas;", "continue when r.pessoas < 1;", 'MI4: 1 pessoa abre'),
    ('N7', OR, "(count(distinct coalesce(p.ref_id::text, p.id::text)) filter (where p.recente))::int as pessoas", "(count(*) filter (where p.recente))::int as pessoas", 'MI4: conta chamadas, não pessoas'),
    ('N8', OR, "select f.*, (f.ts > p_agora - make_interval(hours => v_janela)) as recente", "select f.*, (f.ts >= p_agora - make_interval(hours => v_janela)) as recente", 'recente inclui 24 h exatas'),
    ('N9', ALVOP, "when 'pedido_recusado'     then p_edge || ' · ' || coalesce(p_acao, '?')", "when 'pedido_recusado'     then p_edge", 'MI4: alvo sem o prompt'),
    ('N10', MOT, "where f.ts > p_opened_at or a.ultimo_antes is null or a.ultimo_antes <= f.ts", "where true", 'motivo: falha já resolvida antes da abertura conta'),
    ('N11', MOT, "a.ultimo > greatest(g.ultima, p_opened_at)", "a.ultimo > p_opened_at", 'motivo: ok antes da última falha vale'),
    ('N12', MOT, "if v_or_alvos > 0 and v_or_ok = v_or_alvos then\n          classe := 'resolvido';\n          motivo := case v_resto\n                      when 'modelo_indisponivel' then 'O modelo voltou a responder: uma chamada da mesma função com o mesmo modelo deu certo depois do aviso.'\n                      when 'pedido_recusado'     then 'Uma chamada",
     "if v_or_ok > 0 then\n          classe := 'resolvido';\n          motivo := case v_resto\n                      when 'modelo_indisponivel' then 'O modelo voltou a responder: uma chamada da mesma função com o mesmo modelo deu certo depois do aviso.'\n                      when 'pedido_recusado'     then 'Uma chamada", 'motivo: parcial vira 🟢'),
    ('N13', MOT, "max(o.ts) filter (where o.ts <= p_opened_at) as ultimo_antes", "max(o.ts) as ultimo_antes", 'motivo: ok depois da abertura conta como antes'),
    ('N14', OR, "v_li := coalesce((v_esp -> r.codigo ->> 0)::int, 0);", "v_li := 0;", 'M2: LinkedIn esperando ignorado'),
    ('N15', OR, "'severity', case when r.codigo = 'pedido_recusado' then 'warn' else 'error' end", "'severity', 'error'", 'MI4: pedido 🔴'),
    ('N17', OR, "and c.ts > p_agora - make_interval(days => v_dias_espera)", "and c.ts > p_agora - make_interval(hours => v_janela)", 'M2: só 24 h de falha'),
    ('N19', OR, "           and c.ts <= p_agora\n      ), oks", "           and true\n      ), oks", 'falha futura conta'),
    ('N20', OR, "         where o.codigo = 'ok'\n           and o.edge = any", "         where o.codigo is not null\n           and o.edge = any", 'qualquer chamada vale como ok'),
    ('A4', OR, "sum(greatest(l.total_usage - l.anterior, 0))", "sum(l.total_usage - l.anterior)", 'descida de total_usage desconta'),
    ('A6', OR, "and s.ts >= v_s_ts - make_interval(days => v_lim.dias_janela)", "and true", 'sem a janela de 7 dias'),
    ('A12', OR, "where c.natureza = 'configuracao'\n           and c.ts > p_agora", "where c.natureza <> 'ok'\n           and c.ts > p_agora", 'passageira abre (K13.5)'),
    ('A15', OR, "v_sem_saldo := v_ok_cred is null or v_ok_cred <= p_agora - make_interval(hours => v_h);", "v_sem_saldo := false;", 'sonda: saldo sem leitura não abre'),
    ('A16', OR, "v_seguidos  := v_k >= v_n and v_k_erro = v_k;", "v_seguidos  := v_k_erro > 0;", 'sonda: um erro só já abre'),
    ('A18', OR, "  if cardinality(v_falhas) > 0 then", "  if false then", 'checagem com erro fica muda'),
]


def ler(p):
    b = open(p, 'rb').read()
    assert b'\r' not in b, p + ' tem CRLF'
    return b.decode('utf-8'), hashlib.md5(b).hexdigest(), len(b)


def main(prefixo, lote=8):
    mig, mig_md5, _ = ler(MIG)
    sui, sui_md5, sui_len = ler(SUI)
    for tag in ('$S14d$', '$q14d$', '$mut$'):
        assert tag not in sui
    linhas = []
    for mid, alvo, de, para, desc in MUTANTES:
        if de:
            assert mig.count(de) == 1, (mid, 'aparece %d vez(es) na migração' % mig.count(de))
        linhas.append("    (%s, %s, $q14d$%s$q14d$, $q14d$%s$q14d$, %s)" % (
            "'" + mid + "'", "'" + alvo + "'", de, para, "'" + desc.replace("'", "''") + "'"))
    lotes = [linhas[i:i + lote] for i in range(0, len(linhas), lote)]
    for n, ls in enumerate(lotes, 1):
        sql = f"""do $mut$
declare
  v_sui  text := $S14d${sui}$S14d$;
  m      record;
  v_def  text;
  v_err  text;
  v_cai  text;
  v_lin  text;
  v_t0   timestamptz;
  v_out  text := '';
begin
  raise warning '[ARQUIVO alertas_14d suite md5=% bytes=%] lote {n}', md5(v_sui), octet_length(convert_to(v_sui, 'UTF8'));
  for m in select * from (values
{(','+chr(10)).join(ls)}
  ) v(id, alvo, de, para, descr) loop
    v_t0 := clock_timestamp();
    begin
      if m.alvo <> '' then
        v_def := pg_get_functiondef(m.alvo::regprocedure);
        if (length(v_def) - length(replace(v_def, m.de, ''))) / length(m.de) <> 1 then
          raise exception 'MUTANTE_INVALIDO: trecho não aparece 1 vez em %', m.alvo;
        end if;
        execute replace(v_def, m.de, m.para);
      end if;
      execute v_sui;
      v_err := 'sem placar';
    exception when others then
      v_err := sqlerrm;
    end;
    select string_agg(x[1], ',' order by x[1]) into v_cai from regexp_matches(v_err, E'\\n(\\\\d\\\\d) ', 'g') x;
    v_lin := m.id || ' (' || m.descr || '): '
             || case when v_err like 'PLACAR%' then split_part(v_err, ' · ', 1) || ' · caíram ' || coalesce(v_cai, 'nenhuma')
                     else 'ABORTOU: ' || left(v_err, 160) end;
    raise warning 'MUTANTE alertas_14d suite md5=% · % (% ms)', md5(v_sui), v_lin,
      round(extract(epoch from clock_timestamp() - v_t0) * 1000);
    v_out := v_out || E'\\n' || v_lin;
  end loop;
  raise exception 'MUTANTES alertas_14d lote {n} · suite md5=% %', md5(v_sui), v_out;
end
$mut$;
"""
        open('%s.%d.sql' % (prefixo, n), 'w', encoding='utf-8', newline='\n').write(sql)
        print('lote', n, len(ls), 'mutantes', len(sql.encode()), 'bytes')
    print('mig', mig_md5, '· suite', sui_md5, sui_len)


if __name__ == '__main__':
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8)

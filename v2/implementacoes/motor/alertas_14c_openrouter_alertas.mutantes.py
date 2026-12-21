"""Runner de mutantes da 13.6 (alertas_14c_openrouter_alertas: avisos do OpenRouter).

Roda DEPOIS da migração aplicada: cada mutante troca um trecho no corpo VIVO de uma função (pg_get_functiondef + replace,
o trecho tem de aparecer exatamente 1 vez - o runner confere no banco e este gerador confere no arquivo da migração),
executa a suíte numa subtransação (o raise do placar desfaz a troca e as fixtures) e anota quais asserções caíram.
Cada mutante deixa um raise warning 'MUTANTE alertas_14c …' (o query_logs guarda os que rodaram, mesmo se o execute_sql
cair aos ~60 s) e o bloco termina em raise exception 'MUTANTES …'. M0 = sem mutação (a rodada da suíte "do arquivo").

A 55 confere o md5 do detector e do motivo: cai por construção com mutante deles. "Morto" = cair outra além da 55
(e da 56 no D1, que é a prova reversa do detector).

Uso: python -I alertas_14c_openrouter_alertas.mutantes.py SAIDA_PREFIXO [tamanho_do_lote]
     gera SAIDA_PREFIXO.1.sql, .2.sql, ... (um do-bloco por lote; ~3 s por mutante, ~16 s o M0 com cache frio).

Rodada de 21/12/2026 (placar em query_logs, '%MUTANTE alertas_14c%'): lotes 1 e 2 (M0, A1-A6, A8-A18) com a suíte
61e5f23b…; A14 SOBREVIVEU (a 32 não separava "sonda parada" de "saldo sem leitura", que valem juntas na borda de 3 h) ->
a 32 passou a exigir o texto "está sem leitura boa há mais de 3 h" (suíte f330a824…) e o lote final (M0, A14, B1-B6, C1,
D1, montado com as mesmas linhas deste gerador) rodou com ela: 25/25 mortos, M0 62/62. Não rodar no minuto 34 nem de
:00/:15/:30/:45 até +3 min (a 40 segura ob_ia_saldo; o lote 1 passou pelo minuto 34 e o kick da sonda esperou ~2 s).
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_14c_openrouter_alertas.sql'
SUI = BASE + '/alertas_14c_openrouter_alertas.test.sql'
OR = 'public.ob_openrouter_alerts(timestamptz)'
MOT = 'public.ob_alert_motivo(text, text, timestamptz)'
ALVO = 'public.ob_openrouter_alvo(text, text, text, uuid)'
DET = 'public.ob_engine_alerts()'

PECA = """
  union all
  -- =========================================================================
  -- 20) OPENROUTER - saldo da conta, falha de configuracao da conta/chave/modelo e sonda de saldo parada - NOTIFICA
  --     condicoes em ob_openrouter_alerts() (tarefa 13.0 de prd-alertas-acionaveis, 13.6), que nunca lanca
  select o.alert_key, o.severity, o.title, o.detail, o.notify from public.ob_openrouter_alerts() o"""

MUTANTES = [
    ('M0', '', '', '', 'sem mutação'),
    ('A1', OR, "when v_s_saldo < v_lim.piso_usd or", "when v_s_saldo <= v_lim.piso_usd or", 'piso inclusivo'),
    ('A2', OR, "or v_dias < v_lim.dias_vermelho then", "or v_dias <= v_lim.dias_vermelho then", '🔴 em 2 dias exatos'),
    ('A3', OR, "when v_dias < v_lim.dias_amarelo then", "when v_dias <= v_lim.dias_amarelo then", '🟡 em 7 dias exatos'),
    ('A4', OR, "sum(greatest(l.total_usage - l.anterior, 0))", "sum(l.total_usage - l.anterior)", 'descida de total_usage desconta'),
    ('A5', OR, "v_span * 24 >= v_lim.horas_minimas and v_gasto > 0", "v_span * 24 > v_lim.horas_minimas and v_gasto > 0", '24 h exatas não medem'),
    ('A6', OR, "and s.ts >= v_s_ts - make_interval(days => v_lim.dias_janela)", "and true", 'sem a janela de 7 dias'),
    ('A8', OR, "                  and o.ts > f.ts\n", "                  and o.ts > f.ts - interval '1 day'\n", 'ok antes da falha fecha'),
    ('A9', OR, "and public.ob_openrouter_alvo(f.codigo, o.edge, o.modelo, o.ref_id) = f.alvo)", "and true)", 'qualquer ok da edge fecha (sem alvo)'),
    ('A10', OR, "and c.ts > p_agora - make_interval(hours => v_janela)", "and c.ts >= p_agora - make_interval(hours => v_janela)", 'janela de 24 h inclusiva'),
    ('A11', OR, "           and c.ts <= p_agora\n", "           and true\n", 'falha futura conta'),
    ('A12', OR, "where c.natureza = 'configuracao'\n           and c.ts > p_agora", "where c.natureza <> 'ok'\n           and c.ts > p_agora", 'passageira abre (K13.5)'),
    ('A13', OR, "case when r.codigo = 'pedido_recusado' then 'warn' else 'error' end", "'error'", 'pedido recusado 🔴'),
    ('A14', OR, "v_parada    := v_ok is null or v_ok <= p_agora", "v_parada    := v_ok is null or v_ok < p_agora", 'sonda: 3 h exatas não abre'),
    ('A15', OR, "v_sem_saldo := v_ok_cred is null or v_ok_cred <= p_agora - make_interval(hours => v_h);", "v_sem_saldo := false;", 'sonda: saldo sem leitura não abre'),
    ('A16', OR, "v_seguidos  := v_k >= v_n and v_k_erro = v_k;", "v_seguidos  := v_k_erro > 0;", 'sonda: um erro só já abre'),
    ('A17', OR, "             order by s.ts desc, s.id desc\n             limit v_n) u;", "             order by s.ts, s.id\n             limit v_n) u;", 'sonda: as primeiras leituras em vez das últimas'),
    ('A18', OR, "  if cardinality(v_falhas) > 0 then", "  if false then", 'checagem com erro fica muda'),
    ('B1', MOT, "           and s.total_credits > v_or_antes\n", "           and true\n", 'motivo saldo: 🟢 sem recarga'),
    ('B2', MOT, "where o.edge = c.edge and o.codigo = 'ok' and o.ts > c.ts and o.ts <= p_opened_at", "where false", 'motivo config: falha já resolvida antes da abertura conta'),
    ('B3', MOT, "o.ts > greatest(f.ultima, p_opened_at)", "o.ts > p_opened_at", 'motivo config: ok antes da última falha vale'),
    ('B4', MOT, "if v_or_alvos > 0 and v_or_ok = v_or_alvos then", "if v_or_ok > 0 then", 'motivo config: parcial vira 🟢'),
    ('B5', MOT, "and public.ob_openrouter_alvo(v_resto, o.edge, o.modelo, o.ref_id) = f.alvo)))::int", "and true)))::int", 'motivo config: sem alvo'),
    ('B6', MOT, "       where s.fonte = 'credits' and s.codigo = 'ok' and s.ts > p_opened_at;", "       where s.codigo = 'ok' and s.ts > p_opened_at;", 'motivo sonda: key ok vale como saldo'),
    ('C1', ALVO, "then p_edge || ' · ' || coalesce(p_modelo, '?')", "then p_edge", 'alvo do modelo indisponível sem o modelo'),
    ('D1', DET, PECA, '', 'detector sem a peça 20'),
]


def ler(p):
    b = open(p, 'rb').read()
    assert b'\r' not in b, p + ' tem CRLF'
    return b.decode('utf-8'), hashlib.md5(b).hexdigest(), len(b)


def main(prefixo, lote=8):
    mig, mig_md5, _ = ler(MIG)
    sui, sui_md5, sui_len = ler(SUI)
    for tag in ('$S14c$', '$q14c$', '$mut$'):
        assert tag not in sui
    linhas = []
    for mid, alvo, de, para, desc in MUTANTES:
        if de:
            assert mig.count(de) == 1, (mid, 'aparece %d vez(es) na migração' % mig.count(de))
        linhas.append("    (%s, %s, $q14c$%s$q14c$, $q14c$%s$q14c$, %s)" % (
            "'" + mid + "'", "'" + alvo + "'", de, para, "'" + desc.replace("'", "''") + "'"))
    lotes = [linhas[i:i + lote] for i in range(0, len(linhas), lote)]
    for n, ls in enumerate(lotes, 1):
        sql = f"""do $mut$
declare
  v_sui  text := $S14c${sui}$S14c$;
  m      record;
  v_def  text;
  v_err  text;
  v_cai  text;
  v_lin  text;
  v_t0   timestamptz;
  v_out  text := '';
begin
  raise warning '[ARQUIVO alertas_14c suite md5=% bytes=%] lote {n}', md5(v_sui), octet_length(convert_to(v_sui, 'UTF8'));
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
    raise warning 'MUTANTE alertas_14c suite md5=% · % (% ms)', md5(v_sui), v_lin,
      round(extract(epoch from clock_timestamp() - v_t0) * 1000);
    v_out := v_out || E'\\n' || v_lin;
  end loop;
  raise exception 'MUTANTES alertas_14c lote {n} · suite md5=% %', md5(v_sui), v_out;
end
$mut$;
"""
        open('%s.%d.sql' % (prefixo, n), 'w', encoding='utf-8', newline='\n').write(sql)
        print('lote', n, len(ls), 'mutantes', len(sql.encode()), 'bytes')
    print('mig', mig_md5, '· suite', sui_md5, sui_len)


if __name__ == '__main__':
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8)

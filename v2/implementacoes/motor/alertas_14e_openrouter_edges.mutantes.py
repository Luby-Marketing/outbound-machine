"""Runner de mutantes da 14e (alertas_14e_openrouter_edges: ajustes da review da B2 - M1, D1, D2, D3).

Mesmo esquema do da 14d: roda DEPOIS da migração aplicada; cada mutante troca um trecho no corpo VIVO de uma função
(pg_get_functiondef + replace; o trecho tem de aparecer 1 vez - conferido aqui no arquivo da migração e lá no banco),
executa a suíte numa subtransação e anota quais asserções caíram ('MUTANTE alertas_14e …' no query_logs). M0 = sem
mutação. A 29 confere o md5 de alerts/motivo/alvo e cai por construção com mutante deles; "morto" = cair outra além da 29.

Uso: python -I alertas_14e_openrouter_edges.mutantes.py SAIDA_PREFIXO [tamanho_do_lote]
"""
import hashlib, sys

sys.stdout.reconfigure(encoding='utf-8', newline='\n')
BASE = __file__.replace('\\', '/').rsplit('/', 1)[0]
MIG = BASE + '/alertas_14e_openrouter_edges.sql'
SUI = BASE + '/alertas_14e_openrouter_edges.test.sql'
OR = 'public.ob_openrouter_alerts(timestamptz)'
MOT = 'public.ob_alert_motivo(text, text, timestamptz)'
ALVOP = 'public.ob_openrouter_alvo_prova(text, text, text, text)'
RECUSA = 'public.ob_openrouter_recusa_conta(text)'
PROVA = 'public.ob_openrouter_prova_global(text)'
EFEITO = 'public.ob_openrouter_efeito(text, text)'

MUTANTES = [
    ('M0', '', '', '', 'sem mutação'),
    ('E1', ALVOP, "when public.ob_openrouter_prova_global(p_codigo) then 'conta'\n", "", 'D1: falha da conta volta a ser por edge'),
    ('E2', OR, "                or exists (select 1 from f where public.ob_openrouter_prova_global(f.codigo)))", "                or false)", 'D1: ok de outras edges não entra no último ok'),
    ('E3', OR, "           and (c.codigo <> 'pedido_recusado' or public.ob_openrouter_recusa_conta(c.edge))\n", "", 'D2: recusa de triagem conta'),
    ('E4', OR, "(count(distinct p.ref_id) filter (where p.recente))::int as pessoas", "(count(distinct coalesce(p.ref_id::text, p.id::text)) filter (where p.recente))::int as pessoas", 'D3: ref_id nulo vira pessoa'),
    ('E5', OR, "            || case when r.tem_copy or v_li + v_em > 0", "            || case when true", 'M1: "esperando" em toda edge'),
    ('E6', OR, "            || E'\\n' || 'Enquanto isso:' || E'\\n' || r.efeitos", "            || E'\\n' || 'Enquanto isso a IA não escreve essas mensagens: elas ficam esperando e voltam sozinhas quando o problema for resolvido; ninguém perde a mensagem por causa disso.'", 'M1: texto único da copy'),
    ('E7', OR, "            || E'\\n' || r.efeitos\n            || E'\\n' || 'O que fazer: rever", "            || E'\\n' || 'Cada recusa conta como tentativa da pessoa: passado o limite (6 no LinkedIn, 3 no e-mail), ela sai da cadência com erro.'\n            || E'\\n' || 'O que fazer: rever", 'M1: recusa com o limite da copy para todos'),
    ('E8', MOT, "or public.ob_openrouter_prova_global(v_resto))", "or false)", 'D1 motivo: ok de outra edge não prova'),
    ('E9', MOT, "             and (v_resto <> 'pedido_recusado' or public.ob_openrouter_recusa_conta(c.edge))\n", "", 'D2 motivo: recusa de triagem vira ponto pendente'),
    ('E10', RECUSA, "('ob-eng-scan-posts', 'ob-li-engage')", "('ob-eng-scan-posts')", 'D2: ob-li-engage volta a contar'),
    ('E11', PROVA, " and p_codigo <> 'modelo_indisponivel'", "", 'D1: modelo indisponível vira da conta'),
    ('E12', EFEITO, "        when 'ob-cx-ai'            then 'Campanha de conexões (ob-cx-ai): a rodada parou e não volta sozinha; depois de resolver, rodar de novo a skill de conexões.'", "        when 'ob-cx-ai'            then 'Campanha de conexões (ob-cx-ai): elas ficam esperando e voltam sozinhas.'", 'M1: efeito do ob-cx-ai errado'),
    ('E13', OR, "quando qualquer chamada do motor ao OpenRouter der certo depois da última falha, de qualquer função (prova de que a conta voltou); se uma função falhar de novo depois disso, ele reabre.", "quando uma chamada da mesma função der certo depois dele.", 'M1: "quando fecha" antigo'),
]


def ler(p):
    b = open(p, 'rb').read()
    assert b'\r' not in b, p + ' tem CRLF'
    return b.decode('utf-8'), hashlib.md5(b).hexdigest(), len(b)


def main(prefixo, lote=8):
    mig, mig_md5, _ = ler(MIG)
    sui, sui_md5, sui_len = ler(SUI)
    for tag in ('$S14e$', '$q14e$', '$mut$'):
        assert tag not in sui
    linhas = []
    for mid, alvo, de, para, desc in MUTANTES:
        if de:
            assert mig.count(de) == 1, (mid, 'aparece %d vez(es) na migração' % mig.count(de))
        linhas.append("    (%s, %s, $q14e$%s$q14e$, $q14e$%s$q14e$, %s)" % (
            "'" + mid + "'", "'" + alvo + "'", de, para, "'" + desc.replace("'", "''") + "'"))
    lotes = [linhas[i:i + lote] for i in range(0, len(linhas), lote)]
    for n, ls in enumerate(lotes, 1):
        sql = f"""do $mut$
declare
  v_sui  text := $S14e${sui}$S14e$;
  m      record;
  v_def  text;
  v_err  text;
  v_cai  text;
  v_lin  text;
  v_t0   timestamptz;
  v_out  text := '';
begin
  raise warning '[ARQUIVO alertas_14e suite md5=% bytes=%] lote {n}', md5(v_sui), octet_length(convert_to(v_sui, 'UTF8'));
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
    raise warning 'MUTANTE alertas_14e suite md5=% · % (% ms)', md5(v_sui), v_lin,
      round(extract(epoch from clock_timestamp() - v_t0) * 1000);
    v_out := v_out || E'\\n' || v_lin;
  end loop;
  raise exception 'MUTANTES alertas_14e lote {n} · suite md5=% %', md5(v_sui), v_out;
end
$mut$;
"""
        open('%s.%d.sql' % (prefixo, n), 'w', encoding='utf-8', newline='\n').write(sql)
        print('lote', n, len(ls), 'mutantes', len(sql.encode()), 'bytes')
    print('mig', mig_md5, '· suite', sui_md5, sui_len)


if __name__ == '__main__':
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8)

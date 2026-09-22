"""Mutantes do escritor v4 e do cron ob_li_comment_watch (029) contra a suite 029.

Gera, na saida padrao, UM bloco SQL para colar no execute_sql do projeto
pbvjsixlqnuzcnqahbxu. Primeiro roda a suite 029 SEM mutacao (M0: o placar do arquivo,
com o md5 conferido); depois, para cada mutante, troca um trecho do corpo VIVO da funcao
(via pg_get_functiondef), roda a suite inteira e volta atras numa subtransacao. O bloco
termina com um `raise` que lista, por rodada, o placar, as asercoes que falharam e o
veredito: M0 tem de dar 47/47; um mutante e PEGO se reprova alguma asercao ALEM da 39 (a
39 confere o md5 do corpo e reprova qualquer mutante, entao nao prova nada sozinha). Nada
fica gravado.

Uso (de dentro de engajamento/):  python 029_ob_li_comment_watch.mutantes.py > /tmp/mut029.sql

So roda enquanto o corpo vivo tiver os trechos abaixo: um trecho que nao aparece
exatamente 1 vez sai como NAO_APLICOU, e isso conta como falha do runner.

Rode fora dos minutos :x5, :x9 e :37 (o cabecalho da suite explica).

Fora dos mutantes, de proposito (review m4 da 6.0):
- tirar a trava consultiva: provar "a segunda execucao para" exige uma segunda sessao, e
  na mesma sessao pg_try_advisory_xact_lock e reentrante;
- secret_lookup_failed: exige quebrar o acesso ao Vault. O mutante M6 (segredo ausente
  nao barra) cobre a ordem "segredo antes da reserva".
"""
import hashlib
import sys

SUITE = '029_ob_li_comment_watch.test.sql'
W = 'public.ob_li_record_engagement(uuid, text, jsonb)'
C = 'public.ob_li_comment_watch(integer, boolean)'

MUTANTES = [
    # --- escritor v4 ---
    ('M1_ultima_checagem_sem_retentativa', W,
     "if coalesce((v_payload->>'watch_retentativas')::int, 0) < c_watch_max_retries then",
     "if false then"),
    ('M2_leitura_provada_nao_encerra_a_ultima', W,
     "            v_new.next_watch_at := null;\n"
     "            v_payload := v_payload || jsonb_build_object(\n"
     "              'watch_encerrado', 'agenda_cumprida'",
     "            v_payload := v_payload || jsonb_build_object(\n"
     "              'watch_encerrado', 'agenda_cumprida'"),
    ('M3_claim_ignora_aviso_abandonado', W,
     "        elsif v_payload ? 'aviso_abandonado' then\n          v_noop := 'aviso_abandonado';",
     "        elsif false then\n          v_noop := 'aviso_abandonado';"),
    ('M4_expired_ignora_o_motivo', W,
     "'watch_encerrado', v_motivo, 'watch_encerrado_em'",
     "'watch_encerrado', 'prazo', 'watch_encerrado_em'"),
    ('M5_leitura_reabre_depois_do_opt_out', W,
     "\n           or coalesce(v_payload->>'watch_encerrado', '') = any (c_end_motives) then",
     " then"),
    # --- cron ---
    ('M6_segredo_ausente_nao_barra', C,
     "  if v_secret_err is not null then\n    if not v_dry then",
     "  if false then\n    if not v_dry then"),
    ('M7_dry_run_sem_recarga_do_balde', C,
     "+ extract(epoch from (v_now - coalesce(r.read_tokens_refilled_at, v_now)))",
     "+ 0 * extract(epoch from (v_now - coalesce(r.read_tokens_refilled_at, v_now)))"),
    ('M8_lote_conta_o_que_varre', C,
     "      exit when v_lote >= v_batch;\n      v_c := jsonb_set(v_c, '{candidatas}'",
     "      exit when (v_c->>'candidatas')::int >= v_batch;\n      v_c := jsonb_set(v_c, '{candidatas}'"),
    ('M9_sem_opt_out', C,
     "v_opt_out := exists (select 1 from public.ob_lead_opt_out(array[r.lead_id]));",
     "v_opt_out := false;"),
    ('M10_aviso_sem_leitura_reserva_leitura', C,
     "v_no_read := r.comment_gone_at is not null or r.active is not true;",
     "v_no_read := false;"),
    ('M11_cinco_por_conta', C,
     "c_per_account     constant int      := 10;",
     "c_per_account     constant int      := 5;"),
    ('M12_expira_sem_os_3_dias', C,
     "elsif v_now >= r.watch_until + c_grace then",
     "elsif v_now >= r.watch_until then"),
    ('M13_aviso_vencido_some_sem_carimbo', C,
     "v_res := public.ob_li_record_engagement(r.id, 'reply_abandoned', '{\"motivo\":\"prazo\"}'::jsonb);",
     "v_res := null;"),
]


def dollar(tag, text):
    assert f'${tag}$' not in text, tag
    return f'${tag}${text}${tag}$'


def main():
    suite = open(SUITE, encoding='utf-8', newline='').read()
    assert '\r\n' not in suite, 'suite em CRLF: o md5 de referencia e o do LF'
    md5 = hashlib.md5(suite.encode('utf-8')).hexdigest()
    # No Windows a saida padrao e cp1252 com CRLF: sem isto o travessao e os fins de linha
    # da suite mudam, e o md5 conferido pelo runner deixa de bater.
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    rows = ',\n    '.join(
        f"({dollar('n', n)}, {dollar('f', f)}, {dollar('a', a)}, {dollar('b', b)})" for n, f, a, b in MUTANTES)
    sys.stdout.write(f"""do $mutantes$
declare
  v_suite text := {dollar('zzsuitezz', suite)};
  v_def text;
  v_out text := '';
  v_msg text;
  v_falhas text;
  v_g int;
  r record;
begin
  if md5(v_suite) <> '{md5}' then
    raise exception 'RUNNER: o texto da suite nao e o do arquivo (md5 %)', md5(v_suite);
  end if;
  for r in select * from (values
    ($n$M0_sem_mutacao$n$, null::text, null::text, null::text),
    {rows}) m(nome, fn, de, para)
  loop
    begin
      if r.de is not null then
        v_def := pg_get_functiondef(r.fn::regprocedure);
        if (length(v_def) - length(replace(v_def, r.de, ''))) / length(r.de) <> 1 then
          v_out := v_out || r.nome || ': NAO_APLICOU' || E'\\n';
          continue;
        end if;
        execute replace(v_def, r.de, r.para);
      end if;
      execute v_suite;
      v_out := v_out || r.nome || ': SUITE_TERMINOU_SEM_PLACAR' || E'\\n';
    exception when others then
      v_msg := sqlerrm;
      select string_agg(m[1], ',') into v_falhas from regexp_matches(v_msg, E'\\n(\\\\d\\\\d) ', 'g') m;
      select count(*) into v_g from regexp_matches(v_msg, E'\\nG ', 'g') m;
      v_out := v_out || r.nome || ': ' || split_part(v_msg, E'\\n', 1)
            || ' | falharam: ' || coalesce(v_falhas, '-') || case when v_g > 0 then ' +' || v_g || ' G' else '' end
            || ' | ' || case
                 when r.de is null then case when v_msg like 'PLACAR 029%: 47/47 PASS%' then 'M0_OK' else 'M0_FALHOU' end
                 when v_msg not like 'PLACAR 029%' then 'PEGO(erro)'
                 when v_g > 0 or exists (select 1 from unnest(string_to_array(coalesce(v_falhas, ''), ',')) x where x <> '39' and x <> '') then 'PEGO'
                 else 'ESCAPOU'
               end
            || E'\\n';
    end;
  end loop;
  raise exception E'MUTANTES 029 (suite md5 {md5}):\\n%', v_out;
end $mutantes$;
""")


if __name__ == '__main__':
    main()

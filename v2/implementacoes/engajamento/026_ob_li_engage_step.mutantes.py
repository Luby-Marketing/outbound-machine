"""Mutantes da maquina de estados do passo (026) contra a suite 026.

Gera, na saida padrao, UM bloco SQL para colar no execute_sql do projeto
pbvjsixlqnuzcnqahbxu. Primeiro roda a suite 026 SEM mutacao (M0: o placar do arquivo,
com o md5 conferido); depois, para cada mutante, troca um trecho do corpo VIVO de
ob_li_engage_step (via pg_get_functiondef), roda a suite inteira e volta atras numa
subtransacao. O bloco termina com um `raise` que lista o placar de cada rodada e as
asercoes que falharam: M0 tem de dar N/N, e um mutante PEGO tem placar < N/N (ou derruba
a suite). Nada fica gravado.

Uso (de dentro de engajamento/):  python 026_ob_li_engage_step.mutantes.py > /tmp/mut026.sql

So roda enquanto o corpo vivo tiver os trechos abaixo: um trecho que nao aparece
exatamente 1 vez sai como NAO_APLICOU, e isso conta como falha do runner.

Fora dos mutantes, de proposito: as travas NOWAIT (review m1). Provar "nao espera" exige
uma segunda sessao segurando a linha, e a suite roda numa transacao so.
"""
import hashlib
import sys

SUITE = '026_ob_li_engage_step.test.sql'

MUTANTES = [
    ('M1_optout_pelo_motivo_do_v1',
     "if exists (select 1 from public.ob_lead_opt_out(array[p_lead.id])) then",
     "if exists (select 1 from public.ob_eng_lead_suppression(array[p_lead.id]) s where s.motivo = 'opt_out') then"),
    ('M2_comentario_em_voo_redispara',
     "    if v_action = 'comment' then\n      -- ninguem sabe se o POST saiu",
     "    if false then\n      -- ninguem sabe se o POST saiu"),
    ('M3_dry_run_escreve_no_espacamento',
     "      if not v_dry then\n        update public.ob_enrollments\n           set next_run_at = v_now + make_interval(secs => 180",
     "      if true then\n        update public.ob_enrollments\n           set next_run_at = v_now + make_interval(secs => 180"),
    ('M4_desiste_em_2_dias',
     "c_give_up_days    constant int      := 3;",
     "c_give_up_days    constant int      := 2;"),
    ('M5_troca_de_conta',
     "  v_account := p_enr.assigned_linkedin_account;\n",
     "  v_account := (select s.unipile_account_id from public.li_senders s join public.li_senders m"
     " on m.unipile_account_id = p_enr.assigned_linkedin_account and m.market = s.market"
     " where s.active order by s.unipile_account_id desc limit 1);\n"),
    ('M6_sem_checagem_de_vaga',
     "  if v_kind = 'ready' and exists (",
     "  if v_kind = 'ready' and false and exists ("),
    ('M7_sem_guarda_de_idioma',
     "  if v_kind is null and v_action = 'comment'\n     and nullif(",
     "  if false and v_kind is null and v_action = 'comment'\n     and nullif("),
    ('M8_pendente_nao_espera',
     "      if not v_returned and coalesce(v_dispatched_at, v_open.updated_at) > v_now - c_stale then",
     "      if false and not v_returned and coalesce(v_dispatched_at, v_open.updated_at) > v_now - c_stale then"),
    ('M9_devolvida_invertida',
     "and (v_dispatched_at is null or v_open.claimed_at >= v_dispatched_at);",
     "and (v_dispatched_at is null or v_open.claimed_at < v_dispatched_at);"),
    ('M10_desiste_por_matricula',
     "       and a.payload->>'engagement_id' = v_open.id::text;",
     "       and true;"),
    ('M11_visita_failed_nao_encerra',
     "  if v_action = 'visit' then\n    select * into v_row from public.ob_li_engagements e",
     "  if false then\n    select * into v_row from public.ob_li_engagements e"),
]


def dollar(tag, text):
    assert f'${tag}$' not in text, tag
    return f'${tag}${text}${tag}$'


def main():
    suite = open(SUITE, encoding='utf-8').read()
    md5 = hashlib.md5(suite.encode('utf-8')).hexdigest()
    rows = ',\n    '.join(
        f"({dollar('n', n)}, {dollar('a', a)}, {dollar('b', b)})" for n, a, b in MUTANTES)
    sys.stdout.write(f"""do $mutantes$
declare
  c_fn constant regprocedure := 'public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)'::regprocedure;
  v_suite text := {dollar('zzsuitezz', suite)};
  v_def text;
  v_out text := '';
  v_msg text;
  r record;
begin
  if md5(v_suite) <> '{md5}' then
    raise exception 'RUNNER: o texto da suite nao e o do arquivo';
  end if;
  for r in select * from (values
    ($n$M0_sem_mutacao$n$, null::text, null::text),
    {rows}) m(nome, de, para)
  loop
    begin
      if r.de is not null then
        v_def := pg_get_functiondef(c_fn);
        if (length(v_def) - length(replace(v_def, r.de, ''))) / length(r.de) <> 1 then
          v_out := v_out || r.nome || ': NAO_APLICOU' || E'\\n';
          continue;
        end if;
        execute replace(v_def, r.de, r.para);
      end if;
      execute v_suite;
    exception when others then
      v_msg := sqlerrm;
      v_out := v_out || r.nome || ': ' || split_part(v_msg, E'\\n', 1)
            || ' | falharam: ' || coalesce((select string_agg(m[1], ',')
                                            from regexp_matches(v_msg, E'\\n(\\\\d\\\\d) ', 'g') m), '-')
            || E'\\n';
    end;
  end loop;
  raise exception E'MUTANTES 026 (suite md5 {md5}):\\n%', v_out;
end $mutantes$;
""")


if __name__ == '__main__':
    main()

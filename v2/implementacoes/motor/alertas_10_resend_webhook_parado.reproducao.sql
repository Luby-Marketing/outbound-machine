-- =============================================================================
-- alertas_10_resend_webhook_parado.reproducao  |  tarefa 10.0 de prd-alertas-acionaveis (o nosso resend-webhook parado)
--
-- Reprodução de 03/06 até agora (em pedaços: repro10.periodo), a cada 15 min (o passo do cron 38), com o estado simulado (abre com (A) ≥ N ou
-- (B) ≥ N, retém enquanto (A) ≥ 1 ou (B) ≥ 1, fecha com 0) e o fechamento pelo public.ob_alert_motivo. Só leitura:
-- termina em raise. Roda depois do texto da migração na MESMA transação (antes de publicar) ou sozinha (depois).
--   (1) contagens em CADA ponto, pela mesma definição da função: só os eventos do email_events cujo par no nosso cano
--       chegou mais de M min depois (ou nunca), e só os e-mails do motor cujo 1º evento nosso chegou mais de M min
--       depois do envio (ou nunca), podem contar num ponto — a conta é feita sobre eles, exata e barata;
--   (2) estado simulado e motivo de cada fechamento, dizendo que lado abriu (A, B ou os dois);
--   (3) conferência com a FUNÇÃO (public.ob_resend_webhook_parado(t, aberta)) em todo ponto em que (A, B) muda, no
--       ponto anterior a cada um e numa quarta-feira 15:00 por semana: emitir ⇔ (aberta ? A ≥ 1 ou B ≥ 1 : A ≥ N ou
--       B ≥ N); o maior tempo de uma chamada sai no placar. A faixa da conferência vem do envelope (set local
--       repro10.conferencia = 'DE/ATÉ'), para caber nos 60 s do execute_sql; sem ela, o período inteiro.
-- LGPD: só horários e contagens.
-- =============================================================================
do $repro$
declare
  l        record;
  r        record;
  m        record;
  -- o período vem de 'repro10.periodo' = 'DE/ATÉ' (set local no envelope; vazio = 03/06 até agora): a leitura do
  -- nosso cano custa ~25 s a frio para os 5 meses, e o execute_sql cai aos ~60 s; em pedaços de 1 mês cabe. Os cortes
  -- ficam em instantes sem nenhum evento sem par por perto (o estado começa fechado em cada pedaço)
  v_ini    timestamptz := coalesce(nullif(split_part(coalesce(current_setting('repro10.periodo', true), ''), '/', 1), ''), '2026-06-03 00:00+00')::timestamptz;
  v_fim    timestamptz := least(coalesce(nullif(split_part(coalesce(current_setting('repro10.periodo', true), ''), '/', 2), ''), '2100-01-01')::timestamptz,
                                date_bin('15 min', now(), timestamptz '2000-01-01'));
  v_aberta boolean := false;
  v_abriu  timestamptz;
  v_lado   text;
  v_max_a  integer;
  v_max_b  integer;
  v_n_ab   integer := 0;
  v_pts    integer;
  v_lin    text := '';
  v_conf   integer := 0;
  v_dif    integer := 0;
  v_dif_tx text := '';
  v_emite  boolean;
  v_ms     numeric := 0;
  v_ms_em  timestamptz;
  v_tc     timestamptz;
  v_t0     timestamptz := clock_timestamp();
  v_t1     timestamptz;
  -- a conferência (3) custa até alguns segundos por ponto a frio: a faixa vem de 'repro10.conferencia' = 'DE/ATÉ'
  -- (set local no envelope), vazia = o período inteiro do pedaço
  v_conf_de  timestamptz := coalesce(nullif(split_part(coalesce(current_setting('repro10.conferencia', true), ''), '/', 1), ''), '2000-01-01')::timestamptz;
  v_conf_ate timestamptz := coalesce(nullif(split_part(coalesce(current_setting('repro10.conferencia', true), ''), '/', 2), ''), '2100-01-01')::timestamptz;
begin
  select * into l from public.ob_resend_webhook_parado_limites();

  -- uma leitura só do nosso cano no período (a mais cara), usada por (A) e por (B); um par que chegue depois de v_fim
  -- não muda nenhum ponto do período (o evento conta como sem par até v_fim de qualquer jeito)
  create temp table _r10_ob on commit drop as
    select o.dedupe_key, o.provider_message_id as pm, o.created_at
      from outbound_events o
     where o.provider = 'resend' and o.channel = 'email'
       and o.created_at >= v_ini - interval '4 days'
       and o.created_at <  v_fim;
  -- (A) eventos do alimentador, com a hora do par no nosso cano (nula = nunca chegou), fora o que o ingest descarta.
  -- Em conjuntos (hash), não evento a evento. Os filtros do warm-up em duas etapas, para a tag (no payload) só ser
  -- lida nos poucos que sobram.
  create temp table _r10_oa on commit drop as
    select o.dedupe_key, min(o.created_at) as pa from _r10_ob o group by 1;
  create temp table _r10_ec on commit drop as
    with recursive tipos (t) as (
      select min(e.event_type) from email_events e
      union all
      select (select min(e.event_type) from email_events e where e.event_type > tipos.t) from tipos where tipos.t is not null
    )
    select e.id, e.created_at as ea, o.pa, e.provider_message_id as pm, lower(e.email_from) as de, lower(e.email_to) as para
      from tipos
      cross join lateral (
        select e.id, e.created_at, e.dedupe_key, e.provider_message_id, e.email_from, e.email_to
          from email_events e
         where e.event_type = tipos.t
           and e.created_at >= v_ini - make_interval(hours => l.horas_busca)
           and e.created_at <  v_fim
      ) e
      left join _r10_oa o on o.dedupe_key = e.dedupe_key
     where tipos.t like 'email.%'
       and (o.pa is null or o.pa > e.created_at + make_interval(mins => l.minutos_sem_par));
  create temp table _r10_ec2 on commit drop as
    select c.* from _r10_ec c
     where not exists (select 1 from warmup_log w where w.resend_email_id = c.pm)
       and not (exists (select 1 from warmup_mailboxes w where lower(w.address) = c.de)
                and exists (select 1 from warmup_mailboxes w where lower(w.address) = c.para));
  create temp table _r10_a on commit drop as
    select c.ea, c.pa from _r10_ec2 c
     where not exists (select 1 from email_events e
                        where e.id = c.id
                          and coalesce((e.payload -> 'data' -> 'tags')::text ilike '%warmup%'
                                       or (e.payload -> 'data' -> 'tags')::text ilike '%ops-alert%', false));

  -- (B) e-mails do motor, com a hora do 1º evento nosso (nula = nunca chegou)
  create temp table _r10_o on commit drop as
    select o.pm, min(o.created_at) as pa
      from _r10_ob o
     where o.pm is not null
     group by 1;
  create temp table _r10_b on commit drop as
    select x.sent_at as sa, o.pa
      from email_outbox x
      left join _r10_o o on o.pm = x.resend_email_id
     where x.sent_at >= v_ini - make_interval(hours => l.horas_busca)
       and x.sent_at <  v_fim
       and x.resend_email_id is not null
       and (o.pa is null or o.pa > x.sent_at + make_interval(mins => l.minutos_sem_par));

  create temp table _r10_p on commit drop as
    select g.t,
           (select count(*) from _r10_a x
             where x.ea >= g.t - make_interval(hours => l.horas_busca)
               and x.ea <  g.t - make_interval(mins => l.minutos_sem_par)
               and (x.pa is null or x.pa >= g.t))::integer as na,
           (select count(*) from _r10_b x
             where x.sa >= g.t - make_interval(hours => l.horas_busca)
               and x.sa <  g.t - make_interval(mins => l.minutos_sem_par)
               and (x.pa is null or x.pa >= g.t))::integer as nb,
           false as aberta_antes
      from generate_series(v_ini, v_fim, interval '15 minutes') g(t);
  alter table _r10_p add primary key (t);
  select count(*) into v_pts from _r10_p;

  -- (2) estado simulado
  for r in select t, na, nb from _r10_p order by t loop
    update _r10_p set aberta_antes = v_aberta where t = r.t;
    if not v_aberta and (r.na >= l.eventos_minimos or r.nb >= l.eventos_minimos) then
      v_aberta := true; v_abriu := r.t; v_max_a := r.na; v_max_b := r.nb; v_n_ab := v_n_ab + 1;
      v_lado := case when r.na >= l.eventos_minimos and r.nb >= l.eventos_minimos then 'A e B'
                     when r.na >= l.eventos_minimos then 'A' else 'B' end;
    elsif v_aberta and (r.na >= 1 or r.nb >= 1) then
      v_max_a := greatest(v_max_a, r.na); v_max_b := greatest(v_max_b, r.nb);
    elsif v_aberta then
      select * into m from public.ob_alert_motivo('resend_webhook_parado', 'email', v_abriu);
      v_lin := v_lin || format(E'\n· abre %s UTC por %s · fecha %s UTC (%s h) · máx. A=%s B=%s · %s: %s',
                               to_char(v_abriu at time zone 'UTC', 'Dy DD/MM HH24:MI'), v_lado,
                               to_char(r.t at time zone 'UTC', 'Dy DD/MM HH24:MI'),
                               round(extract(epoch from r.t - v_abriu) / 3600.0, 2), v_max_a, v_max_b, m.classe, m.motivo);
      v_aberta := false;
    end if;
  end loop;
  if v_aberta then
    v_lin := v_lin || format(E'\n· abre %s UTC por %s · ABERTA no fim', to_char(v_abriu at time zone 'UTC', 'Dy DD/MM HH24:MI'), v_lado);
  end if;
  v_t1 := clock_timestamp();

  -- (3) a função nos pontos que importam
  for r in
    select p.t, p.na, p.nb, p.aberta_antes from _r10_p p
      left join _r10_p q on q.t = p.t - interval '15 minutes'
      left join _r10_p s on s.t = p.t + interval '15 minutes'
     where p.t >= v_conf_de and p.t < v_conf_ate
       and ((q.t is not null and (q.na, q.nb) is distinct from (p.na, p.nb))
        or (s.t is not null and (s.na, s.nb) is distinct from (p.na, p.nb))
        or (extract(isodow from p.t) = 3 and to_char(p.t at time zone 'UTC', 'HH24:MI') = '15:00'))
     order by p.t
  loop
    v_conf := v_conf + 1;
    v_tc := clock_timestamp();
    v_emite := exists (select 1 from public.ob_resend_webhook_parado(r.t, r.aberta_antes));
    if extract(epoch from clock_timestamp() - v_tc) * 1000 > v_ms then
      v_ms := extract(epoch from clock_timestamp() - v_tc) * 1000; v_ms_em := r.t;
    end if;
    if v_emite is distinct from (case when r.aberta_antes then r.na >= 1 or r.nb >= 1
                                      else r.na >= l.eventos_minimos or r.nb >= l.eventos_minimos end) then
      v_dif := v_dif + 1;
      v_dif_tx := v_dif_tx || format(' %s(A=%s,B=%s,aberta=%s,f=%s)', to_char(r.t at time zone 'UTC', 'DD/MM HH24:MI'),
                                     r.na, r.nb, r.aberta_antes, v_emite);
    end if;
  end loop;

  raise exception 'REPRO 10.0 resend_webhook_parado: % abertura(s) em % pontos (% → % UTC) · limites (N=%, M=% min, H=% h) · candidatos A=% B=% · pontos com A≥1: % · com B≥1: % · simulação % ms · conferência com a função de % a %: % pontos, % diferença(s)% (% ms; a mais lenta % ms em %) · md5 chave=% limites=% motivo=% %',
    v_n_ab, v_pts, to_char(v_ini at time zone 'UTC', 'DD/MM HH24:MI'), to_char(v_fim at time zone 'UTC', 'DD/MM HH24:MI'),
    l.eventos_minimos, l.minutos_sem_par, l.horas_busca,
    (select count(*) from _r10_a), (select count(*) from _r10_b),
    (select count(*) from _r10_p where na >= 1), (select count(*) from _r10_p where nb >= 1),
    round(extract(epoch from v_t1 - v_t0) * 1000), to_char(v_conf_de at time zone 'UTC', 'DD/MM/YY'), to_char(v_conf_ate at time zone 'UTC', 'DD/MM/YY'), v_conf, v_dif, v_dif_tx,
    round(extract(epoch from clock_timestamp() - v_t1) * 1000), round(v_ms), to_char(v_ms_em at time zone 'UTC', 'DD/MM HH24:MI'),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_resend_webhook_parado(timestamptz, boolean)'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_resend_webhook_parado_limites()'::regprocedure),
    (select md5(prosrc) from pg_proc where oid = 'public.ob_alert_motivo(text, text, timestamptz)'::regprocedure),
    v_lin;
end;
$repro$;

-- =============================================================================
-- alertas_03 — fonte email: bounce da conta Resend e bounce por categoria; fim do vigia e das travas
--              (tarefa 3.0 de prd-alertas-acionaveis)
-- Supabase nearsmart (pbvjsixlqnuzcnqahbxu). Espelho EXATO das três migrações aplicadas (LF); cada trecho vai
-- da linha seguinte ao seu marcador "TRECHO APLICADO" até a linha anterior ao marcador seguinte (ou ao fim):
--   1. alertas_03_fonte_email_bounce (20261106081735) — statements[1] md5 0577184e1c4fe00cb59c66101ab79857
--      (23.176 caracteres): as peças da fonte, INERTES (nada as chamava ainda);
--   2. alertas_03b_ligar_fonte_email (20261106085017) — statements[1] md5 71bafa3a3e81f76540f0d0244dcc872d
--      (9.722 caracteres): motivos das famílias de bounce e a fonte email no reconcile v2 (patches âncora-aborta
--      gerados por alertas_02_reconcile_v2.patches.py sobre os corpos vigentes da 2.0), cron.unschedule de 51, 48,
--      49, 52 e 62 e, DEPOIS, a limpeza do estado do vigia pelo reconcile v2 da fonte aposentada (review B5).
--   3. alertas_03c_review_ajustes (20261106110628) — statements[1] md5 ebbac2758c378c280ae813f6df2a3c69
--      (7.677 caracteres): ajustes do review da 3.0 — A1 (ob_bounce_guard_since só para service_role), B2 (texto de
--      borda da conta no detector: bae4211d… → 69ebc756…) e M2 (ob_alert_marcar_postado, 10c5bda6…, que a edge v19
--      chama depois do 2xx do Discord para gravar posted_at).
--   Entre as duas: o ensaio contra o vigia, a reprodução de 30 dias com a função publicada e a suíte no modo pré
--   (que executa o texto do trecho 2 dentro da transação e volta tudo).
--   FORA DE MIGRAÇÃO (06/11 10:01 UTC, execute_sql, fora de transação — CONCURRENTLY não roda dentro de uma):
--     create index concurrently if not exists idx_email_events_sent_created_pmid on public.email_events (created_at)
--       include (provider_message_id) where event_type = 'email.sent';
--   15,9 s, 7,2 MB, válido. Motivo: a fonte email levou 4,8 s numa rodada real (09:15; orçamento 2 s). O índice faz
--   do denominador (email.sent de 7 dias) um index-only scan: 47 páginas em vez de ~5.300 visitas ao heap de
--   email_events (369 MB, só inserção), o que corta ~40% das leituras a frio. Desfazer: drop index concurrently
--   idx_email_events_sent_created_pmid (gesto da Karime).
-- =============================================================================
--
-- O QUE ESTÁ NO AR (md5 de prosrc)
--   ob_email_bounce_limites()            47570cd3…  limites da Karime (05/11) e a banda de histerese:
--                                        conta Resend acima de 3% / 3,5% · inválido a partir de 2% / 3% · bloqueio a
--                                        partir de 1% / 2% · 7 dias · 200 envios · banda 0,5 / 0,75 / 0,5 ponto.
--   ob_alert_nivel_banda(...)            5085b8a4…  nível 0/1/2 com histerese: abre e SOBE nos limites exatos; quem
--                                        já está aberto no nível N fica nele até a taxa passar abaixo de limite − banda.
--   ob_email_envios_bounces(desde, ate)  a5b9c401…  email.sent (denominador) e bounces por categoria, por campanha e
--                                        caixa, pela junção da 1.0; fora do motor: campanha e caixa nulas.
--   ob_alert_num_texto(valor, casas)     7ea85e8c…  número em pt-BR para os textos.
--   ob_email_health_alerts(p_agora, p_abertos, p_status)  bae4211d… → 69ebc756… (trecho 3, B2)  o detector:
--                                        resend_conta_bounce · bounce_invalido:<campanha> · bounce_bloqueio:<campanha>.
--                                        Lê ob_alert_state (source 'email') para a histerese — a única leitura de estado.
--                                        p_abertos / p_status: só para a reprodução histórica (estado e status do
--                                        instante); nulos = os de agora.
--   ob_alert_motivo                      b0b1276f… → e8b32cf4…  ramo das famílias de bounce (antes do "demais"):
--                                        🟢 só com a taxa medida agora abaixo do limite de atenção e 200+ envios;
--                                        ⚪ campanha pausada/arquivada/encerrada/removida, menos de 200 envios, ou taxa
--                                        ainda acima ("sem prova de solução").
--   ob_alert_reconcile_v2                f3ba30ac… → 10357d91…  a linha "[fonte email]" da 2.0 virou o detector.
--   Crons 48, 49, 51, 52 e 62: removidos (cron.unschedule). ob_bounce_watch (3c31f867…), ob_bounce_guard (6c175997…)
--   e ob_bounce_guard_since (c2e3276c…) continuam no banco, intocados e sem agendamento.
--   Grants: as 5 novas só para service_role (o default ACL do schema public dá EXECUTE a anon/authenticated).
--
-- DECISÕES (registradas no 3_task.md)
--   * Banda de histerese calibrada pela reprodução de 30 dias (07/10 → 06/11, a cada 15 min, com 7 dias de
--     aquecimento do estado): sem banda, 77 mensagens (3,50 por dia útil, chaves abrindo e fechando até 14 vezes);
--     banda 0,25 → 28 (1,27); 0,5 → 23 (1,05); 0,75 → 20 (0,91); 1,0 → 21 (0,95). Por família, a menor banda que
--     leva ao mínimo de mensagens: conta 0,25 (3) — ficou 0,5, sem custo —, inválido 0,75 (6) e bloqueio 0,5 (11).
--     A banda NÃO mexe nos limites de abertura e subida; vale para permanecer e descer.
--   * Banda de volume (ficar aberto com menos de 200 envios) foi testada (150 e 100) e não reduziu mensagens:
--     não entrou. Abaixo de 200 envios na janela o aviso fecha (encerrado).
--   * O mínimo de 200 envios vale também para a conta (lista de limites de 05/11: "7 dias e ≥ 200 envios").
--   * Campanha fora de 'active' não emite: o aviso fecha como encerrado ("a campanha foi pausada…").
--   * As caixas que mais contribuem saem pelo endereço da caixa de envio (RF-09); são caixas da Luby, não leads.
--
-- ROLLBACK (gesto da Karime no SQL Editor; o apply_migration recusa DROP)
--   1. a fonte email volta a ser vazia: patch reverso em ob_alert_reconcile_v2 (10357d91… → f3ba30ac…), trocando a
--      chamada do detector pela linha "v_atual := '[]'::jsonb; -- [fonte email] …" da 2.0;
--   2. o vigia e as travas voltam reagendando os comandos lidos em 06/11 (runbook, "Vigia e travas: histórico");
--      ATENÇÃO: as travas pausam campanha sozinhas — religar é decisão de negócio (05/11: só avisar).
--   3. opcional: drop function das 5 novas; o ramo novo de ob_alert_motivo pode ficar (só responde às famílias
--      bounce_* e resend_conta_bounce).
-- =============================================================================

-- ===== TRECHO APLICADO (migração alertas_03_fonte_email_bounce) =====
-- Tarefa 3.0 de prd-alertas-acionaveis, parte 1: a fonte email (detector e peças), INERTE — nada a chama ainda.
-- A ligação ao reconcile v2, os motivos, o desligamento do vigia e das travas e a limpeza do estado legado vêm na
-- parte 2 (alertas_03b_ligar_fonte_email), depois do ensaio e da reprodução de 30 dias com estas funções.
do $guarda$
declare
  v_md5 text;
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_bounces(timestamp with time zone,timestamp with time zone)', '5ad0a0cb04f6196bcb24e85cf41ecbdd'),
      ('public.ob_bounce_categoria(text,text,text)',                                 '0b00db0a56c8a528cb9c69caf87857cb'),
      ('public.ob_alert_severidade_nivel(text)',                                     'cec5ad5c9d577715fe6619d2b71509ab')
    ) as t(sig, md5_esperado)
  loop
    select md5(p.prosrc) into v_md5 from pg_proc p where p.oid = to_regprocedure(r.sig);
    if v_md5 is distinct from r.md5_esperado then
      raise exception 'alertas_03: % mudou desde a leitura de 06/11 (md5 % <> %); conferir antes de aplicar',
        r.sig, coalesce(v_md5, 'ausente'), r.md5_esperado;
    end if;
  end loop;
  if to_regprocedure('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)') is not null
     or to_regprocedure('public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)') is not null
     or to_regprocedure('public.ob_email_bounce_limites()') is not null then
    raise exception 'alertas_03: objetos da tarefa 3.0 já existem; esta migração não se reaplica';
  end if;
end $guarda$;

-- ── limites (decisão da Karime, 05/11) e a banda de histerese (calibrada na reprodução de 30 dias) ──────────
create function public.ob_email_bounce_limites()
returns table (familia text, warn numeric, error numeric, estrito boolean, banda numeric,
               min_envios integer, janela interval)
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- warn/error: limites de ABERTURA e de SUBIDA, exatos (decisão de 05/11). estrito = "acima de" (>); senão
  -- "a partir de" (>=). min_envios: só mede com pelo menos 200 envios na janela de 7 dias.
  -- banda (pontos percentuais): só para PERMANECER aberto e para DESCER de nível — calibrada na reprodução de
  -- 30 dias (tarefa 3.0): a menor banda de cada família que leva ao menor número de mensagens.
  select v.familia, v.warn, v.error, v.estrito, v.banda, v.min_envios, interval '7 days'
    from (values
      ('resend_conta_bounce', 3.0, 3.5, true,  0.5,  200),
      ('bounce_invalido',     2.0, 3.0, false, 0.75, 200),
      ('bounce_bloqueio',     1.0, 2.0, false, 0.5,  200)
    ) as v(familia, warn, error, estrito, banda, min_envios);
$fn$;
comment on function public.ob_email_bounce_limites() is
  'Limites dos avisos de bounce da fonte email (decisão de 05/11): conta Resend acima de 3%/3,5%; inválido a partir de 2%/3%; bloqueio a partir de 1%/2%; 7 dias; 200 envios. banda (0,5/0,75/0,5 ponto) vale só para permanecer aberto e para descer de nível (histerese, calibrada na reprodução de 30 dias da tarefa 3.0).';

create function public.ob_alert_nivel_banda(p_taxa numeric, p_warn numeric, p_error numeric, p_estrito boolean,
                                            p_nivel_antes integer, p_banda numeric)
returns integer
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- Nível (0 nenhum · 1 atenção · 2 ação) de uma taxa com histerese:
  --   abrir e subir usam os limites exatos; permanecer num nível já aberto (p_nivel_antes) usa o limite − banda.
  select greatest(
           case
             when p_taxa is null then 0
             when (p_estrito and p_taxa > p_error) or (not p_estrito and p_taxa >= p_error) then 2
             when (p_estrito and p_taxa > p_warn)  or (not p_estrito and p_taxa >= p_warn)  then 1
             else 0
           end,
           case
             when p_taxa is null or p_banda is null then 0
             when coalesce(p_nivel_antes, 0) >= 2
                  and ((p_estrito and p_taxa > p_error - p_banda) or (not p_estrito and p_taxa >= p_error - p_banda)) then 2
             when coalesce(p_nivel_antes, 0) >= 1
                  and ((p_estrito and p_taxa > p_warn - p_banda)  or (not p_estrito and p_taxa >= p_warn - p_banda))  then 1
             else 0
           end);
$fn$;
comment on function public.ob_alert_nivel_banda(numeric, numeric, numeric, boolean, integer, numeric) is
  'Nível 0/1/2 de uma taxa com histerese: abre e sobe nos limites exatos (estrito = acima de; senão a partir de); quem já está aberto no nível N fica nele até a taxa passar abaixo de limite − banda.';

-- ── envios e bounces de uma janela, por campanha e caixa ─────────────────────────────────────────────────
create function public.ob_email_envios_bounces(p_desde timestamptz, p_ate timestamptz)
returns table (campaign_id uuid, caixa text, enviados integer, inexistente integer, dominio integer,
               bloqueio integer, outro integer)
language plpgsql
stable
security definer
set search_path = public
as $fn$
#variable_conflict use_column
begin
  -- Denominador: email.sent de email_events em [p_desde, p_ate), pelo índice (event_type, created_at), ligado à
  -- campanha pela junção da 1.0 (email_outbox.resend_email_id = email_events.provider_message_id → matrícula).
  -- Numerador: ob_email_bounces (mesma janela, mesma junção, categoria da 1.0).
  -- Envio ou bounce sem email_outbox (fora do motor) volta com campaign_id e caixa nulos: conta só para a conta
  -- Resend; o remetente cru desses eventos pode ser de terceiros e não aparece (review B3 da 1.0).
  -- LGPD: nenhum endereço de destinatário; a caixa é a de envio (email_senders.from_email).
  if p_desde is null or p_ate is null or p_ate < p_desde then
    raise exception 'ob_email_envios_bounces: janela inválida (p_desde=%, p_ate=%): as duas pontas são obrigatórias e p_ate não pode ser anterior a p_desde',
      coalesce(p_desde::text, 'nulo'), coalesce(p_ate::text, 'nulo')
      using errcode = 'invalid_parameter_value';
  end if;

  return query
  with env as (
    select en.campaign_id,
           case when en.campaign_id is not null then lower(s.from_email) end as caixa,
           count(*)::int as n
      from email_events e
      left join email_outbox   o  on o.resend_email_id = e.provider_message_id
      left join ob_enrollments en on en.id = o.ob_enrollment_id
      left join email_senders  s  on s.id = o.sender_id
     where e.event_type = 'email.sent'
       and e.created_at >= p_desde
       and e.created_at <  p_ate
     group by 1, 2
  ), bnc as (
    select b.campaign_id,
           case when b.campaign_id is not null then b.caixa end as caixa,
           count(*) filter (where b.categoria = 'invalido_inexistente')::int as inexistente,
           count(*) filter (where b.categoria = 'invalido_dominio')::int     as dominio,
           count(*) filter (where b.categoria = 'bloqueio')::int             as bloqueio,
           count(*) filter (where b.categoria not in ('invalido_inexistente', 'invalido_dominio', 'bloqueio')
                               or b.categoria is null)::int                  as outro
      from public.ob_email_bounces(p_desde, p_ate) b
     group by 1, 2
  )
  select x.campaign_id, x.caixa,
         sum(x.enviados)::int, sum(x.inexistente)::int, sum(x.dominio)::int, sum(x.bloqueio)::int, sum(x.outro)::int
    from (select env.campaign_id, env.caixa, env.n as enviados, 0 as inexistente, 0 as dominio, 0 as bloqueio, 0 as outro
            from env
          union all
          select bnc.campaign_id, bnc.caixa, 0, bnc.inexistente, bnc.dominio, bnc.bloqueio, bnc.outro
            from bnc) x
   group by x.campaign_id, x.caixa;
end
$fn$;
comment on function public.ob_email_envios_bounces(timestamptz, timestamptz) is
  'Envios (email.sent) e bounces por categoria em [p_desde, p_ate), por campanha e caixa de envio. Fora do motor: campaign_id e caixa nulos (contam só para a conta). Janela nula ou invertida: erro 22023. prd-alertas-acionaveis 3.0.';

-- ── texto pt-BR de número ───────────────────────────────────────────────────────────────────────────────
create function public.ob_alert_num_texto(p_valor numeric, p_casas integer default 0)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- 6812 → "6.812"; 3.4123 com 2 casas → "3,41"; casas nulas = sem zeros à direita (2.0 → "2", 3.5 → "3,5").
  select case
           when p_valor is null then '—'
           when p_casas is null then
             translate(rtrim(rtrim(to_char(p_valor, 'FM999,999,990.99'), '0'), '.'), ',.', '.,')
           when p_casas = 0 then translate(to_char(round(p_valor), 'FM999,999,999,990'), ',', '.')
           else translate(to_char(round(p_valor, p_casas), 'FM999,999,990.' || repeat('0', p_casas)), ',.', '.,')
         end;
$fn$;
comment on function public.ob_alert_num_texto(numeric, integer) is
  'Número em pt-BR para os textos dos alertas: milhar com ponto, decimal com vírgula; casas nulas tira os zeros à direita.';

-- ── o detector da fonte email ───────────────────────────────────────────────────────────────────────────
create function public.ob_email_health_alerts(p_agora timestamptz default now(),
                                              p_abertos jsonb default null,
                                              p_status jsonb default null)
returns table (alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
security definer
set search_path = public
as $fn$
#variable_conflict use_column
declare
  v_abertos jsonb;
begin
  -- Fonte "email" do reconcile v2 (tarefa 3.0 de prd-alertas-acionaveis). Três famílias, janela de 7 dias até
  -- p_agora (exclusive), limites em ob_email_bounce_limites():
  --   resend_conta_bounce           todos os envios e bounces da conta Resend (dentro e fora do motor);
  --   bounce_invalido:<campanha>    endereço inexistente + domínio sem servidor (categorias da 1.0);
  --   bounce_bloqueio:<campanha>    bloqueio do destinatário.
  -- Histerese: abrir e subir de nível usam os limites exatos; uma chave JÁ ABERTA (p_abertos, ou o estado da
  -- fonte email em ob_alert_state quando p_abertos é nulo) fica no nível até a taxa passar abaixo de
  -- limite − banda. É a única leitura de estado do detector. Abaixo de 200 envios na janela nada é medido.
  -- Campanha fora de 'active' não emite (o aviso fecha como encerrado).
  -- p_agora: avaliação em qualquer instante (reprodução histórica). Para isso, p_abertos dá o estado da
  -- reprodução e p_status ({campaign_id: status}) o status de cada campanha naquele instante; nulo = o de agora.
  -- LGPD: nenhum endereço de lead; aparecem nome de campanha e caixa de envio.
  if p_agora is null then
    raise exception 'ob_email_health_alerts: p_agora é obrigatório' using errcode = 'invalid_parameter_value';
  end if;
  if p_status is not null and jsonb_typeof(p_status) <> 'object' then
    raise exception 'ob_email_health_alerts: p_status tem de ser um objeto {campaign_id: status}'
      using errcode = 'invalid_parameter_value';
  end if;
  if p_abertos is null then
    select coalesce(jsonb_object_agg(s.alert_key, s.severity), '{}'::jsonb)
      into v_abertos
      from ob_alert_state s
     where s.source = 'email';
  elsif jsonb_typeof(p_abertos) = 'object' then
    v_abertos := p_abertos;
  else
    raise exception 'ob_email_health_alerts: p_abertos tem de ser um objeto {chave: severidade}'
      using errcode = 'invalid_parameter_value';
  end if;

  return query
  with lim as (
    select * from public.ob_email_bounce_limites()
  ), base as materialized (
    select b.*
      from public.ob_email_envios_bounces(p_agora - (select max(l.janela) from lim l), p_agora) b
  ), cand as (
    -- a conta inteira: todo bounce conta (é a régua do Resend)
    select 'resend_conta_bounce'::text as familia, null::uuid as campaign_id, null::text as nome,
           coalesce(sum(b.enviados), 0)::int as env,
           coalesce(sum(b.inexistente + b.dominio + b.bloqueio + b.outro), 0)::int as cnt
      from base b
    union all
    -- cada campanha do motor, nas duas famílias
    select f.familia, b.campaign_id, coalesce(max(c.name), b.campaign_id::text),
           sum(b.enviados)::int,
           sum(case f.familia when 'bounce_invalido' then b.inexistente + b.dominio else b.bloqueio end)::int
      from base b
      cross join (values ('bounce_invalido'), ('bounce_bloqueio')) as f(familia)
      left join ob_campaigns c on c.id = b.campaign_id
     where b.campaign_id is not null
       and coalesce(p_status ->> b.campaign_id::text, c.status) = 'active'
     group by f.familia, b.campaign_id
  ), aval as (
    select k.*, l.warn, l.error, l.estrito, l.banda, l.min_envios,
           case when k.campaign_id is null then k.familia else k.familia || ':' || k.campaign_id::text end as chave,
           100.0 * k.cnt / nullif(k.env, 0) as taxa
      from cand k
      join lim l on l.familia = k.familia
  ), niv as (
    select a.*,
           public.ob_alert_severidade_nivel(v_abertos ->> a.chave) as antes,
           case
             when a.env >= a.min_envios
             then public.ob_alert_nivel_banda(a.taxa, a.warn, a.error, a.estrito,
                                              public.ob_alert_severidade_nivel(v_abertos ->> a.chave), a.banda)
             else 0
           end as nivel
      from aval a
  )
  select n.chave,
         case when n.nivel >= 2 then 'error' else 'warn' end,
         case n.familia
           when 'resend_conta_bounce' then 'Bounce da conta de e-mail perto do limite do Resend (4%)'
           when 'bounce_invalido'     then 'Bounce de endereço inválido — ' || n.nome
           else                            'Bounce por bloqueio dos destinatários — ' || n.nome
         end,
         case n.familia
           when 'resend_conta_bounce' then
             format('Bounce da conta: %s%% em 7 dias (%s bounces em %s envios). Atenção acima de %s%%, ação acima de %s%%; acima de 4%% o Resend pode pausar todos os envios de e-mail da Luby.',
                    public.ob_alert_num_texto(n.taxa, 2), public.ob_alert_num_texto(n.cnt), public.ob_alert_num_texto(n.env),
                    public.ob_alert_num_texto(n.warn, null), public.ob_alert_num_texto(n.error, null))
             || E'\n' || format('Por tipo: endereço inexistente %s · domínio sem servidor %s · bloqueio %s · outro %s.',
                    public.ob_alert_num_texto(t.inex), public.ob_alert_num_texto(t.dom),
                    public.ob_alert_num_texto(t.blq), public.ob_alert_num_texto(t.outro))
             || coalesce(E'\n' || 'Campanhas que mais contribuem: ' || top.lista || '.', '')
             || case when t.fora > 0
                     then format(' Fora das campanhas: %s bounce(s).', public.ob_alert_num_texto(t.fora)) else '' end
           else
             format('%s: %s%% em 7 dias (%s de %s envios). Atenção a partir de %s%%, ação a partir de %s%%.',
                    case n.familia when 'bounce_invalido' then 'Endereço inválido' else 'Bloqueio' end,
                    public.ob_alert_num_texto(n.taxa, 2), public.ob_alert_num_texto(n.cnt), public.ob_alert_num_texto(n.env),
                    public.ob_alert_num_texto(n.warn, null), public.ob_alert_num_texto(n.error, null))
             || case when n.familia = 'bounce_invalido'
                     then E'\n' || format('Endereço inexistente %s · domínio sem servidor %s.',
                                          public.ob_alert_num_texto(t.inex), public.ob_alert_num_texto(t.dom))
                     else '' end
             || coalesce(E'\n' || 'Caixas com mais bounce: ' || top.lista || '.', '')
         end
         || E'\n' || case
              when n.nivel >= 2 then format('Volta para atenção abaixo de %s%%; fecha abaixo de %s%%.',
                                           public.ob_alert_num_texto(n.error - n.banda, null),
                                           public.ob_alert_num_texto(n.warn - n.banda, null))
              else format('O aviso fecha abaixo de %s%%.', public.ob_alert_num_texto(n.warn - n.banda, null))
            end
         || E'\n' || case n.familia
              when 'resend_conta_bounce' then
                case when n.nivel >= 2
                     then 'O que fazer: decidir hoje se pausa as campanhas que mais contribuem. O sistema não pausa nada sozinho.'
                     else 'O que fazer: ver os avisos das campanhas que mais contribuem e limpar a lista delas antes de a conta chegar a 4%.' end
              when 'bounce_invalido' then
                case when n.nivel >= 2
                     then 'O que fazer: decidir se pausa a campanha até limpar a lista. O sistema não pausa nada sozinho.'
                     else 'O que fazer: a lista tem endereços que não existem ou domínios sem servidor. Limpar ou validar a lista antes de carregar mais pessoas.' end
              else
                case when n.nivel >= 2
                     then 'O que fazer: decidir se pausa a campanha e rever texto, links e caixas antes de retomar. O sistema não pausa nada sozinho.'
                     else 'O que fazer: os servidores dos destinatários estão recusando as mensagens por filtro ou política. Rever o texto e os links da cadência e a saúde das caixas acima.' end
            end,
         true
    from niv n
    cross join lateral (
      select coalesce(sum(b.inexistente), 0)::int as inex, coalesce(sum(b.dominio), 0)::int as dom,
             coalesce(sum(b.bloqueio), 0)::int as blq, coalesce(sum(b.outro), 0)::int as outro,
             coalesce(sum(b.inexistente + b.dominio + b.bloqueio + b.outro) filter (where b.campaign_id is null), 0)::int as fora
        from base b
       where n.campaign_id is null or b.campaign_id = n.campaign_id
    ) t
    cross join lateral (
      select string_agg(x.txt, ' · ' order by x.ord_cnt desc, x.ord_env desc, x.txt) as lista
        from (
          -- conta: as 3 campanhas com mais bounces; campanha: as 3 caixas com mais bounces da família
          select case when n.campaign_id is null
                      then format('%s %s (%s%%)', coalesce(max(c.name), min(b.campaign_id::text)),
                                  public.ob_alert_num_texto(sum(b.inexistente + b.dominio + b.bloqueio + b.outro)),
                                  public.ob_alert_num_texto(100.0 * sum(b.inexistente + b.dominio + b.bloqueio + b.outro)
                                                            / nullif(sum(b.enviados), 0), 2))
                      else format('%s %s de %s', min(b.caixa),
                                  public.ob_alert_num_texto(sum(case n.familia when 'bounce_invalido' then b.inexistente + b.dominio else b.bloqueio end)),
                                  public.ob_alert_num_texto(sum(b.enviados)))
                 end as txt,
                 sum(case when n.campaign_id is null then b.inexistente + b.dominio + b.bloqueio + b.outro
                          when n.familia = 'bounce_invalido' then b.inexistente + b.dominio
                          else b.bloqueio end) as ord_cnt,
                 sum(b.enviados) as ord_env
            from base b
            left join ob_campaigns c on c.id = b.campaign_id
           where b.campaign_id is not null
             and (n.campaign_id is null or b.campaign_id = n.campaign_id)
           group by case when n.campaign_id is null then b.campaign_id::text else b.caixa end
          having sum(case when n.campaign_id is null then b.inexistente + b.dominio + b.bloqueio + b.outro
                          when n.familia = 'bounce_invalido' then b.inexistente + b.dominio
                          else b.bloqueio end) > 0
           order by 2 desc, 3 desc, 1
           limit 3
        ) x
    ) top
   where n.nivel >= 1
   order by n.chave;
end
$fn$;
comment on function public.ob_email_health_alerts(timestamptz, jsonb, jsonb) is
  'Detector da fonte email (tarefa 3.0 de alertas acionáveis): resend_conta_bounce, bounce_invalido:<campanha>, bounce_bloqueio:<campanha>, janela de 7 dias até p_agora, limites em ob_email_bounce_limites(). Histerese: chave já aberta (p_abertos, ou ob_alert_state da fonte email) fica no nível até limite − banda. p_abertos/p_status só para a reprodução histórica.';

-- ── privilégios: só service_role (o default ACL do schema public dá EXECUTE a anon/authenticated) ─────────
revoke all on function public.ob_email_bounce_limites()                                                    from public, anon, authenticated;
revoke all on function public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)        from public, anon, authenticated;
revoke all on function public.ob_email_envios_bounces(timestamptz,timestamptz)                             from public, anon, authenticated;
revoke all on function public.ob_alert_num_texto(numeric,integer)                                          from public, anon, authenticated;
revoke all on function public.ob_email_health_alerts(timestamptz,jsonb,jsonb)                              from public, anon, authenticated;
grant execute on function public.ob_email_bounce_limites()                                                    to service_role;
grant execute on function public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)        to service_role;
grant execute on function public.ob_email_envios_bounces(timestamptz,timestamptz)                             to service_role;
grant execute on function public.ob_alert_num_texto(numeric,integer)                                          to service_role;
grant execute on function public.ob_email_health_alerts(timestamptz,jsonb,jsonb)                              to service_role;

do $confere$
declare
  v_md5 text;
  v_cfg text[];
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_bounce_limites()', '47570cd3e729a1e5799a35a8f4f0456d'),
      ('public.ob_alert_nivel_banda(numeric,numeric,numeric,boolean,integer,numeric)', '5085b8a43b8c2dab87662dfaab6ea37d'),
      ('public.ob_email_envios_bounces(timestamp with time zone,timestamp with time zone)', 'a5b9c401e328a8bf8184c244b6bea910'),
      ('public.ob_alert_num_texto(numeric,integer)', '7ea85e8c65f20d6dcc285283b29a98fe'),
      ('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', 'bae4211dcd2fdfac5544630e105ccde9')
    ) as t(sig, md5_esperado)
  loop
    select md5(p.prosrc), p.proconfig into v_md5, v_cfg from pg_proc p where p.oid = to_regprocedure(r.sig);
    if v_md5 is distinct from r.md5_esperado then
      raise exception 'alertas_03: corpo de % com md5 % (esperado %)', r.sig, coalesce(v_md5, 'ausente'), r.md5_esperado;
    end if;
    if v_cfg is null or not (v_cfg && array['search_path=public', 'search_path=""']) then
      raise exception 'alertas_03: search_path não fixado em %: %', r.sig, v_cfg;
    end if;
    if has_function_privilege('anon', r.sig, 'execute') or has_function_privilege('authenticated', r.sig, 'execute') then
      raise exception 'alertas_03: % executável por anon/authenticated', r.sig;
    end if;
  end loop;
end $confere$;

notify pgrst, 'reload schema';
-- ===== TRECHO APLICADO 2 (migração alertas_03b_ligar_fonte_email) =====
-- Tarefa 3.0 de prd-alertas-acionaveis, parte 2: liga a fonte email ao reconcile v2 (motivos das famílias de bounce
-- e o detector no lugar do conjunto vazio da 2.0), desliga o vigia (cron 51) e as travas (48, 49, 52, 62) e limpa o
-- estado do vigia — NESTA ORDEM e na mesma transação (review B5 da 2.0: limpar antes de desligar faz o vigia repostar).
-- Nenhuma campanha muda de status aqui (decisão de 05/11: só avisar, nunca pausar). As funções do vigia e das travas
-- ficam no banco, sem agendamento (o rollback é reagendar; ver o runbook).
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      (48::bigint, 'ob_bounce_guard_ailegacy_lote2'),
      (49::bigint, 'ob_bounce_guard_cto_us'),
      (51::bigint, 'ob_bounce_watch'),
      (52::bigint, 'ob_bounce_guard_wagner_signals_nsm'),
      (62::bigint, 'ob_bounce_guard_tp_email')
    ) as t(jobid, nome)
  loop
    if not exists (select 1 from cron.job j where j.jobid = r.jobid and j.jobname = r.nome) then
      raise exception 'alertas_03b: o cron % (%) não está como lido em 06/11; conferir antes de aplicar', r.jobid, r.nome;
    end if;
  end loop;
  if to_regprocedure('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)') is null then
    raise exception 'alertas_03b: ob_email_health_alerts não existe; aplicar alertas_03_fonte_email_bounce antes';
  end if;
end $guarda$;

do $patch$
declare
  v_sig    text := 'public.ob_alert_motivo(text,text,timestamp with time zone)';
  v_antes  text := 'b0b1276f9eb8560ea942a8890f45ae74';
  v_depois text := 'e8b32cf47efdad1c90394c48806daf76';
  v_trocas text[] := array[
    [$de$  v_suspensas    integer;
begin$de$, $para$  v_suspensas    integer;
  v_status       text;
  v_lim          record;
  v_env          integer;
  v_cnt          integer;
  v_taxa         numeric;
begin$para$],
    [$de$    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;$de$, $para$    -- tarefa 3.0, bounce da conta e por campanha: 🟢 só com a taxa medida agora abaixo do limite de atenção
    elsif v_familia in ('resend_conta_bounce', 'bounce_invalido', 'bounce_bloqueio') then
      select l.* into v_lim from public.ob_email_bounce_limites() l where l.familia = v_familia;
      v_cid := case when v_resto ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                    then v_resto::uuid end;
      if v_familia <> 'resend_conta_bounce' and v_cid is not null then
        select c.status into v_status from ob_campaigns c where c.id = v_cid;
      end if;
      if v_familia <> 'resend_conta_bounce' and v_cid is null then
        classe := 'encerrado';
        motivo := 'A campanha do alerta não foi identificada.';
      elsif v_familia <> 'resend_conta_bounce' and v_status is null then
        classe := 'encerrado';
        motivo := 'A campanha foi removida.';
      elsif v_familia <> 'resend_conta_bounce' and v_status <> 'active' then
        classe := 'encerrado';
        motivo := case v_status
                    when 'paused'    then 'A campanha foi pausada; o bounce dela deixou de ser acompanhado.'
                    when 'archived'  then 'A campanha foi arquivada; o bounce dela deixou de ser acompanhado.'
                    when 'completed' then 'A campanha foi encerrada; o bounce dela deixou de ser acompanhado.'
                    else                  'A campanha deixou de estar ativa; o bounce dela deixou de ser acompanhado.'
                  end;
      else
        select coalesce(sum(b.enviados), 0)::int,
               coalesce(sum(case v_familia
                              when 'bounce_invalido' then b.inexistente + b.dominio
                              when 'bounce_bloqueio' then b.bloqueio
                              else b.inexistente + b.dominio + b.bloqueio + b.outro
                            end), 0)::int
          into v_env, v_cnt
          from public.ob_email_envios_bounces(now() - v_lim.janela, now()) b
         where v_familia = 'resend_conta_bounce' or b.campaign_id = v_cid;
        v_taxa := 100.0 * v_cnt / nullif(v_env, 0);
        if v_env < v_lim.min_envios then
          classe := 'encerrado';
          motivo := format('Menos de %s envios nos últimos 7 dias (%s): a taxa deixou de ser medida.',
                           v_lim.min_envios, public.ob_alert_num_texto(v_env));
        elsif public.ob_alert_nivel_banda(v_taxa, v_lim.warn, v_lim.error, v_lim.estrito, 0, v_lim.banda) = 0 then
          classe := 'resolvido';
          motivo := format('A taxa voltou para %s%% em 7 dias (%s de %s envios), abaixo do limite de atenção de %s%%.',
                           public.ob_alert_num_texto(v_taxa, 2), public.ob_alert_num_texto(v_cnt),
                           public.ob_alert_num_texto(v_env), public.ob_alert_num_texto(v_lim.warn, null));
        else
          classe := 'encerrado';
          motivo := 'A condição deixou de aparecer, sem prova de solução.';
        end if;
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_03b_ligar_fonte_email: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_03b_ligar_fonte_email: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_03b_ligar_fonte_email: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

do $patch$
declare
  v_sig    text := 'public.ob_alert_reconcile_v2(text)';
  v_antes  text := 'f3ba30acb4d60cd6a94b39d5d63b17d9';
  v_depois text := '10357d91ae8b5f1f643e004e30cdfbba';
  v_trocas text[] := array[
    [$de$    v_atual := '[]'::jsonb;  -- [fonte email] vazia até a 3.0, que troca esta linha pelo detector ob_email_health_alerts(now())$de$, $para$    -- [fonte email] tarefa 3.0: bounce da conta Resend e por campanha. O detector lê o estado desta fonte
    -- (ob_alert_state, source 'email') para a histerese; a trava consultiva acima vale para ele também.
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) into v_atual from public.ob_email_health_alerts(now()) a;$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_03b_ligar_fonte_email: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_03b_ligar_fonte_email: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_03b_ligar_fonte_email: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

comment on function public.ob_alert_reconcile_v2(text) is
  'Reconcile v2 por fonte: engine (status visto + ob_engine_alerts), email (ob_email_health_alerts: bounce da conta Resend e por campanha, tarefa 3.0), ob_bounce_watch e warmup (aposentadas: fecham tudo com notify=false). Ver ob_alert_reconcile_v2_aplicar.';
comment on function public.ob_alert_reconcile_email() is
  'RPC da edge ob-engine-alert v18 para a fonte email (ob_email_health_alerts, tarefa 3.0). statement_timeout=30s próprio.';

-- B5, passo 1: desligar o vigia e as travas ANTES de limpar o estado do vigia
select cron.unschedule(51::bigint);
select cron.unschedule(48::bigint);
select cron.unschedule(49::bigint);
select cron.unschedule(52::bigint);
select cron.unschedule(62::bigint);

-- B5, passo 2: o reconcile v2 da fonte aposentada fecha o estado do vigia com notify=false (nada vai ao canal: esta
-- chamada é SQL, não passa pela edge) e grava o fechamento com motivo em ob_alert_log
do $limpa$
declare
  v_n     integer;
  v_avisa integer;
  v_resto integer;
begin
  select count(*), count(*) filter (where t.notify)
    into v_n, v_avisa
    from public.ob_alert_reconcile_v2('ob_bounce_watch') t;
  select count(*) into v_resto from public.ob_alert_state s where s.source = 'ob_bounce_watch';
  if v_avisa > 0 then
    raise exception 'alertas_03b: a limpeza do vigia devolveu % transição(ões) com notify', v_avisa;
  end if;
  if v_resto > 0 then
    raise exception 'alertas_03b: sobraram % linha(s) do vigia em ob_alert_state', v_resto;
  end if;
  if exists (select 1 from cron.job j where j.jobid in (48, 49, 51, 52, 62)) then
    raise exception 'alertas_03b: algum cron do vigia ou das travas continua agendado';
  end if;
end $limpa$;

notify pgrst, 'reload schema';
-- ===== TRECHO APLICADO 3 (migração alertas_03c_review_ajustes) =====
-- Tarefa 3.0 de prd-alertas-acionaveis, parte 3: ajustes do review (06/11).
--   A1  ob_bounce_guard_since (aposentada, pausa campanha) deixa de ser executável por public/anon/authenticated;
--   B2  texto de borda da conta ("acima de"): volta para atenção e fecha EM 3% e 2,5% ou menos;
--   M2  ob_alert_marcar_postado: a edge v19 marca posted_at no que o Discord aceitou (inerte até a v19 subir).
do $guarda$
begin
  if (select md5(prosrc) from pg_proc
       where oid = to_regprocedure('public.ob_bounce_guard_since(uuid,timestamp with time zone,numeric,integer)'))
     is distinct from 'c2e3276c31cc775b848db2ea16f77eb6' then
    raise exception 'alertas_03c: ob_bounce_guard_since mudou desde a review de 06/11; conferir antes';
  end if;
  if to_regprocedure('public.ob_alert_marcar_postado(text,jsonb)') is not null then
    raise exception 'alertas_03c: ob_alert_marcar_postado já existe; esta migração não se reaplica';
  end if;
end $guarda$;

-- A1: o único chamador legítimo era o cron 62 (postgres), que saiu na parte 2
revoke all on function public.ob_bounce_guard_since(uuid, timestamptz, numeric, integer) from public, anon, authenticated;
grant execute on function public.ob_bounce_guard_since(uuid, timestamptz, numeric, integer) to service_role;

-- B2
do $patch$
declare
  v_sig    text := 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)';
  v_antes  text := 'bae4211dcd2fdfac5544630e105ccde9';
  v_depois text := '69ebc7560f90ade0469a01cd66c67071';
  v_trocas text[] := array[
    [$de$         || E'\n' || case
              when n.nivel >= 2 then format('Volta para atenção abaixo de %s%%; fecha abaixo de %s%%.',
                                           public.ob_alert_num_texto(n.error - n.banda, null),
                                           public.ob_alert_num_texto(n.warn - n.banda, null))
              else format('O aviso fecha abaixo de %s%%.', public.ob_alert_num_texto(n.warn - n.banda, null))
            end$de$, $para$         || E'\n' || case
              -- conta ("acima de"): a ação fica com taxa > error − banda e o aviso com > warn − banda; na borda
              -- exata, desce e fecha EM esse valor (review B2 da 3.0)
              when n.nivel >= 2 then format(case when n.estrito
                                                 then 'Volta para atenção em %s%% ou menos; fecha em %s%% ou menos.'
                                                 else 'Volta para atenção abaixo de %s%%; fecha abaixo de %s%%.' end,
                                           public.ob_alert_num_texto(n.error - n.banda, null),
                                           public.ob_alert_num_texto(n.warn - n.banda, null))
              else format(case when n.estrito then 'O aviso fecha em %s%% ou menos.'
                               else 'O aviso fecha abaixo de %s%%.' end,
                          public.ob_alert_num_texto(n.warn - n.banda, null))
            end$para$]
  ];
  v_def text;
  v_src text;
  v_n   integer;
  i     integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_03c_review_ajustes: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  for i in 1 .. array_length(v_trocas, 1) loop
    v_n := (length(v_def) - length(replace(v_def, v_trocas[i][1], ''))) / length(v_trocas[i][1]);
    if v_n <> 1 then
      raise exception 'alertas_03c_review_ajustes: âncora % de % aparece % vez(es)', i, v_sig, v_n;
    end if;
    v_def := replace(v_def, v_trocas[i][1], v_trocas[i][2]);
  end loop;
  execute v_def;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_depois then
    raise exception 'alertas_03c_review_ajustes: corpo novo de % com md5 % (esperado %)', v_sig, md5(v_src), v_depois;
  end if;
end $patch$;

-- M2
create function public.ob_alert_marcar_postado(p_source text, p_postadas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $fn$
#variable_conflict use_column
declare
  r       record;
  v_id    bigint;
  v_n     integer := 0;
  v_falhas jsonb := '[]'::jsonb;
begin
  -- Edge v19 (review M2 da 3.0): depois do 2xx do Discord, marca posted_at nas linhas do reconcile v2 que saíram
  -- (transitions_posted da fonte). Casa pela ÚLTIMA linha da fonte, chave e transição ainda sem posted_at e sem
  -- discord_recusou_em — a recusada é a do desfazer. É o registro positivo de "postado" que a régua de volume usa.
  if p_source is null or p_source not in ('engine', 'email') then
    raise exception 'ob_alert_marcar_postado: fonte desconhecida (%)', coalesce(p_source, 'nula') using errcode = '22023';
  end if;
  if p_postadas is null or jsonb_typeof(p_postadas) <> 'array' then
    raise exception 'ob_alert_marcar_postado: esperava uma lista jsonb de {transition, alert_key}' using errcode = '22023';
  end if;
  for r in
    select x.transition, x.alert_key
      from jsonb_to_recordset(p_postadas) as x(transition text, alert_key text)
  loop
    if r.transition is null or r.transition not in ('open', 'escalate', 'recover') then
      v_falhas := v_falhas || jsonb_build_object('alert_key', r.alert_key, 'transition', r.transition,
                                                 'erro', 'transição que não se marca');
      continue;
    end if;
    select l.id into v_id
      from ob_alert_log l
     where l.source = p_source
       and l.alert_key = r.alert_key
       and l.transition = r.transition
       and l.posted_at is null
       and l.discord_recusou_em is null
     order by l.id desc
     limit 1
     for update;
    if not found then
      v_falhas := v_falhas || jsonb_build_object('alert_key', r.alert_key, 'transition', r.transition,
                                                 'erro', 'linha do log não encontrada');
      continue;
    end if;
    update ob_alert_log l set posted_at = now() where l.id = v_id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('marcadas', v_n, 'falhas', v_falhas);
end;
$fn$;
comment on function public.ob_alert_marcar_postado(text, jsonb) is
  'Edge v19: marca ob_alert_log.posted_at nas transições do reconcile v2 que o Discord aceitou (a última linha da fonte, chave e transição sem posted_at e sem discord_recusou_em). Devolve {marcadas, falhas}. Review M2 da tarefa 3.0.';
revoke all on function public.ob_alert_marcar_postado(text, jsonb) from public, anon, authenticated;
grant execute on function public.ob_alert_marcar_postado(text, jsonb) to service_role;

do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_bounce_guard_since(uuid,timestamp with time zone,numeric,integer)', 'c2e3276c31cc775b848db2ea16f77eb6'),
      ('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)', '69ebc7560f90ade0469a01cd66c67071'),
      ('public.ob_alert_marcar_postado(text,jsonb)', '10c5bda6cff582ac016176199ae2b114')
    ) as t(sig, md5_esperado)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.sig)) is distinct from r.md5_esperado then
      raise exception 'alertas_03c: corpo de % não é o esperado', r.sig;
    end if;
    if has_function_privilege('anon', r.sig, 'execute') or has_function_privilege('authenticated', r.sig, 'execute')
       or not has_function_privilege('service_role', r.sig, 'execute') then
      raise exception 'alertas_03c: privilégios de % fora do esperado', r.sig;
    end if;
  end loop;
end $confere$;

notify pgrst, 'reload schema';

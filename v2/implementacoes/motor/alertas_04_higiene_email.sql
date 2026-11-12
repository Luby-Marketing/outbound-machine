-- =============================================================================
-- alertas_04_higiene_email.sql — higiene a cada 10 min: supressão de domínio morto e aviso de reclamação de spam
-- prd-alertas-acionaveis, tarefa 4.0 · Supabase nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- ESPELHO do que está no ar. O banco é a fonte da verdade.
--   trecho 1  migração 'alertas_04_higiene_email' (subtarefas 4.1 e 4.2). O statements[1] dela é ESTE arquivo da
--             linha "-- alertas_04_higiene_email — tarefa 4.0" até a linha "-- ===== FIM DO TRECHO 1 =====" (exclusive),
--             byte a byte, LF. Versão 20261106130338, statements[1] b00abba0774ca350c43a41b7393d0865.
--   trecho 2  migração 'alertas_04b_higiene_regiao_vigia' (ajustes do review da 4.0: A1, M1, M3, B1, B2, B4, B5). O
--             statements[1] dela é ESTE arquivo da linha "-- alertas_04b_higiene_regiao_vigia — ajustes do review" até
--             a linha "-- ===== FIM DO TRECHO 2 =====" (exclusive), byte a byte, LF. Versão 20261106135613,
--             statements[1] 1ddfe2c405702e6734367e2ff262e483. Corpos inteiros de tick, carga e desfazer (guarda por md5
--             do corpo da v1) e patch âncora-aborta no detector ob_email_health_alerts (69ebc756… → 08bcde6d…, com
--             prova reversa: o detector novo menos o trecho do vigia é o antigo, byte a byte).
--   trecho 3  migração 'alertas_04c_eventos_regiao_rapida': a região do envio por subconsulta escalar (o lateral do
--             trecho 2 custava ~10×). Do "-- alertas_04c_eventos_regiao_rapida —" até "-- ===== FIM DO TRECHO 3 =====",
--             byte a byte, LF. Versão 20261106140255, statements[1] 8c5c2f6f3edee8f43d6792f969b77a02. Ensaiada antes:
--             0 regiões diferentes em 1.931 eventos de 120 dias.
--   trecho 4  migração 'alertas_04d_carga_lista_aprovada' (tarefa 4.5, opção A da Karime em 06/11): sobrecarga de 3
--             argumentos ob_email_higiene_carga(p_desde, p_dry_run, p_aprovados text[]) — o corpo da carga de 2
--             argumentos (que fica intacta, a8bffb70…) mais a lista aprovada de domínios mortos por DNS autoritativo,
--             que vira domínio inteiro só onde a regra daria so_endereco:so_regiao_sa. Do "-- alertas_04d_carga_lista_
--             aprovada —" até "-- ===== FIM DO TRECHO 4 =====", byte a byte, LF. Versão 20261106162231, statements[1]
--             cda4223c84ef9911fe2afb55029fba18; prosrc da sobrecarga e0106b0a725083881f26fc8c93fca800.
--   trecho 5  migração 'alertas_04e_limpeza_fixture_e2e' (tarefa 4.6): remove a fixture do E2E da reclamação (ids
--             a1e0a046-…). Do "-- alertas_04e_limpeza_fixture_e2e —" até "-- ===== FIM DO TRECHO 5 =====", byte a byte,
--             LF. Versão 20261106164622, statements[1] 8d29c82e9e981d45182f8b024d55fcc5.
--   Este cabeçalho não foi aplicado.
--   09/11 (tarefa 9.0, K4): ob_email_higiene_tick e as duas ob_email_higiene_carga foram trocadas por patch âncora-aborta
--   em alertas_09_endereco_2o_bounce.sql (b556affc → 8a16d920, a8bffb70 → 14722782, e0106b0a → 94458aa8); os corpos
--   daqui são os de antes, que a 9.0 usa como âncora.
--
-- REVIEW DA 4.0 (trecho 2), em resumo:
--   A1 ob_email_regiao_envio (6 domínios lubysoftware.*/luby.* na sa-east-1, nearsmarter.com na us-east-1, conferidos
--      em list-domains do Resend); ob_email_higiene_eventos_v2 devolve a região do envio; ob_email_excecao_dominio de 4
--      argumentos devolve 'so_regiao_sa' quando nenhum bounce de domínio morto do domínio saiu pela us-east-1 (rotina:
--      90 dias até o fim da leitura; carga: a janela dela). Domínio inteiro só quando a us-east-1 também falhou. A
--      prova por DNS autoritativo não cabe em SQL (o banco não consulta DNS): só a regra de região.
--   M1 grupo 'revisado' em ob_dominios_publicos (rótulo 'revisado_manual'); o desfazer grava o domínio nele na mesma
--      transação.
--   M3 ob_email_higiene_cursor.ultima_rodada_em/ultimo_resultado em toda rodada real; ob_email_higiene_vigia, lido
--      pelo detector da fonte email: 'email_higiene_parada' (sem rodada há 30 min, com o cron ativo) e
--      'email_higiene_disparo' (credencial ausente).
--   B1 service_role sem delete/truncate/references/trigger/maintain nas tabelas novas; B2 anon/authenticated sem
--      truncate/references/trigger/maintain em ob_suppression; B4 índice em ob_alert_log(alert_key); B5
--      pg_advisory_xact_lock(hashtext('ob_email_higiene')) na rodada real e na carga real.
--   A v1 de ob_email_higiene_eventos e a ob_email_excecao_dominio de 3 argumentos ficam no banco, sem uso (sem DROP).
--
-- O QUE O TRECHO 1 PÕE NO AR — tudo INERTE: nenhum cron chama nada daqui, e a rotina recusa rodar de verdade sem
-- o cursor, que só nasce com a carga inicial (4.5, depois do "sim" da Karime).
--   ob_suppression            + origem text, + detalhe jsonb (anuláveis; o CHECK de reason não muda).
--   ob_dominios_publicos      domínios que NUNCA são suprimidos inteiros (RF-13): provedores públicos globais,
--                             regionais e brasileiros, e os domínios da própria Luby. Semeada aqui.
--   ob_email_higiene_cursor   onde a rotina parou (created_at, id) — idempotência. Nasce vazia.
--   ob_email_endereco(texto)              o endereço em minúsculas dentro de um campo "to" (aceita "Nome <a@b>").
--   ob_email_higiene_eventos(...)         email.bounced e email.complained depois de (ts, id), com categoria,
--                                         endereço, domínio e diagnóstico sem e-mail.
--   ob_email_ultima_entrega(doms, desde, ate)  a última email.delivered de cada domínio da lista (uma leitura só).
--   ob_email_excecao_dominio(grupo, ultima_entrega, ref)  a regra do RF-13: por que o domínio NÃO pode ser
--                                         suprimido inteiro (ou nulo). Pura; a mesma para a rotina e a carga.
--   ob_email_reclamacao_texto(pmid, ts)   título e detalhe do aviso de reclamação (sem e-mail de lead).
--   ob_email_higiene_tick(p_dry_run, p_desde, p_ate)  a rotina de 10 min.
--   ob_email_higiene_carga(p_desde, p_dry_run)        a carga inicial (90 dias) e o relatório dela.
--   ob_desfazer_supressao_dominio(dominio)            desfaz só supressão com origem='dominio_morto'.
--
-- REGRAS
--   * Só bounce de categoria invalido_dominio (ob_bounce_categoria, 1.0): expiração do Resend + falha de DNS ou de
--     conexão, sem o 5.4.3xx do Exchange do destinatário.
--   * Suprime o domínio (type='domain', reason='bounce', origem='dominio_morto', detalhe {event_id, ts, diag,
--     categoria, fonte}) na 1ª ocorrência, EXCETO se:
--       - o domínio está em ob_dominios_publicos (grupo luby → 'dominio_luby'; os outros → 'provedor_publico');
--       - houve email.delivered para o domínio nos 30 dias antes do bounce ou depois dele ('entrega_recente').
--     Na exceção grava só o endereço (type='email', origem='dominio_morto_endereco', detalhe com a exceção).
--   * Reclamação (email.complained): grava 'spam_complaint:<event_id>' em ob_alert_log (fired, error, source
--     'ob_email_higiene'), com campanha, caixa e a taxa de reclamação da conta em 7 dias. A pessoa já é suprimida
--     pelo webhook (ob_stop_on_complaint); isso não muda.
--   * Com evento de reclamação novo, chama a edge com {mode:'event'} por pg_net (transacional: só sai no commit).
--     Falha ao ler o segredo ('secret_lookup_failed', transitório) ≠ segredo ausente ('secret_ausente', config);
--     as duas e a falha do net.http_post ficam no retorno e num raise warning — a varredura de 15 min (cron 38)
--     posta o que ficou pendente.
--   * Lê até now() - 1 min (margem para transação do webhook ainda não commitada) e no máximo 2.000 eventos.
--   * Ensaio (p_dry_run=true) não grava nada nem move o cursor. Só o ensaio aceita p_desde (sem cursor).
--   * LGPD: nada devolvido ou gravado tem endereço de lead, exceto o próprio value da supressão por endereço.
--
-- ROLLBACK (gesto da Karime no SQL Editor; o apply_migration recusa DROP): enquanto nenhum cron chama a rotina,
-- nada daqui age. Para remover: drop function das 9 funções; drop table ob_email_higiene_cursor,
-- ob_dominios_publicos; alter table ob_suppression drop column origem, drop column detalhe (só antes da carga: depois
-- dela, desfazer as supressões primeiro, por ob_desfazer_supressao_dominio).
-- =============================================================================

-- ===== TRECHO 1 (migração alertas_04_higiene_email) =====
-- alertas_04_higiene_email — tarefa 4.0 de prd-alertas-acionaveis (subtarefas 4.1 e 4.2).
-- Colunas anuláveis em ob_suppression, duas tabelas novas e as funções da higiene. Nada é agendado aqui e a rotina
-- não roda de verdade sem o cursor (que nasce na carga, com o "sim" da Karime). Nenhuma linha real é gravada além
-- da semente de ob_dominios_publicos.

-- ob_suppression é lida pelo ob_tick a cada 2 min: o ALTER não pode ficar na fila do lock segurando os ticks.
set local lock_timeout = '5s';

do $guarda$
begin
  -- a regra de domínio morto é a da 1.0 depois do review (5.4.3xx fora)
  if md5((select prosrc from pg_proc where oid = 'public.ob_bounce_categoria(text,text,text)'::regprocedure))
       <> '0b00db0a56c8a528cb9c69caf87857cb' then
    raise exception 'alertas_04: ob_bounce_categoria mudou desde a 1.0 (0b00db0a…); conferir antes de aplicar';
  end if;
  -- a faixa de disparo único já aceita spam_complaint: com 7 dias de idade (2.0, review B8)
  if md5((select prosrc from pg_proc where oid = 'public.ob_alert_oneshot_claim(integer,interval)'::regprocedure))
       <> 'f86af2ae772bc7d1ec98b78195b50199' then
    raise exception 'alertas_04: ob_alert_oneshot_claim mudou desde a 2.0 (f86af2ae…); conferir antes de aplicar';
  end if;
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'ob_suppression' and column_name in ('origem', 'detalhe')) then
    raise exception 'alertas_04: ob_suppression já tem origem/detalhe; conferir antes de aplicar';
  end if;
end
$guarda$;

-- ── 4.1 tabelas ──────────────────────────────────────────────────────────────
alter table public.ob_suppression
  add column origem  text,
  add column detalhe jsonb;
comment on column public.ob_suppression.origem is
  'Quem gravou a supressão, quando não é o webhook: dominio_morto (domínio inteiro, pela higiene) ou dominio_morto_endereco (só o endereço, por exceção do RF-13). Nulo nas linhas antigas. prd-alertas-acionaveis 4.0.';
comment on column public.ob_suppression.detalhe is
  'O que causou a supressão: event_id do bounce, ts, diagnóstico sem e-mail, categoria, fonte (higiene|carga) e, na supressão por endereço, a exceção. prd-alertas-acionaveis 4.0.';

create table public.ob_dominios_publicos (
  dominio   text primary key,
  grupo     text not null,
  criado_em timestamptz not null default now(),
  constraint ob_dominios_publicos_dominio_check check (dominio = lower(btrim(dominio)) and dominio ~ '^[a-z0-9-]+(\.[a-z0-9-]+)+$'),
  constraint ob_dominios_publicos_grupo_check check (grupo in ('global', 'regional', 'brasil', 'luby'))
);
comment on table public.ob_dominios_publicos is
  'Domínios que a higiene nunca suprime inteiros (RF-13): provedores públicos de e-mail (global, regional, brasil) e os domínios da Luby (luby). Neles, um bounce de domínio morto suprime só o endereço. prd-alertas-acionaveis 4.0.';
alter table public.ob_dominios_publicos enable row level security;
revoke all on table public.ob_dominios_publicos from public, anon, authenticated;
grant select, insert, update on table public.ob_dominios_publicos to service_role;

insert into public.ob_dominios_publicos (dominio, grupo) values
  -- globais
  ('gmail.com', 'global'), ('googlemail.com', 'global'),
  ('outlook.com', 'global'), ('hotmail.com', 'global'), ('live.com', 'global'), ('msn.com', 'global'),
  ('passport.com', 'global'), ('windowslive.com', 'global'),
  ('yahoo.com', 'global'), ('ymail.com', 'global'), ('rocketmail.com', 'global'),
  ('icloud.com', 'global'), ('me.com', 'global'), ('mac.com', 'global'),
  ('aol.com', 'global'), ('aim.com', 'global'),
  ('proton.me', 'global'), ('protonmail.com', 'global'), ('protonmail.ch', 'global'), ('pm.me', 'global'),
  ('gmx.com', 'global'), ('gmx.net', 'global'), ('mail.com', 'global'), ('email.com', 'global'),
  ('zoho.com', 'global'), ('zohomail.com', 'global'), ('yandex.com', 'global'), ('yandex.ru', 'global'),
  ('mail.ru', 'global'), ('tutanota.com', 'global'), ('tuta.io', 'global'), ('fastmail.com', 'global'),
  ('fastmail.fm', 'global'), ('hey.com', 'global'), ('hushmail.com', 'global'), ('mailfence.com', 'global'),
  ('inbox.com', 'global'), ('qq.com', 'global'), ('163.com', 'global'), ('126.com', 'global'),
  ('sina.com', 'global'), ('naver.com', 'global'), ('daum.net', 'global'),
  -- regionais (provedores de acesso e versões nacionais dos grandes)
  ('comcast.net', 'regional'), ('verizon.net', 'regional'), ('att.net', 'regional'), ('sbcglobal.net', 'regional'),
  ('bellsouth.net', 'regional'), ('cox.net', 'regional'), ('charter.net', 'regional'), ('earthlink.net', 'regional'),
  ('optonline.net', 'regional'), ('frontier.com', 'regional'), ('juno.com', 'regional'), ('netzero.net', 'regional'),
  ('roadrunner.com', 'regional'), ('rr.com', 'regional'), ('windstream.net', 'regional'),
  ('centurylink.net', 'regional'), ('q.com', 'regional'),
  ('hotmail.co.uk', 'regional'), ('hotmail.fr', 'regional'), ('hotmail.es', 'regional'), ('hotmail.it', 'regional'),
  ('hotmail.de', 'regional'), ('hotmail.com.ar', 'regional'), ('hotmail.com.mx', 'regional'),
  ('outlook.es', 'regional'), ('outlook.fr', 'regional'), ('outlook.de', 'regional'), ('outlook.pt', 'regional'),
  ('live.co.uk', 'regional'), ('live.fr', 'regional'), ('live.com.mx', 'regional'), ('live.com.pt', 'regional'),
  ('yahoo.co.uk', 'regional'), ('yahoo.fr', 'regional'), ('yahoo.es', 'regional'), ('yahoo.de', 'regional'),
  ('yahoo.it', 'regional'), ('yahoo.ca', 'regional'), ('yahoo.com.mx', 'regional'), ('yahoo.com.ar', 'regional'),
  ('web.de', 'regional'), ('gmx.de', 'regional'), ('t-online.de', 'regional'), ('orange.fr', 'regional'),
  ('wanadoo.fr', 'regional'), ('free.fr', 'regional'), ('laposte.net', 'regional'), ('sfr.fr', 'regional'),
  ('libero.it', 'regional'), ('virgilio.it', 'regional'), ('btinternet.com', 'regional'), ('sky.com', 'regional'),
  ('virginmedia.com', 'regional'), ('ntlworld.com', 'regional'), ('shaw.ca', 'regional'), ('rogers.com', 'regional'),
  ('sympatico.ca', 'regional'), ('bigpond.com', 'regional'), ('optusnet.com.au', 'regional'),
  ('terra.com', 'regional'), ('prodigy.net.mx', 'regional'), ('sapo.pt', 'regional'),
  -- brasileiros
  ('uol.com.br', 'brasil'), ('bol.com.br', 'brasil'), ('terra.com.br', 'brasil'), ('ig.com.br', 'brasil'),
  ('globo.com', 'brasil'), ('globomail.com', 'brasil'), ('r7.com', 'brasil'), ('oi.com.br', 'brasil'),
  ('zipmail.com.br', 'brasil'), ('hotmail.com.br', 'brasil'), ('outlook.com.br', 'brasil'), ('live.com.br', 'brasil'),
  ('yahoo.com.br', 'brasil'), ('ibest.com.br', 'brasil'), ('click21.com.br', 'brasil'), ('superig.com.br', 'brasil'),
  ('pop.com.br', 'brasil'), ('itelefonica.com.br', 'brasil'), ('brturbo.com.br', 'brasil'),
  ('veloxmail.com.br', 'brasil'), ('gmail.com.br', 'brasil'), ('icloud.com.br', 'brasil'),
  -- da Luby (caixas de envio e o domínio da empresa)
  ('luby.com.br', 'luby'), ('luby.co', 'luby'), ('lubysoftware.com', 'luby'), ('lubysoftware.com.br', 'luby'),
  ('lubysoftware.co', 'luby'), ('lubysoftware.tech', 'luby'), ('nearsmarter.com', 'luby');

create table public.ob_email_higiene_cursor (
  nome              text primary key,
  ultimo_created_at timestamptz not null,
  ultimo_id         uuid not null,
  atualizado_em     timestamptz not null default now(),
  constraint ob_email_higiene_cursor_nome_check check (nome <> '')
);
comment on table public.ob_email_higiene_cursor is
  'Onde ob_email_higiene_tick parou: o último evento lido, por (created_at, id). Nasce vazia; a carga inicial (ob_email_higiene_carga em modo real) cria a linha "principal" no instante da carga. prd-alertas-acionaveis 4.0.';
alter table public.ob_email_higiene_cursor enable row level security;
revoke all on table public.ob_email_higiene_cursor from public, anon, authenticated;
grant select, insert, update on table public.ob_email_higiene_cursor to service_role;

-- ── 4.2 funções ──────────────────────────────────────────────────────────────
create function public.ob_email_endereco(p_texto text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- O primeiro endereço dentro de um campo "to" ("a@b.com", "Nome <a@b.com>", '["a@b.com"]'), em minúsculas,
  -- sem ponto final. Nulo se não houver. O domínio é split_part(…, '@', 2), como em ob_is_suppressed.
  select nullif(rtrim(lower(substring(coalesce(p_texto, '') from '([^@<>\s"'',;\[\]()]+@[^@<>\s"'',;\[\]()]+)')), '.'), '')
$fn$;
comment on function public.ob_email_endereco(text) is
  'Primeiro endereço de e-mail dentro de um texto (campo to do Resend), em minúsculas. prd-alertas-acionaveis 4.0.';

create function public.ob_email_higiene_eventos(p_apos_ts timestamptz, p_apos_id uuid, p_ate timestamptz,
                                                p_limite integer default 2000)
returns table (event_id uuid, ts timestamptz, tipo text, categoria text, endereco text, dominio text, diag text,
               provider_message_id text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
begin
  -- email.bounced e email.complained com (created_at, id) depois de (p_apos_ts, p_apos_id) e created_at antes de
  -- p_ate, em ordem, no máximo p_limite. Mesmo empate de created_at não perde evento: o id desempata.
  -- diag: o diagnóstico do bounce com os endereços trocados por <email> (a mesma troca de ob_bounce_categoria).
  if p_apos_ts is null or p_ate is null then
    raise exception 'ob_email_higiene_eventos: p_apos_ts e p_ate são obrigatórios' using errcode = 'invalid_parameter_value';
  end if;
  return query
  select e.id,
         e.created_at,
         case e.event_type when 'email.bounced' then 'bounce' else 'reclamacao' end,
         case when e.event_type = 'email.bounced'
              then public.ob_bounce_categoria(b.bb ->> 'type', b.bb ->> 'subType', b.diag) end,
         x.endereco,
         nullif(split_part(x.endereco, '@', 2), ''),
         nullif(left(regexp_replace(coalesce(b.diag, ''), '[^\s<>"''()\[\];:,=]+@[A-Za-z0-9.-]+', '<email>', 'g'), 300), ''),
         e.provider_message_id
    from public.email_events e
   cross join lateral (
         select public.ob_email_endereco(coalesce(nullif(e.email_to, ''), e.payload #>> '{data,to,0}', e.payload #>> '{to,0}',
                                                  e.payload #>> '{data,to}', e.payload ->> 'to')) as endereco) x
   cross join lateral (
         select j.bb,
                case jsonb_typeof(j.bb -> 'diagnosticCode')
                  when 'array'  then (select string_agg(v, ' ') from jsonb_array_elements_text(j.bb -> 'diagnosticCode') v)
                  when 'string' then j.bb ->> 'diagnosticCode'
                end as diag
           from (select coalesce(nullif(e.payload #> '{data,bounce}', 'null'::jsonb), e.payload -> 'bounce') as bb) j
         ) b
   where e.event_type in ('email.bounced', 'email.complained')
     and e.created_at >= p_apos_ts
     and e.created_at <  p_ate
     and (e.created_at, e.id) > (p_apos_ts, coalesce(p_apos_id, '00000000-0000-0000-0000-000000000000'::uuid))
   order by e.created_at, e.id
   limit greatest(coalesce(p_limite, 2000), 1);
end
$fn$;
comment on function public.ob_email_higiene_eventos(timestamptz, uuid, timestamptz, integer) is
  'email.bounced/email.complained depois de (p_apos_ts, p_apos_id) e antes de p_ate, com categoria, endereço, domínio e diagnóstico sem e-mail. prd-alertas-acionaveis 4.0.';

create function public.ob_email_ultima_entrega(p_dominios text[], p_desde timestamptz, p_ate timestamptz)
returns table (dominio text, ultima timestamptz)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
begin
  -- A última email.delivered em [p_desde, p_ate) de cada domínio de p_dominios (domínio fora da lista ou sem
  -- entrega não aparece). Uma leitura só da faixa, para a rotina não varrer as entregas uma vez por bounce.
  if coalesce(cardinality(p_dominios), 0) = 0 then
    return;  -- nenhum domínio para conferir (a rodada não teve bounce de domínio morto)
  end if;
  if p_desde is null or p_ate is null then
    raise exception 'ob_email_ultima_entrega: p_desde e p_ate são obrigatórios' using errcode = 'invalid_parameter_value';
  end if;
  return query
  select x.dominio, max(x.created_at)
    from (select split_part(public.ob_email_endereco(e.email_to), '@', 2) as dominio, e.created_at
            from public.email_events e
           where e.event_type = 'email.delivered'
             and e.created_at >= p_desde
             and e.created_at <  p_ate) x
   where x.dominio = any (p_dominios)
   group by x.dominio;
end
$fn$;
comment on function public.ob_email_ultima_entrega(text[], timestamptz, timestamptz) is
  'Última email.delivered em [p_desde, p_ate) de cada domínio da lista. prd-alertas-acionaveis 4.0.';

create function public.ob_email_excecao_dominio(p_grupo text, p_ultima_entrega timestamptz, p_ref timestamptz)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- A regra do RF-13: por que um domínio morto NÃO pode ser suprimido inteiro, ou nulo se pode.
  --   p_grupo           o grupo do domínio em ob_dominios_publicos (nulo se não está lá);
  --   p_ultima_entrega  a última email.delivered para o domínio (até o fim da leitura);
  --   p_ref             o bounce de domínio morto que está sendo decidido.
  -- dominio_luby (grupo luby) · provedor_publico (os outros grupos) · entrega_recente (entregue nos 30 dias antes
  -- do bounce ou depois dele) · nulo.
  select case
           when p_grupo = 'luby' then 'dominio_luby'
           when p_grupo is not null then 'provedor_publico'
           when p_ultima_entrega >= p_ref - interval '30 days' then 'entrega_recente'
         end
$fn$;
comment on function public.ob_email_excecao_dominio(text, timestamptz, timestamptz) is
  'Exceção do RF-13 para um domínio morto: dominio_luby, provedor_publico, entrega_recente (entregue nos 30 dias antes do bounce ou depois) ou nulo. prd-alertas-acionaveis 4.0.';

create function public.ob_email_reclamacao_texto(p_provider_message_id text, p_ts timestamptz)
returns table (title text, detail text, campanha text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
declare
  v_camp  text;
  v_caixa text;
  v_rec   integer;
  v_env   integer;
begin
  -- Texto do aviso 🔴 de reclamação de spam (RF-27). Sem e-mail nem nome de lead; a caixa é da Luby (decisão K2).
  -- Taxa da conta em 7 dias: email.complained / email.sent em (p_ts - 7 dias, p_ts].
  select c.name, s.from_email into v_camp, v_caixa
    from public.email_outbox o
    left join public.ob_enrollments en on en.id = o.ob_enrollment_id
    left join public.ob_campaigns   c  on c.id = en.campaign_id
    left join public.email_senders  s  on s.id = o.sender_id
   where o.resend_email_id = p_provider_message_id
   limit 1;
  select count(*) into v_rec from public.email_events e
   where e.event_type = 'email.complained' and e.created_at > p_ts - interval '7 days' and e.created_at <= p_ts;
  select count(*) into v_env from public.email_events e
   where e.event_type = 'email.sent' and e.created_at > p_ts - interval '7 days' and e.created_at <= p_ts;

  title := 'Reclamação de spam — ' || coalesce(v_camp, 'e-mail fora das campanhas do motor');
  campanha := v_camp;
  detail := concat_ws(E'\n',
    case when v_camp is not null
         then format('Uma pessoa marcou como spam um e-mail da campanha %s%s.', v_camp,
                     case when v_caixa is not null then ', enviado pela caixa ' || v_caixa else '' end)
         else 'Uma pessoa marcou como spam um e-mail que não saiu de uma campanha do motor.' end,
    format('Reclamações da conta nos últimos 7 dias: %s de %s envios (%s%%). O Google tolera no máximo 0,3%%.',
           public.ob_alert_num_texto(v_rec, 0), public.ob_alert_num_texto(v_env, 0),
           case when v_env > 0 then public.ob_alert_num_texto(100.0 * v_rec / v_env, 3) else '—' end),
    case when v_camp is not null
         then 'A pessoa já foi tirada da lista: não recebe mais e-mail de nenhuma campanha.'
         else 'Conferir de onde esse e-mail saiu.' end,
    'O que fazer: rever o texto e a lista dessa campanha. Se vierem outras reclamações, pausar a campanha.');
  return next;
end
$fn$;
comment on function public.ob_email_reclamacao_texto(text, timestamptz) is
  'Título e detalhe do aviso de reclamação de spam: campanha, caixa de envio e taxa de reclamação da conta em 7 dias. Sem e-mail de lead. prd-alertas-acionaveis 4.0.';

create function public.ob_email_higiene_tick(p_dry_run boolean default true, p_desde timestamptz default null,
                                             p_ate timestamptz default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  c_cursor  constant text     := 'principal';
  c_margem  constant interval := interval '1 minute';
  c_limite  constant integer  := 2000;
  v_dry     boolean := coalesce(p_dry_run, true);
  v_ate     timestamptz;
  v_de_ts   timestamptz;
  v_de_id   uuid;
  r         record;
  t         record;
  v_exc     text;
  v_grupo   text;
  v_n       integer;
  v_evs     jsonb;
  v_entregas jsonb;
  v_doms    text[] := '{}';
  v_ends    text[] := '{}';
  v_lista   jsonb := '[]'::jsonb;
  v_exc_n   jsonb := '{}'::jsonb;
  v_ev      integer := 0;
  v_dom     integer := 0;
  v_dom_ja  integer := 0;
  v_end     integer := 0;
  v_end_ja  integer := 0;
  v_sem     integer := 0;
  v_outros  integer := 0;
  v_rec     integer := 0;
  v_rec_ja  integer := 0;
  v_ult_ts  timestamptz;
  v_ult_id  uuid;
  v_secret  text;
  v_disparo jsonb := null;
begin
  -- A rotina de 10 min (RF-11..15, RF-27). Ver o cabeçalho de motor/alertas_04_higiene_email.sql.
  -- p_dry_run: true (padrão) = só conta e lista, não grava, não move o cursor, não chama a edge.
  -- p_desde:   só no ensaio — lê a partir daqui em vez do cursor (o ensaio das últimas 24 h, 4.3).
  -- p_ate:     fim da leitura (padrão e máximo: now() - 1 min, margem para o webhook ainda não commitado).
  if p_ate is not null and p_ate > now() - c_margem then
    raise exception 'ob_email_higiene_tick: p_ate (%) tem de ser até now() - 1 min', p_ate using errcode = 'invalid_parameter_value';
  end if;
  v_ate := coalesce(p_ate, now() - c_margem);

  if p_desde is not null then
    if not v_dry then
      raise exception 'ob_email_higiene_tick: p_desde só vale no ensaio (p_dry_run=true); a rodada real lê do cursor'
        using errcode = 'invalid_parameter_value';
    end if;
    v_de_ts := p_desde;
    v_de_id := '00000000-0000-0000-0000-000000000000';
  elsif v_dry then
    select c.ultimo_created_at, c.ultimo_id into v_de_ts, v_de_id from ob_email_higiene_cursor c where c.nome = c_cursor;
  else
    -- uma rodada por vez: a segunda simultânea não espera nem repete, só sai
    select c.ultimo_created_at, c.ultimo_id into v_de_ts, v_de_id
      from ob_email_higiene_cursor c where c.nome = c_cursor for update skip locked;
    if not found and exists (select 1 from ob_email_higiene_cursor c where c.nome = c_cursor) then
      return jsonb_build_object('ok', true, 'dry_run', false, 'pulado', 'outra rodada em andamento');
    end if;
  end if;
  if v_de_ts is null then
    raise exception 'ob_email_higiene_tick: cursor "%" não iniciado — ele nasce com a carga inicial (ob_email_higiene_carga em modo real); para ensaiar sem ele, passar p_desde', c_cursor
      using errcode = 'object_not_in_prerequisite_state';
  end if;

  -- Os eventos da rodada, lidos uma vez; e a última entrega de cada domínio morto deles, numa leitura só das
  -- entregas desde 30 dias antes do bounce mais antigo.
  select coalesce(jsonb_agg(to_jsonb(e) order by e.ts, e.event_id), '[]'::jsonb) into v_evs
    from public.ob_email_higiene_eventos(v_de_ts, v_de_id, v_ate, c_limite) e;
  select coalesce(jsonb_object_agg(u.dominio, u.ultima), '{}'::jsonb) into v_entregas
    from public.ob_email_ultima_entrega(
           array(select distinct x ->> 'dominio' from jsonb_array_elements(v_evs) x
                  where x ->> 'categoria' = 'invalido_dominio' and x ->> 'dominio' is not null),
           (select min((x ->> 'ts')::timestamptz) from jsonb_array_elements(v_evs) x
             where x ->> 'categoria' = 'invalido_dominio') - interval '30 days',
           v_ate) u;

  for r in select (a.x ->> 'event_id')::uuid as event_id, (a.x ->> 'ts')::timestamptz as ts, a.x ->> 'tipo' as tipo,
                  a.x ->> 'categoria' as categoria, a.x ->> 'endereco' as endereco, a.x ->> 'dominio' as dominio,
                  a.x ->> 'diag' as diag, a.x ->> 'provider_message_id' as provider_message_id
             from jsonb_array_elements(v_evs) with ordinality a(x, n)
            order by a.n loop
    v_ev := v_ev + 1;
    v_ult_ts := r.ts;
    v_ult_id := r.event_id;

    if r.tipo = 'bounce' then
      if r.categoria is distinct from 'invalido_dominio' then
        v_outros := v_outros + 1;
        continue;
      end if;
      if r.dominio is null then
        v_sem := v_sem + 1;
        v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'acao', 'sem_dominio');
        continue;
      end if;
      if r.dominio = any (v_doms)
         or exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = r.dominio) then
        v_dom_ja := v_dom_ja + 1;
        v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'dominio_ja_suprimido');
        continue;
      end if;
      v_grupo := (select p.grupo from ob_dominios_publicos p where p.dominio = r.dominio);
      v_exc := public.ob_email_excecao_dominio(v_grupo, (v_entregas ->> r.dominio)::timestamptz, r.ts);
      if v_exc is null then
        if not v_dry then
          insert into ob_suppression (type, value, reason, origem, detalhe)
          values ('domain', r.dominio, 'bounce', 'dominio_morto',
                  jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'diag', r.diag, 'categoria', r.categoria,
                                     'fonte', 'higiene'))
          on conflict (type, value) do nothing;
          get diagnostics v_n = row_count;
        else
          v_n := 1;
        end if;
        v_doms := array_append(v_doms, r.dominio);
        if v_n = 1 then
          v_dom := v_dom + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'dominio', r.dominio, 'acao', 'suprimir_dominio');
        else
          v_dom_ja := v_dom_ja + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'dominio_ja_suprimido');
        end if;
      else
        v_exc_n := jsonb_set(v_exc_n, array[v_exc], to_jsonb(coalesce((v_exc_n ->> v_exc)::int, 0) + 1));
        if r.endereco = any (v_ends)
           or exists (select 1 from ob_suppression s where s.type = 'email' and s.value = r.endereco) then
          v_end_ja := v_end_ja + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'endereco_ja_suprimido', 'excecao', v_exc);
          continue;
        end if;
        if not v_dry then
          insert into ob_suppression (type, value, reason, origem, detalhe)
          values ('email', r.endereco, 'bounce', 'dominio_morto_endereco',
                  jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'diag', r.diag, 'categoria', r.categoria,
                                     'dominio', r.dominio, 'excecao', v_exc, 'fonte', 'higiene'))
          on conflict (type, value) do nothing;
          get diagnostics v_n = row_count;
        else
          v_n := 1;
        end if;
        v_ends := array_append(v_ends, r.endereco);
        if v_n = 1 then
          v_end := v_end + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'dominio', r.dominio, 'acao', 'suprimir_endereco', 'excecao', v_exc);
        else
          v_end_ja := v_end_ja + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'endereco_ja_suprimido', 'excecao', v_exc);
        end if;
      end if;

    else  -- reclamação
      if exists (select 1 from ob_alert_log l where l.alert_key = 'spam_complaint:' || r.event_id::text) then
        v_rec_ja := v_rec_ja + 1;
        continue;
      end if;
      select * into t from public.ob_email_reclamacao_texto(r.provider_message_id, r.ts);
      if not v_dry then
        insert into ob_alert_log (transition, alert_key, severity, title, detail, source)
        values ('fired', 'spam_complaint:' || r.event_id::text, 'error', t.title, t.detail, 'ob_email_higiene');
      end if;
      v_rec := v_rec + 1;
      v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'acao', 'reclamacao',
                                               'campanha', coalesce(t.campanha, '(fora do motor)'));
    end if;
  end loop;

  if not v_dry and v_ult_ts is not null then
    update ob_email_higiene_cursor c
       set ultimo_created_at = v_ult_ts, ultimo_id = v_ult_id, atualizado_em = now()
     where c.nome = c_cursor;
  end if;

  -- Disparo imediato do aviso de reclamação. Falhar aqui não desfaz nada: o evento fica pendente em ob_alert_log e
  -- a varredura de 15 min (cron 38) entrega. Cada falha tem nome próprio no retorno e um raise warning.
  if not v_dry and v_rec > 0 then
    begin
      select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'LI_PUSH_SECRET' limit 1;
    exception when others then
      v_disparo := jsonb_build_object('status', 'secret_lookup_failed', 'transitorio', true, 'sqlstate', sqlstate, 'erro', left(sqlerrm, 200));
      raise warning 'ob_email_higiene_tick: falha ao LER o segredo LI_PUSH_SECRET no Vault (% %) — transitório; % reclamação(ões) ficam para a varredura de 15 min',
        sqlstate, left(sqlerrm, 200), v_rec;
    end;
    if v_disparo is null and v_secret is null then
      v_disparo := jsonb_build_object('status', 'secret_ausente', 'transitorio', false);
      raise warning 'ob_email_higiene_tick: segredo LI_PUSH_SECRET ausente no Vault — configuração; % reclamação(ões) ficam para a varredura de 15 min', v_rec;
    elsif v_disparo is null then
      begin
        perform net.http_post(
          'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-engine-alert',
          jsonb_build_object('mode', 'event'),
          '{}'::jsonb,
          jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
          10000);
        v_disparo := jsonb_build_object('status', 'enfileirado');
      exception when others then
        v_disparo := jsonb_build_object('status', 'http_post_falhou', 'transitorio', true, 'sqlstate', sqlstate, 'erro', left(sqlerrm, 200));
        raise warning 'ob_email_higiene_tick: net.http_post para a edge falhou (% %); % reclamação(ões) ficam para a varredura de 15 min',
          sqlstate, left(sqlerrm, 200), v_rec;
      end;
    end if;
  end if;

  return jsonb_build_object(
    'ok', true,
    'dry_run', v_dry,
    'de', v_de_ts, 'ate', v_ate,
    'eventos', v_ev,
    'dominios', v_dom,
    'dominios_ja_suprimidos', v_dom_ja,
    'enderecos', v_end,
    'enderecos_ja_suprimidos', v_end_ja,
    'excecoes', v_exc_n,
    'sem_dominio', v_sem,
    'outros_bounces', v_outros,
    'reclamacoes', v_rec,
    'reclamacoes_ja_registradas', v_rec_ja,
    'restante', v_ev >= c_limite,
    'cursor', case when v_ult_ts is null then null
                   else jsonb_build_object('created_at', v_ult_ts, 'id', v_ult_id, 'movido', not v_dry) end,
    'disparo', v_disparo,
    'lista', v_lista);
end
$fn$;
comment on function public.ob_email_higiene_tick(boolean, timestamptz, timestamptz) is
  'Higiene de 10 min: suprime domínio morto (com as exceções do RF-13) e registra reclamação de spam como disparo único. Ensaio por padrão. prd-alertas-acionaveis 4.0.';

create function public.ob_email_higiene_carga(p_desde timestamptz, p_dry_run boolean default true)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_dry   boolean := coalesce(p_dry_run, true);
  v_ate   timestamptz := now() - interval '1 minute';
  v_doms  jsonb;
  v_dom   integer := 0;
  v_end   integer := 0;
  v_cur   integer := 0;
begin
  -- Carga inicial (RF-15): os domínios mortos de [p_desde, now() - 1 min), um por linha, com a decisão e o que ela
  -- afeta. Decide pelo ÚLTIMO bounce de domínio morto de cada domínio, com a regra da rotina: exceção se o domínio
  -- está em ob_dominios_publicos ou teve entrega nos 30 dias antes desse bounce ou depois dele.
  -- Ensaio (padrão): só o relatório. Modo real: grava as supressões (fonte 'carga') e cria o cursor da rotina no
  -- fim da janela — a rotina continua exatamente de onde a carga parou.
  if p_desde is null or p_desde >= v_ate or p_desde < now() - interval '180 days' then
    raise exception 'ob_email_higiene_carga: p_desde (%) tem de estar entre 180 dias atrás e agora', p_desde
      using errcode = 'invalid_parameter_value';
  end if;

  with ev as materialized (
    select * from public.ob_email_higiene_eventos(p_desde, null, v_ate, 1000000) e
     where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.dominio is not null
  ), dom as (
    select ev.dominio,
           count(*)::int                                                   as bounces,
           count(distinct ev.endereco)::int                                as enderecos,
           min(ev.ts)                                                      as primeiro,
           max(ev.ts)                                                      as ultimo,
           (array_agg(ev.event_id order by ev.ts desc, ev.event_id desc))[1] as ultimo_event_id,
           (array_agg(ev.diag order by ev.ts desc, ev.event_id desc))[1]     as ultimo_diag,
           case when bool_and(ev.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|could not find a mail server)') then 'dns'
                when bool_or(ev.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|could not find a mail server)') then 'dns_e_conexao'
                else 'conexao' end                                         as falha,
           array_agg(distinct ev.endereco)                                 as ends
      from ev group by ev.dominio
  ), ent as materialized (
    select split_part(public.ob_email_endereco(e.email_to), '@', 2) as dominio, e.created_at
      from email_events e
     where e.event_type = 'email.delivered'
       and e.created_at >= p_desde - interval '30 days'
       and e.created_at <  v_ate
       and split_part(public.ob_email_endereco(e.email_to), '@', 2) in (select dom.dominio from dom)
  ), decid as (
    select d.*,
           (select max(x.created_at) from ent x where x.dominio = d.dominio and x.created_at < d.ultimo)  as ultima_entrega_antes,
           (select count(*)::int from ent x where x.dominio = d.dominio and x.created_at > d.ultimo)        as entregas_depois,
           (select count(*)::int from ent x where x.dominio = d.dominio and x.created_at >= d.ultimo - interval '30 days') as entregas_janela_regra,
           (select max(x.created_at) from ent x where x.dominio = d.dominio)                                as ultima_entrega,
           (select p.grupo from ob_dominios_publicos p where p.dominio = d.dominio)                         as grupo,
           (select s.origem from ob_suppression s where s.type = 'domain' and s.value = d.dominio)          as ja_origem,
           exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = d.dominio)          as ja_suprimido
      from dom d
  ), mat as (
    select split_part(lower(btrim(l.email)), '@', 2) as dominio, c.name as campanha, c.status as campanha_status,
           count(*)::int as n
      from ob_leads l
      join ob_enrollments en on en.lead_id = l.id and en.status in ('active', 'waiting', 'paused_sender')
      join ob_campaigns c on c.id = en.campaign_id
     where l.email is not null
       and split_part(lower(btrim(l.email)), '@', 2) in (select dom.dominio from dom)
     group by 1, 2, 3
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'dominio', x.dominio,
           'decisao', x.decisao,
           'bounces', x.bounces,
           'enderecos', x.enderecos,
           'primeiro_bounce', x.primeiro,
           'ultimo_bounce', x.ultimo,
           'ultimo_event_id', x.ultimo_event_id,
           'ultimo_diag', x.ultimo_diag,
           'falha', x.falha,
           'ultima_entrega_antes', x.ultima_entrega_antes,
           'entregas_depois', x.entregas_depois,
           'entregas_30d_antes_ou_depois', x.entregas_janela_regra,
           'grupo_publico', x.grupo,
           'ja_suprimido_origem', x.ja_origem,
           'matriculas_vivas', (select coalesce(sum(m.n), 0) from mat m where m.dominio = x.dominio),
           'matriculas_por_campanha', (select coalesce(jsonb_agg(jsonb_build_object('campanha', m.campanha, 'status', m.campanha_status, 'n', m.n) order by m.n desc, m.campanha), '[]'::jsonb)
                                         from mat m where m.dominio = x.dominio),
           'ends', to_jsonb(x.ends)) order by x.decisao, x.bounces desc, x.dominio), '[]'::jsonb)
    into v_doms
    from (select decid.*,
                 case when decid.ja_suprimido then 'ja_suprimido'
                      else coalesce('so_endereco:' || public.ob_email_excecao_dominio(decid.grupo, decid.ultima_entrega, decid.ultimo),
                                    'suprimir_dominio') end as decisao
            from decid) x;

  if not v_dry then
    insert into ob_suppression (type, value, reason, origem, detalhe)
    select 'domain', d ->> 'dominio', 'bounce', 'dominio_morto',
           jsonb_build_object('event_id', d ->> 'ultimo_event_id', 'ts', d ->> 'ultimo_bounce', 'diag', d ->> 'ultimo_diag',
                              'categoria', 'invalido_dominio', 'fonte', 'carga', 'bounces', (d ->> 'bounces')::int,
                              'primeiro', d ->> 'primeiro_bounce')
      from jsonb_array_elements(v_doms) d
     where d ->> 'decisao' = 'suprimir_dominio'
    on conflict (type, value) do nothing;
    get diagnostics v_dom = row_count;

    insert into ob_suppression (type, value, reason, origem, detalhe)
    select 'email', a.endereco, 'bounce', 'dominio_morto_endereco',
           jsonb_build_object('event_id', d ->> 'ultimo_event_id', 'ts', d ->> 'ultimo_bounce', 'categoria', 'invalido_dominio',
                              'dominio', d ->> 'dominio', 'excecao', split_part(d ->> 'decisao', ':', 2), 'fonte', 'carga')
      from jsonb_array_elements(v_doms) d
     cross join lateral jsonb_array_elements_text(d -> 'ends') a(endereco)
     where d ->> 'decisao' like 'so_endereco:%'
    on conflict (type, value) do nothing;
    get diagnostics v_end = row_count;

    insert into ob_email_higiene_cursor (nome, ultimo_created_at, ultimo_id)
    values ('principal', v_ate, '00000000-0000-0000-0000-000000000000')
    on conflict (nome) do nothing;
    get diagnostics v_cur = row_count;
  end if;

  -- LGPD: os endereços (ends) só serviram para a gravação acima; não saem no retorno.
  return jsonb_build_object(
    'ok', true,
    'dry_run', v_dry,
    'de', p_desde, 'ate', v_ate,
    'resumo', (select jsonb_build_object(
                 'dominios', count(*),
                 'suprimir_dominio', count(*) filter (where d ->> 'decisao' = 'suprimir_dominio'),
                 'ja_suprimido', count(*) filter (where d ->> 'decisao' = 'ja_suprimido'),
                 'so_endereco', jsonb_build_object(
                    'provedor_publico', count(*) filter (where d ->> 'decisao' = 'so_endereco:provedor_publico'),
                    'dominio_luby', count(*) filter (where d ->> 'decisao' = 'so_endereco:dominio_luby'),
                    'entrega_recente', count(*) filter (where d ->> 'decisao' = 'so_endereco:entrega_recente')),
                 'enderecos_so_endereco', coalesce(sum((d ->> 'enderecos')::int) filter (where d ->> 'decisao' like 'so_endereco:%'), 0),
                 'bounces', coalesce(sum((d ->> 'bounces')::int), 0),
                 'matriculas_vivas_dos_suprimidos', coalesce(sum((d ->> 'matriculas_vivas')::int) filter (where d ->> 'decisao' = 'suprimir_dominio'), 0))
               from jsonb_array_elements(v_doms) d),
    'gravado', case when v_dry then null
                    else jsonb_build_object('dominios', v_dom, 'enderecos', v_end, 'cursor_criado', v_cur = 1) end,
    'dominios', (select coalesce(jsonb_agg(d - 'ends'), '[]'::jsonb) from jsonb_array_elements(v_doms) d));
end
$fn$;
comment on function public.ob_email_higiene_carga(timestamptz, boolean) is
  'Carga inicial da higiene (RF-15): relatório por domínio morto desde p_desde (ensaio, padrão) ou gravação das supressões + criação do cursor (modo real). Sem endereços no retorno. prd-alertas-acionaveis 4.0.';

create function public.ob_desfazer_supressao_dominio(p_dominio text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_dom text := lower(btrim(coalesce(p_dominio, '')));
  v_row ob_suppression;
begin
  -- RF-14: desfaz a supressão de um domínio gravada pela higiene (origem='dominio_morto'). Supressão de outra origem
  -- (manual, webhook) não é tocada. Devolve a linha removida, para o registro de quem desfez.
  if v_dom = '' then
    raise exception 'ob_desfazer_supressao_dominio: informe o domínio' using errcode = 'invalid_parameter_value';
  end if;
  delete from ob_suppression s
   where s.type = 'domain' and s.value = v_dom and s.origem = 'dominio_morto'
  returning * into v_row;
  if found then
    return jsonb_build_object('removido', true, 'dominio', v_dom, 'suprimido_em', v_row.created_at, 'detalhe', v_row.detalhe);
  end if;
  select * into v_row from ob_suppression s where s.type = 'domain' and s.value = v_dom;
  if found then
    return jsonb_build_object('removido', false, 'dominio', v_dom,
      'motivo', format('a supressão deste domínio não foi feita pela higiene (origem %s); não é desfeita por aqui',
                       coalesce(v_row.origem, 'não registrada')));
  end if;
  return jsonb_build_object('removido', false, 'dominio', v_dom, 'motivo', 'o domínio não está suprimido');
end
$fn$;
comment on function public.ob_desfazer_supressao_dominio(text) is
  'Desfaz a supressão de um domínio feita pela higiene (origem dominio_morto); as de outra origem ficam. prd-alertas-acionaveis 4.0.';

revoke all on function public.ob_email_endereco(text)                                       from public, anon, authenticated;
revoke all on function public.ob_email_higiene_eventos(timestamptz, uuid, timestamptz, integer) from public, anon, authenticated;
revoke all on function public.ob_email_ultima_entrega(text[], timestamptz, timestamptz)      from public, anon, authenticated;
revoke all on function public.ob_email_excecao_dominio(text, timestamptz, timestamptz)       from public, anon, authenticated;
revoke all on function public.ob_email_reclamacao_texto(text, timestamptz)                   from public, anon, authenticated;
revoke all on function public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)       from public, anon, authenticated;
revoke all on function public.ob_email_higiene_carga(timestamptz, boolean)                   from public, anon, authenticated;
revoke all on function public.ob_desfazer_supressao_dominio(text)                            from public, anon, authenticated;
grant execute on function public.ob_email_endereco(text)                                       to service_role;
grant execute on function public.ob_email_higiene_eventos(timestamptz, uuid, timestamptz, integer) to service_role;
grant execute on function public.ob_email_ultima_entrega(text[], timestamptz, timestamptz)      to service_role;
grant execute on function public.ob_email_excecao_dominio(text, timestamptz, timestamptz)       to service_role;
grant execute on function public.ob_email_reclamacao_texto(text, timestamptz)                   to service_role;
grant execute on function public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)       to service_role;
grant execute on function public.ob_email_higiene_carga(timestamptz, boolean)                   to service_role;
grant execute on function public.ob_desfazer_supressao_dominio(text)                            to service_role;
-- ===== FIM DO TRECHO 1 =====

-- ===== TRECHO 2 (migração alertas_04b_higiene_regiao_vigia) =====
-- alertas_04b_higiene_regiao_vigia — ajustes do review da tarefa 4.0 de prd-alertas-acionaveis (4_task_review.md).
-- A1 regra por região de envio · M1 grupo 'revisado' e desfazer com memória · M3 vigia da rotina · B1/B2 privilégios
-- · B4 índice · B5 trava única entre rotina e carga · yahoo.co.in na semente. Continua INERTE: nenhum cron, nenhum
-- cursor, nenhuma supressão gravada. Funções vivas trocadas só se o corpo no ar for o da migração 20261106130338.

set local lock_timeout = '5s';

do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_higiene_tick(boolean,timestamp with time zone,timestamp with time zone)', '1da6ebebdf0490d5e124ba03734b4dc5'),
      ('public.ob_email_higiene_carga(timestamp with time zone,boolean)',                         'f8bf27d657b5e2f33d91814d42f2ea9d'),
      ('public.ob_desfazer_supressao_dominio(text)',                                              '3c0b3c53e60d1d459c811dc0c0a42e13'),
      ('public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)',                     '69ebc7560f90ade0469a01cd66c67071')
    ) as t(sig, md5_antes)
  loop
    if md5((select p.prosrc from pg_proc p where p.oid = to_regprocedure(r.sig))) is distinct from r.md5_antes then
      raise exception 'alertas_04b: % mudou desde a migração anterior (esperado %); conferir antes de aplicar', r.sig, r.md5_antes;
    end if;
  end loop;
  if (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'ob_dominios_publicos_grupo_check')
     is distinct from 'CHECK ((grupo = ANY (ARRAY[''global''::text, ''regional''::text, ''brasil''::text, ''luby''::text])))' then
    raise exception 'alertas_04b: o CHECK de grupo de ob_dominios_publicos mudou; conferir antes de aplicar';
  end if;
  if exists (select 1 from ob_email_higiene_cursor) or exists (select 1 from ob_suppression where origem is not null) then
    raise exception 'alertas_04b: a higiene já gravou cursor ou supressão; esta migração supõe a rotina ainda inerte';
  end if;
end
$guarda$;

-- ── B1 / B2: privilégios ─────────────────────────────────────────────────────
revoke delete, truncate, references, trigger, maintain on public.ob_dominios_publicos, public.ob_email_higiene_cursor from service_role;
revoke truncate, references, trigger, maintain on public.ob_suppression from anon, authenticated;

-- ── B4: o "já registrada?" da reclamação por índice ──────────────────────────
create index ob_alert_log_alert_key_idx on public.ob_alert_log (alert_key);

-- ── M1: grupo 'revisado' (decisão manual: nunca suprimir o domínio inteiro) ──
alter table public.ob_dominios_publicos
  drop constraint ob_dominios_publicos_grupo_check,
  add constraint ob_dominios_publicos_grupo_check check (grupo in ('global', 'regional', 'brasil', 'luby', 'revisado'));
comment on table public.ob_dominios_publicos is
  'Domínios que a higiene nunca suprime inteiros (RF-13): provedores públicos de e-mail (global, regional, brasil), os domínios da Luby (luby) e os revistos à mão (revisado: o desfazer grava aqui). Neles, um bounce de domínio morto suprime só o endereço. prd-alertas-acionaveis 4.0.';
insert into public.ob_dominios_publicos (dominio, grupo) values ('yahoo.co.in', 'regional');

-- ── A1: região de envio de cada domínio do Resend ────────────────────────────
create table public.ob_email_regiao_envio (
  dominio_envio text primary key,
  regiao        text not null,
  criado_em     timestamptz not null default now(),
  constraint ob_email_regiao_envio_dominio_check check (dominio_envio = lower(btrim(dominio_envio)) and dominio_envio ~ '^[a-z0-9-]+(\.[a-z0-9-]+)+$'),
  constraint ob_email_regiao_envio_regiao_check check (regiao ~ '^[a-z]{2}-[a-z]+-[0-9]$')
);
comment on table public.ob_email_regiao_envio is
  'Região do Resend de cada domínio de envio (conferida em list-domains, 06/11/2026). Um bounce de domínio morto que só veio da sa-east-1 pode ser DNS que não responde a consulta do Brasil: a higiene só suprime o domínio inteiro quando a us-east-1 também falhou. prd-alertas-acionaveis 4.0 (review A1).';
alter table public.ob_email_regiao_envio enable row level security;
revoke all on table public.ob_email_regiao_envio from public, anon, authenticated;
revoke delete, truncate, references, trigger, maintain on public.ob_email_regiao_envio from service_role;
insert into public.ob_email_regiao_envio (dominio_envio, regiao) values
  ('lubysoftware.com', 'sa-east-1'), ('lubysoftware.com.br', 'sa-east-1'), ('lubysoftware.co', 'sa-east-1'),
  ('lubysoftware.tech', 'sa-east-1'), ('luby.co', 'sa-east-1'), ('luby.com.br', 'sa-east-1'),
  ('nearsmarter.com', 'us-east-1');

-- ── M3: o vigia da rotina ───────────────────────────────────────────────────
alter table public.ob_email_higiene_cursor
  add column ultima_rodada_em timestamptz,
  add column ultimo_resultado jsonb;
comment on column public.ob_email_higiene_cursor.ultima_rodada_em is
  'Fim da última rodada real da rotina, com ou sem evento (o vigia avisa se passar de 30 min com o cron ativo). prd-alertas-acionaveis 4.0 (review M3).';
comment on column public.ob_email_higiene_cursor.ultimo_resultado is
  'O retorno da última rodada real, sem a lista: contagens e o status do disparo. prd-alertas-acionaveis 4.0 (review M3).';

-- ── funções novas ────────────────────────────────────────────────────────────
create function public.ob_email_higiene_eventos_v2(p_apos_ts timestamptz, p_apos_id uuid, p_ate timestamptz,
                                                   p_limite integer default 2000)
returns table (event_id uuid, ts timestamptz, tipo text, categoria text, endereco text, dominio text, diag text,
               provider_message_id text, regiao text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
begin
  -- ob_email_higiene_eventos (tarefa 4.0) mais a região do Resend por onde o e-mail saiu (review A1): domínio da
  -- caixa do motor (email_outbox → email_senders) ou, fora do motor, do remetente do próprio evento, em
  -- ob_email_regiao_envio. Nula quando o domínio de envio não está lá.
  if p_apos_ts is null or p_ate is null then
    raise exception 'ob_email_higiene_eventos_v2: p_apos_ts e p_ate são obrigatórios' using errcode = 'invalid_parameter_value';
  end if;
  return query
  select e.id,
         e.created_at,
         case e.event_type when 'email.bounced' then 'bounce' else 'reclamacao' end,
         case when e.event_type = 'email.bounced'
              then public.ob_bounce_categoria(b.bb ->> 'type', b.bb ->> 'subType', b.diag) end,
         x.endereco,
         nullif(split_part(x.endereco, '@', 2), ''),
         nullif(left(regexp_replace(coalesce(b.diag, ''), '[^\s<>"''()\[\];:,=]+@[A-Za-z0-9.-]+', '<email>', 'g'), 300), ''),
         e.provider_message_id,
         coalesce(g.regiao,
                  (select r.regiao from public.ob_email_regiao_envio r
                    where r.dominio_envio = split_part(public.ob_email_endereco(coalesce(nullif(e.email_from, ''), e.payload #>> '{data,from}', e.payload ->> 'from')), '@', 2)))
    from public.email_events e
   cross join lateral (
         select public.ob_email_endereco(coalesce(nullif(e.email_to, ''), e.payload #>> '{data,to,0}', e.payload #>> '{to,0}',
                                                  e.payload #>> '{data,to}', e.payload ->> 'to')) as endereco) x
   cross join lateral (
         select j.bb,
                case jsonb_typeof(j.bb -> 'diagnosticCode')
                  when 'array'  then (select string_agg(v, ' ') from jsonb_array_elements_text(j.bb -> 'diagnosticCode') v)
                  when 'string' then j.bb ->> 'diagnosticCode'
                end as diag
           from (select coalesce(nullif(e.payload #> '{data,bounce}', 'null'::jsonb), e.payload -> 'bounce') as bb) j
         ) b
    left join lateral (
         select r.regiao
           from public.email_outbox o
           join public.email_senders s on s.id = o.sender_id
           join public.ob_email_regiao_envio r on r.dominio_envio = split_part(lower(btrim(s.from_email)), '@', 2)
          where o.resend_email_id = e.provider_message_id
          limit 1
         ) g on true
   where e.event_type in ('email.bounced', 'email.complained')
     and e.created_at >= p_apos_ts
     and e.created_at <  p_ate
     and (e.created_at, e.id) > (p_apos_ts, coalesce(p_apos_id, '00000000-0000-0000-0000-000000000000'::uuid))
   order by e.created_at, e.id
   limit greatest(coalesce(p_limite, 2000), 1);
end
$fn$;
comment on function public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer) is
  'ob_email_higiene_eventos com a região do Resend por onde o e-mail saiu (review A1 da 4.0). A v1 fica, sem uso.';

create function public.ob_email_excecao_dominio(p_grupo text, p_ultima_entrega timestamptz, p_ref timestamptz,
                                                p_falhou_us boolean)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- A regra do RF-13 com a região de envio (review A1 da 4.0): por que um domínio morto NÃO pode ser suprimido
  -- inteiro, ou nulo se pode.
  --   dominio_luby     grupo luby de ob_dominios_publicos;
  --   revisado_manual  grupo revisado (alguém decidiu: nunca o domínio inteiro);
  --   provedor_publico os outros grupos;
  --   entrega_recente  entregue nos 30 dias antes do bounce (p_ref) ou depois dele;
  --   so_regiao_sa     nenhum bounce de domínio morto pela us-east-1 (p_falhou_us): todos vieram da sa-east-1 (ou de
  --                    envio de região desconhecida), e a falha pode ser do DNS que não atende o Brasil.
  select case
           when p_grupo = 'luby' then 'dominio_luby'
           when p_grupo = 'revisado' then 'revisado_manual'
           when p_grupo is not null then 'provedor_publico'
           when p_ultima_entrega >= p_ref - interval '30 days' then 'entrega_recente'
           when not coalesce(p_falhou_us, false) then 'so_regiao_sa'
         end
$fn$;
comment on function public.ob_email_excecao_dominio(text, timestamptz, timestamptz, boolean) is
  'Exceção do RF-13 com a região de envio: dominio_luby, revisado_manual, provedor_publico, entrega_recente, so_regiao_sa ou nulo (suprimir o domínio). A versão de 3 argumentos fica, sem uso. prd-alertas-acionaveis 4.0 (review A1/M1).';

create function public.ob_email_higiene_vigia(p_agora timestamptz default now())
returns table (alert_key text, title text, detail text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
declare
  v_ativo boolean;
  v_tem   boolean;
  v_c     record;
begin
  -- Vigia da rotina de higiene (review M3 da 4.0), lido pelo detector da fonte email. Só ao vivo (p_agora até
  -- 5 min atrás): a reprodução histórica não tem o estado da rotina naquele instante. Só com o cron
  -- ob_email_higiene agendado e ativo.
  --   email_higiene_parada   sem cursor, ou nenhuma rodada real completa nos últimos 30 min (ela roda a cada 10);
  --   email_higiene_disparo  a última rodada não achou o segredo do disparo (configuração; a falha transitória a
  --                          varredura de 15 min resolve sozinha e não avisa).
  if p_agora is null or p_agora < now() - interval '5 minutes' then
    return;
  end if;
  select bool_or(j.active) into v_ativo from cron.job j where j.jobname = 'ob_email_higiene';
  if not coalesce(v_ativo, false) then
    return;
  end if;
  select c.* into v_c from ob_email_higiene_cursor c where c.nome = 'principal';
  v_tem := found;
  if not v_tem or v_c.ultima_rodada_em is null or v_c.ultima_rodada_em < p_agora - interval '30 minutes' then
    alert_key := 'email_higiene_parada';
    title := 'Limpeza automática de domínios mortos parada';
    detail := concat_ws(E'\n',
      case when not v_tem then 'A rotina está agendada, mas não foi iniciada: falta a carga inicial.'
           when v_c.ultima_rodada_em is null then 'A rotina está agendada e ainda não completou nenhuma rodada.'
           else format('A última rodada completa foi há %s minutos. Ela roda a cada 10 minutos.',
                       public.ob_alert_num_texto(floor(extract(epoch from p_agora - v_c.ultima_rodada_em) / 60)::numeric, 0)) end,
      'Enquanto ela não roda, domínios mortos novos não são suprimidos e reclamações de spam não são avisadas.',
      'O que fazer: pedir a quem cuida do motor para ver por que a rotina de limpeza de e-mail falha.');
    return next;
  end if;
  if v_tem and v_c.ultimo_resultado -> 'disparo' ->> 'status' = 'secret_ausente' then
    alert_key := 'email_higiene_disparo';
    title := 'Aviso de reclamação de spam sem acesso ao canal';
    detail := concat_ws(E'\n',
      'A última rodada da limpeza de e-mail não achou a credencial de acesso a este canal.',
      'Os avisos de reclamação de spam ficam guardados e saem na varredura de 15 minutos, que usa a mesma credencial.',
      'O que fazer: pedir a quem cuida do motor para conferir a credencial do canal de alertas.');
    return next;
  end if;
end
$fn$;
comment on function public.ob_email_higiene_vigia(timestamptz) is
  'Vigia da rotina de higiene para o detector da fonte email: email_higiene_parada e email_higiene_disparo. Só ao vivo e com o cron ativo. prd-alertas-acionaveis 4.0 (review M3).';

-- ── funções trocadas (o corpo inteiro; a guarda acima conferiu o de antes) ──
create or replace function public.ob_email_higiene_tick(p_dry_run boolean default true, p_desde timestamptz default null,
                                                        p_ate timestamptz default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  c_cursor    constant text     := 'principal';
  c_margem    constant interval := interval '1 minute';
  c_limite    constant integer  := 2000;
  c_janela_us constant interval := interval '90 days';
  v_dry     boolean := coalesce(p_dry_run, true);
  v_ate     timestamptz;
  v_de_ts   timestamptz;
  v_de_id   uuid;
  r         record;
  t         record;
  v_exc     text;
  v_grupo   text;
  v_n       integer;
  v_evs     jsonb;
  v_entregas jsonb;
  v_falhou_us jsonb := '{}'::jsonb;
  v_doms    text[] := '{}';
  v_ends    text[] := '{}';
  v_lista   jsonb := '[]'::jsonb;
  v_exc_n   jsonb := '{}'::jsonb;
  v_ev      integer := 0;
  v_dom     integer := 0;
  v_dom_ja  integer := 0;
  v_end     integer := 0;
  v_end_ja  integer := 0;
  v_sem     integer := 0;
  v_outros  integer := 0;
  v_rec     integer := 0;
  v_rec_ja  integer := 0;
  v_ult_ts  timestamptz;
  v_ult_id  uuid;
  v_secret  text;
  v_disparo jsonb := null;
  v_res     jsonb;
begin
  -- A rotina de 10 min (RF-11..15, RF-27). Ver o cabeçalho de motor/alertas_04_higiene_email.sql.
  -- p_dry_run: true (padrão) = só conta e lista, não grava, não move o cursor, não chama a edge.
  -- p_desde:   só no ensaio — lê a partir daqui em vez do cursor (o ensaio das últimas 24 h, 4.3).
  -- p_ate:     fim da leitura (padrão e máximo: now() - 1 min, margem para o webhook ainda não commitado).
  -- Review da 4.0: A1 (domínio inteiro só se a us-east-1 também falhou), M1 (grupo revisado), M3 (toda rodada real
  -- grava ultima_rodada_em/ultimo_resultado), B5 (trava única com a carga).
  if p_ate is not null and p_ate > now() - c_margem then
    raise exception 'ob_email_higiene_tick: p_ate (%) tem de ser até now() - 1 min', p_ate using errcode = 'invalid_parameter_value';
  end if;
  v_ate := coalesce(p_ate, now() - c_margem);

  if p_desde is not null then
    if not v_dry then
      raise exception 'ob_email_higiene_tick: p_desde só vale no ensaio (p_dry_run=true); a rodada real lê do cursor'
        using errcode = 'invalid_parameter_value';
    end if;
    v_de_ts := p_desde;
    v_de_id := '00000000-0000-0000-0000-000000000000';
  elsif v_dry then
    select c.ultimo_created_at, c.ultimo_id into v_de_ts, v_de_id from ob_email_higiene_cursor c where c.nome = c_cursor;
  else
    -- B5: rotina e carga nunca gravam juntas (a carga segura a mesma trava até o commit)
    perform pg_advisory_xact_lock(hashtext('ob_email_higiene'));
    -- uma rodada por vez: a segunda simultânea não espera nem repete, só sai
    select c.ultimo_created_at, c.ultimo_id into v_de_ts, v_de_id
      from ob_email_higiene_cursor c where c.nome = c_cursor for update skip locked;
    if not found and exists (select 1 from ob_email_higiene_cursor c where c.nome = c_cursor) then
      return jsonb_build_object('ok', true, 'dry_run', false, 'pulado', 'outra rodada em andamento');
    end if;
  end if;
  if v_de_ts is null then
    raise exception 'ob_email_higiene_tick: cursor "%" não iniciado — ele nasce com a carga inicial (ob_email_higiene_carga em modo real); para ensaiar sem ele, passar p_desde', c_cursor
      using errcode = 'object_not_in_prerequisite_state';
  end if;

  -- Os eventos da rodada, lidos uma vez; a última entrega de cada domínio morto deles, numa leitura só das entregas
  -- desde 30 dias antes do bounce mais antigo; e quais deles já falharam pela us-east-1 nos últimos 90 dias.
  select coalesce(jsonb_agg(to_jsonb(e) order by e.ts, e.event_id), '[]'::jsonb) into v_evs
    from public.ob_email_higiene_eventos_v2(v_de_ts, v_de_id, v_ate, c_limite) e;
  select coalesce(jsonb_object_agg(u.dominio, u.ultima), '{}'::jsonb) into v_entregas
    from public.ob_email_ultima_entrega(
           array(select distinct x ->> 'dominio' from jsonb_array_elements(v_evs) x
                  where x ->> 'categoria' = 'invalido_dominio' and x ->> 'dominio' is not null),
           (select min((x ->> 'ts')::timestamptz) from jsonb_array_elements(v_evs) x
             where x ->> 'categoria' = 'invalido_dominio') - interval '30 days',
           v_ate) u;
  if exists (select 1 from jsonb_array_elements(v_evs) x where x ->> 'categoria' = 'invalido_dominio' and x ->> 'dominio' is not null) then
    select coalesce(jsonb_object_agg(f.dominio, true), '{}'::jsonb) into v_falhou_us
      from (select distinct e.dominio
              from public.ob_email_higiene_eventos_v2(v_ate - c_janela_us, null, v_ate, 1000000) e
             where e.categoria = 'invalido_dominio' and e.regiao = 'us-east-1'
               and e.dominio in (select x ->> 'dominio' from jsonb_array_elements(v_evs) x
                                  where x ->> 'categoria' = 'invalido_dominio')) f;
  end if;

  for r in select (a.x ->> 'event_id')::uuid as event_id, (a.x ->> 'ts')::timestamptz as ts, a.x ->> 'tipo' as tipo,
                  a.x ->> 'categoria' as categoria, a.x ->> 'endereco' as endereco, a.x ->> 'dominio' as dominio,
                  a.x ->> 'diag' as diag, a.x ->> 'provider_message_id' as provider_message_id, a.x ->> 'regiao' as regiao
             from jsonb_array_elements(v_evs) with ordinality a(x, n)
            order by a.n loop
    v_ev := v_ev + 1;
    v_ult_ts := r.ts;
    v_ult_id := r.event_id;

    if r.tipo = 'bounce' then
      if r.categoria is distinct from 'invalido_dominio' then
        v_outros := v_outros + 1;
        continue;
      end if;
      if r.dominio is null then
        v_sem := v_sem + 1;
        v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'acao', 'sem_dominio');
        continue;
      end if;
      if r.dominio = any (v_doms)
         or exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = r.dominio) then
        v_dom_ja := v_dom_ja + 1;
        v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'dominio_ja_suprimido');
        continue;
      end if;
      v_grupo := (select p.grupo from ob_dominios_publicos p where p.dominio = r.dominio);
      v_exc := public.ob_email_excecao_dominio(v_grupo, (v_entregas ->> r.dominio)::timestamptz, r.ts,
                                               coalesce((v_falhou_us ->> r.dominio)::boolean, false));
      if v_exc is null then
        if not v_dry then
          insert into ob_suppression (type, value, reason, origem, detalhe)
          values ('domain', r.dominio, 'bounce', 'dominio_morto',
                  jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'diag', r.diag, 'categoria', r.categoria,
                                     'regiao', r.regiao, 'fonte', 'higiene'))
          on conflict (type, value) do nothing;
          get diagnostics v_n = row_count;
        else
          v_n := 1;
        end if;
        v_doms := array_append(v_doms, r.dominio);
        if v_n = 1 then
          v_dom := v_dom + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'dominio', r.dominio, 'acao', 'suprimir_dominio', 'regiao', r.regiao);
        else
          v_dom_ja := v_dom_ja + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'dominio_ja_suprimido');
        end if;
      else
        v_exc_n := jsonb_set(v_exc_n, array[v_exc], to_jsonb(coalesce((v_exc_n ->> v_exc)::int, 0) + 1));
        if r.endereco = any (v_ends)
           or exists (select 1 from ob_suppression s where s.type = 'email' and s.value = r.endereco) then
          v_end_ja := v_end_ja + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'endereco_ja_suprimido', 'excecao', v_exc);
          continue;
        end if;
        if not v_dry then
          insert into ob_suppression (type, value, reason, origem, detalhe)
          values ('email', r.endereco, 'bounce', 'dominio_morto_endereco',
                  jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'diag', r.diag, 'categoria', r.categoria,
                                     'dominio', r.dominio, 'excecao', v_exc, 'regiao', r.regiao, 'fonte', 'higiene'))
          on conflict (type, value) do nothing;
          get diagnostics v_n = row_count;
        else
          v_n := 1;
        end if;
        v_ends := array_append(v_ends, r.endereco);
        if v_n = 1 then
          v_end := v_end + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'dominio', r.dominio, 'acao', 'suprimir_endereco', 'excecao', v_exc, 'regiao', r.regiao);
        else
          v_end_ja := v_end_ja + 1;
          v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'dominio', r.dominio, 'acao', 'endereco_ja_suprimido', 'excecao', v_exc);
        end if;
      end if;

    else  -- reclamação
      if exists (select 1 from ob_alert_log l where l.alert_key = 'spam_complaint:' || r.event_id::text) then
        v_rec_ja := v_rec_ja + 1;
        continue;
      end if;
      select * into t from public.ob_email_reclamacao_texto(r.provider_message_id, r.ts);
      if not v_dry then
        insert into ob_alert_log (transition, alert_key, severity, title, detail, source)
        values ('fired', 'spam_complaint:' || r.event_id::text, 'error', t.title, t.detail, 'ob_email_higiene');
      end if;
      v_rec := v_rec + 1;
      v_lista := v_lista || jsonb_build_object('event_id', r.event_id, 'ts', r.ts, 'acao', 'reclamacao',
                                               'campanha', coalesce(t.campanha, '(fora do motor)'));
    end if;
  end loop;

  -- Disparo imediato do aviso de reclamação. Falhar aqui não desfaz nada: o evento fica pendente em ob_alert_log e
  -- a varredura de 15 min (cron 38) entrega. Cada falha tem nome próprio no retorno e um raise warning.
  if not v_dry and v_rec > 0 then
    begin
      select s.decrypted_secret into v_secret from vault.decrypted_secrets s where s.name = 'LI_PUSH_SECRET' limit 1;
    exception when others then
      v_disparo := jsonb_build_object('status', 'secret_lookup_failed', 'transitorio', true, 'sqlstate', sqlstate, 'erro', left(sqlerrm, 200));
      raise warning 'ob_email_higiene_tick: falha ao LER o segredo LI_PUSH_SECRET no Vault (% %) — transitório; % reclamação(ões) ficam para a varredura de 15 min',
        sqlstate, left(sqlerrm, 200), v_rec;
    end;
    if v_disparo is null and v_secret is null then
      v_disparo := jsonb_build_object('status', 'secret_ausente', 'transitorio', false);
      raise warning 'ob_email_higiene_tick: segredo LI_PUSH_SECRET ausente no Vault — configuração; % reclamação(ões) ficam para a varredura de 15 min', v_rec;
    elsif v_disparo is null then
      begin
        perform net.http_post(
          'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-engine-alert',
          jsonb_build_object('mode', 'event'),
          '{}'::jsonb,
          jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
          10000);
        v_disparo := jsonb_build_object('status', 'enfileirado');
      exception when others then
        v_disparo := jsonb_build_object('status', 'http_post_falhou', 'transitorio', true, 'sqlstate', sqlstate, 'erro', left(sqlerrm, 200));
        raise warning 'ob_email_higiene_tick: net.http_post para a edge falhou (% %); % reclamação(ões) ficam para a varredura de 15 min',
          sqlstate, left(sqlerrm, 200), v_rec;
      end;
    end if;
  end if;

  v_res := jsonb_build_object(
    'ok', true,
    'dry_run', v_dry,
    'de', v_de_ts, 'ate', v_ate,
    'eventos', v_ev,
    'dominios', v_dom,
    'dominios_ja_suprimidos', v_dom_ja,
    'enderecos', v_end,
    'enderecos_ja_suprimidos', v_end_ja,
    'excecoes', v_exc_n,
    'sem_dominio', v_sem,
    'outros_bounces', v_outros,
    'reclamacoes', v_rec,
    'reclamacoes_ja_registradas', v_rec_ja,
    'restante', v_ev >= c_limite,
    'cursor', case when v_ult_ts is null then null
                   else jsonb_build_object('created_at', v_ult_ts, 'id', v_ult_id, 'movido', not v_dry) end,
    'disparo', v_disparo,
    'lista', v_lista);

  -- M3: toda rodada real deixa o rastro, com ou sem evento (o vigia avisa se parar)
  if not v_dry then
    update ob_email_higiene_cursor c
       set ultimo_created_at = coalesce(v_ult_ts, c.ultimo_created_at),
           ultimo_id         = coalesce(v_ult_id, c.ultimo_id),
           atualizado_em     = case when v_ult_ts is not null then now() else c.atualizado_em end,
           ultima_rodada_em  = clock_timestamp(),
           ultimo_resultado  = v_res - 'lista'
     where c.nome = c_cursor;
  end if;
  return v_res;
end
$fn$;

create or replace function public.ob_email_higiene_carga(p_desde timestamptz, p_dry_run boolean default true)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_dry   boolean := coalesce(p_dry_run, true);
  v_ate   timestamptz := now() - interval '1 minute';
  v_doms  jsonb;
  v_dom   integer := 0;
  v_end   integer := 0;
  v_cur   integer := 0;
begin
  -- Carga inicial (RF-15): os domínios mortos de [p_desde, now() - 1 min), um por linha, com a decisão e o que ela
  -- afeta. Decide pelo ÚLTIMO bounce de domínio morto de cada domínio, com a regra da rotina: exceção se o domínio
  -- está em ob_dominios_publicos, teve entrega nos 30 dias antes desse bounce ou depois dele, ou se nenhum bounce
  -- de domínio morto dele na janela saiu pela us-east-1 (review A1).
  -- Ensaio (padrão): só o relatório. Modo real: grava as supressões (fonte 'carga') e cria o cursor da rotina no
  -- fim da janela — a rotina continua exatamente de onde a carga parou. B5: o modo real segura a trava da rotina.
  if p_desde is null or p_desde >= v_ate or p_desde < now() - interval '180 days' then
    raise exception 'ob_email_higiene_carga: p_desde (%) tem de estar entre 180 dias atrás e agora', p_desde
      using errcode = 'invalid_parameter_value';
  end if;
  if not v_dry then
    perform pg_advisory_xact_lock(hashtext('ob_email_higiene'));
  end if;

  with ev as materialized (
    select * from public.ob_email_higiene_eventos_v2(p_desde, null, v_ate, 1000000) e
     where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.dominio is not null
  ), dom as (
    select ev.dominio,
           count(*)::int                                                   as bounces,
           count(*) filter (where ev.regiao = 'us-east-1')::int            as bounces_us,
           count(*) filter (where ev.regiao = 'sa-east-1')::int            as bounces_sa,
           count(*) filter (where ev.regiao is null or ev.regiao not in ('us-east-1', 'sa-east-1'))::int as bounces_sem_regiao,
           count(distinct ev.endereco)::int                                as enderecos,
           min(ev.ts)                                                      as primeiro,
           max(ev.ts)                                                      as ultimo,
           (array_agg(ev.event_id order by ev.ts desc, ev.event_id desc))[1] as ultimo_event_id,
           (array_agg(ev.diag order by ev.ts desc, ev.event_id desc))[1]     as ultimo_diag,
           case when bool_and(ev.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|could not find a mail server)') then 'dns'
                when bool_or(ev.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|could not find a mail server)') then 'dns_e_conexao'
                else 'conexao' end                                         as falha,
           array_agg(distinct ev.endereco)                                 as ends
      from ev group by ev.dominio
  ), ent as materialized (
    select split_part(public.ob_email_endereco(e.email_to), '@', 2) as dominio, e.created_at
      from email_events e
     where e.event_type = 'email.delivered'
       and e.created_at >= p_desde - interval '30 days'
       and e.created_at <  v_ate
       and split_part(public.ob_email_endereco(e.email_to), '@', 2) in (select dom.dominio from dom)
  ), decid as (
    select d.*,
           (select max(x.created_at) from ent x where x.dominio = d.dominio and x.created_at < d.ultimo)  as ultima_entrega_antes,
           (select count(*)::int from ent x where x.dominio = d.dominio and x.created_at > d.ultimo)        as entregas_depois,
           (select count(*)::int from ent x where x.dominio = d.dominio and x.created_at >= d.ultimo - interval '30 days') as entregas_janela_regra,
           (select max(x.created_at) from ent x where x.dominio = d.dominio)                                as ultima_entrega,
           (select p.grupo from ob_dominios_publicos p where p.dominio = d.dominio)                         as grupo,
           (select s.origem from ob_suppression s where s.type = 'domain' and s.value = d.dominio)          as ja_origem,
           exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = d.dominio)          as ja_suprimido
      from dom d
  ), mat as (
    select split_part(lower(btrim(l.email)), '@', 2) as dominio, c.name as campanha, c.status as campanha_status,
           count(*)::int as n
      from ob_leads l
      join ob_enrollments en on en.lead_id = l.id and en.status in ('active', 'waiting', 'paused_sender')
      join ob_campaigns c on c.id = en.campaign_id
     where l.email is not null
       and split_part(lower(btrim(l.email)), '@', 2) in (select dom.dominio from dom)
     group by 1, 2, 3
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'dominio', x.dominio,
           'decisao', x.decisao,
           'bounces', x.bounces,
           'bounces_us', x.bounces_us,
           'bounces_sa', x.bounces_sa,
           'bounces_sem_regiao', x.bounces_sem_regiao,
           'enderecos', x.enderecos,
           'primeiro_bounce', x.primeiro,
           'ultimo_bounce', x.ultimo,
           'ultimo_event_id', x.ultimo_event_id,
           'ultimo_diag', x.ultimo_diag,
           'falha', x.falha,
           'ultima_entrega_antes', x.ultima_entrega_antes,
           'entregas_depois', x.entregas_depois,
           'entregas_30d_antes_ou_depois', x.entregas_janela_regra,
           'grupo_publico', x.grupo,
           'ja_suprimido_origem', x.ja_origem,
           'matriculas_vivas', (select coalesce(sum(m.n), 0) from mat m where m.dominio = x.dominio),
           'matriculas_por_campanha', (select coalesce(jsonb_agg(jsonb_build_object('campanha', m.campanha, 'status', m.campanha_status, 'n', m.n) order by m.n desc, m.campanha), '[]'::jsonb)
                                         from mat m where m.dominio = x.dominio),
           'ends', to_jsonb(x.ends)) order by x.decisao, x.bounces desc, x.dominio), '[]'::jsonb)
    into v_doms
    from (select decid.*,
                 case when decid.ja_suprimido then 'ja_suprimido'
                      else coalesce('so_endereco:' || public.ob_email_excecao_dominio(decid.grupo, decid.ultima_entrega, decid.ultimo,
                                                                                    decid.bounces_us > 0),
                                    'suprimir_dominio') end as decisao
            from decid) x;

  if not v_dry then
    insert into ob_suppression (type, value, reason, origem, detalhe)
    select 'domain', d ->> 'dominio', 'bounce', 'dominio_morto',
           jsonb_build_object('event_id', d ->> 'ultimo_event_id', 'ts', d ->> 'ultimo_bounce', 'diag', d ->> 'ultimo_diag',
                              'categoria', 'invalido_dominio', 'fonte', 'carga', 'bounces', (d ->> 'bounces')::int,
                              'bounces_us', (d ->> 'bounces_us')::int, 'primeiro', d ->> 'primeiro_bounce')
      from jsonb_array_elements(v_doms) d
     where d ->> 'decisao' = 'suprimir_dominio'
    on conflict (type, value) do nothing;
    get diagnostics v_dom = row_count;

    insert into ob_suppression (type, value, reason, origem, detalhe)
    select 'email', a.endereco, 'bounce', 'dominio_morto_endereco',
           jsonb_build_object('event_id', d ->> 'ultimo_event_id', 'ts', d ->> 'ultimo_bounce', 'categoria', 'invalido_dominio',
                              'dominio', d ->> 'dominio', 'excecao', split_part(d ->> 'decisao', ':', 2), 'fonte', 'carga')
      from jsonb_array_elements(v_doms) d
     cross join lateral jsonb_array_elements_text(d -> 'ends') a(endereco)
     where d ->> 'decisao' like 'so_endereco:%'
    on conflict (type, value) do nothing;
    get diagnostics v_end = row_count;

    insert into ob_email_higiene_cursor (nome, ultimo_created_at, ultimo_id)
    values ('principal', v_ate, '00000000-0000-0000-0000-000000000000')
    on conflict (nome) do nothing;
    get diagnostics v_cur = row_count;
  end if;

  -- LGPD: os endereços (ends) só serviram para a gravação acima; não saem no retorno.
  return jsonb_build_object(
    'ok', true,
    'dry_run', v_dry,
    'de', p_desde, 'ate', v_ate,
    'resumo', (select jsonb_build_object(
                 'dominios', count(*),
                 'suprimir_dominio', count(*) filter (where d ->> 'decisao' = 'suprimir_dominio'),
                 'ja_suprimido', count(*) filter (where d ->> 'decisao' = 'ja_suprimido'),
                 'so_endereco', jsonb_build_object(
                    'provedor_publico', count(*) filter (where d ->> 'decisao' = 'so_endereco:provedor_publico'),
                    'dominio_luby', count(*) filter (where d ->> 'decisao' = 'so_endereco:dominio_luby'),
                    'revisado_manual', count(*) filter (where d ->> 'decisao' = 'so_endereco:revisado_manual'),
                    'entrega_recente', count(*) filter (where d ->> 'decisao' = 'so_endereco:entrega_recente'),
                    'so_regiao_sa', count(*) filter (where d ->> 'decisao' = 'so_endereco:so_regiao_sa')),
                 'enderecos_so_endereco', coalesce(sum((d ->> 'enderecos')::int) filter (where d ->> 'decisao' like 'so_endereco:%'), 0),
                 'bounces', coalesce(sum((d ->> 'bounces')::int), 0),
                 'matriculas_vivas_dos_suprimidos', coalesce(sum((d ->> 'matriculas_vivas')::int) filter (where d ->> 'decisao' = 'suprimir_dominio'), 0))
               from jsonb_array_elements(v_doms) d),
    'gravado', case when v_dry then null
                    else jsonb_build_object('dominios', v_dom, 'enderecos', v_end, 'cursor_criado', v_cur = 1) end,
    'dominios', (select coalesce(jsonb_agg(d - 'ends'), '[]'::jsonb) from jsonb_array_elements(v_doms) d));
end
$fn$;

create or replace function public.ob_desfazer_supressao_dominio(p_dominio text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_dom text := lower(btrim(coalesce(p_dominio, '')));
  v_row ob_suppression;
  v_rev integer;
begin
  -- RF-14: desfaz a supressão de um domínio gravada pela higiene (origem='dominio_morto'). Supressão de outra origem
  -- (manual, webhook) não é tocada. Devolve a linha removida, para o registro de quem desfez.
  -- Review M1 da 4.0: na mesma transação, o domínio entra em ob_dominios_publicos como 'revisado' — sem isso, o
  -- próximo bounce dele o suprimiria de novo. Daí em diante, só o endereço que voltar é suprimido.
  if v_dom = '' then
    raise exception 'ob_desfazer_supressao_dominio: informe o domínio' using errcode = 'invalid_parameter_value';
  end if;
  delete from ob_suppression s
   where s.type = 'domain' and s.value = v_dom and s.origem = 'dominio_morto'
  returning * into v_row;
  if found then
    insert into ob_dominios_publicos (dominio, grupo) values (v_dom, 'revisado')
    on conflict (dominio) do nothing;
    get diagnostics v_rev = row_count;
    return jsonb_build_object('removido', true, 'dominio', v_dom, 'suprimido_em', v_row.created_at, 'detalhe', v_row.detalhe,
                              'revisado', true, 'revisado_novo', v_rev = 1);
  end if;
  select * into v_row from ob_suppression s where s.type = 'domain' and s.value = v_dom;
  if found then
    return jsonb_build_object('removido', false, 'dominio', v_dom,
      'motivo', format('a supressão deste domínio não foi feita pela higiene (origem %s); não é desfeita por aqui',
                       coalesce(v_row.origem, 'não registrada')));
  end if;
  return jsonb_build_object('removido', false, 'dominio', v_dom, 'motivo', 'o domínio não está suprimido');
end
$fn$;

-- ── o detector da fonte email ganha a linha do vigia (patch âncora-aborta) ───
do $patch$
declare
  v_sig    text := 'public.ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)';
  v_antes  text := '69ebc7560f90ade0469a01cd66c67071';
  v_novo   text := $novo$

  -- tarefa 4.0 (review M3): a rotina de higiene parada ou sem a credencial do disparo — só ao vivo e com o cron ativo
  return query
  select v.alert_key, 'warn'::text, v.title, v.detail, true
    from public.ob_email_higiene_vigia(p_agora) v;$novo$;
  v_ancora text := E'   where n.nivel >= 1\n   order by n.chave;';
  v_def text;
  v_src text;
  v_n   integer;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  if md5(v_src) is distinct from v_antes then
    raise exception 'alertas_04b: % mudou (md5 % <> %); conferir antes de aplicar', v_sig, coalesce(md5(v_src), 'ausente'), v_antes;
  end if;
  v_def := pg_get_functiondef(to_regprocedure(v_sig));
  v_n := (length(v_def) - length(replace(v_def, v_ancora, ''))) / length(v_ancora);
  if v_n <> 1 then
    raise exception 'alertas_04b: âncora do detector aparece % vez(es)', v_n;
  end if;
  execute replace(v_def, v_ancora, v_ancora || v_novo);
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure(v_sig);
  -- prova reversa: tirando o trecho novo, o corpo é o de antes, byte a byte (todos os ramos de bounce intocados)
  if md5(replace(v_src, v_novo, '')) is distinct from v_antes or position(v_novo in v_src) = 0 then
    raise exception 'alertas_04b: o detector novo não é o antigo mais o trecho do vigia';
  end if;
end
$patch$;

revoke all on function public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)        from public, anon, authenticated;
revoke all on function public.ob_email_excecao_dominio(text, timestamptz, timestamptz, boolean)           from public, anon, authenticated;
revoke all on function public.ob_email_higiene_vigia(timestamptz)                                         from public, anon, authenticated;
grant execute on function public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)     to service_role;
grant execute on function public.ob_email_excecao_dominio(text, timestamptz, timestamptz, boolean)        to service_role;
grant execute on function public.ob_email_higiene_vigia(timestamptz)                                      to service_role;
-- ===== FIM DO TRECHO 2 =====

-- ===== TRECHO 3 (migração alertas_04c_eventos_regiao_rapida) =====
-- alertas_04c_eventos_regiao_rapida — a região do envio em ob_email_higiene_eventos_v2 por subconsulta escalar
-- (tarefa 4.0 de prd-alertas-acionaveis, ajuste de custo do review). Mesmo resultado, mesma assinatura; só troca se o
-- corpo no ar for o da migração alertas_04b (913fd753…).

do $guarda$
begin
  if md5((select p.prosrc from pg_proc p
           where p.oid = 'public.ob_email_higiene_eventos_v2(timestamp with time zone,uuid,timestamp with time zone,integer)'::regprocedure))
     is distinct from '913fd753a4fa3eb8fe0b825c68da3298' then
    raise exception 'alertas_04c: ob_email_higiene_eventos_v2 mudou desde a alertas_04b; conferir antes de aplicar';
  end if;
end
$guarda$;

create or replace function public.ob_email_higiene_eventos_v2(p_apos_ts timestamptz, p_apos_id uuid, p_ate timestamptz,
                                                   p_limite integer default 2000)
returns table (event_id uuid, ts timestamptz, tipo text, categoria text, endereco text, dominio text, diag text,
               provider_message_id text, regiao text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $fn$
#variable_conflict use_column
begin
  -- ob_email_higiene_eventos (tarefa 4.0) mais a região do Resend por onde o e-mail saiu (review A1): domínio da
  -- caixa do motor (email_outbox → email_senders) ou, fora do motor, do remetente do próprio evento, em
  -- ob_email_regiao_envio. Nula quando o domínio de envio não está lá.
  -- (alertas_04c) A região vem de subconsultas escalares pela chave única de email_outbox, não de um lateral com
  -- junção: o lateral levava ~10× mais (195 ms × 21 ms nos 1.877 eventos de 90 dias, a quente).
  if p_apos_ts is null or p_ate is null then
    raise exception 'ob_email_higiene_eventos_v2: p_apos_ts e p_ate são obrigatórios' using errcode = 'invalid_parameter_value';
  end if;
  return query
  select e.id,
         e.created_at,
         case e.event_type when 'email.bounced' then 'bounce' else 'reclamacao' end,
         case when e.event_type = 'email.bounced'
              then public.ob_bounce_categoria(b.bb ->> 'type', b.bb ->> 'subType', b.diag) end,
         x.endereco,
         nullif(split_part(x.endereco, '@', 2), ''),
         nullif(left(regexp_replace(coalesce(b.diag, ''), '[^\s<>"''()\[\];:,=]+@[A-Za-z0-9.-]+', '<email>', 'g'), 300), ''),
         e.provider_message_id,
         (select r.regiao
            from public.ob_email_regiao_envio r
           where r.dominio_envio = coalesce(
                   (select split_part(lower(btrim(s.from_email)), '@', 2)
                      from public.email_outbox o
                      join public.email_senders s on s.id = o.sender_id
                     where o.resend_email_id = e.provider_message_id
                     limit 1),
                   split_part(public.ob_email_endereco(coalesce(nullif(e.email_from, ''), e.payload #>> '{data,from}', e.payload ->> 'from')), '@', 2)))
    from public.email_events e
   cross join lateral (
         select public.ob_email_endereco(coalesce(nullif(e.email_to, ''), e.payload #>> '{data,to,0}', e.payload #>> '{to,0}',
                                                  e.payload #>> '{data,to}', e.payload ->> 'to')) as endereco) x
   cross join lateral (
         select j.bb,
                case jsonb_typeof(j.bb -> 'diagnosticCode')
                  when 'array'  then (select string_agg(v, ' ') from jsonb_array_elements_text(j.bb -> 'diagnosticCode') v)
                  when 'string' then j.bb ->> 'diagnosticCode'
                end as diag
           from (select coalesce(nullif(e.payload #> '{data,bounce}', 'null'::jsonb), e.payload -> 'bounce') as bb) j
         ) b
   where e.event_type in ('email.bounced', 'email.complained')
     and e.created_at >= p_apos_ts
     and e.created_at <  p_ate
     and (e.created_at, e.id) > (p_apos_ts, coalesce(p_apos_id, '00000000-0000-0000-0000-000000000000'::uuid))
   order by e.created_at, e.id
   limit greatest(coalesce(p_limite, 2000), 1);
end
$fn$;
-- ===== FIM DO TRECHO 3 =====

-- ===== TRECHO 4 (migração alertas_04d_carga_lista_aprovada) =====
-- alertas_04d_carga_lista_aprovada — tarefa 4.5 de prd-alertas-acionaveis (opção A aprovada pela Karime, 06/11).
-- Sobrecarga de 3 argumentos de ob_email_higiene_carga: a mesma carga da 04b (corpo copiado, md5 a8bffb70… da versão
-- de 2 argumentos, que fica intacta) com p_aprovados = a lista de domínios mortos por DNS autoritativo que a Karime
-- aprovou suprimir inteiros. Só converte so_endereco:so_regiao_sa; nada mais muda (RF-13).
do $g$
begin
  if (select md5(p.prosrc) from pg_proc p
       where p.oid = to_regprocedure('public.ob_email_higiene_carga(timestamptz, boolean)')) is distinct from 'a8bffb700368e82cab710a22742a3f8a' then
    raise exception 'alertas_04d: a carga de 2 argumentos não é a da 04b (a8bffb70…); abortado';
  end if;
  if to_regprocedure('public.ob_email_higiene_carga(timestamptz, boolean, text[])') is not null then
    raise exception 'alertas_04d: a sobrecarga de 3 argumentos já existe; abortado';
  end if;
end
$g$;

create or replace function public.ob_email_higiene_carga(p_desde timestamptz, p_dry_run boolean, p_aprovados text[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $fn$
declare
  v_dry   boolean := coalesce(p_dry_run, true);
  v_ate   timestamptz := now() - interval '1 minute';
  v_doms  jsonb;
  v_dom   integer := 0;
  v_end   integer := 0;
  v_cur   integer := 0;
  v_apr   text[] := array(select distinct lower(btrim(x)) from unnest(coalesce(p_aprovados, '{}'::text[])) x
                           where btrim(coalesce(x, '')) <> '' order by 1);
begin
  -- Carga inicial (RF-15): os domínios mortos de [p_desde, now() - 1 min), um por linha, com a decisão e o que ela
  -- afeta. Decide pelo ÚLTIMO bounce de domínio morto de cada domínio, com a regra da rotina: exceção se o domínio
  -- está em ob_dominios_publicos, teve entrega nos 30 dias antes desse bounce ou depois dele, ou se nenhum bounce
  -- de domínio morto dele na janela saiu pela us-east-1 (review A1).
  -- Ensaio (padrão): só o relatório. Modo real: grava as supressões (fonte 'carga') e cria o cursor da rotina no
  -- fim da janela — a rotina continua exatamente de onde a carga parou. B5: o modo real segura a trava da rotina.
  -- Tarefa 4.5 (opção A da Karime, 06/11): p_aprovados é a lista de domínios que ela aprovou suprimir inteiros
  -- mesmo sem falha pela us-east-1 (mortos por DNS autoritativo). Só vira domínio o que a regra mandaria para
  -- so_endereco:so_regiao_sa: provedor público, domínio da Luby, revisado e entrega recente continuam só no
  -- endereço (RF-13). Domínio pedido que não cai nesse caso sai em aprovados.nao_aplicados, sem efeito.
  if p_desde is null or p_desde >= v_ate or p_desde < now() - interval '180 days' then
    raise exception 'ob_email_higiene_carga: p_desde (%) tem de estar entre 180 dias atrás e agora', p_desde
      using errcode = 'invalid_parameter_value';
  end if;
  if not v_dry then
    perform pg_advisory_xact_lock(hashtext('ob_email_higiene'));
  end if;

  with ev as materialized (
    select * from public.ob_email_higiene_eventos_v2(p_desde, null, v_ate, 1000000) e
     where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.dominio is not null
  ), dom as (
    select ev.dominio,
           count(*)::int                                                   as bounces,
           count(*) filter (where ev.regiao = 'us-east-1')::int            as bounces_us,
           count(*) filter (where ev.regiao = 'sa-east-1')::int            as bounces_sa,
           count(*) filter (where ev.regiao is null or ev.regiao not in ('us-east-1', 'sa-east-1'))::int as bounces_sem_regiao,
           count(distinct ev.endereco)::int                                as enderecos,
           min(ev.ts)                                                      as primeiro,
           max(ev.ts)                                                      as ultimo,
           (array_agg(ev.event_id order by ev.ts desc, ev.event_id desc))[1] as ultimo_event_id,
           (array_agg(ev.diag order by ev.ts desc, ev.event_id desc))[1]     as ultimo_diag,
           case when bool_and(ev.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|could not find a mail server)') then 'dns'
                when bool_or(ev.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|could not find a mail server)') then 'dns_e_conexao'
                else 'conexao' end                                         as falha,
           array_agg(distinct ev.endereco)                                 as ends
      from ev group by ev.dominio
  ), ent as materialized (
    select split_part(public.ob_email_endereco(e.email_to), '@', 2) as dominio, e.created_at
      from email_events e
     where e.event_type = 'email.delivered'
       and e.created_at >= p_desde - interval '30 days'
       and e.created_at <  v_ate
       and split_part(public.ob_email_endereco(e.email_to), '@', 2) in (select dom.dominio from dom)
  ), decid as (
    select d.*,
           (select max(x.created_at) from ent x where x.dominio = d.dominio and x.created_at < d.ultimo)  as ultima_entrega_antes,
           (select count(*)::int from ent x where x.dominio = d.dominio and x.created_at > d.ultimo)        as entregas_depois,
           (select count(*)::int from ent x where x.dominio = d.dominio and x.created_at >= d.ultimo - interval '30 days') as entregas_janela_regra,
           (select max(x.created_at) from ent x where x.dominio = d.dominio)                                as ultima_entrega,
           (select p.grupo from ob_dominios_publicos p where p.dominio = d.dominio)                         as grupo,
           (select s.origem from ob_suppression s where s.type = 'domain' and s.value = d.dominio)          as ja_origem,
           exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = d.dominio)          as ja_suprimido
      from dom d
  ), mat as (
    select split_part(lower(btrim(l.email)), '@', 2) as dominio, c.name as campanha, c.status as campanha_status,
           count(*)::int as n
      from ob_leads l
      join ob_enrollments en on en.lead_id = l.id and en.status in ('active', 'waiting', 'paused_sender')
      join ob_campaigns c on c.id = en.campaign_id
     where l.email is not null
       and split_part(lower(btrim(l.email)), '@', 2) in (select dom.dominio from dom)
     group by 1, 2, 3
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'dominio', x.dominio,
           'decisao', x.decisao,
           'decisao_regra', x.decisao_regra,
           'aprovado', x.aprovado,
           'bounces', x.bounces,
           'bounces_us', x.bounces_us,
           'bounces_sa', x.bounces_sa,
           'bounces_sem_regiao', x.bounces_sem_regiao,
           'enderecos', x.enderecos,
           'primeiro_bounce', x.primeiro,
           'ultimo_bounce', x.ultimo,
           'ultimo_event_id', x.ultimo_event_id,
           'ultimo_diag', x.ultimo_diag,
           'falha', x.falha,
           'ultima_entrega_antes', x.ultima_entrega_antes,
           'entregas_depois', x.entregas_depois,
           'entregas_30d_antes_ou_depois', x.entregas_janela_regra,
           'grupo_publico', x.grupo,
           'ja_suprimido_origem', x.ja_origem,
           'matriculas_vivas', (select coalesce(sum(m.n), 0) from mat m where m.dominio = x.dominio),
           'matriculas_por_campanha', (select coalesce(jsonb_agg(jsonb_build_object('campanha', m.campanha, 'status', m.campanha_status, 'n', m.n) order by m.n desc, m.campanha), '[]'::jsonb)
                                         from mat m where m.dominio = x.dominio),
           'ends', to_jsonb(x.ends)) order by x.decisao, x.bounces desc, x.dominio), '[]'::jsonb)
    into v_doms
    from (select r.*,
                 case when r.decisao_regra = 'so_endereco:so_regiao_sa' and r.dominio = any (v_apr) then 'suprimir_dominio'
                      else r.decisao_regra end as decisao,
                 (r.decisao_regra = 'so_endereco:so_regiao_sa' and r.dominio = any (v_apr)) as aprovado
            from (select decid.*,
                         case when decid.ja_suprimido then 'ja_suprimido'
                              else coalesce('so_endereco:' || public.ob_email_excecao_dominio(decid.grupo, decid.ultima_entrega, decid.ultimo,
                                                                                            decid.bounces_us > 0),
                                            'suprimir_dominio') end as decisao_regra
                    from decid) r) x;

  if not v_dry then
    insert into ob_suppression (type, value, reason, origem, detalhe)
    select 'domain', d ->> 'dominio', 'bounce', 'dominio_morto',
           jsonb_build_object('event_id', d ->> 'ultimo_event_id', 'ts', d ->> 'ultimo_bounce', 'diag', d ->> 'ultimo_diag',
                              'categoria', 'invalido_dominio', 'fonte', 'carga', 'bounces', (d ->> 'bounces')::int,
                              'bounces_us', (d ->> 'bounces_us')::int, 'primeiro', d ->> 'primeiro_bounce',
                              'regra', case when (d ->> 'aprovado')::boolean then 'lista_aprovada' else 'falhou_us' end)
      from jsonb_array_elements(v_doms) d
     where d ->> 'decisao' = 'suprimir_dominio'
    on conflict (type, value) do nothing;
    get diagnostics v_dom = row_count;

    insert into ob_suppression (type, value, reason, origem, detalhe)
    select 'email', a.endereco, 'bounce', 'dominio_morto_endereco',
           jsonb_build_object('event_id', d ->> 'ultimo_event_id', 'ts', d ->> 'ultimo_bounce', 'categoria', 'invalido_dominio',
                              'dominio', d ->> 'dominio', 'excecao', split_part(d ->> 'decisao', ':', 2), 'fonte', 'carga')
      from jsonb_array_elements(v_doms) d
     cross join lateral jsonb_array_elements_text(d -> 'ends') a(endereco)
     where d ->> 'decisao' like 'so_endereco:%'
    on conflict (type, value) do nothing;
    get diagnostics v_end = row_count;

    insert into ob_email_higiene_cursor (nome, ultimo_created_at, ultimo_id)
    values ('principal', v_ate, '00000000-0000-0000-0000-000000000000')
    on conflict (nome) do nothing;
    get diagnostics v_cur = row_count;
  end if;

  -- LGPD: os endereços (ends) só serviram para a gravação acima; não saem no retorno.
  return jsonb_build_object(
    'ok', true,
    'dry_run', v_dry,
    'de', p_desde, 'ate', v_ate,
    'resumo', (select jsonb_build_object(
                 'dominios', count(*),
                 'suprimir_dominio', count(*) filter (where d ->> 'decisao' = 'suprimir_dominio'),
                 'suprimir_dominio_regra', count(*) filter (where d ->> 'decisao' = 'suprimir_dominio' and not (d ->> 'aprovado')::boolean),
                 'suprimir_dominio_aprovado', count(*) filter (where (d ->> 'aprovado')::boolean),
                 'ja_suprimido', count(*) filter (where d ->> 'decisao' = 'ja_suprimido'),
                 'so_endereco', jsonb_build_object(
                    'provedor_publico', count(*) filter (where d ->> 'decisao' = 'so_endereco:provedor_publico'),
                    'dominio_luby', count(*) filter (where d ->> 'decisao' = 'so_endereco:dominio_luby'),
                    'revisado_manual', count(*) filter (where d ->> 'decisao' = 'so_endereco:revisado_manual'),
                    'entrega_recente', count(*) filter (where d ->> 'decisao' = 'so_endereco:entrega_recente'),
                    'so_regiao_sa', count(*) filter (where d ->> 'decisao' = 'so_endereco:so_regiao_sa')),
                 'enderecos_so_endereco', coalesce(sum((d ->> 'enderecos')::int) filter (where d ->> 'decisao' like 'so_endereco:%'), 0),
                 'bounces', coalesce(sum((d ->> 'bounces')::int), 0),
                 'matriculas_vivas_dos_suprimidos', coalesce(sum((d ->> 'matriculas_vivas')::int) filter (where d ->> 'decisao' = 'suprimir_dominio'), 0))
               from jsonb_array_elements(v_doms) d),
    'aprovados', jsonb_build_object(
                   'pedidos', cardinality(v_apr),
                   'aplicados', (select count(*) from jsonb_array_elements(v_doms) d where (d ->> 'aprovado')::boolean),
                   'nao_aplicados', (select coalesce(jsonb_agg(jsonb_build_object('dominio', a.dom,
                                                     'decisao_regra', coalesce(d ->> 'decisao_regra', 'fora_da_janela')) order by a.dom), '[]'::jsonb)
                                       from unnest(v_apr) a(dom)
                                       left join jsonb_array_elements(v_doms) d on d ->> 'dominio' = a.dom
                                      where not coalesce((d ->> 'aprovado')::boolean, false))),
    'gravado', case when v_dry then null
                    else jsonb_build_object('dominios', v_dom, 'enderecos', v_end, 'cursor_criado', v_cur = 1) end,
    'dominios', (select coalesce(jsonb_agg(d - 'ends'), '[]'::jsonb) from jsonb_array_elements(v_doms) d));
end
$fn$;

revoke all on function public.ob_email_higiene_carga(timestamptz, boolean, text[]) from public, anon, authenticated;
grant execute on function public.ob_email_higiene_carga(timestamptz, boolean, text[]) to service_role;
-- ===== FIM DO TRECHO 4 =====

-- ===== TRECHO 5 (migração alertas_04e_limpeza_fixture_e2e: só dados da fixture do E2E) =====
-- alertas_04e_limpeza_fixture_e2e — tarefa 4.6 de prd-alertas-acionaveis: remove a fixture do E2E da reclamação
-- (06/11 16:31–16:45 UTC): 2 eventos email.complained sintéticos, 2 linhas de email_outbox, a matrícula, o passo, a
-- sequência e a campanha "[TESTE a04]" e os 2 avisos spam_complaint já postados (Discord 204, marcados como teste).
-- Só linhas com os ids da fixture (prefixo a1e0a046-); aborta se a contagem não for a esperada.
do $l$
declare v_n int;
begin
  delete from ob_alert_log where alert_key in ('spam_complaint:a1e0a046-0000-4000-8000-00000000e00a', 'spam_complaint:a1e0a046-0000-4000-8000-00000000e00b')
     and source = 'ob_email_higiene';
  get diagnostics v_n = row_count; if v_n <> 2 then raise exception 'ob_alert_log: % linhas', v_n; end if;
  delete from email_events where id in ('a1e0a046-0000-4000-8000-00000000e00a', 'a1e0a046-0000-4000-8000-00000000e00b')
     and provider_message_id like 'zzt-a04-e2e-%';
  get diagnostics v_n = row_count; if v_n <> 2 then raise exception 'email_events: % linhas', v_n; end if;
  delete from email_outbox where id in ('a1e0a046-0000-4000-8000-0000000000a0', 'a1e0a046-0000-4000-8000-0000000000b0')
     and resend_email_id like 'zzt-a04-e2e-%';
  get diagnostics v_n = row_count; if v_n <> 2 then raise exception 'email_outbox: % linhas', v_n; end if;
  delete from ob_enrollments where id = 'a1e0a046-0000-4000-8000-00000000c005' and campaign_id = 'a1e0a046-0000-4000-8000-00000000c001';
  get diagnostics v_n = row_count; if v_n <> 1 then raise exception 'ob_enrollments: % linhas', v_n; end if;
  delete from ob_steps where id = 'a1e0a046-0000-4000-8000-00000000c004';
  get diagnostics v_n = row_count; if v_n <> 1 then raise exception 'ob_steps: % linhas', v_n; end if;
  delete from ob_sequences where id = 'a1e0a046-0000-4000-8000-00000000c002';
  get diagnostics v_n = row_count; if v_n <> 1 then raise exception 'ob_sequences: % linhas', v_n; end if;
  delete from ob_campaigns where id = 'a1e0a046-0000-4000-8000-00000000c001' and name like '[TESTE a04]%';
  get diagnostics v_n = row_count; if v_n <> 1 then raise exception 'ob_campaigns: % linhas', v_n; end if;
end
$l$;
-- ===== FIM DO TRECHO 5 =====

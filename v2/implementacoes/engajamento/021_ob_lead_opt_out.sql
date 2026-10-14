-- =============================================================================
-- 021_ob_lead_opt_out.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 3.0
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- PRD:     RF-32/RF-33 (opt-out e impedimento duro no lead)
-- Spec:    techspec.md, "Maquina de estados do passo", item 1
--
-- O DONO UNICO de "pediu para parar". Dois consumidores:
--   - ob_eng_lead_suppression (rotina do v1), que passa a chamar esta funcao no
--     lugar do predicado proprio (022_ob_eng_lead_suppression_opt_out.sql);
--   - ob_li_engage_step (5.0), que pula visita, curtida e comentario do lead.
-- Assim a rotina e os passos nunca discordam sobre quem pediu para parar.
--
-- POR QUE O PASSO NAO USA O MOTIVO DA ob_eng_lead_suppression
-- La cada lead sai com UM motivo, e o bloqueio vem antes do opt-out (#41). Mas
-- empresa bloqueada NAO barra passo (RF-32: o bloqueio e decidido na entrada, onde
-- o usuario pode manter um cliente ativo). Usando aquele motivo, o opt-out de um
-- lead de empresa bloqueada sumiria atras de 'empresa_bloqueada', e o passo
-- visitaria quem pediu para parar. Aqui nao ha prioridade: o lead volta se QUALQUER
-- fonte disser que ele pediu para parar, esteja a empresa bloqueada ou nao.
--
-- AS QUATRO FONTES do contrato #35, extraidas do corpo vivo da
-- ob_eng_lead_suppression em 2026-09-16 (md5 normalizado 679718446b7b4d28...),
-- sem mais nem menos:
--   1. os booleanos de ob_leads (do_not_contact, unsubscribed; NOT NULL);
--   2. ob_enrollments.status in ('unsubscribed','do_not_contact');
--   3. ob_activities.event_type in ('enrollment_stopped_unsubscribe',
--      'enrollment_stopped_complaint');
--   4. ob_suppression type='email' com reason unsubscribe, complaint ou manual,
--      casando o e-mail do lead normalizado (minusculas, sem espaco nas pontas).
-- Nenhuma basta sozinha: 6 pessoas reais tinham matricula 'unsubscribed' e evento
-- de descadastro com ob_leads.unsubscribed = false (#35). 'bounce' NAO entra:
-- e-mail morto nao e recusa de contato (#45).
--
-- O OUTRO LADO DO PAR SIMETRICO continua sendo uma copia: a ob_eng_load_targets
-- (008) mantem o predicado inline de proposito (#53). Mexeu nas fontes aqui, mexa
-- la - a suite 021 compara as duas (asercao 28) e a 009 compara a carga com a
-- supressao de runtime (asercao 77).
--
-- APLICADO em 2026-09-16 como ob_lead_opt_out_v1. O cabecalho aplicado dizia
-- "asercao 26" na linha acima e nao tinha o bloco "DUAS PROPRIEDADES" abaixo (veio
-- do review). So comentario fora do corpo: o corpo e identico (md5 normalizado).
--
-- Devolve SO ids de ob_leads que estao na entrada, um por lead (o `union`
-- deduplica). Array vazio, NULL, id inexistente ou elemento NULL: nada.
--
-- DUAS PROPRIEDADES DE QUE O ob_eng_tick DEPENDE (review da 3.0, m3):
--   - UMA LINHA POR LEAD. O tick cria indice unico sobre o retorno da supressao,
--     que faz left join neste retorno: duplicata aqui aborta o tick. Guarda:
--     asercoes 22 e 26 da suite 021. Nunca troque o `union` por `union all`.
--   - ESTE NOME E ESTA ASSINATURA. Corpo `language sql` entre $...$ nao grava
--     dependencia em pg_depend: um drop ou rename desta funcao passa sem erro, e o
--     proximo tick aborta (falha fechado, mas o motor de engajamento inteiro para).
--     Renomear ou dropar exige mexer nos consumidores no mesmo passo. `begin atomic`
--     gravaria a dependencia, mas deixaria o prosrc vazio e quebraria o #111.
--
-- Blindagem (#117): search_path fixo e EXECUTE so para service_role. Quem chama e
-- SECURITY DEFINER do mesmo dono (postgres).
-- =============================================================================

create or replace function public.ob_lead_opt_out(p_lead_ids uuid[])
returns setof uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $fn$
  with base as (
    select l.id,
           (l.do_not_contact or l.unsubscribed) as opt_out,
           nullif(lower(btrim(l.email)), '') as email_norm
      from public.ob_leads l
     where l.id = any (p_lead_ids)
  )
  -- 1. os booleanos de ob_leads
  select b.id from base b where b.opt_out
  union
  -- 2. a matricula
  select b.id from base b join public.ob_enrollments en on en.lead_id = b.id
   where en.status in ('unsubscribed', 'do_not_contact')
  union
  -- 3. o evento de parada
  select b.id from base b join public.ob_activities ac on ac.lead_id = b.id
   where ac.event_type in ('enrollment_stopped_unsubscribe', 'enrollment_stopped_complaint')
  union
  -- 4. a lista de supressao do motor, por e-mail
  select b.id from base b join public.ob_suppression s on s.value = b.email_norm
   where s.type = 'email'
     and s.reason in ('unsubscribe', 'complaint', 'manual');
$fn$;

comment on function public.ob_lead_opt_out(uuid[]) is
'Dono unico de "pediu para parar" (contrato #35): dos leads recebidos, devolve os que pediram para parar por QUALQUER uma das quatro fontes - booleanos de ob_leads, matricula unsubscribed/do_not_contact, evento enrollment_stopped_unsubscribe/complaint, ob_suppression por e-mail (unsubscribe/complaint/manual). Sem prioridade de motivo: lead de empresa bloqueada com opt-out volta (RF-32). Chamada pela ob_eng_lead_suppression (rotina) e pelo passo de engajamento da cadencia. A ob_eng_load_targets guarda uma copia de proposito (#53); a suite 021 compara as duas.';

revoke all on function public.ob_lead_opt_out(uuid[]) from public, anon, authenticated;
grant execute on function public.ob_lead_opt_out(uuid[]) to service_role;

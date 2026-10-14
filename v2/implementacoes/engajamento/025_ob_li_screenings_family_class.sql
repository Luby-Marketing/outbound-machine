-- =============================================================================
-- 025_ob_li_screenings_family_class.sql
-- Visitar, curtir e comentar como passos da cadencia  |  Tarefa 4.0 (review, M3)
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- PRD:     RF-32 (tema sensivel e duro, no post), RF-33 (duro no post barra curtida e comentario)
--
-- O cache ob_li_post_screenings so amarrava `ok <=> family nula`. Um veredito `leve` com
-- family `tema_sensivel` era aceito, e a curtida le so o verdict: o comentario era
-- descartado como tema sensivel e a curtida no MESMO post passava.
--
-- A edge (v2) passou a resolver a incoerencia para o lado mais restritivo antes de gravar
-- (coherentScreening). Este CHECK e a mesma regra no banco, para nenhum outro escritor
-- deixar o par incoerente:
--   impedimento DURO  <=>  family tema_sensivel
--
-- Guarda: recusa aplicar se ja existir linha incoerente (em 2026-09-16 o cache estava vazio).
-- Ordem dos CHECKs: o Postgres avalia por nome; `family_class` vem antes de
-- `family_verdict`, e com family nula o novo da NULL (passa), entao o antigo continua sendo
-- o que acusa "impedimento sem familia".
-- =============================================================================

do $guard$
begin
  if exists (select 1 from public.ob_li_post_screenings
              where verdict <> 'ok' and family is not null
                and (verdict = 'duro') <> (family = 'tema_sensivel')) then
    raise exception '025: o cache tem veredito incoerente (verdict x family); resolva antes de aplicar';
  end if;
end
$guard$;

alter table public.ob_li_post_screenings
  add constraint ob_li_post_screenings_family_class_check
  check (verdict = 'ok' or ((verdict = 'duro') = (family = 'tema_sensivel')));

comment on constraint ob_li_post_screenings_family_class_check on public.ob_li_post_screenings is
  'Tema sensivel e sempre duro, e duro e sempre tema sensivel (RF-32). A curtida le so o verdict (RF-33), entao o par incoerente deixaria a curtida passar num post de tema sensivel. A edge ob-li-engage resolve a incoerencia para o lado mais restritivo antes de gravar. Review da 4.0 (M3).';

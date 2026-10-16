-- =============================================================================
-- 025e_ob_cx_copy_formato_zwj.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 6.0 (prd-campanha-conexoes) - o review (m1), ajuste da 025d
--
-- A 025d pos U+200B-200F inteira em caractere_invalido, e essa faixa contem o ZWJ (U+200D), que a regra ja tinha na
-- classe de EMOJI. Como caractere_invalido e conferido antes, emoji composto (homem + ZWJ + notebook) passaria a ser
-- explicado ao dono como "caractere invalido". Aqui a faixa de invisiveis pula o U+200D (200B-200C, 200E-200F) e ele
-- continua emoji. O corpo ATUAL de ob_cx_copy_formato e este; a edge ob-cx-ai v7 (formatoCopy) tem as mesmas faixas.
-- =============================================================================

create or replace function public.ob_cx_copy_formato(p_texto text, p_limite integer)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_texto is null or btrim(p_texto, ' ' || chr(9) || chr(13) || chr(10)) = '' then 'mensagem_vazia'
    when p_texto ~ ('[' || chr(1) || '-' || chr(8) || chr(11) || chr(12) || chr(14) || '-' || chr(31) || chr(127)
                        || chr(8203) || '-' || chr(8204) || chr(8206) || '-' || chr(8207)
                        || chr(8234) || '-' || chr(8238) || chr(8288) || '-' || chr(8292)
                        || chr(65279) || ']')
      then 'caractere_invalido'
    when p_texto ~ ('[' || chr(65536) || '-' || chr(1114111) || chr(9728) || '-' || chr(10175)
                        || chr(11008) || '-' || chr(11263) || chr(65024) || '-' || chr(65039) || chr(8205) || chr(8419)
                        || chr(8986) || '-' || chr(8987) || chr(9193) || '-' || chr(9203) || chr(9208) || '-' || chr(9210)
                        || chr(9642) || '-' || chr(9643) || chr(9654) || chr(9664) || chr(9723) || '-' || chr(9726) || ']')
      then 'emoji'
    when p_limite is null or char_length(p_texto) > p_limite then 'mensagem_longa'
    when p_texto ~ '[{}]' or p_texto ~ ('\[[^]' || chr(10) || ']{1,40}\]') then 'placeholder'
    when p_texto ~ ('(^|[ ' || chr(9) || chr(13) || chr(10) || '(])#[^ ' || chr(9) || chr(13) || chr(10) || '#.,;:!?)]')
      then 'hashtag'
    when p_texto ~ ('^[=+@' || chr(9) || chr(13) || '-]') then 'comeca_com_simbolo'
    else null end;
$$;

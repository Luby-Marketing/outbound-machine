-- Cold call (tarefa 1.0, subtarefa 1.2): limpeza do telefone para exibir e discar.
-- 1.044 telefones em people.phones vem com apostrofo inicial ('+55...), artefato de planilha.
-- Tira apostrofo(s) e espacos do inicio e espacos do fim; vazio vira nulo.
-- Nao mexe na formatacao interna do numero.
-- Rollback: drop function public.ob_clean_phone(text);

create or replace function public.ob_clean_phone(p_phone text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $function$
  select nullif(regexp_replace(coalesce(p_phone, ''), '^[\s'']+|\s+$', '', 'g'), '');
$function$;

comment on function public.ob_clean_phone(text) is
  'Cold call: limpa telefone herdado de planilha - remove apostrofo inicial e espacos nas pontas; vazio vira nulo. Imutavel, nao le tabela.';

revoke all on function public.ob_clean_phone(text) from public, anon, authenticated;
grant execute on function public.ob_clean_phone(text) to service_role;

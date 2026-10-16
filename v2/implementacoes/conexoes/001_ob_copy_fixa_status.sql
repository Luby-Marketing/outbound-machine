-- ob_copy_fixa_status(campaign_id) — confere, ANTES de ativar, se a copy de modo `template`
-- chega inteira ao LinkedIn para cada matricula em voo.
--
-- POR QUE EXISTE (achado em producao, campanha "Webinar Legacy to AI-Ready - Alon - US - Out/26",
-- 2026-10-14): e possivel pre-aprovar o texto de cada pessoa gravando-o numa chave de
-- ob_leads.variables e pondo `template_message = '{chave}'`. Funciona — 283 de 283 toques sairam
-- identicos ao texto gravado — mas o gerador `gen-li-copy` tem dois comportamentos SILENCIOSOS:
--
--   1. CORTE: `bodyText = String(bodyText).slice(0, limit)` roda nos DOIS modos (template e ai).
--      Com msg_char_limit abaixo do texto, a mensagem sai cortada no meio, sem erro e sem log.
--      Na campanha do Alon o maior texto tinha 549 e o limite estava em 600; no default de 500,
--      42 mensagens teriam saido truncadas.
--   2. RAMO DO people_id: o gerador le ob_leads.variables SO quando li_outbox.person_id e nulo,
--      e esse campo vem de ob_leads.people_id. Lead ligado ao cadastro `people` nao enxerga a
--      chave: a mensagem sai VAZIA.
--
-- ESPELHO, NAO ADIVINHACAO: a montagem das variaveis aqui reproduz o `gen-li-copy` v38
-- (filtro de escalares, precedencia de `variables` sobre as colunas do lead, apelidos
-- firstName/lastName/fullName, `company` vindo de targets.name no caminho people).
-- Se o gerador mudar, ESTA funcao tem de mudar junto — e a suite 003 e quem acusa.
--
-- ESCOPO: passos `linkedin_message` e `linkedin_inmail` da sequencia ativa, em `mode='template'`.
-- Modo `ai` nao entra (o texto nasce no modelo, nao ha o que conferir antes).
--
-- O QUE BLOQUEIA vs O QUE SO AVISA:
--   bloqueia  -> passo de COPY FIXA (template_message e um unico token, ex. '{gancho}') cujo
--                texto renderizaria vazio ou acima do limite. E a situacao em que a pessoa
--                recebe nada, ou recebe meia frase, por causa de configuracao.
--   so avisa  -> token vazio em template comum ('Oi {firstName}, ...'), que ja era o
--                comportamento do motor antes desta funcao. Nao muda nada para quem ja existia.
--
-- LGPD: a saida devolve CONTAGEM e lead_id de exemplo. Nunca o texto de ninguem.

create or replace function public.ob_copy_fixa_status(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
as $fn$
declare
  r_step        record;
  r_lead        record;
  v_tokens      text[];
  v_tok         text;
  v_vars        jsonb;
  v_val         text;
  v_rendered    text;
  v_copy_fixa   boolean;
  v_cname       text;
  v_full        text;
  v_tem_vazio   boolean;
  v_n_conf      int;
  v_n_tokvazio  int;
  v_n_vazio     int;
  v_n_cortado   int;
  v_maior       int;
  v_ex_vazio    uuid[];
  v_ex_cortado  uuid[];
  v_ex_tokvazio uuid[];
  v_passos      jsonb := '[]'::jsonb;
  v_bloqueia    int := 0;
  v_leads_voo   int;
  v_nome        text;
  v_status      text;
begin
  select c.name, c.status into v_nome, v_status
    from public.ob_campaigns c where c.id = p_campaign_id;
  if v_nome is null then
    return jsonb_build_object('erro', 'campanha_inexistente', 'campaign_id', p_campaign_id);
  end if;

  -- matriculas EM VOO: as que ainda podem enviar. Concluida/respondida/erro nao recebe mais nada,
  -- e lead marcado para nao contatar tambem nao — nenhuma das duas deve barrar uma ativacao.
  select count(*) into v_leads_voo
    from public.ob_enrollments e
    join public.ob_leads l on l.id = e.lead_id
   where e.campaign_id = p_campaign_id
     and e.status in ('active', 'waiting')
     and not (l.do_not_contact or l.unsubscribed or l.hard_bounced);

  for r_step in
    select s.id as step_id, s.sort_order, s.type,
           s.content->>'prompt_id'            as prompt_id,
           pc.template_message,
           coalesce(pc.msg_char_limit, 500)   as msg_limit
      from public.ob_steps s
      join public.ob_sequences q  on q.id = s.sequence_id
      join public.prompt_configs pc on pc.prompt_id = s.content->>'prompt_id'
     where q.campaign_id = p_campaign_id
       and q.is_active
       and s.is_active
       and s.type in ('linkedin_message', 'linkedin_inmail')
       and pc.channel = 'linkedin'
       and pc.mode = 'template'
     order by s.sort_order
  loop
    -- um unico token ocupando a mensagem inteira = o padrao de copy pre-aprovada
    v_copy_fixa := coalesce(r_step.template_message, '') ~ '^\s*\{\w+\}\s*$';

    select array_agg(distinct m[1]) into v_tokens
      from regexp_matches(coalesce(r_step.template_message, ''), '\{(\w+)\}', 'g') m;

    v_n_conf := 0; v_n_tokvazio := 0; v_n_vazio := 0; v_n_cortado := 0; v_maior := 0;
    v_ex_vazio := '{}'; v_ex_cortado := '{}'; v_ex_tokvazio := '{}';

    for r_lead in
      select l.id, l.people_id, l.first_name, l.last_name, l.email,
             l.company, l.title, l.linkedin_url, l.variables
        from public.ob_enrollments e
        join public.ob_leads l on l.id = e.lead_id
       where e.campaign_id = p_campaign_id
         and e.status in ('active', 'waiting')
         and not (l.do_not_contact or l.unsubscribed or l.hard_bounced)
    loop
      v_n_conf := v_n_conf + 1;

      if r_lead.people_id is not null then
        -- CAMINHO people: o gerador copia so os escalares de `people`, sobrescreve `company`
        -- com targets.name e NAO olha ob_leads.variables.
        select coalesce(jsonb_object_agg(e.k, e.v), '{}'::jsonb) into v_vars
          from public.people p, jsonb_each(to_jsonb(p.*)) as e(k, v)
         where p.id = r_lead.people_id
           and jsonb_typeof(e.v) in ('string', 'number', 'boolean');

        select t.name into v_cname
          from public.people p
          join public.targets t on t.id = p.company_id
         where p.id = r_lead.people_id;

        v_vars := v_vars || jsonb_build_object('company', coalesce(v_cname, ''));
        if v_vars ? 'first_name' then v_vars := v_vars || jsonb_build_object('firstName', v_vars->>'first_name'); end if;
        if v_vars ? 'last_name'  then v_vars := v_vars || jsonb_build_object('lastName',  v_vars->>'last_name');  end if;
        if v_vars ? 'name'       then v_vars := v_vars || jsonb_build_object('fullName',  v_vars->>'name');       end if;
      else
        -- CAMINHO ob_leads: colunas primeiro, `variables` DEPOIS (variables vence, igual ao spread
        -- do gerador), e so escalares entram.
        select coalesce(jsonb_object_agg(e.k, e.v), '{}'::jsonb) into v_vars
          from jsonb_each(coalesce(r_lead.variables, '{}'::jsonb)) as e(k, v)
         where jsonb_typeof(e.v) in ('string', 'number', 'boolean');

        v_vars := jsonb_strip_nulls(jsonb_build_object(
                    'first_name',   r_lead.first_name,
                    'last_name',    r_lead.last_name,
                    'email',        r_lead.email,
                    'company',      r_lead.company,
                    'title',        r_lead.title,
                    'linkedin_url', r_lead.linkedin_url)) || v_vars;

        if v_vars ? 'first_name' then v_vars := v_vars || jsonb_build_object('firstName', v_vars->>'first_name'); end if;
        if v_vars ? 'last_name'  then v_vars := v_vars || jsonb_build_object('lastName',  v_vars->>'last_name');  end if;
        v_full := btrim(concat_ws(' ', r_lead.first_name, r_lead.last_name));
        if v_full <> '' then
          v_vars := v_vars || jsonb_build_object('fullName', v_full);
          if not (v_vars ? 'name') then v_vars := v_vars || jsonb_build_object('name', v_full); end if;
        end if;
      end if;

      -- render: o gerador troca {chave} pelo valor, e por STRING VAZIA quando nao ha valor
      v_rendered  := coalesce(r_step.template_message, '');
      v_tem_vazio := false;
      if v_tokens is not null then
        foreach v_tok in array v_tokens loop
          if jsonb_typeof(v_vars->v_tok) in ('string', 'number', 'boolean') then
            v_val := v_vars->>v_tok;
          else
            v_val := '';
          end if;
          if btrim(coalesce(v_val, '')) = '' then v_tem_vazio := true; end if;
          v_rendered := replace(v_rendered, '{' || v_tok || '}', coalesce(v_val, ''));
        end loop;
      end if;

      v_maior := greatest(v_maior, length(v_rendered));

      if v_tem_vazio then
        v_n_tokvazio := v_n_tokvazio + 1;
        if array_length(v_ex_tokvazio, 1) is null or array_length(v_ex_tokvazio, 1) < 5 then
          v_ex_tokvazio := v_ex_tokvazio || r_lead.id;
        end if;
      end if;

      if v_copy_fixa and btrim(v_rendered) = '' then
        v_n_vazio := v_n_vazio + 1;
        if array_length(v_ex_vazio, 1) is null or array_length(v_ex_vazio, 1) < 5 then
          v_ex_vazio := v_ex_vazio || r_lead.id;
        end if;
      end if;

      if length(v_rendered) > r_step.msg_limit then
        v_n_cortado := v_n_cortado + 1;
        if array_length(v_ex_cortado, 1) is null or array_length(v_ex_cortado, 1) < 5 then
          v_ex_cortado := v_ex_cortado || r_lead.id;
        end if;
      end if;
    end loop;

    if v_copy_fixa then
      v_bloqueia := v_bloqueia + v_n_vazio + v_n_cortado;
    end if;

    v_passos := v_passos || jsonb_build_object(
      'step_id',          r_step.step_id,
      'sort_order',       r_step.sort_order,
      'tipo',             r_step.type,
      'prompt_id',        r_step.prompt_id,
      'copy_fixa',        v_copy_fixa,
      'tokens',           coalesce(to_jsonb(v_tokens), '[]'::jsonb),
      'msg_char_limit',   r_step.msg_limit,
      'leads_conferidos', v_n_conf,
      'maior_texto',      v_maior,
      'texto_vazio',      v_n_vazio,
      'texto_cortado',    v_n_cortado,
      'token_sem_valor',  v_n_tokvazio,
      'exemplos',         jsonb_build_object(
                            'texto_vazio',     coalesce(to_jsonb(v_ex_vazio), '[]'::jsonb),
                            'texto_cortado',   coalesce(to_jsonb(v_ex_cortado), '[]'::jsonb),
                            'token_sem_valor', coalesce(to_jsonb(v_ex_tokvazio), '[]'::jsonb)));
  end loop;

  return jsonb_build_object(
    'campaign_id',   p_campaign_id,
    'campanha',      v_nome,
    'status',        v_status,
    'leads_em_voo',  v_leads_voo,
    'passos_template', jsonb_array_length(v_passos),
    'passos',        v_passos,
    'bloqueia',      v_bloqueia,
    'resumo',        case
                       when jsonb_array_length(v_passos) = 0 then 'Nenhum passo de LinkedIn em modo template: nada a conferir.'
                       when v_bloqueia = 0 then 'Copy fixa confere: todo mundo em voo recebe o texto inteiro.'
                       else v_bloqueia || ' matricula(s) receberiam mensagem vazia ou cortada.'
                     end);
end;
$fn$;

comment on function public.ob_copy_fixa_status(uuid) is
  'Confere, antes de ativar, se a copy de modo template chega inteira: espelha o gen-li-copy v38 (corte por msg_char_limit e ramo do people_id). Bloqueia so passo de copy fixa. Ver 002 (gatilho) e 003 (suite).';

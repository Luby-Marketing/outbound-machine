-- ob_copy_fixa_guard — o gatilho que recusa ATIVAR campanha cuja copy fixa nao chegaria inteira.
-- Depende de 001_ob_copy_fixa_status.sql.
--
-- POR QUE GATILHO, E NAO SO A FUNCAO DE CONFERENCIA: documento nao impede o corte silencioso.
-- A licao do RF-38 (passos de engajamento) foi que as duas camadas sao necessarias e nenhuma
-- basta sozinha — a trava no banco, que nao se esquece, e o resumo legivel, que explica.
--
-- ESCOPO ESTREITO, DE PROPOSITO: so barra a transicao PARA `active`, e so conta como bloqueio o
-- passo de COPY FIXA (template_message = um unico token). Template comum com token vazio
-- continua passando, porque era o comportamento do motor antes desta trava e mudar isso quebraria
-- campanha que ja existe. Conferido em 2026-10-14 contra as 14 campanhas com passo template do
-- projeto (Talent Pool com 866 em voo, Partner Network ICP4 com 1.623): `bloqueia` = 0 em todas.
--
-- ⚠️ O QUE ESTA TRAVA NAO COBRE (buraco conhecido, igual ao do RF-38): ela e conferida NO INSTANTE
-- da ativacao, nao e uma trava de ordem. Ativar a campanha VAZIA passa, e carregar leads depois
-- nao passa por aqui — o `ob_load_campaign` nao chama a conferencia. Fechar isso exigiria mexer no
-- loader, que serve todas as campanhas vivas, e ficou como divida consciente. A segunda camada e a
-- skill: conferir `ob_copy_fixa_status(...)->>'bloqueia' = 0` DEPOIS de carregar e antes de ativar.

create or replace function public.ob_copy_fixa_guard()
returns trigger
language plpgsql
as $fn$
declare
  v_st jsonb;
  v_b  int;
begin
  -- so o ATIVAR e barrado; pausar, arquivar e concluir passam direto
  if coalesce(new.status, '') is distinct from 'active' then
    return new;
  end if;
  -- ja estava ativa: nao reconfere (evita barrar update de rotina que toque em status)
  if tg_op = 'UPDATE' and coalesce(old.status, '') = 'active' then
    return new;
  end if;

  v_st := public.ob_copy_fixa_status(new.id);
  v_b  := coalesce((v_st->>'bloqueia')::int, 0);

  if v_b > 0 then
    raise exception
      'copy fixa: % matricula(s) desta campanha receberiam mensagem VAZIA ou CORTADA. Ativacao recusada.',
      v_b
      using errcode = '22023',
            detail  = coalesce(v_st->>'resumo', ''),
            hint    = 'Rode: select ob_copy_fixa_status(''' || new.id || '''); confira msg_char_limit contra maior_texto e people_id dos leads; corrija e ative de novo.';
  end if;

  return new;
end;
$fn$;

drop trigger if exists trg_ob_campaigns_copy_fixa on public.ob_campaigns;
create trigger trg_ob_campaigns_copy_fixa
  before insert or update of status on public.ob_campaigns
  for each row execute function public.ob_copy_fixa_guard();

comment on function public.ob_copy_fixa_guard() is
  'Gatilho: recusa ativar campanha cuja copy fixa (template de um token) renderizaria vazia ou acima do msg_char_limit. So a transicao para active e barrada. Ver 001 e 003.';

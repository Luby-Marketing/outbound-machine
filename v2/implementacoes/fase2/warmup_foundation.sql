-- =====================================================================
-- WARM-UP DE E-MAIL — FASE 1 (fundação: schema + pool auto-alimentado + templates)
-- Aplicada em 28/07/2026 (migration `warmup_foundation`). NÃO envia nada.
-- Pool = email_senders WHERE warmup_active=true (auto-feed via trigger + warmup_sync_pool).
-- Ver plano: v2/implementacoes/plano-warmup-emails.md
-- =====================================================================

-- 1) POOL (auto-alimentado de email_senders.warmup_active) + sementes externas futuras
create table if not exists public.warmup_mailboxes (
  id uuid primary key default gen_random_uuid(),
  email_sender_id uuid references public.email_senders(id) on delete cascade,
  address text not null unique,
  source text not null default 'email_sender' check (source in ('email_sender','external_seed')),
  provider text,                                   -- reputação = provedor do DESTINO (google/zoho/outlook/…)
  can_send boolean not null default true,
  can_receive boolean not null default true,       -- domínio tem Resend Receiving? (loop fecha)
  enabled boolean not null default true,
  warmup_started_at date not null default current_date,  -- base p/ derivar o ramp_day no tick
  daily_cap int not null default 30,               -- teto da curva de ramp (tunável por caixa)
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- 2) BANCO DE CONTEÚDO (assuntos/corpos + respostas), rotativo
create table if not exists public.warmup_templates (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('open','reply')),
  lang text not null default 'pt' check (lang in ('pt','en')),
  subject text,                                    -- só p/ kind='open'
  body text not null,
  enabled boolean not null default true,
  created_at timestamptz not null default now()
);

-- 3) LOG (auditoria + métrica), namespace SEPARADO do outbound_events das campanhas
create table if not exists public.warmup_log (
  id uuid primary key default gen_random_uuid(),
  warmup_id uuid not null,                         -- id da thread
  from_addr text not null,
  to_addr text not null,
  direction text not null check (direction in ('open','reply')),
  status text not null default 'sent',
  resend_email_id text,
  provider_message_id text,
  parent_id uuid references public.warmup_log(id) on delete set null,
  sent_at timestamptz not null default now(),
  delivered_at timestamptz,
  replied_at timestamptz,
  error text
);
create index if not exists idx_warmup_log_thread on public.warmup_log (warmup_id);
create index if not exists idx_warmup_log_from on public.warmup_log (from_addr, sent_at desc);

-- 4) SYNC do pool: upsert 1 linha por sender com warmup_active=true; desabilita (não deleta) os demais.
create or replace function public.warmup_sync_pool()
returns int
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into warmup_mailboxes (email_sender_id, address, source, provider, can_send, can_receive)
  select s.id, lower(s.from_email), 'email_sender',
         case when split_part(s.from_email,'@',2) like 'lubysoftware.%' then 'zoho' else null end,
         true,
         coalesce(d.webhook_enabled, false)
  from email_senders s
  left join ob_inbound_domains d on d.domain = split_part(s.from_email,'@',2)
  where s.warmup_active = true
  on conflict (address) do update
    set email_sender_id = excluded.email_sender_id,
        can_receive     = excluded.can_receive,
        provider        = coalesce(warmup_mailboxes.provider, excluded.provider),
        enabled         = true,
        updated_at      = now();

  update warmup_mailboxes m
     set enabled = false, updated_at = now()
   where m.source = 'email_sender'
     and m.enabled
     and not exists (select 1 from email_senders s
                     where s.id = m.email_sender_id and s.warmup_active = true);

  return (select count(*) from warmup_mailboxes where enabled);
end $$;

revoke all on function public.warmup_sync_pool() from public, anon, authenticated;

-- 5) TRIGGER no email_senders — auto-feed quando warmup_active muda / novo sender.
--    BLINDADO (EXCEPTION): sync NUNCA pode quebrar uma escrita do email_senders (tabela crítica).
--    Dispara SÓ em warmup_active (UPDATE OF) ou INSERT — o token bucket (send_tokens) NÃO aciona.
create or replace function public.trg_warmup_sync()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    perform public.warmup_sync_pool();
  exception when others then
    raise warning 'trg_warmup_sync: %', sqlerrm;
  end;
  return null;
end $$;

drop trigger if exists trg_email_senders_warmup_upd on public.email_senders;
create trigger trg_email_senders_warmup_upd
  after update of warmup_active on public.email_senders
  for each statement execute function public.trg_warmup_sync();

drop trigger if exists trg_email_senders_warmup_ins on public.email_senders;
create trigger trg_email_senders_warmup_ins
  after insert on public.email_senders
  for each statement execute function public.trg_warmup_sync();

-- 6) RLS: leitura p/ o time (authenticated); escrita só service_role/security-definer.
alter table public.warmup_mailboxes enable row level security;
alter table public.warmup_templates enable row level security;
alter table public.warmup_log       enable row level security;

drop policy if exists warmup_mailboxes_read on public.warmup_mailboxes;
create policy warmup_mailboxes_read on public.warmup_mailboxes for select to authenticated using (true);
drop policy if exists warmup_templates_read on public.warmup_templates;
create policy warmup_templates_read on public.warmup_templates for select to authenticated using (true);
drop policy if exists warmup_log_read on public.warmup_log;
create policy warmup_log_read on public.warmup_log for select to authenticated using (true);

-- Seed inicial de templates + 1ª alimentação do pool: rodados como data (ver sessão 28/07).
-- select public.warmup_sync_pool();  -- populou 29 caixas (12 nearsmarter, 8 .com, 5 .co, 4 .com.br)

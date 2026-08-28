-- block_company: rastro (atualizado_por, nota) + motivo fechado em 6 valores (aplicado 27/08/2026)
-- Migracao M1 de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T01).
--
-- Por que: a Luby tem 54 empresas em block_company que nao devem ser prospectadas. A skill nova
-- (/bloqueio) precisa (a) saber QUEM mexeu na linha e POR QUE, e (b) um motivo em lista fechada,
-- para nao virar campo livre com 20 grafias do mesmo motivo.
--
-- Ordem importa: os 2 UPDATEs de traducao vem ANTES do check, senao a constraint falha nos
-- valores legados ('do not prospect' e 'produto', 1 linha cada). O valor antigo fica registrado
-- na coluna `nota` para permitir desfazer.
--
-- `cliente` e `null` continuam validos de proposito:
--   - `cliente` e' o que o trigger tg_sync_client_to_block grava sozinho quando alguem entra em `clients`;
--   - `null` sao as 7 linhas manuais que ainda aguardam o motivo real.
--
-- Estado depois de aplicar: cliente 45, null 7, concorrente 1, empresa do grupo 1 (54 linhas).
--
-- Rollback: alter table public.block_company drop constraint block_company_motivo_check;
--           e, se preciso, devolver os 2 motivos antigos (estao registrados em `nota`).

alter table public.block_company add column if not exists atualizado_por text;
alter table public.block_company add column if not exists nota text;

-- Traduz os 2 motivos legados que nao cabem na lista fechada (TEM que vir antes do check)
update public.block_company
   set motivo         = 'concorrente',
       atualizado_por = 'migracao M1 (lista de bloqueio)',
       nota           = 'motivo original: "do not prospect" - traduzido para "concorrente" na migracao M1',
       last_update    = now()
 where id = '05f7661f-c319-435a-b554-c6472fcabc12';  -- Praxent

update public.block_company
   set motivo         = 'empresa do grupo',
       atualizado_por = 'migracao M1 (lista de bloqueio)',
       nota           = 'motivo original: "produto" - traduzido para "empresa do grupo" na migracao M1',
       last_update    = now()
 where id = 'b1edf2cf-d06e-4251-9b07-757569c87335';  -- LoaNova

alter table public.block_company add constraint block_company_motivo_check
  check (motivo is null or motivo in
    ('cliente','empresa do grupo','parceiro','concorrente','ex-cliente','opt-out'));

comment on column public.block_company.motivo is
  'Por que a empresa nao pode ser prospectada. Lista fechada: cliente, empresa do grupo, parceiro, concorrente, ex-cliente, opt-out. Null = motivo ainda nao informado.';
comment on column public.block_company.atualizado_por is
  'Quem fez a ultima alteracao nesta linha (pessoa ou rotina) - preenchido sempre pela skill de bloqueio.';
comment on column public.block_company.nota is
  'Observacao livre sobre o bloqueio: contexto da decisao ou o valor anterior quando o motivo foi traduzido.';

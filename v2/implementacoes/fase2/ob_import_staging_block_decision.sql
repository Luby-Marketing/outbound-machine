-- ob_import_staging: colunas de decisao sobre empresa bloqueada (aplicado 27/08/2026)
-- Migracao M2a de 6 do pacote "lista de bloqueio" (plugins/tarefas/bloqueio-empresas/, T02).
--
-- Para que: e' aqui que a decisao do usuario sobre cada empresa bloqueada fica gravada, entre o
-- `process` da ingestao e o `confirm`. Quem le e' o ob_import_enroll (M2d/T05), que passa a
-- respeitar block_decision antes de matricular.
--
-- ⛔ REGRA QUE NAO PODE SER QUEBRADA: as 3 colunas sao NULLABLE e SEM DEFAULT.
-- A edge ob-ingest-leads NAO sera republicada e faz `insert` sem conhecer estas colunas -
-- qualquer coluna obrigatoria aqui quebra a ingestao em producao na hora.
--
-- Sem FOREIGN KEY em block_company_id de proposito: staging e' tabela de lote descartavel, e uma
-- FK impediria apagar/arquivar uma linha de block_company depois.
--
-- Verificado apos aplicar: ob_import_enroll(job antigo, campanha, dry_run=true) devolve exatamente
-- o mesmo resultado de antes da migracao (lead_ids_matched 19, enrolled 4, skipped 15).
--
-- Rollback: alter table public.ob_import_staging
--             drop column block_decision, drop column block_company_id, drop column block_match;
--           (as constraints e o indice caem junto)

alter table public.ob_import_staging
  add column if not exists block_decision   text,
  add column if not exists block_company_id uuid,
  add column if not exists block_match      text;

alter table public.ob_import_staging add constraint ob_import_staging_block_decision_check
  check (block_decision is null or block_decision in ('excluir_campanha','nunca_contatar','ignorar'));

alter table public.ob_import_staging add constraint ob_import_staging_block_match_check
  check (block_match is null or block_match in ('dominio','nome'));

-- Serve o update por empresa da T04 (ob_block_apply_decision)
create index if not exists ob_import_staging_block_idx
  on public.ob_import_staging (job_id, block_company_id)
  where block_company_id is not null;

comment on column public.ob_import_staging.block_decision is
  'O que fazer com esta linha por causa da empresa bloqueada: excluir_campanha, nunca_contatar ou ignorar. Null = normal (nao caiu na lista de bloqueio).';
comment on column public.ob_import_staging.block_company_id is
  'Qual linha de block_company casou com esta pessoa. SEM foreign key de proposito: staging e tabela de lote descartavel e uma FK impediria apagar/arquivar a linha de bloqueio depois.';
comment on column public.ob_import_staging.block_match is
  'Como casou com a lista de bloqueio: dominio (certo) ou nome (provavel). Null = nao casou.';

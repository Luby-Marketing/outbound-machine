-- =============================================================================
-- 041c_ob_cx_site_review_situacao.sql  -  migration ob_cx_site_v2b_situacao
-- Tratamento do review da 2.0 (M5): o CHECK de ob_cx_sites.situacao passa a ler a lista fechada de
-- ob_cx_site_situacoes() (041b), que ganhou 'bloqueado' (anti-robo/WAF, 403 blocked). Aplicada SOZINHA porque e a
-- unica parte do tratamento com DROP CONSTRAINT (o conector do MCP ja recusou DROP; passou na 039a). A tabela esta
-- vazia: o CHECK novo nao tem linha para recusar.
-- =============================================================================

alter table public.ob_cx_sites
  drop constraint ob_cx_sites_situacao_check,
  add constraint ob_cx_sites_situacao_check check (situacao = any (public.ob_cx_site_situacoes()));
